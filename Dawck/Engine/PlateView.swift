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
/// underneath, and the colour, gloss, rim and pointer highlight on top.
///
/// Everything is a layer that the render server composites; hovering moves a
/// single pre-rendered highlight and nothing else is redrawn.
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
    /// Shrinks radii and strokes for small previews.
    var detailScale: CGFloat = 1 { didSet { if detailScale != oldValue { refresh() } } }
    var plateFrame: CGRect = .zero { didSet { if plateFrame != oldValue { needsLayout = true } } }
    /// Forces dark or light regardless of the view's appearance (previews).
    var forcedDark: Bool? { didSet { if forcedDark != oldValue { refresh() } } }
    /// When set, the plate fills the view's bounds less this inset.
    var fitInset: CGFloat? { didSet { if fitInset != oldValue { needsLayout = true } } }

    private let shadowHost = NSView()
    private let shadowLayer = CALayer()
    private let glowLayer = CALayer()
    private let shadowMask = CAShapeLayer()
    private let glowMask = CAShapeLayer()

    private var effectView: NSView?
    private var effectKey: String?
    private var maskRadius: CGFloat = -1

    private let decor = NSView()
    private let baseLayer = CALayer()
    private let fillLayer = CAGradientLayer()
    private let sheenLayer = CAGradientLayer()
    private let glossLayer = CAGradientLayer()
    private let shineLayer = CALayer()
    private let innerLine = CAShapeLayer()
    private let rimLayer = CAGradientLayer()
    private let rimMask = CAShapeLayer()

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
        shadowHost.layer?.addSublayer(glowLayer)
        shadowLayer.mask = shadowMask
        glowLayer.mask = glowMask
        for mask in [shadowMask, glowMask] {
            mask.fillRule = .evenOdd
            mask.fillColor = CGColor(gray: 0, alpha: 1)
        }
        addSubview(shadowHost)

        decor.wantsLayer = true
        decor.layer?.masksToBounds = true
        for sub in [baseLayer, fillLayer, sheenLayer, glossLayer, shineLayer, innerLine, rimLayer] {
            decor.layer?.addSublayer(sub)
        }
        rimLayer.mask = rimMask
        rimMask.fillColor = nil
        rimMask.strokeColor = CGColor(gray: 0, alpha: 1)
        innerLine.fillColor = nil
        shineLayer.contents = Self.highlightImage
        shineLayer.contentsGravity = .resize
        addSubview(decor)

        cancellable = SystemGlass.shared.$amount.dropFirst().sink { [weak self] _ in
            guard let self, self.style.followsSystemGlass else { return }
            self.refresh()
        }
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
        lightPoint = point
        placeHighlight()
    }

    override func layout() {
        super.layout()
        if let fitInset { plateFrame = bounds.insetBy(dx: fitInset, dy: fitInset) }
        shadowHost.frame = bounds
        effectView?.frame = plateFrame
        decor.frame = plateFrame
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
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

    // MARK: Refresh

    func refresh() {
        let native = SystemGlass.hasNativeGlass && backdrop != .simulated
        look = style.look(dark: isDark, nativeGlass: native, glassBias: SystemGlass.shared.bias)
        guard plateFrame.width > 1, plateFrame.height > 1 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let r = style.resolvedCornerRadius(for: plateFrame.size) * detailScale
        let bounds = CGRect(origin: .zero, size: plateFrame.size)
        updateEffect(radius: r)

        if let layer = decor.layer {
            layer.cornerRadius = r
            layer.cornerCurve = .continuous
        }

        // Base: the flat stand-in for a blur in swatches.
        baseLayer.frame = bounds
        if backdrop == .simulated, look.backdrop != .none {
            baseLayer.backgroundColor = look.dark ? CGColor(gray: 0.12, alpha: 0.78) : CGColor(gray: 0.98, alpha: 0.72)
            baseLayer.isHidden = false
        } else {
            baseLayer.isHidden = true
        }

        // Colour
        fillLayer.frame = bounds
        var colors = look.fill.map(\.cgColor)
        if colors.count == 1 { colors.append(colors[0]) }
        fillLayer.colors = colors
        fillLayer.isHidden = colors.isEmpty || look.fillOpacity < 0.005
        fillLayer.opacity = Float(look.fillOpacity)
        let radians = look.angle * .pi / 180
        fillLayer.startPoint = CGPoint(x: 0.5 - sin(radians) / 2, y: 0.5 + cos(radians) / 2)
        fillLayer.endPoint = CGPoint(x: 0.5 + sin(radians) / 2, y: 0.5 - cos(radians) / 2)

        // A soft brighter top edge.
        sheenLayer.frame = bounds
        sheenLayer.colors = [CGColor(gray: 1, alpha: look.sheen), CGColor(gray: 1, alpha: 0)]
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 1)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.45)
        sheenLayer.isHidden = look.sheen < 0.005

        // The Classic shelf's hard gloss band across the top half.
        glossLayer.frame = bounds
        let g = look.gloss
        glossLayer.colors = [CGColor(gray: 1, alpha: 0.42 * g), CGColor(gray: 1, alpha: 0.14 * g),
                             CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0)]
        glossLayer.locations = [0, 0.49, 0.5, 1]
        glossLayer.startPoint = CGPoint(x: 0.5, y: 1)
        glossLayer.endPoint = CGPoint(x: 0.5, y: 0)
        glossLayer.isHidden = g < 0.005

        // Inner hairline (Classic).
        if let line = look.innerLine {
            innerLine.isHidden = false
            innerLine.frame = bounds
            let inset = 1.5 * detailScale
            innerLine.path = PlateShape.path(in: bounds.insetBy(dx: inset, dy: inset), radius: max(r - inset, 0))
            innerLine.strokeColor = line.cgColor
            innerLine.lineWidth = 1
        } else {
            innerLine.isHidden = true
        }

        // Rim: a gradient stroke, brighter on the side the light comes from.
        rimLayer.frame = bounds
        rimLayer.colors = [look.rimTop.cgColor, look.rimBottom.cgColor]
        rimLayer.startPoint = CGPoint(x: 0.5, y: 1)
        rimLayer.endPoint = CGPoint(x: 0.5, y: 0)
        let width = max(0.5, look.rimWidth * detailScale)
        rimMask.frame = bounds
        rimMask.path = PlateShape.path(in: bounds.insetBy(dx: width / 2, dy: width / 2), radius: max(r - width / 2, 0))
        rimMask.lineWidth = width
        rimLayer.isHidden = look.rimTop.alpha < 0.01 && look.rimBottom.alpha < 0.01

        // Pointer highlight.
        let diameter = max(min(bounds.width, bounds.height) * 2.2, 8)
        shineLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        shineLayer.opacity = Float(look.shine)
        shineLayer.isHidden = look.shine < 0.01
        placeHighlight()

        applyShadows(radius: r)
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
        view.frame = plateFrame
        if let blur = view as? NSVisualEffectView {
            if case .blur(let material) = look.backdrop { blur.material = material }
            blur.appearance = NSAppearance(named: look.dark ? .vibrantDark : .vibrantLight)
            blur.alphaValue = CGFloat(clamp(style.opacity, 0.25, 1))
            if abs(maskRadius - r) > 0.5 {
                blur.maskImage = PlateShape.stretchableMask(radius: r)
                maskRadius = r
            }
        } else {
            Self.configureGlassView(view, radius: r, look: look)
        }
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
            glass.cornerRadius = radius
            if case .liquid(let clear) = look.backdrop { glass.style = clear ? .clear : .regular }
            glass.tintColor = look.glassTint?.nsColor
            glass.appearance = NSAppearance(named: look.dark ? .darkAqua : .aqua)
        }
        #endif
    }

    // MARK: Highlight

    private func placeHighlight() {
        guard plateFrame.width > 1 else { return }
        let target: CGPoint
        if let lightPoint {
            target = CGPoint(x: min(max(lightPoint.x - plateFrame.minX, 0), plateFrame.width),
                             y: min(max(lightPoint.y - plateFrame.minY, 0), plateFrame.height))
        } else {
            target = CGPoint(x: plateFrame.width * 0.22, y: plateFrame.height * 1.05)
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

    // MARK: Shadow and glow

    private func applyShadows(radius r: CGFloat) {
        let path = PlateShape.path(in: plateFrame, radius: r)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = path
        shadowLayer.shadowColor = look.shadowColor.cgColor
        shadowLayer.shadowOpacity = Float(look.shadowOpacity)
        shadowLayer.shadowRadius = look.shadowRadius * 0.6 * detailScale
        shadowLayer.shadowOffset = CGSize(width: 0, height: -look.shadowOffset * detailScale)
        shadowLayer.isHidden = look.shadowOpacity < 0.005

        glowLayer.frame = bounds
        glowLayer.shadowPath = path
        glowLayer.shadowColor = look.glowColor.cgColor
        glowLayer.shadowOpacity = Float(min(look.glowOpacity * 0.9, 1))
        glowLayer.shadowRadius = max(1, 18 * CGFloat(look.glowOpacity)) * 0.6 * detailScale
        glowLayer.shadowOffset = .zero
        glowLayer.isHidden = look.glowOpacity < 0.01

        // Both stay outside the plate: a translucent plate mustn't show its own shadow.
        let outside = CGMutablePath()
        outside.addRect(bounds.insetBy(dx: -8, dy: -8))
        outside.addPath(path)
        for mask in [shadowMask, glowMask] {
            mask.frame = bounds
            mask.path = outside
        }
    }

    /// How far the shadow and glow reach past the plate.
    static func margin(for style: DockStyle) -> CGFloat {
        let look = style.look(dark: true, nativeGlass: false)
        let shadow = look.shadowRadius * 1.2 * CGFloat(style.shadow > 0.01 ? 1 : 0) + look.shadowOffset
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
