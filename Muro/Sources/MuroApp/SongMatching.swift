import AppKit
import MuroKit

/// Match the Song (6.4): while Apple Music or Spotify plays, every desktop,
/// and the lock screen and screen saver if the person wants, shows a live
/// wallpaper made of the colours of the song's cover, which changes with the
/// song.
///
/// It works the way Wallper's Media Sync does, which the owner asked for
/// exactly (2026-12-17): off until it is turned on in Settings; Apple Music
/// and Spotify each with a switch of their own; the app playing wins, and
/// with two playing, the one that started last; a pause keeps the song's
/// colours; the person's own live wallpaper comes back when Match the Song
/// is turned off or the music app quits, not when a song stops; the menu
/// bar's back and next change the song; and whatever the person picks by
/// hand while a song shows wins.
///
/// What it does here is only follow the music and make the videos. What
/// goes on screen, and putting the person's own back, is `AppStore`'s (the
/// "Match the Song" part of Store.swift), told through `onChange`.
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
        static let lockScreen = "songMatch.lockScreen"
        static let appleMusic = "songMatch.appleMusic"
        static let spotify = "songMatch.spotify"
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

    /// A song's colours, made into a video and a picture of its first frame.
    struct Showing: Equatable {
        /// The name of the colours (`SongPalette.key`). Two songs from one
        /// album share it, and their video.
        let key: String
        let video: URL
        let still: URL
        let track: SongTrack
        /// What the screens play now: the quick video while `video` is being
        /// made, then `video` itself.
        let playing: URL

        /// The full loop is made. Only then does the song go on the lock
        /// screen and the screen saver, which keep the file they are given.
        var isMade: Bool { playing == video }

        var id: String { SongMatching.idPrefix + key }

        /// What the lock screen is handed, which takes a live wallpaper's
        /// record.
        var entry: WallpaperEntry {
            let size = (try? video.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return WallpaperEntry(
                id: id,
                title: track.name.isEmpty ? "Match the Song" : track.name,
                category: "Song",
                file: video.path,
                thumbnail: still.path,
                width: SongMotion.width,
                height: SongMotion.height,
                fps: Double(SongMotion.framesPerSecond),
                duration: Double(SongMotion.seconds),
                sizeBytes: size,
                hasSound: false
            )
        }
    }

    @Published private(set) var isOn: Bool
    /// On the lock screen and the screen saver too, not only the desktop.
    @Published private(set) var onLockScreen: Bool
    /// The apps it follows.
    @Published private(set) var listensTo: Set<MusicPlayer>
    /// The song whose colours are on screen, or nil for the person's own
    /// live wallpaper.
    @Published private(set) var showing: Showing?
    /// Whether the app of the song on screen plays it, for the menu bar's
    /// play and pause button.
    @Published private(set) var playerState: PlayerState?

    /// Told whenever what should be on screen changes: a song, none, or the
    /// lock screen switch. `AppStore` makes it so.
    var onChange: (() -> Void)?

    private let defaults = UserDefaults.standard
    private var follower: SongFollower
    private let cache = SongCache()
    private var listener: Listener?
    /// Bumped for every song asked for. The colours of a song skipped while
    /// they were being made are dropped.
    private var generation = 0
    private var making: Task<Void, Never>?

    private init() {
        defaults.register(defaults: [
            Key.enabled: false, Key.lockScreen: true, Key.appleMusic: true, Key.spotify: true,
        ])
        isOn = Self.isSupported && defaults.bool(forKey: Key.enabled)
        onLockScreen = defaults.bool(forKey: Key.lockScreen)
        var players: Set<MusicPlayer> = []
        if defaults.bool(forKey: Key.appleMusic) { players.insert(.appleMusic) }
        if defaults.bool(forKey: Key.spotify) { players.insert(.spotify) }
        listensTo = players
        follower = SongFollower(allowed: players)
    }

    /// Once, at launch, after `AppStore` has set `onChange`. Asks the apps
    /// what they play only where the person has already allowed it: a
    /// question from macOS at launch would come out of nowhere.
    func start() {
        // Left by a Muro that quit while a song's video was being made.
        cache.removeLeftovers()
        guard isOn else { return }
        listen()
        askWhatIsPlaying(mayAsk: false)
    }

    /// Before Muro quits: nothing more is made.
    func stop() {
        making?.cancel()
        listener = nil
    }

    // MARK: - Settings

    /// Turned on in Settings, the apps are asked what they play at once, and
    /// macOS asks the person, the first time, whether Muro may control them.
    func setOn(_ on: Bool) {
        let on = on && Self.isSupported
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Key.enabled)
        if on {
            listen()
            askWhatIsPlaying(mayAsk: true)
        } else {
            listener = nil
            follower.reset()
            songChanged()
        }
    }

    func setOnLockScreen(_ on: Bool) {
        guard on != onLockScreen else { return }
        onLockScreen = on
        defaults.set(on, forKey: Key.lockScreen)
        onChange?()
    }

    func setListening(to player: MusicPlayer, _ on: Bool) {
        var players = listensTo
        if on { players.insert(player) } else { players.remove(player) }
        guard players != listensTo else { return }
        listensTo = players
        defaults.set(on, forKey: player == .appleMusic ? Key.appleMusic : Key.spotify)
        if follower.allow(players) { songChanged() }
        if on, isOn { ask(player, mayAsk: true) }
    }

    /// Spotify is offered only where it is installed.
    static func isInstalled(_ player: MusicPlayer) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) != nil
    }

    // MARK: - The menu bar's buttons

    /// Back, play or pause, and next, sent to the app whose song is on
    /// screen. A "no" from the person, now or before, is said in an alert
    /// that tells them where to change it.
    func control(_ control: SongScripts.Control) {
        guard let player = showing?.track.player else { return }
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

    private func heard(_ report: PlayerReport, from player: MusicPlayer) {
        guard isOn else { return }
        let changed = follower.report(report, from: player, at: Date())
        if changed {
            songChanged()
        } else {
            playerState = follower.showingState
        }
    }

    private func quit(_ player: MusicPlayer) {
        guard isOn else { return }
        if follower.quit(player) { songChanged() } else { playerState = follower.showingState }
    }

    /// What the apps play right now, for a Match the Song just turned on:
    /// their notifications only say what changes.
    private func askWhatIsPlaying(mayAsk: Bool) {
        for player in MusicPlayer.allCases where listensTo.contains(player) {
            ask(player, mayAsk: mayAsk)
        }
    }

    private func ask(_ player: MusicPlayer, mayAsk: Bool) {
        // Only an app that is open: asking one that is not would open it.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
        else { return }
        guard mayAsk || SongScripts.isAllowed(player) else { return }
        Task {
            guard case .success(let output) = await SongScripts.run(SongScripts.stateScript(player)),
                  let report = PlayerReports.fromScript(output, player: player),
                  isOn, listensTo.contains(player)
            else { return }
            if follower.report(report, from: player, at: Date(), initial: true) {
                songChanged()
            } else {
                playerState = follower.showingState
            }
        }
    }

    // MARK: - Making a song's colours

    private func songChanged() {
        generation += 1
        let token = generation
        making?.cancel()
        playerState = follower.showingState
        guard let track = follower.showing else {
            making = nil
            set(nil)
            return
        }
        making = Task { [weak self] in await self?.prepare(track, token: token) }
    }

    /// The song's colours: remembered from the last time it played, or read
    /// off its cover. Then their video, made once.
    private func prepare(_ track: SongTrack, token: Int) async {
        guard #available(macOS 15, *) else { return }
        var colours = cache.colours(forSong: track.cacheIdentity)
        var remembered = colours != nil
        if colours == nil, let cover = await SongCovers.cover(for: track) {
            guard token == generation else { return }
            colours = SongPalette.quantized(SongPalette.colours(from: cover))
        }
        guard token == generation else { return }
        // No cover found (no connection, or a song no store knows): the deep
        // blue the demo used for a song without one. Not remembered, so the
        // real colours come the next time it plays with a connection.
        let palette = colours ?? SongPalette.quantized(SongPalette.midnight)
        let key = SongPalette.key(for: palette)
        let video = cache.video(for: key), still = cache.still(for: key)
        if !cache.has(key) {
            // A new set of colours. Its quick video first, in under half a
            // second, so the screens change about a second after the song;
            // the full loop is made while that one plays, and takes over
            // from it where it is.
            let quick = cache.quickVideo(for: key)
            let isCancelled: @MainActor () -> Bool = { [weak self] in self?.generation != token }
            do {
                if !FileManager.default.fileExists(atPath: quick.path) || !FileManager.default.fileExists(atPath: still.path) {
                    try await SongVideoMaker.make(
                        colours: palette, video: quick, still: still,
                        fps: SongMotion.quickFramesPerSecond, quick: true, isCancelled: isCancelled
                    )
                }
                guard token == generation, isOn else { return }
                if let colours, !remembered {
                    cache.remember(colours, forSong: track.cacheIdentity)
                    remembered = true
                }
                set(Showing(key: key, video: video, still: still, track: track, playing: quick))
                try await SongVideoMaker.make(colours: palette, video: video, still: nil, isCancelled: isCancelled)
            } catch {
                return
            }
        }
        guard token == generation, isOn else { return }
        if let colours, !remembered { cache.remember(colours, forSong: track.cacheIdentity) }
        cache.touch(key)
        set(Showing(key: key, video: video, still: still, track: track, playing: video))
        cache.prune(keeping: [key])
    }

    /// Once the full loop, or the person's own live wallpaper, has blended in
    /// over a quick video, the quick one goes, unless a quick video is again
    /// the one on screen by then.
    private func removeQuickVideosSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + EngineController.songCrossfade + 2) { [weak self] in
            guard let self else { return }
            let onScreen = self.showing.flatMap { $0.isMade ? nil : $0.key }
            self.cache.removeQuickVideos(keeping: onScreen)
        }
    }

    private func set(_ new: Showing?) {
        guard new != showing else { return }
        showing = new
        onChange?()
        // A quick video is only for the moment before its loop is made.
        if new?.isMade != false { removeQuickVideosSoon() }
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
            center.addObserver(
                self, selector: #selector(spotify(_:)),
                name: MusicPlayer.spotify.notification, object: nil,
                suspensionBehavior: .deliverImmediately
            )
            center.addObserver(
                self, selector: #selector(appleMusic(_:)),
                name: MusicPlayer.appleMusic.notification, object: nil,
                suspensionBehavior: .deliverImmediately
            )
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let player = MusicPlayer.allCases.first(where: { $0.bundleID == app.bundleIdentifier })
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
