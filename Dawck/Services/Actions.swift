import AppKit

/// Runs tiles that do something other than open a file: websites, deep links,
/// Shortcuts, shell commands and AppleScript. Failures come back once, as a
/// message, never as a crash.
enum ActionRunner {
    enum Failure: LocalizedError {
        case emptyPayload
        case needsApproval
        case malformedURL(String)
        case launchFailed(String)
        case scriptError(String)

        var errorDescription: String? {
            switch self {
            case .emptyPayload: return "This tile has nothing to open yet."
            case .needsApproval: return "This action came from an imported profile. Review it in Dawck's settings first."
            case .malformedURL(let value): return "\u{201C}\(value)\u{201D} isn't an address macOS can open."
            case .launchFailed(let message), .scriptError(let message): return message
            }
        }
    }

    /// - Parameter completion: called on the main queue; `nil` means success.
    static func run(_ item: DockItem, completion: @escaping (Failure?) -> Void = { _ in }) {
        switch item.kind {
        case .website:
            openWebsite(item, completion: completion)
        case .action:
            runAction(item, completion: completion)
        default:
            completion(nil)
        }
    }

    static func openWebsite(_ item: DockItem, completion: @escaping (Failure?) -> Void = { _ in }) {
        guard let url = item.websiteURL else {
            completion(item.webURL.isEmpty ? .emptyPayload : .malformedURL(item.webURL))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if let bundleID = item.browserBundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, error in
                DispatchQueue.main.async { completion(error.map { .launchFailed($0.localizedDescription) }) }
            }
        } else {
            NSWorkspace.shared.open(url, configuration: configuration) { _, error in
                DispatchQueue.main.async { completion(error.map { .launchFailed($0.localizedDescription) }) }
            }
        }
    }

    private static func runAction(_ item: DockItem, completion: @escaping (Failure?) -> Void) {
        // Every way of running an action passes through here, so the trust
        // check can't be skipped by a menu, a widget or the menu bar.
        guard item.isTrusted else { completion(.needsApproval); return }
        let payload = item.actionPayload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else { completion(.emptyPayload); return }
        switch item.actionType {
        case .url: openURL(payload, completion: completion)
        case .shortcut: spawn("/usr/bin/shortcuts", ["run", payload], completion: completion)
        // `-l` so the command sees the login PATH (Homebrew and friends).
        case .shell: spawn("/bin/zsh", ["-l", "-c", payload], completion: completion)
        case .appleScript: runAppleScript(payload, completion: completion)
        }
    }

    private static func openURL(_ string: String, completion: @escaping (Failure?) -> Void) {
        let url = URL(string: string) ?? string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
        guard let url, url.scheme != nil else { completion(.malformedURL(string)); return }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            DispatchQueue.main.async { completion(error.map { .launchFailed($0.localizedDescription) }) }
        }
    }

    private static func spawn(_ executable: String, _ arguments: [String], completion: @escaping (Failure?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            do { try process.run() } catch {
                DispatchQueue.main.async { completion(.launchFailed(error.localizedDescription)) }
                return
            }
            // Drained before waiting, so a chatty command can't deadlock on a full pipe.
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let status = process.terminationStatus
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                guard status != 0 else { completion(nil); return }
                completion(.launchFailed(message.isEmpty ? "Exited with status \(status)." : String(message.prefix(400))))
            }
        }
    }

    private static func runAppleScript(_ source: String, completion: @escaping (Failure?) -> Void) {
        // NSAppleScript must run on the main thread; a turn later, so the
        // click that triggered it finishes first.
        DispatchQueue.main.async {
            guard let script = NSAppleScript(source: source) else {
                completion(.scriptError("Couldn't compile that AppleScript."))
                return
            }
            var info: NSDictionary?
            script.executeAndReturnError(&info)
            completion((info?[NSAppleScript.errorMessage] as? String).map { .scriptError($0) })
        }
    }

    /// The names of the user's Shortcuts, for the picker.
    static func listShortcuts(completion: @escaping ([String]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            var names: [String] = []
            if (try? process.run()) != nil {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                names = (String(data: data, encoding: .utf8) ?? "").split(separator: "\n")
                    .map { String($0).sanitized(max: 120) }.filter { !$0.isEmpty }.prefix(500).map { $0 }
            }
            DispatchQueue.main.async { completion(names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }) }
        }
    }

    /// Installed browsers, for a website tile's "Open in" picker.
    static func browsers() -> [(bundleID: String, name: String, url: URL)] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        var seen = Set<String>()
        let found = NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { url -> (bundleID: String, name: String, url: URL)? in
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return (bundleID: id, name: name, url: url)
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Ready-made deep links for the gallery: the System Settings panes people
/// reach for, Apple's own apps, and popular apps that publish URL schemes.
struct DeepLinkPreset: Identifiable, Hashable {
    let name: String
    let url: String
    let symbol: String
    let tint: String
    let category: Category
    var id: String { url }

    enum Category: String, CaseIterable, Identifiable {
        case settings = "System Settings"
        case apple = "Apple Apps"
        case apps = "Popular Apps"
        var id: String { rawValue }
    }

    static let all: [DeepLinkPreset] = [
        .init(name: "Wi‑Fi", url: "x-apple.systempreferences:com.apple.wifi-settings-extension", symbol: "wifi", tint: "3B82F6", category: .settings),
        .init(name: "Bluetooth", url: "x-apple.systempreferences:com.apple.BluetoothSettings", symbol: "dot.radiowaves.left.and.right", tint: "3B82F6", category: .settings),
        .init(name: "Displays", url: "x-apple.systempreferences:com.apple.Displays-Settings.extension", symbol: "display", tint: "3B82F6", category: .settings),
        .init(name: "Sound", url: "x-apple.systempreferences:com.apple.Sound-Settings.extension", symbol: "speaker.wave.2.fill", tint: "EF4444", category: .settings),
        .init(name: "Battery", url: "x-apple.systempreferences:com.apple.Battery-Settings.extension", symbol: "battery.100", tint: "22C55E", category: .settings),
        .init(name: "Focus", url: "x-apple.systempreferences:com.apple.Focus-Settings.extension", symbol: "moon.fill", tint: "6366F1", category: .settings),
        .init(name: "Desktop & Dock", url: "x-apple.systempreferences:com.apple.Desktop-Settings.extension", symbol: "dock.rectangle", tint: "1F2937", category: .settings),
        .init(name: "Appearance", url: "x-apple.systempreferences:com.apple.Appearance-Settings.extension", symbol: "circle.lefthalf.filled", tint: "111827", category: .settings),
        .init(name: "Privacy & Security", url: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension", symbol: "hand.raised.fill", tint: "3B82F6", category: .settings),
        .init(name: "Software Update", url: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension", symbol: "gear.badge", tint: "6B7280", category: .settings),
        .init(name: "New Email", url: "mailto:", symbol: "envelope.fill", tint: "3B82F6", category: .apple),
        .init(name: "FaceTime", url: "facetime:", symbol: "video.fill", tint: "22C55E", category: .apple),
        .init(name: "Maps Search", url: "maps://?q=coffee", symbol: "map.fill", tint: "10B981", category: .apple),
        .init(name: "Music", url: "music://", symbol: "music.note", tint: "F43F5E", category: .apple),
        .init(name: "Podcasts", url: "podcasts://", symbol: "mic.fill", tint: "A855F7", category: .apple),
        .init(name: "Shortcuts", url: "shortcuts://", symbol: "square.2.layers.3d.fill", tint: "EC4899", category: .apple),
        .init(name: "App Store Updates", url: "macappstore://showUpdatesPage", symbol: "arrow.down.app.fill", tint: "0EA5E9", category: .apple),
        .init(name: "Spotify", url: "spotify:", symbol: "waveform", tint: "1DB954", category: .apps),
        .init(name: "Slack", url: "slack://open", symbol: "number", tint: "4A154B", category: .apps),
        .init(name: "Zoom", url: "zoommtg://", symbol: "video.fill", tint: "2D8CFF", category: .apps),
        .init(name: "Raycast", url: "raycast://", symbol: "sparkle.magnifyingglass", tint: "FF6363", category: .apps),
        .init(name: "Things Today", url: "things:///show?id=today", symbol: "checkmark.square.fill", tint: "2B7FFF", category: .apps),
        .init(name: "Notion", url: "notion://", symbol: "doc.text.fill", tint: "111111", category: .apps),
        .init(name: "Obsidian", url: "obsidian://", symbol: "diamond.fill", tint: "7C3AED", category: .apps),
        .init(name: "Discord", url: "discord://", symbol: "bubble.left.and.bubble.right.fill", tint: "5865F2", category: .apps),
        .init(name: "VS Code", url: "vscode://", symbol: "chevron.left.forwardslash.chevron.right", tint: "007ACC", category: .apps),
        .init(name: "Figma", url: "figma://", symbol: "pencil.and.outline", tint: "A259FF", category: .apps),
        .init(name: "Linear", url: "linear://", symbol: "line.3.horizontal.decrease", tint: "5E6AD2", category: .apps),
        .init(name: "Telegram", url: "tg://", symbol: "paperplane.fill", tint: "27A7E7", category: .apps),
        .init(name: "WhatsApp", url: "whatsapp://", symbol: "phone.bubble.fill", tint: "25D366", category: .apps),
    ]

    var item: DockItem {
        .action(.url, payload: url, name: name, symbol: symbol, tint: CodableColor(hex: tint))
    }
}

/// A few websites to start from in the "Add Website" sheet.
struct WebsitePreset: Identifiable, Hashable {
    let name: String
    let url: String
    var id: String { url }

    static let all: [WebsitePreset] = [
        .init(name: "Gmail", url: "https://mail.google.com"),
        .init(name: "Calendar", url: "https://calendar.google.com"),
        .init(name: "YouTube", url: "https://www.youtube.com"),
        .init(name: "GitHub", url: "https://github.com"),
        .init(name: "Claude", url: "https://claude.ai"),
        .init(name: "Notion", url: "https://www.notion.so"),
        .init(name: "Figma", url: "https://www.figma.com"),
        .init(name: "Wikipedia", url: "https://www.wikipedia.org"),
    ]
}
