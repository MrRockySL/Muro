import Foundation
import IOKit.ps
import notify

/// Preferences are written by the main Muro app into the extension container.
/// Lock-screen playback is intentionally the safe default: the existing Muro
/// window engine remains the only component allowed to animate the desktop.
final class ExtensionPreferences: @unchecked Sendable {
    static let shared = ExtensionPreferences()

    private struct FileContents: Codable {
        var alwaysPauseDesktop: Bool
        /// Muro's two battery savers. Not in a file an older Muro wrote.
        var autoPauseLowPower: Bool?
        var autoPauseBattery: Bool?
    }

    private let lock = NSLock()
    private var pauseDesktop = true
    private var autoPauseLowPower = false
    private var autoPauseBattery = false

    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("muro-prefs.json")
    }

    private init() {
        reload()
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, _, _, _, _ in ExtensionPreferences.shared.reloadAndApply() },
            "com.mrrockysl.muro.wallpaper.preferences-changed" as CFString,
            nil,
            .deliverImmediately
        )
        // The app posts this whenever it stages or removes a video. The one
        // case that needs an answer is a playlist or automation step on the
        // lock screen or the screen saver; everything else is left alone.
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, _, _, _, _ in RendererState.shared.handleLibraryChanged() },
            "com.mrrockysl.muro.wallpaper.library-changed" as CFString,
            nil,
            .deliverImmediately
        )
        // Match the Song: the words of the song on the lock screen or the
        // screen saver changed, or how far into the song it is.
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, _, _, _, _ in RendererState.shared.updateSongWords() },
            SongLyricsShare.notification as CFString,
            nil,
            .deliverImmediately
        )
    }

    var alwaysPauseDesktop: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pauseDesktop
    }

    /// Whether Muro's battery savers pause wallpapers right now, by the rule
    /// the desktop follows (MuroKit's `PowerMonitor.swift`, built into this
    /// target too). Read here rather than told by Muro, which does not run at
    /// the login window.
    var powerPauses: Bool {
        lock.lock()
        let lowPower = autoPauseLowPower
        let battery = autoPauseBattery
        lock.unlock()
        return powerPausesPlayback(
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            lowBattery: battery && PowerMonitor.readLowBattery(),
            autoPauseLowPower: lowPower,
            autoPauseBattery: battery
        )
    }

    /// The app writes preferences and the desktop still through the same
    /// notification, so both are picked up here.
    func reloadAndApply() {
        reload()
        RendererState.shared.refreshDesktopStill()
    }

    private func reload() {
        guard let data = try? Data(contentsOf: Self.url),
              let contents = try? JSONDecoder().decode(FileContents.self, from: data)
        else { return }
        lock.lock()
        pauseDesktop = contents.alwaysPauseDesktop
        autoPauseLowPower = contents.autoPauseLowPower ?? false
        autoPauseBattery = contents.autoPauseBattery ?? false
        lock.unlock()
    }
}

final class ExtensionPlaybackCoordinator: @unchecked Sendable {
    static let shared = ExtensionPlaybackCoordinator()
    private var tokens: [NSObjectProtocol] = []

    private init() {
        _ = ExtensionPreferences.shared
        let center = DistributedNotificationCenter.default()
        tokens.append(center.addObserver(
            forName: .init("com.apple.screenIsLocked"),
            object: nil,
            queue: nil
        ) { _ in
            RendererState.shared.setPresentation(mode: "locked", activity: "active")
        })
        tokens.append(center.addObserver(
            forName: .init("com.apple.screenIsUnlocked"),
            object: nil,
            queue: nil
        ) { _ in
            RendererState.shared.setPresentation(mode: "default", activity: "active")
        })
        // Logging in at the login window is not an unlock and posts neither of
        // the two above. A surface created there is playing because the screen
        // was covered, and without this it would carry on playing behind the
        // desktop once somebody logged in. It also repaints, because logging
        // in is the moment the desktop is first looked at.
        for name in ["com.apple.sessionDidMoveOnConsole", "com.apple.sessionDidMoveOffConsole"] {
            tokens.append(center.addObserver(
                forName: .init(name),
                object: nil,
                queue: nil
            ) { _ in
                RendererState.shared.refreshDesktopStill()
            })
        }
        // Low Power Mode, and the battery or its charger. The lock screen may
        // have to stop, or play again.
        tokens.append(NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: nil
        ) { _ in
            RendererState.shared.powerChanged()
        })
        var powerToken: Int32 = 0
        notify_register_dispatch(
            kIOPSNotifyAnyPowerSource, &powerToken, RendererState.lifecycleQueue
        ) { _ in
            RendererState.shared.powerChanged()
        }
    }
}
