import SwiftUI
import AppKit

/// Dawck's settings look: the Mac before Liquid Glass — grouped forms, a
/// vibrant sidebar with System Settings–style coloured icons — with Liquid
/// Glass touches (glass buttons, a lit rim on cards) where the OS has them.
enum Tint {
    static let docks = Color(red: 0.25, green: 0.47, blue: 1)
    static let replace = Color(red: 0.13, green: 0.13, blue: 0.16)
    static let appearance = Color(red: 0.6, green: 0.36, blue: 0.96)
    static let widgets = Color(red: 1, green: 0.55, blue: 0.1)
    static let profiles = Color(red: 0.1, green: 0.72, blue: 0.5)
    static let general = Color(red: 0.55, green: 0.56, blue: 0.6)
}

/// A white glyph on a coloured rounded square, as in System Settings.
struct SidebarIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(LinearGradient(colors: [color.opacity(0.88), color], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
    }
}

extension View {
    /// A card: material with a hairline, and a lit top edge.
    func card(radius: CGFloat = 14, padding: CGFloat = 14) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            )
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
        #else
        if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        #endif
    }

    /// A small capsule chip, glass where the OS has it.
    @ViewBuilder
    func chip(selected: Bool) -> some View {
        let shape = Capsule()
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.padding(.horizontal, 10).padding(.vertical, 5)
                .glassEffect(selected ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: shape)
        } else {
            self.padding(.horizontal, 10).padding(.vertical, 5)
                .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.3)) : AnyShapeStyle(.thinMaterial), in: shape)
        }
        #else
        self.padding(.horizontal, 10).padding(.vertical, 5)
            .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.3)) : AnyShapeStyle(.thinMaterial), in: shape)
        #endif
    }
}

/// A soft wallpaper for previews: colour blooms over a deep gradient, so
/// glass has something to bend. Drawn with plain radial gradients — no blur
/// filters, no offscreen pass — so a page of them costs next to nothing.
struct Wallpaper: View {
    var colors: [Color]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let a = colors.first ?? .blue
        let b = colors.count > 1 ? colors[colors.count - 1] : .purple
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(white: 0.1), Color(white: 0.17)]
                                        : [Color(red: 0.87, green: 0.9, blue: 0.97), Color(red: 0.97, green: 0.94, blue: 0.91)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [a.opacity(dark ? 0.75 : 0.6), a.opacity(0)], center: UnitPoint(x: 0.22, y: 0.35), startRadius: 0, endRadius: 260)
            RadialGradient(colors: [b.opacity(dark ? 0.7 : 0.55), b.opacity(0)], center: UnitPoint(x: 0.8, y: 0.55), startRadius: 0, endRadius: 240)
            RadialGradient(colors: [Color.orange.opacity(dark ? 0.32 : 0.28), Color.orange.opacity(0)], center: UnitPoint(x: 0.55, y: 0.95), startRadius: 0, endRadius: 160)
        }
        .clipped()
    }
}

/// A titled group of settings on a card — the System Settings shape, built
/// from plain stacks so it sizes to its content at any window size.
struct SettingsGroup<Content: View>: View {
    let title: String?
    var footer: String?
    @ViewBuilder var content: () -> Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One row: the label on the left, the control on the right, a hairline below.
struct SettingsRow<Control: View>: View {
    let label: String
    var detail: String?
    @ViewBuilder var control: () -> Control

    init(_ label: String, detail: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.label = label
        self.detail = detail
        self.control = control
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 30)
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}

/// A row with a switch.
struct SettingsToggle: View {
    let label: String
    var detail: String?
    @Binding var isOn: Bool

    init(_ label: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.label = label
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(label, detail: detail) {
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

/// A slider that writes at most ~30 times a second while dragged, then once
/// more on release — every write reaches every dock.
struct ValueSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.01
    var format: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }

    @State private var local: Double = 0
    @State private var dragging = false
    @State private var lastPush: CFTimeInterval = 0

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { dragging ? local : value }, set: { newValue in
                local = newValue
                // Every write reaches every dock on every screen; ~12 a second
                // keeps them live without making the slider itself stutter.
                let now = CACurrentMediaTime()
                if now - lastPush > 0.08 { lastPush = now; value = newValue }
            }), in: range, step: step) { editing in
                if editing { local = value; dragging = true } else { value = local; dragging = false }
            }
            Text(format(dragging ? local : value))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        .frame(maxWidth: 300)
    }
}

/// A colour well that doesn't flood its binding while the colour panel drags.
struct ColorWell: View {
    let title: String
    @Binding var color: CodableColor
    @State private var pending: DispatchWorkItem?

    var body: some View {
        ColorPicker(title, selection: Binding(get: { color.color }, set: { newValue in
            pending?.cancel()
            let work = DispatchWorkItem { color = CodableColor(color: newValue) }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
        }), supportsOpacity: false)
    }
}

/// The header atop a pane: a large title, a line, and room for actions.
struct PaneHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 24, weight: .bold, design: .rounded))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            actions()
        }
    }
}

extension PaneHeader where Actions == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}
