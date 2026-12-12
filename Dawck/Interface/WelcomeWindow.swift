import SwiftUI
import AppKit

/// The welcome tour on first launch, and "What's New" after an update.
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindowController()
    private static let seenKey = "welcome.seenVersion"

    private var window: NSWindow?
    private var stores: (docks: DockStore, styles: StyleStore)?

    func configure(docks: DockStore, styles: StyleStore) { stores = (docks, styles) }

    var isShowing: Bool { window?.isVisible == true }

    func showIfNeeded() {
        let seen = UserDefaults.standard.string(forKey: Self.seenKey)
        let afterUpdates = UserDefaults.standard.object(forKey: "welcome.showsAfterUpdates") as? Bool ?? true
        if seen == nil || (seen != DawckInfo.version && afterUpdates) { show() }
    }

    func show() {
        UserDefaults.standard.set(DawckInfo.version, forKey: Self.seenKey)
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        guard let stores else { return }
        let view = WelcomeView { [weak self] in self?.window?.close() }
            .environmentObject(stores.docks)
            .environmentObject(stores.styles)
            .environmentObject(DockTakeover.shared)
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 720, height: 560))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.window?.contentViewController = nil
            self?.window = nil
        }
    }
}

private struct Feature: Hashable {
    let symbol: String
    let title: String
    let text: String
}

private struct WelcomeView: View {
    let close: () -> Void
    @EnvironmentObject private var docks: DockStore
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var takeover: DockTakeover

    private let features: [Feature] = [
        Feature(symbol: "dock.arrow.down.rectangle", title: "Replace the Dock", text: "Your Dock's apps in a Dawck dock, on every display — keep, remove and rearrange, and the real Dock follows."),
        Feature(symbol: "paintpalette.fill", title: "Five styles", text: "Liquid Glass, Soft Vibrancy, Material, Classic and Gradient — each in light and dark."),
        Feature(symbol: "globe", title: "Websites & deep links", text: "Sites with their own icons and browser, and a gallery of links into apps and System Settings."),
        Feature(symbol: "square.grid.2x2.fill", title: "Widgets, now wide", text: "22 live widgets in square or wide tiles — and your docks as desktop widgets."),
        Feature(symbol: "rectangle.stack.fill", title: "Many docks", text: "Any number of docks, on any edge of any display, each with its own look."),
        Feature(symbol: "bolt.fill", title: "Lighter than ever", text: "Event-driven and layer-rendered: a dock at rest costs nothing."),
    ]

    var body: some View {
        ZStack {
            Wallpaper(colors: [Color(red: 0.09, green: 0.61, blue: 0.38), Color(red: 1, green: 0.53, blue: 0.24)])
                .ignoresSafeArea()
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84).shadow(radius: 12, y: 6)
                    Text("Dawck 4.0").font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Éire").font(.system(size: 15, weight: .semibold, design: .serif)).italic().foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(features, id: \.self) { feature in
                        HStack(alignment: .top, spacing: 10) {
                            SidebarIcon(symbol: feature.symbol, color: .accentColor, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title).font(.headline)
                                Text(feature.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .card(radius: 14, padding: 12)
                    }
                }
                HStack(spacing: 12) {
                    if !takeover.isEnabled {
                        Button("Replace My Dock") {
                            if docks.replacementDock == nil { docks.docks.insert(DockTakeover.makeReplacementDock(style: styles.current), at: 0) }
                            else if let id = docks.replacementDock?.id { docks.mutate(id) { $0.isEnabled = true } }
                            takeover.enable()
                            close()
                        }
                        .glassButton(prominent: true)
                    }
                    if docks.docks.filter({ !$0.replacesSystemDock }).isEmpty {
                        Button("Add a Starter Dock") {
                            docks.addStarterDock()
                            close()
                        }
                        .glassButton()
                    }
                    Button("Open Settings") {
                        close()
                        SettingsWindowController.shared.show()
                    }
                    .glassButton()
                }
                .controlSize(.large)
            }
            .padding(28)
        }
    }
}
