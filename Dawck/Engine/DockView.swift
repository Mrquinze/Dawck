import AppKit
import QuartzCore

/// Everything a dock view draws, as one value; the view diffs it against the
/// previous one and touches only what changed.
struct DockRenderModel: Equatable {
    var dock: Dock
    var style: DockStyle
    var tiles: [TileModel]
    var isEditing = false
    var systemIsDark = true
    /// Tiles can be rearranged and files pinned here.
    var acceptsEdits = true
}

/// What dropping the current drag would do.
enum DropIntent: Equatable {
    case open(tile: UUID)
    case moveInto(tile: UUID)
    case stash(tile: UUID)
    case trash
    case pin(index: Int)
    case reorder(tile: UUID, index: Int)
}

protocol DockViewDelegate: AnyObject {
    func dockView(_ view: DockView, didClick tile: TileModel, rect: NSRect)
    func dockView(_ view: DockView, menuFor tile: TileModel?, rect: NSRect) -> NSMenu?
    func dockView(_ view: DockView, hover tile: TileModel?, screenRect: NSRect?)
    func dockView(_ view: DockView, perform intent: DropIntent, urls: [URL], copy: Bool) -> Bool
    func dockView(_ view: DockView, remove tile: UUID)
    func dockViewDidClickPill(_ view: DockView)
    func dockView(_ view: DockView, scrolled tile: TileModel, delta: CGFloat)
}

/// A view that only hosts layers; clicks fall through to the dock view.
final class LayerHostView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The inside of a dock: a plate and a row of tile layers.
///
/// The plate is drawn once; each tile is a layer that already exists; hovering
/// computes positions in microseconds and writes them to the layers. A display
/// link runs only while magnification eases in or out, so a dock at rest, or
/// hovered without moving, costs nothing.
final class DockView: NSView {
    weak var delegate: DockViewDelegate?

    private(set) var model: DockRenderModel
    private(set) var metrics: DockMetrics

    let surface: PlateView
    private var pillSurface: PlateView?
    private let pillGlyph = CALayer()
    let tilesHost = LayerHostView(frame: .zero)
    private let placeholder = CATextLayer()
    private let dropRing = CAShapeLayer()
    private let insertionMarker = CAShapeLayer()

    var tiles: [UUID: TileLayer] = [:]
    private(set) var context: TileContext
    private var liveStamp = 0

    private var pointer: CGPoint?
    private var pointerM: CGFloat = 0
    private var strength: CGFloat = 0
    private var strengthTarget: CGFloat = 0
    private var velocity: CGFloat = 0
    private var link: CADisplayLink?
    private var lastLinkTime: CFTimeInterval = 0
    private var pointerDirty = false
    private var lightTarget: CGPoint?
    private(set) var layoutTiles: [DockLayout.Tile] = []
    private(set) var layoutIDs: [UUID] = []
    private var hoverID: UUID?

    // Drag and drop
    var draggingID: UUID?
    var insertionIndex: Int?
    var highlightedTile: UUID?
    var mouseDownTile: UUID?
    var currentIntent: DropIntent?
    var mouseDownPoint: CGPoint = .zero
    var didStartDrag = false

    private(set) var isCollapsed = false
    /// Previews track the pointer themselves.
    var tracksPointerLocally = false
    private var trackingArea: NSTrackingArea?

    init(model: DockRenderModel, metrics: DockMetrics, backdrop: PlateView.Backdrop = .behindWindow) {
        self.model = model
        self.metrics = metrics
        let plate = PlateView(style: model.style, backdrop: backdrop)
        surface = plate
        context = DockView.makeContext(model: model, metrics: metrics, look: plate.look, scale: 2, stamp: 0)
        super.init(frame: NSRect(origin: .zero, size: metrics.windowSize))
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(surface)
        addSubview(tilesHost)

        placeholder.alignmentMode = .center
        placeholder.isHidden = true
        tilesHost.layer?.addSublayer(placeholder)
        for shape in [dropRing, insertionMarker] {
            shape.fillColor = nil
            shape.opacity = 0
            tilesHost.layer?.addSublayer(shape)
        }
        dropRing.strokeColor = NSColor.controlAccentColor.cgColor
        dropRing.lineWidth = 2.5
        insertionMarker.strokeColor = NSColor.controlAccentColor.cgColor
        insertionMarker.lineWidth = 3
        insertionMarker.lineCap = .round

        registerForDraggedTypes([.fileURL, DockPasteboard.tileType])
        apply(model: model, metrics: metrics)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { link?.invalidate() }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    // MARK: Metrics

    static func tileLength(_ item: DockItem, base: CGFloat, gap: CGFloat, horizontal: Bool) -> CGFloat {
        if item.kind == .separator { return max(8, base * 0.3) }
        if item.isWide && horizontal { return base * 2 + gap }
        return base
    }

    static func makeMetrics(model: DockRenderModel, screenLength: CGFloat?) -> DockMetrics {
        let dock = model.dock
        let base = CGFloat(dock.tileSize)
        let widths = model.tiles.map { tileLength($0.item, base: base, gap: dock.gap, horizontal: dock.edge.isHorizontal) }
        let row = widths.isEmpty ? 0 : widths.reduce(0, +) + CGFloat(widths.count - 1) * dock.gap
        let magnifies = dock.hoverStyle == .magnify && dock.magnificationEnabled
        let maxTile = magnifies ? max(CGFloat(dock.magnifiedTileSize), base) : base
        var lift: CGFloat = 6
        switch dock.hoverStyle {
        case .lift: lift += base * 0.26
        case .tilt: lift += base * 0.12
        case .glow: lift += base * 0.3
        default: break
        }
        if model.isEditing { lift += 8 }
        let indicatorGutter: CGFloat = dock.showsRunningIndicators && dock.indicatorStyle.needsGutter ? 6 : 0
        let labelGutter: CGFloat = dock.showsLabels ? 14 : 0
        let stretch = dock.layoutMode == .stretch ? screenLength.map { $0 - 2 * CGFloat(dock.edgeMargin) } : nil
        return DockMetrics(edge: dock.edge, count: widths.count, tile: base, maxTile: maxTile, gap: dock.gap,
                           padding: CGFloat(model.style.padding), indicatorGutter: indicatorGutter, labelGutter: labelGutter,
                           shadowMargin: PlateView.margin(for: model.style), liftAllowance: lift,
                           minPlateLength: widths.isEmpty ? 200 : 0, stretchLength: stretch, restRowLength: row)
    }

    private static func makeContext(model: DockRenderModel, metrics: DockMetrics, look: StyleLook, scale: CGFloat, stamp: Int) -> TileContext {
        let dock = model.dock
        return TileContext(base: metrics.tile, maxSize: metrics.maxTile, scale: scale, look: look,
                           tileShape: model.style.tileShape, iconStyle: model.style.iconStyle,
                           indicatorStyle: dock.showsRunningIndicators ? dock.indicatorStyle : .none,
                           indicatorColor: dock.indicatorColor ?? look.indicator, dimsNonRunning: dock.dimsNonRunningApps,
                           showsLabels: dock.showsLabels, isEditing: model.isEditing, liveStamp: stamp)
    }

    private func lengths(_ tiles: [TileModel]) -> [CGFloat] {
        tiles.map { Self.tileLength($0.item, base: metrics.tile, gap: metrics.gap, horizontal: metrics.isHorizontal) }
    }

    // MARK: Applying a model

    func apply(model new: DockRenderModel, metrics newMetrics: DockMetrics) {
        model = new
        metrics = newMetrics
        surface.setStyle(new.style)
        context = Self.makeContext(model: new, metrics: newMetrics, look: surface.updateLook(), scale: scale, stamp: liveStamp)
        needsLayout = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        pillSurface?.setStyle(pillStyle(new.style))
        let ids = Set(new.tiles.map(\.id))
        for (id, tile) in tiles where !ids.contains(id) {
            tile.layers.forEach { $0.removeFromSuperlayer() }
            tiles[id] = nil
        }
        let now = Date()
        let tileLengths = lengths(new.tiles)
        for (index, tileModel) in new.tiles.enumerated() {
            let tile: TileLayer
            if let existing = tiles[tileModel.id] {
                tile = existing
            } else {
                tile = TileLayer(model: tileModel)
                tiles[tileModel.id] = tile
                for layer in tile.layers { tilesHost.layer?.insertSublayer(layer, below: placeholder) }
            }
            tile.update(tileModel, length: tileLengths[index], context: context, now: now)
            tile.minus.contents = TileArt.shared.minusBadge(pixels: Int(18 * scale))
            tile.minus.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
            tile.minus.contentsScale = scale
            tile.host.anchorPoint = metrics.tileAnchor
        }
        updatePlaceholder()
        layoutTilesNow()
    }

    func refreshLiveIcons() {
        liveStamp += 1
        context.liveStamp = liveStamp
        let now = Date()
        let tileLengths = lengths(model.tiles)
        for (index, tileModel) in model.tiles.enumerated() where TileLayer.isLiveIcon(tileModel.item) {
            tiles[tileModel.id]?.update(tileModel, length: tileLengths[index], context: context, now: now)
        }
    }

    private func updatePlaceholder() {
        let empty = model.tiles.isEmpty
        placeholder.isHidden = !empty || isCollapsed
        guard empty else { return }
        placeholder.string = "Drop apps, folders or links here"
        placeholder.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        placeholder.fontSize = 11
        placeholder.foregroundColor = context.foreground.withAlphaComponent(0.6).cgColor
        placeholder.contentsScale = scale
        placeholder.bounds = CGRect(x: 0, y: 0, width: max(metrics.plateLength - 16, 40), height: 16)
        placeholder.position = CGPoint(x: metrics.plateRect.midX, y: metrics.plateRect.midY)
        if !metrics.isHorizontal { placeholder.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1) } else { placeholder.transform = CATransform3DIdentity }
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        surface.frame = bounds
        surface.plateFrame = metrics.plateRect
        tilesHost.frame = bounds
        pillSurface?.frame = bounds
        pillSurface?.plateFrame = pillRect
        positionPillGlyph()
        dropRing.path = PlateShape.path(in: metrics.plateRect.insetBy(dx: -2, dy: -2),
                                        radius: model.style.resolvedCornerRadius(for: metrics.plateRect.size) + 2)
        layoutTilesNow()
    }

    private func layoutInput() -> (DockLayout.Input, [UUID]) {
        let active = model.tiles.filter { $0.id != draggingID }
        let widths = lengths(active)
        let row = widths.isEmpty ? 0 : widths.reduce(0, +) + CGFloat(widths.count - 1) * metrics.gap
        let leading = metrics.padding + max(0, (metrics.plateLength - row - 2 * metrics.padding) / 2)
        var input = DockLayout.Input(widths: widths, magnifies: active.map { $0.item.kind != .separator },
                                     base: metrics.tile, maxSize: metrics.maxTile, gap: metrics.gap, padding: leading,
                                     pointer: pointer == nil && draggingID == nil ? nil : pointerM, strength: strength)
        // Tiles may push past the plate's ends only as far as the plate can
        // stretch to follow them, padding included.
        input.endSlack = max(0, metrics.endOverflow - metrics.padding)
        input.plateLength = metrics.plateLength
        if let insertionIndex {
            input.gapIndex = min(insertionIndex, widths.count)
            input.gapWidth = metrics.tile
        }
        return (input, active.map(\.id))
    }

    func layoutTilesNow() {
        let (input, ids) = layoutInput()
        let geometry = DockLayout.compute(input)
        layoutTiles = geometry
        layoutIDs = ids
        updatePlateExtent(geometry)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let style = model.dock.hoverStyle
        let b = metrics.tile
        let indicatorCross = metrics.padding + metrics.labelGutter + metrics.indicatorGutter / 2
        // At rest, every tile sits on whole device pixels so icons stay crisp
        // on 1× displays; while magnifying, smooth sub-pixel motion wins.
        let atRest = strength < 0.001 && draggingID == nil
        let pixel = scale
        func snapped(_ p: CGPoint, size: CGSize, anchor: CGPoint) -> CGPoint {
            guard atRest else { return p }
            let originX = ((p.x - anchor.x * size.width) * pixel).rounded() / pixel
            let originY = ((p.y - anchor.y * size.height) * pixel).rounded() / pixel
            return CGPoint(x: originX + anchor.x * size.width, y: originY + anchor.y * size.height)
        }
        for (index, id) in ids.enumerated() {
            guard let tile = tiles[id], index < geometry.count else { continue }
            let g = geometry[index]
            if tile.model.item.kind == .separator {
                tile.layers.forEach { $0.isHidden = true }
                continue
            }
            tile.host.isHidden = false
            var transform = CATransform3DMakeScale(g.scale, g.scale, 1)
            switch style {
            case .lift:
                let amount = g.proximity * b * 0.22
                transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(metrics.inward.dx * amount, metrics.inward.dy * amount, 0))
            case .tilt:
                var tilt = CATransform3DIdentity
                tilt.m34 = -1 / 520
                let angle = g.proximity * 0.32
                tilt = metrics.isHorizontal ? CATransform3DRotate(tilt, metrics.edge == .bottom ? -angle : angle, 1, 0, 0)
                                            : CATransform3DRotate(tilt, metrics.edge == .left ? angle : -angle, 0, 1, 0)
                transform = CATransform3DConcat(transform, tilt)
            default:
                break
            }
            tile.host.position = snapped(metrics.point(m: g.center, c: metrics.iconBase), size: tile.host.bounds.size, anchor: metrics.tileAnchor)
            tile.host.transform = transform
            tile.host.zPosition = g.proximity * 20
            tile.setHoverGlow(style == .glow ? g.proximity * 0.9 : 0, context: context)

            tile.indicator.position = snapped(metrics.point(m: g.center, c: indicatorCross), size: .zero, anchor: .zero)
            tile.label.position = metrics.point(m: g.center, c: metrics.padding + metrics.labelGutter / 2)
            let size = g.width * g.scale
            let thick = b * g.scale
            tile.badge.position = metrics.point(m: g.center + size / 2 - 4, c: metrics.iconBase + thick - 4)
            tile.minus.position = metrics.point(m: g.center - size / 2 + 2, c: metrics.iconBase + thick - 2)
            tile.indicator.isHidden = tile.indicator.opacity == 0
            tile.label.isHidden = !context.showsLabels
            for layer in [tile.indicator, tile.label, tile.badge, tile.minus] { layer.zPosition = 30 }
        }
        if let draggingID, let tile = tiles[draggingID] { tile.layers.forEach { $0.isHidden = true } }
        updateInsertionMarker(geometry)
    }

    private func updateInsertionMarker(_ geometry: [DockLayout.Tile]) {
        guard let insertionIndex else { insertionMarker.opacity = 0; return }
        var m: CGFloat
        if insertionIndex < geometry.count {
            let g = geometry[insertionIndex]
            m = g.center - g.width * g.scale / 2 - metrics.gap - metrics.tile / 2
        } else if let last = geometry.last {
            m = last.center + last.width * last.scale / 2 + metrics.gap + metrics.tile / 2
        } else {
            m = metrics.plateLength / 2
        }
        let path = CGMutablePath()
        path.move(to: metrics.point(m: m, c: metrics.iconBase + metrics.tile * 0.1))
        path.addLine(to: metrics.point(m: m, c: metrics.iconBase + metrics.tile * 0.9))
        insertionMarker.path = path
        insertionMarker.opacity = 1
    }

    /// Where the plate is right now: it stretches with the row while tiles
    /// magnify, the way the real Dock's background does.
    private(set) var plateNow: CGRect?

    private func updatePlateExtent(_ geometry: [DockLayout.Tile]) {
        guard model.dock.layoutMode == .floating, !isCollapsed, let first = geometry.first, let last = geometry.last,
              strength > 0.001 || insertionIndex != nil else {
            plateNow = nil
            surface.setDynamicFrame(nil)
            return
        }
        let reach = metrics.endOverflow
        let start = max(min(0, first.center - first.width * first.scale / 2 - metrics.padding), -reach)
        let end = min(max(metrics.plateLength, last.center + last.width * last.scale / 2 + metrics.padding), metrics.plateLength + reach)
        let plate = metrics.plateRect
        let rect = metrics.isHorizontal
            ? CGRect(x: plate.minX + start, y: plate.minY, width: end - start, height: plate.height)
            : CGRect(x: plate.minX, y: plate.maxY - end, width: plate.width, height: end - start)
        plateNow = rect
        surface.setDynamicFrame(rect)
    }

    // MARK: Pointer

    /// The pointer is over the dock, or magnification is still easing.
    var isInteracting: Bool { pointer != nil || strength > 0.001 || draggingID != nil }

    var interactiveRect: CGRect {
        if isCollapsed { return pillRect.insetBy(dx: -6, dy: -6) }
        let plate = plateNow ?? metrics.plateRect
        let reach = metrics.openOverflow
        let grown: CGRect
        switch metrics.edge {
        case .bottom: grown = CGRect(x: plate.minX, y: plate.minY, width: plate.width, height: plate.height + reach)
        case .top: grown = CGRect(x: plate.minX, y: plate.minY - reach, width: plate.width, height: plate.height + reach)
        case .left: grown = CGRect(x: plate.minX, y: plate.minY, width: plate.width + reach, height: plate.height)
        case .right: grown = CGRect(x: plate.minX - reach, y: plate.minY, width: plate.width + reach, height: plate.height)
        }
        return metrics.isHorizontal ? grown.insetBy(dx: -4, dy: 0) : grown.insetBy(dx: 0, dy: -4)
    }

    /// The most the dock can ever cover: the plate stretched as far as it
    /// goes, and the room above it for magnified tiles.
    var maxInteractiveRect: CGRect {
        let plate = metrics.plateRect
        let reach = metrics.openOverflow
        let grown: CGRect
        switch metrics.edge {
        case .bottom: grown = CGRect(x: plate.minX, y: plate.minY, width: plate.width, height: plate.height + reach)
        case .top: grown = CGRect(x: plate.minX, y: plate.minY - reach, width: plate.width, height: plate.height + reach)
        case .left: grown = CGRect(x: plate.minX, y: plate.minY, width: plate.width + reach, height: plate.height)
        case .right: grown = CGRect(x: plate.minX - reach, y: plate.minY, width: plate.width + reach, height: plate.height)
        }
        let slack = metrics.endOverflow
        return metrics.isHorizontal ? grown.insetBy(dx: -slack, dy: 0) : grown.insetBy(dx: 0, dy: -slack)
    }

    func setPointer(_ p: CGPoint?) {
        let inside = p.map { interactiveRect.contains($0) } ?? false
        pointer = inside ? p : nil
        guard !isCollapsed else { setHover(nil); return }
        if let p, inside {
            pointerM = metrics.mainCoordinate(of: p)
            strengthTarget = 1
            lightTarget = p
        } else {
            strengthTarget = 0
            lightTarget = nil
        }
        pointerDirty = true
        startLink()
    }

    private func updateHover() {
        guard let p = pointer else { setHover(nil); return }
        setHover(tileID(at: p))
    }

    private func setHover(_ id: UUID?) {
        guard id != hoverID else { return }
        hoverID = id
        if let id, let tile = tiles[id], let rect = visualRect(of: id) {
            delegate?.dockView(self, hover: tile.model, screenRect: screenRect(fromViewRect: rect))
        } else {
            delegate?.dockView(self, hover: nil, screenRect: nil)
        }
    }

    func visualRect(of id: UUID) -> NSRect? {
        guard let index = layoutIDs.firstIndex(of: id), index < layoutTiles.count else { return nil }
        let g = layoutTiles[index]
        let along = g.width * g.scale
        let across = metrics.tile * g.scale
        let start = metrics.point(m: g.center - along / 2, c: metrics.iconBase)
        let end = metrics.point(m: g.center + along / 2, c: metrics.iconBase + across)
        return NSRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    func screenRect(fromViewRect rect: NSRect) -> NSRect {
        guard let window else { return rect }
        return window.convertToScreen(convert(rect, to: nil))
    }

    // MARK: Display link

    private func startLink() {
        guard link == nil, window != nil else {
            if window == nil { layoutTilesNow() }
            return
        }
        let newLink = displayLink(target: self, selector: #selector(step(_:)))
        newLink.add(to: .main, forMode: .common)
        lastLinkTime = 0
        link = newLink
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ sender: CADisplayLink) {
        let now = sender.timestamp
        let dt = lastLinkTime == 0 ? 1.0 / 60.0 : min(now - lastLinkTime, 1.0 / 20.0)
        lastLinkTime = now

        // A critically damped spring: no overshoot, smooth retargeting.
        var easing = false
        if strength != strengthTarget || velocity != 0 {
            let response: CGFloat = strengthTarget > strength ? 0.12 : 0.17
            let omega = 2 * .pi / response
            let delta = strength - strengthTarget
            velocity += (-omega * omega * delta - 2 * omega * velocity) * CGFloat(dt)
            strength += velocity * CGFloat(dt)
            if abs(strength - strengthTarget) < 0.002 && abs(velocity) < 0.01 {
                strength = strengthTarget
                velocity = 0
            } else {
                easing = true
            }
            strength = min(max(strength, 0), 1.02)
        }
        if pointerDirty || easing {
            pointerDirty = false
            layoutTilesNow()
            updateHover()
            surface.setLight(at: lightTarget)
        }
        if !easing && !pointerDirty { stopLink() }
    }

    // MARK: Collapse

    private var pillLength: CGFloat {
        let glyph = model.dock.collapseGlyph
        return glyph.isEmpty ? 56 : max(56, CGFloat(glyph.count) * 11 + 30)
    }

    var pillRect: CGRect {
        let plate = metrics.plateRect
        let w = metrics.isHorizontal ? pillLength : 22
        let h = metrics.isHorizontal ? 22 : pillLength
        switch metrics.edge {
        case .bottom: return CGRect(x: plate.midX - w / 2, y: plate.minY, width: w, height: h)
        case .top: return CGRect(x: plate.midX - w / 2, y: plate.maxY - h, width: w, height: h)
        case .left: return CGRect(x: plate.minX, y: plate.midY - h / 2, width: w, height: h)
        case .right: return CGRect(x: plate.maxX - w, y: plate.midY - h / 2, width: w, height: h)
        }
    }

    private func pillStyle(_ style: DockStyle) -> DockStyle {
        var pill = style
        pill.capsule = true
        pill.glow *= 0.6
        return pill
    }

    private func positionPillGlyph() {
        let glyph = model.dock.collapseGlyph
        pillGlyph.position = CGPoint(x: pillRect.midX, y: pillRect.midY)
        pillGlyph.contentsScale = scale
        if glyph.isEmpty {
            let name: String
            switch metrics.edge {
            case .bottom: name = "chevron.compact.up"
            case .top: name = "chevron.compact.down"
            case .left: name = "chevron.compact.right"
            case .right: name = "chevron.compact.left"
            }
            pillGlyph.contents = TileArt.shared.symbol(name, fill: 0.5, color: context.foreground.withAlphaComponent(0.8), pixels: 64, weight: .semibold)
            pillGlyph.contentsGravity = .resizeAspect
            pillGlyph.bounds = metrics.isHorizontal ? CGRect(x: 0, y: 0, width: 28, height: 20) : CGRect(x: 0, y: 0, width: 20, height: 28)
        } else {
            pillGlyph.contents = TileArt.shared.text(glyph, color: context.foreground.withAlphaComponent(0.85), height: 22, scale: scale)
            pillGlyph.contentsGravity = .center
            pillGlyph.bounds = CGRect(x: 0, y: 0, width: pillRect.width, height: pillRect.height)
        }
    }

    func setCollapsed(_ collapsed: Bool, animated: Bool) {
        guard collapsed != isCollapsed else { return }
        isCollapsed = collapsed
        let usesPill = model.dock.collapseMode.collapsesToButton
        if collapsed && usesPill && pillSurface == nil {
            let view = PlateView(style: pillStyle(model.style), backdrop: surface.backdrop)
            view.frame = bounds
            view.alphaValue = 0
            addSubview(view, positioned: .below, relativeTo: tilesHost)
            pillSurface = view
            tilesHost.layer?.addSublayer(pillGlyph)
            pillGlyph.opacity = 0
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        pointer = nil
        strengthTarget = 0
        setHover(nil)
        let duration = animated ? 0.24 : 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.allowsImplicitAnimation = true
            surface.animator().alphaValue = collapsed ? 0 : 1
            pillSurface?.animator().alphaValue = collapsed && usesPill ? 1 : 0
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        for tile in tiles.values {
            let dim = tile.model.item.isApp && context.dimsNonRunning && !tile.model.isRunning
            for layer in tile.layers { layer.opacity = collapsed ? 0 : (layer === tile.host && dim ? 0.55 : 1) }
        }
        pillGlyph.opacity = collapsed && usesPill ? 1 : 0
        placeholder.isHidden = collapsed || !model.tiles.isEmpty
        CATransaction.commit()
        if collapsed {
            strength = 0
            velocity = 0
            stopLink()
            layoutTilesNow()
        }
    }

    // MARK: Hit testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        interactiveRect.contains(convert(point, from: superview)) ? self : nil
    }

    func tileID(at point: CGPoint) -> UUID? {
        guard !isCollapsed else { return nil }
        let m = metrics.mainCoordinate(of: point)
        let cross = metrics.crossCoordinate(of: point)
        guard cross >= -2, let index = DockLayout.hitIndex(at: m, tiles: layoutTiles), index < layoutIDs.count else { return nil }
        let id = layoutIDs[index]
        guard tiles[id]?.model.item.kind != .separator else { return nil }
        return cross <= metrics.iconBase + metrics.tile * layoutTiles[index].scale + 4 ? id : nil
    }

    func tileModel(_ id: UUID?) -> TileModel? { id.flatMap { tiles[$0]?.model } }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracksPointerLocally else { return }
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard tracksPointerLocally else { super.mouseMoved(with: event); return }
        setPointer(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        guard tracksPointerLocally else { super.mouseExited(with: event); return }
        setPointer(nil)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouseDownPoint = p
        didStartDrag = false
        if isCollapsed { mouseDownTile = nil; return }
        if model.isEditing, let id = minusTile(at: p) {
            delegate?.dockView(self, remove: id)
            mouseDownTile = nil
            return
        }
        mouseDownTile = tileID(at: p)
        if let id = mouseDownTile { pressFeedback(id, down: true) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let id = mouseDownTile, !didStartDrag else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - mouseDownPoint.x, p.y - mouseDownPoint.y) > 5 else { return }
        pressFeedback(id, down: false)
        guard canReorder, tiles[id]?.model.item.origin != .synthetic else { return }
        didStartDrag = true
        beginTileDrag(id: id, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownTile = nil; didStartDrag = false }
        if let id = mouseDownTile { pressFeedback(id, down: false) }
        guard !didStartDrag else { return }
        let p = convert(event.locationInWindow, from: nil)
        if isCollapsed {
            if pillRect.insetBy(dx: -4, dy: -4).contains(p) { delegate?.dockViewDidClickPill(self) }
            return
        }
        guard let id = tileID(at: p), id == mouseDownTile, let tile = tiles[id], let rect = visualRect(of: id) else { return }
        delegate?.dockView(self, didClick: tile.model, rect: rect)
    }

    /// A small press-in, so a click feels physical.
    private func pressFeedback(_ id: UUID, down: Bool) {
        guard let host = tiles[id]?.host else { return }
        if down {
            let press = CABasicAnimation(keyPath: "opacity")
            press.fromValue = host.opacity
            press.toValue = host.opacity * 0.7
            press.duration = 0.06
            press.fillMode = .forwards
            press.isRemovedOnCompletion = false
            host.add(press, forKey: "press")
        } else {
            guard host.animation(forKey: "press") != nil else { return }
            host.removeAnimation(forKey: "press")
            let release = CABasicAnimation(keyPath: "opacity")
            release.fromValue = host.opacity * 0.7
            release.toValue = host.opacity
            release.duration = 0.2
            host.add(release, forKey: "release")
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard !isCollapsed || pillRect.contains(p) else { return }
        let id = tileID(at: p)
        let rect = id.flatMap { visualRect(of: $0) } ?? metrics.plateRect
        if let menu = delegate?.dockView(self, menuFor: id.flatMap { tiles[$0]?.model }, rect: rect) {
            delegate?.dockView(self, hover: nil, screenRect: nil)
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    override func otherMouseDown(with event: NSEvent) { rightMouseDown(with: event) }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let id = tileID(at: p), let tile = tiles[id] else { super.scrollWheel(with: event); return }
        delegate?.dockView(self, scrolled: tile.model, delta: event.scrollingDeltaY)
    }

    private func minusTile(at point: CGPoint) -> UUID? {
        for (id, tile) in tiles where !tile.minus.isHidden {
            let frame = CGRect(x: tile.minus.position.x - 11, y: tile.minus.position.y - 11, width: 22, height: 22)
            if frame.contains(point) { return id }
        }
        return nil
    }

    var canReorder: Bool { model.acceptsEdits && (model.isEditing || !model.dock.isLocked) }
    var canPin: Bool { model.acceptsEdits && (model.isEditing || !model.dock.isLocked || model.tiles.isEmpty) }

    // MARK: Drop feedback

    func showDropRing(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        dropRing.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    func highlightTile(_ id: UUID?) {
        guard id != highlightedTile else { return }
        if let old = highlightedTile { tiles[old]?.setDropHighlight(false, context: context) }
        highlightedTile = id
        if let id { tiles[id]?.setDropHighlight(true, context: context) }
    }

    func setInsertion(_ index: Int?) {
        guard index != insertionIndex else { return }
        insertionIndex = index
        layoutTilesNow()
    }

    func insertionIndexForDrag(at point: CGPoint) -> Int {
        var rest = layoutInput().0
        rest.pointer = nil
        rest.gapIndex = nil
        rest.strength = 0
        return DockLayout.insertionIndex(at: metrics.mainCoordinate(of: point), tiles: DockLayout.compute(rest))
    }

    // MARK: Animations

    func setLaunching(_ id: UUID, _ launching: Bool) {
        guard let host = tiles[id]?.host else { return }
        if launching {
            let animation = CAKeyframeAnimation(keyPath: "position")
            let hop = metrics.tile * 0.36
            let up = NSValue(point: CGPoint(x: metrics.inward.dx * hop, y: metrics.inward.dy * hop))
            let low = NSValue(point: CGPoint(x: metrics.inward.dx * hop * 0.3, y: metrics.inward.dy * hop * 0.3))
            animation.values = [NSValue(point: .zero), up, NSValue(point: .zero), low, NSValue(point: .zero)]
            animation.keyTimes = [0, 0.3, 0.55, 0.75, 1]
            animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn),
                                         CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
            animation.duration = 0.85
            animation.isAdditive = true
            animation.repeatCount = .infinity
            host.add(animation, forKey: "launchBounce")
        } else {
            host.removeAnimation(forKey: "launchBounce")
        }
    }

    /// Tiles rise from the edge one after another.
    func playEntrance() {
        let inward = metrics.inward
        let travel = metrics.tile * 0.45
        let start = CACurrentMediaTime()
        for (index, tile) in model.tiles.enumerated() {
            guard let host = tiles[tile.id]?.host else { continue }
            let delay = start + Double(index) * 0.016
            let rise = CASpringAnimation(keyPath: "position")
            rise.isAdditive = true
            rise.fromValue = NSValue(point: CGPoint(x: -inward.dx * travel, y: -inward.dy * travel))
            rise.toValue = NSValue(point: .zero)
            rise.stiffness = 260
            rise.damping = 18
            rise.duration = min(rise.settlingDuration, 0.7)
            rise.beginTime = delay
            rise.fillMode = .backwards
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = host.opacity
            fade.duration = 0.18
            fade.beginTime = delay
            fade.fillMode = .backwards
            host.add(rise, forKey: "entranceRise")
            host.add(fade, forKey: "entranceFade")
        }
    }

    // MARK: Window lifecycle

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        apply(model: model, metrics: metrics)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(model: model, metrics: metrics)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopLink() }
    }
}
