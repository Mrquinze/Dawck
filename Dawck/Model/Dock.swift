import Foundation
import AppKit

enum DockEdge: String, Codable, CaseIterable, Identifiable {
    case bottom, top, left, right
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var isHorizontal: Bool { self == .bottom || self == .top }
    var symbol: String {
        switch self {
        case .bottom: return "rectangle.bottomthird.inset.filled"
        case .top: return "rectangle.topthird.inset.filled"
        case .left: return "rectangle.leftthird.inset.filled"
        case .right: return "rectangle.rightthird.inset.filled"
        }
    }

    /// The popover edge that opens away from the screen edge.
    var popoverEdge: NSRectEdge {
        switch self {
        case .bottom: return .maxY
        case .top: return .minY
        case .left: return .maxX
        case .right: return .minX
        }
    }
}

/// Which tiles a dock shows.
enum DockContentMode: String, Codable, CaseIterable, Identifiable {
    /// Exactly the tiles the user added.
    case manual
    /// The user's tiles, keeping only apps that are running.
    case runningOnly
    /// The user's tiles, keeping only apps with a window on this Space.
    case currentSpace
    /// The system Dock's own apps, folders and running apps — plus the user's
    /// widgets, websites and links. This is what replaces the real Dock.
    case systemDock

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: return "My Tiles"
        case .runningOnly: return "Running Apps Only"
        case .currentSpace: return "Apps on This Space"
        case .systemDock: return "Apps from the System Dock"
        }
    }

    var explanation: String {
        switch self {
        case .manual: return "Shows exactly the tiles you add."
        case .runningOnly: return "Hides your app tiles whose app isn't running."
        case .currentSpace: return "Hides your app tiles whose app has no window on the Space you're looking at."
        case .systemDock: return "Shows the apps and folders in your Dock, and the apps that are running, followed by your own widgets, websites and links. Keeping and removing apps here changes the real Dock too."
        }
    }

    var symbol: String {
        switch self {
        case .manual: return "square.grid.3x1.below.line.grid.1x2"
        case .runningOnly: return "play.circle"
        case .currentSpace: return "rectangle.3.group"
        case .systemDock: return "dock.rectangle"
        }
    }

    var needsRunningApps: Bool { self != .manual }
}

enum DockCollapseMode: String, Codable, CaseIterable, Identifiable {
    case never, toButtonOnHover, toButtonOnClick, fadeOut
    var id: String { rawValue }
    var label: String {
        switch self {
        case .never: return "Always Visible"
        case .toButtonOnHover: return "Shrink to a Button — Hover to Open"
        case .toButtonOnClick: return "Shrink to a Button — Click to Open"
        case .fadeOut: return "Hide — Show at the Screen Edge"
        }
    }
    var collapsesToButton: Bool { self == .toButtonOnHover || self == .toButtonOnClick }
    var isEnabled: Bool { self != .never }
}

/// A display reference that survives being unplugged: the hardware UUID first,
/// then the numeric ID, then the name.
struct DisplayIdentity: Codable, Equatable, Hashable {
    var uuid: String?
    var displayID: Int
    var name: String

    init(uuid: String? = nil, displayID: Int = Int(CGMainDisplayID()), name: String = "Main Display") {
        self.uuid = uuid
        self.displayID = displayID
        self.name = name
    }

    init(screen: NSScreen) {
        displayID = screen.displayID ?? Int(CGMainDisplayID())
        name = screen.localizedName
        uuid = screen.displayUUID
    }

    static var main: DisplayIdentity {
        NSScreen.main.map(DisplayIdentity.init(screen:)) ?? DisplayIdentity()
    }

    func resolve() -> NSScreen? {
        if let uuid, let match = NSScreen.screens.first(where: { $0.displayUUID == uuid }) { return match }
        if let match = NSScreen.screens.first(where: { $0.displayID == displayID }) { return match }
        if let match = NSScreen.screens.first(where: { $0.localizedName == name }) { return match }
        return NSScreen.screens.first
    }
}

enum IndicatorStyle: String, Codable, CaseIterable, Identifiable {
    case dot, bar, ring, glow, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dot: return "Dot"
        case .bar: return "Pill"
        case .ring: return "Ring"
        case .glow: return "Glow"
        case .none: return "None"
        }
    }
    var needsGutter: Bool { self == .dot || self == .bar }
}

enum HoverStyle: String, Codable, CaseIterable, Identifiable {
    case magnify, lift, tilt, glow, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .magnify: return "Magnify"
        case .lift: return "Lift"
        case .tilt: return "Tilt"
        case .glow: return "Glow"
        case .none: return "None"
        }
    }
}

enum DockLayoutMode: String, Codable, CaseIterable, Identifiable {
    case floating, stretch
    var id: String { rawValue }
    var label: String { self == .floating ? "Floating" : "Edge to Edge" }
}

enum RevealZone: String, Codable, CaseIterable, Identifiable {
    case narrow, standard, wide
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var depth: CGFloat {
        switch self {
        case .narrow: return 2
        case .standard: return 5
        case .wide: return 14
        }
    }
}

enum AppearAnimation: String, Codable, CaseIterable, Identifiable {
    case fade, slide, pop, none
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum DockLevel: String, Codable, CaseIterable, Identifiable {
    case floating, desktop
    var id: String { rawValue }
    var label: String { self == .floating ? "Above Windows" : "On the Desktop" }
}

enum SpacingPreset: String, Codable, CaseIterable, Identifiable {
    case compact, standard, roomy, spacious
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var gap: CGFloat {
        switch self {
        case .compact: return 3
        case .standard: return 7
        case .roomy: return 12
        case .spacious: return 18
        }
    }
}

/// A global shortcut as a Carbon key code and modifier mask.
struct HotKeySpec: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32
}

/// One of the user's docks.
struct Dock: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String = "New Dock"
    var isEnabled = true
    /// The dock standing in for the real Dock while Dawck replaces it.
    var replacesSystemDock = false

    // Placement
    var edge: DockEdge = .bottom
    var display: DisplayIdentity = .main
    /// 0 leading, 0.5 centred, 1 trailing.
    var alignment: Double = 0.5
    var edgeMargin: Double = 8
    var showsOnAllScreens = false
    var windowLevel: DockLevel = .floating

    // Tiles
    var contentMode: DockContentMode = .manual
    var items: [DockItem] = []
    var tileSize: Double = 50
    var magnificationEnabled = true
    var magnifiedTileSize: Double = 72
    var spacing: SpacingPreset = .standard
    var showsRunningIndicators = true
    var indicatorStyle: IndicatorStyle = .dot
    /// `nil` follows the style.
    var indicatorColor: CodableColor?
    var hoverStyle: HoverStyle = .magnify
    var layoutMode: DockLayoutMode = .floating
    var dimsNonRunningApps = false
    var showsLabels = false
    /// Bundle identifiers hidden from a dock that mirrors the system Dock.
    var hiddenBundleIDs: [String] = []
    /// A mirroring dock shows running apps that aren't kept in the Dock.
    var showsRunningApps = true
    var isLocked = false
    var bouncesOnLaunch = true

    // Behaviour
    var collapseMode: DockCollapseMode = .never
    var collapseDelay: Double = 0.8
    var revealZone: RevealZone = .standard
    var appearAnimation: AppearAnimation = .slide
    var hidesInFullscreen = false
    var hidesOnWindowOverlap = false
    var revealsAtEdgeWhenHidden = true
    var hotkey: HotKeySpec?
    var collapseGlyph = ""

    // Appearance
    /// `nil` follows the app's current style; otherwise one of the saved looks.
    var styleID: UUID?

    init(name: String = "New Dock") {
        self.name = name
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, replacesSystemDock, edge, display, alignment, edgeMargin, showsOnAllScreens, windowLevel,
             contentMode, items, tileSize, magnificationEnabled, magnifiedTileSize, spacing, showsRunningIndicators,
             indicatorStyle, indicatorColor, hoverStyle, layoutMode, dimsNonRunningApps, showsLabels, hiddenBundleIDs,
             showsRunningApps, isLocked, bouncesOnLaunch, collapseMode, collapseDelay, revealZone, appearAnimation,
             hidesInFullscreen, hidesOnWindowOverlap, revealsAtEdgeWhenHidden, hotkey, collapseGlyph, styleID
        // Names used by 3.0, still read so its docks load in 4.0.
        case themeOverrideID, displayID, autohideEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Dock()
        id = c.value(.id, UUID())
        name = String(c.value(.name, d.name).prefix(120))
        isEnabled = c.value(.isEnabled, true)
        replacesSystemDock = c.value(.replacesSystemDock, false)
        edge = c.value(.edge, DockEdge.bottom)
        if let display = (try? c.decodeIfPresent(DisplayIdentity.self, forKey: .display)).flatMap({ $0 }) {
            self.display = display
        } else if let legacy = (try? c.decodeIfPresent(Int.self, forKey: .displayID)).flatMap({ $0 }) {
            self.display = NSScreen.screens.first(where: { $0.displayID == legacy }).map(DisplayIdentity.init(screen:))
                ?? DisplayIdentity(uuid: nil, displayID: legacy, name: "Display \(legacy)")
        } else {
            display = .main
        }
        alignment = c.value(.alignment, d.alignment)
        edgeMargin = c.value(.edgeMargin, d.edgeMargin)
        showsOnAllScreens = c.value(.showsOnAllScreens, false)
        windowLevel = c.value(.windowLevel, DockLevel.floating)

        // 3.0's "liveDock" mirrored the system Dock; 4.0's mirror also carries
        // the user's own tiles.
        if let raw = (try? c.decodeIfPresent(String.self, forKey: .contentMode)).flatMap({ $0 }) {
            contentMode = raw == "liveDock" ? .systemDock : (DockContentMode(rawValue: raw) ?? .manual)
        } else {
            contentMode = .manual
        }
        items = Array(c.value(.items, [DockItem]()).prefix(300))
        tileSize = c.value(.tileSize, d.tileSize)
        magnificationEnabled = c.value(.magnificationEnabled, true)
        magnifiedTileSize = c.value(.magnifiedTileSize, d.magnifiedTileSize)
        spacing = c.value(.spacing, SpacingPreset.standard)
        showsRunningIndicators = c.value(.showsRunningIndicators, true)
        indicatorStyle = c.value(.indicatorStyle, IndicatorStyle.dot)
        indicatorColor = (try? c.decodeIfPresent(CodableColor.self, forKey: .indicatorColor)).flatMap { $0 }
        hoverStyle = c.value(.hoverStyle, HoverStyle.magnify)
        layoutMode = c.value(.layoutMode, DockLayoutMode.floating)
        dimsNonRunningApps = c.value(.dimsNonRunningApps, false)
        showsLabels = c.value(.showsLabels, false)
        hiddenBundleIDs = Array(c.value(.hiddenBundleIDs, [String]()).prefix(200))
        showsRunningApps = c.value(.showsRunningApps, true)
        isLocked = c.value(.isLocked, false)
        bouncesOnLaunch = c.value(.bouncesOnLaunch, true)
        if let mode = (try? c.decodeIfPresent(DockCollapseMode.self, forKey: .collapseMode)).flatMap({ $0 }) {
            collapseMode = mode
        } else {
            collapseMode = c.value(.autohideEnabled, false) ? .fadeOut : .never
        }
        collapseDelay = c.value(.collapseDelay, d.collapseDelay)
        revealZone = c.value(.revealZone, RevealZone.standard)
        appearAnimation = c.value(.appearAnimation, d.appearAnimation)
        hidesInFullscreen = c.value(.hidesInFullscreen, false)
        hidesOnWindowOverlap = c.value(.hidesOnWindowOverlap, false)
        revealsAtEdgeWhenHidden = c.value(.revealsAtEdgeWhenHidden, true)
        hotkey = (try? c.decodeIfPresent(HotKeySpec.self, forKey: .hotkey)).flatMap { $0 }
        collapseGlyph = String(c.value(.collapseGlyph, "").prefix(3))
        styleID = (try? c.decodeIfPresent(UUID.self, forKey: .styleID)).flatMap { $0 }
            ?? (try? c.decodeIfPresent(UUID.self, forKey: .themeOverrideID)).flatMap { $0 }
        sanitize()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(replacesSystemDock, forKey: .replacesSystemDock)
        try c.encode(edge, forKey: .edge)
        try c.encode(display, forKey: .display)
        try c.encode(alignment, forKey: .alignment)
        try c.encode(edgeMargin, forKey: .edgeMargin)
        try c.encode(showsOnAllScreens, forKey: .showsOnAllScreens)
        try c.encode(windowLevel, forKey: .windowLevel)
        try c.encode(contentMode, forKey: .contentMode)
        try c.encode(items, forKey: .items)
        try c.encode(tileSize, forKey: .tileSize)
        try c.encode(magnificationEnabled, forKey: .magnificationEnabled)
        try c.encode(magnifiedTileSize, forKey: .magnifiedTileSize)
        try c.encode(spacing, forKey: .spacing)
        try c.encode(showsRunningIndicators, forKey: .showsRunningIndicators)
        try c.encode(indicatorStyle, forKey: .indicatorStyle)
        try c.encodeIfPresent(indicatorColor, forKey: .indicatorColor)
        try c.encode(hoverStyle, forKey: .hoverStyle)
        try c.encode(layoutMode, forKey: .layoutMode)
        try c.encode(dimsNonRunningApps, forKey: .dimsNonRunningApps)
        try c.encode(showsLabels, forKey: .showsLabels)
        try c.encode(hiddenBundleIDs, forKey: .hiddenBundleIDs)
        try c.encode(showsRunningApps, forKey: .showsRunningApps)
        try c.encode(isLocked, forKey: .isLocked)
        try c.encode(bouncesOnLaunch, forKey: .bouncesOnLaunch)
        try c.encode(collapseMode, forKey: .collapseMode)
        try c.encode(collapseDelay, forKey: .collapseDelay)
        try c.encode(revealZone, forKey: .revealZone)
        try c.encode(appearAnimation, forKey: .appearAnimation)
        try c.encode(hidesInFullscreen, forKey: .hidesInFullscreen)
        try c.encode(hidesOnWindowOverlap, forKey: .hidesOnWindowOverlap)
        try c.encode(revealsAtEdgeWhenHidden, forKey: .revealsAtEdgeWhenHidden)
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
        try c.encode(collapseGlyph, forKey: .collapseGlyph)
        try c.encodeIfPresent(styleID, forKey: .styleID)
    }

    mutating func sanitize() {
        tileSize = clamp(tileSize, 16, 160)
        magnifiedTileSize = clamp(magnifiedTileSize, tileSize, 256)
        alignment = clamp(alignment, 0, 1)
        edgeMargin = clamp(edgeMargin, 0, 300)
        collapseDelay = clamp(collapseDelay, 0, 60)
    }

    var gap: CGFloat { spacing.gap }

    /// A locked dock can only be changed in Edit mode.
    var allowsTileEditing: Bool { contentMode == .manual || contentMode == .systemDock }
}

extension NSScreen {
    var displayID: Int? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue
    }

    var displayUUID: String? {
        guard let displayID, let reference = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(displayID)) else { return nil }
        return CFUUIDCreateString(nil, reference.takeRetainedValue()) as String?
    }
}
