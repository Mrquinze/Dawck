import Foundation
import AppKit

/// What a tile is. Stored as a flat string so a dock saved by a newer build
/// still loads: an unknown kind becomes an inert spacer instead of failing
/// the whole dock.
enum DockItemKind: String, Codable, CaseIterable, Identifiable {
    /// An app, folder or document on disk.
    case file
    /// A website, opened in the default browser or one chosen per tile.
    case website
    /// A deep link, Apple Shortcut, shell command or AppleScript.
    case action
    /// A live readout or control.
    case widget
    /// A gap.
    case separator
    /// A shelf: drag files in to park them, drag them back out later.
    case tray
    /// Several apps behind one tile.
    case group
    /// The Trash.
    case trash

    var id: String { rawValue }

    var label: String {
        switch self {
        case .file: return "App or Folder"
        case .website: return "Website"
        case .action: return "Deep Link or Action"
        case .widget: return "Widget"
        case .separator: return "Spacer"
        case .tray: return "File Tray"
        case .group: return "App Group"
        case .trash: return "Trash"
        }
    }

    var symbol: String {
        switch self {
        case .file: return "app.dashed"
        case .website: return "globe"
        case .action: return "link"
        case .widget: return "square.grid.2x2"
        case .separator: return "space"
        case .tray: return "tray.full"
        case .group: return "square.stack.3d.up"
        case .trash: return "trash"
        }
    }
}

/// How an action tile fires.
enum DockActionType: String, Codable, CaseIterable, Identifiable {
    /// Any URL, including app deep links (`spotify:`, `slack://…`, `raycast://…`).
    case url
    /// A named shortcut, through `/usr/bin/shortcuts`.
    case shortcut
    /// A command line under the login shell.
    case shell
    /// An AppleScript snippet.
    case appleScript

    var id: String { rawValue }

    var label: String {
        switch self {
        case .url: return "Deep Link"
        case .shortcut: return "Shortcut"
        case .shell: return "Shell Command"
        case .appleScript: return "AppleScript"
        }
    }

    var placeholder: String {
        switch self {
        case .url: return "raycast://extensions/raycast/raycast/search"
        case .shortcut: return "Start Focus Session"
        case .shell: return "open -a Terminal ~/Projects"
        case .appleScript: return "tell application \"Music\" to playpause"
        }
    }

    var defaultSymbol: String {
        switch self {
        case .url: return "link"
        case .shortcut: return "square.2.layers.3d"
        case .shell: return "terminal"
        case .appleScript: return "applescript"
        }
    }

    var defaultTint: CodableColor {
        switch self {
        case .url: return CodableColor(hex: "3B82F6")
        case .shortcut: return CodableColor(hex: "E5478B")
        case .shell: return CodableColor(hex: "3A3A3F")
        case .appleScript: return CodableColor(hex: "8E8E93")
        }
    }

    /// Whether running it executes code — those need approval when imported.
    var runsCode: Bool { self != .url }
}

enum FolderLayout: String, Codable, CaseIterable, Identifiable {
    case grid, list, fan
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .fan: return "rectangle.stack"
        }
    }
}

enum FolderSort: String, Codable, CaseIterable, Identifiable {
    case name, dateAdded, dateModified, kind
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: return "Name"
        case .dateAdded: return "Date Added"
        case .dateModified: return "Date Modified"
        case .kind: return "Kind"
        }
    }
}

struct FolderOptions: Codable, Equatable {
    var layout: FolderLayout = .grid
    var sort: FolderSort = .name
    var showsHidden = false
    var showsPreviews = true

    init() {}

    private enum CodingKeys: String, CodingKey { case layout, sort, showsHidden, showsPreviews }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layout = c.value(.layout, FolderLayout.grid)
        sort = c.value(.sort, FolderSort.name)
        showsHidden = c.value(.showsHidden, false)
        showsPreviews = c.value(.showsPreviews, true)
    }
}

/// Where a tile came from, for docks that mirror the system Dock. Not saved:
/// it is set when the visible tile list is built.
enum TileOrigin: Equatable {
    /// One of the user's own tiles in this dock.
    case own
    /// An app pinned in the system Dock, at this index of `persistent-apps`.
    case pinned(Int)
    /// A running app the system Dock isn't keeping.
    case running
    /// A folder or file in the system Dock's right-hand section, at this index.
    case other(Int)
    /// Something Dawck adds to a mirrored dock (the Trash, the divider).
    case synthetic
}

/// One tile. Every payload field sits side by side, so switching a tile's kind
/// in the editor and back loses nothing that was typed.
struct DockItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var kind: DockItemKind = .file

    // file
    var path: String = ""

    // website
    var webURL: String = ""
    /// The browser to open it in; `nil` uses the default browser.
    var browserBundleID: String?

    // action
    var actionType: DockActionType = .url
    var actionPayload: String = ""
    var actionSymbol: String = ""
    /// Actions that run code arrive switched off when they come from an
    /// imported profile, until the user has read and approved them.
    var isTrusted: Bool = true

    // widget
    var widget: DockWidgetKind = .clock
    var widgetOptions = WidgetOptions()

    // folder
    var folderOptions = FolderOptions()

    /// Apps behind a group, files parked on a tray.
    var memberPaths: [String] = []

    var customIconPath: String?
    var customName: String?
    /// The colour behind an action or website tile that has no picture of its own.
    var tint: CodableColor?

    /// Not saved. See `TileOrigin`.
    var origin: TileOrigin = .own

    init(id: UUID = UUID(), kind: DockItemKind = .file, path: String = "") {
        self.id = id
        self.kind = kind
        self.path = path
    }

    init(path: String) { self.init(kind: .file, path: path) }

    static func website(_ url: String, name: String? = nil) -> DockItem {
        var item = DockItem(kind: .website)
        item.webURL = url
        item.customName = name
        return item
    }

    static func action(_ type: DockActionType, payload: String, name: String? = nil, symbol: String = "", tint: CodableColor? = nil) -> DockItem {
        var item = DockItem(kind: .action)
        item.actionType = type
        item.actionPayload = payload
        item.customName = name
        item.actionSymbol = symbol
        item.tint = tint
        return item
    }

    static func widget(_ kind: DockWidgetKind, wide: Bool = false) -> DockItem {
        var item = DockItem(kind: .widget)
        item.widget = kind
        item.widgetOptions.wide = wide
        return item
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, path, webURL, browserBundleID, actionType, actionPayload, actionSymbol, isTrusted,
             widget, widgetOptions, folderOptions, memberPaths, customIconPath, customName, tint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        kind = c.value(.kind, DockItemKind.separator)
        path = String(c.value(.path, "").prefix(4096))
        webURL = String(c.value(.webURL, "").prefix(4096))
        browserBundleID = (try? c.decodeIfPresent(String.self, forKey: .browserBundleID)).flatMap { $0 }.map { String($0.prefix(255)) }
        actionType = c.value(.actionType, DockActionType.url)
        actionPayload = String(c.value(.actionPayload, "").prefix(16_384))
        actionSymbol = String(c.value(.actionSymbol, "").prefix(128))
        isTrusted = c.value(.isTrusted, true)
        widget = c.value(.widget, DockWidgetKind.clock)
        widgetOptions = c.value(.widgetOptions, WidgetOptions())
        folderOptions = c.value(.folderOptions, FolderOptions())
        memberPaths = Array(c.value(.memberPaths, [String]()).prefix(500)).map { String($0.prefix(4096)) }
        customIconPath = (try? c.decodeIfPresent(String.self, forKey: .customIconPath)).flatMap { $0 }.map { String($0.prefix(4096)) }
        customName = (try? c.decodeIfPresent(String.self, forKey: .customName)).flatMap { $0 }.map { String($0.prefix(200)) }
        tint = (try? c.decodeIfPresent(CodableColor.self, forKey: .tint)).flatMap { $0 }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(path, forKey: .path)
        try c.encode(webURL, forKey: .webURL)
        try c.encodeIfPresent(browserBundleID, forKey: .browserBundleID)
        try c.encode(actionType, forKey: .actionType)
        try c.encode(actionPayload, forKey: .actionPayload)
        try c.encode(actionSymbol, forKey: .actionSymbol)
        try c.encode(isTrusted, forKey: .isTrusted)
        try c.encode(widget, forKey: .widget)
        try c.encode(widgetOptions, forKey: .widgetOptions)
        try c.encode(folderOptions, forKey: .folderOptions)
        try c.encode(memberPaths, forKey: .memberPaths)
        try c.encodeIfPresent(customIconPath, forKey: .customIconPath)
        try c.encodeIfPresent(customName, forKey: .customName)
        try c.encodeIfPresent(tint, forKey: .tint)
    }

    /// Equality ignores `origin`, which is derived, not stored — except that a
    /// tile's origin does change what it shows (its menu, its badge), so the
    /// renderer compares it separately.
    static func == (lhs: DockItem, rhs: DockItem) -> Bool {
        lhs.id == rhs.id && lhs.kind == rhs.kind && lhs.path == rhs.path && lhs.webURL == rhs.webURL
            && lhs.browserBundleID == rhs.browserBundleID && lhs.actionType == rhs.actionType
            && lhs.actionPayload == rhs.actionPayload && lhs.actionSymbol == rhs.actionSymbol
            && lhs.isTrusted == rhs.isTrusted && lhs.widget == rhs.widget && lhs.widgetOptions == rhs.widgetOptions
            && lhs.folderOptions == rhs.folderOptions && lhs.memberPaths == rhs.memberPaths
            && lhs.customIconPath == rhs.customIconPath && lhs.customName == rhs.customName && lhs.tint == rhs.tint
            && lhs.origin == rhs.origin
    }

    // MARK: Derived

    var url: URL { URL(fileURLWithPath: path) }

    /// The website's address as a URL, adding `https://` when it was typed bare.
    var websiteURL: URL? { Self.normalizedWebURL(webURL) }

    static func normalizedWebURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme) ?? withScheme.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    var websiteHost: String? {
        websiteURL?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        switch kind {
        case .file:
            return path.isEmpty ? "Missing Item" : FileManager.default.displayName(atPath: path)
        case .website:
            guard let host = websiteHost else { return "Website" }
            let base = host.split(separator: ".").dropLast().last.map(String.init) ?? host
            return base.prefix(1).uppercased() + base.dropFirst()
        case .action:
            return actionPayload.isEmpty ? actionType.label : String(actionPayload.prefix(60))
        case .widget:
            return widget.label
        case .separator:
            return "Spacer"
        case .tray:
            return memberPaths.isEmpty ? "File Tray" : "File Tray (\(memberPaths.count))"
        case .group:
            return memberPaths.isEmpty ? "App Group" : "\(memberPaths.count) Apps"
        case .trash:
            return "Trash"
        }
    }

    var isDirectory: Bool {
        kind == .file && PathInfoCache.shared.isBrowsableFolder(path)
    }

    var isMissing: Bool {
        kind == .file && !PathInfoCache.shared.exists(path)
    }

    var isApp: Bool { kind == .file && path.hasSuffix(".app") }

    var symbolName: String {
        switch kind {
        case .action: return actionSymbol.isEmpty ? actionType.defaultSymbol : actionSymbol
        case .widget: return widget.symbol
        default: return kind.symbol
        }
    }

    var bundleIdentifier: String? {
        guard isApp else { return nil }
        return PathInfoCache.shared.bundleIdentifier(forAppAt: path)
    }

    /// Whether running this tile executes something the user hasn't approved.
    var needsApproval: Bool { kind == .action && !isTrusted }

    /// A widget drawn two slots wide.
    var isWide: Bool { kind == .widget && widgetOptions.wide }

    var resolvedTint: CodableColor {
        if let tint { return tint }
        switch kind {
        case .action: return actionType.defaultTint
        case .website: return Self.tint(forHost: websiteHost ?? webURL)
        default: return CodableColor(hex: "5E6AD2")
        }
    }

    /// A pleasant, stable colour per website, for sites whose icon isn't known yet.
    static func tint(forHost host: String) -> CodableColor {
        let palette = ["3B82F6", "8B5CF6", "EC4899", "F97316", "10B981", "06B6D4", "EF4444", "6366F1", "14B8A6", "F59E0B"]
        let sum = host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFFFFFF }
        return CodableColor(hex: palette[sum % palette.count])
    }
}
