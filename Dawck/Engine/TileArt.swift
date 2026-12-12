import AppKit
import CoreImage

/// How an app icon is drawn.
enum IconTreatment: Hashable {
    case original
    case mono
    /// Recoloured between two tones of the style, like Android's themed icons.
    case themed(dark: CodableColor, light: CodableColor)

    var key: String {
        switch self {
        case .original: return "o"
        case .mono: return "m"
        case .themed(let dark, let light): return "t\(dark.hex)\(light.hex)"
        }
    }
}

/// Renders and caches the bitmaps tile layers show. Each is drawn once, at the
/// largest size its tile reaches (magnified included), so a dock at rest
/// stays crisp and hovering only moves textures that already exist.
final class TileArt {
    static let shared = TileArt()

    private final class Box {
        let image: CGImage
        let made = Date()
        init(_ image: CGImage) { self.image = image }
    }

    private let cache = NSCache<NSString, Box>()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    private init() { cache.totalCostLimit = 64 * 1024 * 1024 }

    func removeAll() { cache.removeAllObjects() }

    private func cached(_ key: String, maxAge: TimeInterval = 900, make: () -> CGImage?) -> CGImage? {
        if let box = cache.object(forKey: key as NSString), Date().timeIntervalSince(box.made) < maxAge { return box.image }
        guard let image = make() else { return nil }
        cache.setObject(Box(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: max(width, 1), height: max(height, 1), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func drawing(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    func rasterize(_ image: NSImage, pixels: Int, inset: CGFloat = 0) -> CGImage? {
        guard let ctx = context(width: pixels, height: pixels) else { return nil }
        ctx.interpolationQuality = .high
        let side = CGFloat(pixels)
        drawing(ctx) {
            image.draw(in: NSRect(x: side * inset, y: side * inset, width: side * (1 - 2 * inset), height: side * (1 - 2 * inset)),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                       hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
        return ctx.makeImage()
    }

    private func treated(_ image: CGImage, _ treatment: IconTreatment) -> CGImage {
        let input = CIImage(cgImage: image)
        var output: CIImage?
        switch treatment {
        case .original:
            return image
        case .mono:
            let filter = CIFilter(name: "CIColorControls")
            filter?.setValue(input, forKey: kCIInputImageKey)
            filter?.setValue(0, forKey: kCIInputSaturationKey)
            filter?.setValue(1.05, forKey: kCIInputContrastKey)
            output = filter?.outputImage
        case .themed(let dark, let light):
            let grey = CIFilter(name: "CIColorControls")
            grey?.setValue(input, forKey: kCIInputImageKey)
            grey?.setValue(0, forKey: kCIInputSaturationKey)
            grey?.setValue(1.15, forKey: kCIInputContrastKey)
            let ramp = CIFilter(name: "CIFalseColor")
            ramp?.setValue(grey?.outputImage, forKey: kCIInputImageKey)
            ramp?.setValue(CIColor(cgColor: dark.cgColor), forKey: "inputColor0")
            ramp?.setValue(CIColor(cgColor: light.cgColor), forKey: "inputColor1")
            output = ramp?.outputImage
        }
        guard let output, let result = ciContext.createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: space) else {
            return image
        }
        return result
    }

    // MARK: Files

    func fileIcon(path: String, customIconPath: String?, pixels: Int, treatment: IconTreatment) -> CGImage? {
        cached("f|\(path)|\(customIconPath ?? "")|\(pixels)|\(treatment.key)") {
            let source: NSImage
            if let customIconPath, !customIconPath.isEmpty, let custom = Self.loadCustomIcon(customIconPath) {
                source = custom
            } else {
                source = NSWorkspace.shared.icon(forFile: path)
            }
            return rasterize(source, pixels: pixels).map { treated($0, treatment) }
        }
    }

    /// Custom icons come from paths the user (or a profile) named: checked to
    /// be a regular image file of sane size before any decoder sees them.
    static func loadCustomIcon(_ path: String) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        guard ["png", "jpg", "jpeg", "tiff", "tif", "icns", "heic", "gif"].contains(url.pathExtension.lowercased()),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 20 * 1024 * 1024 else { return nil }
        return NSImage(contentsOf: url)
    }

    // MARK: Squircle tiles (websites, actions)

    /// The body of an app-style icon: a squircle at the proportions macOS app
    /// icons use, so these tiles sit level with real apps.
    private func iconBody(_ side: CGFloat) -> CGRect {
        let size = side * 0.82
        return CGRect(x: (side - size) / 2, y: (side - size) / 2 - side * 0.01, width: size, height: size)
    }

    private func drawBody(_ ctx: CGContext, side: CGFloat, top: CodableColor, bottom: CodableColor, circle: Bool) -> CGPath {
        let body = iconBody(side)
        let path = circle ? CGPath(ellipseIn: body, transform: nil) : PlateShape.path(in: body, radius: body.width * 0.225)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.035, color: CGColor(gray: 0, alpha: 0.28))
        ctx.addPath(path)
        ctx.setFillColor(bottom.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let gradient = CGGradient(colorsSpace: space, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])
        }
        // A whisper of top light, as on Apple's own icons.
        if let sheen = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.22), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(sheen, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.midY), options: [])
        }
        ctx.restoreGState()
        return path
    }

    /// An action tile: a white symbol on a gradient of the tile's colour — or,
    /// themed, the style's tones on a circle.
    func actionIcon(symbol: String, tint: CodableColor, pixels: Int, themed: (container: CodableColor, on: CodableColor)?) -> CGImage? {
        let themeKey = themed.map { "\($0.container.hex)\($0.on.hex)" } ?? "-"
        return cached("a|\(symbol)|\(tint.hex)|\(pixels)|\(themeKey)") {
            guard let ctx = context(width: pixels, height: pixels) else { return nil }
            let side = CGFloat(pixels)
            let top = themed?.container ?? tint.mixed(with: .white, 0.22)
            let bottom = themed?.container ?? tint.mixed(with: .black, 0.08)
            let body = iconBody(side)
            _ = drawBody(ctx, side: side, top: top, bottom: bottom, circle: themed != nil)
            if let glyph = symbolImage(symbol, pointSize: body.height * 0.46, color: (themed?.on ?? .white).nsColor) {
                let rect = fit(glyph.size, in: body.insetBy(dx: body.width * 0.22, dy: body.height * 0.22))
                drawing(ctx) { glyph.draw(in: rect) }
            }
            return ctx.makeImage()
        }
    }

    /// A website tile: the site's own icon on a plate, or its initial on a
    /// colour picked from its name until the icon arrives.
    func websiteIcon(host: String, favicon: NSImage?, tint: CodableColor, pixels: Int, dark: Bool,
                     themed: (container: CodableColor, on: CodableColor)?) -> CGImage? {
        let themeKey = themed.map { "\($0.container.hex)\($0.on.hex)" } ?? "-"
        return cached("w|\(host)|\(favicon != nil)|\(tint.hex)|\(pixels)|\(dark)|\(themeKey)") {
            guard let ctx = context(width: pixels, height: pixels) else { return nil }
            let side = CGFloat(pixels)
            let body = iconBody(side)
            if let favicon {
                let plate = themed?.container ?? (dark ? CodableColor(hex: "2C2C30") : CodableColor(white: 1))
                let path = drawBody(ctx, side: side, top: plate, bottom: plate.mixed(with: .black, dark ? 0.1 : 0.05), circle: themed != nil)
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                let inner = body.insetBy(dx: body.width * 0.17, dy: body.height * 0.17)
                if var picture = rasterize(favicon, pixels: Int(inner.width.rounded(.up)) * 2) {
                    if let themed { picture = treated(picture, .themed(dark: themed.on, light: themed.container.mixed(with: themed.on, 0.15))) }
                    ctx.interpolationQuality = .high
                    ctx.draw(picture, in: inner)
                }
                ctx.restoreGState()
            } else {
                let top = themed?.container ?? tint.mixed(with: .white, 0.2)
                let bottom = themed?.container ?? tint.mixed(with: .black, 0.1)
                _ = drawBody(ctx, side: side, top: top, bottom: bottom, circle: themed != nil)
                let letter = String(host.prefix(1)).uppercased()
                let font = NSFont.systemFont(ofSize: body.height * 0.5, weight: .bold)
                let text = NSAttributedString(string: letter, attributes: [.font: font, .foregroundColor: (themed?.on ?? .white).nsColor])
                let size = text.size()
                drawing(ctx) { text.draw(at: NSPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2)) }
            }
            return ctx.makeImage()
        }
    }

    // MARK: Symbols

    private func symbolImage(_ name: String, pointSize: CGFloat, color: NSColor, weight: NSFont.Weight = .semibold) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "questionmark.square.dashed", accessibilityDescription: nil) else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return base.withSymbolConfiguration(configuration)
    }

    private func fit(_ size: NSSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    /// A tinted SF Symbol centred in a square bitmap.
    func symbol(_ name: String, fill fraction: CGFloat, color: NSColor, pixels: Int, weight: NSFont.Weight = .medium) -> CGImage? {
        let colorKey = CodableColor(nsColor: color)
        return cached("s|\(name)|\(Int(fraction * 100))|\(colorKey.hex)\(Int(colorKey.alpha * 100))|\(pixels)|\(weight.rawValue)") {
            guard let ctx = context(width: pixels, height: pixels),
                  let glyph = symbolImage(name, pointSize: CGFloat(pixels) * fraction, color: color, weight: weight) else { return nil }
            let side = CGFloat(pixels)
            let box = CGRect(x: side * (1 - fraction) / 2, y: side * (1 - fraction) / 2, width: side * fraction, height: side * fraction)
            drawing(ctx) { glyph.draw(in: fit(glyph.size, in: box)) }
            return ctx.makeImage()
        }
    }

    // MARK: Groups

    func groupIcon(memberPaths: [String], pixels: Int, treatment: IconTreatment) -> CGImage? {
        cached("g|\(memberPaths.prefix(4).joined(separator: ","))|\(pixels)|\(treatment.key)") {
            guard let ctx = context(width: pixels, height: pixels) else { return nil }
            ctx.interpolationQuality = .high
            let side = CGFloat(pixels)
            let pad = side * 0.14, gap = side * 0.04
            let cell = (side - 2 * pad - gap) / 2
            for (index, path) in memberPaths.prefix(4).enumerated() {
                let col = CGFloat(index % 2), row = CGFloat(index / 2)
                let rect = CGRect(x: pad + col * (cell + gap), y: side - pad - cell - row * (cell + gap), width: cell, height: cell)
                if let icon = fileIcon(path: path, customIconPath: nil, pixels: Int(cell.rounded(.up)) * 2, treatment: treatment) {
                    ctx.draw(icon, in: rect)
                }
            }
            return ctx.makeImage()
        }
    }

    // MARK: Badges

    func countBadge(_ count: Int, pixels: Int) -> CGImage? {
        cached("b|\(count)|\(pixels)") {
            let width = pixels, height = Int(Double(pixels) * 0.64)
            guard let ctx = context(width: width, height: height) else { return nil }
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                               cornerWidth: CGFloat(height) / 2, cornerHeight: CGFloat(height) / 2, transform: nil))
            ctx.fillPath()
            let text = NSAttributedString(string: count > 99 ? "99+" : "\(count)", attributes: [
                .font: NSFont.systemFont(ofSize: CGFloat(height) * 0.68, weight: .bold), .foregroundColor: NSColor.white])
            let size = text.size()
            drawing(ctx) { text.draw(at: NSPoint(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2)) }
            return ctx.makeImage()
        }
    }

    func minusBadge(pixels: Int) -> CGImage? {
        cached("m|\(pixels)") {
            guard let ctx = context(width: pixels, height: pixels) else { return nil }
            let side = CGFloat(pixels)
            ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.03), blur: side * 0.08, color: CGColor(gray: 0, alpha: 0.35))
            ctx.setFillColor(CGColor(gray: 0.32, alpha: 0.95))
            ctx.fillEllipse(in: CGRect(x: side * 0.08, y: side * 0.08, width: side * 0.84, height: side * 0.84))
            ctx.setShadow(offset: .zero, blur: 0)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(side * 0.1)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: side * 0.3, y: side * 0.5))
            ctx.addLine(to: CGPoint(x: side * 0.7, y: side * 0.5))
            ctx.strokePath()
            return ctx.makeImage()
        }
    }

    func text(_ string: String, color: NSColor, height: CGFloat, scale: CGFloat) -> CGImage? {
        let font = NSFont.systemFont(ofSize: height * 0.58, weight: .semibold)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let size = attributed.size()
        guard let ctx = context(width: Int(ceil((size.width + 2) * scale)), height: Int(ceil(height * scale))) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        drawing(ctx) { attributed.draw(at: NSPoint(x: 1, y: (height - size.height) / 2)) }
        return ctx.makeImage()
    }

    // MARK: Live icons

    func calendarIcon(date: Date, pixels: Int, treatment: IconTreatment) -> CGImage? {
        let calendar = Calendar.current
        let day = calendar.component(.day, from: date)
        let weekday = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1].uppercased()
        return cached("cal|\(day)|\(weekday)|\(pixels)|\(treatment.key)", maxAge: 3600) {
            guard let ctx = context(width: pixels, height: pixels) else { return nil }
            let side = CGFloat(pixels)
            let body = iconBody(side)
            _ = drawBody(ctx, side: side, top: .white, bottom: CodableColor(white: 0.96), circle: false)
            let red = NSColor(srgbRed: 0.98, green: 0.22, blue: 0.2, alpha: 1)
            let weekdayText = NSAttributedString(string: weekday, attributes: [
                .font: NSFont.systemFont(ofSize: body.height * 0.15, weight: .semibold), .foregroundColor: red])
            let dayText = NSAttributedString(string: "\(day)", attributes: [
                .font: NSFont.systemFont(ofSize: body.height * 0.52, weight: .light), .foregroundColor: NSColor(white: 0.1, alpha: 1)])
            drawing(ctx) {
                let w = weekdayText.size()
                weekdayText.draw(at: NSPoint(x: body.midX - w.width / 2, y: body.maxY - body.height * 0.3))
                let d = dayText.size()
                dayText.draw(at: NSPoint(x: body.midX - d.width / 2, y: body.minY + body.height * 0.06))
            }
            guard let image = ctx.makeImage() else { return nil }
            return treated(image, treatment)
        }
    }

    func clockIcon(date: Date, pixels: Int, treatment: IconTreatment) -> CGImage? {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0, minute = parts.minute ?? 0
        return cached("clk|\(hour % 12)|\(minute)|\(pixels)|\(treatment.key)", maxAge: 120) {
            guard let ctx = context(width: pixels, height: pixels) else { return nil }
            let side = CGFloat(pixels)
            let body = iconBody(side)
            _ = drawBody(ctx, side: side, top: CodableColor(white: 0.14), bottom: CodableColor(white: 0.06), circle: false)
            let center = CGPoint(x: body.midX, y: body.midY)
            let dial = body.width * 0.4
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: center.x - dial, y: center.y - dial, width: dial * 2, height: dial * 2))
            ctx.setStrokeColor(CGColor(gray: 0.15, alpha: 1))
            for tick in 0..<12 {
                let angle = CGFloat(tick) / 12 * 2 * .pi
                let long = tick % 3 == 0
                let outer = dial * 0.93, inner = dial * (long ? 0.74 : 0.84)
                ctx.setLineWidth(side * (long ? 0.018 : 0.01))
                ctx.move(to: CGPoint(x: center.x + sin(angle) * inner, y: center.y + cos(angle) * inner))
                ctx.addLine(to: CGPoint(x: center.x + sin(angle) * outer, y: center.y + cos(angle) * outer))
                ctx.strokePath()
            }
            func hand(_ angle: CGFloat, _ length: CGFloat, _ width: CGFloat) {
                ctx.setStrokeColor(CGColor(gray: 0.1, alpha: 1))
                ctx.setLineWidth(width)
                ctx.setLineCap(.round)
                ctx.move(to: center)
                ctx.addLine(to: CGPoint(x: center.x + sin(angle) * length, y: center.y + cos(angle) * length))
                ctx.strokePath()
            }
            hand((CGFloat(hour % 12) + CGFloat(minute) / 60) / 12 * 2 * .pi, dial * 0.5, side * 0.032)
            hand(CGFloat(minute) / 60 * 2 * .pi, dial * 0.76, side * 0.024)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0.6, blue: 0.1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: center.x - side * 0.02, y: center.y - side * 0.02, width: side * 0.04, height: side * 0.04))
            guard let image = ctx.makeImage() else { return nil }
            return treated(image, treatment)
        }
    }

    /// A soft round bloom per colour, for hover glow and the glow indicator.
    func glow(color: CodableColor) -> CGImage? {
        cached("glow|\(color.hex)|\(Int(color.alpha * 100))", maxAge: .infinity) {
            let side = 128
            guard let ctx = context(width: side, height: side),
                  let gradient = CGGradient(colorsSpace: space, colors: [color.with(alpha: 0.9).cgColor, color.with(alpha: 0.28).cgColor,
                                                                          color.with(alpha: 0).cgColor] as CFArray, locations: [0, 0.5, 1]) else { return nil }
            let center = CGPoint(x: side / 2, y: side / 2)
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(side) / 2, options: [])
            return ctx.makeImage()
        }
    }
}
