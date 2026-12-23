import SwiftUI
import AppKit
import MuroKit
import ServiceManagement
import os

/// The Muro app: gallery window + settings + menu bar, with the wallpaper
/// engine embedded (one process, one config, instant hot-reload).
@MainActor
final class MuroAppDelegate: NSObject, NSApplicationDelegate {
    let engine = EngineController()
    private var statusBar: StatusBarController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // First, before anything in Muro can play a video.
        ScreenTime.stopCountingVideo()
        // Read here and nowhere later. The launch Apple event only sits on the
        // queue while the app is starting, so by the time anything else could
        // ask, the answer is gone.
        Self.recordLaunchKind()
        // After reading, never before: this is what sets the flag that the
        // line above consumes.
        watchForSessionEnd()
        // Before launch finishes, or a muro:// link that opens Muro is lost.
        RemoteLinks.install()
        // The same for a click on an update notification.
        UpdateNotifications.shared.installDelegate()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The look first, so every window and the menu bar panel open in it.
        Appearance.shared.start()
        Self.applyActivationPolicy()
        engine.onRestingChange = { resting in AppStore.shared.desktopResting = resting }
        AppStore.shared.replayDesktop = { [weak self] in self?.engine.replayAll() }
        AppStore.shared.showSongVideo = { [weak self] video, shapes, loop in
            self?.engine.setSongVideo(video, shapes: shapes, loopSeconds: loop)
        }
        SongMatching.shared.desktopTime = { [weak self] in self?.engine.songPlaybackTime }
        AppStore.shared.showSongWords = { [weak self] words in self?.engine.songLyrics = words }
        engine.start()
        AppStore.shared.startSongMatching()
        statusBar = StatusBarController(store: AppStore.shared)
        // Looking for a new version of Muro, about once an hour (6.4).
        UpdateNotifications.shared.start()
        UpdateCenter.shared.start()
        RemoteLinks.launched()
        watchForHideKey()
        watchForCloseKey()

        // A launch is not a request to see the gallery. Muro lives in the menu
        // bar and keeps running, so the window is asked for, never announced.
        //
        // This used to try to work out whether macOS or a person had started
        // the app, and stay quiet only for the first. That read is wrong on
        // any Mac it cannot prove itself on: no launch Apple event arrives for
        // an `SMAppService` start, and the shutdown flag it falls back to is
        // missing when launch at login is off or the Mac lost power. So the
        // window appeared for some people and not others, on the same build,
        // which is exactly why nobody could reproduce it on demand.
        //
        // Nothing is inferred now. Every way a person can ask for the gallery
        // goes through `showMainWindow()`: clicking Muro while it runs, and
        // the menu bar dropdown. Both call the suppression off.
        //
        // The single exception is the first launch after installing, where a
        // menu bar icon and nothing else would read as an app that failed to
        // start.
        //
        // A welcome that was never finished is shown the same way, so quitting
        // in the middle of it brings it back rather than losing it.
        let firstLaunch = Self.isFirstEverLaunch()
        if firstLaunch { AppStore.shared.beginWelcome() }
        // What's New opens by itself once after an update, the first time the
        // gallery is on screen (`RootView`). Not on a new install: the welcome
        // is that person's introduction, and they have nothing to compare.
        if firstLaunch {
            WhatsNew.markSeen()
        } else if !WhatsNew.seenCurrent {
            AppStore.shared.whatsNewPending = true
        }
        if firstLaunch || AppStore.shared.welcomeActive {
            NSApp.activate(ignoringOtherApps: true)
            // A new install starts with both battery savers on. They were off
            // until someone found them in Settings, which is the opposite of
            // what an app promising very low CPU should do by default (full
            // check, 2026-10-01). Only here, so nothing changes for anyone
            // who already has Muro: their choice, or the old default, stays.
            // Pausing while the Mac is hot follows them, for the same reason.
            if firstLaunch {
                AppStore.shared.setAutoPauseLowPower(true)
                AppStore.shared.setAutoPauseBattery(true)
                AppStore.shared.setAutoPauseHot(true)
            }
        } else if UpdateRelaunch.consume() {
            // Opened again by Update: back on the gallery, where What's New
            // shows what changed, as the card on Home said it would.
            showMainWindow()
            AppStore.shared.presentWhatsNewAfterUpdate()
        } else {
            // No time limit. Any request for the gallery ends this
            // immediately, and a launch that is slow to put the window up must
            // not outlast the thing watching for it.
            GalleryLaunchSuppressor.shared.start()
            mainWindow?.orderOut(nil)
        }
    }

    /// Opening an app that is already running, from Spotlight, the Dock or
    /// Finder. Without this the click did nothing at all: the window is only
    /// ordered out, not closed, so nothing reopened it and the only way back
    /// in was the menu bar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.applyActivationPolicy()
        showMainWindow()
        return true
    }

    /// Re-assert the Dock setting whenever Muro comes to the front.
    ///
    /// Launching an already-running Muro from Spotlight left an icon in the
    /// Dock even with "Show Dock icon" switched off, and it stayed there. The
    /// only cure anyone found was opening Settings and flicking that toggle on
    /// and off, which is nothing more than calling `setActivationPolicy`
    /// again. So call it again here, where it costs nothing and no one has to
    /// know the trick.
    func applicationDidBecomeActive(_ notification: Notification) {
        Self.applyActivationPolicy()
    }

    /// Command-H, when Muro has no menu bar to answer it.
    ///
    /// With the Dock icon off Muro is an accessory app, which has no menu bar,
    /// so it has no Hide item and nothing responds to the key at all: AppKit
    /// beeps. Hiding is an older habit than the Dock and the people who switch
    /// the Dock icon off are exactly the people who use it.
    ///
    /// The windows are put away rather than the app being marked hidden. Waking
    /// a hidden app is defined as putting every window it hid back on screen,
    /// and opening the menu bar dropdown wakes the app, so a real hide came
    /// straight back up with the dropdown. Windows that were simply ordered out
    /// stay out until someone asks for them, which is always `showMainWindow`.
    ///
    /// With the Dock icon on this stands aside: there is a menu bar, and the
    /// Hide item does the job properly, including bringing the windows back on
    /// command-tab.
    private func watchForHideKey() {
        hideKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.activationPolicy() == .accessory,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "h"
            else { return event }

            MainActor.assumeIsolated {
                for window in muroDocumentWindows where window.isVisible {
                    window.orderOut(nil)
                }
            }
            // Hiding hands the keyboard back to whatever was in front before,
            // and an app left holding it with nothing on screen swallows the
            // next thing typed.
            NSApp.deactivate()
            return nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false   // keep playing wallpapers from the menu bar
    }

    /// Hand the desktop back before going.
    ///
    /// Quitting leaves the screen showing the surface Muro's extension draws,
    /// and after a restart that surface has been seen to come up with nothing
    /// on it: the first quit of the session showed a black desktop, every
    /// later one showed the picture. Nothing had changed on disk in between,
    /// and no repaint had been asked for either, because re-asserting a
    /// picture that is already on the layer changes nothing.
    ///
    /// So the windows come down first, and then the picture is drawn again
    /// while it is the thing on screen. Both halves matter: the repaint has to
    /// land after Muro has stopped covering the desktop.
    func applicationWillTerminate(_ notification: Notification) {
        // While the song's video still covers it, so the picture changes
        // unseen.
        AppStore.shared.songWillQuit()
        engine.stopAll()
        LockScreenService.repaintDesktopStill()
    }

    // MARK: - Helpers

    /// The Dock icon setting, applied. Idempotent, so it is safe to call on
    /// every activation.
    static func applyActivationPolicy() {
        let showDock = UserDefaults.standard.object(forKey: "showDockIcon") as? Bool ?? true
        let wanted: NSApplication.ActivationPolicy = showDock ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        NSApp.setActivationPolicy(wanted)
    }

    /// Write down how this launch began. Evidence only: nothing decides
    /// anything from it any more.
    ///
    /// It used to be the test for whether to show the gallery, and it was not
    /// good enough to be one. The launch Apple event carries the answer for a
    /// classic login item, an `oapp` event whose `prdt` parameter is `lgit`,
    /// but Muro registers with `SMAppService.mainApp` and those starts arrive
    /// without it. The fallback, "the last session ended with the Mac and Muro
    /// is a login item", is missing whenever launch at login is off or the Mac
    /// went down without warning. Both hold on this machine and fail on
    /// somebody else's, which is what made the reports irreproducible.
    ///
    /// The line is kept because a future report deserves an answer better than
    /// another guess, and because whether an `oapp` event arrives at all for an
    /// `SMAppService` start is still an open question worth one line of proof:
    ///   log show --last 10m --predicate 'subsystem == "com.mrrockysl.muro"'
    ///
    /// notice, not info. Info level lives in a memory buffer that is dropped
    /// on its own schedule, and the whole point of this line is to still be
    /// readable after a restart. Notice is written to disk.
    private static func recordLaunchKind() {
        let defaults = UserDefaults.standard
        let sessionEnded = defaults.bool(forKey: sessionEndedKey)
        defaults.set(false, forKey: sessionEndedKey)

        let event = NSAppleEventManager.shared().currentAppleEvent
        let openEvent = event?.eventID == kAEOpenApplication
        let appleEvent = launchedAsLoginItem()
        let isLoginItem = SMAppService.mainApp.status == .enabled

        launchLog.notice(
            "openEvent=\(openEvent, privacy: .public) appleEvent=\(appleEvent, privacy: .public) sessionEnded=\(sessionEnded, privacy: .public) loginItem=\(isLoginItem, privacy: .public)"
        )
    }

    /// True only the first time this Mac ever runs Muro.
    ///
    /// Deliberately not a guess about who started the app, which is the thing
    /// that kept getting this wrong: it is a fact written down once and never
    /// true again. An install that predates the flag is not a first launch,
    /// and the config it has already written is what says so.
    private static func isFirstEverLaunch() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: firstLaunchKey) { return false }
        defaults.set(true, forKey: firstLaunchKey)
        let config = EngineConfig.configURL(root: LibraryManifest.defaultRoot())
        return !FileManager.default.fileExists(atPath: config.path)
    }

    /// The launch Apple event's own answer. Conclusive when present, absent
    /// for `SMAppService` starts, which is why it is only half the test.
    private static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication
        else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?
            .enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Record that this session ended with the Mac rather than with someone
    /// quitting Muro. Read, and cleared, by `recordLaunchKind()` next time.
    private func watchForSessionEnd() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { _ in
            let defaults = UserDefaults.standard
            defaults.set(true, forKey: Self.sessionEndedKey)
            // The Mac is going down and Muro can be killed before the periodic
            // flush, which would lose the one fact the next launch needs.
            defaults.synchronize()
        }
    }

    fileprivate static let sessionEndedKey = "sessionEndedWithSystem"
    fileprivate static let firstLaunchKey = "hasLaunchedBefore"

    /// Held for the life of the app. A local monitor is removed by handing this
    /// token back, so losing it would leak the monitor.
    private var hideKeyMonitor: Any?
    private var closeKeyMonitor: Any?

    /// Command-W on the gallery puts it away, the same as its red button, for
    /// the reason given at `makeCloseHideTheGallery`. Every other window,
    /// Settings included, closes as it always has.
    private func watchForCloseKey() {
        closeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "w"
            else { return event }

            let putAway = MainActor.assumeIsolated { () -> Bool in
                guard NSApp.keyWindow?.title == MuroWindow.gallery else { return false }
                putGalleryAway()
                return true
            }
            return putAway ? nil : event
        }
    }
}

/// Why the gallery did or did not appear at this launch. One line per start.
private let launchLog = Logger(subsystem: "com.mrrockysl.muro", category: "launch")

@main
struct MuroApp: App {
    @NSApplicationDelegateAdaptor(MuroAppDelegate.self) var delegate
    @StateObject private var store = AppStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // Registered here rather than in a window's `onAppear`, because this
        // body is evaluated while Muro starts whether or not a window is ever
        // shown, and a launch at login never shows one. See `WindowOpener`.
        let _ = WindowOpener.shared.install(
            gallery: { openWindow(id: "main") },
            settings: { openWindow(id: "settings") },
            looks: { openWindow(id: "looks") }
        )

        Window(MuroWindow.gallery, id: "main") {
            RootView()
                .environmentObject(store)
                // Its cards let go of their pictures while the window is hidden.
                .tracksGalleryVisibility()
                .muroColorScheme()
                .onAppear {
                    // Here rather than in the delegate: the window is what is
                    // being reconfigured, and by the time its content appears
                    // it definitely exists. Re-applied on every appearance, so
                    // it survives the window being rebuilt.
                    makeMinimiseHideTheWindow(titled: MuroWindow.gallery)
                    makeCloseHideTheGallery()
                }
        }
        .defaultSize(width: GallerySize.opening.width, height: GallerySize.opening.height)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L("Settings…")) {
                    openSettingsWindow()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        Window(MuroWindow.settings, id: "settings") {
            SettingsView()
                .environmentObject(store)
                .muroColorScheme()
                .onAppear { makeMinimiseHideTheWindow(titled: MuroWindow.settings) }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        // Match the Song's looks (6.4), opened from Settings.
        Window(MuroWindow.looks, id: "looks") {
            LooksWindowContent()
                .environmentObject(store)
                .muroColorScheme()
                .onAppear { makeMinimiseHideTheWindow(titled: MuroWindow.looks) }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        // The welcome's small window, until its film has the window full size.
        let welcoming = store.welcomeActive && !store.welcomeHandoff
        ZStack(alignment: .top) {
            Color.muroBG.ignoresSafeArea()

            // The gallery is not built under the welcome until its window has
            // grown to the gallery's size: a gallery laid out at the welcome's
            // size would be laid out again, and its minimum size would pull
            // the window, in the middle of the grow.
            if !store.welcomeActive || store.welcomeHandoff {
                // A straight crossfade. The per-tab .id makes SwiftUI treat
                // each page as insert/remove so the transition actually fires.
                //
                // No slide here, unlike everywhere else in the app. See
                // `.muroTab`: these are whole windows, so moving one moves its
                // background and resizes the glass tray's corners with it.
                Group {
                    switch store.tab {
                    case .home: HomeView()
                    case .explore: ExploreView()
                    case .apple: AppleGalleryView()
                    case .library: LibraryView()
                    }
                }
                .id(store.tab)
                .transition(.opacity)

                TopBarBackdrop()
                TopBar()

                if let preview = store.previewItem {
                    PreviewView(itemID: preview.id)
                        .zIndex(10)
                        .transition(.opacity)
                }

                // Over everything, top bar included, so the section waits for it.
                if store.appleNoticeOpen, store.tab == .apple {
                    AppleNoticeCard()
                        .zIndex(20)
                        .transition(.opacity)
                }
            }

            if store.welcomeActive {
                WelcomeFlow()
                    .zIndex(100)
                    .transition(.opacity)
            }
        }
        // While the greeting is up its window sets its own size; the floor
        // only has to stay out of its way.
        .frame(minWidth: welcoming ? 600 : GallerySize.opening.width,
               minHeight: welcoming ? 400 : GallerySize.opening.height)
        .animation(.muroTab, value: store.tab)
        .animation(.easeInOut(duration: 0.18), value: store.previewItem?.id)
        .animation(.easeOut(duration: 0.2), value: store.appleNoticeOpen)
        .alert(L("Couldn’t set wallpaper"), isPresented: Binding(
            get: { store.applyError != nil },
            set: { if !$0 { store.applyError = nil } }
        )) {
            Button(L("OK"), role: .cancel) { store.applyError = nil }
        } message: {
            Text(store.applyError ?? L("Unknown error"))
        }
        .alert(L("Couldn’t import video"), isPresented: Binding(
            get: { store.importError != nil },
            set: { if !$0 { store.importError = nil } }
        )) {
            Button(L("OK"), role: .cancel) { store.importError = nil }
        } message: {
            Text(store.importError ?? L("Unknown error"))
        }
        .sheet(item: $store.pendingDelete) { request in
            ConfirmDeleteView(request: request)
                .environmentObject(store)
        }
        .sheet(isPresented: $store.whatsNewOpen) {
            WhatsNewView()
                .environmentObject(store)
        }
        // The first time the gallery is seen after an update. Muro starts at
        // login with its window put away, so this waits for a person to open
        // it, then gives the window a moment to finish appearing before the
        // sheet comes down over it.
        .onReceive(GalleryVisibility.shared.$isHidden) { hidden in
            guard !hidden, store.whatsNewPending else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard !GalleryVisibility.shared.isHidden else { return }
                store.presentWhatsNewIfDue()
            }
        }
        // The lock screen is set, macOS just has not noticed. A dead-end
        // error here is what people reported; this says what finishes it and
        // offers the button that gets them there.
        .alert(L("One more step"), isPresented: $store.lockScreenNeedsSystemSettings) {
            Button(L("Open System Settings")) {
                store.lockScreenNeedsSystemSettings = false
                openWallpaperSettings()
            }
            Button(L("Later"), role: .cancel) { store.lockScreenNeedsSystemSettings = false }
        } message: {
            Text(L("Muro set your lock screen wallpaper but macOS has not picked it up yet. Open System Settings, go to Wallpaper, and choose Muro to finish it."))
        }
        // A damaged library.json stops every edit, because Muro will not write
        // over a list it could not read. Saying so is the difference between
        // an app protecting the user's library and an app that has silently
        // stopped responding.
        .alert(L("Muro cannot read your wallpaper list"), isPresented: $store.libraryUnreadable) {
            Button(L("Show the File")) {
                store.libraryUnreadable = false
                NSWorkspace.shared.activateFileViewerSelecting([
                    LibraryManifest.manifestURL(root: store.root)
                ])
            }
            Button(L("Later"), role: .cancel) { store.libraryUnreadable = false }
        } message: {
            Text(L("Your wallpapers are safe on disk, and Muro has stopped rather than overwrite the list with an empty one. Liking, importing and downloading will not work until library.json is repaired or moved out of Muro's folder."))
        }
        .alert(
            Text(store.deleteNotice?.title ?? ""),
            isPresented: Binding(
                get: { store.deleteNotice != nil },
                set: { if !$0 { store.deleteNotice = nil } }
            )
        ) {
            Button(L("OK"), role: .cancel) { store.deleteNotice = nil }
        } message: {
            Text(store.deleteNotice?.message ?? "")
        }
        // Every dropdown and right-click menu in the main window draws here
        // rather than in a popover of its own.
        .menuHost()
    }
}

/// System Settings, Wallpaper pane. The lock screen's manual fallback: the
/// user picking Muro there is the same acquire WallpaperAgent skipped.
@MainActor
func openWallpaperSettings() {
    let pane = "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"
    guard let url = URL(string: pane) else { return }
    NSWorkspace.shared.open(url)
}
