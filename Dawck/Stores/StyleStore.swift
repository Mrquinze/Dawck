import Foundation
import Combine

/// The current look, and any looks the user saved. A dock follows the current
/// look unless it names a saved one of its own.
final class StyleStore: ObservableObject {
    @Published var current: DockStyle { didSet { save() } }
    @Published var saved: [DockStyle] { didSet { save() } }

    private static let currentKey = "style.v4.current"
    private static let savedKey = "style.v4.saved"
    private static let legacyActiveKey = "glassTheme.active"
    private static let legacySavedKey = "glassTheme.saved"
    private let writer = DebouncedWriter()

    init() {
        let defaults = UserDefaults.standard
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: Self.currentKey), let style = try? decoder.decode(DockStyle.self, from: data) {
            current = style
        } else if let data = defaults.data(forKey: Self.legacyActiveKey), let legacy = try? decoder.decode(LegacyTheme.self, from: data) {
            current = legacy.converted
        } else {
            current = .standard
        }
        if let data = defaults.data(forKey: Self.savedKey), let styles = try? decoder.decode([DockStyle].self, from: data) {
            saved = styles
        } else if let data = defaults.data(forKey: Self.legacySavedKey), let legacy = try? decoder.decode([LegacyTheme].self, from: data) {
            // Keep 3.0's identities so docks that pointed at a saved theme still do.
            let ids = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.map { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) } ?? []
            saved = legacy.enumerated().map { index, theme in
                var style = theme.converted
                if index < ids.count, let id = ids[index] { style.id = id }
                return style
            }
        } else {
            saved = []
        }
    }

    /// The look a dock renders with.
    func style(for id: UUID?) -> DockStyle {
        guard let id else { return current }
        return saved.first { $0.id == id } ?? current
    }

    func saveCurrent(named name: String) -> DockStyle {
        let copy = current.copy(named: name)
        saved.append(copy)
        return copy
    }

    func delete(_ id: UUID) {
        saved.removeAll { $0.id == id }
    }

    func apply(_ style: DockStyle) {
        var style = style
        style.sanitize()
        current = style
    }

    func update(_ style: DockStyle) {
        if let index = saved.firstIndex(where: { $0.id == style.id }) {
            saved[index] = style
        } else if style.id == current.id {
            current = style
        }
    }

    func flush() { writer.flush() }

    private func save() {
        writer.schedule { [current, saved] in
            let encoder = JSONEncoder()
            if let data = try? encoder.encode(current) { UserDefaults.standard.set(data, forKey: Self.currentKey) }
            if let data = try? encoder.encode(saved) { UserDefaults.standard.set(data, forKey: Self.savedKey) }
        }
    }
}
