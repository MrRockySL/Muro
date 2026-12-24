import Foundation

/// Turns what a browser plays into what `SongFollower` understands: which of
/// it is a song, when one starts and pauses, and when it is gone (6.4).
///
/// It holds no timer and asks nobody. It is told what macOS says plays, what
/// the search found and what time it is, and answers with what to do, so
/// every rule here is tested without a browser.
///
/// The rules: only songs change what is on screen (owner, 2026-12-23). An
/// advert between two songs keeps the first one's look; a pause keeps it too;
/// a closed tab, or a video that is not a song, brings the person's own live
/// wallpaper back a moment later.
public struct BrowserSongs: Sendable {
    public enum Step: Equatable, Sendable {
        /// Look this up (`SongSearch`), then call `found`.
        case search(SongJudge.Heard, identity: String)
        /// The browser's song started, paused, went on or moved. `initial` is
        /// for one already there when Match the Song began.
        case report(PlayerReport, initial: Bool)
        /// Its song is over.
        case gone
    }

    /// The waits, in seconds.
    enum Wait {
        /// A new song is told in two parts: its name first, its artist,
        /// album and cover about half a second after.
        static let settle = 0.7
        /// How long nothing may play before the song is over: a page loading,
        /// the moment between two songs.
        static let nothing = 5.0
        /// The same with the next thing already named but not playing yet.
        static let loading = 8.0
        /// Adverts, however many come in a row.
        static let adverts = 90.0
        /// A video this long is no advert.
        static let longestAdvert = 120.0
        /// A gap this short does not show as a pause.
        static let unseen = 2.0
        /// When a search that got no answer is tried again.
        static let again = [20.0, 60, 180]
    }

    private struct Showing: Equatable, Sendable {
        var identity: String
        var track: SongTrack
        var owner: String
        var fromMusicSite: Bool
        var fromMusicApp: Bool
    }

    private enum Reason: Equatable, Sendable { case nothing, loading, advert }

    /// Since when the browser plays something else than the song on screen.
    private struct Away: Equatable, Sendable {
        var since: Date
        var reason: Reason
        var reasonSince: Date
        var paused = false

        var until: Date {
            switch reason {
            case .nothing: return reasonSince.addingTimeInterval(Wait.nothing)
            case .loading: return reasonSince.addingTimeInterval(Wait.loading)
            case .advert: return since.addingTimeInterval(Wait.adverts)
            }
        }
    }

    /// What was last told of the song on screen, to tell nothing twice.
    private struct Told: Equatable, Sendable {
        var identity: String
        var playing: Bool
        var elapsed: Double?
        var at: Date?
        var rate: Double?
        var duration: Double?
    }

    private struct Failure: Sendable {
        var count: Int
        var again: Date
    }

    /// The two switches: YouTube Music and the other music apps, with every
    /// music site, and any site.
    public private(set) var musicApps: Bool
    public private(set) var browsers: Bool

    private var item: NowPlayingItem?
    private var source = NowPlayingSource.other
    private var appName: String?
    private var settles: Date?
    /// Nothing heard yet: the first thing heard was there before.
    private var fresh: Bool
    private var firstIdentity: String?
    private var answers: [String: [SongJudge.Answer]] = [:]
    private var order: [String] = []
    private var failures: [String: Failure] = [:]
    private var searching: String?
    private var showing: Showing?
    private var away: Away?
    private var told: Told?

    /// `fresh` where Match the Song has just been turned on or Muro has just
    /// opened: a song paused in the browser then shows, as with the apps.
    public init(musicApps: Bool, browsers: Bool, fresh: Bool = false) {
        self.musicApps = musicApps
        self.browsers = browsers
        self.fresh = fresh
    }

    /// The song it shows is the one the buttons would reach, and the site has
    /// a next and a previous button.
    public var skips: Bool {
        guard let item, let showing, item.identity == showing.identity else { return false }
        return item.skips ?? true
    }

    /// The raw title and artist of the song on screen, while it is what
    /// plays: its picture can be asked for.
    public func isPlaying(_ track: SongTrack) -> Bool { item?.identity == track.identity }

    // MARK: - What happens

    /// What macOS says plays, or nil for nothing.
    public mutating func hear(
        _ new: NowPlayingItem?, source: NowPlayingSource = .other, appName: String? = nil, at now: Date
    ) -> [Step] {
        let new = new.flatMap { $0.title.isEmpty ? nil : $0 }
        let changed = new?.identity != item?.identity || new?.owner != item?.owner || new?.isMusicSite != item?.isMusicSite
        item = new
        self.source = source
        self.appName = appName
        if changed {
            // One heard before is all there already.
            let isWhole = new.map { source == .other || answers[$0.identity] != nil } ?? true
            settles = isWhole ? nil : now.addingTimeInterval(Wait.settle)
            if searching != new?.identity { searching = nil }
            if firstIdentity != new?.identity { firstIdentity = nil }
        }
        if fresh {
            fresh = false
            if source != .other { firstIdentity = new?.identity }
        }
        return look(at: now)
    }

    /// The time `next` asked for has come.
    public mutating func tick(at now: Date) -> [Step] { look(at: now) }

    /// What the search found for one: the song, or nothing, or nil when it
    /// got no answer.
    public mutating func found(_ result: [SongJudge.Answer]?, for identity: String, at now: Date) -> [Step] {
        if searching == identity { searching = nil }
        if let result {
            if answers.updateValue(result, forKey: identity) == nil { order.append(identity) }
            if order.count > 200 { answers[order.removeFirst()] = nil }
            failures[identity] = nil
        } else {
            let count = (failures[identity]?.count ?? 0) + 1
            failures[identity] = Failure(count: count, again: now.addingTimeInterval(Wait.again[min(count, Wait.again.count) - 1]))
        }
        return look(at: now)
    }

    /// The switches changed. A song no longer listened to goes at once.
    public mutating func allow(musicApps: Bool, browsers: Bool, at now: Date) -> [Step] {
        self.musicApps = musicApps
        self.browsers = browsers
        var steps: [Step] = []
        if let showing, !allowed(app: showing.fromMusicApp, site: showing.fromMusicSite) { steps = leave() }
        return steps + look(at: now)
    }

    /// An app quit.
    public mutating func quit(_ app: String) -> [Step] {
        if item?.owner == app {
            item = nil
            settles = nil
        }
        return showing?.owner == app ? leave() : []
    }

    /// When to call `tick` next, or nil when nothing waits.
    public var next: Date? {
        var times: [Date] = []
        if let settles { times.append(settles) }
        if let away {
            times.append(away.until)
            if !away.paused { times.append(away.since.addingTimeInterval(Wait.unseen)) }
        }
        if let item, settles == nil, searching == nil, answers[item.identity] == nil, item.playing,
           let failure = failures[item.identity], failure.count <= Wait.again.count,
           SongJudge.decide(heard(item), answers: nil) == .unknown {
            times.append(failure.again)
        }
        return times.min()
    }

    // MARK: - The rules

    private func allowed(app: Bool, site: Bool) -> Bool {
        app ? musicApps : browsers || (musicApps && site)
    }

    private func heard(_ item: NowPlayingItem) -> SongJudge.Heard {
        SongJudge.Heard(
            title: item.title, artist: item.artist, album: item.album, duration: item.duration,
            fromMusicSite: item.isMusicSite || source.isForMusic
        )
    }

    private mutating func look(at now: Date) -> [Step] {
        let isSettling = settles.map { now < $0 } ?? false
        if !isSettling { settles = nil }
        // With Music Apps off, a music app is an app like any other.
        let source = self.source == .musicApp && !musicApps ? .other : self.source
        guard let item else { return wait(.nothing, at: now) }
        guard source != .other else {
            // Another app plays now: this one's song is paused, as far as
            // anybody can tell. An app that only sits there paused took over
            // because the browser has nothing any more.
            guard item.playing else { return wait(.nothing, at: now) }
            away = nil
            return pause()
        }
        guard !isSettling else { return elapse(at: now) }
        let heard = heard(item), identity = item.identity
        guard allowed(app: source.isForMusic, site: heard.fromMusicSite) else { return waitForVideo(item, at: now) }
        let first = firstIdentity == identity
        guard item.playing || showing?.identity == identity || first else { return wait(.loading, at: now) }

        var steps: [Step] = []
        var verdict = SongJudge.beforeSearching(heard)
        if verdict == nil {
            if let known = answers[identity] {
                verdict = SongJudge.decide(heard, answers: known)
            } else if let failure = failures[identity] {
                verdict = SongJudge.decide(heard, answers: nil)
                if verdict == .unknown, searching == nil, failure.count <= Wait.again.count, now >= failure.again {
                    searching = identity
                    steps.append(.search(heard, identity: identity))
                }
            } else {
                verdict = .unknown
                if searching != identity {
                    searching = identity
                    steps.append(.search(heard, identity: identity))
                }
            }
        }
        switch verdict {
        case .song(let song):
            away = nil
            return steps + tell(song, item: item, heard: heard, initial: first, at: now)
        case .unknown, nil:
            return steps + wait(.advert, at: now)
        case .notASong:
            return steps + waitForVideo(item, at: now)
        }
    }

    private mutating func waitForVideo(_ item: NowPlayingItem, at now: Date) -> [Step] {
        guard item.playing else { return wait(.loading, at: now) }
        if let seconds = item.duration, seconds < Wait.longestAdvert { return wait(.advert, at: now) }
        return wait(.nothing, at: now)
    }

    private mutating func tell(
        _ song: SongJudge.Song, item: NowPlayingItem, heard: SongJudge.Heard, initial: Bool, at now: Date
    ) -> [Step] {
        let track = SongTrack(
            player: .browser, identity: item.identity, name: song.name, artist: song.artist, album: song.album,
            artworkURL: song.artworkURL, appID: item.app, appName: appName
        )
        let new = Showing(
            identity: item.identity, track: track, owner: item.owner, fromMusicSite: heard.fromMusicSite,
            fromMusicApp: source.isForMusic
        )
        let saying = Told(
            identity: item.identity, playing: item.playing, elapsed: item.elapsed, at: item.at, rate: item.rate,
            duration: item.duration
        )
        guard new != showing || saying != told else { return [] }
        showing = new
        told = saying
        return [.report(PlayerReport(
            state: item.playing ? .playing : .paused, track: track, position: item.position(at: now),
            duration: item.duration, rate: item.rate
        ), initial: initial)]
    }

    /// Something else plays than the song on screen, or nothing does.
    private mutating func wait(_ reason: Reason, at now: Date) -> [Step] {
        guard showing != nil else {
            away = nil
            return []
        }
        if away == nil {
            away = Away(since: now, reason: reason, reasonSince: now)
        } else if let old = away?.reason, old != reason {
            away?.reason = reason
            // Nothing playing and something not playing yet are one wait.
            if old == .advert || reason == .advert { away?.reasonSince = now }
        }
        return elapse(at: now)
    }

    private mutating func elapse(at now: Date) -> [Step] {
        guard let away else { return [] }
        if now >= away.until { return leave() }
        guard !away.paused, now >= away.since.addingTimeInterval(Wait.unseen) else { return [] }
        self.away?.paused = true
        return pause()
    }

    private mutating func pause() -> [Step] {
        guard let showing, told?.playing == true else { return [] }
        told = nil
        return [.report(PlayerReport(state: .paused, track: showing.track), initial: false)]
    }

    private mutating func leave() -> [Step] {
        away = nil
        told = nil
        guard showing != nil else { return [] }
        showing = nil
        return [.gone]
    }
}
