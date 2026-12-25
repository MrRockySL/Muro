import AppKit
import MuroKit
import os

/// Match the Song (6.4): while Apple Music, Spotify or any other music app
/// plays, the desktop, the lock screen and the screen saver each show the song in a
/// look of their own (owner, 2026-12-17): its colours, its cover, a record
/// turning, its words lighting up as they are sung, and eleven more. It
/// changes with the song.
///
/// It works the way Wallper's Media Sync does, which the owner asked for
/// exactly (2026-12-17): off until it is turned on in Settings; the app
/// playing wins, and with two playing, the one that started last; a pause
/// keeps the song on screen; the person's own live wallpaper comes back when
/// Match the Song is turned off or the music app quits, not when a song
/// stops; the menu bar's back and next change the song; and whatever the
/// person picks by hand while a song shows wins.
///
/// What it listens to has two switches (owner, 2026-12-23): one for Apple
/// Music, Spotify, YouTube Music and the other music apps together, on, and
/// one for every other site in a browser, off, since most people never use
/// that one. From a browser only songs count, never an ordinary video
/// (`BrowserMusic`).
///
/// Each place has its own switch and its own look, in any mix. All three off
/// is Match the Song off; turning it on with none on turns the desktop on.
///
/// What it does here is follow the music, keep track of how far into the
/// song it is, find the song's words and make the videos. What goes on
/// screen, and putting the person's own back, is `AppStore`'s (the "Match the
/// Song" part of Store.swift), told through `onChange` and `onWords`.
///
/// Nothing runs while it is off: no notification is listened to and no
/// script is run.
@MainActor
final class SongMatching: ObservableObject {
    static let shared = SongMatching()

    /// Its settings, kept on this Mac alone, like Muro's other playback
    /// settings.
    enum Key {
        static let enabled = "songMatch.enabled"
        static let desktop = "songMatch.place.desktop"
        /// Kept from before each place had its own switch: the lock screen's
        /// switch is the old "Lock Screen and Screen Saver" one, so a person
        /// who had it on keeps the song there.
        static let lockScreen = "songMatch.lockScreen"
        static let screenSaver = "songMatch.place.screenSaver"
        static let musicApps = "songMatch.musicApps"
        static let browsers = "songMatch.browsers"
        /// How fast this Mac makes a song's video (`SongMakingSpeed`).
        static let makingSpeed = "songMatch.makingSpeed"

        static func on(_ place: SongPlace) -> String {
            switch place {
            case .desktop: return desktop
            case .lockScreen: return lockScreen
            case .screenSaver: return screenSaver
            }
        }

        static func look(_ place: SongPlace) -> String { "songMatch.look." + place.rawValue }
    }

    /// Every song's id on the lock screen starts with this, so nothing ever
    /// takes one for a live wallpaper of the Library.
    nonisolated static let idPrefix = "song-"

    /// The mesh the colours are drawn with, and the colour tag that keeps
    /// the video the colours it was made with, need macOS 15.
    static var isSupported: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    /// What a place has of the song: its picture at once, then its videos.
    struct PlaceVideo: Equatable {
        let look: SongLook
        let variant: SongLookVariant
        /// The name of its files. Colors keeps the name of the song's colours
        /// (`SongPalette.key`), so two songs from one album share it; every
        /// other look is one song's.
        let key: String
        let video: URL
        /// The first frame of `video`, kept as a picture file.
        let still: URL
        /// What plays now: the quick video while `video` is being made, then
        /// `video` itself. Nil while the song stands on the screens as
        /// `picture`.
        var playing: URL?
        /// Drawn as soon as the song's cover is known, for the desktop only,
        /// and there until something plays.
        var picture: SongPicture?
        let size: SongLookSize
        let fps: Int
        let seconds: Int

        /// The full loop is made. Only then does the song go on the lock
        /// screen and the screen saver, which keep the file they are given.
        var isMade: Bool { playing == video }

        var id: String { SongMatching.idPrefix + key }

        /// What the engine is handed.
        var part: SongScene.Part { SongScene.Part(video: playing, picture: picture) }

        /// What the lock screen is handed, which takes a live wallpaper's
        /// record.
        func entry(for track: SongTrack) -> WallpaperEntry {
            let bytes = (try? video.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return WallpaperEntry(
                id: id,
                title: track.name.isEmpty ? "Match the Song" : track.name,
                category: "Song",
                file: video.path,
                thumbnail: still.path,
                width: size.width,
                height: size.height,
                fps: Double(fps),
                duration: Double(seconds),
                sizeBytes: bytes,
                hasSound: false
            )
        }
    }

    /// The song on screen, and what each place has of it. The lock screen
    /// and the screen saver keep what they show until their video is made;
    /// the desktop has the song's picture until then.
    struct Showing: Equatable {
        let track: SongTrack
        var places: [SongPlace: PlaceVideo]
        /// The same for each screen shaped unlike the main one, so no screen
        /// is filled by a video cut at its edges (the corner of Ambient, the
        /// cover of Split).
        var desktopShapes: [SongLookSize: PlaceVideo] = [:]

        /// A picture of the song, for the menu bar.
        var still: URL? { (places[.desktop] ?? places[.lockScreen] ?? places[.screenSaver])?.still }

        /// What the desktops show, or nil with no look on the desktop.
        var scene: SongScene? {
            guard let main = places[.desktop] else { return nil }
            return SongScene(
                main: main.part, shapes: desktopShapes.mapValues(\.part), loopSeconds: TimeInterval(main.seconds)
            )
        }
    }

    @Published private(set) var isOn: Bool
    @Published private(set) var placeOn: [SongPlace: Bool]
    @Published private(set) var looks: [SongPlace: SongLook]
    /// It follows Apple Music, Spotify, YouTube Music and other music apps.
    @Published private(set) var followsMusicApps: Bool
    /// It follows songs on every other site in a browser.
    @Published private(set) var followsBrowsers: Bool
    /// The song on screen, or nil for the person's own live wallpaper.
    @Published private(set) var showing: Showing?
    /// Whether the app of the song on screen plays it, for the menu bar's
    /// play and pause button.
    @Published private(set) var playerState: PlayerState?
    /// Whether the song on screen has a next and a previous one: a single
    /// video on a page has not.
    @Published private(set) var canSkip = true
    /// The words of `wordsTrack`, while a look with words is chosen
    /// somewhere or the Looks panel is open.
    @Published private(set) var words: SongWords?
    private(set) var wordsTrack: String?
    /// The song's length when they were looked for.
    private var wordsSeconds: Double?
    /// How far into `clockTrack` it is.
    @Published private(set) var clock: SongClock?
    private(set) var clockTrack: String?
    /// The covers heard lately, for the Cover Wall.
    @Published private(set) var wall: [NSImage] = []
    /// Bumped when the song the Looks panel draws changes.
    @Published private(set) var artVersion = 0
    private var artBox: Any?
    /// The song the Looks panel draws, or nil for Muro's sample song.
    @Published private(set) var artTrack: SongTrack?

    /// The song the Looks panel draws: the one playing, or the last one
    /// heard, or none yet.
    @available(macOS 15, *)
    var art: SongArt? { artBox as? SongArt }

    /// Told whenever what should be on screen changes. `AppStore` makes it so.
    var onChange: (() -> Void)?
    /// Told when the words, or how far into the song it is, change.
    var onWords: (() -> Void)?
    /// The places that are on and that this Mac can show a song on: the
    /// lock screen needs Muro's lock screen to be possible, and where macOS
    /// keeps the screen saver on the lock screen's key, it shows the lock
    /// screen's look. Set by `AppStore`.
    var placesPossible: (() -> Set<SongPlace>)?
    /// How far into its loop the song on the desktop is, nil with none
    /// there: a new song's picture shows that moment, and its videos go on
    /// from it. Set at launch, from the engine.
    var desktopTime: (() -> TimeInterval?)?

    /// The Looks panel is open: the song's words and the covers of the
    /// Cover Wall are kept ready for its previews.
    var panelOpen = false {
        didSet { if panelOpen, !oldValue { readyForPanel() } }
    }

    private let defaults = UserDefaults.standard
    private var follower: SongFollower
    private let cache = SongCache()
    private let lookCache = SongCache(folder: SongCache.defaultFolder.appendingPathComponent("Looks", isDirectory: true), maxVideos: 24)
    private let covers = SongCoverStore()
    private let lyrics = SongLyricsCache()
    private var listener: Listener?
    private let browser = BrowserMusic()
    /// Bumped for every song asked for. The videos of a song skipped while
    /// they were being made are dropped.
    private var generation = 0
    private var making: Task<Void, Never>?
    private var finding: Task<Void, Never>?
    private var positionTimer: Timer?
    /// How far into each app's newest song it is, and each song's length,
    /// by `SongTrack.cacheIdentity`.
    private var clocks: [String: SongClock] = [:]
    private var durations: [String: Double] = [:]
    /// How fast this Mac makes a song's video, learned from each one made,
    /// so a quick video lasts as long as its loop's making and no longer.
    private var speed: SongMakingSpeed

    private init() {
        defaults.register(defaults: [
            Key.enabled: false, Key.desktop: true, Key.lockScreen: true, Key.musicApps: true, Key.browsers: false,
        ])
        // The screen saver was on the lock screen's switch before.
        if defaults.object(forKey: Key.screenSaver) == nil {
            defaults.set(defaults.bool(forKey: Key.lockScreen), forKey: Key.screenSaver)
        }
        isOn = Self.isSupported && defaults.bool(forKey: Key.enabled)
        var on: [SongPlace: Bool] = [:]
        var picked: [SongPlace: SongLook] = [:]
        for place in SongPlace.allCases {
            on[place] = defaults.bool(forKey: Key.on(place))
            picked[place] = defaults.string(forKey: Key.look(place)).flatMap(SongLook.init(rawValue:)) ?? .colors
        }
        placeOn = on
        looks = picked
        let musicApps = defaults.bool(forKey: Key.musicApps), browsers = defaults.bool(forKey: Key.browsers)
        followsMusicApps = musicApps
        followsBrowsers = browsers
        follower = SongFollower(allowed: Self.players(musicApps: musicApps, browsers: browsers))
        speed = defaults.data(forKey: Key.makingSpeed)
            .flatMap { try? JSONDecoder().decode(SongMakingSpeed.self, from: $0) } ?? .assumed
        browser.onReport = { [weak self] report, initial in self?.heard(report, from: .browser, initial: initial) }
        browser.onGone = { [weak self] in self?.quit(.browser) }
    }

    /// Once, at launch, after `AppStore` has set `onChange`. Asks the apps
    /// what they play only where the person has already allowed it: a
    /// question from macOS at launch would come out of nowhere.
    func start() {
        // Left by a Muro that quit while a song's video was being made.
        cache.removeLeftovers()
        lookCache.removeLeftovers()
        guard isOn else { return }
        listen()
        askWhatIsPlaying(mayAsk: false)
        browser.listen(musicApps: followsMusicApps, browsers: followsBrowsers, fresh: true)
    }

    /// Before Muro quits: nothing more is made.
    func stop() {
        making?.cancel()
        finding?.cancel()
        positionTimer?.invalidate()
        listener = nil
        browser.onGone = nil
        browser.stop()
    }

    // MARK: - Settings

    func isOn(_ place: SongPlace) -> Bool { isOn && placeOn[place] == true }
    func look(_ place: SongPlace) -> SongLook { looks[place] ?? .colors }

    /// Turned on in Settings, the apps are asked what they play at once, and
    /// macOS asks the person, the first time, whether Muro may control them.
    /// Turned on with every place off, the desktop turns on.
    func setOn(_ on: Bool) {
        let on = on && Self.isSupported
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Key.enabled)
        if on {
            if !SongPlace.allCases.contains(where: { placeOn[$0] == true }) { setPlaceFlag(.desktop, true) }
            listen()
            askWhatIsPlaying(mayAsk: true)
            browser.listen(musicApps: followsMusicApps, browsers: followsBrowsers, fresh: true)
        } else {
            listener = nil
            browser.stop()
            follower.reset()
            songChanged()
        }
    }

    /// A place's own switch. Turning one on turns Match the Song on; turning
    /// the last one off turns it off.
    func setPlace(_ place: SongPlace, on: Bool) {
        guard placeOn[place] != on || (on && !isOn) else { return }
        setPlaceFlag(place, on)
        if on, !isOn {
            setOn(true)
            return
        }
        if !on, !SongPlace.allCases.contains(where: { placeOn[$0] == true }) {
            setOn(false)
            return
        }
        refresh()
    }

    /// A look chosen for a place, in the Looks panel: the place turns on, and
    /// Match the Song with it.
    func setLook(_ look: SongLook, for place: SongPlace) {
        let changed = looks[place] != look
        looks[place] = look
        defaults.set(look.rawValue, forKey: Key.look(place))
        if placeOn[place] != true || !isOn {
            setPlace(place, on: true)
        } else if changed {
            refresh()
        }
    }

    private func setPlaceFlag(_ place: SongPlace, _ on: Bool) {
        placeOn[place] = on
        defaults.set(on, forKey: Key.on(place))
    }

    /// The lock screen part could not be set: its switch, and the screen
    /// saver's where they share macOS's key, turn off.
    func turnOff(_ places: [SongPlace]) {
        for place in places where placeOn[place] == true { setPlaceFlag(place, false) }
        if !SongPlace.allCases.contains(where: { placeOn[$0] == true }) {
            setOn(false)
        } else {
            refresh()
        }
    }

    /// Apple Music, Spotify, YouTube Music and every other music app, on one
    /// switch.
    func setFollowsMusicApps(_ on: Bool) {
        guard on != followsMusicApps else { return }
        followsMusicApps = on
        defaults.set(on, forKey: Key.musicApps)
        listenAgain()
        if on, isOn { askWhatIsPlaying(mayAsk: true) }
    }

    /// Songs on every other site in a browser.
    func setFollowsBrowsers(_ on: Bool) {
        guard on != followsBrowsers else { return }
        followsBrowsers = on
        defaults.set(on, forKey: Key.browsers)
        listenAgain()
    }

    private func listenAgain() {
        if follower.allow(Self.players(musicApps: followsMusicApps, browsers: followsBrowsers)) { songChanged() }
        if isOn { browser.listen(musicApps: followsMusicApps, browsers: followsBrowsers) }
    }

    private static func players(musicApps: Bool, browsers: Bool) -> Set<MusicPlayer> {
        var players: Set<MusicPlayer> = musicApps ? Set(MusicPlayer.apps) : []
        if musicApps || browsers { players.insert(.browser) }
        return players
    }

    /// The places a song goes on now.
    var placesWanted: Set<SongPlace> {
        guard isOn else { return [] }
        let possible = placesPossible?() ?? Set(SongPlace.allCases)
        return Set(SongPlace.allCases.filter { placeOn[$0] == true && possible.contains($0) })
    }

    /// A look with words is chosen for a place a song goes on.
    private var wordsWanted: Bool {
        placesWanted.contains { look($0).showsWords }
    }

    // MARK: - The menu bar's buttons

    /// Back, play or pause, and next, sent to the app whose song is on
    /// screen. A "no" from the person, now or before, is said in an alert
    /// that tells them where to change it.
    func control(_ control: SongScripts.Control) {
        guard let track = showing?.track else { return }
        let player = track.player
        if player == .browser {
            browser.press(control, for: track, playing: playerState == .playing)
            return
        }
        Task {
            let result = await SongScripts.run(SongScripts.controlScript(player, control))
            if case .failure(.notAllowed) = result {
                AppStore.shared.applyError = L("Muro is not allowed to control %@. Allow it in System Settings > Privacy & Security > Automation.", player.name)
            }
        }
    }

    // MARK: - Following the music

    private func listen() {
        guard listener == nil else { return }
        listener = Listener { [weak self] report, player in
            self?.heard(report, from: player)
        } quit: { [weak self] player in
            self?.quit(player)
        }
    }

    private func heard(_ report: PlayerReport, from player: MusicPlayer, initial: Bool = false) {
        guard isOn else { return }
        let changed = follower.report(report, from: player, at: Date(), initial: initial)
        if changed { playerState = follower.showingState }
        noteTime(report, from: player)
        noteSkips()
        if changed {
            songChanged()
        } else {
            playerState = follower.showingState
            keepPositionInStep()
            // An advert before it, or a page still loading, had another
            // length.
            if player == .browser, let track = follower.showing, track.player == .browser { findWords(for: track) }
        }
    }

    private func noteSkips() {
        let can = follower.showing?.player != .browser || browser.skips
        if can != canSkip { canSkip = can }
    }

    private func quit(_ player: MusicPlayer) {
        guard isOn else { return }
        if follower.quit(player) { songChanged() } else { playerState = follower.showingState }
        noteSkips()
    }

    /// What the apps play right now, for a Match the Song just turned on:
    /// their notifications only say what changes.
    private func askWhatIsPlaying(mayAsk: Bool) {
        guard followsMusicApps else { return }
        for player in MusicPlayer.apps { ask(player, mayAsk: mayAsk) }
    }

    private func ask(_ player: MusicPlayer, mayAsk: Bool) {
        // Only an app that is open: asking one that is not would open it.
        guard isRunning(player) else { return }
        guard mayAsk || SongScripts.isAllowed(player) else { return }
        Task {
            guard case .success(let output) = await SongScripts.run(SongScripts.stateScript(player)),
                  let report = PlayerReports.fromScript(output, player: player),
                  isOn, followsMusicApps
            else { return }
            heard(report, from: player, initial: true)
        }
    }

    private func isRunning(_ player: MusicPlayer) -> Bool {
        guard let app = player.bundleID else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty
    }

    // MARK: - How far into the song

    /// What a report says about the time: the song's length, and how far into
    /// it it is. Apple Music's notifications do not say how far, so a song it
    /// starts is at its start, a pause stops the clock where it has the song,
    /// and Muro asks the app itself where it can.
    private func noteTime(_ report: PlayerReport, from player: MusicPlayer) {
        guard !report.isAd, let track = report.track else { return }
        let identity = track.cacheIdentity
        if let seconds = report.duration { durations[identity] = seconds }
        let now = Date()
        let playing = report.state == .playing
        if let position = report.position {
            clocks[identity] = SongClock(position: position, at: now, playing: playing, rate: report.rate)
        } else if let old = clocks[identity] {
            if old.playing != playing {
                clocks[identity] = SongClock(position: old.position(at: now), at: now, playing: playing, rate: old.rate)
            }
        } else {
            clocks[identity] = SongClock(position: 0, at: now, playing: playing)
        }
        // One song an app, and none of an app that quit long ago.
        if clocks.count > 6 {
            let keep = Set(follower.players.values.compactMap { $0.track?.cacheIdentity })
            clocks = clocks.filter { keep.contains($0.key) }
            durations = durations.filter { keep.contains($0.key) }
        }
        if report.position == nil { askPosition(player, for: identity) }
        publishClock()
    }

    /// The clock of the song on screen, told on only when it moved: two
    /// readings a moment apart that agree change nothing.
    private func publishClock() {
        let identity = follower.showing?.cacheIdentity
        let new = identity.flatMap { clocks[$0] }
        if identity == clockTrack, let new, let clock, clock.playing == new.playing, clock.rate == new.rate,
           abs(clock.position(at: new.at) - new.position) < 0.25 { return }
        if identity == clockTrack, new == nil, clock == nil { return }
        clock = new
        clockTrack = identity
        onWords?()
    }

    /// Asks the app how far into the song it is, where the person allowed
    /// Muro to control it, and only while some look shows the words.
    private func askPosition(_ player: MusicPlayer, for identity: String) {
        guard wordsWanted || panelOpen, isRunning(player), SongScripts.isAllowed(player) else { return }
        Task {
            guard let position = await SongPosition.ask(player), let old = clocks[identity] else { return }
            clocks[identity] = SongClock(position: position, at: Date(), playing: old.playing)
            publishClock()
        }
    }

    /// While a look shows the words of a song playing, the app is asked how
    /// far into it it is every five seconds, so a seek in it is followed. Not
    /// otherwise: no look needs it. A browser says so itself when it moves.
    private func keepPositionInStep() {
        let wanted = (wordsWanted || panelOpen) && follower.showingState == .playing && showing != nil
            && follower.showing?.player != .browser
        if !wanted {
            positionTimer?.invalidate()
            positionTimer = nil
            return
        }
        guard positionTimer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let track = self.follower.showing else { return }
                self.askPosition(track.player, for: track.cacheIdentity)
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        positionTimer = timer
    }

    // MARK: - The song's words

    /// Finds the words of the song on screen when some look shows them: kept
    /// on this Mac from the last time, or asked of LRCLIB.
    private func findWords(for track: SongTrack) {
        let identity = track.cacheIdentity
        guard wordsWanted || panelOpen else { return }
        let seconds = durations[identity]
        // A browser's words are for one length of the song.
        let isBrowser = track.player == .browser
        let isAnotherLength = isBrowser && abs((seconds ?? 0) - (wordsSeconds ?? 0)) > 3
        guard wordsTrack != identity || isAnotherLength || words == nil else { return }
        finding?.cancel()
        wordsTrack = identity
        wordsSeconds = seconds
        let key = isBrowser ? identity + "|\(Int((seconds ?? 0).rounded()))" : identity
        if let kept = lyrics.words(for: key) {
            words = kept
            onWords?()
            return
        }
        words = .finding
        onWords?()
        let agent = SongLyrics.userAgent(version: AppStore.appVersion)
        finding = Task { [weak self] in
            let found = await SongLyrics.find(
                title: track.name, artist: track.artist, album: track.album, duration: seconds, agent: agent,
                sameLength: isBrowser
            )
            guard let self, !Task.isCancelled, self.wordsTrack == identity else { return }
            if let found { self.lyrics.save(found, for: key) }
            self.words = found ?? .missing
            self.onWords?()
        }
    }

    // MARK: - Making a song's videos

    private func songChanged() {
        generation += 1
        let token = generation
        making?.cancel()
        playerState = follower.showingState
        guard let track = follower.showing else {
            making = nil
            finding?.cancel()
            positionTimer?.invalidate()
            positionTimer = nil
            set(nil)
            return
        }
        findWords(for: track)
        publishClock()
        making = Task { [weak self] in await self?.prepare(track, token: token) }
        keepPositionInStep()
    }

    /// The places or their looks changed: what is missing is made, what is
    /// on screen stays until its replacement is ready.
    private func refresh() {
        guard isOn, let track = follower.showing else {
            onChange?()
            return
        }
        generation += 1
        let token = generation
        making?.cancel()
        if var current = showing {
            let wanted = placesWanted
            current.places = current.places.filter { wanted.contains($0.key) }
            if current != showing {
                showing = current
            }
        }
        onChange?()
        findWords(for: track)
        keepPositionInStep()
        making = Task { [weak self] in await self?.prepare(track, token: token) }
    }

    /// What one place shows of a song.
    private struct Plan: Equatable {
        let look: SongLook
        let variant: SongLookVariant
        let key: String
        let size: SongLookSize
    }

    @available(macOS 15, *)
    private func plan(_ place: SongPlace, song: String, colourKey: String, hasCover: Bool, size: SongLookSize) -> Plan {
        // A look that draws the cover needs it: without one (no connection,
        // or a song no store knows), the song's colours.
        let look = hasCover ? look(place) : .colors
        let variant = look.variant(for: place)
        // Each name carries how its loop was made, so a change there makes
        // the videos again (`SongVideoMaker.loopVersion`).
        let version = SongVideoMaker.loopVersion
        guard look != .colors else {
            return Plan(look: .colors, variant: .full, key: "\(colourKey)-\(version)",
                        size: SongLookSize(width: SongMotion.width, height: SongMotion.height))
        }
        let name = [song, look.rawValue, variant.rawValue, "\(size.width)x\(size.height)", "\(version)"]
            .joined(separator: "|")
        return Plan(look: look, variant: variant, key: "look-" + SongCovers.fileName(name), size: size)
    }

    private func store(for look: SongLook) -> SongCache { look == .colors ? cache : lookCache }

    /// What a place has of `plan`: its full loop, `quick` while the loop is
    /// being made, or `picture` before anything plays.
    private func placeVideo(_ plan: Plan, quick: URL? = nil, picture: SongPicture? = nil) -> PlaceVideo {
        let files = store(for: plan.look)
        let video = files.video(for: plan.key)
        return PlaceVideo(
            look: plan.look, variant: plan.variant, key: plan.key, video: video, still: files.still(for: plan.key),
            playing: picture == nil ? quick ?? video : nil, picture: picture,
            size: plan.size, fps: Self.fps(of: plan), seconds: plan.look.loopSeconds
        )
    }

    private static func fps(of plan: Plan) -> Int {
        plan.look == .colors ? SongMotion.framesPerSecond : plan.look.framesPerSecond
    }

    /// The song's cover and colours, then its picture on the desktop at
    /// once, then each place's video, made once: the desktop's first (a
    /// quick one, then the full loop), then the lock screen's and the screen
    /// saver's.
    private func prepare(_ track: SongTrack, token: Int) async {
        guard #available(macOS 15, *) else { return }
        let identity = track.cacheIdentity
        let places = placesWanted
        let needsCover = places.contains { look($0) != .colors } || panelOpen
        var colours = cache.colours(forSong: identity)
        var cover = needsCover ? covers.cover(for: identity) : nil
        // The browser's own small picture, for a song Apple's search does
        // not know. It is not kept: the next time the song plays its cover
        // may be found.
        var isSmall = false
        if colours == nil || (needsCover && cover == nil) {
            let known = colours
            let late = Task { [weak self] in await self?.showWithoutCover(track, colours: known, token: token) }
            defer { late.cancel() }
            if let fetched = await SongCovers.cover(for: track) {
                cover = fetched
                covers.keep(fetched, for: identity)
            } else if track.player == .browser, let own = await browser.cover(of: track) {
                cover = own
                isSmall = true
            }
            guard token == generation else { return }
        }
        if colours == nil, let cover {
            colours = SongPalette.quantized(SongPalette.colours(from: cover))
            if let colours { cache.remember(colours, forSong: identity) }
        }
        covers.rememberLast(track)
        // No cover found: the deep blue the demo used for a song without
        // one. Not remembered, so the real colours come the next time it
        // plays with a connection.
        let palette = colours ?? SongPalette.quantized(SongPalette.midnight)
        let colourKey = SongPalette.key(for: palette)
        var art: SongArt?
        if let cover {
            let made = SongArt(identity: identity, title: track.name, artist: track.artist, cover: cover, colours: palette)
            art = made
            artBox = made
            artTrack = track
            artVersion += 1
        }
        let sizes = Self.lookSizes()
        let song = isSmall ? identity + "|small" : identity
        var plans: [SongPlace: Plan] = [:]
        for place in places {
            plans[place] = plan(place, song: song, colourKey: colourKey, hasCover: art != nil, size: sizes[0])
        }
        // A look of the cover is made again for each other screen shape on
        // the desktop. The colours fill any shape as they are.
        var shapePlans: [SongLookSize: Plan] = [:]
        if let main = plans[.desktop], main.look != .colors {
            for other in sizes.dropFirst() {
                shapePlans[other] = plan(.desktop, song: song, colourKey: colourKey, hasCover: true, size: other)
            }
        }
        if plans.values.contains(where: { $0.look == .coverWall }) || panelOpen { loadWall() }

        let isCancelled: @MainActor () -> Bool = { [weak self] in self?.generation != token || self?.isOn != true }
        // Begin from what shows of this song already, so a look changed on
        // one place leaves the others alone; a new song begins empty.
        var shown = showing?.track.cacheIdentity == identity ? showing! : Showing(track: track, places: [:])
        shown.places = shown.places.filter { plans[$0.key] != nil }
        for (place, plan) in plans where shown.places[place]?.key != plan.key || shown.places[place]?.isMade != true {
            if store(for: plan.look).has(plan.key) { shown.places[place] = placeVideo(plan) }
        }
        shown.desktopShapes = shown.desktopShapes.filter { shapePlans[$0.key]?.key == $0.value.key }
        for (shape, plan) in shapePlans where shown.desktopShapes[shape]?.isMade != true && store(for: plan.look).has(plan.key) {
            shown.desktopShapes[shape] = placeVideo(plan)
        }
        // Whatever has no video yet is on the desktop as a picture first. It
        // needs only the Mac's drawing, where a video needs the encoder that
        // every app shares: the song's cover is there whether its video takes
        // a second or another app holds the encoder for minutes.
        if let plan = plans[.desktop], shown.places[.desktop]?.key != plan.key {
            if let picture = await picture(of: plan, art: art, palette: palette, isMain: true) {
                shown.places[.desktop] = placeVideo(plan, picture: picture)
            }
            if isCancelled() { return }
        }
        for (shape, plan) in shapePlans where shown.desktopShapes[shape] == nil {
            if let picture = await picture(of: plan, art: art, palette: palette, isMain: false) {
                shown.desktopShapes[shape] = placeVideo(plan, picture: picture)
            }
            if isCancelled() { return }
        }
        let desktopReady = plans[.desktop] == nil || shown.places[.desktop]?.key == plans[.desktop]?.key
        if desktopReady, showing?.track.cacheIdentity == identity || !shown.places.isEmpty { set(shown) }

        do {
            // The desktop: a quick video first, so the picture begins to move
            // within about a second, then the full loop, which takes over
            // from it at the same moment. The quick video plays as smoothly
            // as the loop: its own frames a second, from the frame the
            // picture shows, for as long as the loop takes to make
            // (`SongQuickWindow`).
            if let plan = plans[.desktop], shown.places[.desktop]?.key != plan.key || shown.places[.desktop]?.isMade != true {
                let files = store(for: plan.look)
                let now = shown.places[.desktop].flatMap { $0.key == plan.key ? $0 : nil }
                if !files.has(plan.key), now?.playing == nil, let window = SongMaking.quickWindow(
                    from: now?.picture?.frame ?? frameOnScreen(for: plan), loopSeconds: plan.look.loopSeconds,
                    fps: Self.fps(of: plan), pixels: plan.size.width * plan.size.height, speed: speed
                ) {
                    let quick = files.quickVideo(for: plan.key, from: window.firstFrame)
                    // Not tried again: the loop is next, and does the same.
                    if try await make(plan, art: art, palette: palette, video: quick, still: nil, window: window,
                                      pace: .waitedFor, pauses: [], isCancelled: isCancelled) {
                        shown.places[.desktop] = placeVideo(plan, quick: quick)
                        set(shown)
                    }
                }
                if let loop = try await loop(plan, art: art, palette: palette, pace: .waitedFor, isCancelled: isCancelled) {
                    shown.places[.desktop] = loop
                    set(shown)
                }
            }
            // Screens of other shapes: a full loop each, made next, while
            // they show their picture.
            for (shape, plan) in shapePlans.sorted(by: { $0.key.width * $0.key.height < $1.key.width * $1.key.height })
            where shown.desktopShapes[shape]?.isMade != true {
                if let loop = try await loop(plan, art: art, palette: palette, pace: .background, isCancelled: isCancelled) {
                    shown.desktopShapes[shape] = loop
                    set(shown)
                }
            }
            // The lock screen and the screen saver take only a full loop,
            // made in the background: they keep what they show until then.
            for place in [SongPlace.lockScreen, .screenSaver] {
                guard let plan = plans[place], shown.places[place]?.key != plan.key || shown.places[place]?.isMade != true
                else { continue }
                if let loop = try await loop(plan, art: art, palette: palette, pace: .background, isCancelled: isCancelled) {
                    shown.places[place] = loop
                    set(shown)
                }
            }
        } catch {
            // Another song, or none, by now.
            return
        }
        let inUse = Set(shown.places.values.map(\.key) + shown.desktopShapes.values.map(\.key))
        cache.prune(keeping: inUse)
        lookCache.prune(keeping: inUse)
    }

    /// How long the song before may stay on the desktop while a new song's
    /// cover is on its way.
    private static let coverWait = 2.5

    /// A bad connection can keep a cover away for many seconds. The desktop
    /// then shows the song as one without a cover, in colours alone, rather
    /// than the cover and the name of the song before. Its cover comes in
    /// when it is there.
    private func showWithoutCover(_ track: SongTrack, colours: [SIMD3<Float>]?, token: Int) async {
        guard #available(macOS 15, *) else { return }
        try? await Task.sleep(for: .seconds(Self.coverWait))
        guard !Task.isCancelled, token == generation, placesWanted.contains(.desktop), look(.desktop) != .colors,
              let showing, showing.track.cacheIdentity != track.cacheIdentity
        else { return }
        let palette = colours ?? SongPalette.quantized(SongPalette.midnight)
        let plan = plan(
            .desktop, song: track.cacheIdentity, colourKey: SongPalette.key(for: palette), hasCover: false,
            size: Self.lookSizes()[0]
        )
        guard let picture = await picture(of: plan, art: nil, palette: palette, isMain: true),
              !Task.isCancelled, token == generation
        else { return }
        Self.log.info("no cover yet, showing the song without one")
        set(Showing(track: track, places: [.desktop: placeVideo(plan, picture: picture)]))
    }

    /// The frame of `plan`'s loop the desktop is at, whatever song shows.
    private func frameOnScreen(for plan: Plan) -> Int {
        SongMaking.frame(at: desktopTime?(), loopSeconds: plan.look.loopSeconds, fps: Self.fps(of: plan))
    }

    /// `plan` drawn at the moment the desktop is at. With the main one goes
    /// the still of its first frame, which the desktop's own picture and the
    /// menu bar take as soon as the song shows. Nil when it cannot be drawn:
    /// the desktop then waits for its video, as it did before.
    @available(macOS 15, *)
    private func picture(
        of plan: Plan, art: SongArt?, palette: [SIMD3<Float>], isMain: Bool
    ) async -> SongPicture? {
        let began = Date()
        let frame = frameOnScreen(for: plan)
        let still = isMain ? missingStill(of: plan) : nil
        async let first = still == nil || frame == 0 ? nil : drawing(of: plan, art: art, palette: palette, frame: 0)
        guard let image = await drawing(of: plan, art: art, palette: palette, frame: frame) else {
            Self.log.error("could not draw \(plan.look.rawValue, privacy: .public)")
            return nil
        }
        if let still, let picture = frame == 0 ? image : await first {
            do {
                try await SongVideoMaker.keepStill(picture, at: still)
            } catch {
                Self.log.error("could not keep a song's still: \(error)")
            }
        }
        Self.log.info("""
            drew \(plan.look.rawValue, privacy: .public) \(plan.size.width)x\(plan.size.height) \
            at frame \(frame) in \(Date().timeIntervalSince(began), format: .fixed(precision: 2)) s
            """)
        return SongPicture(key: plan.key, frame: frame, fps: Self.fps(of: plan), image: image)
    }

    @available(macOS 15, *)
    private func drawing(of plan: Plan, art: SongArt?, palette: [SIMD3<Float>], frame: Int) async -> CGImage? {
        if plan.look == .colors { return await SongVideoMaker.picture(colours: palette, frame: frame) }
        guard let art else { return nil }
        return await SongVideoMaker.picture(
            look: plan.look, art: art, wall: wall, variant: plan.variant, size: plan.size, frame: frame
        )
    }

    /// Where `plan`'s still goes, when it is not there yet.
    private func missingStill(of plan: Plan) -> URL? {
        let still = store(for: plan.look).still(for: plan.key)
        return FileManager.default.fileExists(atPath: still.path) ? nil : still
    }

    /// `plan`'s full loop, made unless it is there already. Nil when it could
    /// not be made.
    @available(macOS 15, *)
    private func loop(
        _ plan: Plan, art: SongArt?, palette: [SIMD3<Float>], pace: SongVideoMaker.Pace,
        isCancelled: @escaping @MainActor () -> Bool
    ) async throws -> PlaceVideo? {
        let files = store(for: plan.look)
        if !files.has(plan.key) {
            guard try await make(plan, art: art, palette: palette, video: files.video(for: plan.key),
                                 still: missingStill(of: plan), pace: pace, isCancelled: isCancelled)
            else { return nil }
        }
        files.touch(plan.key)
        return placeVideo(plan)
    }

    /// Makes `plan`'s video: its full loop, or the part of it `window`
    /// holds. Learns from each how fast this Mac makes them.
    ///
    /// One that fails is tried again after each of `pauses`, in seconds: what
    /// was wrong is most often another app at the video encoder, and the
    /// song's picture is there meanwhile. False when every try failed. Throws
    /// only for a song that is no longer the one on screen.
    @available(macOS 15, *)
    private func make(
        _ plan: Plan, art: SongArt?, palette: [SIMD3<Float>], video: URL, still: URL?,
        window: SongQuickWindow? = nil, pace: SongVideoMaker.Pace, pauses: [Double] = [1, 5],
        isCancelled: @escaping @MainActor () -> Bool
    ) async throws -> Bool {
        let name = "\(plan.look.rawValue) \(plan.size.width)x\(plan.size.height) \(window == nil ? "loop" : "quick")"
        let frames = window?.frames ?? plan.look.loopSeconds * Self.fps(of: plan)
        for pause in pauses.map(Optional.some) + [nil] {
            do {
                let seconds: Double
                if plan.look == .colors {
                    seconds = try await SongVideoMaker.make(
                        colours: palette, video: video, still: still, window: window, pace: pace, isCancelled: isCancelled
                    )
                } else if let art {
                    seconds = try await SongVideoMaker.make(
                        look: plan.look, art: art, wall: wall, variant: plan.variant, size: plan.size,
                        video: video, still: still, window: window, pace: pace, isCancelled: isCancelled
                    )
                } else {
                    return false
                }
                Self.log.info("""
                    made \(name, privacy: .public) of \(frames) frames from \(window?.firstFrame ?? 0) \
                    in \(seconds, format: .fixed(precision: 2)) s
                    """)
                // Only what was made while it was waited for teaches the
                // speed: the gentler background makings are slower on purpose.
                if pace == .waitedFor {
                    speed.learn(seconds: seconds, frames: frames, pixels: plan.size.width * plan.size.height,
                                quick: window != nil)
                    if let data = try? JSONEncoder().encode(speed) { defaults.set(data, forKey: Key.makingSpeed) }
                }
                if isCancelled() { throw SongVideoMaker.Failure.cancelled }
                return true
            } catch {
                if isCancelled() { throw SongVideoMaker.Failure.cancelled }
                Self.log.error("could not make \(name, privacy: .public): \(error)")
                guard let pause else { break }
                try? await Task.sleep(for: .seconds(pause))
                if isCancelled() { throw SongVideoMaker.Failure.cancelled }
            }
        }
        return false
    }

    private static let log = Logger(subsystem: "com.mrrockysl.muro", category: "songs")

    /// The sizes looks are made at, each a screen's shape at its pixels up
    /// to 2560 wide (`SongLookSize`): the main screen's, then one for each
    /// other screen shape on the desktop (`SongLookSize.shapes`). The lock
    /// screen and the screen saver take the main one.
    static func lookSizes() -> [SongLookSize] {
        let screens = NSScreen.screens.map { SongLookSize.fitting($0.frame.size, scale: $0.backingScaleFactor) }
        let shapes = SongLookSize.shapes(of: screens)
        return shapes.isEmpty ? [SongLookSize(width: 1920, height: 1080)] : shapes
    }

    /// Settings or the Looks panel shows the looks: the song they draw (the
    /// one playing, else the last one heard, else Muro's sample song) and
    /// the Cover Wall's covers.
    func showArt() {
        guard #available(macOS 15, *) else { return }
        loadWall()
        if let track = follower.showing ?? covers.lastSong() {
            if art?.identity != track.cacheIdentity {
                Task { [weak self] in await self?.loadArt(for: track) }
            }
        } else if art == nil {
            artBox = SongArt.sample()
            artTrack = nil
            artVersion += 1
        }
    }

    /// The Looks panel opened: what `showArt` loads, the song's words, and
    /// how far into it it is.
    private func readyForPanel() {
        showArt()
        if let track = follower.showing ?? covers.lastSong() { findWords(for: track) }
        keepPositionInStep()
    }

    private func loadArt(for track: SongTrack) async {
        guard #available(macOS 15, *) else { return }
        let identity = track.cacheIdentity
        var cover = covers.cover(for: identity)
        if cover == nil {
            cover = await SongCovers.cover(for: track)
            if let cover { covers.keep(cover, for: identity) } else if track.player == .browser {
                cover = await browser.cover(of: track)
            }
        }
        // Asked again for a newer song meanwhile: that one wins.
        if let newer = follower.showing, newer.cacheIdentity != identity { return }
        if let cover {
            let colours = cache.colours(forSong: identity) ?? SongPalette.quantized(SongPalette.colours(from: cover))
            artBox = SongArt(identity: identity, title: track.name, artist: track.artist, cover: cover, colours: colours)
        } else {
            // No cover anywhere: the song's name on Muro's own cover.
            artBox = SongArt.sample(title: track.name, artist: track.artist, identity: identity)
        }
        artTrack = track
        artVersion += 1
    }

    private func loadWall() {
        let recent = covers.recent(WallStripsCount.covers)
        let images = recent.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        if images.count != wall.count || wall.isEmpty { wall = images }
    }

    /// Once the full loop, or the person's own live wallpaper, has blended in
    /// over a quick video, the quick one goes, unless a quick video is again
    /// the one on screen by then.
    private func removeQuickVideosSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + EngineController.songCrossfade + 2) { [weak self] in
            guard let self else { return }
            let onScreen = self.showing?.places[.desktop].flatMap { $0.isMade ? nil : $0.key }
            self.cache.removeQuickVideos(keeping: onScreen)
            self.lookCache.removeQuickVideos(keeping: onScreen)
        }
    }

    private func set(_ new: Showing?) {
        guard new != showing else { return }
        showing = new
        onChange?()
        onWords?()
        // A quick video is only for the moment before its loop is made.
        if new?.places[.desktop]?.isMade != false { removeQuickVideosSoon() }
    }

    // MARK: - Hearing the apps

    /// Hears Apple Music's and Spotify's notifications, and the two quitting.
    ///
    /// Asked for at once even while Muro is in the background, which is
    /// where it nearly always is: AppKit holds back distributed notifications
    /// from an app that is not the active one unless they are asked for that
    /// way, and a song change would otherwise wait until Muro was next
    /// clicked.
    private final class Listener: NSObject, @unchecked Sendable {
        private let heard: @MainActor (PlayerReport, MusicPlayer) -> Void
        private let quit: @MainActor (MusicPlayer) -> Void
        private var workspaceObserver: NSObjectProtocol?

        init(
            heard: @escaping @MainActor (PlayerReport, MusicPlayer) -> Void,
            quit: @escaping @MainActor (MusicPlayer) -> Void
        ) {
            self.heard = heard
            self.quit = quit
            super.init()
            let center = DistributedNotificationCenter.default()
            for (player, selector) in [(MusicPlayer.spotify, #selector(spotify(_:))), (.appleMusic, #selector(appleMusic(_:)))] {
                guard let name = player.notification else { continue }
                center.addObserver(self, selector: selector, name: name, object: nil, suspensionBehavior: .deliverImmediately)
            }
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let player = MusicPlayer.apps.first(where: { $0.bundleID == app.bundleIdentifier })
                else { return }
                MainActor.assumeIsolated { self?.quit(player) }
            }
        }

        deinit {
            DistributedNotificationCenter.default().removeObserver(self)
            if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        }

        @objc private func spotify(_ note: Notification) {
            deliver(PlayerReports.spotify(note.userInfo ?? [:]), from: .spotify)
        }

        @objc private func appleMusic(_ note: Notification) {
            deliver(PlayerReports.appleMusic(note.userInfo ?? [:]), from: .appleMusic)
        }

        /// Distributed notifications arrive on the main thread; this makes
        /// sure of it.
        private func deliver(_ report: PlayerReport, from player: MusicPlayer) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { heard(report, player) }
            } else {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.heard(report, player) }
                }
            }
        }
    }
}

/// How many recent covers the Cover Wall is made of.
enum WallStripsCount {
    static let covers = 40
}
