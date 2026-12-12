import Foundation

/// What Dawck hands its desktop widgets: each dock as a list of tiles with
/// ready-made icons, and the colours of the current look.
///
/// The widget extension runs in a sandbox and cannot read app bundles or
/// Dawck's preferences, so the app writes this file (and the icons next to
/// it) into one folder the extension is allowed to read. Taps come back to
/// Dawck as `dawck://` links, so everything a tile does still runs in Dawck,
/// with Dawck's checks.
struct DesktopPayload: Codable, Equatable {
    struct Tile: Codable, Hashable, Identifiable {
        var id: String
        var name: String
        /// File name of a PNG in the payload folder.
        var icon: String?
        /// SF Symbol for tiles without a picture.
        var symbol: String?
        /// sRGB components, for a symbol's backing.
        var tint: [Double]?
    }

    struct DockInfo: Codable, Hashable, Identifiable {
        var id: String
        var name: String
        var tiles: [Tile]
    }

    var version = 1
    var docks: [DockInfo] = []
    /// Background colours (sRGB components) from the current look.
    var background: [[Double]] = []
    var darkText = false
    var generated = Date()

    static let folderName = "Desktop Widgets"
    static let fileName = "payload.json"
    static let scheme = "dawck"

    /// The real home folder, even from inside the widget's sandbox, where
    /// `NSHomeDirectory()` is the container.
    static var realHome: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    static var folder: URL {
        realHome.appendingPathComponent("Library/Application Support/Dawck/\(folderName)", isDirectory: true)
    }

    static func load() -> DesktopPayload? {
        let url = folder.appendingPathComponent(fileName)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize,
              size > 0, size < 4 * 1024 * 1024, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(DesktopPayload.self, from: data)
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    static func openLink(dock: String, tile: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "dock", value: dock), URLQueryItem(name: "tile", value: tile)]
        return components.url ?? URL(string: "\(scheme)://settings")!
    }

    static var settingsLink: URL { URL(string: "\(scheme)://settings")! }
}
