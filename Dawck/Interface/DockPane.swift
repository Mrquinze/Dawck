import SwiftUI
import AppKit

/// Everything about one dock: a live preview, then its tiles, layout,
/// behaviour and look.
struct DockPane: View {
    let dockID: UUID
    @EnvironmentObject private var docks: DockStore
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var navigation: SettingsNavigation
    @State private var tab: Tab = .tiles
    @State private var selection: UUID?

    enum Tab: String, CaseIterable, Identifiable {
        case tiles = "Tiles", layout = "Layout", behavior = "Behavior", look = "Look"
        var id: String { rawValue }
    }

    private var dock: Dock { docks.dock(dockID) ?? Dock() }

    private func bind<T>(_ path: WritableKeyPath<Dock, T>) -> Binding<T> {
        Binding(get: { dock[keyPath: path] }, set: { value in docks.mutate(dockID) { $0[keyPath: path] = value } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                DockPreview(dock: dock, style: styles.style(for: dock.styleID))
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
                switch tab {
                case .tiles: TilesSection(dockID: dockID, selection: $selection)
                case .layout: layout
                case .behavior: behavior
                case .look: look
                }
            }
            .padding(24)
        }
        .onAppear(perform: consumeNavigation)
        .onChange(of: navigation.focusItem) { _, _ in consumeNavigation() }
        .onChange(of: navigation.adding) { _, _ in consumeNavigation() }
    }

    private func consumeNavigation() {
        if let item = navigation.focusItem {
            tab = .tiles
            selection = item
            navigation.focusItem = nil
        }
        if let kind = navigation.adding {
            tab = .tiles
            let item: DockItem = kind == .website ? .website("") : kind == .action ? .action(.url, payload: "") : DockItem(kind: kind)
            docks.appendItem(item, to: dockID)
            selection = item.id
            navigation.adding = nil
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            SidebarIcon(symbol: dock.replacesSystemDock ? "dock.rectangle" : dock.edge.symbol,
                        color: dock.replacesSystemDock ? Tint.replace : Tint.docks, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: bind(\.name))
                    .textFieldStyle(.plain).font(.system(size: 22, weight: .bold, design: .rounded))
                Text(dock.replacesSystemDock ? "Standing in for the system Dock, on every display." : dock.contentMode.label)
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Show", isOn: bind(\.isEnabled)).toggleStyle(.switch).labelsHidden().help("Show this dock")
            Menu {
                Button("Duplicate") { docks.duplicate(dockID) }
                Button("Show Now") { (NSApp.delegate as? AppDelegate)?.manager?.show(dockID) }
                Divider()
                Button("Delete Dock…", role: .destructive) { confirmDelete() }.disabled(dock.replacesSystemDock)
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func confirmDelete() {
        let alert = NSAlert()
        alert.messageText = "Delete \u{201C}\(dock.name)\u{201D}?"
        alert.informativeText = "Its tiles go with it. A backup is kept in Settings → General."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        BackupManager.shared.backUp(automatic: false)
        docks.remove(dockID)
        navigation.pane = docks.docks.first.map { .dock($0.id) } ?? .appearance
    }

    // MARK: Layout

    private var layout: some View {
        Form {
            Section("Placement") {
                Picker("Edge", selection: bind(\.edge)) {
                    ForEach(DockEdge.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                Toggle("On every display", isOn: bind(\.showsOnAllScreens))
                if !dock.showsOnAllScreens {
                    Picker("Display", selection: bind(\.display)) {
                        ForEach(NSScreen.screens, id: \.self) { screen in Text(screen.localizedName).tag(DisplayIdentity(screen: screen)) }
                        if !NSScreen.screens.contains(where: { DisplayIdentity(screen: $0) == dock.display }) {
                            Text("\(dock.display.name) (disconnected)").tag(dock.display)
                        }
                    }
                }
                LabeledContent("Position along the edge") {
                    ValueSlider(value: bind(\.alignment), range: 0...1, format: { $0 < 0.05 ? "Start" : $0 > 0.95 ? "End" : abs($0 - 0.5) < 0.03 ? "Centre" : "\(Int($0 * 100))%" })
                }
                LabeledContent("Distance from the edge") {
                    ValueSlider(value: bind(\.edgeMargin), range: 0...80, step: 1, format: { "\(Int($0)) pt" })
                }
                Picker("Shape", selection: bind(\.layoutMode)) {
                    ForEach(DockLayoutMode.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
            }
            Section("Tiles") {
                LabeledContent("Size") { ValueSlider(value: bind(\.tileSize), range: 24...128, step: 1, format: { "\(Int($0)) pt" }) }
                Picker("When hovered", selection: bind(\.hoverStyle)) {
                    ForEach(HoverStyle.allCases) { Text($0.label).tag($0) }
                }
                if dock.hoverStyle == .magnify {
                    Toggle("Magnification", isOn: bind(\.magnificationEnabled))
                    if dock.magnificationEnabled {
                        LabeledContent("Magnified size") {
                            ValueSlider(value: bind(\.magnifiedTileSize), range: dock.tileSize...max(dock.tileSize + 1, 220), step: 1, format: { "\(Int($0)) pt" })
                        }
                    }
                }
                Picker("Spacing", selection: bind(\.spacing)) {
                    ForEach(SpacingPreset.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Names under tiles", isOn: bind(\.showsLabels))
            }
            Section("Running apps") {
                Toggle("Show which apps are open", isOn: bind(\.showsRunningIndicators))
                if dock.showsRunningIndicators {
                    Picker("Indicator", selection: bind(\.indicatorStyle)) {
                        ForEach(IndicatorStyle.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                    Toggle("Custom colour", isOn: Binding(get: { dock.indicatorColor != nil },
                                                         set: { on in docks.mutate(dockID) { $0.indicatorColor = on ? CodableColor(white: 1) : nil } }))
                    if dock.indicatorColor != nil {
                        ColorWell(title: "Indicator colour", color: Binding(get: { dock.indicatorColor ?? .white },
                                                                           set: { value in docks.mutate(dockID) { $0.indicatorColor = value } }))
                    }
                }
                Toggle("Fade apps that aren't open", isOn: bind(\.dimsNonRunningApps))
            }
        }
        .formStyle(.grouped).scrollDisabled(true).frame(minHeight: 720)
    }

    // MARK: Behavior

    private var behavior: some View {
        Form {
            Section("Getting out of the way") {
                Picker("When idle", selection: bind(\.collapseMode)) {
                    ForEach(DockCollapseMode.allCases) { Text($0.label).tag($0) }
                }
                if dock.collapseMode.isEnabled {
                    LabeledContent("After") { ValueSlider(value: bind(\.collapseDelay), range: 0...5, step: 0.1, format: { String(format: "%.1f s", $0) }) }
                }
                if dock.collapseMode.collapsesToButton {
                    TextField("Button label (up to 3 characters)", text: Binding(get: { dock.collapseGlyph },
                                                                                 set: { value in docks.mutate(dockID) { $0.collapseGlyph = String(value.prefix(3)) } }))
                }
                Toggle("Hide while an app is full screen", isOn: bind(\.hidesInFullscreen))
                Toggle("Hide when a window covers it", isOn: bind(\.hidesOnWindowOverlap))
                if dock.hidesInFullscreen || dock.hidesOnWindowOverlap || dock.collapseMode == .fadeOut {
                    Toggle("Bring it back at the screen edge", isOn: bind(\.revealsAtEdgeWhenHidden))
                    Picker("Edge sensitivity", selection: bind(\.revealZone)) {
                        ForEach(RevealZone.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Picker("Appears with", selection: bind(\.appearAnimation)) {
                    ForEach(AppearAnimation.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
            }
            Section("Control") {
                LabeledContent("Show / hide shortcut") { HotKeyRecorder(spec: bind(\.hotkey)) }
                Toggle("Locked — change only in Edit mode", isOn: bind(\.isLocked))
                Toggle("Bounce apps while they open", isOn: bind(\.bouncesOnLaunch))
                if !dock.replacesSystemDock {
                    Picker("Sits", selection: bind(\.windowLevel)) {
                        ForEach(DockLevel.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                }
            }
        }
        .formStyle(.grouped).scrollDisabled(true).frame(minHeight: 520)
    }

    // MARK: Look

    private var look: some View {
        Form {
            Section {
                Picker("Look", selection: bind(\.styleID)) {
                    Text("Follow Dawck's look (\(styles.current.name))").tag(UUID?.none)
                    if !styles.saved.isEmpty { Divider() }
                    ForEach(styles.saved) { style in Text(style.name).tag(Optional(style.id)) }
                }
                Button("Open Appearance…") { navigation.pane = .appearance }
            } footer: {
                Text("Every dock wears Dawck's look unless you give it one of your saved looks. Save looks in Appearance.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).scrollDisabled(true).frame(minHeight: 200)
    }
}

// MARK: - Tiles

private struct TilesSection: View {
    let dockID: UUID
    @Binding var selection: UUID?
    @EnvironmentObject private var docks: DockStore

    private var dock: Dock { docks.dock(dockID) ?? Dock() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Shows", selection: Binding(get: { dock.contentMode }, set: { value in docks.mutate(dockID) { $0.contentMode = value } })) {
                    ForEach(DockContentMode.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                Text(dock.contentMode.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if dock.contentMode == .systemDock {
                    Toggle("Include running apps the Dock isn't keeping", isOn: Binding(get: { dock.showsRunningApps },
                                                                                        set: { value in docks.mutate(dockID) { $0.showsRunningApps = value } }))
                    if !dock.hiddenBundleIDs.isEmpty {
                        Button("Show \(dock.hiddenBundleIDs.count) hidden app\(dock.hiddenBundleIDs.count == 1 ? "" : "s") again") {
                            docks.mutate(dockID) { $0.hiddenBundleIDs.removeAll() }
                        }.buttonStyle(.link)
                    }
                }
            }
            .card()

            HStack(alignment: .top, spacing: 14) {
                tileList.frame(width: 290)
                inspector
            }
        }
    }

    private var tileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(dock.contentMode == .systemDock ? "Your extra tiles" : "Tiles").font(.headline)
                Spacer()
                AddTileMenu(dockID: dockID, selection: $selection)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            if dock.items.isEmpty {
                Text(dock.contentMode == .systemDock ? "The Dock's apps appear on their own. Add widgets, websites and links here."
                                                     : "Add apps, websites, links and widgets — or drop apps straight onto the dock.")
                    .font(.callout).foregroundStyle(.secondary).padding(14)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            } else {
                List(selection: $selection) {
                    ForEach(dock.items) { item in
                        TileRow(item: item).tag(item.id)
                    }
                    .onMove { from, to in docks.moveItems(in: dockID, from: from, to: to) }
                    .onDelete { offsets in
                        let ids = offsets.map { dock.items[$0].id }
                        ids.forEach { docks.removeItem($0, from: dockID) }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 320)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.75))
    }

    @ViewBuilder private var inspector: some View {
        if let id = selection, let item = dock.items.first(where: { $0.id == id }) {
            ItemEditor(item: item) { updated in docks.replaceItem(updated, in: dockID) } remove: {
                docks.removeItem(id, from: dockID)
                selection = nil
            }
            .id(id)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "hand.point.left").font(.largeTitle).foregroundStyle(.tertiary)
                Text("Select a tile to edit it.").foregroundStyle(.secondary)
                Text("Right-click a dock for Edit mode, Add and Lock.").font(.caption).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
            .card()
        }
    }
}

private struct TileRow: View {
    let item: DockItem

    var body: some View {
        HStack(spacing: 9) {
            TileThumbnail(item: item).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayName).lineLimit(1)
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.needsApproval { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange).help("Needs approval") }
            if item.isWide { Text("WIDE").font(.system(size: 8, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1).background(.quaternary, in: Capsule()) }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        switch item.kind {
        case .file: return item.isApp ? "App" : item.isDirectory ? "Folder" : "File"
        case .website: return item.websiteHost ?? "Website"
        case .action: return item.actionType.label
        default: return item.kind.label
        }
    }
}

/// A small picture of a tile for lists.
struct TileThumbnail: View {
    let item: DockItem

    var body: some View {
        Group {
            switch item.kind {
            case .file:
                Image(nsImage: IconProvider.shared.icon(forPath: item.path, size: 32)).resizable()
            case .website:
                if let image = TileArt.shared.websiteIcon(host: item.websiteHost ?? "?", favicon: WebsiteIcons.shared.icon(for: item),
                                                          tint: item.resolvedTint, pixels: 64, dark: false, themed: nil) {
                    Image(decorative: image, scale: 2)
                }
            case .action:
                if let image = TileArt.shared.actionIcon(symbol: item.symbolName, tint: item.resolvedTint, pixels: 64, themed: nil) {
                    Image(decorative: image, scale: 2)
                }
            default:
                Image(systemName: item.symbolName).font(.system(size: 13, weight: .semibold))
                    .frame(width: 24, height: 24).background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }
}

/// The Add menu: everything a dock can hold.
struct AddTileMenu: View {
    let dockID: UUID
    @Binding var selection: UUID?
    @EnvironmentObject private var docks: DockStore

    var body: some View {
        Menu {
            Button { chooseFiles() } label: { Label("App or Folder…", systemImage: "folder.badge.plus") }
            Button { add(.website("")) } label: { Label("Website", systemImage: "globe") }
            Menu {
                ForEach(DeepLinkPreset.Category.allCases) { category in
                    Section(category.rawValue) {
                        ForEach(DeepLinkPreset.all.filter { $0.category == category }) { preset in
                            Button { add(preset.item) } label: { Label(preset.name, systemImage: preset.symbol) }
                        }
                    }
                }
                Divider()
                Button("Custom Link, Shortcut or Script") { add(.action(.url, payload: "")) }
            } label: { Label("Deep Link or Action", systemImage: "link") }
            Menu {
                ForEach(DockWidgetKind.Category.allCases) { category in
                    Section(category.rawValue) {
                        ForEach(DockWidgetKind.allCases.filter { $0.category == category }) { kind in
                            Button { add(.widget(kind)) } label: { Label(kind.label, systemImage: kind.symbol) }
                        }
                    }
                }
            } label: { Label("Widget", systemImage: "square.grid.2x2") }
            Divider()
            Button { add(DockItem(kind: .separator)) } label: { Label("Spacer", systemImage: "space") }
            Button { add(DockItem(kind: .tray)) } label: { Label("File Tray", systemImage: "tray") }
            Button { add(DockItem(kind: .group)) } label: { Label("App Group", systemImage: "square.stack.3d.up") }
            Button { add(DockItem(kind: .trash)) } label: { Label("Trash", systemImage: "trash") }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func add(_ item: DockItem) {
        docks.appendItem(item, to: dockID)
        selection = item.id
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let dock = docks.dock(dockID)
        if dock?.contentMode == .systemDock {
            let apps = panel.urls.filter { $0.path.hasSuffix(".app") }.map(\.path)
            if !apps.isEmpty { SystemDockEditor.pin(appPaths: apps) }
            panel.urls.filter { !$0.path.hasSuffix(".app") }.forEach { docks.appendItem(DockItem(path: $0.path), to: dockID) }
        } else {
            docks.insertItems(panel.urls.map { DockItem(path: $0.path) }, at: dock?.items.count ?? 0, in: dockID)
        }
    }
}
