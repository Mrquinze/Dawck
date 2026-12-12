import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

/// Where Dawck itself shows up.
enum PresentationMode: String, CaseIterable, Identifiable {
    case dockAndMenuBar, menuBarOnly, dockOnly
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dockAndMenuBar: return "Dock and Menu Bar"
        case .menuBarOnly: return "Menu Bar Only"
        case .dockOnly: return "Dock Only"
        }
    }
    static let key = "presentation.v4"
    static var current: PresentationMode {
        PresentationMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .menuBarOnly
    }
}

struct ProfilesPane: View {
    @EnvironmentObject private var profiles: ProfileStore
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PaneHeader(title: "Profiles", subtitle: "Whole setups — every dock and the look — to switch between in one click.") {
                    HStack {
                        Button("Import…") { importProfile() }.glassButton()
                        Button("Save Current Setup…") { capture() }.glassButton(prominent: true)
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                if profiles.profiles.isEmpty {
                    ContentUnavailableView("No Profiles Yet", systemImage: "person.crop.rectangle.stack",
                                           description: Text("Save your current docks and look as a profile — \u{201C}Desk\u{201D}, \u{201C}Laptop\u{201D}, \u{201C}Presenting\u{201D}."))
                        .frame(minHeight: 240)
                }
                ForEach(profiles.profiles) { profile in
                    HStack(spacing: 12) {
                        PlateSwatch(style: profile.style, inset: 4).frame(width: 72, height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(profile.name).font(.headline)
                                if profiles.activeID == profile.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            }
                            Text("\(profile.docks.count) dock\(profile.docks.count == 1 ? "" : "s") · \(profile.style.name)"
                                 + (profile.untrustedActionCount > 0 ? " · \(profile.untrustedActionCount) actions awaiting approval" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Switch") { profiles.apply(profile) }.glassButton(prominent: true)
                        Menu {
                            Button("Update from Current Setup") { profiles.update(profile) }
                            Button("Export…") { export(profile) }
                            Divider()
                            Button("Delete", role: .destructive) { profiles.delete(profile.id) }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    .card()
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
    }

    private func capture() {
        let alert = NSAlert()
        alert.messageText = "Save Current Setup"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Desk"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        profiles.capture(named: name.isEmpty ? "Profile \(profiles.profiles.count + 1)" : name)
    }

    private func export(_ profile: DockProfile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(profile.name).dawckprofile.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try profiles.export(profile, to: url); message = "Exported \u{201C}\(profile.name)\u{201D}." } catch { message = error.localizedDescription }
    }

    private func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let profile = try profiles.importProfile(from: url)
            message = profile.untrustedActionCount > 0
                ? "Imported \u{201C}\(profile.name)\u{201D}. Its \(profile.untrustedActionCount) actions stay off until you approve each one."
                : "Imported \u{201C}\(profile.name)\u{201D}."
        } catch {
            message = "Couldn't import that file: \(error.localizedDescription)"
        }
    }
}

struct GeneralPane: View {
    @AppStorage(PresentationMode.key) private var presentation = PresentationMode.menuBarOnly.rawValue
    @AppStorage("welcome.showsAfterUpdates") private var welcomeAfterUpdates = true
    @ObservedObject private var backups = BackupManager.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(DawckInfo.displayVersion).font(.title3.weight(.semibold))
                        Text("A dock for the Mac — and a replacement for its own.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("What's New") { WelcomeWindowController.shared.show() }.glassButton()
                }
            }
            Section("Dawck") {
                Picker("Show Dawck in", selection: $presentation) {
                    ForEach(PresentationMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        launchAtLogin = on
                    } catch {
                        message = "macOS didn't allow that: \(error.localizedDescription)"
                    }
                }))
                Toggle("Show what's new after updates", isOn: $welcomeAfterUpdates)
                if let message { Text(message).font(.caption).foregroundStyle(.orange) }
            }
            Section {
                ForEach(backups.backups.prefix(8)) { backup in
                    HStack {
                        Image(systemName: backup.isAutomatic ? "clock.arrow.circlepath" : "externaldrive.fill.badge.checkmark").foregroundStyle(.secondary)
                        Text(backup.date.formatted(date: .abbreviated, time: .shortened))
                        Text(backup.isAutomatic ? "Automatic" : "Manual").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restore") { restore(backup) }.buttonStyle(.borderless)
                        Button(role: .destructive) { backups.delete(backup) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                Button("Back Up Now") { backups.backUp(automatic: false) }
            } header: {
                Text("Backups")
            } footer: {
                Text("Docks, looks and profiles are backed up once a day when something changed. Restoring backs up the current setup first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Privacy") {
                Text("Dawck asks for no permissions up front. It reads window frames (never their contents) for docks that step aside, contacts a website only to fetch the icon of a site you add, and contacts open-meteo.com and api.ipify.org only for the Weather and public IP widgets. Actions from imported profiles stay off until you approve them.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private func restore(_ backup: BackupManager.Info) {
        do { try backups.restore(backup); message = nil } catch { message = error.localizedDescription }
    }
}
