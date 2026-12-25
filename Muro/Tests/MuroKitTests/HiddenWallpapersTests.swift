import XCTest
@testable import MuroKit

/// Hide on a card: out of Explore and Home, and always a way back.
final class HiddenWallpapersTests: XCTestCase {
    private let catalog = ["rain", "neon", "forest"]

    private func shown(_ ids: [String], hidden: Set<String>) -> [String] {
        ids.filter { !HiddenWallpapers.isHidden($0, in: hidden) }
    }

    func testOnlyTheHiddenOneGoesAndTheOrderStays() {
        XCTAssertEqual(shown(catalog, hidden: []), catalog)
        XCTAssertEqual(shown(catalog, hidden: [HiddenWallpapers.id(for: "neon")]), ["rain", "forest"])
    }

    func testShownAgainItIsBackInItsPlace() {
        var hidden: Set<String> = [HiddenWallpapers.id(for: "neon")]
        hidden.remove(HiddenWallpapers.id(for: "neon"))
        XCTAssertEqual(shown(catalog, hidden: hidden), catalog)
    }

    func testADayAndNightPairIsHiddenAsOneCard() {
        let day = HostedDayNight.id(pair: "harbour", part: .day)
        let night = HostedDayNight.id(pair: "harbour", part: .night)
        XCTAssertEqual(HiddenWallpapers.id(for: day), HiddenWallpapers.id(for: night))
        let hidden: Set<String> = [HiddenWallpapers.id(for: night)]
        XCTAssertEqual(shown([day, night, "rain"], hidden: hidden), ["rain"])
    }

    func testAWallpaperWithColoursIsHiddenAsOneCard() {
        let red = HostedColors.id(family: "neon", key: "red")
        let blue = HostedColors.id(family: "neon", key: "blue")
        XCTAssertEqual(HiddenWallpapers.id(for: red), "neon")
        let hidden: Set<String> = [HiddenWallpapers.id(for: "neon")]
        XCTAssertEqual(shown(["neon", red, blue, "rain"], hidden: hidden), ["rain"])
    }

    /// One that left the catalog is only an id with no card. It takes nothing
    /// else away, and it is still hidden if the catalog brings it back.
    func testOneThatLeftTheCatalogStaysHiddenIfItReturns() {
        let hidden: Set<String> = [HiddenWallpapers.id(for: "neon")]
        let without = ["rain", "forest"]
        XCTAssertEqual(shown(without, hidden: hidden), without)
        XCTAssertFalse(without.contains { HiddenWallpapers.isHidden($0, in: hidden) })
        XCTAssertEqual(shown(catalog, hidden: hidden), without)
    }

    func testANewWallpaperIsShown() {
        XCTAssertEqual(shown(["new"] + catalog, hidden: ["neon"]), ["new", "rain", "forest"])
    }
}
