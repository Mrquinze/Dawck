import AppKit
import Combine
import WidgetKit

/// Keeps the desktop widgets' copy of the docks current: a small JSON file and
/// one icon per tile, in the folder the widget extension may read. Written a
/// moment after the docks or the look settle, and only when something changed.
final class DesktopWidgetBridge {
    private let docks: DockStore
    private let styles: StyleStore
    private var cancellables: Set<AnyCancellable> = []
    private var work: DispatchWorkItem?
    private var lastWritten: DesktopPayload?

    init(docks: DockStore, styles: StyleStore) {
        self.docks = docks
        self.styles = styles
        docks.$docks.sink { [weak self] _ in self?.schedule() }.store(in: &cancellables)
        styles.$current.sink { [weak self] _ in self?.schedule() }.store(in: &cancellables)
        SystemDockReader.shared.$pinned.sink { [weak self] _ in self?.schedule() }.store(in: &cancellables)
    }

    private func schedule() {
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.write() }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    private func write() {
        guard SystemSafety.allowsSystemWrites || ProcessInfo.processInfo.environment["DAWCK_WIDGETS"] == "1" else { return }
        let folder = DesktopPayload.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var payload = DesktopPayload()
        let style = styles.current
        let look = style.look(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, nativeGlass: false)
        payload.background = (style.material == .gradient ? style.colors : [look.container, look.container.mixed(with: style.seed, 0.25)])
            .map { [$0.red, $0.green, $0.blue] }
        payload.darkText = style.material == .gradient ? look.foreground.luminance < 0.5 : look.onContainer.luminance < 0.5
        var keep = Set<String>()
        for dock in docks.docks {
            let tiles = DockContents.visibleItems(dock).filter { [.file, .website, .action].contains($0.kind) }.prefix(16)
            var info = DesktopPayload.DockInfo(id: dock.id.uuidString, name: dock.name, tiles: [])
            for item in tiles {
                let name = item.kind == .website ? "\(item.id.uuidString)-\(WebsiteIcons.shared.generation).png" : "\(item.id.uuidString).png"
                if let image = icon(for: item) {
                    keep.insert(name)
                    let url = folder.appendingPathComponent(name)
                    if !FileManager.default.fileExists(atPath: url.path) { try? image.write(to: url, options: .atomic) }
                }
                let tint = item.resolvedTint
                info.tiles.append(DesktopPayload.Tile(id: item.id.uuidString, name: item.displayName,
                                                      icon: keep.contains(name) ? name : nil, symbol: item.symbolName,
                                                      tint: [tint.red, tint.green, tint.blue]))
            }
            payload.docks.append(info)
        }
        var comparable = payload
        comparable.generated = lastWritten?.generated ?? payload.generated
        guard comparable != lastWritten, let data = payload.encoded() else { return }
        try? data.write(to: folder.appendingPathComponent(DesktopPayload.fileName), options: .atomic)
        lastWritten = payload
        // Drop icons no tile uses any more.
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where file.hasSuffix(".png") && !keep.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func icon(for item: DockItem) -> Data? {
        let art = TileArt.shared
        let image: CGImage?
        switch item.kind {
        case .file: image = art.fileIcon(path: item.path, customIconPath: item.customIconPath, pixels: 128, treatment: .original)
        case .website: image = art.websiteIcon(host: item.websiteHost ?? item.displayName, favicon: WebsiteIcons.shared.icon(for: item),
                                               tint: item.resolvedTint, pixels: 128, dark: false, themed: nil)
        case .action: image = art.actionIcon(symbol: item.symbolName, tint: item.resolvedTint, pixels: 128, themed: nil)
        default: image = nil
        }
        guard let image else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
