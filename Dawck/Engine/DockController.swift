import AppKit
import SwiftUI

/// What a controller needs from the rest of the app.
struct DockEnvironment {
    let docks: DockStore
    let styles: StyleStore
    let openSettings: (UUID?) -> Void
}

enum DockScreenTarget: Hashable {
    case dockDisplay
    case display(Int)

    func resolve(for dock: Dock) -> NSScreen? {
        switch self {
        case .dockDisplay: return dock.display.resolve()
        case .display(let id): return NSScreen.screens.first { $0.displayID == id }
        }
    }
}

/// The tiles a dock shows right now, after its content mode is applied.
enum DockContents {
    static func visibleItems(_ dock: Dock) -> [DockItem] {
        let running = RunningApps.shared
        switch dock.contentMode {
        case .manual:
            return dock.items
        case .runningOnly, .currentSpace:
            let useSpace = dock.contentMode == .currentSpace && running.isSpaceDataUsable
            let allowed = useSpace ? running.onCurrentSpace : running.running
            return dock.items.filter { item in
                guard let id = item.bundleIdentifier else { return true }
                return allowed.contains(id)
            }
        case .systemDock:
            return systemDockItems(dock)
        }
    }

    /// The system Dock's pinned apps, then running apps it isn't keeping, then
    /// the user's own tiles, then the Dock's folders, then the Trash.
    static func systemDockItems(_ dock: Dock) -> [DockItem] {
        let reader = SystemDockReader.shared
        let hidden = Set(dock.hiddenBundleIDs)
        var result: [DockItem] = []
        var seen = Set<UUID>()
        var pinnedIDs = Set<String>()
        var pinnedPaths = Set<String>()

        func add(_ item: DockItem) {
            guard seen.insert(item.id).inserted else { return }
            result.append(item)
        }

        for tile in reader.pinned {
            if tile.isSpacer {
                var spacer = DockItem(id: .stable("sys.spacer.\(tile.index)"), kind: .separator)
                spacer.origin = .pinned(tile.index)
                add(spacer)
                continue
            }
            guard let path = tile.path else { continue }
            var item = DockItem(id: .stable("sys.app.\(path)"), kind: .file, path: path)
            let bundleID = tile.bundleID ?? item.bundleIdentifier
            if let bundleID { pinnedIDs.insert(bundleID) }
            pinnedPaths.insert(path)
            if let bundleID, hidden.contains(bundleID) { continue }
            item.origin = .pinned(tile.index)
            add(item)
        }

        if dock.showsRunningApps {
            for app in RunningApps.shared.apps {
                guard let url = app.bundleURL, !pinnedPaths.contains(url.path) else { continue }
                if let id = app.bundleIdentifier, pinnedIDs.contains(id) || hidden.contains(id) { continue }
                var item = DockItem(id: .stable("sys.run.\(app.bundleIdentifier ?? url.path)"), kind: .file, path: url.path)
                item.origin = .running
                add(item)
            }
        }

        let own = dock.items.filter { $0.kind != .trash }
        let folders = reader.others.filter { !$0.isSpacer && $0.path != nil }
        if !own.isEmpty || !folders.isEmpty {
            var divider = DockItem(id: .stable("sys.divider.\(dock.id)"), kind: .separator)
            divider.origin = .synthetic
            add(divider)
        }
        own.forEach(add)
        for tile in folders {
            guard let path = tile.path else { continue }
            var item = DockItem(id: .stable("sys.other.\(path)"), kind: .file, path: path)
            item.origin = .other(tile.index)
            item.folderOptions.layout = .fan
            add(item)
        }
        dock.items.filter { $0.kind == .trash }.forEach(add)
        return result
    }
}

/// Runs one dock on one display: its window, what the window shows and when,
/// and what its tiles do. Driven entirely by events — a controller with
/// nothing happening to it schedules no timers and costs no CPU.
final class DockController: NSObject, DockViewDelegate, NSPopoverDelegate {
    enum Presence { case shown, pill, hidden }

    let dockID: UUID
    let target: DockScreenTarget
    private(set) var dock: Dock
    private var style: DockStyle
    private let env: DockEnvironment
    let panel = DockPanel()
    private(set) var content: DockView!

    private var lastModel: DockRenderModel?
    private var refreshScheduled = false
    private var appearanceObservation: NSKeyValueObservation?
    private var iconObserver: NSObjectProtocol?

    private(set) var presence: Presence = .hidden
    private var presenceGeneration = 0
    private var forcedHidden = false
    private var systemHidden = false
    private var revealed = false
    private var collapsedByIdle: Bool
    private var labelWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var revealWork: DispatchWorkItem?
    private var pointerWasInside = false
    private var hoverRect: NSRect = .zero
    private var isWindowObserved = false
    private var observesFrames = false
    private var widgetWork: DispatchWorkItem?

    private var isEditing = false
    private var launching = Set<UUID>()
    private var trashFull = false
    private var popover: NSPopover?
    private var popoverTile: UUID?
    private var popoverHost: NSHostingController<AnyView>?

    private var hotKeyID: UInt32?
    private var registeredHotKey: HotKeySpec?
    private var trashTimer: DispatchSourceTimer?
    private var liveIconTimer: DispatchSourceTimer?

    init(dock: Dock, target: DockScreenTarget, style: DockStyle, env: DockEnvironment) {
        dockID = dock.id
        self.target = target
        self.dock = dock
        self.style = style
        self.env = env
        collapsedByIdle = dock.collapseMode.isEnabled
        super.init()

        let model = buildModel()
        let metrics = DockView.makeMetrics(model: model, screenLength: screenLength())
        content = DockView(model: model, metrics: metrics)
        content.delegate = self
        panel.contentView = content
        lastModel = model
        configureLevel()
        applyWindow(metrics: metrics)

        PointerHub.shared.register(self) { [weak self] point in self?.pointerMoved(point) }
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.requestRefresh() }
        }
        iconObserver = NotificationCenter.default.addObserver(forName: WebsiteIcons.didUpdate, object: nil, queue: .main) { [weak self] _ in
            self?.requestRefresh()
        }
        applyHotKey()
        updatePresence(animated: true)
        refreshServices()
        HoverLabel.warmUp()
    }

    deinit { teardown() }

    func teardown() {
        PointerHub.shared.unregister(self)
        WidgetHub.shared.unsubscribe(self)
        WindowObserver.shared.unregister(self)
        if let hotKeyID { HotKeyCenter.shared.unregister(hotKeyID); self.hotKeyID = nil }
        if let iconObserver { NotificationCenter.default.removeObserver(iconObserver); self.iconObserver = nil }
        trashTimer?.cancel(); trashTimer = nil
        liveIconTimer?.cancel(); liveIconTimer = nil
        collapseWork?.cancel()
        revealWork?.cancel()
        widgetWork?.cancel()
        dismissPopover()
        HoverLabel.label.hide()
        appearanceObservation = nil
        panel.orderOut(nil)
    }

    // MARK: Model

    private func buildModel() -> DockRenderModel {
        let running = RunningApps.shared.running
        let hub = WidgetHub.shared
        let iconGeneration = WebsiteIcons.shared.generation
        let tiles = DockContents.visibleItems(dock).map { item -> TileModel in
            var tile = TileModel(item: item)
            switch item.kind {
            case .file: if let id = item.bundleIdentifier { tile.isRunning = running.contains(id) }
            case .widget: tile.widget = hub.snapshot(for: item)
            case .trash: tile.isFull = trashFull
            case .website: tile.iconStamp = iconGeneration
            default: break
            }
            tile.isLaunching = launching.contains(item.id)
            return tile
        }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return DockRenderModel(dock: dock, style: style, tiles: tiles, isEditing: isEditing, systemIsDark: dark,
                               acceptsEdits: dock.allowsTileEditing)
    }

    func requestRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in self?.refreshNow() }
    }

    private func refreshNow() {
        refreshScheduled = false
        let model = buildModel()
        guard model != lastModel else { return }
        let previous = lastModel
        lastModel = model
        let metrics = DockView.makeMetrics(model: model, screenLength: screenLength())
        if metrics != content.metrics { applyWindow(metrics: metrics) }
        content.apply(model: model, metrics: metrics)
        updateHoverRect()
        for tile in model.tiles where tile.isLaunching != (previous?.tiles.first { $0.id == tile.id }?.isLaunching ?? false) {
            content.setLaunching(tile.id, tile.isLaunching)
        }
        if let id = popoverTile, let tile = model.tiles.first(where: { $0.id == id }) {
            refreshPopover(for: tile)
        } else if popoverTile != nil {
            dismissPopover()
        }
        if previous?.tiles.map(\.id) != model.tiles.map(\.id) { refreshServices() }
    }

    // MARK: Window

    private func screen() -> NSScreen? { target.resolve(for: dock) ?? NSScreen.main }

    private func screenLength() -> CGFloat? {
        guard dock.layoutMode == .stretch, let screen = screen() else { return nil }
        return dock.edge.isHorizontal ? screen.visibleFrame.width : screen.visibleFrame.height
    }

    private func configureLevel() {
        switch dock.windowLevel {
        case .floating:
            // The stand-in for the Dock sits where the Dock does: above windows.
            panel.level = dock.replacesSystemDock ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow))) : .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        case .desktop:
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
    }

    /// Places the window so the plate — not the larger window — sits where the
    /// dock is configured.
    private func windowFrame(for metrics: DockMetrics) -> NSRect? {
        guard let screen = screen() else { return nil }
        let visible = dock.replacesSystemDock ? Self.dockArea(of: screen) : screen.visibleFrame
        let margin = CGFloat(dock.edgeMargin)
        let position = CGFloat(min(max(dock.alignment, 0), 1))
        let plate = metrics.plateRect
        var origin = CGPoint.zero
        switch dock.edge {
        case .bottom, .top:
            let travel = max(0, visible.width - plate.width - margin * 2)
            origin.x = visible.minX + margin + travel * position
            origin.y = dock.edge == .bottom ? visible.minY + margin : visible.maxY - margin - plate.height
        case .left, .right:
            let travel = max(0, visible.height - plate.height - margin * 2)
            origin.y = visible.maxY - margin - plate.height - travel * position
            origin.x = dock.edge == .left ? visible.minX + margin : visible.maxX - margin - plate.width
        }
        return NSRect(origin: CGPoint(x: origin.x - plate.minX, y: origin.y - plate.minY), size: metrics.windowSize)
    }

    /// The whole screen below the menu bar: the Dock's own territory.
    private static func dockArea(of screen: NSScreen) -> NSRect {
        var frame = screen.frame
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        frame.size.height -= max(menuBar, 0)
        return frame
    }

    private func applyWindow(metrics: DockMetrics) {
        guard let frame = windowFrame(for: metrics) else { return }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        updateHoverRect()
    }

    func reposition() {
        guard let content else { return }
        applyWindow(metrics: content.metrics)
    }

    // MARK: Updates from outside

    func update(dock newDock: Dock, style newStyle: DockStyle) {
        let collapseChanged = newDock.collapseMode != dock.collapseMode
        let levelChanged = newDock.windowLevel != dock.windowLevel || newDock.replacesSystemDock != dock.replacesSystemDock
        dock = newDock
        style = newStyle
        if collapseChanged {
            collapsedByIdle = newDock.collapseMode.isEnabled
            revealed = false
            collapseWork?.cancel()
            collapseWork = nil
        }
        if levelChanged { configureLevel() }
        if newDock.hotkey == nil { forcedHidden = false }
        applyHotKey()
        requestRefresh()
        updatePresence(animated: true)
        refreshServices()
    }

    // MARK: Presence

    private func desiredPresence() -> Presence {
        if forcedHidden { return .hidden }
        if systemHidden && !revealed { return .hidden }
        if dock.collapseMode.isEnabled && collapsedByIdle && !revealed {
            return dock.collapseMode.collapsesToButton ? .pill : .hidden
        }
        return .shown
    }

    private func updatePresence(animated: Bool) {
        let new = desiredPresence()
        guard new != presence else { return }
        let old = presence
        presence = new
        presenceGeneration += 1
        switch new {
        case .shown, .pill:
            content.setCollapsed(new == .pill, animated: animated && old != .hidden)
            if old == .hidden { revealWindow(animated: animated) }
        case .hidden:
            content.setPointer(nil)
            pointerWasInside = false
            HoverLabel.label.hide()
            dismissPopover()
            if isEditing { isEditing = false; requestRefresh() }
            concealWindow(animated: animated, generation: presenceGeneration)
        }
        updateHoverRect()
        refreshServices()
    }

    private func slideOffset() -> CGVector {
        let distance = content.metrics.plateBreadth + content.metrics.shadowMargin + CGFloat(dock.edgeMargin)
        switch dock.edge {
        case .bottom: return CGVector(dx: 0, dy: -distance)
        case .top: return CGVector(dx: 0, dy: distance)
        case .left: return CGVector(dx: -distance, dy: 0)
        case .right: return CGVector(dx: distance, dy: 0)
        }
    }

    /// Shows the dock. The window is put in place at once and stays still;
    /// only its contents slide and fade, as Core Animation animations the
    /// render server runs by itself — moving a window frame by frame from the
    /// main thread (and re-sampling the blur behind it each time) is what made
    /// showing and hiding feel laggy.
    private func revealWindow(animated: Bool) {
        panel.ignoresMouseEvents = true
        guard let final = windowFrame(for: content.metrics) else { return }
        if panel.frame != final { panel.setFrame(final, display: false) }
        panel.alphaValue = 1
        guard let layer = content.layer else { panel.orderFrontRegardless(); return }
        layer.removeAnimation(forKey: "concealOpacity")
        layer.removeAnimation(forKey: "concealSlide")
        panel.orderFrontRegardless()
        let style = animated ? dock.appearAnimation : .none
        guard style != .none else { return }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = style == .slide ? 0.14 : 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "revealOpacity")

        switch style {
        case .slide:
            let offset = slideOffset()
            let slide = CASpringAnimation(keyPath: dock.edge.isHorizontal ? "transform.translation.y" : "transform.translation.x")
            slide.fromValue = dock.edge.isHorizontal ? offset.dy : offset.dx
            slide.toValue = 0
            slide.isAdditive = true
            slide.mass = 1
            slide.stiffness = 420
            slide.damping = 34
            slide.initialVelocity = 0
            slide.duration = min(slide.settlingDuration, 0.45)
            layer.add(slide, forKey: "revealSlide")
        case .pop:
            content.playEntrance()
        default:
            break
        }
    }

    private func concealWindow(animated: Bool, generation: Int) {
        panel.ignoresMouseEvents = true
        guard panel.isVisible else { return }
        let style = dock.appearAnimation
        guard animated, style != .none, let layer = content.layer else {
            panel.orderOut(nil)
            return
        }
        layer.removeAnimation(forKey: "revealOpacity")
        layer.removeAnimation(forKey: "revealSlide")
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.presenceGeneration == generation, self.presence == .hidden else { return }
            self.panel.orderOut(nil)
            layer.removeAnimation(forKey: "concealOpacity")
            layer.removeAnimation(forKey: "concealSlide")
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.16
        fade.beginTime = CACurrentMediaTime() + (style == .slide ? 0.04 : 0)
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: "concealOpacity")
        if style == .slide {
            let offset = slideOffset()
            let slide = CABasicAnimation(keyPath: dock.edge.isHorizontal ? "transform.translation.y" : "transform.translation.x")
            slide.fromValue = 0
            slide.toValue = dock.edge.isHorizontal ? offset.dy : offset.dx
            slide.isAdditive = true
            slide.duration = 0.2
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
            slide.fillMode = .forwards
            slide.isRemovedOnCompletion = false
            layer.add(slide, forKey: "concealSlide")
        }
        CATransaction.commit()
    }

    // MARK: Pointer

    private func updateHoverRect() {
        guard let content else { return }
        var rect = content.screenRect(fromViewRect: content.maxInteractiveRect.insetBy(dx: -24, dy: -24))
        if let strip = edgeStrip() { rect = rect.union(strip) }
        hoverRect = rect
    }

    private func edgeStrip() -> NSRect? {
        guard let screen = screen(), let content else { return nil }
        let frame = screen.frame
        let plate = content.screenRect(fromViewRect: content.metrics.plateRect)
        let depth = dock.revealZone.depth + 1
        let slack: CGFloat = 40
        switch dock.edge {
        case .bottom: return NSRect(x: plate.minX - slack, y: frame.minY, width: plate.width + slack * 2, height: depth)
        case .top: return NSRect(x: plate.minX - slack, y: frame.maxY - depth, width: plate.width + slack * 2, height: depth)
        case .left: return NSRect(x: frame.minX, y: plate.minY - slack, width: depth, height: plate.height + slack * 2)
        case .right: return NSRect(x: frame.maxX - depth, y: plate.minY - slack, width: depth, height: plate.height + slack * 2)
        }
    }

    private var allowsEdgeReveal: Bool {
        guard !forcedHidden else { return false }
        return (dock.collapseMode == .fadeOut && collapsedByIdle) || (systemHidden && dock.revealsAtEdgeWhenHidden)
    }

    private func pointerMoved(_ point: NSPoint) {
        if presence == .hidden {
            edgeCheck(point)
            return
        }
        let near = hoverRect.contains(point)
        if !near && !pointerWasInside {
            scheduleRetreat()
            return
        }
        pointerWasInside = near
        let local = content.convert(panel.convertPoint(fromScreen: point), from: nil)
        let interactive = near && content.interactiveRect.contains(local)
        if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
        content.setPointer(interactive ? local : nil)
        if presence == .pill, dock.collapseMode == .toButtonOnHover, interactive {
            collapsedByIdle = false
            updatePresence(animated: true)
            return
        }
        if near { cancelRetreat() } else { scheduleRetreat() }
    }

    private func edgeCheck(_ point: NSPoint) {
        guard allowsEdgeReveal, let strip = edgeStrip() else { cancelReveal(); return }
        guard strip.contains(point) else { cancelReveal(); return }
        guard revealWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.revealWork = nil
            guard let strip = self.edgeStrip(), strip.contains(NSEvent.mouseLocation) else { return }
            self.revealed = true
            self.collapsedByIdle = false
            self.updatePresence(animated: true)
        }
        revealWork = work
        // Long enough to ignore a pointer that only crosses the edge.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func cancelReveal() { revealWork?.cancel(); revealWork = nil }

    private func scheduleRetreat() {
        guard collapseWork == nil, presence == .shown, popover == nil, !isEditing, dock.collapseMode.isEnabled || revealed else { return }
        let delay = dock.collapseMode.isEnabled ? max(dock.collapseDelay, 0.1) : 0.6
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.collapseWork = nil
            guard !self.hoverRect.contains(NSEvent.mouseLocation), self.popover == nil, !self.isEditing else { return }
            if self.dock.collapseMode.isEnabled { self.collapsedByIdle = true }
            self.revealed = false
            self.updatePresence(animated: true)
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelRetreat() { collapseWork?.cancel(); collapseWork = nil }

    // MARK: Services

    private func refreshServices() {
        let items = lastModel?.tiles.map(\.item) ?? []
        let showing = presence != .hidden
        WidgetHub.shared.subscribe(self, items: showing ? items : []) { [weak self] in self?.widgetsChanged() }

        let wantsWindows = dock.hidesInFullscreen || dock.hidesOnWindowOverlap
        let wantsFrames = dock.hidesOnWindowOverlap
        if wantsWindows != isWindowObserved || (wantsWindows && wantsFrames != observesFrames) {
            isWindowObserved = wantsWindows
            observesFrames = wantsFrames
            if wantsWindows {
                WindowObserver.shared.register(self, needsFrames: wantsFrames) { [weak self] snapshot in self?.windowsChanged(snapshot) }
            } else {
                WindowObserver.shared.unregister(self)
                if systemHidden { systemHidden = false; revealed = false; updatePresence(animated: true) }
            }
        }

        let hasTrash = showing && items.contains { $0.kind == .trash }
        if hasTrash, trashTimer == nil {
            checkTrash()
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.checkTrash() }
            timer.resume()
            trashTimer = timer
        } else if !hasTrash, let timer = trashTimer {
            timer.cancel()
            trashTimer = nil
        }

        let hasLive = showing && items.contains(where: TileLayer.isLiveIcon)
        if hasLive, liveIconTimer == nil {
            let now = Date().timeIntervalSinceReferenceDate
            let next = (now / 60).rounded(.down) * 60 + 60
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + (next - now), repeating: 60, leeway: .seconds(2))
            timer.setEventHandler { [weak self] in self?.content.refreshLiveIcons() }
            timer.resume()
            liveIconTimer = timer
        } else if !hasLive, let timer = liveIconTimer {
            timer.cancel()
            liveIconTimer = nil
        }
    }

    /// New widget readings wait while the pointer is on the dock: redrawing a
    /// widget mid-hover costs a frame, and nobody reads a gauge while sweeping.
    private func widgetsChanged() {
        guard content.isInteracting else { requestRefresh(); return }
        guard widgetWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.widgetWork = nil
            self?.widgetsChanged()
        }
        widgetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func checkTrash() {
        // Finder keeps this up to date; it costs one preference read.
        let full = (try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/.Trash"))?.contains { $0 != ".DS_Store" }
            ?? DockPrefs.bool("trash-full", default: false)
        if full != trashFull { trashFull = full; requestRefresh() }
    }

    private func windowsChanged(_ snapshot: WindowObserver.Snapshot) {
        guard let content else { return }
        var hidden = false
        let fullscreen = screen()?.displayID.map { snapshot.fullscreenDisplays.contains($0) } ?? false
        if dock.hidesInFullscreen, fullscreen { hidden = true }
        if dock.hidesOnWindowOverlap, !fullscreen {
            let plate = content.screenRect(fromViewRect: content.metrics.plateRect).insetBy(dx: 2, dy: 2)
            hidden = hidden || snapshot.frames.contains { $0.intersects(plate) }
        }
        guard hidden != systemHidden else { return }
        systemHidden = hidden
        revealed = false
        updatePresence(animated: true)
    }

    // MARK: Hot key

    private func applyHotKey() {
        guard dock.hotkey != registeredHotKey else { return }
        if let hotKeyID { HotKeyCenter.shared.unregister(hotKeyID); self.hotKeyID = nil }
        registeredHotKey = dock.hotkey
        // One registration per dock, however many screens it is on.
        let isPrimary = target == .dockDisplay || NSScreen.screens.first?.displayID.map { target == .display($0) } == true
        guard let spec = dock.hotkey, isPrimary else { return }
        hotKeyID = HotKeyCenter.shared.register(spec) { NotificationCenter.default.post(name: .dawckToggleDock, object: spec) }
    }

    func toggleFromHotKey() {
        if presence == .shown {
            revealed = false
            forcedHidden = true
        } else {
            forcedHidden = false
            revealed = true
            collapsedByIdle = false
        }
        updatePresence(animated: true)
    }

    func showForced() {
        forcedHidden = false
        updatePresence(animated: true)
    }

    // MARK: Clicks

    func dockView(_ view: DockView, didClick tile: TileModel, rect: NSRect) {
        guard !isEditing else { return }
        let item = tile.item
        switch item.kind {
        case .file:
            if item.isDirectory { present(tile, rect: rect) } else { open(tile) }
        case .website:
            pulse(item.id)
            ActionRunner.openWebsite(item) { [weak self] failure in
                if let failure { self?.toast(failure.errorDescription ?? "Couldn't open that website.", near: item.id) }
            }
        case .action:
            runAction(item)
        case .tray, .group:
            present(tile, rect: rect)
        case .widget:
            widgetClick(tile, rect: rect)
        case .trash:
            NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash"))
        case .separator:
            break
        }
    }

    func dockViewDidClickPill(_ view: DockView) {
        collapsedByIdle = false
        updatePresence(animated: true)
    }

    func dockView(_ view: DockView, scrolled tile: TileModel, delta: CGFloat) {
        guard tile.item.kind == .widget, tile.item.widget == .volume else { return }
        WidgetHub.shared.adjustVolume(by: Double(max(-20, min(20, delta))) / 100)
    }

    func dockView(_ view: DockView, remove id: UUID) {
        guard let tile = view.tileModel(id) else { return }
        remove(tile.item)
    }

    private func remove(_ item: DockItem) {
        switch item.origin {
        case .own:
            env.docks.removeItem(item.id, from: dockID)
        case .pinned(let index):
            SystemDockEditor.removePinned(path: item.kind == .separator ? nil : item.path, at: index)
        case .other(let index):
            SystemDockEditor.removeOther(path: item.path, at: index)
        case .running:
            if let id = item.bundleIdentifier {
                env.docks.mutate(dockID) { if !$0.hiddenBundleIDs.contains(id) { $0.hiddenBundleIDs.append(id) } }
            }
        case .synthetic:
            break
        }
    }

    func dockView(_ view: DockView, hover tile: TileModel?, screenRect: NSRect?) {
        labelWork?.cancel()
        guard let tile, let rect = screenRect, tile.item.kind != .separator, popover == nil, !dock.showsLabels else {
            labelWork = nil
            HoverLabel.label.hide()
            return
        }
        var name = tile.item.displayName
        if tile.item.needsApproval { name += " — needs approval" }
        let dark = content.surface.look.dark
        // The bubble follows once the pointer settles, never tile by tile: a
        // sweep crosses a dozen tiles, and moving (and resizing) a window for
        // each is work nobody sees that costs frames everybody does.
        let showing = HoverLabel.label.isVisible && HoverLabel.label.alphaValue > 0.5
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let target = self.content.visualRect(of: tile.id).map { self.content.screenRect(fromViewRect: $0) } ?? rect
            HoverLabel.label.show(name, near: target, edge: self.dock.edge, dark: dark)
        }
        labelWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (showing ? 0.07 : 0.14), execute: work)
    }

    // MARK: Opening

    /// A running app gets the same "reopen" the real Dock sends, so an app with
    /// no windows opens one; a launching app bounces until it is up.
    private func open(_ tile: TileModel) {
        let item = tile.item
        guard item.isApp else {
            NSWorkspace.shared.open(item.url)
            return
        }
        if !tile.isRunning, dock.bouncesOnLaunch {
            launching.insert(item.id)
            requestRefresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                if self?.launching.remove(item.id) != nil { self?.requestRefresh() }
            }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: item.url, configuration: configuration) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                // Keep bouncing a moment longer: the app's first window is what finishes a launch.
                DispatchQueue.main.asyncAfter(deadline: .now() + (error == nil ? 0.6 : 0)) {
                    if self.launching.remove(item.id) != nil { self.requestRefresh() }
                }
                if let error { self.toast("Couldn't open \(item.displayName): \(error.localizedDescription)", near: item.id) }
            }
        }
    }

    private func pulse(_ id: UUID) {
        guard let host = content.tiles[id]?.host else { return }
        let animation = CAKeyframeAnimation(keyPath: "transform.scale")
        animation.values = [1, 0.9, 1.06, 1]
        animation.keyTimes = [0, 0.3, 0.7, 1]
        animation.duration = 0.32
        animation.isAdditive = false
        host.add(animation, forKey: "pulse")
    }

    private func runAction(_ item: DockItem) {
        guard item.isTrusted else {
            let alert = NSAlert()
            alert.messageText = "Run this action?"
            alert.informativeText = "It came from an imported profile and hasn't been approved yet.\n\n\(item.actionType.label): \(String(item.actionPayload.prefix(300)))"
            alert.addButton(withTitle: "Approve and Run")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            env.docks.trust(item.id, in: dockID)
            var trusted = item
            trusted.isTrusted = true
            runAction(trusted)
            return
        }
        pulse(item.id)
        ActionRunner.run(item) { [weak self] failure in
            guard let failure else { return }
            self?.toast(failure.errorDescription ?? "That action failed.", near: item.id)
        }
    }

    private func widgetClick(_ tile: TileModel, rect: NSRect) {
        let hub = WidgetHub.shared
        let options = tile.item.widgetOptions
        switch tile.item.widget {
        case .timer: hub.toggleStopwatch()
        case .countdown: hub.toggleCountdown(minutes: options.countdownMinutes)
        case .caffeine: hub.toggleCaffeine()
        case .keyboardLayout: hub.cycleKeyboardLayout()
        case .nowPlaying: hub.playPause()
        case .volume: hub.toggleMute()
        case .audioOutput: showAudioMenu(near: rect)
        case .calendar: present(tile, rect: rect)
        case .ip:
            if let text = hub.copyIPToPasteboard(mode: options.ipMode) { toast("Copied \(text)", near: tile.id) }
        case .date: openApp("/System/Applications/Calendar.app")
        case .cpu, .memory, .gpu, .network, .disk, .thermal: openApp("/System/Applications/Utilities/Activity Monitor.app")
        case .battery, .peripherals:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) }
        case .weather: openApp("/System/Applications/Weather.app")
        case .clock, .analogClock, .worldClock: openApp("/System/Applications/Clock.app")
        }
    }

    private func openApp(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
    }

    private func showAudioMenu(near rect: NSRect) {
        let devices = AudioDevices.shared
        devices.refresh()
        let menu = NSMenu()
        menu.addHeader("Sound Output")
        for device in devices.outputs {
            menu.add(device.name, state: device.isDefault ? .on : .off) { devices.select(device) }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: rect.midX, y: rect.midY), in: content)
    }

    func toast(_ text: String, near id: UUID?) {
        let rect = id.flatMap { content.visualRect(of: $0) }.map { content.screenRect(fromViewRect: $0) }
            ?? content.screenRect(fromViewRect: content.metrics.plateRect)
        HoverLabel.toast.show(text, near: rect, edge: dock.edge, dark: content.surface.look.dark, lifetime: 4)
    }

    // MARK: Popovers

    private func popoverContent(for tile: TileModel) -> AnyView {
        let item = tile.item
        let id = dockID
        let docks = env.docks
        switch item.kind {
        case .tray:
            return AnyView(TrayPopoverView(item: item) { updated in docks.replaceItem(updated, in: id) })
        case .group:
            return AnyView(GroupPopoverView(paths: item.memberPaths) { url in NSWorkspace.shared.open(url) })
        case .widget:
            return AnyView(CalendarPopoverView())
        default:
            let isOwn = item.origin == .own
            return AnyView(FolderBrowserView(folderURL: item.url, options: item.folderOptions, onOptionsChange: { options in
                guard isOwn else { return }
                var updated = item
                updated.folderOptions = options
                docks.replaceItem(updated, in: id)
            }, onOpen: { url in NSWorkspace.shared.open(url) }))
        }
    }

    private func present(_ tile: TileModel, rect: NSRect) {
        if popoverTile == tile.id { dismissPopover(); return }
        dismissPopover()
        HoverLabel.label.hide()
        let host = NSHostingController(rootView: popoverContent(for: tile))
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentViewController = host
        pop.show(relativeTo: rect, of: content, preferredEdge: dock.edge.popoverEdge)
        popover = pop
        popoverHost = host
        popoverTile = tile.id
        cancelRetreat()
    }

    private func refreshPopover(for tile: TileModel) {
        guard tile.item.kind == .tray || tile.item.kind == .group else { return }
        popoverHost?.rootView = popoverContent(for: tile)
    }

    func dismissPopover() {
        popover?.close()
        popover = nil
        popoverHost = nil
        popoverTile = nil
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        popoverHost = nil
        popoverTile = nil
        scheduleRetreat()
    }

    // MARK: Drops

    func dockView(_ view: DockView, perform intent: DropIntent, urls: [URL], copy: Bool) -> Bool {
        switch intent {
        case .open(let id):
            guard let tile = view.tileModel(id) else { return false }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open(urls, withApplicationAt: tile.item.url, configuration: configuration) { [weak self] _, error in
                guard let error else { return }
                DispatchQueue.main.async { self?.toast("Couldn't open that with \(tile.item.displayName): \(error.localizedDescription)", near: id) }
            }
            return true
        case .moveInto(let id):
            guard let tile = view.tileModel(id) else { return false }
            return move(urls, into: tile.item.url, copy: copy, near: id)
        case .stash(let id):
            guard var item = view.tileModel(id)?.item else { return false }
            for url in urls where url.isFileURL && !item.memberPaths.contains(url.path) && item.memberPaths.count < 500 {
                if item.kind == .group, !url.path.hasSuffix(".app") { continue }
                item.memberPaths.append(url.path)
            }
            env.docks.replaceItem(item, in: dockID)
            return true
        case .trash:
            NSWorkspace.shared.recycle(urls.filter(\.isFileURL)) { [weak self] _, error in
                guard let error else { return }
                DispatchQueue.main.async { self?.toast("Couldn't move that to the Trash: \(error.localizedDescription)", near: nil) }
            }
            return true
        case .pin(let index):
            pin(urls, at: index, in: view)
            return true
        case .reorder(let id, let index):
            reorder(id, to: index, in: view)
            return true
        }
    }

    private func newItems(for urls: [URL]) -> [DockItem] {
        urls.map { url in url.isFileURL ? DockItem(path: url.path) : .website(url.absoluteString) }
    }

    /// The tiles as the drop index counts them: in order, without the one in the air.
    private func others(in view: DockView) -> [TileModel] {
        (lastModel?.tiles ?? []).filter { $0.id != view.draggingID }
    }

    private func pin(_ urls: [URL], at index: Int, in view: DockView) {
        guard dock.contentMode == .systemDock else {
            env.docks.insertItems(newItems(for: urls), at: ownIndex(before: index, in: view), in: dockID)
            return
        }
        let tiles = others(in: view)
        let before = tiles.prefix(index)
        let appRegionEnd = tiles.firstIndex { if case .pinned = $0.item.origin { return false }; return $0.item.origin != .running } ?? tiles.count
        let apps = urls.filter { $0.isFileURL && $0.path.hasSuffix(".app") }.map(\.path)
        if !apps.isEmpty {
            let pinnedBefore = before.filter { if case .pinned = $0.item.origin { return true }; return false }.count
            SystemDockEditor.pin(appPaths: apps, at: index <= appRegionEnd ? pinnedBefore : nil)
        }
        let rest = urls.filter { !($0.isFileURL && $0.path.hasSuffix(".app")) }
        guard !rest.isEmpty else { return }
        if index <= appRegionEnd, rest.allSatisfy(\.isFileURL) {
            SystemDockEditor.addOthers(paths: rest.map(\.path))
        } else {
            env.docks.insertItems(newItems(for: rest), at: ownIndex(before: index, in: view), in: dockID)
        }
    }

    /// How many of the user's own tiles come before a drop index.
    private func ownIndex(before index: Int, in view: DockView) -> Int {
        guard dock.contentMode != .manual else { return index }
        let ownIDs = Set(dock.items.map(\.id))
        return others(in: view).prefix(index).filter { ownIDs.contains($0.id) }.count
    }

    private func reorder(_ id: UUID, to index: Int, in view: DockView) {
        guard let item = lastModel?.tiles.first(where: { $0.id == id })?.item else { return }
        let before = others(in: view).prefix(index)
        switch item.origin {
        case .own:
            let target = before.filter { $0.item.origin == .own }.count
            env.docks.mutate(dockID) { dock in
                guard let source = dock.items.firstIndex(where: { $0.id == id }) else { return }
                let moving = dock.items.remove(at: source)
                // The own tiles shown don't include the Trash, which always sits last.
                let shownOwn = dock.items.enumerated().filter { $0.element.kind != .trash || self.dock.contentMode != .systemDock }
                let position = target < shownOwn.count ? shownOwn[target].offset : dock.items.count
                dock.items.insert(moving, at: min(position, dock.items.count))
            }
        case .pinned(let source):
            let target = before.filter { if case .pinned = $0.item.origin { return true }; return false }.count
            SystemDockEditor.move(.apps, path: item.kind == .separator ? nil : item.path, from: source, toFinalIndex: target)
        case .other(let source):
            let target = before.filter { if case .other = $0.item.origin { return true }; return false }.count
            SystemDockEditor.move(.others, path: item.path, from: source, toFinalIndex: target)
        case .running:
            // Dragging a running app among the kept ones keeps it in the Dock.
            let tiles = others(in: view)
            let appRegionEnd = tiles.firstIndex { if case .pinned = $0.item.origin { return false }; return true } ?? tiles.count
            guard index <= appRegionEnd else { return }
            let target = before.filter { if case .pinned = $0.item.origin { return true }; return false }.count
            SystemDockEditor.pin(appPaths: [item.path], at: target)
        case .synthetic:
            break
        }
    }

    private func move(_ urls: [URL], into folder: URL, copy: Bool, near id: UUID) -> Bool {
        let manager = FileManager.default
        var moved = false
        for url in urls where url.isFileURL {
            let source = url.standardizedFileURL
            let destinationFolder = folder.standardizedFileURL
            if source == destinationFolder || destinationFolder.path.hasPrefix(source.path + "/") { continue }
            if source.deletingLastPathComponent() == destinationFolder { continue }
            var destination = destinationFolder.appendingPathComponent(url.lastPathComponent)
            var counter = 2
            while manager.fileExists(atPath: destination.path) {
                let base = url.deletingPathExtension().lastPathComponent
                let name = url.pathExtension.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(url.pathExtension)"
                destination = destinationFolder.appendingPathComponent(name)
                counter += 1
            }
            do {
                if copy { try manager.copyItem(at: url, to: destination) } else { try manager.moveItem(at: url, to: destination) }
                moved = true
            } catch {
                toast("Couldn't \(copy ? "copy" : "move") \(url.lastPathComponent): \(error.localizedDescription)", near: id)
            }
        }
        return moved
    }

    // MARK: Menus

    private var canEditTiles: Bool { dock.allowsTileEditing && (isEditing || !dock.isLocked) }

    func dockView(_ view: DockView, menuFor tile: TileModel?, rect: NSRect) -> NSMenu? {
        let menu = NSMenu()
        if let tile {
            tileMenu(menu, for: tile, rect: rect)
            if !menu.items.isEmpty { menu.addItem(.separator()) }
        }
        plateMenu(menu)
        return menu
    }

    private func tileMenu(_ menu: NSMenu, for tile: TileModel, rect: NSRect) {
        let item = tile.item
        guard item.kind != .separator else {
            if canEditTiles, item.origin != .synthetic {
                menu.add("Remove Spacer", symbol: "minus.circle") { [weak self] in self?.remove(item) }
            }
            return
        }
        menu.addHeader(item.displayName)
        switch item.kind {
        case .file:
            if item.isApp, tile.isRunning, let bundleID = item.bundleIdentifier {
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                menu.add("Show", symbol: "macwindow") { apps.forEach { $0.activate(options: [.activateAllWindows]) } }
                menu.add("Hide", symbol: "eye.slash") { apps.forEach { $0.hide() } }
                menu.add("Quit", symbol: "xmark.circle") { apps.forEach { $0.terminate() } }
            } else {
                menu.add(item.isDirectory ? "Open Folder" : "Open", symbol: "arrow.up.forward.app") { [weak self] in
                    if item.isDirectory { NSWorkspace.shared.open(item.url) } else { self?.open(tile) }
                }
            }
            menu.add("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            if item.isDirectory, item.origin == .own { folderMenu(menu, item: item) }
            systemDockMenu(menu, item: item)
        case .website:
            menu.add("Open", symbol: "safari") { ActionRunner.openWebsite(item) }
            menu.add("Copy Address", symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.websiteURL?.absoluteString ?? item.webURL, forType: .string)
            }
            menu.add("Fetch Icon Again", symbol: "arrow.clockwise") { WebsiteIcons.shared.refetch(item) }
        case .action:
            menu.add(item.isTrusted ? "Run" : "Review and Run…", symbol: "play.fill") { [weak self] in self?.runAction(item) }
        case .tray:
            menu.add("Open Tray", symbol: "tray") { [weak self] in self?.present(tile, rect: rect) }
            menu.add("Empty Tray", symbol: "tray.and.arrow.up", enabled: !item.memberPaths.isEmpty) { [weak self] in
                guard let self else { return }
                var updated = item
                updated.memberPaths.removeAll()
                self.env.docks.replaceItem(updated, in: self.dockID)
            }
        case .group:
            menu.add("Show Apps", symbol: "square.grid.2x2") { [weak self] in self?.present(tile, rect: rect) }
            menu.add("Open All", symbol: "arrow.up.forward.app") { item.memberPaths.forEach { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) } }
        case .trash:
            menu.add("Open Trash", symbol: "trash") { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")) }
            menu.add("Empty Trash…", symbol: "trash.slash", enabled: tile.isFull) { [weak self] in self?.confirmEmptyTrash() }
        case .widget:
            widgetMenu(menu, for: tile, rect: rect)
        case .separator:
            break
        }
        if item.origin == .own, canEditTiles {
            menu.addItem(.separator())
            if [.widget, .website, .action].contains(item.kind) || item.isApp {
                menu.add("Edit Tile…", symbol: "slider.horizontal.3") { [weak self] in
                    guard let self else { return }
                    SettingsWindowController.shared.show(dock: self.dockID, item: item.id)
                }
            }
            if item.kind == .widget {
                menu.add(item.widgetOptions.wide ? "Make Square" : "Make Wide", symbol: "rectangle.expand.vertical") { [weak self] in
                    guard let self else { return }
                    var updated = item
                    updated.widgetOptions.wide.toggle()
                    self.env.docks.replaceItem(updated, in: self.dockID)
                }
            }
            menu.add("Remove from \(dock.name)", symbol: "minus.circle") { [weak self] in self?.remove(item) }
        }
    }

    /// Keep and remove, for tiles that belong to the real Dock.
    private func systemDockMenu(_ menu: NSMenu, item: DockItem) {
        switch item.origin {
        case .pinned:
            menu.addItem(.separator())
            menu.add("Remove from Dock", symbol: "minus.circle") { [weak self] in self?.remove(item) }
        case .other:
            menu.addItem(.separator())
            menu.add("Remove from Dock", symbol: "minus.circle") { [weak self] in self?.remove(item) }
        case .running:
            menu.addItem(.separator())
            menu.add("Keep in Dock", symbol: "pin") { SystemDockEditor.pin(appPaths: [item.path]) }
        case .own, .synthetic:
            break
        }
    }

    private func folderMenu(_ menu: NSMenu, item: DockItem) {
        let options = menu.addSubmenu("View As", symbol: "square.grid.2x2")
        for layout in FolderLayout.allCases {
            options.add(layout.label, symbol: layout.symbol, state: item.folderOptions.layout == layout ? .on : .off) { [weak self] in
                self?.setFolderOptions(item) { $0.layout = layout }
            }
        }
        options.addItem(.separator())
        for sort in FolderSort.allCases {
            options.add("Sort by \(sort.label)", state: item.folderOptions.sort == sort ? .on : .off) { [weak self] in
                self?.setFolderOptions(item) { $0.sort = sort }
            }
        }
        options.addItem(.separator())
        options.add("Show Hidden Files", state: item.folderOptions.showsHidden ? .on : .off) { [weak self] in
            self?.setFolderOptions(item) { $0.showsHidden.toggle() }
        }
        options.add("Show Previews", state: item.folderOptions.showsPreviews ? .on : .off) { [weak self] in
            self?.setFolderOptions(item) { $0.showsPreviews.toggle() }
        }
    }

    private func widgetMenu(_ menu: NSMenu, for tile: TileModel, rect: NSRect) {
        let hub = WidgetHub.shared
        let options = tile.item.widgetOptions
        switch tile.item.widget {
        case .timer:
            menu.add(tile.widget?.symbol == "pause.fill" ? "Pause" : "Start", symbol: "playpause") { hub.toggleStopwatch() }
            menu.add("Reset", symbol: "arrow.counterclockwise") { hub.resetStopwatch() }
        case .countdown:
            menu.add(tile.widget?.symbol == "pause.fill" ? "Pause" : "Start", symbol: "playpause") { hub.toggleCountdown(minutes: options.countdownMinutes) }
            menu.add("Reset", symbol: "arrow.counterclockwise") { hub.resetCountdown() }
        case .caffeine:
            menu.add(hub.isCaffeinated ? "Allow Sleep" : "Keep Awake", symbol: "cup.and.saucer") { hub.toggleCaffeine() }
        case .nowPlaying:
            menu.add("Play / Pause", symbol: "playpause") { hub.playPause() }
            menu.add("Next Track", symbol: "forward.fill") { hub.nowPlayingCommand("next track") }
            menu.add("Previous Track", symbol: "backward.fill") { hub.nowPlayingCommand("previous track") }
        case .volume:
            menu.add("Mute / Unmute", symbol: "speaker.slash") { hub.toggleMute() }
        case .audioOutput:
            AudioDevices.shared.refresh()
            for device in AudioDevices.shared.outputs {
                menu.add(device.name, state: device.isDefault ? .on : .off) { AudioDevices.shared.select(device) }
            }
        case .keyboardLayout:
            menu.add("Next Input Source", symbol: "globe") { hub.cycleKeyboardLayout() }
        case .ip:
            menu.add("Copy Address", symbol: "doc.on.doc") { [weak self] in
                if let text = hub.copyIPToPasteboard(mode: options.ipMode) { self?.toast("Copied \(text)", near: tile.id) }
            }
        case .calendar:
            menu.add("Show Month", symbol: "calendar") { [weak self] in self?.present(tile, rect: rect) }
        case .cpu, .memory, .gpu, .network, .disk, .thermal:
            menu.add("Open Activity Monitor", symbol: "waveform.path.ecg") { [weak self] in self?.openApp("/System/Applications/Utilities/Activity Monitor.app") }
        default:
            break
        }
    }

    private func setFolderOptions(_ item: DockItem, _ change: (inout FolderOptions) -> Void) {
        var updated = item
        change(&updated.folderOptions)
        env.docks.replaceItem(updated, in: dockID)
    }

    private func confirmEmptyTrash() {
        let alert = NSAlert()
        alert.messageText = "Empty the Trash?"
        alert.informativeText = "Items in the Trash will be deleted for good. This can't be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSAppleScript(source: "tell application \"Finder\" to empty the trash")?.executeAndReturnError(nil)
    }

    private func plateMenu(_ menu: NSMenu) {
        let id = dockID
        let docks = env.docks
        if dock.allowsTileEditing {
            menu.add(isEditing ? "Done Editing" : "Edit Dock", symbol: isEditing ? "checkmark.circle" : "pencil") { [weak self] in
                guard let self else { return }
                self.isEditing.toggle()
                if self.isEditing { self.cancelRetreat() }
                self.requestRefresh()
            }
            if canEditTiles { addMenu(menu) }
            menu.add(dock.isLocked ? "Unlock Dock" : "Lock Dock", symbol: dock.isLocked ? "lock.open" : "lock") {
                docks.mutate(id) { $0.isLocked.toggle() }
            }
        }
        menu.addItem(.separator())
        if dock.replacesSystemDock {
            menu.add("Desktop & Dock Settings…", symbol: "dock.rectangle") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") { NSWorkspace.shared.open(url) }
            }
        } else {
            menu.add("Hide Dock", symbol: "eye.slash") { [weak self] in
                self?.forcedHidden = true
                self?.updatePresence(animated: true)
            }
        }
        menu.add("Dock Settings…", symbol: "gearshape") { [weak self] in self?.env.openSettings(self?.dockID) }
    }

    private func addMenu(_ menu: NSMenu) {
        let id = dockID
        let docks = env.docks
        let add = menu.addSubmenu("Add", symbol: "plus")
        add.add("App or Folder…", symbol: "folder.badge.plus") { [weak self] in self?.chooseItems() }
        add.add("Website…", symbol: "globe") { [weak self] in self?.promptForWebsite() }
        let links = add.addSubmenu("Deep Link", symbol: "link")
        for category in DeepLinkPreset.Category.allCases {
            links.addHeader(category.rawValue)
            for preset in DeepLinkPreset.all where preset.category == category {
                links.add(preset.name, symbol: preset.symbol) { docks.appendItem(preset.item, to: id) }
            }
        }
        links.addItem(.separator())
        links.add("Custom Link or Script…", symbol: "slider.horizontal.3") { SettingsWindowController.shared.show(dock: id, adding: .action) }
        let widgets = add.addSubmenu("Widget", symbol: "square.grid.2x2")
        for category in DockWidgetKind.Category.allCases {
            widgets.addHeader(category.rawValue)
            for kind in DockWidgetKind.allCases where kind.category == category {
                widgets.add(kind.label, symbol: kind.symbol) { docks.appendItem(.widget(kind), to: id) }
            }
        }
        add.addItem(.separator())
        add.add("Spacer", symbol: "space") { docks.appendItem(DockItem(kind: .separator), to: id) }
        add.add("File Tray", symbol: "tray") { docks.appendItem(DockItem(kind: .tray), to: id) }
        add.add("App Group", symbol: "square.stack.3d.up") { docks.appendItem(DockItem(kind: .group), to: id) }
        if !dock.items.contains(where: { $0.kind == .trash }) {
            add.add("Trash", symbol: "trash") { docks.appendItem(DockItem(kind: .trash), to: id) }
        }
    }

    private func chooseItems() {
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = true
        open.allowsMultipleSelection = true
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        open.begin { [weak self] response in
            guard let self, response == .OK else { return }
            if self.dock.contentMode == .systemDock {
                let apps = open.urls.filter { $0.path.hasSuffix(".app") }.map(\.path)
                if !apps.isEmpty { SystemDockEditor.pin(appPaths: apps) }
                let rest = open.urls.filter { !$0.path.hasSuffix(".app") }
                self.env.docks.insertItems(rest.map { DockItem(path: $0.path) }, at: self.dock.items.count, in: self.dockID)
            } else {
                self.env.docks.insertItems(open.urls.map { DockItem(path: $0.path) }, at: self.dock.items.count, in: self.dockID)
            }
        }
    }

    private func promptForWebsite() {
        let alert = NSAlert()
        alert.messageText = "Add a Website"
        alert.informativeText = "Type an address. Dawck fetches the site's icon once."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "github.com"
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let url = DockItem.normalizedWebURL(field.stringValue) else {
            toast("That doesn't look like a web address.", near: nil)
            return
        }
        env.docks.appendItem(.website(url.absoluteString), to: dockID)
    }
}

extension Notification.Name {
    /// Posted with a dock's `HotKeySpec`; every controller for that dock toggles.
    static let dawckToggleDock = Notification.Name("DawckToggleDock")
}
