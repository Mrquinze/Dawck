import WidgetKit
import SwiftUI
import AppIntents
import AppKit

// MARK: - Choosing a dock

struct DockEntity: AppEntity {
    let id: String
    let name: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Dock" }
    static var defaultQuery = DockQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct DockQuery: EntityQuery {
    func entities(for identifiers: [DockEntity.ID]) async throws -> [DockEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [DockEntity] { all() }

    func defaultResult() async -> DockEntity? { all().first }

    private func all() -> [DockEntity] {
        (DesktopPayload.load()?.docks ?? []).map { DockEntity(id: $0.id, name: $0.name) }
    }
}

struct SelectDockIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose a Dock"
    static var description = IntentDescription("Which of your Dawck docks this widget shows.")

    @Parameter(title: "Dock")
    var dock: DockEntity?
}

// MARK: - Timeline

struct DockEntry: TimelineEntry {
    let date: Date
    let dock: DesktopPayload.DockInfo?
    let background: [Color]
    let darkText: Bool
}

struct DockProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DockEntry {
        DockEntry(date: Date(), dock: nil, background: [.blue, .purple], darkText: false)
    }

    func snapshot(for configuration: SelectDockIntent, in context: Context) async -> DockEntry {
        entry(for: configuration)
    }

    func timeline(for configuration: SelectDockIntent, in context: Context) async -> Timeline<DockEntry> {
        // Dawck reloads the timeline whenever a dock changes, so no schedule is needed.
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    private func entry(for configuration: SelectDockIntent) -> DockEntry {
        let payload = DesktopPayload.load()
        let dock = payload?.docks.first { $0.id == configuration.dock?.id } ?? payload?.docks.first
        let colors = (payload?.background ?? []).compactMap { parts -> Color? in
            guard parts.count >= 3 else { return nil }
            return Color(.sRGB, red: parts[0], green: parts[1], blue: parts[2], opacity: 1)
        }
        return DockEntry(date: Date(), dock: dock, background: colors.isEmpty ? [.blue, .purple] : colors, darkText: payload?.darkText ?? false)
    }
}

// MARK: - View

struct DockWidgetView: View {
    let entry: DockEntry
    @Environment(\.widgetFamily) private var family

    private var columns: Int { family == .systemSmall ? 2 : 4 }
    private var limit: Int {
        switch family {
        case .systemSmall: return 4
        case .systemMedium: return 8
        default: return 16
        }
    }

    var body: some View {
        Group {
            if let dock = entry.dock, !dock.tiles.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if family != .systemSmall {
                        Text(dock.name).font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(entry.darkText ? Color.black.opacity(0.6) : Color.white.opacity(0.8))
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                        ForEach(dock.tiles.prefix(limit)) { tile in
                            Link(destination: DesktopPayload.openLink(dock: dock.id, tile: tile.id)) {
                                TileIcon(tile: tile)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "dock.rectangle").font(.title2)
                    Text("Open Dawck to set up a dock.").font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.85))
                .widgetURL(DesktopPayload.settingsLink)
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: entry.background, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

private struct TileIcon: View {
    let tile: DesktopPayload.Tile

    var body: some View {
        Group {
            if let name = tile.icon, let image = NSImage(contentsOf: DesktopPayload.folder.appendingPathComponent(name)) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                let parts = tile.tint ?? [0.3, 0.5, 1]
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.sRGB, red: parts.first ?? 0.3, green: parts.count > 1 ? parts[1] : 0.5, blue: parts.count > 2 ? parts[2] : 1, opacity: 1))
                    .overlay(Image(systemName: tile.symbol ?? "app").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white))
                    .padding(3)
            }
        }
        .frame(maxWidth: 52, maxHeight: 52)
        .help(tile.name)
    }
}

// MARK: - Widget

struct DawckDockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DawckDock", intent: SelectDockIntent.self, provider: DockProvider()) { entry in
            DockWidgetView(entry: entry)
        }
        .configurationDisplayName("Dawck Dock")
        .description("One of your Dawck docks, on the desktop.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct DawckWidgetBundle: WidgetBundle {
    var body: some Widget {
        DawckDockWidget()
    }
}
