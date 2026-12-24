import AppKit
import MuroKit
import os

/// Hears what a browser plays, for Match the Song (6.4): YouTube Music with
/// Apple Music and Spotify, and songs on any other site with a switch of its
/// own (owner, 2026-12-23). Only songs count, never an ordinary video.
///
/// Every other music app, like BitChord, is heard the same way and is on the
/// Music Apps switch (asked for on Discord, 2026-12-24).
///
/// The parts are MuroKit's: `NowPlayingHelper` hears what plays, `SongJudge`
/// and `SongSearch` say whether it is a song and which, and `BrowserSongs`
/// holds the rules. This one keeps the time for them and tells
/// `SongMatching`.
///
/// Nothing runs unless Match the Song is on, one of its two switches is, and
/// a browser or a music app is open.
@MainActor
final class BrowserMusic {
    /// A browser's song started, paused, went on or moved. The second value
    /// is for one already there when Match the Song began.
    var onReport: ((PlayerReport, Bool) -> Void)?
    /// The browser's song is over.
    var onGone: (() -> Void)?

    private var songs = BrowserSongs(musicApps: false, browsers: false)
    private var listening = false
    private var helper: NowPlayingHelper?
    private let search = SongSearch()
    private var searching: (identity: String, task: Task<Void, Never>)?
    private var timer: Timer?
    /// The apps that open web links on this Mac.
    private var browsers: Set<String> = []
    /// Which apps call themselves music apps, each one read once.
    private var musicApps: [String: Bool] = [:]
    private var names: [String: String] = [:]
    private var watchers: [NSObjectProtocol] = []
    private var picture: (track: SongTrack, done: CheckedContinuation<Data?, Never>)?
    private static let log = Logger(subsystem: "com.mrrockysl.muro", category: "songs")

    /// The site its song is on has next and previous buttons.
    var skips: Bool { songs.skips }

    /// Starts hearing, or stops, as the two switches say. `fresh` where Match
    /// the Song has just been turned on or Muro has just opened.
    func listen(musicApps: Bool, browsers: Bool, fresh: Bool = false) {
        guard musicApps || browsers else {
            stop()
            return
        }
        if listening {
            take(songs.allow(musicApps: musicApps, browsers: browsers, at: Date()))
            return
        }
        listening = true
        songs = BrowserSongs(musicApps: musicApps, browsers: browsers, fresh: fresh)
        self.browsers = Self.linkOpeners()
        let center = NSWorkspace.shared.notificationCenter
        watchers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.opened(app) }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.closed(app) }
            },
        ]
        runHelper()
    }

    func stop() {
        guard listening else { return }
        listening = false
        watchers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        watchers = []
        endHelper()
        songs = BrowserSongs(musicApps: false, browsers: false)
        onGone?()
    }

    // MARK: - The helper

    private func runHelper() {
        guard listening, helper == nil, NSWorkspace.shared.runningApplications.contains(where: isHeard) else { return }
        guard let library = NowPlayingHelper.bundled else {
            Self.log.error("the now playing helper is not in this Muro")
            return
        }
        // Opened straight from a download, Muro runs from a place macOS
        // guards: the helper would only bring up a warning there.
        guard !LockScreenService.isTranslocated else { return }
        let made = NowPlayingHelper(library: library) { [weak self] line in
            self?.heard(line)
        } onEnd: { [weak self] in
            self?.heardNothing()
        }
        helper = made
        made.start()
    }

    private func endHelper() {
        helper?.stop()
        helper = nil
        timer?.invalidate()
        timer = nil
        searching?.task.cancel()
        searching = nil
        givePicture(nil)
    }

    private func opened(_ app: NSRunningApplication?) {
        guard let app, isHeard(app) else { return }
        runHelper()
    }

    private func closed(_ app: NSRunningApplication?) {
        guard let id = app?.bundleIdentifier else { return }
        names[id] = nil
        take(songs.quit(id))
        // The last of them closed: nothing is left to hear.
        if helper != nil, !NSWorkspace.shared.runningApplications.contains(where: { !$0.isTerminated && isHeard($0) }) {
            endHelper()
        }
    }

    /// A browser or a music app: one whose songs are heard here.
    private func isHeard(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return NowPlayingSource(
            owner: id, name: app.localizedName, browsers: browsers, isMusicApp: isMusicApp(id, at: app.bundleURL)
        ) != .other
    }

    private func isMusicApp(_ id: String, at place: URL?) -> Bool {
        if let known = musicApps[id] { return known }
        // What plays is running, wherever it was opened from. macOS itself
        // only finds one that is in a usual place.
        guard let place = place
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        else { return false }
        // Most of what runs is macOS's own, where only Apple Music is one,
        // and Muro hears that another way: no need to look into them all.
        let isOne = !place.path.hasPrefix("/System/") && NowPlayingSource.isMusicApp(at: place)
        musicApps[id] = isOne
        return isOne
    }

    private static func linkOpeners() -> Set<String> {
        guard let link = URL(string: "https://murowallpaper.com") else { return [] }
        return Set(NSWorkspace.shared.urlsForApplications(toOpen: link).compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    /// The app's name as the Mac shows it: "Safari", "YouTube Music".
    private func name(of owner: String) -> String? {
        if let name = names[owner] { return name }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first?.localizedName
        let name = running ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: owner)
            .map { FileManager.default.displayName(atPath: $0.path) }
        names[owner] = name
        return name
    }

    // MARK: - What it hears

    private func heard(_ line: NowPlayingLine) {
        switch line {
        case .item(let item):
            let name = name(of: item.owner)
            let source = NowPlayingSource(
                owner: item.owner, name: name, browsers: browsers, isMusicApp: isMusicApp(item.owner, at: nil)
            )
            take(songs.hear(item, source: source, appName: name, at: Date()))
        case .picture(let title, let artist, let data):
            // The song can have changed while its picture was asked for.
            let mine = picture?.track.identity.hasPrefix(title + "|" + artist + "|") == true
            givePicture(mine ? data : nil)
        case .unavailable:
            break
        }
    }

    private func heardNothing() {
        givePicture(nil)
        take(songs.hear(nil, at: Date()))
    }

    private func take(_ steps: [BrowserSongs.Step]) {
        for step in steps {
            switch step {
            case .search(let heard, let identity): look(up: heard, identity: identity)
            case .report(let report, let initial): onReport?(report, initial)
            case .gone: onGone?()
            }
        }
        setTimer()
    }

    private func look(up heard: SongJudge.Heard, identity: String) {
        searching?.task.cancel()
        let search = search
        searching = (identity, Task { [weak self] in
            let result = await search.match(heard)
            guard let self, !Task.isCancelled else { return }
            self.searching = nil
            self.take(self.songs.found(result, for: identity, at: Date()))
        })
    }

    private func setTimer() {
        timer?.invalidate()
        timer = nil
        guard let next = songs.next else { return }
        let made = Timer(fire: max(next, Date().addingTimeInterval(0.01)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                self.take(self.songs.tick(at: Date()))
            }
        }
        made.tolerance = 0.05
        RunLoop.main.add(made, forMode: .common)
        timer = made
    }

    // MARK: - What it is asked

    /// Presses a button of the site the song is on. The helper presses it
    /// only while that browser is the one playing.
    func press(_ control: SongScripts.Control, for track: SongTrack, playing: Bool) {
        guard let app = track.appID else { return }
        switch control {
        case .playPause: helper?.send((playing ? "pause " : "play ") + app)
        case .next: helper?.send("next " + app)
        case .previous: helper?.send("previous " + app)
        }
    }

    /// The browser's own small picture of a song Apple's search has no cover
    /// for, while it is what plays.
    func cover(of track: SongTrack) async -> CGImage? {
        guard let helper, helper.isRunning, songs.isPlaying(track) else { return nil }
        givePicture(nil)
        let data = await withCheckedContinuation { done in
            picture = (track, done)
            helper.send("picture")
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, self.picture?.track == track else { return }
                self.givePicture(nil)
            }
        }
        guard let data else { return nil }
        return await SongCovers.cover(fromBrowser: data)
    }

    private func givePicture(_ data: Data?) {
        let waiting = picture
        picture = nil
        waiting?.done.resume(returning: data)
    }
}
