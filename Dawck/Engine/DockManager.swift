import AppKit
import Combine

/// Owns a controller for every enabled dock (one per display for docks shown
/// on every screen) and keeps them in step with the stores.
final class DockManager {
    private struct Key: Hashable {
        let dock: UUID
        let target: DockScreenTarget
    }

    private let docks: DockStore
    private let styles: StyleStore
    private let environment: DockEnvironment
    private var controllers: [Key: DockController] = [:]
    private var applied: [Key: (dock: Dock, style: DockStyle)] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var screenWork: DispatchWorkItem?
    private var wantsRunningApps = false
    private var wantsSpaces = false
    private var wantsSystemDock = false

    init(docks: DockStore, styles: StyleStore, openSettings: @escaping (UUID?) -> Void) {
        self.docks = docks
        self.styles = styles
        environment = DockEnvironment(docks: docks, styles: styles, openSettings: openSettings)
        reconcile()

        docks.$docks.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcile() }.store(in: &cancellables)
        styles.$current.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcile() }.store(in: &cancellables)
        styles.$saved.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcile() }.store(in: &cancellables)
        RunningApps.shared.$running.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshAll() }.store(in: &cancellables)
        RunningApps.shared.$onCurrentSpace.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshAll() }.store(in: &cancellables)
        SystemDockReader.shared.$pinned.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshAll() }.store(in: &cancellables)
        SystemDockReader.shared.$others.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshAll() }.store(in: &cancellables)

        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged(delay: 1.2)
        })
        observers.append(NotificationCenter.default.addObserver(forName: .dawckToggleDock, object: nil, queue: .main) { [weak self] note in
            guard let spec = note.object as? HotKeySpec else { return }
            self?.controllers.values.filter { $0.dock.hotkey == spec }.forEach { $0.toggleFromHotKey() }
        })
    }

    deinit {
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        controllers.values.forEach { $0.teardown() }
    }

    func controllers(for dockID: UUID) -> [DockController] {
        controllers.filter { $0.key.dock == dockID }.map { $0.value }
    }

    /// Brings back a dock hidden from its menu or shortcut.
    func show(_ dockID: UUID) { controllers(for: dockID).forEach { $0.showForced() } }

    private func targets(for dock: Dock) -> [DockScreenTarget] {
        guard dock.showsOnAllScreens else { return [.dockDisplay] }
        let screens = NSScreen.screens.compactMap(\.displayID).map(DockScreenTarget.display)
        return screens.isEmpty ? [.dockDisplay] : screens
    }

    private func reconcile() {
        let enabled = docks.docks.filter(\.isEnabled)
        var wanted: [Key: Dock] = [:]
        for dock in enabled {
            for target in targets(for: dock) { wanted[Key(dock: dock.id, target: target)] = dock }
        }
        for (key, controller) in controllers where wanted[key] == nil {
            controller.teardown()
            controllers[key] = nil
            applied[key] = nil
        }
        for (key, dock) in wanted {
            let style = styles.style(for: dock.styleID)
            if let controller = controllers[key] {
                if let last = applied[key], last.dock == dock, last.style == style { continue }
                controller.update(dock: dock, style: style)
            } else {
                controllers[key] = DockController(dock: dock, target: key.target, style: style, env: environment)
            }
            applied[key] = (dock, style)
        }
        updateServices(enabled)
    }

    private func refreshAll() { controllers.values.forEach { $0.requestRefresh() } }

    private func updateServices(_ docks: [Dock]) {
        let running = docks.contains { $0.contentMode.needsRunningApps || $0.showsRunningIndicators || $0.dimsNonRunningApps }
        let spaces = docks.contains { $0.contentMode == .currentSpace }
        if running != wantsRunningApps || spaces != wantsSpaces {
            if wantsRunningApps { RunningApps.shared.stop(trackingSpaces: wantsSpaces) }
            if running { RunningApps.shared.start(trackingSpaces: spaces) }
            wantsRunningApps = running
            wantsSpaces = spaces
        }
        let system = docks.contains { $0.contentMode == .systemDock }
        if system != wantsSystemDock {
            wantsSystemDock = system
            system ? SystemDockReader.shared.start() : SystemDockReader.shared.stop()
        }
    }

    private func screensChanged(delay: TimeInterval = 0.3) {
        screenWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reconcile()
            self.controllers.values.forEach { $0.reposition(); $0.requestRefresh() }
        }
        screenWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
