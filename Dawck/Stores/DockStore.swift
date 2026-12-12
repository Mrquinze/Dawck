import AppKit
import Combine
import SwiftUI

/// Coalesces bursts of saves (a slider drag changes a value dozens of times a
/// second) into one write after a short quiet moment. Pending work is flushed
/// when the app resigns active or quits, so nothing is lost to the delay.
final class DebouncedWriter {
    private let delay: TimeInterval
    private var pending: (() -> Void)?
    private var work: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    init(delay: TimeInterval = 0.35) {
        self.delay = delay
        for name in [NSApplication.willTerminateNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.flush()
            })
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func schedule(_ block: @escaping () -> Void) {
        pending = block
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flush() }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func flush() {
        work?.cancel()
        work = nil
        let block = pending
        pending = nil
        block?()
    }
}

/// Persists the user's docks.
final class DockStore: ObservableObject {
    @Published var docks: [Dock] { didSet { save() } }

    static let defaultsKey = "docks.v4"
    /// Where 3.0 kept its docks; read once when 4.0 has nothing of its own yet.
    static let legacyKey = "secondaryDocks"

    private let writer = DebouncedWriter()

    init() {
        docks = Self.load()
    }

    static func load() -> [Dock] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: defaultsKey) {
            if let docks = try? JSONDecoder().decode([Dock].self, from: data) { return docks }
            // Left on disk untouched: a decode failure is likelier a bug than
            // corruption, and wiping it would make it permanent.
            NSLog("Dawck: couldn't read saved docks; leaving them untouched.")
            return []
        }
        if let data = defaults.data(forKey: legacyKey), let docks = try? JSONDecoder().decode([Dock].self, from: data) {
            return docks
        }
        return []
    }

    private func save() {
        writer.schedule { [docks] in
            guard let data = try? JSONEncoder().encode(docks) else { return }
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func flush() { writer.flush() }

    func dock(_ id: UUID) -> Dock? { docks.first { $0.id == id } }

    var replacementDock: Dock? { docks.first { $0.replacesSystemDock } }

    func replaceAll(with docks: [Dock]) {
        self.docks = docks
    }

    @discardableResult
    func addDock(edge: DockEdge = .bottom) -> Dock {
        var dock = Dock(name: "Dock \(docks.count + 1)")
        dock.edge = edge
        dock.items = [.widget(.clock), DockItem(kind: .separator), DockItem(kind: .trash)]
        docks.append(dock)
        return dock
    }

    /// A first dock for the welcome tour: a few apps that exist on this Mac,
    /// a website, a clock and the Trash.
    @discardableResult
    func addStarterDock() -> Dock {
        var dock = Dock(name: "My Dock")
        dock.edge = .left
        dock.tileSize = 46
        dock.magnifiedTileSize = 64
        let candidates = ["/System/Applications/Mail.app", "/System/Applications/Messages.app",
                          "/System/Cryptexes/App/System/Applications/Safari.app", "/Applications/Safari.app",
                          "/System/Applications/Music.app", "/System/Applications/Notes.app",
                          "/System/Applications/Calendar.app"]
        var seen = Set<String>()
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            if seen.insert((path as NSString).lastPathComponent).inserted { dock.items.append(DockItem(path: path)) }
        }
        dock.items.append(DockItem(kind: .separator))
        dock.items.append(.website("https://www.apple.com", name: "Apple"))
        dock.items.append(.widget(.clock))
        dock.items.append(DockItem(kind: .trash))
        docks.append(dock)
        return dock
    }

    func update(_ dock: Dock) {
        guard let index = docks.firstIndex(where: { $0.id == dock.id }), docks[index] != dock else { return }
        docks[index] = dock
    }

    func mutate(_ id: UUID, _ change: (inout Dock) -> Void) {
        guard let index = docks.firstIndex(where: { $0.id == id }) else { return }
        var copy = docks[index]
        change(&copy)
        copy.sanitize()
        if copy != docks[index] { docks[index] = copy }
    }

    func remove(_ id: UUID) {
        docks.removeAll { $0.id == id }
    }

    func duplicate(_ id: UUID) {
        guard let dock = dock(id) else { return }
        var copy = dock
        copy.id = UUID()
        copy.name = "\(dock.name) Copy"
        copy.replacesSystemDock = false
        copy.hotkey = nil
        copy.items = dock.items.map { var item = $0; item.id = UUID(); return item }
        docks.append(copy)
    }

    // MARK: Tiles

    func insertItems(_ items: [DockItem], at index: Int, in dockID: UUID) {
        mutate(dockID) { dock in
            var position = min(max(index, 0), dock.items.count)
            for item in items {
                if item.kind == .file, dock.items.contains(where: { $0.kind == .file && $0.path == item.path }) { continue }
                guard dock.items.count < 300 else { break }
                dock.items.insert(item, at: position)
                position += 1
            }
        }
    }

    func appendItem(_ item: DockItem, to dockID: UUID) {
        guard let dock = dock(dockID) else { return }
        insertItems([item], at: dock.items.count, in: dockID)
    }

    func replaceItem(_ item: DockItem, in dockID: UUID) {
        mutate(dockID) { dock in
            guard let index = dock.items.firstIndex(where: { $0.id == item.id }) else { return }
            var stored = item
            stored.origin = .own
            dock.items[index] = stored
        }
    }

    func removeItem(_ itemID: UUID, from dockID: UUID) {
        mutate(dockID) { $0.items.removeAll { $0.id == itemID } }
    }

    /// Moves a tile to an insertion index measured against the list *before*
    /// the move, which is the form drag and drop produces.
    func moveItem(id: UUID, toInsertionIndex destination: Int, in dockID: UUID) {
        mutate(dockID) { dock in
            guard let source = dock.items.firstIndex(where: { $0.id == id }) else { return }
            let clamped = min(max(destination, 0), dock.items.count)
            let item = dock.items.remove(at: source)
            let target = clamped > source ? clamped - 1 : clamped
            dock.items.insert(item, at: min(target, dock.items.count))
        }
    }

    func moveItems(in dockID: UUID, from offsets: IndexSet, to destination: Int) {
        mutate(dockID) { $0.items.move(fromOffsets: offsets, toOffset: destination) }
    }

    /// Fills in the item's trust flag after the user approved it.
    func trust(_ itemID: UUID, in dockID: UUID) {
        mutate(dockID) { dock in
            if let index = dock.items.firstIndex(where: { $0.id == itemID }) { dock.items[index].isTrusted = true }
        }
    }
}
