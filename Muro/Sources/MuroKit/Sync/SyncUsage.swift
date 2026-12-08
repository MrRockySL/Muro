import Foundation

/// "Only when this Mac plays them": which copies a Mac takes off again.
///
/// A copy goes once this Mac has played it and plays it no more. One the
/// person downloaded by hand and has not played yet stays, or a click on
/// Download would be undone a moment later.
///
/// Nor the moment it stops playing. It used to go about four seconds after
/// something else went up, so trying three live wallpapers and going back to
/// the first one downloaded it all over again. One that has stopped playing
/// waits out `keepAfterPlaying` before it goes.
public enum SyncUsage {
    /// How long a copy stays on this Mac after it stops playing. Long enough
    /// to try a few and go back to one, short enough that the Mac is light
    /// again the same day.
    public static let keepAfterPlaying: TimeInterval = 3600

    public struct Review: Equatable {
        /// The copies to take off now.
        public var remove: Set<String>
        /// The ones this Mac has played since they came.
        public var used: Set<String>
        /// When each one that has stopped playing stopped, carried into the
        /// next review.
        public var stopped: [String: Date]
        /// When the first of those may go, so the caller can look again.
        public var next: Date?
    }

    /// - Parameters:
    ///   - here: the live wallpapers on this Mac that can come back once taken
    ///     off (from Muro's server, or the person's own in the sync folder).
    ///   - keep: what this Mac plays now or next: on a screen, the lock
    ///     screen, the screen saver, and a running playlist's or automation's.
    ///   - used: the ones this Mac has played since they came.
    ///   - stopped: when each one that had stopped playing stopped.
    public static func review(
        here: Set<String>, keep: Set<String>, used: Set<String>,
        stopped: [String: Date] = [:], now: Date = Date(),
        grace: TimeInterval = keepAfterPlaying
    ) -> Review {
        // One that is not here any more needs no remembering.
        var used = used.intersection(here)
        used.formUnion(here.intersection(keep))
        let idle = used.subtracting(keep)
        // One playing again, or gone, starts its waiting over if it stops.
        var stopped = stopped.filter { idle.contains($0.key) }
        for id in idle where stopped[id] == nil { stopped[id] = now }
        let remove = Set(idle.filter { now.timeIntervalSince(stopped[$0] ?? now) >= grace })
        stopped = stopped.filter { !remove.contains($0.key) }
        return Review(
            remove: remove,
            used: used.subtracting(remove),
            stopped: stopped,
            next: stopped.values.min().map { $0.addingTimeInterval(grace) }
        )
    }
}
