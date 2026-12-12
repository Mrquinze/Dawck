import Foundation

/// A named snapshot of the whole setup — every dock and the look — to switch
/// between in one click ("Desk", "Laptop", "Presenting"), or to share as a file.
struct DockProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var docks: [Dock]
    var style: DockStyle

    init(id: UUID = UUID(), name: String, docks: [Dock], style: DockStyle) {
        self.id = id
        self.name = name
        self.docks = docks
        self.style = style
    }

    private enum CodingKeys: String, CodingKey { case id, name, docks, style, theme }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        name = String(c.value(.name, "Profile").prefix(80))
        docks = Array(c.value(.docks, [Dock]()).prefix(24))
        if let style = (try? c.decodeIfPresent(DockStyle.self, forKey: .style)).flatMap({ $0 }) {
            self.style = style
        } else if let legacy = (try? c.decodeIfPresent(LegacyTheme.self, forKey: .theme)).flatMap({ $0 }) {
            // A 3.0 profile carries a glass theme instead.
            self.style = legacy.converted
        } else {
            self.style = .standard
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(docks, forKey: .docks)
        try c.encode(style, forKey: .style)
    }

    /// Makes a profile from a file safe to apply. Every number is clamped,
    /// collections are capped, app tiles lose custom names and icons (so one
    /// app can't pose as another), and every action that runs code arrives
    /// switched off until the user has read and approved it.
    mutating func sanitizeAsImport() {
        name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if name.isEmpty { name = "Imported Profile" }
        docks = Array(docks.prefix(12)).map { dock in
            var dock = dock
            dock.id = UUID()
            // Only the user can decide to hide their real Dock.
            dock.replacesSystemDock = false
            dock.hotkey = nil
            dock.items = dock.items.map { item in
                var item = item
                item.id = UUID()
                if item.kind == .action { item.isTrusted = false }
                if item.isApp { item.customName = nil; item.customIconPath = nil }
                return item
            }
            dock.sanitize()
            return dock
        }
        style.id = UUID()
        style.sanitize()
    }

    var untrustedActionCount: Int {
        docks.reduce(0) { $0 + $1.items.filter(\.needsApproval).count }
    }
}

/// The parts of a 3.0 glass theme worth carrying into 4.0.
struct LegacyTheme: Decodable {
    var name: String
    var fillStyle: String
    var nativeVariant: String
    var appearance: String
    var tint: CodableColor
    var secondaryTint: CodableColor
    var midStops: [CodableColor]
    var usesGradientTint: Bool
    var tintAngle: Double
    var tintIntensity: Double
    var translucency: Double
    var cornerRadius: Double
    var capsule: Bool
    var padding: Double
    var rimIntensity: Double
    var specularIntensity: Double
    var shadowOpacity: Double
    var glowIntensity: Double
    var tileShape: String
    var tileBackingOpacity: Double
    var iconSaturation: Double

    private enum CodingKeys: String, CodingKey {
        case name, fillStyle, nativeVariant, appearance, tint, secondaryTint, midStops, usesGradientTint, tintAngle,
             tintIntensity, translucency, cornerRadius, capsule, padding, rimIntensity, specularIntensity,
             shadowOpacity, glowIntensity, tileShape, tileBackingOpacity, iconSaturation, usesSystemGlass
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.value(.name, "Imported Look")
        let legacyNative: Bool = c.value(.usesSystemGlass, false)
        fillStyle = c.value(.fillStyle, legacyNative ? "native" : "glass")
        nativeVariant = c.value(.nativeVariant, "regular")
        appearance = c.value(.appearance, "system")
        tint = c.value(.tint, CodableColor(hex: "6B94F5"))
        secondaryTint = c.value(.secondaryTint, CodableColor(hex: "DB70F0"))
        midStops = c.value(.midStops, [CodableColor]())
        usesGradientTint = c.value(.usesGradientTint, true)
        tintAngle = c.value(.tintAngle, 45)
        tintIntensity = c.value(.tintIntensity, 0.18)
        translucency = c.value(.translucency, 0.92)
        cornerRadius = c.value(.cornerRadius, 22)
        capsule = c.value(.capsule, false)
        padding = c.value(.padding, 10)
        rimIntensity = c.value(.rimIntensity, 0.55)
        specularIntensity = c.value(.specularIntensity, 0.5)
        shadowOpacity = c.value(.shadowOpacity, 0.32)
        glowIntensity = c.value(.glowIntensity, 0)
        tileShape = c.value(.tileShape, "squircle")
        tileBackingOpacity = c.value(.tileBackingOpacity, 0.08)
        iconSaturation = c.value(.iconSaturation, 1)
    }

    var converted: DockStyle {
        var style = DockStyle()
        style.name = name
        switch fillStyle {
        case "native": style.material = .liquidGlass
        case "gradient": style.material = .gradient
        default: style.material = .vibrancy
        }
        style.clearGlass = nativeVariant == "clear"
        style.appearance = appearance == "light" ? .light : appearance == "dark" ? .dark : .auto
        style.colors = usesGradientTint ? [tint] + midStops + [secondaryTint] : [tint]
        style.angle = tintAngle
        style.tint = style.material == .gradient ? 0.5 : min(tintIntensity * 2, 1)
        style.opacity = style.material == .gradient ? translucency : 1
        style.cornerRadius = cornerRadius
        style.capsule = capsule
        style.padding = padding
        style.border = rimIntensity
        style.shine = specularIntensity
        style.shadow = min(shadowOpacity * 2, 1)
        style.glow = glowIntensity
        style.tileShape = TileShape(rawValue: tileShape) ?? (tileShape == "capsule" ? .circle : .squircle)
        style.tileBacking = min(tileBackingOpacity * 4, 1)
        style.iconStyle = iconSaturation < 0.2 ? .mono : .original
        style.sanitize()
        return style
    }
}
