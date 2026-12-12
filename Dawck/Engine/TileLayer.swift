import AppKit
import QuartzCore
import SwiftUI

/// One tile as the dock draws it: the item plus whatever is live about it.
struct TileModel: Equatable, Identifiable {
    var item: DockItem
    var isRunning = false
    var widget: WidgetSnapshot?
    var isLaunching = false
    var isFull = false
    /// Website icon arrived (bumps when it does, so the tile redraws).
    var iconStamp = 0

    var id: UUID { item.id }
}

/// What every tile needs beyond its own item.
struct TileContext: Equatable {
    var base: CGFloat
    var maxSize: CGFloat
    var scale: CGFloat
    var look: StyleLook
    var tileShape: TileShape
    var iconStyle: IconStyle
    var indicatorStyle: IndicatorStyle
    var indicatorColor: CodableColor
    var dimsNonRunning: Bool
    var showsLabels: Bool
    var isEditing: Bool
    var liveStamp: Int

    var foreground: NSColor { look.foreground.nsColor }

    func pixels(for length: CGFloat) -> Int {
        let raw = Double(max(maxSize / base * length, length) * scale)
        return min(max(Int((raw / 32).rounded(.up)) * 32, 64), 1024)
    }

    var pixels: Int { pixels(for: base) }

    var treatment: IconTreatment {
        switch iconStyle {
        case .original: return .original
        case .mono: return .mono
        case .tinted:
            return look.dark ? .themed(dark: look.container.mixed(with: .black, 0.25), light: look.onContainer)
                             : .themed(dark: look.onContainer, light: look.container)
        }
    }

    var themedPair: (container: CodableColor, on: CodableColor)? {
        iconStyle == .tinted ? (look.container, look.onContainer) : nil
    }
}

/// The layers of one tile. Made once; afterwards only moved, scaled and faded,
/// so hovering a dock is a few hundred property writes, never a redraw.
final class TileLayer {
    let id: UUID
    let host = CALayer()
    private let backing = CALayer()
    private let icon = CALayer()
    private let glow = CALayer()
    private let ring = CAShapeLayer()
    private let warning = CALayer()
    /// Outside `host` so they don't scale with the icon.
    let indicator = CAShapeLayer()
    let label = CATextLayer()
    let badge = CALayer()
    let minus = CALayer()

    private(set) var model: TileModel
    private(set) var length: CGFloat = 0
    private var renderKey = ""

    init(model: TileModel) {
        id = model.id
        self.model = model
        for sub in [glow, backing, icon, ring, warning] { host.addSublayer(sub) }
        for layer in [icon, glow, badge, minus, warning] {
            layer.contentsGravity = .resizeAspect
            layer.magnificationFilter = .linear
            layer.minificationFilter = .trilinear
        }
        glow.opacity = 0
        glow.isHidden = true
        ring.fillColor = nil
        ring.opacity = 0
        label.alignmentMode = .center
        label.truncationMode = .middle
        label.isWrapped = false
        badge.isHidden = true
        minus.isHidden = true
        warning.isHidden = true
    }

    var layers: [CALayer] { [host, indicator, label, badge, minus] }

    var currentImage: CGImage? {
        guard let contents = icon.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage) // swiftlint:disable:this force_cast
    }

    static func isLiveIcon(_ item: DockItem) -> Bool {
        item.isApp && item.customIconPath == nil && ["com.apple.iCal", "com.apple.clock"].contains(item.bundleIdentifier ?? "")
    }

    // MARK: Content

    func update(_ newModel: TileModel, length newLength: CGFloat, context: TileContext, now: Date) {
        model = newModel
        length = newLength
        let item = newModel.item
        let size = CGSize(width: newLength, height: context.base)
        host.bounds = CGRect(origin: .zero, size: size)
        for layer in [backing, icon, ring, warning] { layer.frame = host.bounds }
        glow.frame = host.bounds.insetBy(dx: -context.base * 0.45, dy: -context.base * 0.45)

        let key = Self.renderKey(newModel, length: newLength, context: context)
        if key != renderKey {
            renderKey = key
            render(item: item, size: size, context: context, now: now)
        }
        updateBacking(item: item, size: size, context: context)
        updateIndicator(context: context)
        let dimmed = context.dimsNonRunning && item.isApp && !newModel.isRunning
        host.opacity = dimmed ? 0.55 : 1
        updateBadge(item: item, context: context)
        minus.isHidden = !context.isEditing || item.origin == .synthetic
        updateLabel(item: item, context: context)
        updateRing(context: context)
        glow.contents = TileArt.shared.glow(color: context.indicatorColor)
    }

    private static func renderKey(_ model: TileModel, length: CGFloat, context: TileContext) -> String {
        let item = model.item
        var parts = [item.kind.rawValue, "\(context.pixels)", "\(Int(length))", context.treatment.key,
                     context.look.foreground.hex, context.look.dark ? "D" : "L"]
        switch item.kind {
        case .file:
            parts += [item.path, item.customIconPath ?? "", "\(item.isMissing)",
                      model.isRunning || !context.dimsNonRunning ? "c" : "g", isLiveIcon(item) ? "\(context.liveStamp)" : ""]
        case .website: parts += [item.webURL, item.tint?.hex ?? "", item.customIconPath ?? "", "\(model.iconStamp)"]
        case .action: parts += [item.symbolName, item.resolvedTint.hex, item.customIconPath ?? ""]
        case .widget: parts += [item.widget.rawValue, "\(item.widgetOptions)", "\(String(describing: model.widget))", context.look.accent.hex]
        case .group: parts += item.memberPaths.prefix(4).map { $0 }
        case .tray: parts += ["\(item.memberPaths.isEmpty)"]
        case .trash: parts += ["\(model.isFull)"]
        case .separator: break
        }
        return parts.joined(separator: "|")
    }

    private func render(item: DockItem, size: CGSize, context: TileContext, now: Date) {
        let pixels = context.pixels
        let art = TileArt.shared
        let fg = context.foreground
        var image: CGImage?
        switch item.kind {
        case .file:
            let dimmed = context.dimsNonRunning && item.isApp && !model.isRunning
            let treatment: IconTreatment = dimmed ? .mono : context.treatment
            if Self.isLiveIcon(item), item.bundleIdentifier == "com.apple.iCal" {
                image = art.calendarIcon(date: now, pixels: pixels, treatment: treatment)
            } else if Self.isLiveIcon(item) {
                image = art.clockIcon(date: now, pixels: pixels, treatment: treatment)
            } else {
                image = art.fileIcon(path: item.path, customIconPath: item.customIconPath, pixels: pixels, treatment: treatment)
            }
        case .website:
            if let custom = item.customIconPath.flatMap(TileArt.loadCustomIcon) {
                image = art.rasterize(custom, pixels: pixels)
            } else {
                image = art.websiteIcon(host: item.websiteHost ?? item.displayName, favicon: WebsiteIcons.shared.icon(for: item),
                                        tint: item.resolvedTint, pixels: pixels, dark: context.look.dark, themed: context.themedPair)
            }
        case .action:
            if let custom = item.customIconPath.flatMap(TileArt.loadCustomIcon) {
                image = art.rasterize(custom, pixels: pixels)
            } else {
                image = art.actionIcon(symbol: item.symbolName, tint: item.resolvedTint, pixels: pixels, themed: context.themedPair)
            }
        case .widget:
            let scale = context.scale * context.maxSize / max(context.base, 1)
            image = MainActor.assumeIsolated {
                WidgetFaceRenderer.image(kind: item.widget, snapshot: model.widget ?? WidgetSnapshot(), options: item.widgetOptions,
                                         size: size, scale: scale, dark: context.look.dark,
                                         foreground: Color(nsColor: fg), accent: context.look.accent.color)
            }
        case .group:
            image = art.groupIcon(memberPaths: item.memberPaths, pixels: pixels, treatment: context.treatment)
                ?? art.symbol("square.stack.3d.up", fill: 0.45, color: fg, pixels: pixels)
        case .tray:
            image = art.symbol(item.memberPaths.isEmpty ? "tray" : "tray.full.fill", fill: 0.48, color: fg, pixels: pixels)
        case .trash:
            if let source = NSImage(named: model.isFull ? NSImage.trashFullName : NSImage.trashEmptyName) {
                image = art.rasterize(source, pixels: pixels)
            }
        case .separator:
            image = nil
        }
        icon.contents = image
        icon.contentsScale = context.scale

        let missing = item.kind == .file && item.isMissing
        icon.opacity = missing ? 0.35 : 1
        let needsApproval = item.needsApproval
        warning.isHidden = !(missing || needsApproval)
        if missing || needsApproval {
            warning.contents = art.symbol(needsApproval ? "exclamationmark.shield.fill" : "exclamationmark.triangle.fill",
                                          fill: 0.3, color: .systemOrange, pixels: 64)
            warning.contentsGravity = .bottomRight
        }
    }

    private func updateBacking(item: DockItem, size: CGSize, context: TileContext) {
        let wants = [.widget, .tray, .group].contains(item.kind) && context.tileShape != .none
        backing.isHidden = !wants
        guard wants else { return }
        backing.cornerRadius = context.tileShape.cornerRadius(width: size.width, height: size.height)
        backing.cornerCurve = context.tileShape == .rounded ? .circular : .continuous
        backing.backgroundColor = context.look.backing.cgColor
    }

    private func updateIndicator(context: TileContext) {
        switch context.indicatorStyle {
        case .dot:
            indicator.path = CGPath(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4), transform: nil)
        case .bar:
            let width = max(10, context.base * 0.3)
            indicator.path = CGPath(roundedRect: CGRect(x: -width / 2, y: -1.5, width: width, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
        case .ring, .glow, .none:
            indicator.path = nil
        }
        indicator.fillColor = context.indicatorColor.cgColor
        indicator.opacity = model.isRunning && context.indicatorStyle.needsGutter ? 0.9 : 0
        indicator.isHidden = indicator.opacity == 0
    }

    private func updateRing(context: TileContext) {
        ring.isHidden = !(context.indicatorStyle == .ring && model.isRunning)
        guard context.indicatorStyle == .ring else { ring.opacity = 0; return }
        let radius = context.tileShape == .none ? context.base * 0.22 : context.tileShape.cornerRadius(width: host.bounds.width, height: host.bounds.height)
        ring.path = CGPath(roundedRect: host.bounds.insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil)
        ring.strokeColor = context.indicatorColor.cgColor
        ring.lineWidth = 2
        ring.opacity = model.isRunning ? 0.9 : 0
    }

    private func updateBadge(item: DockItem, context: TileContext) {
        let count = item.kind == .tray ? item.memberPaths.count : 0
        badge.isHidden = count == 0
        guard count > 0 else { return }
        badge.contents = TileArt.shared.countBadge(count, pixels: Int(22 * context.scale))
        badge.contentsScale = context.scale
        badge.bounds = CGRect(x: 0, y: 0, width: 22, height: 14)
    }

    private func updateLabel(item: DockItem, context: TileContext) {
        label.isHidden = !context.showsLabels || item.kind == .separator
        guard context.showsLabels else { return }
        label.string = item.displayName
        label.font = NSFont.systemFont(ofSize: 9, weight: .medium)
        label.fontSize = 9
        label.foregroundColor = context.foreground.withAlphaComponent(0.8).cgColor
        label.contentsScale = context.scale
        label.bounds = CGRect(x: 0, y: 0, width: length + 12, height: 12)
    }

    // MARK: Per-frame

    func setDropHighlight(_ on: Bool, context: TileContext) {
        let radius = context.tileShape == .none ? context.base * 0.22 : context.tileShape.cornerRadius(width: host.bounds.width, height: host.bounds.height)
        ring.path = CGPath(roundedRect: host.bounds.insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil)
        if on {
            ring.isHidden = false
            ring.strokeColor = NSColor.controlAccentColor.cgColor
            ring.lineWidth = 2.5
            ring.opacity = 1
        } else {
            updateRing(context: context)
        }
    }

    func setHoverGlow(_ amount: CGFloat, context: TileContext) {
        let running: CGFloat = context.indicatorStyle == .glow && model.isRunning ? 0.55 : 0
        let value = max(amount, running)
        // Invisible layers are hidden outright, so the compositor skips them.
        let hidden = value < 0.005
        if glow.isHidden != hidden { glow.isHidden = hidden }
        if !hidden { glow.opacity = Float(value) }
    }
}
