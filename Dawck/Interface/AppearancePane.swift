import SwiftUI
import AppKit

/// The look: five styles, a handful of curated presets, palettes, and the few
/// knobs that matter.
struct AppearancePane: View {
    @EnvironmentObject private var docks: DockStore
    @EnvironmentObject private var styles: StyleStore
    @State private var previewDark: Bool?

    private var style: DockStyle { styles.current }

    private func bind<T>(_ path: WritableKeyPath<DockStyle, T>) -> Binding<T> {
        Binding(get: { styles.current[keyPath: path] }, set: { value in
            var updated = styles.current
            updated[keyPath: path] = value
            updated.sanitize()
            styles.current = updated
        })
    }

    private var sampleDock: Dock {
        if let dock = docks.docks.first(where: { !$0.items.isEmpty || $0.contentMode == .systemDock }) { return dock }
        var dock = Dock(name: "Preview")
        dock.items = [DockItem(path: "/System/Applications/Mail.app"), DockItem(path: "/System/Applications/Music.app"),
                      .website("https://www.apple.com"), .widget(.clock), DockItem(kind: .trash)]
        return dock
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PaneHeader(title: "Appearance", subtitle: "One look for every dock — or save looks and give docks their own.") {
                    Picker("", selection: $previewDark) {
                        Text("Auto").tag(Bool?.none)
                        Image(systemName: "sun.max.fill").tag(Optional(false))
                        Image(systemName: "moon.fill").tag(Optional(true))
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 140).help("Preview in light or dark")
                }
                DockPreview(dock: sampleDock, style: style, height: 180, forcedDark: previewDark)
                materials
                presets
                palette
                tuning
                saved
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Styles

    private var materials: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Style").font(.headline)
            HStack(spacing: 10) {
                ForEach(StyleMaterial.allCases) { material in
                    Button {
                        if let preset = DockStyle.presets.first(where: { $0.material == material }) {
                            // A new style keeps your colours and how strongly they show.
                            var next = preset
                            next.appearance = style.appearance
                            next.colors = style.colors
                            next.angle = style.angle
                            next.tint = max(preset.tint, style.tint)
                            styles.apply(next)
                        }
                    } label: {
                        VStack(spacing: 7) {
                            ZStack {
                                SwatchBackdrop(colors: [.blue, .purple])
                                PlateSwatch(style: DockStyle.presets.first { $0.material == material } ?? style, dark: previewDark, inset: 10)
                                    .frame(height: 30).padding(.horizontal, 8)
                            }
                            .frame(height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(style.material == material ? Color.accentColor : .white.opacity(0.1), lineWidth: style.material == material ? 2.5 : 0.75))
                            Label(material.label, systemImage: material.symbol).font(.caption.weight(.semibold)).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .help(material.blurb)
                }
            }
            Text(style.material.blurb).font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Looks").font(.headline)
                Spacer()
                Picker("", selection: bind(\.appearance)) {
                    ForEach(StyleAppearance.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 10)], spacing: 10) {
                ForEach(DockStyle.presets) { preset in
                    Button { styles.apply(preset) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ZStack {
                                SwatchBackdrop(colors: preset.colors.map(\.color))
                                PlateSwatch(style: preset, dark: previewDark ?? (preset.appearance == .dark ? true : nil), inset: 8)
                                    .frame(height: 28).padding(.horizontal, 10)
                            }
                            .frame(height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(style.id == preset.id ? Color.accentColor : .white.opacity(0.1), lineWidth: style.id == preset.id ? 2.5 : 0.75))
                            Text(preset.name).font(.caption.weight(.medium))
                            + Text(style.id == preset.id && style != preset ? "  · edited" : "").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    // MARK: Colour

    private var palette: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(style.material == .material ? "Seed colour" : style.material == .gradient ? "Palette" : "Tint").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Palette.all) { palette in
                        Button { styles.current = style.applying(palette) } label: {
                            Circle()
                                .fill(AngularGradient(colors: palette.colors.map(\.color) + [palette.colors[0].color], center: .center))
                                .frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1))
                                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: style.colors == palette.colors ? 2.5 : 0).padding(-4))
                        }
                        .buttonStyle(.plain).help(palette.name)
                    }
                }
                .padding(6)
            }
            HStack(spacing: 12) {
                ForEach(style.colors.indices, id: \.self) { index in
                    ColorWell(title: "", color: Binding(get: { styles.current.colors[min(index, styles.current.colors.count - 1)] }, set: { value in
                        var updated = styles.current
                        if index < updated.colors.count { updated.colors[index] = value }
                        styles.current = updated
                    }))
                    .labelsHidden()
                }
                if style.colors.count < 5 {
                    Button { styles.current.colors.append(style.colors.last ?? .white) } label: { Image(systemName: "plus.circle") }.buttonStyle(.borderless)
                }
                if style.colors.count > 1 {
                    Button { styles.current.colors.removeLast() } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
                Spacer()
                if style.material == .gradient {
                    Text("Angle").foregroundStyle(.secondary)
                    ValueSlider(value: bind(\.angle), range: 0...360, step: 1, format: { "\(Int($0))°" }).frame(width: 180)
                }
            }
        }
        .card()
    }

    // MARK: Tuning

    private var tuning: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup("Plate") {
                if style.material == .liquidGlass {
                    SettingsRow("Glass", detail: SystemGlass.hasNativeGlass ? nil : "Apple's Liquid Glass needs macOS 26 — Dawck draws its own here.") {
                        Picker("", selection: bind(\.clearGlass)) {
                            Text("Frosted").tag(false)
                            Text("Clear").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                    }
                }
                SettingsRow("Colour strength") { ValueSlider(value: bind(\.tint), range: 0...1) }
                if style.material != .liquidGlass {
                    SettingsRow("Opacity") { ValueSlider(value: bind(\.opacity), range: 0.25...1) }
                }
                SettingsToggle("Fully rounded ends", isOn: bind(\.capsule))
                if !style.capsule {
                    SettingsRow("Corner radius") { ValueSlider(value: bind(\.cornerRadius), range: 0...40, step: 1, format: { "\(Int($0)) pt" }) }
                }
                SettingsRow("Padding") { ValueSlider(value: bind(\.padding), range: 2...24, step: 1, format: { "\(Int($0)) pt" }) }
            }
            SettingsGroup("Light") {
                SettingsRow("Edge light") { ValueSlider(value: bind(\.border), range: 0...1) }
                SettingsRow("Pointer shine") { ValueSlider(value: bind(\.shine), range: 0...1) }
                SettingsRow("Shadow") { ValueSlider(value: bind(\.shadow), range: 0...1) }
                SettingsRow("Glow") { ValueSlider(value: bind(\.glow), range: 0...1) }
                SettingsToggle("Follow the system's clear/tinted glass setting", isOn: bind(\.followsSystemGlass))
            }
            SettingsGroup("Tiles") {
                SettingsRow("App icons") {
                    Picker("", selection: bind(\.iconStyle)) {
                        ForEach(IconStyle.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
                }
                SettingsRow("Widget backing") {
                    Picker("", selection: bind(\.tileShape)) {
                        ForEach(TileShape.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                }
                if style.tileShape != .none {
                    SettingsRow("Backing strength") { ValueSlider(value: bind(\.tileBacking), range: 0...1) }
                }
            }
        }
    }

    // MARK: Saved looks

    private var saved: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Saved looks").font(.headline)
                Spacer()
                Button("Save Current Look…") { saveCurrent() }.glassButton()
            }
            if styles.saved.isEmpty {
                Text("Save a look to give a dock its own, from the dock's Look tab.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(styles.saved) { look in
                HStack(spacing: 10) {
                    PlateSwatch(style: look, inset: 4).frame(width: 64, height: 22)
                    Text(look.name)
                    Text(look.material.label).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use") { var copy = look; copy.id = styles.current.id; copy.name = look.name; styles.apply(copy) }.buttonStyle(.borderless)
                    Button("Update") { var copy = styles.current; copy.id = look.id; copy.name = look.name; styles.update(copy) }.buttonStyle(.borderless)
                    Button(role: .destructive) { styles.delete(look.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
        }
        .card()
    }

    private func saveCurrent() {
        let alert = NSAlert()
        alert.messageText = "Save This Look"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = style.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        _ = styles.saveCurrent(named: name.isEmpty ? style.name : name)
    }
}

/// A flat two-tone backdrop for small swatches — one gradient, nothing to blur.
struct SwatchBackdrop: View {
    let colors: [Color]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let a = colors.first ?? .blue
        let b = colors.count > 1 ? colors[colors.count - 1] : .purple
        LinearGradient(colors: [a.opacity(scheme == .dark ? 0.8 : 0.65), b.opacity(scheme == .dark ? 0.7 : 0.55)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.94))
    }
}
