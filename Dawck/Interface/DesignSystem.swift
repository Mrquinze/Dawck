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

/// A soft wallpaper for previews: two colour blooms over a deep gradient,
/// so glass has something to bend and vibrancy something to frost.
struct Wallpaper: View {
    var colors: [Color]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let a = colors.first ?? .blue
        let b = colors.count > 1 ? colors[colors.count - 1] : .purple
        ZStack {
            LinearGradient(colors: scheme == .dark ? [Color(white: 0.09), Color(white: 0.16)] : [Color(red: 0.86, green: 0.9, blue: 0.98), Color(red: 0.97, green: 0.93, blue: 0.9)],
                           startPoint: .top, endPoint: .bottom)
            Circle().fill(a.opacity(scheme == .dark ? 0.75 : 0.55)).frame(width: 340, height: 340).blur(radius: 70).offset(x: -180, y: -40)
            Circle().fill(b.opacity(scheme == .dark ? 0.7 : 0.5)).frame(width: 300, height: 300).blur(radius: 70).offset(x: 200, y: 30)
            Circle().fill(Color.orange.opacity(scheme == .dark ? 0.35 : 0.3)).frame(width: 180, height: 180).blur(radius: 60).offset(x: 40, y: 80)
        }
        .drawingGroup()
        .clipped()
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
                let now = CACurrentMediaTime()
                if now - lastPush > 0.033 { lastPush = now; value = newValue }
            }), in: range, step: step) { editing in
                if editing { local = value; dragging = true } else { value = local; dragging = false }
            }
            Text(format(dragging ? local : value))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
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
