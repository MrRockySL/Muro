import Foundation

/// Where Match the Song hears songs.
///
/// Apple Music and Spotify tell the whole Mac about every song change and
/// every play and pause, in a notification any app can hear without asking
/// anything. That is all Match the Song needs to follow the music. Asking
/// them what they are playing right now, and the menu bar's back, play and
/// next buttons, go through AppleScript instead, which macOS asks the person
/// about once.
///
/// A browser, where YouTube Music plays on a Mac, does neither. What it plays
/// is heard, and its buttons pressed, through `NowPlayingHelper`, which needs
/// no permission. No script ever goes to a browser.
public enum MusicPlayer: String, CaseIterable, Codable, Sendable {
    case appleMusic
    case spotify
    case browser

    /// The two that are apps of their own.
    public static let apps: [MusicPlayer] = [.appleMusic, .spotify]

    /// Nil for a browser, which can be any of them
    /// (`SongTrack.appID` says which).
    public var bundleID: String? {
        switch self {
        case .appleMusic: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        case .browser: return nil
        }
    }

    /// What each app posts to every app on the Mac when a song starts, stops
    /// or changes.
    public var notification: Notification.Name? {
        switch self {
        case .appleMusic: return Notification.Name("com.apple.Music.playerInfo")
        case .spotify: return Notification.Name("com.spotify.client.PlaybackStateChanged")
        case .browser: return nil
        }
    }

    /// The app's own name, the same in every language. For a browser see
    /// `SongTrack.playedIn`.
    public var name: String {
        switch self {
        case .appleMusic: return "Apple Music"
        case .spotify: return "Spotify"
        case .browser: return "Browser"
        }
    }
}

public enum PlayerState: String, Codable, Sendable {
    case playing, paused, stopped

    /// "Playing", "paused", "stopped", "fast forwarding", "rewinding", in
    /// whatever case the app writes them. Nil for anything else.
    public init?(word: String) {
        switch word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "playing", "fast forwarding", "rewinding": self = .playing
        case "paused": self = .paused
        case "stopped": self = .stopped
        default: return nil
        }
    }
}

/// One song, as a music app describes it.
public struct SongTrack: Equatable, Codable, Sendable {
    public var player: MusicPlayer
    /// The same for the same song in the same app: Spotify's track id, Apple
    /// Music's persistent id, or the name, artist and album together.
    public var identity: String
    public var name: String
    public var artist: String
    public var album: String
    /// "spotify:track:…" or "spotify:episode:…".
    public var spotifyID: String?
    /// The iTunes Store link Apple Music gives for a song from the store.
    public var storeURL: String?
    /// A cover link the app handed over itself, or for a browser's song the
    /// one Apple's search gave for it (`SongJudge`).
    public var artworkURL: String?
    /// The browser a song plays in, as macOS names it for its buttons, and
    /// by the name the person knows ("Safari", "YouTube Music").
    public var appID: String?
    public var appName: String?

    public init(
        player: MusicPlayer, identity: String, name: String, artist: String, album: String,
        spotifyID: String? = nil, storeURL: String? = nil, artworkURL: String? = nil,
        appID: String? = nil, appName: String? = nil
    ) {
        self.player = player
        self.identity = identity
        self.name = name
        self.artist = artist
        self.album = album
        self.spotifyID = spotifyID
        self.storeURL = storeURL
        self.artworkURL = artworkURL
        self.appID = appID
        self.appName = appName
    }

    /// The key a song is remembered under, across them all.
    public var cacheIdentity: String { player.rawValue + "|" + identity }

    /// Where it plays, by name.
    public var playedIn: String { appName ?? player.name }
}

/// What a music app said: whether it plays, and what.
public struct PlayerReport: Equatable, Sendable {
    public var state: PlayerState
    /// Nil when it has no song, and for an advert.
    public var track: SongTrack?
    /// Spotify plays adverts as tracks of their own. An advert changes
    /// nothing on screen.
    public var isAd: Bool
    /// How far into the song it is, in seconds, when the app said so:
    /// Spotify's notifications and both apps' scripts do; Apple Music's
    /// notifications do not (`SongPosition`).
    public var position: Double?
    /// The song's length in seconds, for finding its words.
    public var duration: Double?
    /// How fast it plays, where a site lets the person change that: 1 unless
    /// said.
    public var rate: Double?

    public init(
        state: PlayerState, track: SongTrack?, isAd: Bool = false,
        position: Double? = nil, duration: Double? = nil, rate: Double? = nil
    ) {
        self.state = state
        self.track = track
        self.isAd = isAd
        self.position = position
        self.duration = duration
        self.rate = rate
    }
}

/// Reading what the apps say, from their notifications and from AppleScript.
public enum PlayerReports {
    /// Spotify's `PlaybackStateChanged`: "Player State", "Track ID", "Name",
    /// "Artist", "Album", "Playback Position" (seconds) and "Duration"
    /// (milliseconds).
    public static func spotify(_ info: [AnyHashable: Any]) -> PlayerReport {
        let state = PlayerState(word: string(info["Player State"])) ?? .stopped
        let id = string(info["Track ID"])
        if id.hasPrefix("spotify:ad:") { return PlayerReport(state: state, track: nil, isAd: true) }
        let name = string(info["Name"])
        let artist = string(info["Artist"])
        let album = string(info["Album"])
        guard !id.isEmpty || !name.isEmpty else { return PlayerReport(state: state, track: nil) }
        let identity = id.isEmpty ? [name, artist, album].joined(separator: "|") : id
        return PlayerReport(
            state: state,
            track: SongTrack(
                player: .spotify, identity: identity, name: name, artist: artist, album: album,
                spotifyID: id.isEmpty ? nil : id
            ),
            position: number(info["Playback Position"]),
            duration: number(info["Duration"]).flatMap { $0 > 0 ? $0 / 1000 : nil }
        )
    }

    /// Apple Music's `playerInfo`: "Player State", "Name", "Artist", "Album",
    /// "PersistentID", and "Store URL" for a song from the store.
    public static func appleMusic(_ info: [AnyHashable: Any]) -> PlayerReport {
        let state = PlayerState(word: string(info["Player State"])) ?? .stopped
        let name = string(info["Name"])
        let artist = string(info["Artist"]).isEmpty ? string(info["Album Artist"]) : string(info["Artist"])
        let album = string(info["Album"])
        guard !name.isEmpty else { return PlayerReport(state: state, track: nil) }
        let persistent = string(info["PersistentID"])
        let identity = persistent.isEmpty ? [name, artist, album].joined(separator: "|") : persistent
        let store = string(info["Store URL"])
        return PlayerReport(
            state: state,
            track: SongTrack(
                player: .appleMusic, identity: identity, name: name, artist: artist, album: album,
                storeURL: store.isEmpty ? nil : store
            ),
            duration: number(info["Total Time"]).flatMap { $0 > 0 ? $0 / 1000 : nil }
        )
    }

    /// What `SongScripts.stateScript` prints: the state on the first line,
    /// then the song's id, name, artist, album, its cover link (Spotify's;
    /// empty for Apple Music), how far into it it is and its length, both in
    /// seconds, one to a line.
    public static func fromScript(_ output: String, player: MusicPlayer) -> PlayerReport? {
        var lines = output.components(separatedBy: "\n")
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard let first = lines.first, let state = PlayerState(word: first) else { return nil }
        guard lines.count >= 5 else { return PlayerReport(state: state, track: nil) }
        let id = lines[1], name = lines[2], artist = lines[3], album = lines[4]
        let artwork = lines.count > 5 ? lines[5] : ""
        let position = lines.count > 6 ? seconds(lines[6]) : nil
        let duration = lines.count > 7 ? seconds(lines[7]).flatMap { $0 > 0 ? $0 : nil } : nil
        switch player {
        case .spotify:
            if id.hasPrefix("spotify:ad:") { return PlayerReport(state: state, track: nil, isAd: true) }
            guard !id.isEmpty || !name.isEmpty else { return PlayerReport(state: state, track: nil) }
            return PlayerReport(
                state: state,
                track: SongTrack(
                    player: .spotify, identity: id.isEmpty ? [name, artist, album].joined(separator: "|") : id,
                    name: name, artist: artist, album: album,
                    spotifyID: id.isEmpty ? nil : id,
                    artworkURL: artwork.hasPrefix("https://") ? artwork : nil
                ),
                position: position, duration: duration
            )
        case .appleMusic:
            guard !name.isEmpty else { return PlayerReport(state: state, track: nil) }
            let persistent = notificationPersistentID(id)
            return PlayerReport(
                state: state,
                track: SongTrack(
                    player: .appleMusic,
                    identity: persistent.isEmpty ? [name, artist, album].joined(separator: "|") : persistent,
                    name: name, artist: artist, album: album
                ),
                position: position, duration: duration
            )
        case .browser:
            // No script is ever run for one.
            return nil
        }
    }

    /// A number of seconds as AppleScript writes it, which follows the Mac's
    /// own way of writing a decimal ("12,5" in many languages).
    static func seconds(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    /// A number from a notification, as a number or as text.
    static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return seconds(text)
        default: return nil
        }
    }

    /// AppleScript writes Apple Music's persistent id in hexadecimal
    /// ("A1B2C3D4E5F60718"); the notification carries the same 64 bits as a
    /// signed number. Turned into the notification's form, so a song asked
    /// about and then heard of is one song.
    static func notificationPersistentID(_ text: String) -> String {
        guard text.count == 16, let bits = UInt64(text, radix: 16) else { return text }
        return String(Int64(bitPattern: bits))
    }

    /// A notification's value as text. Apple Music's persistent id arrives as
    /// a number, sometimes a negative one.
    static func string(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        case nil: return ""
        default: return String(describing: value!)
        }
    }
}

/// Which song is on screen, of what the music apps have said.
///
/// The rules are Wallper's Media Sync's, which the owner asked for exactly:
/// the app playing wins, and with two playing, the one that started last; a
/// pause keeps the song's colours on screen; an app that quits takes its song
/// away. A song only paused is shown when nothing is on screen yet only right
/// after Match the Song starts (`initial`), so a paused app noticed later
/// does not push its old song over the person's own wallpaper.
public struct SongFollower: Equatable, Sendable {
    public struct Player: Equatable, Sendable {
        public var state: PlayerState
        /// Its newest song. An advert keeps the song before it.
        public var track: SongTrack?
        /// When it last started playing, or changed song while playing.
        public var startedAt: Date
    }

    public private(set) var players: [MusicPlayer: Player] = [:]
    public private(set) var allowed: Set<MusicPlayer>
    /// The song on screen, or nil for the person's own wallpaper.
    public private(set) var showing: SongTrack?

    public init(allowed: Set<MusicPlayer>) {
        self.allowed = allowed
    }

    /// Whether the app showing its song is playing it.
    public var showingState: PlayerState? {
        showing.flatMap { players[$0.player]?.state }
    }

    /// Something an app said. True when a different song is on screen now;
    /// a play or a pause of the same song is read from `showingState`.
    @discardableResult
    public mutating func report(
        _ report: PlayerReport, from player: MusicPlayer, at now: Date, initial: Bool = false
    ) -> Bool {
        var known = players[player] ?? Player(state: .stopped, track: nil, startedAt: .distantPast)
        let wasPlaying = known.state == .playing
        if !report.isAd {
            let changed = report.track.map { $0.identity != known.track?.identity } ?? false
            if report.state == .playing, !wasPlaying || changed { known.startedAt = now }
            if var track = report.track {
                // The same song told twice keeps what only one telling had:
                // AppleScript gives Spotify's cover link, the notification
                // does not.
                if let old = known.track, old.identity == track.identity {
                    track.artworkURL = track.artworkURL ?? old.artworkURL
                    track.storeURL = track.storeURL ?? old.storeURL
                    track.spotifyID = track.spotifyID ?? old.spotifyID
                }
                known.track = track
            }
        } else if report.state == .playing, !wasPlaying {
            known.startedAt = now
        }
        known.state = report.state
        players[player] = known
        return choose(initial: initial)
    }

    /// The app quit. True when the song on screen changed.
    @discardableResult
    public mutating func quit(_ player: MusicPlayer) -> Bool {
        players[player] = nil
        return choose(initial: false)
    }

    /// Settings changed which apps to listen to. True when the song on screen
    /// changed.
    @discardableResult
    public mutating func allow(_ players: Set<MusicPlayer>) -> Bool {
        allowed = players
        return choose(initial: false)
    }

    /// Back to nothing known, for Match the Song turning off.
    public mutating func reset() {
        players = [:]
        showing = nil
    }

    private mutating func choose(initial: Bool) -> Bool {
        let before = showing
        let usable = players.filter { allowed.contains($0.key) && $0.value.track != nil }
        // Ties (two apps asked at the same moment) go to the order of
        // `MusicPlayer.allCases`, so the answer never depends on a dictionary.
        func earlier(_ a: (key: MusicPlayer, value: Player), _ b: (key: MusicPlayer, value: Player)) -> Bool {
            if a.value.startedAt != b.value.startedAt { return a.value.startedAt < b.value.startedAt }
            let order = MusicPlayer.allCases
            return order.firstIndex(of: a.key)! > order.firstIndex(of: b.key)!
        }
        if let playing = usable.filter({ $0.value.state == .playing }).max(by: earlier) {
            showing = playing.value.track
        } else if let current = showing, let same = usable[current.player] {
            // Paused or stopped: its colours stay, with its newest song.
            showing = same.track
        } else if initial, let paused = usable.max(by: earlier) {
            showing = paused.value.track
        } else {
            showing = nil
        }
        // The same song with more said about it is not a new song.
        return showing?.cacheIdentity != before?.cacheIdentity
    }
}
