import XCTest
@testable import MuroKit

final class PlaylistOrderTests: XCTestCase {
    /// The same numbers every run, so a failure can be looked at again.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    private let five = ["a", "b", "c", "d", "e"]

    // MARK: - In order

    func testInOrderGoesRoundAndBack() {
        XCTAssertEqual(PlaylistOrder.next(after: "a", in: five, forward: true) { _ in true }, "b")
        XCTAssertEqual(PlaylistOrder.next(after: "e", in: five, forward: true) { _ in true }, "a")
        XCTAssertEqual(PlaylistOrder.next(after: "a", in: five, forward: false) { _ in true }, "e")
        XCTAssertEqual(PlaylistOrder.next(after: "c", in: five, forward: false) { _ in true }, "b")
    }

    /// A wallpaper that cannot be shown is passed at once, in both
    /// directions, instead of holding the last one for another turn.
    func testInOrderPassesWhatCannotBeShown() {
        let here: Set<String> = ["a", "d"]
        XCTAssertEqual(PlaylistOrder.next(after: "a", in: five, forward: true, canShow: here.contains), "d")
        XCTAssertEqual(PlaylistOrder.next(after: "d", in: five, forward: true, canShow: here.contains), "a")
        XCTAssertEqual(PlaylistOrder.next(after: "a", in: five, forward: false, canShow: here.contains), "d")
    }

    func testInOrderWithNothingElseToShowStays() {
        XCTAssertNil(PlaylistOrder.next(after: "a", in: ["a"], forward: true) { _ in true })
        XCTAssertNil(PlaylistOrder.next(after: "a", in: five, forward: true) { $0 == "a" })
        XCTAssertNil(PlaylistOrder.next(after: nil, in: [], forward: true) { _ in true })
    }

    /// The rule from before: what follows a wallpaper taken out of the
    /// playlist while it was showing is the second one, and the only one
    /// left is shown when there is just one.
    func testInOrderAfterOneNotInTheList() {
        XCTAssertEqual(PlaylistOrder.next(after: "x", in: five, forward: true) { _ in true }, "b")
        XCTAssertEqual(PlaylistOrder.next(after: "x", in: ["a"], forward: true) { _ in true }, "a")
    }

    // MARK: - Shuffled

    /// Every wallpaper once before any comes again, never the same one twice
    /// in a row, over many rounds and many orders.
    func testShufflePlaysEveryOneBeforeAnyComesAgain() {
        for seed in 1...200 {
            var generator = Seeded(state: UInt64(seed))
            var turns = PlaylistOrder.Shuffle(playlistID: "p")
            var shown: [String] = []
            var current: String?
            for _ in 0..<25 {
                let next = turns.next(in: five, current: current, canShow: { _ in true }, using: &generator)
                XCTAssertNotNil(next)
                XCTAssertNotEqual(next, current)
                current = next
                if let next { shown.append(next) }
            }
            for round in 0..<5 {
                XCTAssertEqual(Set(shown[(round * 5)..<(round * 5 + 5)]), Set(five), "seed \(seed) round \(round)")
            }
        }
    }

    /// One shown near the end of a round does not open the next: at least
    /// half the list comes in between, two of five, five of ten.
    func testNothingComesBackTooSoonAcrossRounds() {
        for count in [4, 5, 10, 21] {
            let ids = (0..<count).map { "w\($0)" }
            for seed in 1...100 {
                var generator = Seeded(state: UInt64(seed))
                var turns = PlaylistOrder.Shuffle(playlistID: "p")
                var current: String?
                var lastShown: [String: Int] = [:]
                for step in 0..<(count * 6) {
                    current = turns.next(in: ids, current: current, canShow: { _ in true }, using: &generator)
                    guard let current else { return XCTFail("nothing to show") }
                    if let last = lastShown[current] {
                        XCTAssertGreaterThanOrEqual(step - last - 1, count / 2, "\(count) wallpapers, seed \(seed)")
                    }
                    lastShown[current] = step
                }
            }
        }
    }

    /// The report itself: five in the playlist, three not on this Mac. The
    /// two that are keep changing, at every step, and the other three are in
    /// the round again the moment they are back.
    func testShuffleWithThreeOfFiveGone() {
        var generator = Seeded(state: 7)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        var here: Set<String> = ["a", "b"]
        var current: String? = "a"
        for _ in 0..<10 {
            let next = turns.next(in: five, current: current, canShow: here.contains, using: &generator)
            XCTAssertNotNil(next)
            XCTAssertNotEqual(next, current)
            current = next
        }
        here = Set(five)
        var seen: Set<String> = []
        for _ in 0..<4 {
            current = turns.next(in: five, current: current, canShow: here.contains, using: &generator)
            if let current { seen.insert(current) }
        }
        XCTAssertTrue(seen.isSuperset(of: ["c", "d", "e"]))
    }

    func testShuffleWithTwoTakesTurns() {
        var generator = Seeded(state: 3)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        var current: String? = "a"
        var shown: [String] = []
        for _ in 0..<6 {
            current = turns.next(in: ["a", "b"], current: current, canShow: { _ in true }, using: &generator)
            shown.append(current ?? "-")
        }
        XCTAssertEqual(shown, ["b", "a", "b", "a", "b", "a"])
    }

    func testShuffleWithNothingElseToShowStays() {
        var generator = Seeded(state: 1)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        XCTAssertNil(turns.next(in: ["a"], current: "a", canShow: { _ in true }, using: &generator))
        XCTAssertNil(turns.next(in: five, current: "a", canShow: { $0 == "a" }, using: &generator))
        XCTAssertNil(turns.next(in: five, current: "a", canShow: { _ in false }, using: &generator))
    }

    /// What `peek` says is what the next step shows, across the end of a
    /// round too. A Mac that keeps only what it plays downloads by it.
    func testPeekIsWhatComesNext() {
        var generator = Seeded(state: 11)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        var current: String? = "c"
        for _ in 0..<30 {
            let peeked = turns.peek(in: five, current: current, canShow: { _ in true }, using: &generator)
            let next = turns.next(in: five, current: current, canShow: { _ in true }, using: &generator)
            XCTAssertEqual(peeked, next)
            current = next
        }
    }

    func testPreviousGoesBackAndNextReturns() {
        var generator = Seeded(state: 5)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        let first = turns.next(in: five, current: nil, canShow: { _ in true }, using: &generator)
        let second = turns.next(in: five, current: first, canShow: { _ in true }, using: &generator)
        let third = turns.next(in: five, current: second, canShow: { _ in true }, using: &generator)
        XCTAssertEqual(turns.previous(in: five, current: third, canShow: { _ in true }, using: &generator), second)
        XCTAssertEqual(turns.previous(in: five, current: second, canShow: { _ in true }, using: &generator), first)
        XCTAssertEqual(turns.next(in: five, current: first, canShow: { _ in true }, using: &generator), second)
        XCTAssertEqual(turns.next(in: five, current: second, canShow: { _ in true }, using: &generator), third)
    }

    /// With nothing to go back to, Previous still changes the wallpaper.
    func testPreviousAtTheStartMovesOn() {
        var generator = Seeded(state: 9)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        let next = turns.previous(in: five, current: "a", canShow: { _ in true }, using: &generator)
        XCTAssertNotNil(next)
        XCTAssertNotEqual(next, "a")
    }

    /// One added to the playlist joins the round that is running; one taken
    /// out is never shown again.
    func testEditsToThePlaylistAreFollowed() {
        var generator = Seeded(state: 21)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        var current = turns.next(in: five, current: nil, canShow: { _ in true }, using: &generator)
        let edited = ["a", "b", "c", "d", "f"]
        var seen: Set<String> = []
        for _ in 0..<5 {
            current = turns.next(in: edited, current: current, canShow: { _ in true }, using: &generator)
            if let current { seen.insert(current) }
        }
        XCTAssertTrue(seen.contains("f"))
        XCTAssertFalse(seen.contains("e"))
    }

    /// Kept between launches.
    func testTurnsSurviveBeingSaved() throws {
        var generator = Seeded(state: 33)
        var turns = PlaylistOrder.Shuffle(playlistID: "p")
        var current = turns.next(in: five, current: nil, canShow: { _ in true }, using: &generator)
        current = turns.next(in: five, current: current, canShow: { _ in true }, using: &generator)
        var loaded = try JSONDecoder().decode(
            PlaylistOrder.Shuffle.self, from: JSONEncoder().encode(turns)
        )
        XCTAssertEqual(loaded, turns)
        var rest: Set<String> = []
        for _ in 0..<3 {
            current = loaded.next(in: five, current: current, canShow: { _ in true }, using: &generator)
            if let current { rest.insert(current) }
        }
        XCTAssertEqual(rest.count, 3)
        XCTAssertTrue(rest.isDisjoint(with: turns.history))
    }
}
