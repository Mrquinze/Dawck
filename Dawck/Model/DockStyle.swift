import AppKit
import SwiftUI

/// What the plate behind the tiles is made of. Five families, each good in
/// light and dark.
enum StyleMaterial: String, Codable, CaseIterable, Identifiable {
    /// Apple's Liquid Glass on macOS 26 and later; a close custom glass before.
    case liquidGlass
    /// The soft, frosted vibrancy macOS had before Liquid Glass.
    case vibrancy
    /// Tonal surfaces, themed icons and pill indicators, after Android on Pixel.
    case material
    /// A smoked or pearl shelf with a glossy top edge — the Aqua-era Dock.
    case classic
    /// A palette painted straight onto the plate.
    case gradient

    var id: String { rawValue }

    var label: String {
        switch self {
        case .liquidGlass: return "Liquid Glass"
        case .vibrancy: return "Soft Vibrancy"
        case .material: return "Material"
        case .classic: return "Classic"
        case .gradient: return "Gradient"
        }
    }

    var blurb: String {
        switch self {
        case .liquidGlass: return "Clear, refractive glass that bends what's behind it."
        case .vibrancy: return "Frosted and quiet, like the Mac before Liquid Glass."
        case .material: return "Tonal colour, themed icons and soft pills, like a Pixel."
        case .classic: return "A glossy smoked or pearl shelf with a bright top edge."
        case .gradient: return "Your palette, painted edge to edge."
        }
    }

    var symbol: String {
        switch self {
        case .liquidGlass: return "drop.halffull"
        case .vibrancy: return "circle.lefthalf.filled"
        case .material: return "circle.hexagongrid.fill"
        case .classic: return "dock.rectangle"
        case .gradient: return "paintpalette.fill"
        }
    }
}

enum StyleAppearance: String, Codable, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    var symbol: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    func isDark(system: Bool) -> Bool {
        switch self {
        case .auto: return system
        case .light: return false
        case .dark: return true
        }
    }
}

/// How app icons are drawn.
enum IconStyle: String, Codable, CaseIterable, Identifiable {
    /// As the app made them.
    case original
    /// Recoloured into the style's tones, like Android's themed icons.
    case tinted
    /// Greyscale.
    case mono

    var id: String { rawValue }
    var label: String {
        switch self {
        case .original: return "Original"
        case .tinted: return "Themed"
        case .mono: return "Mono"
        }
    }
}

/// The backing shape behind widget, action and website tiles.
enum TileShape: String, Codable, CaseIterable, Identifiable {
    case squircle, rounded, circle, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .squircle: return "Squircle"
        case .rounded: return "Rounded"
        case .circle: return "Circle"
        case .none: return "None"
        }
    }

    func cornerRadius(width: CGFloat, height: CGFloat) -> CGFloat {
        let side = min(width, height)
        switch self {
        case .squircle: return side * 0.25
        case .rounded: return side * 0.14
        case .circle: return side / 2
        case .none: return 0
        }
    }
}

/// A complete look for a dock. Saved as JSON; every field falls back on its
/// own when missing, so a look saved by another version still loads.
struct DockStyle: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String = "Custom"

    var material: StyleMaterial = .vibrancy
    var appearance: StyleAppearance = .auto
    /// One to five colours: the wash on glass and vibrancy, the seed for
    /// Material, the paint for Gradient.
    var colors: [CodableColor] = [CodableColor(hex: "4F7CFF")]
    /// Degrees clockwise from straight down (0 ↓, 45 ↘, 90 →).
    var angle: Double = 45
    /// How much colour the plate carries.
    var tint: Double = 0.2
    var opacity: Double = 1
    var cornerRadius: Double = 20
    var capsule = false
    var padding: Double = 8
    /// The bright edge or hairline.
    var border: Double = 0.6
    /// The highlight that follows the pointer across the plate.
    var shine: Double = 0.35
    var shadow: Double = 0.6
    var glow: Double = 0
    /// Liquid Glass: clear instead of frosted.
    var clearGlass = false
    var tileShape: TileShape = .squircle
    var tileBacking: Double = 0.35
    var iconStyle: IconStyle = .original
    /// Lets the macOS 27 clear↔opaque glass slider move this look too.
    var followsSystemGlass = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case id, name, material, appearance, colors, angle, tint, opacity, cornerRadius, capsule, padding, border,
             shine, shadow, glow, clearGlass, tileShape, tileBacking, iconStyle, followsSystemGlass
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DockStyle()
        id = c.value(.id, UUID())
        name = String(c.value(.name, d.name).prefix(80))
        material = c.value(.material, d.material)
        appearance = c.value(.appearance, d.appearance)
        colors = c.value(.colors, d.colors)
        angle = c.value(.angle, d.angle)
        tint = c.value(.tint, d.tint)
        opacity = c.value(.opacity, d.opacity)
        cornerRadius = c.value(.cornerRadius, d.cornerRadius)
        capsule = c.value(.capsule, d.capsule)
        padding = c.value(.padding, d.padding)
        border = c.value(.border, d.border)
        shine = c.value(.shine, d.shine)
        shadow = c.value(.shadow, d.shadow)
        glow = c.value(.glow, d.glow)
        clearGlass = c.value(.clearGlass, d.clearGlass)
        tileShape = c.value(.tileShape, d.tileShape)
        tileBacking = c.value(.tileBacking, d.tileBacking)
        iconStyle = c.value(.iconStyle, d.iconStyle)
        followsSystemGlass = c.value(.followsSystemGlass, d.followsSystemGlass)
        sanitize()
    }

    mutating func sanitize() {
        if colors.isEmpty { colors = [CodableColor(hex: "4F7CFF")] }
        if colors.count > 5 { colors = Array(colors.prefix(5)) }
        angle = clamp(angle, -360, 720)
        tint = clamp(tint, 0, 1)
        opacity = clamp(opacity, 0.25, 1)
        cornerRadius = clamp(cornerRadius, 0, 48)
        padding = clamp(padding, 2, 28)
        border = clamp(border, 0, 1)
        shine = clamp(shine, 0, 1)
        shadow = clamp(shadow, 0, 1)
        glow = clamp(glow, 0, 1)
        tileBacking = clamp(tileBacking, 0, 1)
    }

    var seed: CodableColor { colors.first ?? CodableColor(hex: "4F7CFF") }

    func resolvedCornerRadius(for size: CGSize) -> CGFloat {
        let limit = min(size.width, size.height) / 2
        return capsule ? limit : min(CGFloat(cornerRadius), limit)
    }

    func isDark(system: Bool) -> Bool { appearance.isDark(system: system) }

    /// A copy with a new identity, so saving it can't overwrite where it came from.
    func copy(named newName: String? = nil) -> DockStyle {
        var copy = self
        copy.id = UUID()
        if let newName { copy.name = newName }
        return copy
    }

    func applying(_ palette: Palette) -> DockStyle {
        var copy = self
        copy.colors = palette.colors
        copy.angle = palette.angle
        return copy
    }
}

// MARK: - Resolved look

/// A style worked out for one appearance: the concrete colours and materials
/// every layer of a plate and its tiles is drawn with.
struct StyleLook: Equatable {
    enum Backdrop: Equatable {
        case none
        case blur(NSVisualEffectView.Material)
        case liquid(clear: Bool)
    }

    var dark: Bool
    var backdrop: Backdrop
    /// Liquid Glass tint, if any.
    var glassTint: CodableColor?
    var fill: [CodableColor]
    var fillOpacity: Double
    var angle: Double
    /// The hard-edged gloss band on a Classic shelf.
    var gloss: Double
    /// A soft brightening towards the top edge.
    var sheen: Double
    var rimTop: CodableColor
    var rimBottom: CodableColor
    var rimWidth: CGFloat
    var innerLine: CodableColor?
    var shadowColor: CodableColor
    var shadowOpacity: Double
    var shadowRadius: CGFloat
    var shadowOffset: CGFloat
    var glowColor: CodableColor
    var glowOpacity: Double
    var shine: Double
    var foreground: CodableColor
    /// Behind widget, action and website tiles.
    var backing: CodableColor
    /// Themed-icon tones.
    var container: CodableColor
    var onContainer: CodableColor
    var indicator: CodableColor
    var accent: CodableColor
}

extension DockStyle {
    /// Works the style out for light or dark. `nativeGlass` is false where
    /// Apple's Liquid Glass can't be used (before macOS 26, or in a swatch).
    func look(dark: Bool, nativeGlass: Bool, glassBias: Double = 0) -> StyleLook {
        let p0 = seed
        let pLast = colors.last ?? p0
        let ink = dark ? CodableColor(white: 1) : CodableColor(hex: "1C1C1E")
        let blurMaterial: NSVisualEffectView.Material = dark ? .hudWindow : .popover
        let bias = followsSystemGlass ? glassBias : 0
        let alpha = clamp(opacity + bias * 0.12, 0.25, 1)

        var look = StyleLook(
            dark: dark, backdrop: .blur(blurMaterial), glassTint: nil,
            fill: colors, fillOpacity: tint * 0.6, angle: angle,
            gloss: 0, sheen: 0.1,
            rimTop: CodableColor(white: 1, alpha: (dark ? 0.22 : 0.75) * border),
            rimBottom: CodableColor(white: dark ? 1 : 0, alpha: (dark ? 0.06 : 0.06) * border),
            rimWidth: 1, innerLine: nil,
            shadowColor: .black, shadowOpacity: 0.3 * shadow, shadowRadius: 22, shadowOffset: 7,
            glowColor: pLast, glowOpacity: glow,
            shine: shine,
            foreground: ink,
            backing: ink.with(alpha: (dark ? 0.16 : 0.07) * (0.4 + tileBacking * 1.6)),
            container: p0.tone(dark ? 0.30 : 0.86, saturation: 0.85),
            onContainer: p0.tone(dark ? 0.86 : 0.18, saturation: 0.9),
            indicator: ink.with(alpha: 0.85),
            accent: CodableColor(nsColor: .controlAccentColor))

        switch material {
        case .liquidGlass:
            if nativeGlass {
                look.backdrop = .liquid(clear: clearGlass)
                look.glassTint = tint > 0.02 ? p0.with(alpha: 0.18 + tint * 0.72) : nil
                look.fill = []
                look.sheen = 0
                look.shine = 0
                look.rimTop = CodableColor(white: 1, alpha: 0)
                look.rimBottom = CodableColor(white: 1, alpha: 0)
                look.shadowOpacity = 0.18 * shadow
                look.shadowRadius = 20
            } else {
                look.backdrop = .blur(clearGlass ? (dark ? .hudWindow : .underWindowBackground) : blurMaterial)
                look.fillOpacity = tint * 0.65
                look.sheen = 0.22
                look.rimTop = CodableColor(white: 1, alpha: (dark ? 0.55 : 0.95) * border)
                look.rimBottom = CodableColor(white: 1, alpha: (dark ? 0.12 : 0.35) * border)
                look.rimWidth = 1.3
                look.shadowOpacity = 0.28 * shadow
            }
        case .vibrancy:
            look.fillOpacity = tint * 0.7
            look.sheen = 0.06
            look.rimTop = CodableColor(white: 1, alpha: (dark ? 0.2 : 0.7) * border)
            look.rimBottom = dark ? CodableColor(white: 1, alpha: 0.06 * border) : CodableColor(white: 0, alpha: 0.07 * border)
            look.rimWidth = 0.75
            look.shadowOpacity = (dark ? 0.4 : 0.22) * shadow
            look.shadowRadius = 30
            look.shadowOffset = 9
        case .material:
            let surface = p0.tone(dark ? 0.17 : 0.9, saturation: 0.3 + tint * 0.7)
            look.backdrop = alpha < 0.98 ? .blur(blurMaterial) : .none
            look.fill = [surface]
            look.fillOpacity = alpha
            look.sheen = 0
            look.rimTop = CodableColor(white: 1, alpha: (dark ? 0.05 : 0.4) * border)
            look.rimBottom = CodableColor(white: 1, alpha: 0)
            look.rimWidth = 1
            look.shadowOpacity = (dark ? 0.45 : 0.2) * shadow
            look.shadowRadius = 14
            look.shadowOffset = 4
            look.foreground = p0.tone(dark ? 0.9 : 0.14, saturation: 0.35)
            look.container = p0.tone(dark ? 0.32 : 0.8, saturation: 1)
            look.onContainer = p0.tone(dark ? 0.88 : 0.15, saturation: 1)
            look.backing = look.container.with(alpha: 0.45 + tileBacking * 0.55)
            look.indicator = p0.tone(dark ? 0.78 : 0.42, saturation: 1)
            look.accent = look.indicator
            look.shine = 0
        case .classic:
            let base: [CodableColor] = dark
                ? [CodableColor(white: 1, alpha: 0.24), CodableColor(white: 1, alpha: 0.07)]
                : [CodableColor(white: 1, alpha: 0.9), CodableColor(white: 0.92, alpha: 0.62)]
            look.fill = base.map { $0.mixed(with: p0.with(alpha: $0.alpha), tint * 0.85) }
            look.fillOpacity = alpha
            look.angle = 0
            look.gloss = 0.5
            look.sheen = 0
            look.rimTop = CodableColor(white: 1, alpha: (dark ? 0.7 : 1) * border)
            look.rimBottom = CodableColor(white: 1, alpha: (dark ? 0.16 : 0.5) * border)
            look.rimWidth = 1
            look.innerLine = CodableColor(white: 0, alpha: dark ? 0.38 : 0.12)
            look.shadowOpacity = (dark ? 0.55 : 0.32) * shadow
            look.shadowRadius = 12
            look.shadowOffset = 5
            look.indicator = dark ? CodableColor(hex: "A6D8FF") : CodableColor(hex: "1E6FD9")
        case .gradient:
            look.backdrop = alpha < 0.98 ? .blur(blurMaterial) : .none
            look.fill = colors
            look.fillOpacity = alpha
            look.sheen = 0.12
            look.rimTop = CodableColor(white: 1, alpha: 0.5 * border)
            look.rimBottom = CodableColor(white: 1, alpha: 0.1 * border)
            look.shadowOpacity = 0.35 * shadow
            look.shadowRadius = 18
            look.shadowOffset = 6
            let values = colors.map(\.luminance)
            let mean = values.reduce(0, +) / Double(max(values.count, 1))
            let darkText = mean * 0.7 + (values.max() ?? 0) * 0.3 > 0.62
            look.foreground = darkText ? CodableColor(hex: "1C1C1E") : CodableColor(white: 1)
            look.backing = look.foreground.with(alpha: 0.1 * (0.4 + tileBacking * 1.6))
            look.indicator = look.foreground.with(alpha: 0.9)
            look.accent = look.foreground
        }
        return look
    }
}

// MARK: - Palettes

/// A ready-made set of one to five colours and the angle they run at.
struct Palette: Identifiable, Hashable {
    let id: String
    let name: String
    let hexes: [String]
    let angle: Double

    var colors: [CodableColor] { hexes.map(CodableColor.init(hex:)) }

    static let all: [Palette] = [
        Palette(id: "blue", name: "Blue", hexes: ["4F7CFF"], angle: 45),
        Palette(id: "indigo", name: "Indigo", hexes: ["6366F1"], angle: 45),
        Palette(id: "lilac", name: "Lilac", hexes: ["A78BFA"], angle: 45),
        Palette(id: "rose", name: "Rose", hexes: ["F472B6"], angle: 45),
        Palette(id: "coral", name: "Coral", hexes: ["FB7185"], angle: 45),
        Palette(id: "amber", name: "Amber", hexes: ["F59E0B"], angle: 45),
        Palette(id: "sage", name: "Sage", hexes: ["6BAA75"], angle: 45),
        Palette(id: "teal", name: "Teal", hexes: ["14B8A6"], angle: 45),
        Palette(id: "graphite", name: "Graphite", hexes: ["6B7280"], angle: 45),
        Palette(id: "aurora", name: "Aurora", hexes: ["00C9A7", "4D9EF5", "845EC2"], angle: 45),
        Palette(id: "sunset", name: "Sunset", hexes: ["FF6B6B", "FF8E53", "FFC371"], angle: 60),
        Palette(id: "lagoon", name: "Lagoon", hexes: ["00C6FF", "0072FF"], angle: 45),
        Palette(id: "candy", name: "Candy", hexes: ["FF5FA2", "FF8ADE", "C86DD7"], angle: 30),
        Palette(id: "citrus", name: "Citrus", hexes: ["F9D423", "FF4E50"], angle: 90),
        Palette(id: "mint", name: "Mint", hexes: ["43E97B", "38F9D7"], angle: 45),
        Palette(id: "midnight", name: "Midnight", hexes: ["0F0C29", "302B63", "24243E"], angle: 45),
        Palette(id: "eire", name: "Éire", hexes: ["169B62", "F4F1E8", "FF883E"], angle: 90),
        Palette(id: "goorgle", name: "Goorgle", hexes: ["4285F4", "EA4335", "FBBC05", "34A853"], angle: 45),
    ]
}

// MARK: - Presets

extension DockStyle {
    private static func preset(_ name: String, _ material: StyleMaterial, _ configure: (inout DockStyle) -> Void) -> DockStyle {
        var style = DockStyle()
        style.id = UUID.stable("dawck.preset.\(name)")
        style.name = name
        style.material = material
        configure(&style)
        style.sanitize()
        return style
    }

    /// The curated looks: few, but each one good, in light and dark.
    static let presets: [DockStyle] = [
        preset("Liquid Glass", .liquidGlass) { s in
            s.tint = 0.3; s.cornerRadius = 26; s.padding = 9; s.border = 0.8; s.shine = 0.45; s.shadow = 0.6
        },
        preset("Liquid Clear", .liquidGlass) { s in
            s.clearGlass = true; s.tint = 0; s.capsule = true; s.padding = 9; s.border = 1; s.shine = 0.6; s.shadow = 0.45
        },
        preset("Liquid Lagoon", .liquidGlass) { s in
            s.colors = Palette.all.first { $0.id == "lagoon" }?.colors ?? s.colors
            s.tint = 0.6; s.cornerRadius = 26; s.padding = 9; s.border = 0.8; s.shine = 0.5
        },
        preset("Soft Vibrancy", .vibrancy) { s in
            s.tint = 0.35; s.cornerRadius = 20; s.padding = 8; s.border = 0.7; s.shine = 0.2; s.shadow = 0.7
        },
        preset("Vibrant Dusk", .vibrancy) { s in
            s.appearance = .dark
            s.colors = [CodableColor(hex: "6D5BD0"), CodableColor(hex: "2E6BE6")]
            s.tint = 0.75; s.cornerRadius = 22; s.padding = 9; s.border = 0.6; s.shine = 0.25; s.shadow = 0.8
        },
        preset("Material You", .material) { s in
            s.colors = [CodableColor(hex: "4F7CFF")]
            s.tint = 0.75; s.capsule = true; s.padding = 10; s.border = 0.3; s.shadow = 0.5
            s.tileShape = .circle; s.tileBacking = 0.8; s.iconStyle = .tinted
        },
        preset("Material Sage", .material) { s in
            s.colors = [CodableColor(hex: "6BAA75")]
            s.tint = 0.75; s.cornerRadius = 28; s.padding = 10; s.border = 0.3; s.shadow = 0.5
            s.tileShape = .circle; s.tileBacking = 0.8; s.iconStyle = .original
        },
        preset("Classic Smoke", .classic) { s in
            s.appearance = .dark; s.tint = 0.25; s.cornerRadius = 11; s.padding = 7; s.border = 0.8; s.shine = 0.25; s.shadow = 0.8
            s.tileShape = .rounded
        },
        preset("Classic Pearl", .classic) { s in
            s.appearance = .light; s.tint = 0.3; s.cornerRadius = 11; s.padding = 7; s.border = 0.9; s.shine = 0.2; s.shadow = 0.7
            s.tileShape = .rounded
        },
        preset("Aurora", .gradient) { s in
            s.colors = Palette.all.first { $0.id == "aurora" }?.colors ?? s.colors
            s.capsule = true; s.padding = 10; s.border = 0.6; s.shine = 0.35; s.shadow = 0.6; s.glow = 0.25
        },
        preset("Sunset", .gradient) { s in
            s.colors = Palette.all.first { $0.id == "sunset" }?.colors ?? s.colors
            s.angle = 60; s.cornerRadius = 24; s.padding = 9; s.border = 0.5; s.shine = 0.3; s.shadow = 0.55
        },
        preset("Midnight", .gradient) { s in
            s.colors = Palette.all.first { $0.id == "midnight" }?.colors ?? s.colors
            s.cornerRadius = 22; s.padding = 9; s.border = 0.45; s.shine = 0.4; s.shadow = 0.8
            s.glow = 0.2
        },
        preset("Paper", .gradient) { s in
            s.colors = [CodableColor(hex: "FFFFFF"), CodableColor(hex: "F1F1F5")]
            s.angle = 0; s.cornerRadius = 18; s.padding = 8; s.border = 0.2; s.shine = 0.1; s.shadow = 0.45
            s.tileBacking = 0.25
        },
    ]

    static var standard: DockStyle { presets[0] }
}
