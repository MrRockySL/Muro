import XCTest
@testable import MuroKit

/// Two playlists, or automations, with one name only come from cloud sync.
/// Every Mac must tell them apart the same way, or the Macs rename each
/// other's for good.
final class DistinctNamesTests: XCTestCase {
    private func names(_ playlists: [Playlist]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: playlists.map { ($0.id, $0.name) })
    }

    func testTheOneWhoseIDSortsFirstKeepsTheNameInAnyOrder() {
        let a = Playlist(id: "a1", name: "Chill")
        let b = Playlist(id: "b1", name: "chill ")
        let one = withDistinctNames([a, b], id: \.id, name: \.name)
        let other = withDistinctNames([b, a], id: \.id, name: \.name)
        XCTAssertEqual(names(one), ["a1": "Chill", "b1": "chill 2"])
        XCTAssertEqual(names(other), names(one))
        // The list keeps its own order.
        XCTAssertEqual(other.map(\.id), ["b1", "a1"])
    }

    func testANumberAlreadyTakenIsSkipped() {
        let list = [
            Playlist(id: "c1", name: "Chill"), Playlist(id: "a1", name: "Chill 2"),
            Playlist(id: "b1", name: "Chill"),
        ]
        XCTAssertEqual(names(withDistinctNames(list, id: \.id, name: \.name)),
                       ["a1": "Chill 2", "b1": "Chill", "c1": "Chill 3"])
    }

    func testNamesThatAllDifferAreLeftAsTheyAre() {
        let list = [Playlist(id: "b1", name: "Night"), Playlist(id: "a1", name: "Morning")]
        XCTAssertEqual(withDistinctNames(list, id: \.id, name: \.name), list)
    }

    func testAutomationsToo() {
        let list = [
            Automation(id: "b1", name: "New Automation", steps: []),
            Automation(id: "a1", name: "New Automation", steps: []),
        ]
        let out = withDistinctNames(list, id: \.id, name: \.name)
        XCTAssertEqual(out.map(\.name), ["New Automation 2", "New Automation"])
    }
}
