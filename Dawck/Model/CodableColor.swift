import SwiftUI
import AppKit

/// A colour stored as plain sRGB components, so styles and tiles can be saved
/// as JSON. Converted to `Color`, `NSColor` and `CGColor` at the edges.
struct CodableColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(white: Double, alpha: Double = 1) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    private enum CodingKeys: String, CodingKey { case red, green, blue, alpha }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        red = clamp(c.value(.red, 0.5), 0, 1)
        green = clamp(c.value(.green, 0.5), 0, 1)
        blue = clamp(c.value(.blue, 0.5), 0, 1)
        alpha = clamp(c.value(.alpha, 1.0), 0, 1)
    }

    /// `RRGGBB` or `RRGGBBAA`, with or without `#`. Anything else is mid-grey.
    init(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else {
            self.init(red: 0.5, green: 0.5, blue: 0.5)
            return
        }
        if text.count == 6 {
            self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                      blue: Double(value & 0xFF) / 255)
        } else {
            self.init(red: Double((value >> 24) & 0xFF) / 255, green: Double((value >> 16) & 0xFF) / 255,
                      blue: Double((value >> 8) & 0xFF) / 255, alpha: Double(value & 0xFF) / 255)
        }
    }

    init(color: Color) {
        let resolved = color.resolve(in: EnvironmentValues())
        self.init(red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue),
                  alpha: Double(resolved.opacity))
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? NSColor(white: 0.5, alpha: 1)
        self.init(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent),
                  alpha: Double(c.alphaComponent))
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
    var nsColor: NSColor { NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha)) }
    var cgColor: CGColor { CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha)) }

    var hex: String {
        String(format: "%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    /// Perceived brightness (Rec. 601).
    var luminance: Double { 0.299 * red + 0.587 * green + 0.114 * blue }

    func with(alpha newAlpha: Double) -> CodableColor {
        CodableColor(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    /// Linear mix towards `other`; `amount` 0 is self, 1 is other.
    func mixed(with other: CodableColor, _ amount: Double) -> CodableColor {
        let t = clamp(amount, 0, 1)
        return CodableColor(red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                            blue: blue + (other.blue - blue) * t, alpha: alpha + (other.alpha - alpha) * t)
    }

    // MARK: HSL

    var hsl: (h: Double, s: Double, l: Double) {
        let maxC = max(red, green, blue), minC = min(red, green, blue)
        let l = (maxC + minC) / 2
        guard maxC - minC > 0.00001 else { return (0, 0, l) }
        let d = maxC - minC
        let s = l > 0.5 ? d / (2 - maxC - minC) : d / (maxC + minC)
        var h: Double
        if maxC == red { h = (green - blue) / d + (green < blue ? 6 : 0) }
        else if maxC == green { h = (blue - red) / d + 2 }
        else { h = (red - green) / d + 4 }
        h /= 6
        return (h, s, l)
    }

    init(h: Double, s: Double, l: Double, alpha: Double = 1) {
        let s = clamp(s, 0, 1), l = clamp(l, 0, 1)
        guard s > 0.00001 else { self.init(red: l, green: l, blue: l, alpha: alpha); return }
        func hue(_ p: Double, _ q: Double, _ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 1.0 / 2 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        let hh = h - floor(h)
        self.init(red: hue(p, q, hh + 1.0 / 3), green: hue(p, q, hh), blue: hue(p, q, hh - 1.0 / 3), alpha: alpha)
    }

    /// The same hue at a given lightness ("tone") and a scaled saturation —
    /// the basis of the Material style's tonal surfaces and containers.
    func tone(_ lightness: Double, saturation scale: Double = 1) -> CodableColor {
        let value = hsl
        return CodableColor(h: value.h, s: value.s * scale, l: lightness, alpha: alpha)
    }

    func hueRotated(by fraction: Double) -> CodableColor {
        let value = hsl
        return CodableColor(h: value.h + fraction, s: value.s, l: value.l, alpha: alpha)
    }

    static let white = CodableColor(white: 1)
    static let black = CodableColor(white: 0)
}
