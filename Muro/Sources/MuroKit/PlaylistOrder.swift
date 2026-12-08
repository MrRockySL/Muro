import Foundation

/// Which wallpaper a playlist goes to next.
///
/// A step only goes to a wallpaper that can be shown, which the caller
/// answers with `canShow`. One that is not on this Mac any more used to be
/// picked like the others. Nothing went up, nothing was said, and the last
/// one stayed for another turn, so a playlist of five with three gone went
/// back and forth between the same two (a Discord report, November 2026).
/// Apple's aerials are the usual ones to go: macOS deletes its copies on its
/// own when it wants the space.
public enum PlaylistOrder {
    /// The next wallpaper in the playlist's own order, or the one before.
    /// Nil when no other one can be shown.
    ///
    /// A wallpaper that is not in the list counts as its first place, so the
    /// one after it is the second: that is what follows a wallpaper taken out
    /// of the playlist while it was showing.
    public static func next(
        after current: String?, in ids: [String], forward: Bool, canShow: (String) -> Bool
    ) -> String? {
        guard !ids.isEmpty else { return nil }
        let start = current.flatMap { ids.firstIndex(of: $0) } ?? 0
        for offset in 1...ids.count {
            let index = (start + (forward ? offset : ids.count - offset)) % ids.count
            let id = ids[index]
            if id != current, canShow(id) { return id }
        }
        return nil
    }

    /// A shuffled playlist's turns: every wallpaper once, in an order of its
    /// own, before any comes again.
    ///
    /// Each step used to be a fresh random pick from all the others, which
    /// brings some back again and again while others wait for days. Kept
    /// between launches, so quitting Muro does not start the round over.
    public struct Shuffle: Codable, Equatable {
        public var playlistID: String
        /// Still to come in this round, in order.
        public private(set) var upcoming: [String] = []
        /// Shown already, oldest first, for Previous.
        public private(set) var history: [String] = []
        /// Every wallpaper the round has taken in, so one added to the
        /// playlist later joins the round instead of waiting for the next.
        private var known: Set<String> = []

        /// Enough to go back through any playlist a person would step back
        /// through, and small enough to keep in the settings.
        static let historyLimit = 100

        public init(playlistID: String) {
            self.playlistID = playlistID
        }

        /// The next one, without moving on to it. Starts a new round when the
        /// last one is over, so what this says is what `next` will show.
        public mutating func peek(
            in ids: [String], current: String?, canShow: (String) -> Bool,
            using generator: inout some RandomNumberGenerator
        ) -> String? {
            follow(ids, current: current, using: &generator)
            if let next = upcoming.first(where: { $0 != current && canShow($0) }) { return next }
            // The round is over, or the rest of it cannot be shown. The next
            // one has every wallpaper in it again: first the half that has
            // not been up for longest, then the half just shown. Shuffled all
            // together, the last one but one could open the new round and be
            // back after a single other wallpaper (seen on a real Mac,
            // 2026-12-08). Apart from a list of three or fewer, at least two
            // others now come in between, half the list in a longer one.
            let recent = recentlyShown(current: current, in: ids, atMost: (ids.count + 1) / 2)
            upcoming = ids.filter { !recent.contains($0) }.shuffled(using: &generator)
                + recent.shuffled(using: &generator)
            return upcoming.first(where: { $0 != current && canShow($0) })
        }

        /// The last ones shown, newest first, the one showing now included.
        private func recentlyShown(current: String?, in ids: [String], atMost limit: Int) -> [String] {
            let members = Set(ids)
            var recent: [String] = []
            for id in (current.map { [$0] } ?? []) + history.reversed() {
                if recent.count == limit { break }
                if members.contains(id), !recent.contains(id) { recent.append(id) }
            }
            return recent
        }

        /// Moves on to the next one. Nil when no other one can be shown.
        public mutating func next(
            in ids: [String], current: String?, canShow: (String) -> Bool,
            using generator: inout some RandomNumberGenerator
        ) -> String? {
            guard let next = peek(in: ids, current: current, canShow: canShow, using: &generator) else { return nil }
            upcoming.removeAll { $0 == next }
            if let current, ids.contains(current) { remember(current) }
            return next
        }

        /// Goes back to the one shown before, and puts the one showing now
        /// first in line, so Next returns to it. With nothing to go back to,
        /// it moves on instead: a button that does nothing looks broken.
        public mutating func previous(
            in ids: [String], current: String?, canShow: (String) -> Bool,
            using generator: inout some RandomNumberGenerator
        ) -> String? {
            follow(ids, current: current, using: &generator)
            while let last = history.popLast() {
                guard last != current, canShow(last) else { continue }
                upcoming.removeAll { $0 == last }
                if let current, ids.contains(current) {
                    upcoming.removeAll { $0 == current }
                    upcoming.insert(current, at: 0)
                }
                return last
            }
            return next(in: ids, current: current, canShow: canShow, using: &generator)
        }

        /// Takes in what changed in the playlist since the last step: what
        /// left it goes, what is new joins somewhere ahead. The one showing
        /// is having its turn, however it got there.
        private mutating func follow(
            _ ids: [String], current: String?, using generator: inout some RandomNumberGenerator
        ) {
            let members = Set(ids)
            history.removeAll { !members.contains($0) }
            upcoming.removeAll { !members.contains($0) || $0 == current }
            for id in ids where !known.contains(id) && id != current {
                upcoming.insert(id, at: Int.random(in: 0...upcoming.count, using: &generator))
            }
            known = members
        }

        private mutating func remember(_ id: String) {
            history.append(id)
            if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        }
    }
}
