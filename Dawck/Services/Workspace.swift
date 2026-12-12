import AppKit
import Combine

/// Tracks running apps (event-driven), and — only for docks that ask — which
/// of them have a window on the Space in view.
///
/// "Apps on this Space" has no public API; `CGWindowListCopyWindowInfo` with
/// `.optionOnScreenOnly` returns the windows of the current Space, and only
/// their owners and layers are read — never titles — so no Screen Recording
/// permission is involved.
final class RunningApps: ObservableObject {
    static let shared = RunningApps()

    /// Regular apps that are running, in launch order.
    @Published private(set) var apps: [NSRunningApplication] = []
    @Published private(set) var running: Set<String> = []
    @Published private(set) var onCurrentSpace: Set<String> = []
    @Published private(set) var isSpaceDataUsable = true

    private var observers: [NSObjectProtocol] = []
    private var spaceTimer: DispatchSourceTimer?
    private var subscribers = 0
    private var spaceSubscribers = 0

    private init() {}

    func start(trackingSpaces: Bool) {
        subscribers += 1
        if trackingSpaces {
            spaceSubscribers += 1
            if spaceTimer == nil {
                refreshSpace()
                let timer = DispatchSource.makeTimerSource(queue: .main)
                timer.schedule(deadline: .now() + 3, repeating: 3, leeway: .milliseconds(800))
                timer.setEventHandler { [weak self] in self?.refreshSpace() }
                timer.resume()
                spaceTimer = timer
            }
        }
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshRunning() })
        }
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard let self, self.spaceSubscribers > 0 else { return }
                self.refreshSpace()
            }
        })
        refreshRunning()
    }

    func stop(trackingSpaces: Bool) {
        subscribers = max(0, subscribers - 1)
        if trackingSpaces {
            spaceSubscribers = max(0, spaceSubscribers - 1)
            if spaceSubscribers == 0 { spaceTimer?.cancel(); spaceTimer = nil }
        }
        guard subscribers == 0 else { return }
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
    }

    private func refreshRunning() {
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleURL != nil }
        let ids = Set(regular.compactMap(\.bundleIdentifier))
        if ids != running { running = ids }
        if regular.map(\.processIdentifier) != apps.map(\.processIdentifier) { apps = regular }
    }

    private func refreshSpace() {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        var pids = Set<pid_t>()
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0, let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            pids.insert(pid)
        }
        let ids = Set(NSWorkspace.shared.runningApplications.filter { pids.contains($0.processIdentifier) }.compactMap(\.bundleIdentifier))
        let usable = !ids.isEmpty || running.isEmpty
        if usable != isSpaceDataUsable { isSpaceDataUsable = usable }
        if ids != onCurrentSpace { onCurrentSpace = ids }
    }
}

/// Caches the filesystem facts tiles need — whether a path exists, whether it
/// is a folder to browse, and an app's bundle identifier — for a few seconds,
/// instead of asking the disk every time a dock lays out.
final class PathInfoCache {
    static let shared = PathInfoCache()

    private struct Entry {
        let exists: Bool
        let isFolder: Bool
        let bundleID: String?
        let sampledAt: Date
    }

    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    private init() {}

    func exists(_ path: String) -> Bool { entry(path).exists }
    func isBrowsableFolder(_ path: String) -> Bool { entry(path).isFolder }
    func bundleIdentifier(forAppAt path: String) -> String? { entry(path).bundleID }

    func invalidate() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    private func entry(_ path: String) -> Entry {
        lock.lock()
        if let cached = entries[path], Date().timeIntervalSince(cached.sampledAt) < 10 {
            lock.unlock()
            return cached
        }
        lock.unlock()
        var isDirectory: ObjCBool = false
        let exists = !path.isEmpty && FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        let isApp = (path as NSString).pathExtension.lowercased() == "app"
        let bundleID = exists && isApp ? Bundle(url: URL(fileURLWithPath: path))?.bundleIdentifier : nil
        let fresh = Entry(exists: exists, isFolder: exists && isDirectory.boolValue && !isApp, bundleID: bundleID, sampledAt: Date())
        lock.lock()
        entries[path] = fresh
        lock.unlock()
        return fresh
    }
}

/// Watches other apps' windows, for docks that step aside when a window
/// covers them or an app goes full screen. Reads only frames and owners, at
/// the moments they can change, with a slow backstop — and only while some
/// dock has asked.
final class WindowObserver {
    static let shared = WindowObserver()

    struct Snapshot: Equatable {
        var frames: [CGRect] = []
        var fullscreenDisplays: Set<Int> = []
    }

    private var handlers: [ObjectIdentifier: (Snapshot) -> Void] = [:]
    private var latest = Snapshot()
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var backstop: DispatchSourceTimer?
    private var lastDragCheck: CFAbsoluteTime = 0
    private var pending = false

    private init() {}

    func register(_ owner: AnyObject, handler: @escaping (Snapshot) -> Void) {
        handlers[ObjectIdentifier(owner)] = handler
        if handlers.count == 1 { install() }
        handler(latest)
        check()
    }

    func unregister(_ owner: AnyObject) {
        handlers[ObjectIdentifier(owner)] = nil
        if handlers.isEmpty { uninstall() }
    }

    private func install() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.scheduleCheck(after: 0.05) })
        }
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleCheck(after: 0.4)
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleCheck(after: 0.3)
        })
        if let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in self?.scheduleCheck(after: 0.05) }) {
            monitors.append(up)
        }
        if let drag = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] _ in
            let now = CFAbsoluteTimeGetCurrent()
            guard let self, now - self.lastDragCheck > 0.12 else { return }
            self.lastDragCheck = now
            self.check()
        }) { monitors.append(drag) }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        backstop = timer
    }

    private func uninstall() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        observers.forEach {
            NSWorkspace.shared.notificationCenter.removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        observers = []
        backstop?.cancel()
        backstop = nil
    }

    private func scheduleCheck(after delay: TimeInterval) {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.pending = false
            self?.check()
        }
    }

    private func check() {
        guard !handlers.isEmpty else { return }
        let snapshot = Self.read()
        guard snapshot != latest else { return }
        latest = snapshot
        for handler in handlers.values { handler(snapshot) }
    }

    private static func read() -> Snapshot {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height else { return Snapshot() }
        let me = ProcessInfo.processInfo.processIdentifier
        var snapshot = Snapshot()
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? pid_t) != me,
                  ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  w >= 40, h >= 40 else { continue }
            snapshot.frames.append(CGRect(x: x, y: primaryHeight - y - h, width: w, height: h))
        }
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let target = screen.frame
            if snapshot.frames.contains(where: { abs($0.minX - target.minX) < 2 && abs($0.minY - target.minY) < 2
                && abs($0.width - target.width) < 2 && abs($0.height - target.height) < 2 }) {
                snapshot.fullscreenDisplays.insert(id)
            }
        }
        return snapshot
    }
}

/// Tells every dock where the pointer is, from event monitors rather than a
/// timer: they fire only when the pointer moves, cost nothing while it rests,
/// and wake a napping app at once.
final class PointerHub {
    static let shared = PointerHub()

    private var global: Any?
    private var local: Any?
    private var handlers: [ObjectIdentifier: (NSPoint) -> Void] = [:]

    private init() {}

    func register(_ owner: AnyObject, handler: @escaping (NSPoint) -> Void) {
        handlers[ObjectIdentifier(owner)] = handler
        guard global == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in self?.fire() }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.fire()
            return event
        }
    }

    func unregister(_ owner: AnyObject) {
        handlers[ObjectIdentifier(owner)] = nil
        guard handlers.isEmpty else { return }
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
    }

    func fire() {
        let point = NSEvent.mouseLocation
        for handler in handlers.values { handler(point) }
    }
}

/// macOS 27's system-wide clear↔opaque glass slider, read from the global
/// preference where System Settings keeps it, so custom glass can follow it.
final class SystemGlass: ObservableObject {
    static let shared = SystemGlass()

    /// 0 most clear, 1 most opaque; 0.5 where the setting doesn't exist.
    @Published private(set) var amount: Double = 0.5
    private var observer: NSObjectProtocol?

    private init() {
        amount = Self.read()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let latest = Self.read()
            if abs(latest - self.amount) > 0.0005 { self.amount = latest }
        }
    }

    private static func read() -> Double {
        switch UserDefaults.standard.object(forKey: "NSGlassTintAmount") {
        case let number as NSNumber: return clamp(number.doubleValue, 0, 1)
        case let string as String: return clamp(Double(string) ?? 0.5, 0, 1)
        default: return 0.5
        }
    }

    /// −1 clearest … +1 most opaque.
    var bias: Double { (amount - 0.5) * 2 }

    /// Whether Apple's Liquid Glass can be used on this Mac.
    static var hasNativeGlass: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}

/// An `NSMenuItem` that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    convenience init(_ title: String, symbol: String? = nil, enabled: Bool = true, state: NSControl.StateValue = .off,
                     key: String = "", handler: (() -> Void)?) {
        self.init(title: title, action: handler == nil ? nil : #selector(fire), keyEquivalent: key)
        self.handler = handler
        target = self
        isEnabled = enabled && handler != nil
        self.state = state
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @objc private func fire() { handler?() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, symbol: String? = nil, enabled: Bool = true, state: NSControl.StateValue = .off,
             key: String = "", _ handler: (() -> Void)?) -> NSMenuItem {
        let item = ClosureMenuItem(title, symbol: symbol, enabled: enabled, state: state, key: key, handler: handler)
        addItem(item)
        return item
    }

    @discardableResult
    func addSubmenu(_ title: String, symbol: String? = nil) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        let submenu = NSMenu(title: title)
        item.submenu = submenu
        addItem(item)
        return submenu
    }

    func addHeader(_ title: String) {
        addItem(NSMenuItem.sectionHeader(title: title))
    }
}
