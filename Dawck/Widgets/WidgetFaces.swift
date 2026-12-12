import SwiftUI
import AppKit

/// Draws a widget from its snapshot — a pure function of plain values,
/// rendered to a bitmap only when the snapshot changes. Square widgets fill one
/// tile; wide ones take two, with room for more.
struct WidgetFace: View {
    let kind: DockWidgetKind
    let snapshot: WidgetSnapshot
    let options: WidgetOptions
    let size: CGSize
    let foreground: Color
    let accent: Color

    private var side: CGFloat { min(size.width, size.height) }
    private var isWide: Bool { size.width > size.height * 1.4 }

    var toneColor: Color {
        switch snapshot.tone {
        case .normal: return accent
        case .good: return .green
        case .warning: return .orange
        case .critical: return .red
        case .dim: return foreground.opacity(0.45)
        }
    }

    func font(_ scale: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: side * scale, weight: weight, design: .rounded)
    }

    var body: some View {
        Group {
            if isWide { wide } else { square }
        }
        .frame(width: size.width, height: size.height)
        .foregroundStyle(foreground)
    }

    // MARK: Square

    @ViewBuilder private var square: some View {
        switch kind {
        case .clock:
            VStack(spacing: side * 0.02) {
                Text(snapshot.primary).font(font(options.showsSeconds ? 0.21 : 0.29)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                if !snapshot.secondary.isEmpty { Text(snapshot.secondary).font(font(0.13, .medium)).opacity(0.6) }
            }
        case .worldClock:
            VStack(spacing: side * 0.03) {
                Text(snapshot.caption).font(font(0.15, .medium)).opacity(0.65).lineLimit(1).minimumScaleFactor(0.5)
                Text(snapshot.primary).font(font(0.27)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            }
        case .analogClock:
            AnalogClockFace(date: snapshot.date ?? Date(), showsSeconds: options.showsSeconds, foreground: foreground, accent: accent)
                .padding(side * 0.08)
        case .date, .calendar:
            VStack(spacing: 0) {
                Text(snapshot.caption.uppercased()).font(font(0.15, .bold)).foregroundStyle(Color.red)
                Text(snapshot.primary).font(font(0.46)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
        case .cpu, .memory, .gpu, .disk, .battery:
            GaugeFace(snapshot: snapshot, options: options, side: side, color: toneColor, foreground: foreground,
                      supportsGraph: kind.supportsGraph)
        case .network:
            if options.style == .graph, snapshot.history.count > 1 {
                ZStack {
                    Sparkline(values: snapshot.history, color: toneColor).padding(side * 0.12)
                    Text(snapshot.primary).font(font(0.17, .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                }
            } else {
                VStack(spacing: side * 0.05) {
                    ForEach(Array(snapshot.lines.prefix(2).enumerated()), id: \.offset) { _, line in
                        Text(line).font(font(0.16)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    }
                }.padding(.horizontal, side * 0.06)
            }
        case .ip:
            VStack(spacing: side * 0.05) {
                Text(snapshot.caption).font(font(0.13, .bold)).opacity(0.6)
                ForEach(Array(snapshot.lines.prefix(2).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: side * 0.15, weight: .semibold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.4)
                }
            }.padding(.horizontal, side * 0.05)
        case .peripherals:
            PeripheralsFace(lines: snapshot.lines, side: side, font: font)
        case .thermal:
            SymbolFace(symbol: snapshot.symbol ?? "thermometer.medium", text: snapshot.primary, side: side, tint: toneColor)
        case .volume:
            VStack(spacing: side * 0.05) {
                Image(systemName: snapshot.symbol ?? "speaker.wave.2").font(.system(size: side * 0.3))
                Text(snapshot.primary).font(font(0.2)).monospacedDigit()
                GaugeBar(fraction: snapshot.fraction ?? 0, color: toneColor, foreground: foreground)
                    .frame(width: side * 0.6, height: max(3, side * 0.06))
            }
        case .keyboardLayout:
            VStack(spacing: side * 0.02) {
                Text(snapshot.primary).font(font(0.34, .bold)).lineLimit(1).minimumScaleFactor(0.5)
                Text(snapshot.caption).font(font(0.12, .medium)).opacity(0.6).lineLimit(1).minimumScaleFactor(0.5)
            }.padding(.horizontal, side * 0.05)
        case .caffeine:
            SymbolFace(symbol: snapshot.symbol ?? "cup.and.saucer", text: snapshot.caption, side: side,
                       tint: snapshot.tone == .good ? .orange : foreground)
        case .weather:
            VStack(spacing: side * 0.02) {
                Image(systemName: snapshot.symbol ?? "cloud.sun").symbolRenderingMode(.multicolor).font(.system(size: side * 0.3))
                Text(snapshot.primary).font(font(0.24)).monospacedDigit()
                Text(snapshot.caption).font(font(0.11, .medium)).opacity(0.6).lineLimit(1).minimumScaleFactor(0.5)
            }.padding(.horizontal, side * 0.05)
        case .timer:
            VStack(spacing: side * 0.04) {
                Text(snapshot.primary).font(font(0.24)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                Image(systemName: snapshot.symbol ?? "play.fill").font(.system(size: side * 0.18)).opacity(0.65)
            }
        case .countdown:
            RingFace(fraction: snapshot.fraction ?? 0, text: snapshot.primary, symbol: snapshot.symbol, side: side,
                     color: toneColor, foreground: foreground).padding(side * 0.12)
        case .audioOutput:
            SymbolFace(symbol: snapshot.symbol ?? "hifispeaker.fill", text: snapshot.caption, side: side, tint: foreground)
        case .nowPlaying:
            VStack(spacing: side * 0.03) {
                Image(systemName: snapshot.symbol ?? "music.note").font(.system(size: side * 0.28))
                    .foregroundStyle(snapshot.tone == .good ? accent : foreground)
                Text(snapshot.primary.isEmpty ? "Nothing" : snapshot.primary).font(font(0.14)).lineLimit(1).minimumScaleFactor(0.5)
                if !snapshot.secondary.isEmpty {
                    Text(snapshot.secondary).font(font(0.11, .regular)).opacity(0.6).lineLimit(1).minimumScaleFactor(0.5)
                }
            }.padding(.horizontal, side * 0.05)
        }
    }

    // MARK: Wide

    @ViewBuilder private var wide: some View {
        switch kind {
        case .clock, .worldClock:
            HStack(spacing: side * 0.12) {
                VStack(alignment: .leading, spacing: side * 0.02) {
                    Text(kind == .worldClock ? snapshot.caption.uppercased() : todayLabel)
                        .font(font(0.13, .bold)).foregroundStyle(kind == .worldClock ? foreground.opacity(0.6) : Color.red)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(snapshot.primary).font(font(options.showsSeconds ? 0.32 : 0.4)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, side * 0.16)
        case .analogClock:
            HStack(spacing: side * 0.1) {
                AnalogClockFace(date: snapshot.date ?? Date(), showsSeconds: options.showsSeconds, foreground: foreground, accent: accent)
                    .frame(width: side * 0.8, height: side * 0.8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(todayLabel).font(font(0.13, .bold)).foregroundStyle(Color.red)
                    Text((snapshot.date ?? Date()).formatted(date: .omitted, time: .shortened)).font(font(0.22)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, side * 0.1)
        case .date, .calendar:
            HStack(spacing: side * 0.1) {
                VStack(spacing: 0) {
                    Text(snapshot.caption.uppercased()).font(font(0.15, .bold)).foregroundStyle(Color.red)
                    Text(snapshot.primary).font(font(0.46)).monospacedDigit()
                }
                WeekStrip(side: side, foreground: foreground)
            }.padding(.horizontal, side * 0.1)
        case .cpu, .memory, .gpu, .disk, .battery:
            if options.style == .graph, kind.supportsGraph, snapshot.history.count > 1 {
                ZStack(alignment: .topLeading) {
                    Sparkline(values: snapshot.history, color: toneColor)
                        .padding(.horizontal, side * 0.1).padding(.top, side * 0.36).padding(.bottom, side * 0.1)
                    HStack(alignment: .firstTextBaseline, spacing: side * 0.06) {
                        Text(snapshot.caption).font(font(0.14, .bold)).opacity(0.6)
                        Text(snapshot.primary).font(font(0.24)).monospacedDigit()
                    }.padding(.horizontal, side * 0.14).padding(.top, side * 0.08)
                }
            } else {
                HStack(spacing: side * 0.12) {
                    RingFace(fraction: snapshot.fraction ?? 0, text: nil, symbol: snapshot.symbol ?? kind.symbol, side: side * 0.72,
                             color: toneColor, foreground: foreground)
                        .frame(width: side * 0.66, height: side * 0.66)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(snapshot.primary).font(font(0.3)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                        Text(snapshot.caption).font(font(0.13, .medium)).opacity(0.6).lineLimit(1).minimumScaleFactor(0.5)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, side * 0.14)
            }
        case .network:
            ZStack {
                if snapshot.history.count > 1 {
                    Sparkline(values: snapshot.history, color: toneColor).opacity(0.7).padding(side * 0.1)
                }
                HStack(spacing: side * 0.14) {
                    ForEach(Array(snapshot.lines.prefix(2).enumerated()), id: \.offset) { _, line in
                        Text(line).font(font(0.17)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    }
                }.padding(.horizontal, side * 0.1)
            }
        case .weather:
            HStack(spacing: side * 0.1) {
                Image(systemName: snapshot.symbol ?? "cloud.sun").symbolRenderingMode(.multicolor).font(.system(size: side * 0.42))
                VStack(alignment: .leading, spacing: 0) {
                    Text(snapshot.primary).font(font(0.34)).monospacedDigit()
                    Text(snapshot.caption).font(font(0.13, .medium)).opacity(0.6).lineLimit(1).minimumScaleFactor(0.5)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, side * 0.14)
        case .nowPlaying:
            HStack(spacing: side * 0.1) {
                Image(systemName: snapshot.symbol ?? "music.note").font(.system(size: side * 0.34))
                    .foregroundStyle(snapshot.tone == .good ? accent : foreground)
                    .frame(width: side * 0.6, height: side * 0.6)
                    .background(foreground.opacity(0.1), in: RoundedRectangle(cornerRadius: side * 0.14, style: .continuous))
                VStack(alignment: .leading, spacing: side * 0.02) {
                    Text(snapshot.primary.isEmpty ? "Not Playing" : snapshot.primary).font(font(0.16)).lineLimit(1)
                    Text(snapshot.secondary.isEmpty ? "Music or Spotify" : snapshot.secondary).font(font(0.13, .regular)).opacity(0.6).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, side * 0.12)
        case .timer, .countdown:
            HStack(spacing: side * 0.12) {
                RingFace(fraction: kind == .countdown ? (snapshot.fraction ?? 0) : 1, text: nil, symbol: snapshot.symbol ?? "play.fill",
                         side: side * 0.72, color: toneColor, foreground: foreground)
                    .frame(width: side * 0.66, height: side * 0.66)
                Text(snapshot.primary).font(font(0.32)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                Spacer(minLength: 0)
            }.padding(.horizontal, side * 0.14)
        case .volume:
            HStack(spacing: side * 0.1) {
                Image(systemName: snapshot.symbol ?? "speaker.wave.2").font(.system(size: side * 0.3)).frame(width: side * 0.4)
                VStack(alignment: .leading, spacing: side * 0.08) {
                    Text(snapshot.primary).font(font(0.2)).monospacedDigit()
                    GaugeBar(fraction: snapshot.fraction ?? 0, color: toneColor, foreground: foreground).frame(height: max(3, side * 0.07))
                }
            }.padding(.horizontal, side * 0.16)
        default:
            HStack(spacing: side * 0.06) {
                square.frame(width: side, height: side)
                Text(kind.label).font(font(0.13, .semibold)).opacity(0.7).lineLimit(2).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
            }.padding(.trailing, side * 0.08)
        }
    }

    private var todayLabel: String { Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).uppercased() }
}

// MARK: - Pieces

private struct SymbolFace: View {
    let symbol: String
    let text: String
    let side: CGFloat
    let tint: Color

    var body: some View {
        VStack(spacing: side * 0.05) {
            Image(systemName: symbol).font(.system(size: side * 0.34)).foregroundStyle(tint)
            Text(text).font(.system(size: side * 0.13, weight: .semibold, design: .rounded)).opacity(0.75)
                .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, side * 0.05)
        }
    }
}

private struct PeripheralsFace: View {
    let lines: [String]
    let side: CGFloat
    let font: (CGFloat, Font.Weight) -> Font

    var body: some View {
        VStack(spacing: side * 0.05) {
            if lines.isEmpty {
                Image(systemName: "keyboard.badge.ellipsis").font(.system(size: side * 0.36)).opacity(0.5)
            } else {
                ForEach(Array(lines.prefix(3).enumerated()), id: \.offset) { _, line in
                    let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
                    HStack(spacing: side * 0.05) {
                        Image(systemName: parts.first ?? "circle").font(.system(size: side * 0.17))
                        Text(parts.count > 1 ? parts[1] : "").font(font(0.17, .semibold)).monospacedDigit()
                    }
                }
            }
        }
    }
}

private struct GaugeFace: View {
    let snapshot: WidgetSnapshot
    let options: WidgetOptions
    let side: CGFloat
    let color: Color
    let foreground: Color
    let supportsGraph: Bool

    var body: some View {
        if options.style == .graph, supportsGraph, snapshot.history.count > 1 {
            ZStack(alignment: .top) {
                Sparkline(values: snapshot.history, color: color)
                    .padding(.horizontal, side * 0.1).padding(.top, side * 0.3).padding(.bottom, side * 0.12)
                VStack(spacing: 0) {
                    Text(snapshot.caption).font(.system(size: side * 0.13, weight: .bold, design: .rounded)).opacity(0.6)
                    Text(snapshot.primary).font(.system(size: side * 0.2, weight: .semibold, design: .rounded)).monospacedDigit()
                }.padding(.top, side * 0.06)
            }
        } else {
            VStack(spacing: side * 0.04) {
                HStack(spacing: side * 0.03) {
                    if let symbol = snapshot.symbol { Image(systemName: symbol).font(.system(size: side * 0.16)) }
                    Text(snapshot.primary).font(.system(size: side * 0.3, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                GaugeBar(fraction: snapshot.fraction ?? 0, color: color, foreground: foreground)
                    .frame(width: side * 0.62, height: max(3, side * 0.06))
                Text(snapshot.caption).font(.system(size: side * 0.14, weight: .medium)).opacity(0.6)
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, side * 0.04)
            }
        }
    }
}

private struct RingFace: View {
    let fraction: Double
    let text: String?
    let symbol: String?
    let side: CGFloat
    let color: Color
    let foreground: Color

    var body: some View {
        ZStack {
            Circle().stroke(foreground.opacity(0.15), lineWidth: side * 0.08)
            Circle().trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                .stroke(color, style: StrokeStyle(lineWidth: side * 0.08, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if let text {
                    Text(text).font(.system(size: side * 0.2, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                if let symbol {
                    Image(systemName: symbol).font(.system(size: side * (text == nil ? 0.24 : 0.12))).opacity(text == nil ? 0.85 : 0.6)
                }
            }
        }
    }
}

private struct WeekStrip: View {
    let side: CGFloat
    let foreground: Color

    var body: some View {
        let calendar = Calendar.current
        let today = Date()
        let weekday = calendar.component(.weekday, from: today)
        let start = calendar.date(byAdding: .day, value: -((weekday - calendar.firstWeekday + 7) % 7), to: today) ?? today
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        return HStack(spacing: side * 0.03) {
            ForEach(days, id: \.self) { day in
                let isToday = calendar.isDate(day, inSameDayAs: today)
                VStack(spacing: side * 0.02) {
                    Text(day.formatted(.dateTime.weekday(.narrow))).font(.system(size: side * 0.1, weight: .semibold)).opacity(0.5)
                    Text("\(calendar.component(.day, from: day))")
                        .font(.system(size: side * 0.13, weight: isToday ? .bold : .medium, design: .rounded))
                        .foregroundStyle(isToday ? Color.white : foreground)
                        .frame(width: side * 0.2, height: side * 0.2)
                        .background(isToday ? Color.red : Color.clear, in: Circle())
                }
            }
        }
    }
}

struct GaugeBar: View {
    let fraction: Double
    let color: Color
    let foreground: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(foreground.opacity(0.15))
                Capsule().fill(color).frame(width: max(proxy.size.height, proxy.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
    }
}

struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(values.count - 1)
            var line = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: CGFloat(index) * step, y: size.height * (1 - CGFloat(min(max(value, 0), 1))))
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.45), color.opacity(0.02)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

struct AnalogClockFace: View {
    let date: Date
    let showsSeconds: Bool
    let foreground: Color
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                           with: .color(foreground.opacity(0.35)), lineWidth: max(1, side * 0.03))
            for tick in 0..<12 {
                let angle = Double(tick) / 12 * 2 * .pi
                let long = tick % 3 == 0
                var path = Path()
                path.move(to: CGPoint(x: center.x + CGFloat(sin(angle)) * radius * (long ? 0.72 : 0.82),
                                      y: center.y - CGFloat(cos(angle)) * radius * (long ? 0.72 : 0.82)))
                path.addLine(to: CGPoint(x: center.x + CGFloat(sin(angle)) * radius * 0.92, y: center.y - CGFloat(cos(angle)) * radius * 0.92))
                context.stroke(path, with: .color(foreground.opacity(long ? 0.9 : 0.5)),
                               style: StrokeStyle(lineWidth: max(1, side * (long ? 0.035 : 0.02)), lineCap: .round))
            }
            let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let minute = Double(parts.minute ?? 0)
            let hour = Double(parts.hour ?? 0).truncatingRemainder(dividingBy: 12)
            let second = Double(parts.second ?? 0)
            func hand(_ angle: Double, _ length: CGFloat, _ width: CGFloat, _ color: Color) {
                var path = Path()
                path.move(to: center)
                path.addLine(to: CGPoint(x: center.x + CGFloat(sin(angle)) * radius * length, y: center.y - CGFloat(cos(angle)) * radius * length))
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand((hour + minute / 60) / 12 * 2 * .pi, 0.5, max(2, side * 0.06), foreground)
            hand(minute / 60 * 2 * .pi, 0.74, max(1.5, side * 0.045), foreground)
            if showsSeconds { hand(second / 60 * 2 * .pi, 0.82, max(1, side * 0.02), accent) }
            context.fill(Path(ellipseIn: CGRect(x: center.x - side * 0.04, y: center.y - side * 0.04, width: side * 0.08, height: side * 0.08)),
                         with: .color(accent))
        }
    }
}

enum WidgetFaceRenderer {
    @MainActor
    static func image(kind: DockWidgetKind, snapshot: WidgetSnapshot, options: WidgetOptions, size: CGSize,
                      scale: CGFloat, dark: Bool, foreground: Color, accent: Color) -> CGImage? {
        let face = WidgetFace(kind: kind, snapshot: snapshot, options: options, size: size, foreground: foreground, accent: accent)
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: face)
        renderer.scale = scale
        renderer.isOpaque = false
        return renderer.cgImage
    }
}

/// Plausible readings for the gallery, so every widget can be previewed
/// before it is placed — without starting a single sensor.
enum WidgetSamples {
    static func snapshot(for kind: DockWidgetKind) -> WidgetSnapshot {
        var s = WidgetSnapshot()
        let history = [0.22, 0.3, 0.26, 0.4, 0.35, 0.52, 0.44, 0.6, 0.48, 0.38, 0.45, 0.33]
        switch kind {
        case .clock: s.primary = Date().formatted(date: .omitted, time: .shortened); s.secondary = Date().formatted(.dateTime.weekday().day().month())
        case .analogClock: s.date = Date()
        case .worldClock: s.caption = "Dublin"; s.primary = Date().formatted(date: .omitted, time: .shortened)
        case .date, .calendar: s.caption = Date().formatted(.dateTime.weekday(.abbreviated)); s.primary = "\(Calendar.current.component(.day, from: Date()))"
        case .cpu: s.primary = "23%"; s.caption = "CPU"; s.fraction = 0.23; s.history = history
        case .memory: s.primary = "61%"; s.caption = "RAM"; s.fraction = 0.61; s.history = history.map { $0 + 0.2 }
        case .gpu: s.primary = "12%"; s.caption = "GPU"; s.fraction = 0.12; s.history = history.map { $0 * 0.5 }
        case .disk: s.primary = "68%"; s.caption = "SSD"; s.fraction = 0.68
        case .battery: s.primary = "84%"; s.caption = "3:40 left"; s.fraction = 0.84
        case .network: s.lines = ["↓ 2.4 MB/s", "↑ 180 KB/s"]; s.primary = "2.6 MB/s"; s.history = history
        case .ip: s.caption = "LOCAL"; s.lines = ["192.168.1.24"]
        case .peripherals: s.lines = ["keyboard|78%", "computermouse|52%"]
        case .thermal: s.primary = "Cool"; s.symbol = "thermometer.low"; s.tone = .good
        case .timer: s.primary = "04:12"; s.symbol = "pause.fill"
        case .countdown: s.primary = "18:30"; s.fraction = 0.74; s.symbol = "pause.fill"
        case .audioOutput: s.caption = "MacBook Speakers"; s.symbol = "hifispeaker.fill"
        case .nowPlaying: s.primary = "Clair de Lune"; s.secondary = "Debussy"; s.symbol = "waveform"; s.tone = .good
        case .volume: s.primary = "60%"; s.fraction = 0.6; s.symbol = "speaker.wave.2.fill"
        case .keyboardLayout: s.primary = "EN"; s.caption = "ABC"
        case .caffeine: s.symbol = "cup.and.saucer.fill"; s.caption = "AWAKE"; s.tone = .good
        case .weather: s.primary = "14°"; s.symbol = "cloud.sun.fill"; s.caption = "Dublin"
        }
        return s
    }
}
