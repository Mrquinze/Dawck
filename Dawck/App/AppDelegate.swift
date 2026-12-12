import AppKit
import SwiftUI
import Combine

@main
enum DawckMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let docks = DockStore()
    let styles = StyleStore()
    lazy var profiles = ProfileStore(docks: docks, styles: styles)
    private(set) var manager: DockManager?
    private var bridge: DesktopWidgetBridge?
    private var statusItem: NSStatusItem?
    private var defaultsObserver: NSObjectProtocol?
    private var lastPresentation: PresentationMode?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Desktop widgets talk to Dawck through dawck:// links.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        NSApp.mainMenu = Self.makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !DawckInfo.isRunningTests else { return }
        SettingsWindowController.shared.configure(docks: docks, styles: styles, profiles: profiles)
        WelcomeWindowController.shared.configure(docks: docks, styles: styles)
        BackupManager.shared.configure(docks: docks, styles: styles, profiles: profiles)

        // A replacement dock must exist whenever Dawck is replacing the Dock.
        if DockTakeover.shared.isEnabled {
            if let dock = docks.replacementDock {
                if !dock.isEnabled { docks.mutate(dock.id) { $0.isEnabled = true } }
            } else {
                docks.docks.insert(DockTakeover.makeReplacementDock(style: styles.current), at: 0)
            }
            DockTakeover.shared.resumeIfNeeded()
        }

        manager = DockManager(docks: docks, styles: styles) { id in
            SettingsWindowController.shared.show(dock: id)
        }
        bridge = DesktopWidgetBridge(docks: docks, styles: styles)
        applyPresentation()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.applyPresentation()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { BackupManager.shared.backUp(automatic: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            WelcomeWindowController.shared.showIfNeeded()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !SettingsWindowController.shared.isOpen { SettingsWindowController.shared.show() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        docks.flush()
        styles.flush()
        DockTakeover.shared.handleTermination()
    }

    // MARK: Links

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let components = URLComponents(string: text), components.scheme == DesktopPayload.scheme else { return }
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } })
        switch components.host {
        case "open":
            guard let dockID = query["dock"].flatMap(UUID.init(uuidString:)), let tileID = query["tile"].flatMap(UUID.init(uuidString:)),
                  let dock = docks.dock(dockID),
                  let item = DockContents.visibleItems(dock).first(where: { $0.id == tileID }) else { return }
            open(item)
        default:
            SettingsWindowController.shared.show()
        }
    }

    /// Opens a tile from outside a dock (a desktop widget, the menu bar).
    func open(_ item: DockItem) {
        switch item.kind {
        case .file:
            if item.isApp {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: item.url, configuration: configuration)
            } else {
                NSWorkspace.shared.open(item.url)
            }
        case .website, .action:
            // Untrusted actions refuse to run here; they are approved on a dock.
            ActionRunner.run(item)
        default:
            break
        }
    }

    // MARK: Presentation

    private func applyPresentation() {
        let mode = PresentationMode.current
        guard mode != lastPresentation else { return }
        lastPresentation = mode
        let wantsMenuBar = mode != .dockOnly
        let policy: NSApplication.ActivationPolicy = mode == .menuBarOnly ? .accessory : .regular
        if NSApp.activationPolicy() != policy {
            DispatchQueue.main.async { NSApp.setActivationPolicy(policy) }
        }
        if wantsMenuBar, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Dawck")
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
        } else if !wantsMenuBar, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// Built fresh each time it opens, so it is always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.add("Dawck Settings…", symbol: "gearshape", key: ",") { SettingsWindowController.shared.show() }
        menu.addItem(.separator())
        let takeover = DockTakeover.shared
        menu.add(takeover.isEnabled ? "Bring Back the System Dock" : "Replace the Dock", symbol: "dock.rectangle") { [weak self] in
            guard let self else { return }
            if takeover.isEnabled {
                takeover.disable()
                self.docks.docks.filter(\.replacesSystemDock).forEach { dock in self.docks.mutate(dock.id) { $0.isEnabled = false } }
            } else {
                if let dock = self.docks.replacementDock {
                    self.docks.mutate(dock.id) { $0.isEnabled = true }
                } else {
                    self.docks.docks.insert(DockTakeover.makeReplacementDock(style: self.styles.current), at: 0)
                }
                takeover.enable()
            }
        }
        if !docks.docks.isEmpty {
            menu.addItem(.separator())
            menu.addHeader("Docks")
            for dock in docks.docks {
                let sub = menu.addSubmenu(dock.name, symbol: dock.replacesSystemDock ? "dock.rectangle" : dock.edge.symbol)
                sub.add(dock.isEnabled ? "Turn Off" : "Turn On") { [weak self] in self?.docks.mutate(dock.id) { $0.isEnabled.toggle() } }
                sub.add("Show Now") { [weak self] in self?.manager?.show(dock.id) }
                sub.add("Settings…") { SettingsWindowController.shared.show(dock: dock.id) }
                let runnable = dock.items.filter { [.file, .website, .action].contains($0.kind) }
                if !runnable.isEmpty {
                    sub.addItem(.separator())
                    for item in runnable.prefix(30) { sub.add(item.displayName) { [weak self] in self?.open(item) } }
                }
            }
        }
        if !profiles.profiles.isEmpty {
            menu.addItem(.separator())
            let sub = menu.addSubmenu("Profiles", symbol: "person.crop.rectangle.stack")
            for profile in profiles.profiles {
                sub.add(profile.name, state: profiles.activeID == profile.id ? .on : .off) { [weak self] in self?.profiles.apply(profile) }
            }
        }
        menu.addItem(.separator())
        menu.add("What's New in \(DawckInfo.version)", symbol: "sparkles") { WelcomeWindowController.shared.show() }
        menu.add("Quit Dawck", key: "q") { NSApp.terminate(nil) }
    }

    // MARK: Main menu

    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu(title: "Dawck")
        app.addItem(withTitle: "About Dawck", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.add("Settings…", key: ",") { SettingsWindowController.shared.show() }
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Dawck", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Dawck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        NSApp.windowsMenu = window
        return main
    }
}
