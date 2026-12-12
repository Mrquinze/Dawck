import AppKit

/// Fetches and keeps a picture for each website tile — the site's
/// apple-touch-icon where it has one, its favicon otherwise.
///
/// A site is asked once, when its tile first needs an icon; the result is kept
/// in Dawck's Application Support folder and never fetched again unless the
/// user asks. Only the site the user added is contacted.
final class WebsiteIcons {
    static let shared = WebsiteIcons()
    static let didUpdate = Notification.Name("DawckWebsiteIconsDidUpdate")

    /// Bumps whenever an icon arrives, so tiles know to redraw.
    private(set) var generation = 0
    private var memory: [String: NSImage] = [:]
    private var inFlight: Set<String> = []
    private var attempted: Set<String> = []
    private let folder = DawckInfo.folder("Website Icons")

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 20
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["Accept": "text/html,image/*;q=0.9,*/*;q=0.5"]
        return URLSession(configuration: configuration)
    }()

    private init() {}

    private func fileURL(for host: String) -> URL {
        let safe = String(host.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" ? Character($0) : "_" })
        return folder.appendingPathComponent(String(safe.prefix(200)) + ".png")
    }

    /// The icon if Dawck has one; otherwise `nil`, and a fetch is started.
    func icon(for item: DockItem) -> NSImage? {
        guard let host = item.websiteHost, let url = item.websiteURL else { return nil }
        if let cached = memory[host] { return cached }
        let file = fileURL(for: host)
        if let image = NSImage(contentsOf: file) {
            memory[host] = image
            return image
        }
        if !attempted.contains(host) { fetch(host: host, page: url) }
        return nil
    }

    /// Forgets the stored icon and asks the site again.
    func refetch(_ item: DockItem) {
        guard let host = item.websiteHost, let url = item.websiteURL else { return }
        memory[host] = nil
        try? FileManager.default.removeItem(at: fileURL(for: host))
        attempted.remove(host)
        fetch(host: host, page: url)
    }

    private func fetch(host: String, page: URL) {
        guard !inFlight.contains(host) else { return }
        inFlight.insert(host)
        attempted.insert(host)
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let image = await self.bestIcon(page: page)
            await MainActor.run {
                self.inFlight.remove(host)
                guard let image else { return }
                self.memory[host] = image
                self.generation += 1
                if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: self.fileURL(for: host), options: .atomic)
                }
                NotificationCenter.default.post(name: Self.didUpdate, object: host)
            }
        }
    }

    private func bestIcon(page: URL) async -> NSImage? {
        var candidates: [URL] = []
        if let (html, base) = await fetchHTML(page) { candidates += Self.iconLinks(in: html, base: base) }
        if let root = URL(string: "/", relativeTo: page)?.absoluteURL {
            for path in ["apple-touch-icon.png", "apple-touch-icon-precomposed.png", "favicon.ico"] {
                if let url = URL(string: path, relativeTo: root)?.absoluteURL { candidates.append(url) }
            }
        }
        var seen = Set<URL>()
        var fallback: NSImage?
        for url in candidates where seen.insert(url).inserted {
            guard let image = await fetchImage(url) else { continue }
            let side = Self.pixelSide(image)
            if side >= 96 { return image }
            if fallback.map({ Self.pixelSide($0) < side }) ?? true { fallback = image }
        }
        return fallback
    }

    private func fetchHTML(_ url: URL) async -> (String, URL)? {
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let text = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
        return (text, http.url ?? url)
    }

    private func fetchImage(_ url: URL) async -> NSImage? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count > 0, data.count < 2 * 1024 * 1024,
              let image = NSImage(data: data), Self.pixelSide(image) >= 16 else { return nil }
        return image
    }

    private static func pixelSide(_ image: NSImage) -> Int {
        let largest = image.representations.map { max($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
        return largest > 0 ? largest : Int(max(image.size.width, image.size.height))
    }

    /// `<link rel="apple-touch-icon" …>` first, then the largest `rel="icon"`.
    static func iconLinks(in html: String, base: URL) -> [URL] {
        guard let tagPattern = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var found: [(url: URL, score: Int)] = []
        for match in tagPattern.matches(in: html, range: range).prefix(200) {
            guard let tagRange = Range(match.range, in: html) else { continue }
            let tag = String(html[tagRange])
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  let href = attribute("href", in: tag), !href.lowercased().hasSuffix(".svg"),
                  let url = URL(string: href.trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL else { continue }
            var score = rel.contains("apple-touch-icon") ? 1000 : 0
            if let sizes = attribute("sizes", in: tag), let first = sizes.split(separator: "x").first, let side = Int(first) {
                score += side
            }
            found.append((url, score))
        }
        return found.sorted { $0.score > $1.score }.map(\.url)
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for index in 1...3 {
            if let range = Range(match.range(at: index), in: tag) { return String(tag[range]) }
        }
        return nil
    }
}
