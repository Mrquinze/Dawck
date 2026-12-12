import SwiftUI
import AppKit

/// Replacing the system Dock with a Dawck dock built from its own apps, on
/// every display — plus the real Dock's own settings.
struct ReplacePane: View {
    @EnvironmentObject private var docks: DockStore
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var takeover: DockTakeover
    @EnvironmentObject private var navigation: SettingsNavigation
    @State private var settings = SystemDockSettings()
    @State private var working = false
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PaneHeader(title: "Replace the Dock", subtitle: "Dawck's dock, with your Dock's apps, on every display.")
                hero
                if !takeover.isEnabled { systemSettings }
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .task {
            guard !loaded else { return }
            loaded = true
            settings = await Task.detached { SystemDockSettings.read() }.value
        }
    }

    private var replacement: Dock? { docks.replacementDock }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            DockPreview(dock: replacement ?? DockTakeover.makeReplacementDock(style: styles.current),
                        style: styles.style(for: replacement?.styleID), height: 150)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(takeover.isEnabled ? "Dawck is your Dock" : "Make Dawck your Dock").font(.title3.weight(.semibold))
                    Text(takeover.isEnabled
                         ? "The system Dock is hidden. Keep, remove and rearrange apps right on Dawck's dock — the real Dock changes with it, so they never drift apart."
                         : "Dawck hides the system Dock and shows its apps, running apps, folders and Trash in a Dawck dock on every display — in your look, with your widgets, websites and links alongside.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(takeover.isEnabled ? "Bring Back the System Dock" : "Replace the Dock") { toggle() }
                    .glassButton(prominent: !takeover.isEnabled)
                    .controlSize(.large)
                    .disabled(working)
            }
            if takeover.isEnabled {
                Toggle("Bring the system Dock back whenever Dawck quits", isOn: $takeover.restoresOnQuit)
                if let replacement {
                    Button("Customize the Dock…") { navigation.pane = .dock(replacement.id) }.buttonStyle(.link)
                }
            }
            Label("If you ever need it back without Dawck: System Settings → Desktop & Dock → turn off \u{201C}Automatically hide and show the Dock\u{201D}.",
                  systemImage: "lifepreserver")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card(radius: 18, padding: 18)
    }

    private func toggle() {
        working = true
        if takeover.isEnabled {
            takeover.disable { working = false }
            docks.docks.filter(\.replacesSystemDock).forEach { dock in docks.mutate(dock.id) { $0.isEnabled = false } }
        } else {
            if let existing = docks.replacementDock {
                docks.mutate(existing.id) { $0.isEnabled = true }
            } else {
                docks.docks.insert(DockTakeover.makeReplacementDock(style: styles.current), at: 0)
            }
            takeover.enable { working = false }
        }
    }

    private var systemSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup("System Dock", footer: "Applying restarts the Dock, which takes a second.") {
                SettingsRow("Size") { ValueSlider(value: $settings.tileSize, range: 16...128, step: 1, format: { "\(Int($0)) pt" }) }
                SettingsToggle("Magnification", isOn: $settings.magnification)
                if settings.magnification {
                    SettingsRow("Magnified size") { ValueSlider(value: $settings.largeSize, range: 16...128, step: 1, format: { "\(Int($0)) pt" }) }
                }
                SettingsRow("Position") {
                    Picker("", selection: $settings.position) {
                        ForEach(SystemDockPosition.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                }
                SettingsRow("Minimise windows using") {
                    Picker("", selection: $settings.minimizeEffect) {
                        ForEach(MinimizeEffect.allCases) { Text($0.label).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                SettingsToggle("Minimise windows into their app's icon", isOn: $settings.minimizeToApp)
                SettingsToggle("Automatically hide and show the Dock", isOn: $settings.autohide)
                if settings.autohide {
                    SettingsRow("Delay") { ValueSlider(value: $settings.autohideDelay, range: 0...2, step: 0.05, format: { String(format: "%.2f s", $0) }) }
                    SettingsRow("Speed") { ValueSlider(value: $settings.autohideSpeed, range: 0...2, step: 0.05, format: { String(format: "%.2f s", $0) }) }
                }
                SettingsToggle("Animate opening apps", isOn: $settings.launchAnimation)
                SettingsToggle("Show indicators for open apps", isOn: $settings.showIndicators)
                SettingsToggle("Show suggested and recent apps", isOn: $settings.showRecents)
                SettingsToggle("Show only open apps", isOn: $settings.openAppsOnly)
                SettingsToggle("Dim hidden apps", isOn: $settings.dimHidden)
                SettingsToggle("Scroll up on an icon to show its windows", isOn: $settings.scrollToOpen)
            }
            HStack {
                Button("Apply to the Dock") {
                    let value = settings
                    DispatchQueue.global(qos: .userInitiated).async { value.write(keepingTakeover: false) }
                }
                .glassButton(prominent: true)
                Button("Make My Dawck Docks Match") { matchDocks() }
                Spacer()
                Button("Restart the Dock") { DispatchQueue.global().async { DockPrefs.restartDock() } }
            }
        }
    }

    /// Copies the Dock's size and magnification to every Dawck dock.
    private func matchDocks() {
        for dock in docks.docks {
            docks.mutate(dock.id) {
                $0.tileSize = settings.tileSize
                $0.magnificationEnabled = settings.magnification
                $0.magnifiedTileSize = max(settings.largeSize, settings.tileSize)
            }
        }
    }
}
