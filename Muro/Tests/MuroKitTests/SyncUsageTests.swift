import XCTest
@testable import MuroKit

/// "Only when this Mac plays them": a copy goes once it has been played and is
/// played no more, never one downloaded by hand and not played yet.
final class SyncUsageTests: XCTestCase {
    func testOneDownloadedByHandStaysUntilItIsPlayed() {
        let first = SyncUsage.review(here: ["rain"], keep: [], used: [])
        XCTAssertEqual(first.remove, [])
        XCTAssertEqual(first.used, [])
    }

    func testOneThatStopsPlayingGoesOnceItsTimeIsUp() {
        let start = Date()
        let playing = SyncUsage.review(here: ["rain", "snow"], keep: ["rain"], used: [], now: start)
        XCTAssertEqual(playing.remove, [])
        XCTAssertEqual(playing.used, ["rain"])
        // Snow goes on the screen instead. Rain is not taken off at once.
        let switched = SyncUsage.review(
            here: ["rain", "snow"], keep: ["snow"], used: playing.used,
            stopped: playing.stopped, now: start
        )
        XCTAssertEqual(switched.remove, [])
        XCTAssertEqual(switched.used, ["rain", "snow"])
        XCTAssertEqual(switched.next, start.addingTimeInterval(SyncUsage.keepAfterPlaying))
        // An hour later it goes.
        let after = SyncUsage.review(
            here: ["rain", "snow"], keep: ["snow"], used: switched.used,
            stopped: switched.stopped, now: start.addingTimeInterval(SyncUsage.keepAfterPlaying)
        )
        XCTAssertEqual(after.remove, ["rain"])
        XCTAssertEqual(after.used, ["snow"])
        XCTAssertNil(after.next)
    }

    /// Trying a few and going back to the first one used to download it
    /// again, because it was taken off about four seconds after the switch.
    func testGoingBackToItInTimeKeepsIt() {
        let start = Date()
        let on = SyncUsage.review(here: ["rain", "snow"], keep: ["rain"], used: [], now: start)
        let away = SyncUsage.review(
            here: ["rain", "snow"], keep: ["snow"], used: on.used, stopped: on.stopped,
            now: start.addingTimeInterval(4)
        )
        XCTAssertEqual(away.remove, [])
        // Back to rain a minute later: it is still here, and nothing waits.
        let back = SyncUsage.review(
            here: ["rain", "snow"], keep: ["rain"], used: away.used, stopped: away.stopped,
            now: start.addingTimeInterval(64)
        )
        XCTAssertEqual(back.remove, [])
        // Rain is playing again, so it is no longer waiting to go. Snow is.
        XCTAssertNil(back.stopped["rain"])
        XCTAssertEqual(back.stopped["snow"], start.addingTimeInterval(64))
        // Leaving rain again starts its waiting over, not where it left off.
        let againAway = SyncUsage.review(
            here: ["rain", "snow"], keep: ["snow"], used: back.used, stopped: back.stopped,
            now: start.addingTimeInterval(120)
        )
        XCTAssertEqual(againAway.remove, [])
        XCTAssertEqual(againAway.stopped["rain"], start.addingTimeInterval(120))
    }

    func testARunningPlaylistKeepsWhatItHas() {
        // A playlist of three runs: all three are kept while it runs.
        let keep: Set<String> = ["a", "b", "c"]
        var used: Set<String> = []
        for _ in 0..<3 {
            let review = SyncUsage.review(here: ["a", "b", "c"], keep: keep, used: used)
            XCTAssertEqual(review.remove, [])
            used = review.used
        }
        // It stops, and an hour later only what is on the screen stays.
        let justStopped = SyncUsage.review(here: ["a", "b", "c"], keep: ["c"], used: used)
        XCTAssertEqual(justStopped.remove, [])
        let stopped = SyncUsage.review(
            here: ["a", "b", "c"], keep: ["c"], used: justStopped.used,
            stopped: justStopped.stopped,
            now: Date().addingTimeInterval(SyncUsage.keepAfterPlaying + 1)
        )
        XCTAssertEqual(stopped.remove, ["a", "b"])
        XCTAssertEqual(stopped.used, ["c"])
    }

    func testOneNotHereIsForgotten() {
        let review = SyncUsage.review(here: [], keep: [], used: ["gone"])
        XCTAssertEqual(review.remove, [])
        XCTAssertEqual(review.used, [])
    }

    func testTheNextClockStepComesAfterNow() {
        let morning = Automation.Step(wallpaperID: "morning", startMinute: 6 * 60, endMinute: 12 * 60)
        let day = Automation.Step(wallpaperID: "day", startMinute: 12 * 60, endMinute: 18 * 60)
        let night = Automation.Step(wallpaperID: "night", startMinute: 18 * 60, endMinute: 6 * 60)
        let automation = Automation(name: "Day", mode: .clock, steps: [morning, day, night])
        XCTAssertEqual(automation.nextClockStep(after: 7 * 60)?.wallpaperID, "day")
        XCTAssertEqual(automation.nextClockStep(after: 13 * 60)?.wallpaperID, "night")
        // Past midnight, the morning comes next.
        XCTAssertEqual(automation.nextClockStep(after: 23 * 60)?.wallpaperID, "morning")
        XCTAssertEqual(automation.nextClockStep(after: 2 * 60)?.wallpaperID, "morning")
        // A step that opens this very minute is the one showing, not the next.
        XCTAssertEqual(automation.nextClockStep(after: 12 * 60)?.wallpaperID, "night")
        let alone = Automation(name: "One", mode: .clock, steps: [morning])
        XCTAssertNil(alone.nextClockStep(after: 7 * 60))
    }
}
