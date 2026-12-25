import AppKit
import notify

/// Library mode: reads library.json + config.json, keeps one wallpaper
/// window per assigned display, and reconciles whenever the config changes
/// on disk (hot-reload) or displays are connected/disconnected.
public final class EngineController {
    private let root = LibraryManifest.defaultRoot()
    private var controllers: [String: WallpaperWindowController] = [:]
    /// Split deliberately. The window's geometry is the only thing that needs
    /// a rebuild; the video is swapped in place, because tearing the window
    /// down for a wallpaper change flashed black on every switch.
    private var frames: [String: String] = [:]
    private var videos: [String: String] = [:]
    private var configWatcher: DispatchSourceFileSystemObject?
    private var observers: [NSObjectProtocol] = []
    private var pictureToken: Int32 = NOTIFY_TOKEN_INVALID
    private var diskObservers: [NSObjectProtocol] = []
    private let power = PowerMonitor()
    /// Displays whose wallpaper Pause After has frozen.
    private var settled = Set<String>()
    private var resting = false

    /// True while every playing screen is frozen by Pause After, false as
    /// soon as one moves. The app shows Paused in the menu bar from it.
    public var onRestingChange: ((Bool) -> Void)?

    /// The menu bar's play button while the wallpapers rest: every screen
    /// plays again and its Pause After clock starts over.
    public func replayAll() {
        for controller in controllers.values { controller.replay() }
    }

    private func noteSettled(_ uuid: String, _ isSettled: Bool) {
        if isSettled { settled.insert(uuid) } else { settled.remove(uuid) }
        updateResting()
    }

    private func updateResting() {
        settled.formIntersection(controllers.keys)
        // An interactive wallpaper never rests: Pause After is for videos.
        let now = !controllers.isEmpty && settled.count == controllers.count && pages.isEmpty
        guard now != resting else { return }
        resting = now
        onRestingChange?(now)
    }
    private let desktopWindows = DesktopWindowMonitor()

    /// Issue #59. A screen showing an interactive wallpaper has one of these
    /// instead of a `WallpaperWindowController`, never both, apart from the
    /// moment one fades in over the other.
    private var pages: [String: InteractiveWindowController] = [:]
    /// What each page was built from: the screen's frame and the wallpaper.
    private var pageKeys: [String: String] = [:]
    /// What a screen showed before a page took it, kept until the page has
    /// faded in over it.
    private var leaving: [String: [() -> Void]] = [:]
    /// Runs only while a page is on a screen.
    private let pointer = PointerWatcher()

    /// A screen showing a static wallpaper has one of these instead of a
    /// video or a page (owner, 2026-11-27), apart from the moment one fades
    /// in over the other.
    private var stills: [String: StillWindowController] = [:]
    /// What each still was built from: the screen's frame, the wallpaper and
    /// its picture.
    private var stillKeys: [String: String] = [:]

    public init() {}

    // MARK: - Match the Song (6.4)

    /// The song playing (Match the Song), shown on every display in place of
    /// its own live wallpaper while it is set: its video, or its picture
    /// until there is one. Nil gives every display its own live wallpaper
    /// back. Never written to config.json: it lasts as long as this run of
    /// the app, so a quit, a crash or the command line engine can never
    /// leave a song on screen.
    public var song: SongScene? {
        didSet { if song != oldValue { reconcile() } }
    }

    /// Which of the song's shapes each display shows, by its UUID.
    private var songShapeOf: [String: SongLookSize] = [:]

    /// How far into its loop the song on the main screen is, or on another
    /// screen when the main one shows none; nil when no screen shows a song.
    /// The next song's picture and videos start there.
    public var songPlaybackTime: TimeInterval? {
        let showing = controllers.filter { videos[$0.key]?.hasPrefix(Self.songMark) == true }
        if let main = NSScreen.screens.first.flatMap(displayUUID(for:)), let controller = showing[main] {
            return controller.playbackTime
        }
        return showing.values.first?.playbackTime
    }

    /// The words over the song's video, for its Lyrics and Verse looks, or
    /// nil. Shown on every display that shows the song.
    public var songLyrics: SongLyricsOverlay? {
        didSet { if songLyrics != oldValue { applySongWords() } }
    }

    private func applySongWords() {
        for (uuid, controller) in controllers {
            let showsSong = videos[uuid]?.hasPrefix(Self.songMark) == true
            controller.setSongWords(showsSong ? songLyrics?.placed(for: songShapeOf[uuid]) : nil)
        }
    }

    /// The blend from one song's colours to the next: quicker than the
    /// demo's 2.5 seconds, so a new song's colours have all come in about
    /// two and a half seconds after it starts, and still slow enough to read
    /// as a blend.
    public static let songCrossfade: TimeInterval = 1.5
    private static let songMark = "song|"

    /// The song's picture among what the displays show, by the name its
    /// videos have. Not a name a video's file can have.
    private static func pictureName(_ key: String) -> String { songMark + "picture|" + key }

    /// Whether `file` is a video of the song whose picture is what `shown`
    /// names.
    private static func isVideo(_ file: URL, ofPicture shown: String) -> Bool {
        let mark = pictureName("")
        guard shown.hasPrefix(mark) else { return false }
        return SongCache.isVideo(named: file.lastPathComponent, of: String(shown.dropFirst(mark.count)))
    }

    public func start() {
        // Also here for the command line engine, which has no app to do it.
        ScreenTime.stopCountingVideo()
        power.onChange = { [weak self] in self?.applyPowerState() }
        power.start()
        desktopWindows.onUpdate = { [weak self] covered in self?.applyDesktopCoverage(covered) }
        reconcile()
        watchConfigDirectory()
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            EngineLog.log("displays changed — reconciling")
            self?.reconcile()
        })
        watchDesktopPicture()
        watchDisks()
    }

    /// The desktop picture is drawn again under Muro's windows, where macOS
    /// does not look at it by itself, so each window lets it through for a
    /// moment and the menu bar gets the right look (`MenuBarLook`).
    private func watchDesktopPicture() {
        observers.append(NotificationCenter.default.addObserver(
            forName: MenuBarLook.pictureChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.letMacOSSeeThePicture(after: MenuBarLook.afterMacOSWasHanded)
        })
        notify_register_dispatch(MenuBarLook.extensionDrewPicture, &pictureToken, .main) { [weak self] _ in
            self?.letMacOSSeeThePicture(after: MenuBarLook.afterExtensionDrew)
        }
    }

    private func letMacOSSeeThePicture(after delays: [TimeInterval]) {
        for controller in controllers.values { controller.letMacOSSeeThePicture(after: delays) }
        for page in pages.values { page.letMacOSSeeThePicture(after: delays) }
        for still in stills.values { still.letMacOSSeeThePicture(after: delays) }
    }

    /// The wallpapers can live on a drive (`DownloadFolder`). When that drive is
    /// about to be ejected, its wallpapers are let go, or the eject is refused
    /// because Muro has the files open. When a drive comes or goes, the screens
    /// are looked at again, so the wallpapers come back by themselves once it
    /// is plugged in. Looking again is harmless for any other disk: nothing
    /// that is already right is touched.
    private func watchDisks() {
        let center = NSWorkspace.shared.notificationCenter
        diskObservers.append(center.addObserver(
            forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
                  case .custom(let folder) = DownloadFolder.location(root: self.root),
                  DownloadFolder.isInside(folder, volume)
            else { return }
            EngineLog.log("\(volume.lastPathComponent) is being ejected, letting go of its wallpapers")
            self.stopAll()
            // A refused eject never says so. Look again shortly: if the drive
            // is still there, its wallpapers simply come back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.reconcile() }
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            diskObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.reconcile()
            })
        }
    }

    /// Takes every wallpaper window off the screen, for a quit.
    ///
    /// Muro's own window is what the desktop shows while Muro runs, so this is
    /// what hands the screen back to the picture macOS itself holds. Done
    /// before the process goes rather than by the process going, so the app is
    /// still alive afterwards to ask for that picture to be drawn again while
    /// it is the thing on screen.
    public func stopAll() {
        for controller in controllers.values { controller.stop() }
        controllers.removeAll()
        stopAllPages()
        stopAllStills()
        updateResting()
        frames.removeAll()
        videos.removeAll()
    }

    /// Watches the library root for writes; config.json is saved atomically
    /// so directory-level write events are the reliable signal.
    private func watchConfigDirectory() {
        let fd = open(root.path, O_EVTONLY)
        guard fd >= 0 else {
            EngineLog.log("warning: cannot watch \(root.path)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write], queue: .main
        )
        source.setEventHandler { [weak self] in self?.reconcile() }
        source.setCancelHandler { close(fd) }
        source.resume()
        configWatcher = source
    }

    private func reconcile() {
        // A manifest that could not be read is not an empty library. Treating
        // it as one leaves nothing assigned to any display, and the engine
        // answers that by taking every wallpaper off the screen: a damaged
        // file would blank the desktop as well as stalling the app.
        var manifest: LibraryManifest
        switch LibraryManifest.state(root: root) {
        case .loaded(let loaded):
            manifest = loaded
        case .missing:
            manifest = LibraryManifest()
        case .damaged:
            EngineLog.log("library.json could not be read — leaving the screen as it is")
            return
        }

        // Apple's own aerials, which live in macOS's store and are never
        // copied into library.json. Built here, from Apple's manifest, so
        // assigning one resolves like any other wallpaper and Muro's library
        // file is left exactly as the user's own wallpapers left it.
        manifest.wallpapers += AppleAerials.libraryEntries(libraryRoot: root)
        // Muro's own interactive wallpapers, which come inside the app.
        manifest.wallpapers += InteractiveWallpapers.builtInEntries()
        // Static wallpapers downloaded here, which are never in library.json
        // either. Read from their own folder.
        manifest.wallpapers += HostedStatics.libraryEntries(root: root)
        let config = EngineConfig.load(root: root)

        var desired: [String: (screen: NSScreen, what: SongScene.Shown, frame: String,
                               video: String, pauseAfter: Int?, id: String, hasSound: Bool)] = [:]
        var desiredPages: [String: (screen: NSScreen, index: URL, key: String)] = [:]
        var desiredStills: [String: (screen: NSScreen, picture: URL, key: String)] = [:]
        var shapeOf: [String: SongLookSize] = [:]
        for screen in NSScreen.screens {
            guard let uuid = displayUUID(for: screen) else { continue }
            // A song covers every display, one with no live wallpaper of its
            // own too, and never plays a sound. A screen shaped unlike the
            // main one shows what was made for its shape.
            if let song {
                let shape = SongLookSize.fitting(screen.frame.size, scale: screen.backingScaleFactor)
                if let shown = song.shown(on: shape, isThere: { FileManager.default.fileExists(atPath: $0.path) }) {
                    let name: String
                    switch shown.what {
                    case .video(let url): name = Self.songMark + url.lastPathComponent
                    case .picture(let picture): name = Self.pictureName(picture.key)
                    }
                    shapeOf[uuid] = shown.madeFor
                    desired[uuid] = (
                        screen, shown.what, NSStringFromRect(screen.frame), name,
                        PauseAfter.resolve(wallpaper: nil, global: config.pauseAfterSeconds),
                        Self.songMark, false
                    )
                    continue
                }
            }
            guard let assignment = config.assignment(forDisplayUUID: uuid),
                  let entry = manifest.wallpapers.first(where: { $0.id == assignment.wallpaperID })
            else { continue }
            // A static wallpaper is a picture, shown by a controller of its
            // own. This screen then wants no video and no page.
            if entry.isStatic {
                let picture = resolveLibraryFile(entry.file, root: root)
                if FileManager.default.fileExists(atPath: picture.path) {
                    desiredStills[uuid] = (screen, picture, "\(NSStringFromRect(screen.frame))|\(entry.id)|\(entry.file)")
                } else {
                    EngineLog.log("skipping \(entry.title) — missing picture \(picture.lastPathComponent)")
                }
                continue
            }
            // An interactive wallpaper is a page, shown by a controller of its
            // own. This screen then wants no video.
            if entry.isInteractive {
                let index = resolveLibraryFile(entry.file, root: root)
                if FileManager.default.fileExists(atPath: index.path) {
                    desiredPages[uuid] = (screen, index, "\(NSStringFromRect(screen.frame))|\(entry.id)")
                } else {
                    EngineLog.log("skipping \(entry.title) — missing page \(index.lastPathComponent)")
                }
                continue
            }
            let url = resolveVideoURL(entry: entry, mode: assignment.mode, root: root)
            guard FileManager.default.fileExists(atPath: url.path) else {
                EngineLog.log("skipping \(entry.title) — missing file \(url.lastPathComponent)")
                continue
            }
            desired[uuid] = (
                screen,
                .video(url),
                NSStringFromRect(screen.frame),
                "\(entry.id)|\(assignment.mode)",
                // A wallpaper may carry its own "pause after"; otherwise the
                // one global setting applies. `PauseAfter` owns the rule,
                // including the part that is easy to get wrong: a wallpaper
                // set to zero never freezes and does not fall back.
                PauseAfter.resolve(
                    wallpaper: entry.pauseAfterSeconds,
                    global: config.pauseAfterSeconds
                ),
                entry.id,
                entry.hasSound == true
            )
        }

        // A screen going from a video to a page keeps its video on until the
        // page has faded in over it, so it is taken out of the way here
        // rather than torn down below.
        for uuid in desiredPages.keys {
            guard let controller = controllers[uuid] else { continue }
            controllers[uuid] = nil
            frames[uuid] = nil
            videos[uuid] = nil
            leaving[uuid, default: []].append { controller.stop() }
        }
        // The same for a screen going from a video to a static wallpaper.
        for uuid in desiredStills.keys {
            guard let controller = controllers[uuid] else { continue }
            controllers[uuid] = nil
            frames[uuid] = nil
            videos[uuid] = nil
            leaving[uuid, default: []].append { controller.stop() }
        }

        // Tear down displays that lost their assignment, or whose geometry
        // changed. A resolution or arrangement change genuinely needs a new
        // window; a different wallpaper does not.
        for (uuid, controller) in controllers where desired[uuid]?.frame != frames[uuid] {
            controller.stop()
            controllers[uuid] = nil
            frames[uuid] = nil
            videos[uuid] = nil
        }

        // Issue #54. Decided before any player is built, so each one is built
        // with its sound or without it rather than built again a moment later.
        let heard = heardDisplays(
            config: config,
            wallpapers: desired.mapValues(\.id),
            hasSound: desired.mapValues(\.hasSound)
        )

        // Bring up displays that need a (new) wallpaper.
        for (uuid, want) in desired where controllers[uuid] == nil {
            let controller: WallpaperWindowController
            switch want.what {
            case .video(let url):
                controller = WallpaperWindowController(
                    screen: want.screen, videoURL: url, sound: heard.contains(uuid)
                )
            case .picture(let picture):
                controller = WallpaperWindowController(screen: want.screen, songPicture: picture)
            }
            controller.onSettledChange = { [weak self] isSettled in self?.noteSettled(uuid, isSettled) }
            controller.start()
            controllers[uuid] = controller
            frames[uuid] = want.frame
            videos[uuid] = want.video
            EngineLog.log("applied \(Self.name(of: want.what)) → \(want.screen.localizedName)")
        }

        // Same window, different wallpaper: crossfade to it in place.
        for (uuid, want) in desired {
            guard let controller = controllers[uuid], videos[uuid] != want.video else { continue }
            let before = videos[uuid] ?? ""
            videos[uuid] = want.video
            guard case .video(let url) = want.what else {
                if case .picture(let picture) = want.what { controller.showSong(picture) }
                continue
            }
            // A song's colours blend in slowly, as the demo did, and from one
            // song to the next they move on from where the last one was:
            // every song's video moves the same way, so only the colours
            // change.
            let toSong = want.video.hasPrefix(Self.songMark)
            let fromSong = before.hasPrefix(Self.songMark)
            let isQuick = toSong && url.deletingLastPathComponent().lastPathComponent == SongCache.quickFolder
            // A song's video taking over from its own picture, or its full
            // loop from its own quick video, shows the same at the same
            // moment: a short blend only hides the change.
            let takesOver = toSong && fromSong && (
                Self.isVideo(url, ofPicture: before)
                    || SongCache.isQuickVideo(
                        named: String(before.dropFirst(Self.songMark.count)), of: url.lastPathComponent
                    )
            )
            controller.setVideo(
                url: url, sound: heard.contains(uuid),
                crossfade: takesOver ? SongMaking.takeoverSeconds : (toSong ? Self.songCrossfade : nil),
                keepTime: toSong && fromSong,
                loop: toSong ? song?.loopSeconds : nil,
                ofSongOnScreen: takesOver, playsOnce: isQuick
            )
        }

        // Stills before pages: a page fading in over a still takes it away
        // once it is shown, and a screen with a still fading in keeps what
        // it is covering until then.
        reconcileStills(
            desiredStills, videoTookOver: Set(desired.keys), pageTookOver: Set(desiredPages.keys)
        )
        reconcilePages(
            desiredPages, videoTookOver: Set(desired.keys), stillTookOver: Set(desiredStills.keys)
        )

        // A screen that went away is no longer resting.
        updateResting()
        songShapeOf = shapeOf
        applySongWords()

        // Live-applied state that never needs a window rebuild.
        let paused = config.paused ?? false
        let rate = Float(config.playbackSpeed ?? 1.0)
        let pauseWhenCovered = config.autoPauseFullScreen ?? true
        for (uuid, controller) in controllers {
            controller.setUserPaused(paused)
            controller.setPlaybackRate(rate)
            controller.setAutoPauseFullScreen(pauseWhenCovered)
            controller.setPauseAfter(desired[uuid]?.pauseAfter)
        }
        for (uuid, controller) in controllers {
            controller.setSound(heard.contains(uuid))
        }
        for page in pages.values {
            page.setUserPaused(paused)
            page.setAutoPauseFullScreen(pauseWhenCovered)
        }
        applyPowerState(config: config)
        applyDesktopRules(config: config)
    }

    /// For the log.
    private static func name(of what: SongScene.Shown) -> String {
        switch what {
        case .video(let url): return url.lastPathComponent
        case .picture(let picture): return "the picture of \(picture.key)"
        }
    }

    /// Issue #54. The displays whose live wallpaper is heard, picked by
    /// `WallpaperSound` among the displays showing one. Empty for silence:
    /// the setting off, nothing with sound, or every sound turned off from
    /// the menu bar.
    private func heardDisplays(
        config: EngineConfig, wallpapers: [String: String], hasSound: [String: Bool]
    ) -> Set<String> {
        let shown = NSScreen.screens.compactMap { displayUUID(for: $0) }
            .filter { hasSound[$0] != nil }
        return WallpaperSound.displays(
            enabled: config.sound ?? false,
            off: Set(config.soundOff ?? []),
            displays: shown,
            wallpaper: { wallpapers[$0] },
            hasSound: { hasSound[$0] ?? false }
        )
    }

    /// Issue #22. Hands both desktop switches to every display, and keeps the
    /// window check running only while one of them is on, so nobody pays for
    /// it otherwise.
    private func applyDesktopRules(config: EngineConfig) {
        let playOnlyOnDesktop = config.playOnlyOnDesktop ?? false
        let replayOnClearDesktop = config.replayOnClearDesktop ?? false
        for controller in controllers.values {
            controller.setDesktopRules(
                playOnlyOnDesktop: playOnlyOnDesktop, replayOnClearDesktop: replayOnClearDesktop
            )
        }
        for page in pages.values { page.setPlayOnlyOnDesktop(playOnlyOnDesktop) }
        if DesktopPlayback.needsWindowCheck(
            playOnlyOnDesktop: playOnlyOnDesktop, replayOnClearDesktop: replayOnClearDesktop
        ) {
            desktopWindows.start()
        } else {
            desktopWindows.stop()
            for controller in controllers.values { controller.setDesktopCovered(nil) }
            for page in pages.values { page.setDesktopCovered(nil) }
        }
    }

    private func applyDesktopCoverage(_ covered: Set<String>) {
        for (uuid, controller) in controllers {
            controller.setDesktopCovered(covered.contains(uuid))
        }
        for (uuid, page) in pages {
            page.setDesktopCovered(covered.contains(uuid))
        }
    }

    /// Combines the Settings toggles (from config.json) with the live power
    /// state. Runs on every reconcile (config edits, display changes) and on
    /// every PowerMonitor flip, so both sides stay in sync.
    private func applyPowerState(config: EngineConfig? = nil) {
        let config = config ?? EngineConfig.load(root: root)
        let lowPower = (config.autoPauseLowPower ?? false) && power.isLowPowerMode
        let lowBattery = (config.autoPauseBattery ?? false) && power.isLowBattery
        let hot = (config.autoPauseHot ?? false) && power.isHot
        for controller in controllers.values {
            controller.setPowerPause(lowPower: lowPower, lowBattery: lowBattery, hot: hot)
        }
        for page in pages.values {
            page.setPowerPause(lowPower: lowPower, lowBattery: lowBattery, hot: hot)
        }
    }

    // MARK: - Interactive wallpapers (issue #59)

    /// Brings every screen's page in line with what is wanted. A new page
    /// loads unseen and fades in over what the screen showed, which is only
    /// taken away once it is covered, so nothing blinks.
    private func reconcilePages(
        _ desired: [String: (screen: NSScreen, index: URL, key: String)],
        videoTookOver: Set<String>,
        stillTookOver: Set<String> = []
    ) {
        // Pages no longer wanted. Where a video has just started on the same
        // screen, the page stays under it for a moment while its first frame
        // arrives. Where a static wallpaper is fading in, it stays until that
        // has covered it.
        for (uuid, page) in pages where desired[uuid] == nil {
            pages[uuid] = nil
            pageKeys[uuid] = nil
            if stillTookOver.contains(uuid) {
                leaving[uuid, default: []].append { page.stop() }
            } else if videoTookOver.contains(uuid) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { page.stop() }
            } else {
                page.stop()
            }
        }
        for (uuid, want) in desired where pageKeys[uuid] != want.key {
            if let old = pages[uuid] {
                leaving[uuid, default: []].append { old.stop() }
            }
            let page = InteractiveWindowController(screen: want.screen, index: want.index)
            page.onShown = { [weak self] in self?.finishLeaving(uuid) }
            pages[uuid] = page
            pageKeys[uuid] = want.key
            page.start()
            EngineLog.log("applied \(want.index.deletingLastPathComponent().lastPathComponent) → \(want.screen.localizedName)")
        }
        // A screen whose page went before it ever faded in still has
        // something waiting to be taken away. A screen with a still on it
        // waits for that still instead.
        for uuid in Array(leaving.keys) where pages[uuid] == nil && stills[uuid] == nil {
            finishLeaving(uuid)
        }

        if pages.isEmpty {
            pointer.stop()
        } else if !pointer.isRunning {
            pointer.onMove = { [weak self] point, onDesktop in
                self?.pages.values.forEach { $0.pointer(at: point, onDesktop: onDesktop) }
            }
            pointer.onClick = { [weak self] point in
                self?.pages.values.forEach { $0.click(at: point) }
            }
            pointer.start()
        }
    }

    // MARK: - Static wallpapers

    /// Brings every screen's still in line with what is wanted, the way
    /// `reconcilePages` does for pages: a new still fades in over what the
    /// screen showed, which goes once it is covered.
    private func reconcileStills(
        _ desired: [String: (screen: NSScreen, picture: URL, key: String)],
        videoTookOver: Set<String>,
        pageTookOver: Set<String>
    ) {
        for (uuid, still) in stills where desired[uuid] == nil {
            stills[uuid] = nil
            stillKeys[uuid] = nil
            if pageTookOver.contains(uuid) {
                leaving[uuid, default: []].append { still.stop() }
            } else if videoTookOver.contains(uuid) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { still.stop() }
            } else {
                still.stop()
            }
        }
        for (uuid, want) in desired where stillKeys[uuid] != want.key {
            if let old = stills[uuid] {
                leaving[uuid, default: []].append { old.stop() }
            }
            let still = StillWindowController(screen: want.screen, picture: want.picture)
            still.onShown = { [weak self] in self?.finishLeaving(uuid) }
            stills[uuid] = still
            stillKeys[uuid] = want.key
            still.start()
            EngineLog.log("applied \(want.picture.lastPathComponent) → \(want.screen.localizedName)")
        }
    }

    private func stopAllStills() {
        for still in stills.values { still.stop() }
        stills.removeAll()
        stillKeys.removeAll()
    }

    private func finishLeaving(_ uuid: String) {
        guard let waiting = leaving.removeValue(forKey: uuid) else { return }
        waiting.forEach { $0() }
    }

    private func stopAllPages() {
        for page in pages.values { page.stop() }
        pages.removeAll()
        pageKeys.removeAll()
        for uuid in Array(leaving.keys) { finishLeaving(uuid) }
        pointer.stop()
    }
}
