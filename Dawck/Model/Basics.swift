import Foundation
import CoreGraphics

extension KeyedDecodingContainer {
    /// Decodes a value, falling back when the key is missing *or* holds the
    /// wrong type. Synthesized `Decodable` throws in both cases, which would
    /// throw away a whole dock or style over one unreadable field.
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback()
    }
}

/// Clamps a stored number into the range the renderer is built for. Values
/// arrive from disk and from other people's profiles; a shadow radius of 1e9
/// must not become an enormous offscreen allocation.
func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    value.isFinite ? min(max(value, low), high) : low
}

func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
    value.isFinite ? min(max(value, low), high) : low
}

extension UUID {
    /// A UUID that is always the same for the same text — so a tile mirrored
    /// from the system Dock keeps its identity (and its layer, and its place in
    /// an animation) across every re-read of the Dock's preferences.
    static func stable(_ text: String) -> UUID {
        // Two independent 64-bit FNV-1a passes make the 128 bits.
        var a: UInt64 = 0xcbf29ce484222325
        var b: UInt64 = 0x84222325cbf29ce4
        for byte in text.utf8 {
            a = (a ^ UInt64(byte)) &* 0x100000001b3
            b = (b ^ UInt64(byte)) &* 0x100000001b3 &+ 0x9e3779b97f4a7c15
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8(truncatingIfNeeded: a >> (UInt64(i) * 8))
            bytes[8 + i] = UInt8(truncatingIfNeeded: b >> (UInt64(i) * 8))
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x50   // version 5-style
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 4122 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

extension String {
    /// Strips control characters and caps the length — for text that comes
    /// from another process or another person's file and is then shown.
    func sanitized(max: Int) -> String {
        String(unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(max).map(Character.init))
    }
}

enum DawckInfo {
    static let version = "4.0"
    static let codename = "Eire"
    static var displayVersion: String { "Dawck \(version) \u{201C}\(codename)\u{201D}" }

    /// Dawck's own folder in Application Support. Test and development builds
    /// keep a separate one so their data can never mix with the real thing.
    static var supportFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(SystemSafety.allowsSystemWrites ? "Dawck" : "Dawck-Development", isDirectory: true)
    }

    static func folder(_ name: String) -> URL {
        let url = supportFolder.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

/// The single gate in front of everything Dawck can do outside its own
/// preferences: the real Dock's settings, hiding it, and restarting it.
///
/// A build whose bundle identifier is not the shipping one refuses every such
/// write (and logs what it would have done), so a development or test build
/// can be driven freely on a Mac that is also in daily use. Setting
/// `DAWCK_ALLOW_SYSTEM_WRITES=1` opts back in deliberately.
enum SystemSafety {
    static let productionBundleID = "com.matanlevi.Dawck"

    static var allowsSystemWrites: Bool {
        if ProcessInfo.processInfo.environment["DAWCK_ALLOW_SYSTEM_WRITES"] == "1" { return true }
        return Bundle.main.bundleIdentifier == productionBundleID
    }

    static func permit(_ description: @autoclosure () -> String) -> Bool {
        guard allowsSystemWrites else {
            NSLog("Dawck [safe mode]: skipped system write — \(description())")
            return false
        }
        return true
    }
}
