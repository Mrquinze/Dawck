import SwiftUI
import AppKit

/// Every widget, previewed, ready to place — and the desktop widgets.
struct WidgetsPane: View {
    @EnvironmentObject private var docks: DockStore
    @EnvironmentObject private var styles: StyleStore
    @State private var category: DockWidgetKind.Category?
    @State private var wide = false
    @State private var target: UUID?

    private var kinds: [DockWidgetKind] {
        DockWidgetKind.allCases.filter { category == nil || $0.category == category }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PaneHeader(title: "Widgets", subtitle: "Live readouts and controls. They measure only while a dock showing them is on screen.")
                HStack(spacing: 8) {
                    Button("All") { category = nil }.buttonStyle(.plain).chip(selected: category == nil)
                    ForEach(DockWidgetKind.Category.allCases) { item in
                        Button { category = item } label: { Label(item.rawValue, systemImage: item.symbol) }
                            .buttonStyle(.plain).chip(selected: category == item)
                    }
                    Spacer()
                    Picker("", selection: $wide) {
                        Text("Square").tag(false)
                        Text("Wide").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                }
                HStack {
                    Text("Add to").foregroundStyle(.secondary)
                    Picker("", selection: $target) {
                        ForEach(docks.docks) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden().frame(width: 220)
                    Spacer()
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 230 : 160), spacing: 12)], spacing: 12) {
                    ForEach(kinds) { kind in card(kind) }
                }
                desktopWidgets
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .onAppear { if target == nil { target = docks.docks.first?.id } }
    }

    private func card(_ kind: DockWidgetKind) -> some View {
        let look = styles.current.look(dark: true, nativeGlass: false)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
                WidgetFace(kind: kind, snapshot: WidgetSamples.snapshot(for: kind), options: { var o = WidgetOptions(); o.wide = wide; o.style = kind.supportsGraph ? .graph : .compact; return o }(),
                           size: CGSize(width: wide ? 136 : 64, height: 64), foreground: .white, accent: look.accent.color)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .frame(height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 5) {
                Text(kind.label).font(.callout.weight(.semibold))
                if kind.usesInternet { Image(systemName: "globe").font(.caption).foregroundStyle(.secondary).help("Uses the internet") }
                if kind.isInteractive { Image(systemName: "hand.tap").font(.caption).foregroundStyle(.secondary).help("Click it to use it") }
            }
            Text(kind.blurb).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            Button("Add") {
                guard let target else { return }
                docks.appendItem(.widget(kind, wide: wide), to: target)
            }
            .glassButton().disabled(target == nil)
        }
        .card(padding: 10)
    }

    private var desktopWidgets: some View {
        HStack(alignment: .top, spacing: 16) {
            SidebarIcon(symbol: "rectangle.on.rectangle", color: Tint.widgets, size: 44)
            VStack(alignment: .leading, spacing: 6) {
                Text("Your docks on the desktop").font(.title3.weight(.semibold))
                Text("Dawck also comes as a macOS desktop widget. Right-click the desktop, choose Edit Widgets, search for Dawck, and drag the Dock widget out — then pick which dock it shows. Its tiles open apps, websites and links through Dawck.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Desktop widgets need Dawck in the Applications folder and opened once.").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .card(radius: 16, padding: 16)
    }
}
