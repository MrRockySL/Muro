import XCTest
@testable import MuroKit

/// Most Loved: hearts from everyone, counted on Muro's server, with this
/// Muro's own heart always shown as it is now.
final class MostLovedTests: XCTestCase {
    private let a = "3503ab15-ecf9-4ad6-b749-3e915f47cde5"
    private let b = "c77876e5-5ce5-4b43-8240-49a726dce121"
    private let c = "a117033d-2cdf-4462-8154-351decce4b6e"
    private let d = "0e9bfb00-1111-4222-8333-444455556666"

    private func list(_ all: [String: Int], updated: Int = 1000) -> MostLoved.List {
        MostLoved.List(updated: updated, all: all)
    }

    // MARK: - The list

    func testTheListReadsWhatItKnowsAndIgnoresTheRest() throws {
        let text = #"{"v":1,"updated":1796784608,"rank":"month","all":{"x":3},"later":true}"#
        let read = try JSONDecoder().decode(MostLoved.List.self, from: Data(text.utf8))
        XCTAssertEqual(read.updated, 1796784608)
        XCTAssertEqual(read.rank, .all, "a rank this Muro does not know ranks by every heart")
        XCTAssertEqual(read.all, ["x": 3])
        let empty = try JSONDecoder().decode(MostLoved.List.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, MostLoved.List())
    }

    func testAWeeklyListRanksByTheWeek() throws {
        let text = #"{"updated":5,"rank":"week","all":{"x":9,"y":2},"week":{"y":4}}"#
        let read = try JSONDecoder().decode(MostLoved.List.self, from: Data(text.utf8))
        XCTAssertEqual(read.ranking, ["y": 4])
        XCTAssertEqual(read.all["x"], 9, "the numbers stay the all-time ones")
    }

    func testTheListSitsBesideTheCatalog() {
        let catalog = URL(string: "https://cdn.murowallpaper.com/catalog.json")!
        XCTAssertEqual(MostLoved.listURL(catalogURL: catalog).absoluteString, "https://cdn.murowallpaper.com/likes.json")
    }

    func testOnlyMurosOwnKindsOfIdCount() {
        XCTAssertTrue(MostLoved.isCountable(a))
        XCTAssertTrue(MostLoved.isCountable("static-\(a)"))
        XCTAssertTrue(MostLoved.isCountable("color-red-\(a)"))
        XCTAssertTrue(MostLoved.isCountable("interactive-muro-eclipse"))
        XCTAssertFalse(MostLoved.isCountable("apple-aerial-1234"))
        XCTAssertFalse(MostLoved.isCountable(a.uppercased()))
        XCTAssertFalse(MostLoved.isCountable("../\(a)"))
        XCTAssertFalse(MostLoved.isCountable(""))
        XCTAssertTrue(MostLoved.isID(MostLoved.newID()))
        XCTAssertFalse(MostLoved.isID("static-\(a)"))
    }

    /// A pair is one card with one heart, so everyone's hearts on it are
    /// under one id, whichever of the two they were given on.
    func testADayAndNightPairCountsOnceUnderItsDayOne() {
        let day = HostedDayNight.id(pair: a, part: .day)
        let night = HostedDayNight.id(pair: a, part: .night)
        XCTAssertTrue(MostLoved.isCountable(day))
        XCTAssertFalse(MostLoved.isCountable(night), "the server refuses it, and everything sent with it")
        XCTAssertTrue(MostLoved.isCountable(HostedDayNight.heartID(for: night)))
        XCTAssertFalse(MostLoved.isCountable("daynight-\(a)"))
        XCTAssertFalse(MostLoved.isCountable("daynight-day-"))
        XCTAssertFalse(MostLoved.isCountable("daynight-day-../\(a)"))
    }

    /// Whatever pair Muro can show, its heart counts: the two rules must not
    /// drift apart, or a pair's hearts would stay on one Mac again.
    func testEveryPairMuroCanShowCounts() {
        for pair in [a, "x", "tokyo-skyline", "0abf7a1a-200c-44f3-94af-409b7150dbcd", String(repeating: "x", count: 64),
                     "-x", "x-", "X", "a_b", "a b", "é", "", String(repeating: "x", count: 65)] {
            XCTAssertEqual(
                MostLoved.isCountable(HostedDayNight.id(pair: pair, part: .day)),
                HostedDayNight.isSafePairID(pair), pair
            )
        }
    }

    // MARK: - Order

    func testMostHeartsFirstAndEqualOnesKeepTheirOrder() {
        let items = [a, b, c, d]
        let sorted = MostLoved.sorted(items, by: [b: 5, c: 5, d: 9], id: { $0 })
        XCTAssertEqual(sorted, [d, b, c, a])
    }

    func testTheRowWaitsForThreeAndStopsAtTwenty() {
        XCTAssertEqual(MostLoved.row([a, b, c], by: [a: 1, b: 2], id: { $0 }), [], "two loved are not a row")
        XCTAssertEqual(MostLoved.row([a, b, c, d], by: [a: 1, b: 2, c: 3], id: { $0 }), [c, b, a])
        let many = (0..<30).map { "id\($0)" }
        let counts = Dictionary(uniqueKeysWithValues: many.enumerated().map { ($1, $0 + 1) })
        let row = MostLoved.row(many, by: counts, id: { $0 })
        XCTAssertEqual(row.count, 20)
        XCTAssertEqual(row.first, "id29")
    }

    // MARK: - This Muro's own hearts

    func testAHeartShowsAtOnceAndOnceTheListHasIt() {
        var ledger = HeartLedger()
        let before = list([a: 4])
        XCTAssertEqual(ledger.count(a, liked: false, in: before), 4)
        ledger.note(a, liked: true)
        XCTAssertEqual(ledger.count(a, liked: true, in: before), 5, "the moment it is given")
        guard let request = ledger.next() else { return XCTFail("nothing to send") }
        XCTAssertEqual(request, .hearts(add: [a], remove: [], before: []))
        ledger.sent(request, at: 1200)
        XCTAssertFalse(ledger.hasWork)
        XCTAssertEqual(ledger.count(a, liked: true, in: before), 5, "sent, the list not read yet")
        let after = list([a: 5], updated: 1300)
        XCTAssertEqual(ledger.count(a, liked: true, in: after), 5, "the list has it: counted once")
        ledger.forget(seenIn: after)
        XCTAssertTrue(ledger.recent.isEmpty)
        XCTAssertEqual(ledger.count(a, liked: true, in: after), 5)
    }

    func testTakingAHeartBackShowsAtOnce() {
        var ledger = HeartLedger()
        ledger.counted = [a]
        let old = list([a: 5])
        ledger.note(a, liked: false)
        XCTAssertEqual(ledger.count(a, liked: false, in: old), 4)
        ledger.sent(ledger.next()!, at: 1200)
        XCTAssertEqual(ledger.count(a, liked: false, in: old), 4)
        XCTAssertEqual(ledger.count(a, liked: false, in: list([a: 4], updated: 1300)), 4)
    }

    func testAListWrittenJustBeforeAHeartDoesNotHaveIt() {
        var ledger = HeartLedger()
        ledger.note(a, liked: true)
        ledger.sent(ledger.next()!, at: 1000)
        // Written a second after the server took it: too close to be sure.
        XCTAssertFalse(ledger.isCounted(a, in: list([a: 3], updated: 1001)))
        XCTAssertTrue(ledger.isCounted(a, in: list([a: 3], updated: 1000 + HeartLedger.margin)))
    }

    func testQuickChangesSendOnlyTheLastWord() {
        var ledger = HeartLedger()
        ledger.note(a, liked: true)
        ledger.note(a, liked: false)
        ledger.note(b, liked: true)
        XCTAssertEqual(ledger.next(), .hearts(add: [b], remove: [a], before: []))
    }

    func testAHeartChangedWhileSendingStaysQueued() {
        var ledger = HeartLedger()
        ledger.note(a, liked: true)
        let request = ledger.next()!
        ledger.note(a, liked: false)
        ledger.sent(request, at: 1000)
        XCTAssertEqual(ledger.next(), .hearts(add: [], remove: [a], before: []))
    }

    func testEarlierHeartsGoOnceAndCount() {
        var ledger = HeartLedger()
        ledger.importEarlier([a, b])
        ledger.importEarlier([c])
        XCTAssertEqual(ledger.earlier, [a, b], "only once")
        ledger.note(b, liked: false)
        XCTAssertEqual(ledger.next(), .hearts(add: [], remove: [b], before: [a]))
        ledger.sent(ledger.next()!, at: 1000)
        XCTAssertEqual(ledger.counted, [a])
        XCTAssertFalse(ledger.hasWork)
    }

    func testAMergeGoesBeforeAnyHeart() {
        var ledger = HeartLedger()
        ledger.note(a, liked: true)
        ledger.merge(from: d, liked: [a, b])
        XCTAssertEqual(ledger.next(), .merge(from: d))
        XCTAssertEqual(ledger.counted, [a, b])
        ledger.sent(.merge(from: d), at: 1000)
        XCTAssertEqual(ledger.next(), .hearts(add: [a], remove: [], before: []))
    }

    func testARefusedRequestIsDroppedNotCounted() {
        var ledger = HeartLedger()
        ledger.note(a, liked: true)
        ledger.drop(ledger.next()!)
        XCTAssertFalse(ledger.hasWork)
        XCTAssertTrue(ledger.counted.isEmpty)
    }

    func testOneRequestKeepsToTheServersLimits() {
        var ledger = HeartLedger()
        for n in 0..<150 { ledger.note(String(format: "%08d-0000-4000-8000-000000000000", n), liked: true) }
        guard case let .hearts(add, _, _) = ledger.next() else { return XCTFail() }
        XCTAssertEqual(add.count, HeartLedger.mostNow)
    }

    func testTheRequestCarriesOnlyTheIdAndTheHearts() throws {
        let request = MostLoved.request(.hearts(add: [a], remove: [], before: [b]), id: c)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://likes.murowallpaper.com/v1/hearts")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["v", "id", "add", "before"])
        XCTAssertEqual(body["id"] as? String, c)
        let merge = MostLoved.request(.merge(from: d), id: c)
        XCTAssertEqual(merge.url?.absoluteString, "https://likes.murowallpaper.com/v1/merge")
    }

    func testTheLedgerSurvivesARestart() throws {
        var ledger = HeartLedger()
        ledger.importEarlier([a])
        ledger.note(b, liked: true)
        ledger.sent(ledger.next()!, at: 1000)
        let again = try JSONDecoder().decode(HeartLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(again, ledger)
    }
}
