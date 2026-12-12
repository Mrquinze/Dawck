import AppKit
import Combine

/// Typed access to the `com.apple.dock` preference domain, through
/// CFPreferences. Every write passes through `SystemSafety`.
enum DockPrefs {
    static let domain = "com.apple.dock" as CFString

    static func raw(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, domain) }

    static func bool(_ key: String, default fallback: Bool) -> Bool {
        switch raw(key) {
        case let number as NSNumber: return number.boolValue
        case let string as String: return ["1", "true", "yes"].contains(string.lowercased())
        default: return fallback
        }
    }

    static func double(_ key: String, default fallback: Double) -> Double {
        switch raw(key) {
        case let number as NSNumber: return number.doubleValue
        case let string as String: return Double(string) ?? fallback
        default: return fallback
        }
    }

    static func string(_ key: String, default fallback: String) -> String {
        (raw(key) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallback
    }

    static func set(_ key: String, _ value: Any?) {
        guard SystemSafety.permit("com.apple.dock \(key) = \(String(describing: value))") else { return }
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain)
    }

    static func commit() {
        guard SystemSafety.allowsSystemWrites else { return }
        CFPreferencesAppSynchronize(domain)
    }

    /// The Dock only reads its preferences at launch, and writes its own
    /// in-memory copy back when it quits — so every change ends with a restart.
    static func restartDock() {
        guard SystemSafety.permit("killall Dock") else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}

// MARK: - Settings

enum SystemDockPosition: String, CaseIterable, Identifiable {
    case bottom, left, right
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var edge: DockEdge {
        switch self {
        case .bottom: return .bottom
        case .left: return .left
        case .right: return .right
        }
    }
}

enum MinimizeEffect: String, CaseIterable, Identifiable {
    case genie, scale, suck
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// The real Dock's tunable settings.
struct SystemDockSettings: Equatable {
    var tileSize: Double = 48
    var magnification = false
    var largeSize: Double = 64
    var position: SystemDockPosition = .bottom
    var minimizeEffect: MinimizeEffect = .genie
    var minimizeToApp = false
    var autohide = false
    var autohideDelay: Double = 0.5
    var autohideSpeed: Double = 0.5
    var showRecents = true
    var showIndicators = true
    var launchAnimation = true
    var openAppsOnly = false
    var dimHidden = false
    var scrollToOpen = false

    static func read() -> SystemDockSettings {
        var s = SystemDockSettings()
        s.tileSize = DockPrefs.double("tilesize", default: 48)
        s.magnification = DockPrefs.bool("magnification", default: false)
        s.largeSize = DockPrefs.double("largesize", default: 64)
        s.position = SystemDockPosition(rawValue: DockPrefs.string("orientation", default: "bottom")) ?? .bottom
        s.minimizeEffect = MinimizeEffect(rawValue: DockPrefs.string("mineffect", default: "genie")) ?? .genie
        s.minimizeToApp = DockPrefs.bool("minimize-to-application", default: false)
        s.autohide = DockPrefs.bool("autohide", default: false)
        s.autohideDelay = DockPrefs.double("autohide-delay", default: 0.5)
        s.autohideSpeed = DockPrefs.double("autohide-time-modifier", default: 0.5)
        s.showRecents = DockPrefs.bool("show-recents", default: true)
        s.showIndicators = DockPrefs.bool("show-process-indicators", default: true)
        s.launchAnimation = DockPrefs.bool("launchanim", default: true)
        s.openAppsOnly = DockPrefs.bool("static-only", default: false)
        s.dimHidden = DockPrefs.bool("showhidden", default: false)
        s.scrollToOpen = DockPrefs.bool("scroll-to-open", default: false)
        return s
    }

    /// Writes everything and restarts the Dock. While Dawck is standing in for
    /// the Dock, the autohide keys are Dawck's and are left alone.
    func write(keepingTakeover: Bool) {
        DockPrefs.set("tilesize", clamp(tileSize, 16, 128))
        DockPrefs.set("magnification", magnification)
        DockPrefs.set("largesize", clamp(largeSize, 16, 128))
        DockPrefs.set("orientation", position.rawValue)
        DockPrefs.set("mineffect", minimizeEffect.rawValue)
        DockPrefs.set("minimize-to-application", minimizeToApp)
        if !keepingTakeover {
            DockPrefs.set("autohide", autohide)
            DockPrefs.set("autohide-delay", clamp(autohideDelay, 0, 5))
            DockPrefs.set("autohide-time-modifier", clamp(autohideSpeed, 0, 3))
        }
        DockPrefs.set("show-recents", showRecents)
        DockPrefs.set("show-process-indicators", showIndicators)
        DockPrefs.set("launchanim", launchAnimation)
        DockPrefs.set("static-only", openAppsOnly)
        DockPrefs.set("showhidden", dimHidden)
        DockPrefs.set("scroll-to-open", scrollToOpen)
        DockPrefs.commit()
        DockPrefs.restartDock()
    }
}

// MARK: - Contents

/// One tile of the real Dock.
struct SystemTile: Equatable {
    var index: Int
    var path: String?
    var label: String
    var isSpacer: Bool
    var bundleID: String?
}

/// Reads the real Dock's contents, and watches its preference file so a
/// change made anywhere (by the Dock, by Dawck, by another tool) shows up at
/// once. Nothing polls while no dock mirrors the system Dock.
final class SystemDockReader: ObservableObject {
    static let shared = SystemDockReader()

    @Published private(set) var pinned: [SystemTile] = []
    @Published private(set) var others: [SystemTile] = []

    private var subscribers = 0
    private var watch: DispatchSourceFileSystemObject?
    private var backstop: DispatchSourceTimer?
    private var debounce: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.matanlevi.Dawck.dock-reader", qos: .utility)

    private var preferencesURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.apple.dock.plist")
    }

    private init() {}

    func start() {
        subscribers += 1
        guard backstop == nil else { return }
        refresh()
        armWatch()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(10))
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        backstop = timer
    }

    func stop() {
        subscribers = max(0, subscribers - 1)
        guard subscribers == 0 else { return }
        watch?.cancel()
        watch = nil
        backstop?.cancel()
        backstop = nil
        debounce?.cancel()
    }

    private func armWatch() {
        watch?.cancel()
        let descriptor = open(preferencesURL.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .delete, .rename, .extend], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self else { return }
            let replaced = source?.data.contains(.delete) == true || source?.data.contains(.rename) == true
            self.scheduleRefresh()
            if replaced { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.armWatch() } }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watch = source
    }

    private func scheduleRefresh() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func refresh() {
        queue.async {
            // A fresh read, not the process's cached copy.
            CFPreferencesAppSynchronize(DockPrefs.domain)
            let apps = Self.read("persistent-apps")
            let rest = Self.read("persistent-others")
            DispatchQueue.main.async {
                if apps != self.pinned { self.pinned = apps }
                if rest != self.others { self.others = rest }
            }
        }
    }

    static func read(_ key: String) -> [SystemTile] {
        guard let tiles = DockPrefs.raw(key) as? [[String: Any]] else { return [] }
        return tiles.prefix(300).enumerated().map { index, entry in
            let type = entry["tile-type"] as? String ?? "file-tile"
            let data = entry["tile-data"] as? [String: Any] ?? [:]
            let path = (data["file-data"] as? [String: Any]).flatMap(path(from:))
            return SystemTile(index: index, path: path, label: (data["file-label"] as? String ?? "").sanitized(max: 120),
                              isSpacer: type.hasSuffix("spacer-tile"), bundleID: data["bundle-identifier"] as? String)
        }
    }

    /// `_CFURLStringType` 15 is a file URL; 0 is a bare POSIX path.
    static func path(from fileData: [String: Any]) -> String? {
        guard let string = fileData["_CFURLString"] as? String else { return nil }
        let type = fileData["_CFURLStringType"] as? Int ?? 15
        let path = type == 15 ? URL(string: string)?.path : string
        guard let path, !path.isEmpty else { return nil }
        return path
    }
}

/// Edits the real Dock's contents. Existing entries are moved and removed as
/// they are — every key the Dock wrote is kept — and new ones are written the
/// way the Dock writes them. Writes are batched: several edits in a row cost
/// one Dock restart.
enum SystemDockEditor {
    private static let queue = DispatchQueue(label: "com.matanlevi.Dawck.dock-editor", qos: .userInitiated)
    private static var restartWork: DispatchWorkItem?

    enum Section: String {
        case apps = "persistent-apps"
        case others = "persistent-others"
    }

    private static func entries(_ section: Section) -> [[String: Any]] {
        CFPreferencesAppSynchronize(DockPrefs.domain)
        return DockPrefs.raw(section.rawValue) as? [[String: Any]] ?? []
    }

    private static func write(_ entries: [[String: Any]], _ section: Section) {
        DockPrefs.set(section.rawValue, entries)
        DockPrefs.commit()
        scheduleRestart()
        DispatchQueue.main.async { SystemDockReader.shared.refresh() }
    }

    private static func scheduleRestart() {
        DispatchQueue.main.async {
            restartWork?.cancel()
            let work = DispatchWorkItem { queue.async { DockPrefs.restartDock() } }
            restartWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
    }

    /// Finds an entry by index, double-checking it still points where it did.
    private static func locate(_ path: String?, near index: Int, in list: [[String: Any]]) -> Int? {
        func pathAt(_ i: Int) -> String? {
            ((list[i]["tile-data"] as? [String: Any])?["file-data"] as? [String: Any]).flatMap(SystemDockReader.path(from:))
        }
        if list.indices.contains(index), pathAt(index) == path { return index }
        guard let path else { return nil }
        return list.indices.first { pathAt($0) == path }
    }

    /// Moves an entry so it ends up at `finalIndex` of its section (counted
    /// after it has been taken out of its old place).
    static func move(_ section: Section, path: String?, from index: Int, toFinalIndex finalIndex: Int) {
        queue.async {
            var list = entries(section)
            guard let source = locate(path, near: index, in: list) else { return }
            let entry = list.remove(at: source)
            let target = min(max(finalIndex, 0), list.count)
            guard target != source else { return }
            list.insert(entry, at: target)
            write(list, section)
        }
    }

    static func removePinned(path: String?, at index: Int) {
        queue.async {
            var list = entries(.apps)
            guard let source = locate(path, near: index, in: list) else { return }
            list.remove(at: source)
            write(list, .apps)
        }
    }

    static func removeOther(path: String?, at index: Int) {
        queue.async {
            var list = entries(.others)
            guard let source = locate(path, near: index, in: list) else { return }
            list.remove(at: source)
            write(list, .others)
        }
    }

    /// Keeps apps in the Dock, at `index` among the pinned apps (or the end).
    static func pin(appPaths: [String], at index: Int? = nil) {
        queue.async {
            var list = entries(.apps)
            var position = min(max(index ?? list.count, 0), list.count)
            for path in appPaths where path.hasSuffix(".app") {
                if locate(path, near: -1, in: list) != nil { continue }
                list.insert(newEntry(path: path, directory: false), at: position)
                position += 1
            }
            write(list, .apps)
        }
    }

    /// Adds folders and documents to the right-hand section.
    static func addOthers(paths: [String]) {
        queue.async {
            var list = entries(.others)
            for path in paths where locate(path, near: -1, in: list) == nil {
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                list.append(newEntry(path: path, directory: isDirectory.boolValue))
            }
            write(list, .others)
        }
    }

    private static func newEntry(path: String, directory: Bool) -> [String: Any] {
        let url = URL(fileURLWithPath: path, isDirectory: directory)
        var data: [String: Any] = [
            "file-data": ["_CFURLString": url.absoluteString, "_CFURLStringType": 15],
            "file-label": FileManager.default.displayName(atPath: path),
            "file-type": directory ? 2 : 41,
        ]
        if let bundleID = Bundle(url: url)?.bundleIdentifier, path.hasSuffix(".app") { data["bundle-identifier"] = bundleID }
        if directory {
            data["displayas"] = 0
            data["showas"] = 0
            data["arrangement"] = 1
        }
        return ["tile-type": directory ? "directory-tile" : "file-tile", "tile-data": data]
    }
}

// MARK: - Replacing the Dock

/// Hides the real Dock so a Dawck dock can stand in for it, on every display.
///
/// There is no API to remove the Dock. What every dock replacement does is
/// turn on autohide with a reveal delay so long the Dock never comes back on
/// its own; Dawck remembers the exact settings it found and puts them back
/// when replacement is turned off — and, unless asked not to, whenever Dawck
/// quits, so the Mac is never left without a Dock. If anything ever goes wrong,
/// System Settings → Desktop & Dock → "Automatically hide and show the Dock"
/// switched off undoes it completely, with or without Dawck.
final class DockTakeover: ObservableObject {
    static let shared = DockTakeover()

    @Published private(set) var isEnabled: Bool
    @Published var restoresOnQuit: Bool { didSet { UserDefaults.standard.set(restoresOnQuit, forKey: Self.restoreKey) } }

    private static let enabledKey = "takeover.enabled"
    private static let restoreKey = "takeover.restoresOnQuit"
    private static let savedKey = "takeover.savedAutohide"
    static let hiddenDelay: Double = 1000

    private struct AutohideState: Codable {
        var autohide: Bool
        var delay: Double
        var speed: Double
    }

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        restoresOnQuit = UserDefaults.standard.object(forKey: Self.restoreKey) as? Bool ?? true
    }

    /// Whether the real Dock is currently hidden the way Dawck hides it.
    static var isSystemDockHidden: Bool {
        DockPrefs.bool("autohide", default: false) && DockPrefs.double("autohide-delay", default: 0) >= hiddenDelay - 1
    }

    func enable(completion: @escaping () -> Void = {}) {
        isEnabled = true
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        hideSystemDock(completion: completion)
    }

    func disable(completion: @escaping () -> Void = {}) {
        isEnabled = false
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        showSystemDock(completion: completion)
    }

    /// Called at launch: hide the Dock again if Dawck brought it back on quit.
    func resumeIfNeeded() {
        guard isEnabled, !Self.isSystemDockHidden else { return }
        hideSystemDock()
    }

    /// Called at quit. Synchronous: the app is about to exit.
    func handleTermination() {
        guard isEnabled, restoresOnQuit else { return }
        writeRestore()
    }

    private func hideSystemDock(completion: @escaping () -> Void = {}) {
        DispatchQueue.global(qos: .userInitiated).async {
            if !Self.isSystemDockHidden {
                let current = AutohideState(autohide: DockPrefs.bool("autohide", default: false),
                                            delay: DockPrefs.double("autohide-delay", default: 0.5),
                                            speed: DockPrefs.double("autohide-time-modifier", default: 0.5))
                if let data = try? JSONEncoder().encode(current) { UserDefaults.standard.set(data, forKey: Self.savedKey) }
            }
            DockPrefs.set("autohide", true)
            DockPrefs.set("autohide-delay", Self.hiddenDelay)
            DockPrefs.commit()
            DockPrefs.restartDock()
            DispatchQueue.main.async { completion() }
        }
    }

    private func showSystemDock(completion: @escaping () -> Void = {}) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.writeRestore()
            DispatchQueue.main.async { completion() }
        }
    }

    private func writeRestore() {
        var state = AutohideState(autohide: false, delay: 0.5, speed: 0.5)
        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let saved = try? JSONDecoder().decode(AutohideState.self, from: data) {
            state = saved
        }
        // Never restore our own "hidden" delay, whatever got saved.
        if state.delay >= Self.hiddenDelay - 1 { state.delay = 0.5 }
        DockPrefs.set("autohide", state.autohide)
        DockPrefs.set("autohide-delay", state.delay)
        DockPrefs.set("autohide-time-modifier", state.speed)
        DockPrefs.commit()
        DockPrefs.restartDock()
    }

    /// A dock set up to stand in for the real one: the Dock's own apps, on
    /// every display, at the Dock's position and size.
    static func makeReplacementDock(style: DockStyle) -> Dock {
        let settings = SystemDockSettings.read()
        var dock = Dock(name: "Dock")
        dock.replacesSystemDock = true
        dock.contentMode = .systemDock
        dock.showsOnAllScreens = true
        dock.edge = settings.position.edge
        dock.edgeMargin = 5
        dock.tileSize = clamp(settings.tileSize, 32, 96)
        dock.magnificationEnabled = settings.magnification
        dock.magnifiedTileSize = max(clamp(settings.largeSize, 32, 128), dock.tileSize)
        dock.showsRunningIndicators = settings.showIndicators
        dock.hidesInFullscreen = true
        dock.revealsAtEdgeWhenHidden = true
        dock.appearAnimation = .slide
        dock.items = [DockItem(kind: .trash)]
        return dock
    }
}
