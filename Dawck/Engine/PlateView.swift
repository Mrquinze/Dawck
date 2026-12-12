import AppKit
import QuartzCore
import SwiftUI
import Combine

/// The rounded shape every plate, mask and clip agrees on.
enum PlateShape {
    static func path(in rect: CGRect, radius: CGFloat) -> CGPath {
        let r = min(max(radius, 0), min(rect.width, rect.height) / 2)
        guard r > 0.01 else { return CGPath(rect: rect, transform: nil) }
        return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: rect).cgPath
    }

    /// A stretchable alpha mask for `NSVisualEffectView.maskImage`. Without
    /// one, the blur fills the whole rectangle behind a rounded plate.
    static func stretchableMask(radius: CGFloat) -> NSImage {
        let r = max(radius.rounded(.up), 1)
        let side = r * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(path(in: rect, radius: r))
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }
}

/// Draws a `DockStyle` as a plate: shadow and glow, a blur or Liquid Glass
/// underneath, and the colour, gloss and rim on top.
///
/// Everything that doesn't move is drawn once into two bitmaps — the shadow
/// and glow, and the decoration — and redrawn only when the look, the size or
/// the screen changes. No masks, so the render server never needs an
/// offscreen pass: while tiles magnify, the plate is just two textures and a
/// blur being composited. The only moving part is the pointer highlight.
final class PlateView: NSView {
    enum Backdrop: Equatable {
        /// Blur what is behind the window — a floating dock.
        case behindWindow
        /// Blur what is behind the view inside its window — previews.
        case withinWindow
        /// No live blur at all: a flat stand-in, for small swatches.
        case simulated
    }

    private(set) var style: DockStyle
    private(set) var look: StyleLook
    var backdrop: Backdrop { didSet { if backdrop != oldValue { effectKey = nil; refresh() } } }
    var detailScale: CGFloat = 1 { didSet { if detailScale != oldValue { refresh() } } }
    /// The plate at rest. Everything is drawn for this size.
    var plateFrame: CGRect = .zero { didSet { if plateFrame != oldValue { dynamicFrame = nil; needsLayout = true } } }
    /// Where the plate is right now, while it stretches to follow magnified
    /// tiles; `nil` at rest. Moving it redraws nothing: the drawn plate and
    /// shadow stretch from their middles, keeping their corners.
    private var dynamicFrame: CGRect?
    private var currentFrame: CGRect { dynamicFrame ?? plateFrame }
    /// Forces dark or light regardless of the view's appearance (previews).
    var forcedDark: Bool? { didSet { if forcedDark != oldValue { refresh() } } }
    /// When set, the plate fills the view's bounds less this inset.
    var fitInset: CGFloat? { didSet { if fitInset != oldValue { needsLayout = true } } }

    private let shadowHost = NSView()
    private let shadowLayer = CALayer()
    private var effectView: NSView?
    private var effectKey: String?
    private var maskRadius: CGFloat = -1
    private let decorHost = NSView()
    private let decorLayer = CALayer()
    private let shineClip = CALayer()
    private let shineLayer = CALayer()

    private struct DecorKey: Equatable {
        var size: CGSize
        var scale: CGFloat
        var radius: CGFloat
        var detail: CGFloat
        var simulated: Bool
        var look: StyleLook
    }

    private struct ShadowKey: Equatable {
        var size: CGSize
        var margin: CGFloat
        var scale: CGFloat
        var radius: CGFloat
        var detail: CGFloat
        var shadowColor: CodableColor
        var shadowOpacity: Double
        var shadowRadius: CGFloat
        var shadowOffset: CGFloat
        var glowColor: CodableColor
        var glowOpacity: Double
    }

    private var decorKey: DecorKey?
    private var shadowKey: ShadowKey?
    private var lightPoint: CGPoint?
    private var cancellable: AnyCancellable?

    init(style: DockStyle, backdrop: Backdrop) {
        self.style = style
        self.backdrop = backdrop
        self.look = style.look(dark: true, nativeGlass: false)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false

        shadowHost.wantsLayer = true
        shadowHost.layer?.masksToBounds = false
        shadowHost.layer?.addSublayer(shadowLayer)
        addSubview(shadowHost)

        decorHost.wantsLayer = true
        decorHost.layer?.masksToBounds = false
        decorHost.layer?.addSublayer(decorLayer)
        decorHost.layer?.addSublayer(shineClip)
        shineClip.masksToBounds = true
        shineClip.cornerCurve = .continuous
        shineClip.addSublayer(shineLayer)
        shineLayer.contents = Self.highlightImage
        shineLayer.contentsGravity = .resize
        addSubview(decorHost)

        cancellable = SystemGlass.shared.$amount.dropFirst().sink { [weak self] _ in
            guard let self, self.style.followsSystemGlass else { return }
            self.refresh()
        }
        updateLook()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setStyle(_ newStyle: DockStyle) {
        guard newStyle != style else { return }
        style = newStyle
        refresh()
    }

    /// Moves the pointer highlight; `nil` parks it top-leading.
    func setLight(at point: CGPoint?) {
        guard point != lightPoint else { return }
        lightPoint = point
        placeHighlight()
    }

    override func layout() {
        super.layout()
        if let fitInset { plateFrame = bounds.insetBy(dx: fitInset, dy: fitInset) }
        shadowHost.frame = bounds
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    var isDark: Bool {
        if let forcedDark { return forcedDark }
        return style.isDark(system: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    private var scaleFactor: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    /// Works the look out for the current appearance. Cheap; called before
    /// anything that needs the colours.
    @discardableResult
    func updateLook() -> StyleLook {
        let native = SystemGlass.hasNativeGlass && backdrop != .simulated
        look = style.look(dark: isDark, nativeGlass: native, glassBias: SystemGlass.shared.bias)
        return look
    }

    /// A length rounded to whole device pixels, so hairlines stay sharp on
    /// 1× displays.
    private func pixelAligned(_ value: CGFloat) -> CGFloat {
        let scale = scaleFactor
        return max(1 / scale, (value * scale).rounded() / scale)
    }

    /// Stretches the plate to `frame` (in this view's coordinates) for one
    /// frame of magnification. Cheap: frames only.
    func setDynamicFrame(_ frame: CGRect?) {
        let next = frame == plateFrame ? nil : frame
        guard next != dynamicFrame else { return }
        dynamicFrame = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeGeometry()
        CATransaction.commit()
    }

    private var shadowMargin: CGFloat { PlateView.margin(for: style) * detailScale }

    /// Puts the blur, the decoration, the shadow and the highlight where the
    /// plate is now.
    private func placeGeometry() {
        let frame = currentFrame
        effectView?.frame = frame
        decorHost.frame = frame
        let local = CGRect(origin: .zero, size: frame.size)
        decorLayer.frame = local
        shineClip.frame = local
        let m = shadowMargin
        shadowLayer.frame = frame.insetBy(dx: -m, dy: -m)
        placeHighlight()
    }

    // MARK: Refresh

    func refresh() {
        updateLook()
        guard plateFrame.width > 1, plateFrame.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let r = style.resolvedCornerRadius(for: plateFrame.size) * detailScale
        let scale = scaleFactor
        updateEffect(radius: r)

        // The decoration, drawn at rest size, stretches from its middle.
        let plateBounds = CGRect(origin: .zero, size: plateFrame.size)
        decorLayer.contentsScale = scale
        let decor = DecorKey(size: plateBounds.size, scale: scale, radius: r, detail: detailScale,
                             simulated: backdrop == .simulated, look: look)
        if decor != decorKey {
            decorKey = decor
            decorLayer.contents = Self.render(size: plateBounds.size, scale: scale) { ctx in
                self.drawDecoration(ctx, bounds: plateBounds, radius: r, scale: scale)
            }
            decorLayer.contentsCenter = Self.center(size: plateBounds.size, cap: r + look.rimWidth + 3)
        }

        // The shadow and glow, drawn around the rest plate, stretch the same way.
        let m = shadowMargin
        let shadowSize = CGSize(width: plateFrame.width + 2 * m, height: plateFrame.height + 2 * m)
        shadowLayer.contentsScale = scale
        let shadow = ShadowKey(size: shadowSize, margin: m, scale: scale, radius: r, detail: detailScale,
                               shadowColor: look.shadowColor, shadowOpacity: look.shadowOpacity, shadowRadius: look.shadowRadius,
                               shadowOffset: look.shadowOffset, glowColor: look.glowColor, glowOpacity: look.glowOpacity)
        if shadow != shadowKey {
            shadowKey = shadow
            let hasShadow = look.shadowOpacity > 0.005 || look.glowOpacity > 0.01
            let plateRect = CGRect(x: m, y: m, width: plateFrame.width, height: plateFrame.height)
            shadowLayer.contents = hasShadow ? Self.render(size: shadowSize, scale: scale) { ctx in
                self.drawShadow(ctx, plate: plateRect, radius: r, scale: scale)
            } : nil
            shadowLayer.contentsCenter = Self.center(size: shadowSize, cap: m + r + 3)
        }

        shineClip.cornerRadius = min(r, min(plateBounds.width, plateBounds.height) / 2)
        shineClip.isHidden = look.shine < 0.01
        shineLayer.opacity = Float(look.shine)
        let diameter = max(min(plateBounds.width, plateBounds.height) * 2.2, 8)
        shineLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        placeGeometry()
    }

    /// The stretchable middle of an image whose corners are `cap` points.
    private static func center(size: CGSize, cap: CGFloat) -> CGRect {
        guard size.width > 2, size.height > 2 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let cx = min(cap, size.width / 2 - 0.5), cy = min(cap, size.height / 2 - 0.5)
        return CGRect(x: cx / size.width, y: cy / size.height,
                      width: max(0.0001, (size.width - 2 * cx) / size.width), height: max(0.0001, (size.height - 2 * cy) / size.height))
    }

    private func updateEffect(radius r: CGFloat) {
        var key = "none"
        if backdrop != .simulated {
            switch look.backdrop {
            case .none: key = "none"
            case .blur: key = "blur"
            case .liquid: key = "liquid"
            }
        }
        if key != effectKey {
            effectKey = key
            effectView?.removeFromSuperview()
            effectView = nil
            maskRadius = -1
            switch key {
            case "blur":
                let blur = NSVisualEffectView()
                blur.blendingMode = backdrop == .withinWindow ? .withinWindow : .behindWindow
                blur.state = .active
                effectView = blur
            case "liquid":
                effectView = Self.makeGlassView()
            default:
                break
            }
            if let view = effectView { addSubview(view, positioned: .above, relativeTo: shadowHost) }
        }
        guard let view = effectView else { return }
        view.frame = currentFrame
        if let blur = view as? NSVisualEffectView {
            if case .blur(let material) = look.backdrop, blur.material != material { blur.material = material }
            let appearance = NSAppearance(named: look.dark ? .vibrantDark : .vibrantLight)
            if blur.appearance?.name != appearance?.name { blur.appearance = appearance }
            let alpha = CGFloat(clamp(style.opacity, 0.25, 1))
            if abs(blur.alphaValue - alpha) > 0.001 { blur.alphaValue = alpha }
            if abs(maskRadius - r) > 0.5 {
                blur.maskImage = PlateShape.stretchableMask(radius: r)
                maskRadius = r
            }
        } else {
            Self.configureGlassView(view, radius: r, look: look)
        }
    }

    // MARK: Drawing

    private static func render(size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        draw(ctx)
        return ctx.makeImage()
    }

    private func drawDecoration(_ ctx: CGContext, bounds: CGRect, radius r: CGFloat, scale: CGFloat) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let path = PlateShape.path(in: bounds, radius: r)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        // The flat stand-in for a blur, in swatches.
        if backdrop == .simulated, look.backdrop != .none {
            ctx.setFillColor(look.dark ? CGColor(gray: 0.12, alpha: 0.8) : CGColor(gray: 0.98, alpha: 0.74))
            ctx.fill(bounds)
        }

        // Colour.
        if !look.fill.isEmpty, look.fillOpacity > 0.005 {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(look.fillOpacity))
            if look.fill.count == 1 {
                ctx.setFillColor(look.fill[0].cgColor)
                ctx.fill(bounds)
            } else if let gradient = CGGradient(colorsSpace: space, colors: look.fill.map(\.cgColor) as CFArray, locations: nil) {
                let radians = look.angle * .pi / 180
                let start = CGPoint(x: bounds.minX + bounds.width * (0.5 - sin(radians) / 2), y: bounds.minY + bounds.height * (0.5 + cos(radians) / 2))
                let end = CGPoint(x: bounds.minX + bounds.width * (0.5 + sin(radians) / 2), y: bounds.minY + bounds.height * (0.5 - cos(radians) / 2))
                ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }

        // A soft brighter top edge.
        if look.sheen > 0.005,
           let gradient = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: look.sheen), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: bounds.midX, y: bounds.maxY),
                                   end: CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.45), options: [])
        }

        // The Classic shelf's hard gloss band.
        if look.gloss > 0.005 {
            let g = look.gloss
            let colors = [CGColor(gray: 1, alpha: 0.42 * g), CGColor(gray: 1, alpha: 0.14 * g), CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0)]
            if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.49, 0.5, 1]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: bounds.midX, y: bounds.maxY), end: CGPoint(x: bounds.midX, y: bounds.minY), options: [])
            }
        }
        ctx.restoreGState()

        // Inner hairline (Classic).
        if let line = look.innerLine {
            let width = pixelAligned(1)
            let inset = pixelAligned(1.5 * detailScale) + width / 2
            ctx.addPath(PlateShape.path(in: bounds.insetBy(dx: inset, dy: inset), radius: max(r - inset, 0)))
            ctx.setStrokeColor(line.cgColor)
            ctx.setLineWidth(width)
            ctx.strokePath()
        }

        // Rim: a gradient stroke, brighter on top where the light comes from.
        if look.rimTop.alpha > 0.01 || look.rimBottom.alpha > 0.01 {
            let width = pixelAligned(look.rimWidth * detailScale)
            ctx.saveGState()
            ctx.addPath(PlateShape.path(in: bounds.insetBy(dx: width / 2, dy: width / 2), radius: max(r - width / 2, 0)))
            ctx.setLineWidth(width)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            if let gradient = CGGradient(colorsSpace: space, colors: [look.rimTop.cgColor, look.rimBottom.cgColor] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: bounds.midX, y: bounds.maxY), end: CGPoint(x: bounds.midX, y: bounds.minY), options: [])
            }
            ctx.restoreGState()
        }
    }

    private func drawShadow(_ ctx: CGContext, plate: CGRect, radius r: CGFloat, scale: CGFloat) {
        let path = PlateShape.path(in: plate, radius: r)
        // Shadow blur and offset are in device pixels, whatever the CTM says.
        if look.shadowOpacity > 0.005 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -look.shadowOffset * detailScale * scale),
                          blur: look.shadowRadius * 1.1 * detailScale * scale,
                          color: look.shadowColor.with(alpha: look.shadowOpacity).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }
        if look.glowOpacity > 0.01 {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: max(2, 22 * CGFloat(look.glowOpacity)) * detailScale * scale,
                          color: look.glowColor.with(alpha: min(look.glowOpacity, 1)).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }
        // The plate itself stays clear: a translucent plate mustn't show its own shadow.
        ctx.setBlendMode(.clear)
        ctx.addPath(path)
        ctx.fillPath()
    }

    // MARK: Liquid Glass

    private static func makeGlassView() -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.contentView = NSView()
            return glass
        }
        #endif
        return nil
    }

    private static func configureGlassView(_ view: NSView, radius: CGFloat, look: StyleLook) {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            if abs(glass.cornerRadius - radius) > 0.01 { glass.cornerRadius = radius }
            if case .liquid(let clear) = look.backdrop {
                let style: NSGlassEffectView.Style = clear ? .clear : .regular
                if glass.style != style { glass.style = style }
            }
            glass.tintColor = look.glassTint?.nsColor
            let appearance = NSAppearance(named: look.dark ? .darkAqua : .aqua)
            if glass.appearance?.name != appearance?.name { glass.appearance = appearance }
        }
        #endif
    }

    // MARK: Highlight

    private func placeHighlight() {
        let frame = currentFrame
        guard frame.width > 1, !shineClip.isHidden else { return }
        let target: CGPoint
        if let lightPoint {
            target = CGPoint(x: min(max(lightPoint.x - frame.minX, 0), frame.width),
                             y: min(max(lightPoint.y - frame.minY, 0), frame.height))
        } else {
            target = CGPoint(x: frame.width * 0.22, y: frame.height * 1.05)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shineLayer.position = target
        CATransaction.commit()
    }

    private static let highlightImage: CGImage? = {
        let side = 256
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space,
                                        colors: [CGColor(gray: 1, alpha: 0.42), CGColor(gray: 1, alpha: 0.12), CGColor(gray: 1, alpha: 0)] as CFArray,
                                        locations: [0, 0.4, 1]) else { return nil }
        let center = CGPoint(x: side / 2, y: side / 2)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(side) / 2, options: [])
        return ctx.makeImage()
    }()

    /// How far the shadow and glow reach past the plate.
    static func margin(for style: DockStyle) -> CGFloat {
        let look = style.look(dark: true, nativeGlass: false)
        let shadow = style.shadow > 0.01 ? look.shadowRadius * 1.2 + look.shadowOffset : 0
        let glow = CGFloat(style.glow) * 30
        return min(max(ceil(max(shadow, glow)) + 6, 10), 72)
    }
}

/// SwiftUI host for a plate, used by previews and swatches.
struct PlateSwatch: NSViewRepresentable {
    let style: DockStyle
    var dark: Bool?
    var backdrop: PlateView.Backdrop = .simulated
    var detailScale: CGFloat = 0.6
    var inset: CGFloat = 6

    func makeNSView(context: Context) -> PlateView {
        let view = PlateView(style: style, backdrop: backdrop)
        view.detailScale = detailScale
        view.forcedDark = dark
        view.fitInset = inset
        return view
    }

    func updateNSView(_ view: PlateView, context: Context) {
        view.backdrop = backdrop
        view.detailScale = detailScale
        view.forcedDark = dark
        view.fitInset = inset
        view.setStyle(style)
    }
}
