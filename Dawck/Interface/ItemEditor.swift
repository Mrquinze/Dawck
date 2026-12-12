import SwiftUI
import AppKit
import UniformTypeIdentifiers

private struct BrowserChoice: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Edits one tile. Every change is saved as it is made.
struct ItemEditor: View {
    let item: DockItem
    let onChange: (DockItem) -> Void
    let remove: () -> Void

    private func bind<T>(_ path: WritableKeyPath<DockItem, T>) -> Binding<T> {
        Binding(get: { item[keyPath: path] }, set: { value in
            var updated = item
            updated[keyPath: path] = value
            onChange(updated)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                TileThumbnail(item: item).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(item.kind.label).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(role: .destructive, action: remove) { Label("Remove", systemImage: "trash") }.glassButton()
            }
            Divider()
            fields
        }
        .card(padding: 16)
    }

    @ViewBuilder private var fields: some View {
        switch item.kind {
        case .file: FileFields(item: item, onChange: onChange)
        case .website: WebsiteFields(item: item, onChange: onChange)
        case .action: ActionFields(item: item, onChange: onChange)
        case .widget: WidgetFields(item: item, onChange: onChange)
        case .group, .tray: MemberFields(item: item, onChange: onChange)
        case .separator: Text("A gap between tiles.").foregroundStyle(.secondary)
        case .trash: Text("Click to open the Trash, drop files on it to throw them away, right-click to empty it.").foregroundStyle(.secondary)
        }
    }
}

private struct NameField: View {
    let item: DockItem
    let onChange: (DockItem) -> Void

    var body: some View {
        LabeledContent("Name") {
            TextField(item.displayName, text: Binding(get: { item.customName ?? "" }, set: { value in
                var updated = item
                updated.customName = value.isEmpty ? nil : String(value.prefix(200))
                onChange(updated)
            }))
            .textFieldStyle(.roundedBorder)
        }
    }
}

private struct IconField: View {
    let item: DockItem
    let onChange: (DockItem) -> Void

    var body: some View {
        LabeledContent("Icon") {
            HStack {
                Button("Choose Image…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    var updated = item
                    updated.customIconPath = url.path
                    onChange(updated)
                }
                if item.customIconPath != nil {
                    Button("Use Default") {
                        var updated = item
                        updated.customIconPath = nil
                        onChange(updated)
                    }
                }
            }
        }
    }
}

private struct FileFields: View {
    let item: DockItem
    let onChange: (DockItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Location") {
                HStack {
                    Text(item.path.isEmpty ? "None" : (item.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(item.isMissing ? .orange : .secondary)
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        var updated = item
                        updated.path = url.path
                        PathInfoCache.shared.invalidate()
                        onChange(updated)
                    }
                }
            }
            NameField(item: item, onChange: onChange)
            if !item.isApp { IconField(item: item, onChange: onChange) } else {
                Text("App tiles always show the app's own icon, styled by your look.").font(.caption).foregroundStyle(.secondary)
            }
            if item.isDirectory {
                Picker("Opens as", selection: Binding(get: { item.folderOptions.layout }, set: { value in
                    var updated = item
                    updated.folderOptions.layout = value
                    onChange(updated)
                })) { ForEach(FolderLayout.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            }
        }
    }
}

private struct WebsiteFields: View {
    let item: DockItem
    let onChange: (DockItem) -> Void
    @State private var address = ""
    @State private var browsers: [BrowserChoice] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Address") {
                TextField("https://example.com", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commit)
            }
            if !address.isEmpty, DockItem.normalizedWebURL(address) == nil {
                Text("That doesn't look like a web address yet.").font(.caption).foregroundStyle(.orange)
            }
            if item.webURL.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(WebsitePreset.all) { preset in
                            Button(preset.name) {
                                var updated = item
                                updated.webURL = preset.url
                                updated.customName = preset.name
                                address = preset.url
                                onChange(updated)
                            }
                            .buttonStyle(.plain).chip(selected: false)
                        }
                    }
                }
            }
            NameField(item: item, onChange: onChange)
            LabeledContent("Opens in") {
                Picker("", selection: Binding(get: { item.browserBundleID ?? "" }, set: { value in
                    var updated = item
                    updated.browserBundleID = value.isEmpty ? nil : value
                    onChange(updated)
                })) {
                    Text("Default Browser").tag("")
                    ForEach(browsers) { browser in Text(browser.name).tag(browser.id) }
                }
                .labelsHidden()
            }
            LabeledContent("Colour") {
                ColorWell(title: "", color: Binding(get: { item.resolvedTint }, set: { value in
                    var updated = item
                    updated.tint = value
                    onChange(updated)
                }))
            }
            HStack {
                IconField(item: item, onChange: onChange)
                Button("Fetch Icon Again") { WebsiteIcons.shared.refetch(item) }.disabled(item.websiteURL == nil)
            }
            Text("Dawck asks the site for its icon once, and keeps it.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            address = item.webURL
            browsers = ActionRunner.browsers().map { BrowserChoice(id: $0.bundleID, name: $0.name) }
        }
        .onChange(of: address) { _, _ in commit() }
    }

    private func commit() {
        guard address != item.webURL else { return }
        var updated = item
        updated.webURL = String(address.prefix(4096))
        onChange(updated)
    }
}

private struct ActionFields: View {
    let item: DockItem
    let onChange: (DockItem) -> Void
    @State private var shortcuts: [String] = []

    private static let symbols = ["link", "bolt.fill", "star.fill", "music.note", "terminal", "square.2.layers.3d.fill", "paperplane.fill",
                                  "moon.fill", "camera.fill", "doc.text.fill", "folder.fill", "globe", "gamecontroller.fill", "heart.fill",
                                  "message.fill", "phone.fill", "video.fill", "checkmark.circle.fill", "calendar", "wand.and.stars"]

    private func update(_ change: (inout DockItem) -> Void) {
        var updated = item
        change(&updated)
        onChange(updated)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.needsApproval {
                HStack {
                    Label("This came from an imported profile and won't run until you approve it.", systemImage: "exclamationmark.shield.fill")
                        .foregroundStyle(.orange).font(.callout)
                    Spacer()
                    Button("Approve") { update { $0.isTrusted = true } }.glassButton(prominent: true)
                }
            }
            Picker("Kind", selection: Binding(get: { item.actionType }, set: { value in update { $0.actionType = value } })) {
                ForEach(DockActionType.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            switch item.actionType {
            case .url:
                TextField(item.actionType.placeholder, text: Binding(get: { item.actionPayload }, set: { value in update { $0.actionPayload = value } }))
                    .textFieldStyle(.roundedBorder)
            case .shortcut:
                HStack {
                    TextField(item.actionType.placeholder, text: Binding(get: { item.actionPayload }, set: { value in update { $0.actionPayload = value } }))
                        .textFieldStyle(.roundedBorder)
                    Menu("Pick") {
                        ForEach(shortcuts, id: \.self) { name in Button(name) { update { $0.actionPayload = name } } }
                    }
                    .fixedSize()
                    .onAppear { ActionRunner.listShortcuts { shortcuts = $0 } }
                }
            case .shell, .appleScript:
                TextEditor(text: Binding(get: { item.actionPayload }, set: { value in update { $0.actionPayload = value } }))
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            NameField(item: item, onChange: onChange)
            LabeledContent("Symbol") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 4), count: 10), spacing: 4) {
                    ForEach(Self.symbols, id: \.self) { name in
                        Button { update { $0.actionSymbol = name } } label: {
                            Image(systemName: name).frame(width: 24, height: 24)
                                .background(item.symbolName == name ? Color.accentColor.opacity(0.3) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            LabeledContent("Colour") {
                ColorWell(title: "", color: Binding(get: { item.resolvedTint }, set: { value in update { $0.tint = value } }))
            }
            HStack {
                Button("Test") { ActionRunner.run(item) }.disabled(!item.isTrusted)
                Spacer()
            }
        }
    }
}

private struct WidgetFields: View {
    let item: DockItem
    let onChange: (DockItem) -> Void
    @State private var cityQuery = ""
    @State private var searching = false

    private func update(_ change: (inout DockItem) -> Void) {
        var updated = item
        change(&updated)
        onChange(updated)
    }

    private func option<T>(_ path: WritableKeyPath<WidgetOptions, T>) -> Binding<T> {
        Binding(get: { item.widgetOptions[keyPath: path] }, set: { value in update { $0.widgetOptions[keyPath: path] = value } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                WidgetFace(kind: item.widget, snapshot: WidgetSamples.snapshot(for: item.widget), options: item.widgetOptions,
                           size: CGSize(width: item.widgetOptions.wide ? 132 : 60, height: 60), foreground: .primary, accent: .accentColor)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(item.widget.blurb).font(.callout).foregroundStyle(.secondary)
            }
            Picker("Widget", selection: Binding(get: { item.widget }, set: { value in update { $0.widget = value } })) {
                ForEach(DockWidgetKind.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            Picker("Size", selection: option(\.wide)) {
                Text("Square").tag(false)
                Text("Wide").tag(true)
            }.pickerStyle(.segmented)
            specific
        }
    }

    @ViewBuilder private var specific: some View {
        switch item.widget {
        case .clock, .analogClock, .worldClock:
            Toggle("Show seconds", isOn: option(\.showsSeconds))
            if item.widget != .analogClock {
                Picker("Format", selection: option(\.use24Hour)) {
                    Text("System").tag(Bool?.none)
                    Text("12-hour").tag(Optional(false))
                    Text("24-hour").tag(Optional(true))
                }.pickerStyle(.segmented)
            }
            if item.widget == .worldClock {
                Picker("Time zone", selection: option(\.timeZoneID)) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
                }
            }
        case .cpu, .memory, .gpu, .network:
            Picker("Style", selection: option(\.style)) {
                ForEach(WidgetStyle.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
        case .countdown:
            Stepper("Length: \(item.widgetOptions.countdownMinutes) min", value: option(\.countdownMinutes), in: 1...600)
        case .ip:
            Picker("Show", selection: option(\.ipMode)) {
                ForEach(IPDisplayMode.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            if item.widgetOptions.ipMode != .local {
                Label("The public address is fetched from api.ipify.org.", systemImage: "globe").font(.caption).foregroundStyle(.secondary)
            }
        case .weather:
            HStack {
                TextField("City", text: $cityQuery).textFieldStyle(.roundedBorder).onSubmit(search)
                Button(searching ? "Finding…" : "Find", action: search).disabled(cityQuery.isEmpty || searching)
            }
            if !item.widgetOptions.city.isEmpty { Text("Showing \(item.widgetOptions.city)").font(.caption).foregroundStyle(.secondary) }
            Toggle("Fahrenheit", isOn: option(\.fahrenheit))
            Label("Weather comes from open-meteo.com.", systemImage: "globe").font(.caption).foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    private func search() {
        let query = cityQuery
        searching = true
        Task {
            let result = await WidgetHub.geocode(query)
            await MainActor.run {
                searching = false
                guard let result else { return }
                update {
                    $0.widgetOptions.city = result.name
                    $0.widgetOptions.latitude = result.latitude
                    $0.widgetOptions.longitude = result.longitude
                }
            }
        }
    }
}

private struct MemberFields: View {
    let item: DockItem
    let onChange: (DockItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.kind == .group ? "Apps in this group" : "Files on this tray").font(.headline)
            if item.memberPaths.isEmpty {
                Text(item.kind == .group ? "Add apps below, or drop them onto the tile." : "Drop files onto the tile to park them.")
                    .foregroundStyle(.secondary)
            }
            ForEach(item.memberPaths, id: \.self) { path in
                HStack {
                    Image(nsImage: IconProvider.shared.icon(forPath: path, size: 20)).resizable().frame(width: 18, height: 18)
                    Text(FileManager.default.displayName(atPath: path)).lineLimit(1)
                    Spacer()
                    Button {
                        var updated = item
                        updated.memberPaths.removeAll { $0 == path }
                        onChange(updated)
                    } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            if item.kind == .group {
                Button("Add Apps…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    panel.allowedContentTypes = [.application]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    guard panel.runModal() == .OK else { return }
                    var updated = item
                    for url in panel.urls where !updated.memberPaths.contains(url.path) { updated.memberPaths.append(url.path) }
                    onChange(updated)
                }
            }
        }
    }
}
