import XCTest
@testable import MuroKit

/// Day and night live wallpapers: one scene by day and by night, each a live
/// wallpaper of its own, from a list of their own, switched by the hours.
final class HostedDayNightTests: XCTestCase {
    private let pairID = "5b0d7c1e-6a43-4f1b-9d0e-3c8a2f61b7d4"

    private func file(_ name: String, _ text: String) -> HostedInteractive.File {
        HostedInteractive.File(path: name, size: Int64(text.utf8.count), sha256: HostedInteractive.sha256(Data(text.utf8)))
    }

    private func version(_ part: String, width: Int = 1920, text: String = "x") -> HostedDayNight.Version {
        let master = file(HostedDayNight.masterName, "master \(part) \(text)")
        let preview = file(HostedDayNight.previewName, "preview \(part) \(text)")
        let thumbnail = file(HostedDayNight.thumbnailName, "thumb \(part) \(text)")
        return HostedDayNight.Version(
            version: HostedDayNight.version(master: master, preview: preview, thumbnail: thumbnail),
            width: width, height: width * 9 / 16, fps: 60, duration: 24.5,
            master: master, preview: preview, thumbnail: thumbnail
        )
    }

    private func pair(
        id: String? = nil, title: String = "Island House", order: Int? = 0, added: String = "2026-12-16"
    ) -> HostedDayNight.Pair {
        HostedDayNight.Pair(
            id: id ?? pairID, title: title, category: "Nature", order: order, added: added,
            day: version("day"), night: version("night")
        )
    }

    func testIDs() throws {
        let day = HostedDayNight.id(pair: pairID, part: .day)
        let night = HostedDayNight.id(pair: pairID, part: .night)
        XCTAssertEqual(day, "daynight-day-\(pairID)")
        XCTAssertEqual(night, "daynight-night-\(pairID)")
        XCTAssertTrue(HostedDayNight.isDayNight(day))
        XCTAssertFalse(HostedDayNight.isDayNight(pairID), "a catalog id is not one")
        XCTAssertFalse(HostedDayNight.isDayNight("color-red-\(pairID)"))
        let parsed = try XCTUnwrap(HostedDayNight.parse(night))
        XCTAssertEqual(parsed.part, .night)
        XCTAssertEqual(parsed.pair, pairID)
        XCTAssertEqual(HostedDayNight.partner(of: day), night)
        XCTAssertEqual(HostedDayNight.partner(of: night), day)
        XCTAssertNil(HostedDayNight.partner(of: pairID))
        XCTAssertEqual(HostedDayNight.heartID(for: day), day, "a pair's heart is its day one's")
        XCTAssertEqual(HostedDayNight.heartID(for: night), day)
        XCTAssertEqual(HostedDayNight.heartID(for: pairID), pairID, "any other live wallpaper has its own")
        XCTAssertEqual(HostedDayNight.heartID(for: "color-red-\(pairID)"), "color-red-\(pairID)")
        XCTAssertNil(HostedDayNight.parse("daynight-"), "nothing after the prefix")
        XCTAssertNil(HostedDayNight.parse("daynight-dusk-\(pairID)"), "only day and night")
        XCTAssertNil(HostedDayNight.parse("daynight-day-"), "no pair")
        XCTAssertNil(HostedDayNight.parse("daynight-day-Island"), "pair ids are lower case")
        XCTAssertNil(HostedDayNight.parse("daynight-day-../x"), "no paths")
    }

    func testListSkipsWhatItCannotRead() throws {
        let good = pair()
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(HostedDayNight.List(wallpapers: [good])))
                as? [String: Any]
        )
        var items = try XCTUnwrap(json["wallpapers"] as? [Any])
        items.append(["id": "broken"])
        json["wallpapers"] = items
        let list = try JSONDecoder().decode(
            HostedDayNight.List.self, from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertEqual(list.wallpapers, [good], "one entry it cannot read is left out, never the list")
    }

    func testUsable() {
        XCTAssertTrue(HostedDayNight.isUsable(pair()))
        var noNight = pair()
        noNight.night.master.size = 0
        XCTAssertFalse(HostedDayNight.isUsable(noNight), "a day never shows without its night")
        var badTitle = pair()
        badTitle.title = "   "
        XCTAssertFalse(HostedDayNight.isUsable(badTitle))
        var badFile = pair()
        badFile.day.preview.path = "../p720.mov"
        XCTAssertFalse(HostedDayNight.isUsable(badFile))
        var badID = pair()
        badID.id = "Island House"
        XCTAssertFalse(HostedDayNight.isUsable(badID))
    }

    func testCatalogEntriesAreLiveWallpapers() throws {
        let base = try XCTUnwrap(URL(string: "https://cdn.example.com"))
        let second = pair(id: "0c2f4e1a-9b7d-4c3e-8a5f-1d6b9e2c4a70", title: "Tokyo Skyline", order: nil, added: "2026-12-20")
        let entries = HostedDayNight.catalogEntries(list: HostedDayNight.List(wallpapers: [second, pair()]), base: base)
        XCTAssertEqual(entries.map(\.id), [
            HostedDayNight.id(pair: pairID, part: .day), HostedDayNight.id(pair: pairID, part: .night),
            HostedDayNight.id(pair: second.id, part: .day), HostedDayNight.id(pair: second.id, part: .night),
        ], "pinned first, day before night")
        let night = entries[1]
        XCTAssertEqual(night.title, "Island House")
        XCTAssertEqual(night.category, "Nature")
        XCTAssertEqual(night.sizeBytes, pair().night.master.size)
        let version = pair().night.version
        XCTAssertEqual(night.video.absoluteString, "https://cdn.example.com/daynight/\(pairID)/night/\(version)/master.mov")
        XCTAssertEqual(night.preview720?.absoluteString, "https://cdn.example.com/daynight/\(pairID)/night/\(version)/p720.mov")
        XCTAssertEqual(night.thumbnail.absoluteString, "https://cdn.example.com/daynight/\(pairID)/night/\(version)/thumb.jpg")
        XCTAssertNotNil(night.publishedAt)
    }

    func testLightAndDark() {
        XCTAssertEqual(HostedDayNight.part(isDark: false), .day)
        XCTAssertEqual(HostedDayNight.part(isDark: true), .night)
    }

    func testHours() {
        let hours = HostedDayNight.Hours.standard
        XCTAssertEqual(hours.part(atMinute: 0), .night)
        XCTAssertEqual(hours.part(atMinute: 359), .night)
        XCTAssertEqual(hours.part(atMinute: 360), .day, "the day starts at its minute")
        XCTAssertEqual(hours.part(atMinute: 1079), .day)
        XCTAssertEqual(hours.part(atMinute: 1080), .night, "and so does the night")
        XCTAssertEqual(hours.part(atMinute: 1439), .night)

        // A day that starts after the night, across midnight.
        let late = HostedDayNight.Hours(dayStarts: 20 * 60, nightStarts: 4 * 60)
        XCTAssertEqual(late.part(atMinute: 21 * 60), .day)
        XCTAssertEqual(late.part(atMinute: 2 * 60), .day)
        XCTAssertEqual(late.part(atMinute: 4 * 60), .night)
        XCTAssertEqual(late.part(atMinute: 19 * 60 + 59), .night)

        let same = HostedDayNight.Hours(dayStarts: 7 * 60, nightStarts: 7 * 60)
        XCTAssertEqual(same.part(atMinute: 0), .day, "the same time twice is always day")
        XCTAssertNil(same.nextChange(after: Date()))

        XCTAssertEqual(HostedDayNight.Hours(dayStarts: -60, nightStarts: 1500), HostedDayNight.Hours(dayStarts: 1380, nightStarts: 60))
    }

    func testNextChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Colombo"))
        func at(_ hour: Int, _ minute: Int, day: Int = 16) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
        }
        let hours = HostedDayNight.Hours.standard
        XCTAssertEqual(hours.nextChange(after: try at(9, 30), calendar: calendar), try at(18, 0))
        XCTAssertEqual(hours.nextChange(after: try at(18, 0), calendar: calendar), try at(6, 0, day: 17),
                       "a change that is now is not the next one")
        XCTAssertEqual(hours.nextChange(after: try at(23, 10), calendar: calendar), try at(6, 0, day: 17))
        XCTAssertEqual(hours.part(at: try at(23, 10), calendar: calendar), .night)
        XCTAssertEqual(hours.part(at: try at(6, 0), calendar: calendar), .day)
    }

    func testAnyMinute() throws {
        // Day from 6:02 AM: the change is at that minute, not on a half hour.
        let hours = HostedDayNight.Hours(dayStarts: 6 * 60 + 2, nightStarts: 18 * 60)
        XCTAssertEqual(hours.part(atMinute: 6 * 60 + 1), .night)
        XCTAssertEqual(hours.part(atMinute: 6 * 60 + 2), .day)
        XCTAssertEqual(hours.part(atMinute: 17 * 60 + 59), .day)
        XCTAssertEqual(hours.part(atMinute: 18 * 60), .night)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Colombo"))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 17, hour: 6, minute: 1, second: 30
        )))
        let change = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 6, minute: 2)))
        XCTAssertEqual(hours.nextChange(after: before, calendar: calendar), change, "exactly 6:02:00")
    }

    func testTyped() {
        let hours = HostedDayNight.Hours.standard
        XCTAssertEqual(hours.typed(day: true, minute: 6 * 60 + 2),
                       HostedDayNight.Hours(dayStarts: 6 * 60 + 2, nightStarts: 18 * 60))
        XCTAssertEqual(hours.typed(day: false, minute: 19 * 60 + 47),
                       HostedDayNight.Hours(dayStarts: 6 * 60, nightStarts: 19 * 60 + 47))
        XCTAssertNil(hours.typed(day: true, minute: 18 * 60), "the night's own time leaves no night")
        XCTAssertNil(hours.typed(day: false, minute: 6 * 60))
        XCTAssertEqual(hours.typed(day: true, minute: 6 * 60), hours, "its own time again changes nothing")
        // Times the other way round, for someone who works nights.
        XCTAssertEqual(hours.typed(day: true, minute: 20 * 60)?.part(atMinute: 23 * 60), .day)
    }

    func testStepped() {
        let odd = HostedDayNight.Hours(dayStarts: 6 * 60 + 2, nightStarts: 18 * 60)
        XCTAssertEqual(odd.stepped(day: true, up: true).dayStarts, 6 * 60 + 30, "6:02 goes up to 6:30")
        XCTAssertEqual(odd.stepped(day: true, up: false).dayStarts, 6 * 60, "and down to 6:00")
        XCTAssertEqual(odd.stepped(day: true, up: true).nightStarts, 18 * 60, "the other time stays")

        let hours = HostedDayNight.Hours.standard
        XCTAssertEqual(hours.stepped(day: true, up: true).dayStarts, 6 * 60 + 30)
        XCTAssertEqual(hours.stepped(day: true, up: false).dayStarts, 5 * 60 + 30)

        // Around midnight.
        let late = HostedDayNight.Hours(dayStarts: 6 * 60, nightStarts: 23 * 60 + 59)
        XCTAssertEqual(late.stepped(day: false, up: true).nightStarts, 0)
        let midnight = HostedDayNight.Hours(dayStarts: 6 * 60, nightStarts: 0)
        XCTAssertEqual(midnight.stepped(day: false, up: false).nightStarts, 23 * 60 + 30)

        // Never onto the other time: over it.
        let close = HostedDayNight.Hours(dayStarts: 17 * 60 + 30, nightStarts: 18 * 60)
        XCTAssertEqual(close.stepped(day: true, up: true).dayStarts, 18 * 60 + 30)
        XCTAssertEqual(close.stepped(day: false, up: false).nightStarts, 17 * 60)
    }
}
