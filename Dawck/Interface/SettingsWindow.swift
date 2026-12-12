import SwiftUI
import AppKit

/// What the settings window shows.
enum SettingsPane: Hashable {
    case dock(UUID)
    case replace
    case appearance
    case widgets
    case profiles
    case general
}

/// Navigation shared by the settings window and the things that open it.
final class SettingsNavigation: ObservableObject {
    @Published var pane: SettingsPane? = .appearance
    /// A tile to open in the editor when its dock's pane appears.
    @Published var focusItem: UUID?
    /// A kind of tile to start adding when its dock's pane appears.
    @Published var adding: DockItemKind?
}

/// Owns the settings window. It is built when asked for and released when it
/// closes, so a closed window holds no memory.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    let navigation = SettingsNavigation()
    private var window: NSWindow?
    private var stores: (docks: DockStore, styles: StyleStore, profiles: ProfileStore)?

    private override init() { super.init() }

    func configure(docks: DockStore, styles: StyleStore, profiles: ProfileStore) {
        stores = (docks, styles, profiles)
        if let first = docks.docks.first { navigation.pane = .dock(first.id) }
    }

    var isOpen: Bool { window?.isVisible == true }

    func show(pane: SettingsPane? = nil) {
        if let pane { navigation.pane = pane }
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let stores else { return }
        let root = SettingsRoot()
            .environmentObject(stores.docks)
            .environmentObject(stores.styles)
            .environmentObject(stores.profiles)
            .environmentObject(navigation)
            .environmentObject(DockTakeover.shared)
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "Dawck"
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        // Sized to the screen it opens on, so a 1080p display gets a window
        // that fits with room to spare rather than one sized for a Retina laptop.
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        window.minSize = NSSize(width: 780, height: 540)
        window.setContentSize(NSSize(width: min(1020, max(780, visible.width * 0.62)), height: min(760, max(540, visible.height * 0.8))))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setFrameAutosaveName("DawckSettings")
        if !window.setFrameUsingName("DawckSettings") { window.center() }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func show(dock id: UUID?, item: UUID? = nil, adding kind: DockItemKind? = nil) {
        navigation.focusItem = item
        navigation.adding = kind
        show(pane: id.map(SettingsPane.dock) ?? .replace)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        DispatchQueue.main.async { [weak self] in
            self?.window?.contentViewController = nil
            self?.window = nil
        }
    }
}

struct SettingsRoot: View {
    @EnvironmentObject private var docks: DockStore
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var navigation: SettingsNavigation

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.pane) {
                Section("Docks") {
                    ForEach(docks.docks) { dock in
                        NavigationLink(value: SettingsPane.dock(dock.id)) {
                            HStack(spacing: 9) {
                                SidebarIcon(symbol: dock.replacesSystemDock ? "dock.rectangle" : dock.edge.symbol,
                                            color: dock.replacesSystemDock ? Tint.replace : Tint.docks)
                                Text(dock.name).lineLimit(1)
                                Spacer(minLength: 0)
                                if !dock.isEnabled { Image(systemName: "eye.slash").foregroundStyle(.tertiary).font(.caption) }
                            }
                        }
                    }
                    Button {
                        let dock = docks.addDock()
                        navigation.pane = .dock(dock.id)
                    } label: {
                        Label("New Dock", systemImage: "plus.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Section("Customize") {
                    row(.replace, "Replace the Dock", "dock.arrow.down.rectangle", Tint.replace)
                    row(.appearance, "Appearance", "paintpalette.fill", Tint.appearance)
                    row(.widgets, "Widgets", "square.grid.2x2.fill", Tint.widgets)
                }
                Section("Dawck") {
                    row(.profiles, "Profiles", "person.crop.rectangle.stack.fill", Tint.profiles)
                    row(.general, "General", "gearshape.fill", Tint.general)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 250)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
        }
    }

    private func row(_ pane: SettingsPane, _ title: String, _ symbol: String, _ color: Color) -> some View {
        NavigationLink(value: pane) {
            HStack(spacing: 9) {
                SidebarIcon(symbol: symbol, color: color)
                Text(title)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch navigation.pane {
        case .dock(let id):
            if docks.dock(id) != nil {
                DockPane(dockID: id).id(id)
            } else {
                ContentUnavailableView("No Dock Selected", systemImage: "dock.rectangle", description: Text("Pick a dock on the left, or make a new one."))
            }
        case .replace: ReplacePane()
        case .appearance: AppearancePane()
        case .widgets: WidgetsPane()
        case .profiles: ProfilesPane()
        case .general: GeneralPane()
        case .none: AppearancePane()
        }
    }
}
