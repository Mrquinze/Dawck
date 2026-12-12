import XCTest
@testable import Dawck

final class LayoutTests: XCTestCase {
    private func input(pointer: CGFloat?, widths: [CGFloat] = [48, 48, 48, 48, 48]) -> DockLayout.Input {
        DockLayout.Input(widths: widths, magnifies: widths.map { _ in true }, base: 48, maxSize: 80, gap: 8,
                         padding: 10, pointer: pointer, strength: pointer == nil ? 0 : 1)
    }

    func testRestingRowIsEvenlySpaced() {
        let tiles = DockLayout.compute(input(pointer: nil))
        XCTAssertEqual(tiles.count, 5)
        XCTAssertEqual(tiles[1].center - tiles[0].center, 56, accuracy: 0.001)
        XCTAssertTrue(tiles.allSatisfy { $0.scale == 1 })
    }

    func testTileUnderPointerGrowsMost() {
        let rest = DockLayout.restCenters(input(pointer: nil))
        let tiles = DockLayout.compute(input(pointer: rest[2]))
        XCTAssertEqual(tiles[2].scale, 80.0 / 48.0, accuracy: 0.01)
        XCTAssertLessThan(tiles[1].scale, tiles[2].scale)
        XCTAssertEqual(tiles[2].center, rest[2], accuracy: 0.5, "The tile under the pointer stays under it")
    }

    func testWideTilesAreHitAcrossTheirWidth() {
        let tiles = DockLayout.compute(input(pointer: nil, widths: [48, 104, 48]))
        XCTAssertEqual(DockLayout.hitIndex(at: tiles[1].center + 45, tiles: tiles), 1)
    }
}

final class ModelTests: XCTestCase {
    func testThreePointZeroDockStillLoads() throws {
        let json = """
        [{"id":"7E57D0C4-0000-4000-8000-000000000001","name":"Old","edge":"left","contentMode":"liveDock",
          "items":[{"kind":"file","path":"/Applications/Safari.app"},{"kind":"hologram"}],
          "themeOverrideID":"7E57D0C4-0000-4000-8000-000000000002","tileSize":9999}]
        """
        let docks = try JSONDecoder().decode([Dock].self, from: Data(json.utf8))
        XCTAssertEqual(docks.first?.edge, .left)
        XCTAssertEqual(docks.first?.contentMode, .systemDock)
        XCTAssertEqual(docks.first?.items.last?.kind, .separator, "Unknown tile kinds become spacers")
        XCTAssertNotNil(docks.first?.styleID)
        XCTAssertEqual(docks.first?.tileSize, 160, "Absurd sizes are clamped")
    }

    func testImportedProfilesArriveSafe() {
        var dock = Dock(name: "Shared")
        dock.replacesSystemDock = true
        dock.items = [.action(.shell, payload: "echo hi")]
        var profile = DockProfile(name: "  ", docks: [dock], style: .standard)
        profile.sanitizeAsImport()
        XCTAssertEqual(profile.name, "Imported Profile")
        XCTAssertFalse(profile.docks[0].replacesSystemDock)
        XCTAssertTrue(profile.docks[0].items[0].needsApproval)
    }

    func testWebsiteAddressesAreNormalised() {
        XCTAssertEqual(DockItem.normalizedWebURL("github.com")?.absoluteString, "https://github.com")
        XCTAssertNil(DockItem.normalizedWebURL("javascript:alert(1)"))
        XCTAssertEqual(DockItem.website("https://www.apple.com").displayName, "Apple")
    }

    func testStableIDsAreStable() {
        XCTAssertEqual(UUID.stable("sys.app./Applications/Mail.app"), UUID.stable("sys.app./Applications/Mail.app"))
        XCTAssertNotEqual(UUID.stable("a"), UUID.stable("b"))
    }

    func testEveryPresetResolvesInBothAppearances() {
        for preset in DockStyle.presets {
            for dark in [false, true] {
                let look = preset.look(dark: dark, nativeGlass: false)
                XCTAssertGreaterThanOrEqual(look.fillOpacity, 0, preset.name)
                XCTAssertEqual(look.dark, dark)
            }
        }
    }
}
