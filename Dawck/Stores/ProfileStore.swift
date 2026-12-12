import Foundation
import Combine
import CryptoKit

/// Saved profiles: capture the current setup, switch to one, share as a file.
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [DockProfile] { didSet { save() } }
    @Published var activeID: UUID? { didSet { UserDefaults.standard.set(activeID?.uuidString, forKey: Self.activeKey) } }

    private static let key = "profiles.v4"
    private static let legacyKey = "dockProfiles"
    private static let activeKey = "profiles.v4.active"

    private unowned let docks: DockStore
    private unowned let styles: StyleStore

    init(docks: DockStore, styles: StyleStore) {
        self.docks = docks
        self.styles = styles
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.key) ?? defaults.data(forKey: Self.legacyKey),
           let decoded = try? JSONDecoder().decode([DockProfile].self, from: data) {
            profiles = decoded
        } else {
            profiles = []
        }
        activeID = defaults.string(forKey: Self.activeKey).flatMap(UUID.init(uuidString:))
    }

    @discardableResult
    func capture(named name: String) -> DockProfile {
        let profile = DockProfile(name: name, docks: docks.docks, style: styles.current)
        profiles.append(profile)
        activeID = profile.id
        return profile
    }

    func apply(_ profile: DockProfile) {
        styles.apply(profile.style)
        // The dock standing in for the system Dock stays as it is: a profile
        // switch is about layouts, not about bringing the real Dock back.
        var incoming = profile.docks.map { dock -> Dock in var d = dock; d.replacesSystemDock = false; return d }
        if let replacement = docks.replacementDock { incoming.insert(replacement, at: 0) }
        docks.replaceAll(with: incoming)
        activeID = profile.id
    }

    func update(_ profile: DockProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index].docks = docks.docks.filter { !$0.replacesSystemDock }
        profiles[index].style = styles.current
        activeID = profile.id
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = String(name.prefix(80))
    }

    func delete(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if activeID == id { activeID = nil }
    }

    func replaceAll(with profiles: [DockProfile]) {
        self.profiles = profiles
        if let activeID, !profiles.contains(where: { $0.id == activeID }) { self.activeID = nil }
    }

    func export(_ profile: DockProfile, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profile).write(to: url, options: .atomic)
    }

    enum ImportError: LocalizedError {
        case badSize
        var errorDescription: String? { "That file is empty or too large to be a Dawck profile." }
    }

    @discardableResult
    func importProfile(from url: URL) throws -> DockProfile {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 2 * 1024 * 1024 else { throw ImportError.badSize }
        var profile = try JSONDecoder().decode(DockProfile.self, from: Data(contentsOf: url))
        profile.sanitizeAsImport()
        profile.id = UUID()
        if profiles.contains(where: { $0.name == profile.name }) { profile.name += " (Imported)" }
        profiles.append(profile)
        return profile
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}

/// Snapshots of everything Dawck keeps, so an afternoon of experiments is
/// undoable. Automatic ones are taken at most daily and only when something
/// changed; ten are kept. Manual ones are kept until deleted.
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    struct Info: Identifiable, Equatable {
        let url: URL
        let date: Date
        let isAutomatic: Bool
        var id: URL { url }
    }

    private struct Snapshot: Codable {
        var version = 4
        var docks: [Dock]
        var style: DockStyle
        var savedStyles: [DockStyle]
        var profiles: [DockProfile]
    }

    @Published private(set) var backups: [Info] = []

    private weak var docks: DockStore?
    private weak var styles: StyleStore?
    private weak var profiles: ProfileStore?
    private let keep = 10

    private init() {}

    func configure(docks: DockStore, styles: StyleStore, profiles: ProfileStore) {
        self.docks = docks
        self.styles = styles
        self.profiles = profiles
        refresh()
    }

    private var folder: URL { DawckInfo.folder("Backups") }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        backups = files.filter { $0.pathExtension == "dawckbackup" }.map { url in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return Info(url: url, date: date, isAutomatic: url.lastPathComponent.hasPrefix("auto-"))
        }.sorted { $0.date > $1.date }
    }

    private func snapshotData() -> Data? {
        guard let docks, let styles, let profiles else { return nil }
        let snapshot = Snapshot(docks: docks.docks, style: styles.current, savedStyles: styles.saved, profiles: profiles.profiles)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(snapshot)
    }

    @discardableResult
    func backUp(automatic: Bool) -> Bool {
        guard let data = snapshotData() else { return false }
        if automatic, let newest = backups.first {
            if Date().timeIntervalSince(newest.date) < 24 * 3600 { return false }
            if let previous = try? Data(contentsOf: newest.url), SHA256.hash(data: previous) == SHA256.hash(data: data) { return false }
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        let url = folder.appendingPathComponent("\(automatic ? "auto" : "manual")-\(stamp.string(from: Date())).dawckbackup")
        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { return false }
        refresh()
        for old in backups.filter(\.isAutomatic).dropFirst(keep) { try? FileManager.default.removeItem(at: old.url) }
        refresh()
        return true
    }

    enum RestoreError: LocalizedError {
        case notABackup, unreadable
        var errorDescription: String? {
            self == .notABackup ? "That isn't one of Dawck's own backups." : "That backup couldn't be read."
        }
    }

    /// Restores a snapshot from Dawck's own folder, backing up the current
    /// state first so the restore can itself be undone.
    func restore(_ info: Info) throws {
        guard info.url.standardizedFileURL.deletingLastPathComponent() == folder.standardizedFileURL,
              info.url.pathExtension == "dawckbackup" else { throw RestoreError.notABackup }
        guard let size = try? info.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 16 * 1024 * 1024,
              let data = try? Data(contentsOf: info.url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { throw RestoreError.unreadable }
        backUp(automatic: false)
        let replacement = docks?.replacementDock
        var restored = snapshot.docks.map { dock -> Dock in var d = dock; d.sanitize(); d.replacesSystemDock = false; return d }
        if let replacement { restored.insert(replacement, at: 0) }
        docks?.replaceAll(with: restored)
        styles?.apply(snapshot.style)
        styles?.saved = snapshot.savedStyles
        profiles?.replaceAll(with: snapshot.profiles)
    }

    func delete(_ info: Info) {
        try? FileManager.default.removeItem(at: info.url)
        refresh()
    }
}
