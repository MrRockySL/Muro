import AppKit
import AVFoundation

/// Owns one wallpaper window on one screen: a borderless, click-through
/// window seated just below the desktop icons, containing an AVPlayerLayer
/// that loops a video via AVPlayerLooper (seek-free, no loop hitch).
///
/// Playback pauses whenever the window is not actually visible — fullscreen
/// app covering the desktop, screen locked, or displays asleep — so the
/// engine costs 0% CPU exactly when nobody can see the wallpaper.
public final class WallpaperWindowController {
    private let window: NSWindow
    private var player: AVQueuePlayer
    private var playerLayer: AVPlayerLayer
    private var looper: AVPlayerLooper?
    private var observers: [NSObjectProtocol] = []
    /// The video on screen, or on its way there. Nil while a song shows as
    /// its picture, which no video is on screen for yet.
    private var currentURL: URL?

    /// A wallpaper change builds a second player on a second layer above the
    /// first, and only takes the old one down once the new one has a frame to
    /// show. Swapping the item on the single existing layer would blink black
    /// while the new file loads, which at the ten second steps automations
    /// allow would be constant.
    private struct PendingVideo {
        let player: AVQueuePlayer
        let layer: AVPlayerLayer
        let looper: AVPlayerLooper
        let sound: SoundBuild
        /// How long it takes over, `crossfadeSeconds` unless asked otherwise.
        var crossfade: TimeInterval = WallpaperWindowController.crossfadeSeconds
        /// The song it is a video of, when that song is on screen already:
        /// it plays in the song's own layer.
        var stage: SongStage?
        /// It holds its last frame at its end instead of starting over.
        var playsOnce = false
    }

    /// Match the Song: a song on this screen. Its picture is there at once,
    /// and its videos play over it in the same layer, each starting at the
    /// moment the screen is at. So the picture begins to move without
    /// anything jumping, even while the song is still fading in over what
    /// was there before.
    private final class SongStage {
        let layer = CALayer()
        /// The moment of the song's loop its picture shows.
        let time: TimeInterval
        /// A video of it shows, and says where in the loop the screen is.
        var plays = false

        init(_ picture: SongPicture, frame: CGRect) {
            time = picture.time
            layer.frame = frame
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer.contentsGravity = .resizeAspectFill
            layer.masksToBounds = true
            layer.contents = picture.image
            // It fades as one picture, whatever plays in it.
            layer.allowsGroupOpacity = true
        }
    }

    /// The song on screen, from its picture until something else has taken
    /// its place.
    private var song: SongStage?

    /// A video on screen, to take off it once something covers it.
    private struct OnScreen {
        let player: AVQueuePlayer
        let layer: AVPlayerLayer
        let looper: AVPlayerLooper?

        func takeDown() {
            looper?.disableLooping()
            player.pause()
            player.removeAllItems()
            layer.player = nil
            layer.removeFromSuperlayer()
        }
    }

    private var onScreen: OnScreen { OnScreen(player: player, layer: playerLayer, looper: looper) }

    /// Nothing plays under the song's picture: what it covered has been
    /// taken off, or this display had no live wallpaper of its own.
    private var isPlayerEmpty = false

    /// Issue #54. How a looper was built: whether its file has sound, whether
    /// it plays it, and where its first real frame sits (`LoopRange.Built`).
    private struct SoundBuild {
        var hasSound = false
        var playsSound = false
        var pictureStart: CMTime = .zero

        init() {}

        init(_ built: LoopRange.Built, sound: Bool) {
            hasSound = built.hasSound
            playsSound = sound && built.hasSound
            pictureStart = built.pictureStart
        }
    }

    private var pending: PendingVideo?
    private var readyObservation: NSKeyValueObservation?
    private var seekObservation: NSKeyValueObservation?
    private var swapTimeout: DispatchWorkItem?
    private lazy var seeThrough = SeeThrough(window)

    /// The crossfade is short on purpose: long enough not to read as a cut,
    /// short enough that two videos are rarely decoding at once. The lock
    /// screen and screen saver use the same length and curve
    /// (`RendererState.stepCrossfade` in the extension), so a playlist changes
    /// alike on all three.
    private static let crossfadeSeconds = 0.6

    /// Both the visible player and any swap still in flight, so a pause or a
    /// speed change never leaves the incoming video out of step.
    private var allPlayers: [AVQueuePlayer] {
        (isPlayerEmpty ? [] : [player]) + (pending.map { [$0.player] } ?? [])
    }

    /// True while a condition (lock/sleep/occlusion/user pause) is holding
    /// playback. Playback resumes only when every hold is released.
    private var holds = Set<String>()
    private var pauseAfterSeconds: Int?
    private var settleTimer: Timer?
    private var desiredRate: Float = 1.0
    /// Settings toggle. Off means the wallpaper keeps playing even when it is
    /// covered, which costs CPU for something nobody can see, so it stays on
    /// unless the user deliberately turns it off.
    private var autoPauseFullScreen = true
    /// Issue #22. The two desktop switches from Settings, and whether an app
    /// window was open on this screen at the engine's last look. Nil until the
    /// first look, so the first reading is never taken for the desktop
    /// clearing.
    private var playOnlyOnDesktop = false
    private var replayOnClearDesktop = false
    private var desktopCovered: Bool?
    /// Issue #54. Whether this screen's live wallpaper plays its sound. The
    /// engine decides it for each screen (`WallpaperSound`). A screen that is
    /// not heard plays the picture alone, as every screen always did.
    private var soundOn = false
    /// How the looper on screen was built, for the sound.
    private var soundBuild = SoundBuild()
    /// Match the Song's words over the song's video (Lyrics and Verse), and
    /// what they were last told.
    private var songWords: SongLyricsLayer?
    private var songOverlay: SongLyricsOverlay?

    public convenience init(screen: NSScreen, videoURL: URL, sound: Bool = false) {
        self.init(screen: screen, video: videoURL, sound: sound)
    }

    /// A display that shows a song before anything else: its picture, ready
    /// as the window comes up, and its video once that is made.
    public convenience init(screen: NSScreen, songPicture: SongPicture) {
        self.init(screen: screen, video: nil, sound: false)
        onScreen.takeDown()
        let stage = SongStage(songPicture, frame: bounds)
        window.contentView?.layer?.addSublayer(stage.layer)
        song = stage
    }

    private init(screen: NSScreen, video videoURL: URL?, sound: Bool) {
        window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // One below the desktop icon layer: video sits above the static
        // wallpaper, below the icons — icons stay visible and clickable.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        // Hiding an app hides every window it owns, and the wallpaper is one
        // of Muro's windows, so command-H took the desktop down with it and
        // left the plain background showing. Hiding is meant to put an app's
        // interface away, not to switch the wallpaper off, so this window opts
        // out of it and keeps playing while the rest of Muro disappears.
        window.canHide = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none

        player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false

        playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill

        let contentView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        contentView.wantsLayer = true
        playerLayer.frame = contentView.bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        contentView.layer?.addSublayer(playerLayer)
        window.contentView = contentView

        currentURL = videoURL
        soundOn = sound
        guard let videoURL else {
            isPlayerEmpty = true
            return
        }
        let built = LoopRange.make(player: player, url: videoURL, sound: sound)
        looper = built.looper
        soundBuild = SoundBuild(built, sound: sound)
        player.isMuted = !soundBuild.playsSound
    }

    /// The whole of the window, for a layer that fills it.
    private var bounds: CGRect { window.contentView?.bounds ?? CGRect(origin: .zero, size: window.frame.size) }

    // MARK: - Changing wallpaper without rebuilding the window

    /// Replaces the looping video on this screen, crossfading to it.
    ///
    /// The engine used to answer a wallpaper change by destroying this whole
    /// controller and building a new NSWindow and AVPlayer, which flashed
    /// black and spiked CPU on every switch.
    ///
    /// `crossfade` is how long the new video takes to fade in, the usual
    /// short one when nil. `keepTime` starts the new video where the old one
    /// is, for two videos that move the same way (Match the Song's), so the
    /// change is only a change of colour. `loop` is the seconds the new
    /// video's motion takes to come round, when that is not its length: a
    /// song's quick video holds only part of its loop (`LoopRange.joinTime`).
    /// `ofSongOnScreen` is a video of the song this screen shows already, by
    /// its picture or an earlier video, and plays in the song's own layer.
    /// `playsOnce` holds its last frame at its end, for a quick video whose
    /// loop is late: a picture that waits, where starting over would jump.
    public func setVideo(
        url: URL, sound: Bool = false, crossfade: TimeInterval? = nil, keepTime: Bool = false,
        loop: TimeInterval? = nil, ofSongOnScreen: Bool = false, playsOnce: Bool = false
    ) {
        guard url != currentURL else { return }
        currentURL = url
        soundOn = sound
        discardPendingSwap()
        let stage = ofSongOnScreen ? song : nil

        let nextPlayer = AVQueuePlayer()
        nextPlayer.isMuted = true
        nextPlayer.preventsDisplaySleepDuringVideoPlayback = false

        let nextLayer = AVPlayerLayer(player: nextPlayer)
        nextLayer.videoGravity = .resizeAspectFill
        nextLayer.frame = bounds
        nextLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        nextLayer.opacity = 0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (stage?.layer ?? window.contentView?.layer)?.addSublayer(nextLayer)
        CATransaction.commit()

        let built = LoopRange.make(player: nextPlayer, url: url, sound: sound)
        pending = PendingVideo(
            player: nextPlayer, layer: nextLayer, looper: built.looper,
            sound: SoundBuild(built, sound: sound),
            crossfade: crossfade ?? Self.crossfadeSeconds,
            stage: stage, playsOnce: playsOnce
        )
        if keepTime { startWhereTheOldOneIs(nextPlayer, loop: loop, firstFrame: built.pictureStart) }
        // The outgoing wallpaper's sound stops as the change begins. The
        // incoming one is heard once it is the one on screen.
        player.isMuted = true
        // A new wallpaper is a new chance to watch it move, including every
        // automation and playlist step.
        release("settled")
        armSettleTimer()
        if holds.isEmpty { nextPlayer.playImmediately(atRate: desiredRate) }

        // `isReadyForDisplay` is the layer saying it has a frame to draw. Only
        // then is it safe to take the outgoing video away.
        readyObservation = nextLayer.observe(
            \.isReadyForDisplay, options: [.initial, .new]
        ) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async { self?.completeSwap() }
        }

        // A damaged or unreadable file may never become ready. Rather than
        // leave a dead layer stacked on the window forever, give up and show
        // it anyway after a moment.
        let timeout = DispatchWorkItem { [weak self] in self?.completeSwap() }
        swapTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
    }

    /// Match the Song: shows a song as its picture, over whatever is on
    /// screen. Its video follows with `setVideo`, as soon as it is made.
    public func showSong(_ picture: SongPicture) {
        currentURL = nil
        discardPendingSwap()
        // As with a new video: the outgoing wallpaper's sound stops as the
        // change begins, and a song has none of its own.
        player.isMuted = true
        soundBuild = SoundBuild()

        let next = SongStage(picture, frame: bounds)
        let covered = onScreen
        let before = song
        song = next
        // From nothing to all of it by name: a layer this new has no opacity
        // on screen yet for Core Animation to start from by itself.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = EngineController.songCrossfade
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            // Nobody can see what it covers any more, so nothing plays there.
            covered.takeDown()
            before?.layer.removeFromSuperlayer()
            if let self, self.player === covered.player { self.isPlayerEmpty = true }
        }
        window.contentView?.layer?.addSublayer(next.layer)
        next.layer.add(fade, forKey: "song")
        CATransaction.commit()
        // A new song is a new chance to watch it move, as in `setVideo`.
        armSettleTimer()
        EngineLog.log("switched to the picture of \(picture.key)")
    }

    /// How far into its loop the screen is: the moment a song's picture
    /// shows, or how far into its file the video on screen is, so Match the
    /// Song's next picture can start where the screens are. Nil before it
    /// has a time.
    public var playbackTime: TimeInterval? {
        moment.map(\.seconds)
    }

    private var moment: CMTime? {
        if let song, !song.plays { return CMTime(seconds: song.time, preferredTimescale: 600) }
        let now = player.currentTime()
        return now.isNumeric ? now : nil
    }

    /// Starts `next` at the moment of the loop the video on screen is at,
    /// once it can be moved: asked before its file is open, a seek is not
    /// always kept. A shorter loop (one look of a song's 15 seconds after
    /// the Cover Wall's minute) is joined at the same moment of its own, and
    /// a quick video at the moment among its frames (`LoopRange.joinTime`).
    private func startWhereTheOldOneIs(_ next: AVQueuePlayer, loop: TimeInterval?, firstFrame: CMTime) {
        let seek = { [weak self, weak next] in
            guard let self, let next else { return }
            guard let now = self.moment, now > .zero else { return }
            guard let length = next.currentItem?.duration, length.isNumeric, length > .zero else {
                next.seek(to: now, toleranceBefore: .zero, toleranceAfter: .zero)
                return
            }
            let start = firstFrame.isNumeric ? firstFrame.seconds : 0
            let time = LoopRange.joinTime(
                now: now.seconds, loop: loop ?? length.seconds, start: start, end: length.seconds
            )
            // Where it starts by itself: a quick video begins with the very
            // frame the song's picture shows.
            guard abs(time - start) > 0.001 else { return }
            let target = time == now.seconds ? now : CMTime(seconds: time, preferredTimescale: 600)
            next.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if next.currentItem?.status == .readyToPlay {
            seek()
            return
        }
        seekObservation = next.currentItem?.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .readyToPlay else { return }
            DispatchQueue.main.async {
                self?.seekObservation = nil
                seek()
            }
        }
    }

    private func completeSwap() {
        guard let incoming = pending else { return }
        pending = nil
        readyObservation = nil
        seekObservation = nil
        swapTimeout?.cancel()
        swapTimeout = nil

        let outgoing = onScreen
        let stage = incoming.stage
        // A song's first video covers only the song's picture. What the
        // picture covers in turn may still be seen while it fades in, and
        // goes by itself when it has (`showSong`).
        let startsFromPicture = stage.map { !$0.plays } ?? false
        stage?.plays = true
        // Anything else covers the song that was here, picture and all.
        let leaving = stage == nil ? song : nil
        if stage == nil { song = nil }

        player = incoming.player
        playerLayer = incoming.layer
        looper = incoming.looper
        isPlayerEmpty = false
        soundBuild = incoming.sound
        player.isMuted = !soundBuild.playsSound
        if incoming.playsOnce {
            incoming.looper.disableLooping()
            // Only now: the looper sets this for itself while it loops.
            player.actionAtItemEnd = .pause
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(incoming.crossfade)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setCompletionBlock {
            guard startsFromPicture else {
                outgoing.takeDown()
                leaving?.layer.removeFromSuperlayer()
                return
            }
            // Covered now, unless the video never came.
            if incoming.layer.isReadyForDisplay { stage?.layer.contents = nil }
        }
        incoming.layer.opacity = 1
        CATransaction.commit()

        EngineLog.log("switched to \(currentURL?.lastPathComponent ?? "nothing")")
        // The sound was turned on or off while this change was in flight.
        if soundBuild.hasSound, soundBuild.playsSound != soundOn {
            DispatchQueue.main.async { [weak self] in self?.rebuildForSound() }
        }
    }

    /// Drops a swap that never completed, e.g. two wallpaper changes in quick
    /// succession, so layers cannot pile up on the window.
    private func discardPendingSwap() {
        readyObservation = nil
        seekObservation = nil
        swapTimeout?.cancel()
        swapTimeout = nil
        guard let stale = pending else { return }
        pending = nil
        stale.looper.disableLooping()
        stale.player.pause()
        stale.player.removeAllItems()
        stale.layer.player = nil
        stale.layer.removeFromSuperlayer()
    }

    public func start() {
        if isPlayerEmpty {
            // A song's picture is ready already, and fades in as a static
            // wallpaper does (`StillWindowController`).
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.crossfadeSeconds
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().alphaValue = 1
            }
        } else {
            window.orderFrontRegardless()
            player.playImmediately(atRate: desiredRate)
        }
        installObservers()
        armSettleTimer()
    }

    /// Lets macOS see the desktop picture under this window for a moment, so
    /// this screen's menu bar gets the look that matches it (`MenuBarLook`).
    func letMacOSSeeThePicture(after delays: [TimeInterval]) {
        seeThrough.run(after: delays)
    }

    public func stop() {
        seeThrough.cancel()
        discardPendingSwap()
        settleTimer?.invalidate()
        settleTimer = nil
        player.pause()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observers.removeAll()
        window.orderOut(nil)
    }

    /// Menu-bar play/pause. A user pause is just another hold, so it
    /// composes cleanly with lock/sleep/occlusion.
    public func setUserPaused(_ paused: Bool) {
        paused ? hold("user") : release("user")
    }

    /// Power-driven pause (Low Power Mode / low battery / hot Mac), gated by the
    /// Settings toggles in EngineController. Plain holds, so they compose
    /// with lock/sleep/occlusion/user pause and release cleanly.
    public func setPowerPause(lowPower: Bool, lowBattery: Bool, hot: Bool) {
        lowPower ? hold("low-power-mode") : release("low-power-mode")
        lowBattery ? hold("low-battery") : release("low-battery")
        hot ? hold("hot") : release("hot")
    }

    /// Occlusion pause from Settings. Turning it off releases any occlusion
    /// hold immediately, so the wallpaper resumes without waiting for the
    /// window to become visible again.
    public func setAutoPauseFullScreen(_ enabled: Bool) {
        guard enabled != autoPauseFullScreen else { return }
        autoPauseFullScreen = enabled
        occlusionChanged()
    }

    /// "Pause after": let a wallpaper move for a while when it starts, then
    /// freeze it on a frame. Zero or nil means it never freezes.
    ///
    /// It is an ordinary hold named `settled`, so it composes with lock,
    /// sleep, occlusion and the user pause exactly like the rest, and the
    /// wallpaper only actually resumes when every hold is gone.
    public func setPauseAfter(_ seconds: Int?) {
        let normalized = PauseAfter.normalise(seconds)
        guard normalized != pauseAfterSeconds else { return }
        pauseAfterSeconds = normalized
        armSettleTimer()
    }

    /// Restarts the clock. Called whenever playback genuinely begins again:
    /// a new wallpaper, an unlock, a resume from any other hold.
    private func armSettleTimer() {
        settleTimer?.invalidate()
        settleTimer = nil
        let wasSettled = holds.contains("settled")
        release("settled")
        if wasSettled { onSettledChange?(false) }
        guard let seconds = pauseAfterSeconds, holds.isEmpty else { return }
        let timer = Timer(timeInterval: Double(seconds), repeats: false) { [weak self] _ in
            DispatchQueue.main.async { self?.settle() }
        }
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }

    private func settle() {
        settleTimer = nil
        hold("settled")
        onSettledChange?(true)
    }

    /// Told when Pause After freezes this screen (true) and when it moves
    /// again (false), so the menu bar can say Paused rather than Playing.
    public var onSettledChange: ((Bool) -> Void)?

    /// Plays again after Pause After froze it, and starts its clock again:
    /// the menu bar's play button while the wallpaper rests.
    public func replay() {
        armSettleTimer()
    }

    /// Issue #22. "Play only on desktop" is an ordinary hold named
    /// `desktop-covered`, so it composes with lock, sleep, occlusion and the
    /// user pause like the rest. "Replay on clear desktop" starts the Pause
    /// After clock again the moment this screen's desktop clears, the same way
    /// an unlock does. Neither changes how Pause After counts otherwise.
    public func setDesktopRules(playOnlyOnDesktop: Bool, replayOnClearDesktop: Bool) {
        self.replayOnClearDesktop = replayOnClearDesktop
        guard playOnlyOnDesktop != self.playOnlyOnDesktop else { return }
        self.playOnlyOnDesktop = playOnlyOnDesktop
        applyDesktopHold()
    }

    /// The engine's latest look at this screen: true while an app window is
    /// open on it, nil while neither switch is on and nothing is looking.
    public func setDesktopCovered(_ covered: Bool?) {
        guard covered != desktopCovered else { return }
        let wasCovered = desktopCovered
        desktopCovered = covered
        applyDesktopHold()
        if DesktopPlayback.restartsPauseAfter(
            wasCovered: wasCovered, isCovered: covered, replayOnClearDesktop: replayOnClearDesktop
        ) {
            armSettleTimer()
        }
    }

    private func applyDesktopHold() {
        if DesktopPlayback.holds(isCovered: desktopCovered, playOnlyOnDesktop: playOnlyOnDesktop) {
            hold("desktop-covered")
        } else {
            release("desktop-covered")
        }
    }

    /// Issue #54. Gives this screen's live wallpaper its sound, or takes it
    /// away. While a change of wallpaper is in flight, the sound waits for the
    /// incoming one to be on screen (`completeSwap`). A wallpaper without
    /// sound has nothing to change.
    public func setSound(_ on: Bool) {
        guard on != soundOn else { return }
        soundOn = on
        guard pending == nil, soundBuild.hasSound else { return }
        EngineLog.log("sound \(on ? "on" : "off") (\(currentURL?.lastPathComponent ?? "nothing"))")
        rebuildForSound()
    }

    /// The same live wallpaper built again, with its sound or with its
    /// picture alone, and crossfaded in at the frame on screen, so the
    /// picture does not jump. Muting the player would not do: a muted player
    /// still runs the Mac's audio output (`LoopRange.make`).
    private func rebuildForSound() {
        guard pending == nil, soundBuild.hasSound, soundBuild.playsSound != soundOn, let currentURL else { return }

        let nextPlayer = AVQueuePlayer()
        nextPlayer.isMuted = true
        nextPlayer.preventsDisplaySleepDuringVideoPlayback = false

        let nextLayer = AVPlayerLayer(player: nextPlayer)
        nextLayer.videoGravity = .resizeAspectFill
        nextLayer.frame = playerLayer.frame
        nextLayer.autoresizingMask = playerLayer.autoresizingMask
        nextLayer.opacity = 0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.contentView?.layer?.addSublayer(nextLayer)
        CATransaction.commit()

        let built = LoopRange.make(player: nextPlayer, url: currentURL, sound: soundOn)
        let next = SoundBuild(built, sound: soundOn)
        pending = PendingVideo(player: nextPlayer, layer: nextLayer, looper: built.looper, sound: next)
        player.isMuted = true

        // The two items count time from different places when the file
        // opens with a gap, so the frame on screen is found by its distance
        // from the first real frame.
        let now = player.currentTime()
        if now.isNumeric {
            let target = CMTimeAdd(CMTimeSubtract(now, soundBuild.pictureStart), next.pictureStart)
            nextPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if holds.isEmpty { nextPlayer.playImmediately(atRate: desiredRate) }

        readyObservation = nextLayer.observe(
            \.isReadyForDisplay, options: [.initial, .new]
        ) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async { self?.completeSwap() }
        }
        let timeout = DispatchWorkItem { [weak self] in self?.completeSwap() }
        swapTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
    }

    /// Playback speed from Settings (0.5×–1.5×). Applied live when playing.
    public func setPlaybackRate(_ rate: Float) {
        guard abs(rate - desiredRate) > 0.001 else { return }
        desiredRate = rate
        for player in allPlayers where player.rate > 0 { player.rate = rate }
    }

    // MARK: - Visibility-driven pause/resume

    private func installObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window, queue: .main
        ) { [weak self] _ in
            self?.occlusionChanged()
        })

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.hold("display-sleep")
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.release("display-sleep")
        })

        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.hold("screen-lock")
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil, queue: .main
        ) { [weak self] _ in
            // Unlocking is the other moment the issue asks about: the desktop
            // reappears, so it gets its window of motion again.
            self?.release("screen-lock")
            self?.armSettleTimer()
        })
        // After the observers, so an unlock from here on is never missed.
        if ScreenLock.isLocked { hold("screen-lock") }
    }

    // MARK: - Match the Song's words

    /// The words of a song's Lyrics or Verse look over its video, or nil for
    /// none. Each song has its own: the next one's cover is still coming when
    /// they are taken away, and its words come in at that cover's pace, so
    /// one song's words are never read over another's cover. They stop moving
    /// whenever the video does: a still wallpaper costs nothing, words
    /// included.
    public func setSongWords(_ overlay: SongLyricsOverlay?) {
        songOverlay = overlay
        guard let overlay else {
            songWords?.fadeOut(over: Self.crossfadeSeconds)
            songWords = nil
            return
        }
        let words: SongLyricsLayer
        if let existing = songWords {
            words = existing
        } else {
            words = SongLyricsLayer(queue: .main)
            words.layer.zPosition = 100
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            window.contentView?.layer?.addSublayer(words.layer)
            CATransaction.commit()
            songWords = words
            words.setSurface(window.contentView?.bounds.size ?? window.frame.size, scale: window.backingScaleFactor)
            words.setActive(true)
            words.fadeIn(over: EngineController.songCrossfade)
        }
        words.setSurface(window.contentView?.bounds.size ?? window.frame.size, scale: window.backingScaleFactor)
        words.show(overlay.words, layout: overlay.layout, finding: overlay.finding, missing: overlay.missing)
        applySongClock()
    }

    /// How far into the song it is, or, while the video is held, the moment
    /// it stopped at, so the words stand still with it.
    private func applySongClock() {
        guard let words = songWords, let clock = songOverlay?.clock else { return }
        if holds.isEmpty {
            words.setClock(clock)
        } else {
            let now = Date()
            words.setClock(SongClock(position: clock.position(at: now), at: now, playing: false))
        }
    }

    private func occlusionChanged() {
        if window.occlusionState.contains(.visible) || !autoPauseFullScreen {
            release("occluded")
        } else {
            hold("occluded")
        }
    }

    private func hold(_ reason: String) {
        let wasEmpty = holds.isEmpty
        holds.insert(reason)
        // Nothing moves while it is held, so Pause After stops counting too.
        // Left running, it ended during a pause and Play then found the
        // wallpaper already at rest. `release` starts it again.
        settleTimer?.invalidate()
        settleTimer = nil
        if wasEmpty {
            allPlayers.forEach { $0.pause() }
            applySongClock()
            EngineLog.log("paused (\(reason))")
        }
    }

    private func release(_ reason: String) {
        holds.remove(reason)
        guard holds.isEmpty else { return }
        applySongClock()
        let stopped = allPlayers.filter { $0.rate == 0 }
        guard !stopped.isEmpty else { return }
        stopped.forEach { $0.playImmediately(atRate: desiredRate) }
        EngineLog.log("resumed (\(reason) cleared)")
        // Playback really did just start again, so the settle clock starts
        // again with it. Not for `settled` itself, which would loop.
        if reason != "settled" { armSettleTimer() }
    }
}
