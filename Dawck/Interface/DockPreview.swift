import SwiftUI
import AppKit

/// A live dock, drawn by the real dock engine over a wallpaper — hover it and
/// it magnifies, exactly as it will on the desktop.
struct DockPreview: View {
    let dock: Dock
    let style: DockStyle
    var height: CGFloat = 170
    var forcedDark: Bool?

    var body: some View {
        ZStack {
            Wallpaper(colors: style.colors.map(\.color))
            DockPreviewView(dock: previewDock, style: style, forcedDark: forcedDark)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
        .environment(\.colorScheme, forcedDark.map { $0 ? ColorScheme.dark : ColorScheme.light } ?? colorScheme)
    }

    @Environment(\.colorScheme) private var colorScheme

    /// Previews always lie along the bottom, at a size that fits.
    private var previewDock: Dock {
        var copy = dock
        copy.edge = .bottom
        copy.tileSize = min(dock.tileSize, 52)
        copy.magnifiedTileSize = min(max(dock.magnifiedTileSize, copy.tileSize), 80)
        copy.collapseMode = .never
        copy.layoutMode = .floating
        if copy.contentMode != .systemDock { copy.contentMode = .manual }
        return copy
    }
}

private struct DockPreviewView: NSViewRepresentable {
    let dock: Dock
    let style: DockStyle
    let forcedDark: Bool?

    func makeNSView(context: Context) -> PreviewHost { PreviewHost() }

    func updateNSView(_ view: PreviewHost, context: Context) {
        view.show(dock: dock, style: style, forcedDark: forcedDark)
    }

    final class PreviewHost: NSView {
        private var dockView: DockView?
        private var shown: (dock: Dock, style: DockStyle, dark: Bool?)?

        override var isFlipped: Bool { false }

        func show(dock: Dock, style: DockStyle, forcedDark: Bool?) {
            // SwiftUI asks again on every change anywhere in the pane; only a
            // change to what this preview shows is worth redrawing for.
            if let shown, shown.dock == dock, shown.style == style, shown.dark == forcedDark, dockView != nil { return }
            shown = (dock, style, forcedDark)
            var items = DockContents.visibleItems(dock)
            if items.isEmpty { items = [DockItem(path: "/System/Applications/Mail.app"), .widget(.clock), DockItem(kind: .trash)] }
            let hub = WidgetHub.shared
            let tiles = items.prefix(14).map { item -> TileModel in
                var tile = TileModel(item: item)
                if item.kind == .widget { tile.widget = hub.snapshot(for: item) }
                if let id = item.bundleIdentifier { tile.isRunning = RunningApps.shared.running.contains(id) }
                tile.iconStamp = WebsiteIcons.shared.generation
                return tile
            }
            let model = DockRenderModel(dock: dock, style: style, tiles: Array(tiles), isEditing: false, systemIsDark: true, acceptsEdits: false)
            let metrics = DockView.makeMetrics(model: model, screenLength: nil)
            if let dockView {
                dockView.surface.forcedDark = forcedDark
                dockView.apply(model: model, metrics: metrics)
            } else {
                let view = DockView(model: model, metrics: metrics, backdrop: .withinWindow)
                view.tracksPointerLocally = true
                view.surface.forcedDark = forcedDark
                addSubview(view)
                dockView = view
                view.updateTrackingAreas()
            }
            needsLayout = true
        }

        override func layout() {
            super.layout()
            guard let dockView else { return }
            let size = dockView.metrics.windowSize
            dockView.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: 18 - dockView.metrics.shadowMargin,
                                    width: size.width, height: size.height)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            dockView.flatMap { $0.frame.contains(point) ? $0 : nil }
        }
    }
}
