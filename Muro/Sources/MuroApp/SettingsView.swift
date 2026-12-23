import SwiftUI
import ServiceManagement
import MuroKit

struct SettingsView: View {
    @EnvironmentObject var store: AppStore

    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    @AppStorage("showDockIcon") private var showDockIcon = true
    @AppStorage("defaultMode") private var defaultMode = "smooth"
    @AppStorage(MenuBarIconStyle.defaultsKey) private var menuBarIcon = MenuBarIconStyle.standard.rawValue

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmRequest: ConfirmRequest?
    @ObservedObject private var downloadFolder = DownloadFolderController.shared
    @ObservedObject private var sync = SyncController.shared
    @ObservedObject private var songs = SongMatching.shared
    @ObservedObject private var updates = UpdateCenter.shared
    @ObservedObject private var notes = UpdateNotifications.shared
    @State private var customPauseAfter = false
    /// macOS's own screen saver delay, not a Muro setting, so it is read from
    /// Apple's preference rather than stored here and re-read whenever this
    /// window comes forward: System Settings can change it behind our back.
    @State private var screenSaverDelay = ScreenSaverDelay.current()
    /// Set the moment the delay is changed, cleared when the window is next
    /// brought forward. It is the only place the user is told that macOS does
    /// not pick a new delay up straight away.
    @State private var screenSaverDelayJustChanged = false
    /// The window keeps this view alive across close/reopen, which used to
    /// preserve the scroll position — reopening must always show the header.
    @State private var scrollToTopOnNextOpen = false

    var body: some View {
        ZStack {
            // System Settings' own window: the plain window colour under the
            // whole window, the transparent title bar included, with the
            // settings in grouped boxes on it. Content scrolls on top.
            Color.sysWindow
                .ignoresSafeArea()

            ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
                    .id("settings-top")

                section(L("GENERAL")) {
                    row(icon: .launchAtLogin, title: L("Launch at Login"),
                        subtitle: L("Starts quietly in the background")) {
                        Toggle("", isOn: $launchAtLogin)
                            .toggleStyle(MuroSwitchStyle())
                            .tint(Color.muroSwitch)
                            .labelsHidden()
                            .onChange(of: launchAtLogin) { _, enabled in
                                setLaunchAtLogin(enabled)
                            }
                    }
                    divider
                    row(icon: .menuBar, title: L("Show Menu Bar Icon"),
                        subtitle: menuBarSubtitle) {
                        Toggle("", isOn: $showMenuBarIcon)
                            .toggleStyle(MuroSwitchStyle())
                            .tint(Color.muroSwitch)
                            .labelsHidden()
                    }
                    divider
                    row(icon: .dockIcon, title: L("Show Dock Icon"),
                        subtitle: L("Off keeps Muro in the menu bar only")) {
                        Toggle("", isOn: $showDockIcon)
                            .toggleStyle(MuroSwitchStyle())
                            .tint(Color.muroSwitch)
                            .labelsHidden()
                            .onChange(of: showDockIcon) { _, on in
                                NSApp.setActivationPolicy(on ? .regular : .accessory)
                                NSApp.activate(ignoringOtherApps: true)
                            }
                    }
                    divider
                    // Light and Dark are macOS's own; System follows the Mac
                    // and changes when it does (owner, 2026-11-22). It changes
                    // at once, in every window and the menu bar.
                    row(icon: .appearance, title: L("Appearance"),
                        subtitle: L("Light, Dark or System")) {
                        CapsuleSegments(
                            options: [AppearanceMode.light, .dark, .system].map { ($0.title, $0.rawValue) },
                            selection: Binding(
                                get: { Appearance.shared.mode.rawValue },
                                set: { Appearance.shared.set(AppearanceMode.saved($0)) }
                            )
                        )
                    }
                    divider
                    // The icon in the menu bar (6.0): the default and the five
                    // the owner picked from ten drawn in Figma. The menu shows
                    // each glyph beside its name, and the menu bar changes the
                    // moment one is chosen (StatusBarController).
                    row(icon: .menuBarIcon, title: L("Menu Bar Icon"),
                        subtitle: L("The icon Muro shows in the menu bar")) {
                        GlassDropdown(width: 170, align: .trailing, options: {
                            MenuBarIconStyle.allCases.map { style in
                                MenuOption(
                                    title: style.title,
                                    checked: currentMenuBarIcon == style,
                                    icon: style.menuBarImage()
                                ) { menuBarIcon = style.rawValue }
                            }
                        }) {
                            HStack(spacing: 6) {
                                Image(nsImage: currentMenuBarIcon.menuBarImage(size: 16))
                                    .renderingMode(.template)
                                    .foregroundStyle(Color.muroInk)
                                    .frame(width: 16, height: 16)
                                Text(currentMenuBarIcon.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.muroInk)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.muroInk.opacity(0.6))
                            }
                            .padding(.leading, 9)
                            .padding(.trailing, 12)
                            .padding(.vertical, 4.65)
                            .glassCapsule(fill: 0.09, stroke: 0.15)
                        }
                    }
                    divider
                    // The language Muro is in (issue #62). It changes at once,
                    // in every window and the menu bar, and it is the same
                    // choice macOS keeps for Muro in its own Language & Region.
                    row(icon: .language, title: L("Language"),
                        subtitle: L("The language Muro is in")) {
                        GlassDropdown(width: 260, align: .trailing, options: {
                            LanguageMenu.options(store: store)
                        }) {
                            HStack(spacing: 6) {
                                Text(LanguageMenu.current)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.muroInk)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.muroInk.opacity(0.6))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .glassCapsule(fill: 0.09, stroke: 0.15)
                        }
                    }
                }

                section(L("PLAYBACK")) {
                    row(icon: .playbackSpeed, title: L("Playback Speed"),
                        subtitle: L("How fast wallpapers play")) {
                        GlassDropdown(width: 120, align: .trailing, options: {
                            [0.5, 0.75, 1.0, 1.25, 1.5].map { speed in
                                MenuOption(
                                    title: speedLabel(speed),
                                    checked: abs(store.playbackSpeed - speed) < 0.01
                                ) { store.setPlaybackSpeed(speed) }
                            }
                        }) {
                            HStack(spacing: 6) {
                                Text(speedLabel(store.playbackSpeed))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.muroInk)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.muroInk.opacity(0.6))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .glassCapsule(fill: 0.09, stroke: 0.15)
                        }
                    }
                    divider
                    row(icon: .defaultQuality, title: L("Default Quality"),
                        subtitle: L("Efficient caps at 30 fps for lower CPU")) {
                        CapsuleSegments(
                            options: [(L("Smooth"), "smooth"), (L("Efficient"), "efficient")],
                            selection: $defaultMode
                        )
                    }
                    divider
                    // Issue #54. Only a video the person adds keeps its sound;
                    // every live wallpaper Muro publishes is silent. Off by
                    // default, and the menu bar's sound button only appears
                    // while this is on.
                    row(icon: .sound, title: L("Live Wallpaper Sound"),
                        subtitle: store.soundEnabled
                            ? L("Your own videos play with sound")
                            : L("All live wallpapers stay silent")) {
                        Toggle("", isOn: Binding(
                            get: { store.soundEnabled },
                            set: { store.setSoundEnabled($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    divider
                    row(icon: .pauseAfter, title: L("Pause After"),
                        subtitle: pauseAfterSubtitle) {
                        GlassDropdown(width: 150, align: .trailing, options: {
                            SettingsView.pauseAfterChoices.map { seconds in
                                MenuOption(
                                    title: seconds == 0 ? L("Off") : durationLabel(seconds),
                                    checked: store.pauseAfterSeconds == seconds
                                ) { store.setPauseAfter(seconds) }
                            } + [.divider, MenuOption(title: L("Custom")) { customPauseAfter = true }]
                        }) {
                            HStack(spacing: 6) {
                                Text(store.pauseAfterSeconds == 0
                                     ? L("Off") : durationLabel(store.pauseAfterSeconds))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.muroInk)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.muroInk.opacity(0.6))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .glassCapsule(fill: 0.09, stroke: 0.15)
                        }
                        .anchoredCard(isPresented: $customPauseAfter, width: 300, align: .trailing) {
                            CustomDurationPicker(seconds: Binding(
                                get: { max(10, store.pauseAfterSeconds) },
                                set: { store.setPauseAfter($0) }
                            )) { customPauseAfter = false }
                        }
                    }
                    // Issue #22. Replay on Clear Desktop belongs to Pause After,
                    // so no divider sits between the two, it sits closer to
                    // Pause After than rows sit to each other, and an arrow down
                    // from Pause After stands where its icon would be. A box
                    // around the pair was tried first: it pushed both rows in,
                    // out of line with every other icon and control.
                    subRow(title: L("Replay on Clear Desktop"), subtitle: replaySubtitle) {
                        Toggle("", isOn: Binding(
                            get: { store.replayOnClearDesktop },
                            set: { store.setReplayOnClearDesktop($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    divider
                    // Apple's setting, offered here so a Mac running Muro as
                    // its screen saver never needs System Settings opened for
                    // the one number that decides when it runs. Muro writes
                    // the same key Apple's own panel writes, and loginwindow
                    // picks it up at its next idle check with nothing to
                    // restart. See MuroKit/ScreenSaverDelay.swift.
                    row(icon: .screenSaver, title: L("Start Screen Saver"),
                        subtitle: screenSaverSubtitle) {
                        GlassDropdown(width: 150, align: .trailing, options: {
                            ScreenSaverDelay.choices.map { seconds in
                                MenuOption(
                                    title: ScreenSaverDelay.label(seconds),
                                    checked: screenSaverDelay == seconds
                                ) {
                                    screenSaverDelay = ScreenSaverDelay.set(seconds)
                                    screenSaverDelayJustChanged = true
                                }
                            }
                        }) {
                            HStack(spacing: 6) {
                                Text(ScreenSaverDelay.label(screenSaverDelay))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.muroInk)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.muroInk.opacity(0.6))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .glassCapsule(fill: 0.09, stroke: 0.15)
                        }
                    }
                    divider
                    // Asked for on Discord (2026-12-24): a Mac that goes from
                    // Light to Dark by itself already tells day from night.
                    // The two times are not used then, so their rows go. This
                    // one stands above them, so it never moves when they do.
                    row(icon: .lightAndDark, title: L("Follow Light and Dark Mode"),
                        subtitle: L("Day versions play in Light Mode, night versions in Dark Mode")) {
                        Toggle("", isOn: Binding(
                            get: { store.dayNightFollowsLook },
                            set: { store.setDayNightFollowsLook($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    // Day and night live wallpapers (owner, 2026-12-16): when
                    // the day ones play and when the night ones do, 6:00 AM
                    // and 6:00 PM unless changed here. Any minute can be
                    // typed; the arrows jump half an hour.
                    if !store.dayNightFollowsLook {
                        divider
                        row(icon: .dayStarts, title: L("Day Starts"),
                            subtitle: L("Day versions play from this time")) {
                            SettingsTimeStepper(
                                minute: store.dayNightHours.dayStarts,
                                title: L("Day Starts"),
                                type: { store.typeDayNightHours(day: true, minute: $0) },
                                step: { store.stepDayNightHours(day: true, up: $0) }
                            )
                        }
                        divider
                        row(icon: .nightStarts, title: L("Night Starts"),
                            subtitle: L("Night versions play from this time")) {
                            SettingsTimeStepper(
                                minute: store.dayNightHours.nightStarts,
                                title: L("Night Starts"),
                                type: { store.typeDayNightHours(day: false, minute: $0) },
                                step: { store.stepDayNightHours(day: false, up: $0) }
                            )
                        }
                    }
                }

                // Match the Song (6.4), Wallper's Media Sync in Muro: off
                // until turned on here. Then the desktop, the lock screen and
                // the screen saver each have their own switch and their own
                // look. What it listens to has two (owner, 2026-12-23): the
                // music apps together, every one of them since 2026-12-24,
                // and the browser, which most people never use.
                section(L("MUSIC")) {
                    row(icon: .music, title: L("Match the Song"),
                        subtitle: SongMatching.isSupported
                            ? L("Live wallpapers follow the song playing")
                            : L("Needs macOS 15 or later")) {
                        Toggle("", isOn: Binding(
                            get: { songs.isOn },
                            set: { store.setSongMatching($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                        .disabled(!SongMatching.isSupported)
                    }
                    if songs.isOn {
                        songPlaceRow(.desktop)
                        if store.lockScreenAvailable {
                            songPlaceRow(.lockScreen)
                            songPlaceRow(.screenSaver)
                        }
                        divider
                            .padding(.bottom, 8)
                        subRow(title: L("Music Apps"),
                               subtitle: L("Apple Music, Spotify, YouTube Music and other music apps")) {
                            Toggle("", isOn: Binding(
                                get: { songs.followsMusicApps },
                                set: { songs.setFollowsMusicApps($0) }
                            ))
                            .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                        }
                        subRow(title: L("Browsers"), subtitle: L("Songs on YouTube and other websites")) {
                            Toggle("", isOn: Binding(
                                get: { songs.followsBrowsers },
                                set: { songs.setFollowsBrowsers($0) }
                            ))
                            .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                        }
                    }
                }
                .task(id: songs.isOn) {
                    // The pictures on the look buttons need the song drawn.
                    if songs.isOn { songs.showArt() }
                }
                if songs.isOn {
                    Text(L("Each place has its own switch and its own look. Click a look to change it."))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.muroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .padding(.leading, 2)
                }

                section(L("ENERGY")) {
                    row(icon: .lowPower, title: L("Auto-pause in Low Power Mode"),
                        subtitle: L("Freeze while saving energy")) {
                        Toggle("", isOn: Binding(
                            get: { store.autoPauseLowPower },
                            set: { store.setAutoPauseLowPower($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    divider
                    row(icon: .lowBattery, title: L("Auto-pause below 20% battery"),
                        subtitle: L("Resumes automatically on power")) {
                        Toggle("", isOn: Binding(
                            get: { store.autoPauseBattery },
                            set: { store.setAutoPauseBattery($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    divider
                    row(icon: .hot, title: L("Auto-pause when the Mac is hot"),
                        subtitle: L("Resumes automatically once it cools down")) {
                        Toggle("", isOn: Binding(
                            get: { store.autoPauseHot },
                            set: { store.setAutoPauseHot($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    divider
                    row(icon: .covered, title: L("Auto-pause when covered"),
                        subtitle: L("Freeze when a window or full screen app covers it")) {
                        Toggle("", isOn: Binding(
                            get: { store.autoPauseFullScreen },
                            set: { store.setAutoPauseFullScreen($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                    divider
                    // Issue #22. Any app window open on a screen freezes that
                    // screen's wallpaper, and a clear desktop plays it.
                    row(icon: .desktopOnly, title: L("Play only on desktop"),
                        subtitle: L("Freeze while a window is open on that screen")) {
                        Toggle("", isOn: Binding(
                            get: { store.playOnlyOnDesktop },
                            set: { store.setPlayOnlyOnDesktop($0) }
                        ))
                        .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                    }
                }

                section(L("DISPLAYS")) {
                    ForEach(Array(store.displays.enumerated()), id: \.element.id) { index, display in
                        if index > 0 { divider }
                        row(icon: display.isBuiltIn ? .builtInDisplay : .externalDisplay,
                            title: display.displayName,
                            subtitle: display.kindLabel) {
                            Text("\(display.pixelsW) × \(display.pixelsH)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.muroSecondary)
                        }
                    }
                }

                section(L("STORAGE")) {
                    row(icon: .storage, title: L("Library & Cache"),
                        subtitle: store.clearStatus ?? L("Keeps the wallpaper in use")) {
                        HStack(spacing: 10) {
                            Text(formatSize(store.libraryBytes))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.muroSecondary)
                            Button(L("Clear")) { confirmRequest = clearRequest }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.muroInk)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5.5)
                                .glassCapsule(fill: 0.09, stroke: 0.15)
                        }
                    }
                    // The share of it that came from the Apple section, which
                    // can be most of it: one aerial alone can be 1.5 GB.
                    subRow(title: L("Apple Downloads"),
                           subtitle: L("Aerials and pictures from the Apple section")) {
                        Text(formatSize(store.appleDownloadBytes))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.muroSecondary)
                    }
                    divider
                    row(icon: .downloadFolder, title: L("Download Folder"),
                        subtitle: downloadFolder.subtitle) {
                        HStack(spacing: 8) {
                            // A move can take minutes on a slow drive, and it
                            // could not be stopped (full check, 2026-10-01).
                            if downloadFolder.moving != nil {
                                settingsPill(L("Cancel")) { downloadFolder.cancel() }
                                    .disabled(downloadFolder.cancelling)
                                    .opacity(downloadFolder.cancelling ? 0.45 : 1)
                            } else {
                                if downloadFolder.isCustom {
                                    settingsPill(L("Default", ctx: "folder")) { downloadFolder.reset() }
                                }
                                settingsPill(L("Change")) { downloadFolder.choose() }
                            }
                        }
                    }
                    // An "Auto-clear memory: Manual / Daily / Weekly" row used
                    // to sit here. Nothing ever read it, and the RAM it claimed
                    // to free is not RAM Muro holds, so it was removed rather
                    // than given a fake implementation.
                }

                // Cloud sync (2026-11-24). Off by default: the switch shows a
                // card first, and macOS asks about the folder only after it.
                section(L("SYNC")) {
                    // Redrawn now and then, so "Synced 2 minutes ago" moves on.
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        row(icon: .sync, title: L("Sync with Your Cloud"), subtitle: sync.subtitle,
                            subtitleColor: sync.subtitleIsProblem ? Color.muroWarn : nil) {
                            Toggle("", isOn: Binding(
                                get: { sync.isOn },
                                set: { on in
                                    if on { sync.requestTurnOn() } else { confirmRequest = stopSyncRequest }
                                }
                            ))
                            .toggleStyle(MuroSwitchStyle())
                        }
                    }
                    if sync.isOn {
                        subRow(title: L("Sync Folder"), subtitle: sync.folderLabel) {
                            settingsPill(L("Change")) { sync.chooseFolder() }
                        }
                        subRow(title: L("Your Macs"), subtitle: sync.macsSubtitle) {
                            Text(sync.macsCount)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.muroSecondary)
                        }
                        // The size is the whole point of the choice: a tester
                        // read "Downloads every one from your other Macs" as a
                        // feature and never saw what it was costing him
                        // (2026-12-01).
                        subRow(title: L("Live Wallpapers on This Mac"),
                               subtitle: sync.libraryMode == .all
                                   ? L("Every one from your other Macs. Using %@.", formatSize(store.libraryBytes))
                                   : L("Only the ones this Mac plays, to save space. Using %@.", formatSize(store.libraryBytes))) {
                            // Wide enough for the longest language on one line,
                            // with its tick (Russian is the longest).
                            GlassDropdown(width: 330, align: .trailing, options: {
                                [
                                    MenuOption(title: L("All"), checked: sync.libraryMode == .all) {
                                        sync.setLibraryMode(.all)
                                    },
                                    MenuOption(title: L("Only when this Mac plays them"),
                                               checked: sync.libraryMode == .played) {
                                        sync.setLibraryMode(.played)
                                    },
                                ]
                            }) {
                                HStack(spacing: 6) {
                                    Text(sync.libraryMode == .all ? L("All") : L("When Played"))
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.muroInk)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8, weight: .semibold))
                                        .foregroundStyle(Color.muroInk.opacity(0.6))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5.5)
                                .glassCapsule(fill: 0.09, stroke: 0.15)
                            }
                        }
                    }
                }

                // The wallpaper catalog URL is baked in (AppStore
                // .defaultCatalogURL) and not shown here — a normal user never
                // needs to change it, and a bad value only breaks their own
                // Explore. Still overridable via `defaults write … catalogURL`
                // for the owner's own testing.

                section(L("ABOUT")) {
                    softwareUpdateRow
                    updateNotificationsRow
                    divider
                    row(icon: .community,
                        title: L("Community"),
                        subtitle: L("Chat, share wallpapers and get help")) {
                        HStack(spacing: 8) {
                            supportPill("Discord ↗", CommunityLinks.discord)
                            supportPill(L("Website ↗"), CommunityLinks.website)
                        }
                    }
                    divider
                    row(icon: .support,
                        title: L("Support Muro"),
                        subtitle: L("Muro is free. Sponsoring keeps it that way.")) {
                        sponsorControl
                    }
                }

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 28)
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSWindow.willCloseNotification
            )) { note in
                if (note.object as? NSWindow)?.title == MuroWindow.settings {
                    scrollToTopOnNextOpen = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSWindow.didBecomeKeyNotification
            )) { note in
                guard scrollToTopOnNextOpen,
                      (note.object as? NSWindow)?.title == MuroWindow.settings else { return }
                scrollToTopOnNextOpen = false
                proxy.scrollTo("settings-top", anchor: .top)
            }
            // Separate from the scroll handler above on purpose: that one only
            // runs on a reopen, and this has to run every time the window is
            // brought forward, including straight after a trip to System
            // Settings, or the row would keep showing a value macOS no longer
            // holds.
            .onReceive(NotificationCenter.default.publisher(
                for: NSWindow.didBecomeKeyNotification
            )) { note in
                guard (note.object as? NSWindow)?.title == MuroWindow.settings else { return }
                screenSaverDelay = ScreenSaverDelay.current()
                screenSaverDelayJustChanged = false
            }
            }
            // Rows that scroll up under the window's buttons fade into the
            // window, the way System Settings' do, instead of passing under
            // the traffic lights in full.
            VStack(spacing: 0) {
                LinearGradient(
                    stops: [.init(color: .sysWindow, location: 0.45), .init(color: .sysWindow.opacity(0), location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 30)
                Spacer(minLength: 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .frame(width: 560, height: 600)
        .menuHost()
        .background(SettingsWindowConfigurator())
        .alert(L("Download Folder"), isPresented: Binding(
            get: { downloadFolder.message != nil },
            set: { if !$0 { downloadFolder.message = nil } }
        )) {
            Button(L("OK"), role: .cancel) { downloadFolder.message = nil }
        } message: {
            Text(downloadFolder.message ?? "")
        }
        .sheet(item: $confirmRequest) { ConfirmView(request: $0) }
        .alert(L("Sync with Your Cloud"), isPresented: Binding(
            get: { sync.message != nil },
            set: { if !$0 { sync.message = nil } }
        )) {
            Button(L("OK"), role: .cancel) { sync.message = nil }
        } message: {
            Text(sync.message ?? "")
        }
        .sheet(item: $sync.sheet) { sheet in
            switch sheet {
            case .turnOn: SyncTurnOnCard()
            case .join(let info): SyncJoinCard(info: info)
            }
        }
    }

    /// Issue #3: a fast wallpaper is distracting, so let it move for a while
    /// and then hold on a frame.
    static let pauseAfterChoices = [0, 10, 30, 60, 120, 300, 900, 3600]

    static func pauseAfterLabel(_ seconds: Int) -> String {
        seconds <= 0 ? L("Off") : durationLabel(seconds)
    }

    private var pauseAfterSubtitle: String {
        store.pauseAfterSeconds == 0
            ? L("Wallpapers keep playing")
            : L("Plays for %@, then holds on a frame", durationLabel(store.pauseAfterSeconds))
    }

    /// Says what macOS will do, not what the menu is called. "System default"
    /// is the honest answer on a Mac where the preference has never been set:
    /// there is no system-wide plist to read it from and loginwindow does not
    /// publish the number it falls back to.
    private var screenSaverSubtitle: String {
        // Said once, right after a change, because it is the moment it matters
        // and it is the difference between "this is broken" and "this is how
        // macOS works". Measured on the owner's Mac on 2026-09-10: the delay
        // was set to 10 minutes at 18:36:51, macOS read it and armed a timer
        // for the full 600 seconds, and did not look at the setting again
        // until 18:46:51. Two further changes in between were ignored. This is
        // not Muro: `loginwindow` reads the preference only when its own timer
        // fires or when the screen is locked, and there is no notification,
        // XPC message or public API that makes it look sooner. Apple's own
        // Settings panel writes the same key the same way and behaves
        // identically.
        // Never needs no explanation of when it takes effect: it already
        // has. "Saved. macOS uses it after the current wait ends..." read
        // oddly under Never (full check, 2026-10-01).
        if screenSaverDelayJustChanged, let seconds = screenSaverDelay, seconds > 0 {
            return L("Saved. macOS uses it after the current wait ends, or now if you lock the screen.")
        }
        guard let seconds = screenSaverDelay else {
            return L("macOS is deciding. Pick a time to set it.")
        }
        return seconds <= 0
            ? L("The screen saver never starts")
            : L("Starts after %@ with no activity", durationLabel(seconds))
    }

    /// Says what is about to happen in counts, and names the part that cannot
    /// be taken back. "Except applied or playlist items" told the user the
    private var clearRequest: ConfirmRequest {
        ConfirmRequest(
            title: L("Clear the library?"), message: clearMessage, confirm: L("Clear"), icon: "trash"
        ) { store.clearDownloadedCache() }
    }

    private var stopSyncRequest: ConfirmRequest {
        ConfirmRequest(
            title: L("Stop syncing on this Mac?"),
            message: L("This Mac keeps everything it has. Your other Macs keep syncing, and your cloud folder stays."),
            confirm: L("Stop Syncing"), icon: "icloud.slash"
        ) { sync.turnOff() }
    }

    /// rules and left them to work out the consequence.
    private var clearMessage: String {
        let plan = store.clearPlan
        guard !plan.isEmpty else {
            return plan.keptForSchedules > 0
                ? L("Nothing to clear. Every wallpaper here is playing, or in a playlist or an automation.")
                : L("Nothing to clear. The only wallpapers here are the ones in use.")
        }
        // Whole sentences, each counted on its own, so every language can
        // say it its own way.
        let kinds = wallpaperKinds(
            live: plan.liveCount, still: plan.stillCount, interactive: plan.interactiveCount
        )
        var text = [L("This removes %@ and frees about %@.", kinds, formatSize(plan.bytes + plan.appleBytes))]
        if !plan.apple.isEmpty {
            text.append(LN("%@ of them are from the Apple section and can be downloaded again.",
                           plan.apple.count))
        }
        let keptPlaying = plan.kept - plan.keptForSchedules
        if keptPlaying > 0 {
            text.append(LN("The %@ in use stay.", keptPlaying))
        }
        if plan.keptForSchedules > 0 {
            text.append(LN("The %@ in your playlists and automations stay.", plan.keptForSchedules))
        }
        // With cloud sync on, an own video whose files are in the cloud folder
        // only leaves this Mac: it stays in the Library, ready to come back.
        let lost = plan.personal - plan.personalInCloud
        if lost > 0 {
            text.append(LN("%@ of them are your own videos and cannot be recovered.", lost))
        }
        if plan.personalInCloud > 0 {
            text.append(LN("%@ of them are your own videos. They stay in your cloud folder, so you can download them again.",
                           plan.personalInCloud))
        }
        let lostPictures = plan.personalPictures - plan.personalPicturesInCloud
        if lostPictures > 0 {
            text.append(LN("%@ of them are your own pictures and cannot be recovered.", lostPictures))
        }
        if plan.personalPicturesInCloud > 0 {
            text.append(LN("%@ of them are your own pictures. They stay in your cloud folder, so you can download them again.",
                           plan.personalPicturesInCloud))
        }
        return joinSentences(text)
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(spacing: 8) {
            MuroAppIcon()
                .frame(width: 64, height: 64)
            Text("Muro")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.muroInk)
            Text(L("Version %@", AppStore.appVersion))
                .font(.system(size: 11))
                .foregroundStyle(Color.muroSecondary)
            CreditLink(text: L("Designed & developed by %@", Credits.name), size: 10)
                .padding(.top, 2)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Color.muroSecondary)
                .padding(.leading, 2)
            VStack(spacing: 0) { content() }
                .modifier(SettingsBox())
        }
        .padding(.top, 20)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.sysSeparator)
            .frame(height: 0.5)
            .padding(.leading, 58)
    }

    /// Match the Song's place: what it is, the look it shows (a picture of
    /// it and its name, which opens the Looks panel on this place), and its
    /// own switch. Where macOS keeps the screen saver on the lock screen's
    /// key, the screen saver shows the lock screen's look and has no switch
    /// of its own.
    private func songPlaceRow(_ place: SongPlace) -> some View {
        let follows = place == .screenSaver && store.songSaverFollowsLockScreen
        let shownPlace: SongPlace = follows ? .lockScreen : place
        let on = songs.isOn(shownPlace)
        let look = songs.look(shownPlace)
        return HStack(spacing: 12) {
            Image(systemName: place.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsIcon.replay.glyph(for: Appearance.shared.look))
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.muroInk)
                Text(follows ? L("Same as the lock screen on this Mac") : place.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.muroSecondary)
            }
            Spacer()
            HStack(spacing: 12) {
                Button { LooksPanel.shared.open(for: shownPlace) } label: {
                    HStack(spacing: 9) {
                        SongLookThumbnail(look: look, place: shownPlace)
                            .frame(width: 64, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.muroInk.opacity(0.15), lineWidth: 1)
                            )
                        Text(look.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.muroInk.opacity(0.9))
                            .lineLimit(1)
                            .frame(minWidth: 50, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.muroSecondary)
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.sysControlFill))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(on ? 1 : 0.45)
                Toggle("", isOn: Binding(
                    get: { on },
                    set: { store.setSongPlace(shownPlace, on: $0) }
                ))
                .toggleStyle(MuroSwitchStyle()).tint(Color.muroSwitch).labelsHidden()
                .disabled(follows)
                .opacity(follows ? 0.45 : 1)
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    /// A setting that only changes the row above it. Placed straight after
    /// that row with no divider, it keeps every measurement of `row`, so its
    /// arrow, title and control line up with every other row. Only its top
    /// padding is shorter, which pulls it towards the row it belongs to.
    private func subRow(
        title: String, subtitle: String, @ViewBuilder control: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            SettingsIconView(icon: .replay)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.muroInk)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.muroSecondary)
            }
            Spacer()
            // The control keeps its own size in every language; the title
            // and subtitle beside it wrap instead (2026-12-09).
            control()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    /// Replay has nothing to replay without a time, so it says so while
    /// Settings has none. A wallpaper with its own Pause After time still
    /// replays that one.
    private var replaySubtitle: String {
        store.pauseAfterSeconds == 0
            ? L("Works with a Pause After time")
            : L("Plays %@ again each time the desktop clears", durationLabel(store.pauseAfterSeconds))
    }

    // MARK: - Software update

    /// What `UpdateCenter` is doing and the one button that moves it on. A
    /// new version comes first; without one, the row answers Check Now
    /// (Figma, UPDATES INSIDE MURO, 2026-12-22). The same measurements as
    /// `row`, with room for the download bar under the title.
    private var softwareUpdateRow: some View {
        HStack(spacing: 12) {
            SettingsIconView(icon: .softwareUpdate)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Software Update"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.muroInk)
                updateDetail
            }
            Spacer()
            updateControl
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var updateDetail: some View {
        if case .downloading(_, let received, let total) = updates.status {
            VStack(alignment: .leading, spacing: 4) {
                UpdateProgressBar(fraction: UpdateWords.fraction(received, total), height: 5,
                                  track: Color.muroInk.opacity(0.14))
                    .frame(width: 230)
                    .padding(.top, 3)
                Text(UpdateWords.progress(received, total))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Color.muroSecondary)
            }
        } else {
            Text(updateSubtitle)
                .font(.system(size: 11))
                .foregroundStyle(updates.status.isFailed ? Color.muroWarn : Color.muroSecondary)
        }
    }

    private var updateSubtitle: String {
        switch updates.status {
        case .available(let offer):
            return L("Muro %@ is available", offer.version)
        case .downloading(let offer, _, _):
            return L("Downloading Muro %@", offer.version)
        case .installing:
            return L("Installing. Muro opens again by itself.")
        case .failed:
            return L("Could not update. Check your internet.")
        case .none:
            break
        }
        switch updates.checkStatus {
        case .checking:
            return L("Checking for updates…")
        case .failed:
            return L("Couldn't check. Check your connection.")
        case .upToDate:
            return L("Muro %@ is the latest version", AppStore.appVersion)
        case .idle:
            return updates.lastCheckFoundNothing
                ? L("Muro %@ is the latest version", AppStore.appVersion)
                : "Muro \(AppStore.appVersion)"
        }
    }

    @ViewBuilder private var updateControl: some View {
        switch updates.status {
        case .available(let offer):
            if offer.manualOnly || !updates.updatesItself {
                accentPill(L("Download ↗")) { updates.openDownload() }
            } else {
                // The size beside the button, not under it: the row keeps the
                // height of every other row.
                HStack(spacing: 10) {
                    if let size = offer.size {
                        Text(formatSize(size))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(Color.muroSecondary)
                    }
                    accentPill(L("Update")) { updates.install() }
                }
            }
        case .downloading:
            settingsPill(L("Cancel")) { updates.cancel() }
        case .installing:
            EmptyView()
        case .failed:
            HStack(spacing: 8) {
                accentPill(L("Try Again")) { updates.install() }
                accentPill(L("Download ↗")) { updates.openDownload() }
            }
        case .none:
            let checking = updates.checkStatus == .checking
            settingsPill(L("Check Now")) { updates.checkNow() }
                .disabled(checking)
                .opacity(checking ? 0.45 : 1)
        }
    }

    /// A notification when a new version of Muro is out. Muro asks once, on
    /// Home; this is the same choice for later. When it is turned off in
    /// System Settings, only System Settings can turn it back on.
    private var updateNotificationsRow: some View {
        subRow(title: L("Update Notifications"),
               subtitle: notes.permission == .denied
                   ? L("Turned off in System Settings")
                   : L("A notification when a new version of Muro is out")) {
            if notes.permission == .denied {
                settingsPill(L("System Settings ↗")) { notes.openSystemSettings() }
            } else {
                Toggle("", isOn: Binding(
                    get: { notes.switchIsOn },
                    set: { notes.setFromSettings($0) }
                ))
                .toggleStyle(MuroSwitchStyle())
                .tint(Color.muroSwitch)
                .labelsHidden()
            }
        }
        .onAppear { notes.refreshPermission() }
    }

    /// The accent capsule, for the one thing the row is waiting for.
    private func accentPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.muroOnAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 5.5)
            .background(Capsule().fill(Color.muroAccent))
    }

    /// The only place in Settings that asks for anything.
    ///
    /// One ordinary row, built with the same helper as every other, so it sits
    /// in the list rather than shouting over it. It is already the only warm
    /// colour among the blues and teals and the only heart among the gears,
    /// which is contrast enough; a glowing or pulsing treatment would be a nag
    /// wearing a nicer outfit, and the reason people trust Muro is that it
    /// never does that. Nothing here is gated, nothing is withheld, and
    /// ignoring it costs the user nothing.
    private var sponsorControl: some View {
        // Ko-fi came out (owner, 2026-10-01): the page cannot take money until
        // a bank is linked, and a button that leads nowhere is worse than one
        // way to give that works.
        HStack(spacing: 8) {
            supportPill("GitHub ↗", AppStore.sponsorURL)
        }
    }

    /// Both ways to give wear the same capsule, so neither one is pushed.
    private func supportPill(_ title: String, _ url: URL) -> some View {
        Button(title) { NSWorkspace.shared.open(url) }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.muroInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 5.5)
            .glassCapsule(fill: 0.09, stroke: 0.15)
    }

    /// What the menu bar row says underneath itself.
    ///
    /// Turning Launch at Login on used to switch the menu bar icon back on,
    /// because at the time the icon really was the only way back into a
    /// running Muro. `applicationShouldHandleReopen` fixed that: Launchpad,
    /// Spotlight and Finder all reopen the gallery now. The force outlived its
    /// reason and took the choice away from exactly the people who want Muro
    /// out of the way, which is issue #31.
    ///
    /// So it is gone, and the row says where Muro is instead, on the one
    /// combination where nothing on screen leads back to it.
    private var menuBarSubtitle: String {
        showMenuBarIcon || showDockIcon
            ? L("Quick controls from the menu bar")
            : L("Open Muro from Launchpad or Spotlight")
    }

    private var currentMenuBarIcon: MenuBarIconStyle {
        MenuBarIconStyle(rawValue: menuBarIcon) ?? .standard
    }

    /// The glass capsule the Clear button uses, for the rows beside it.
    private func settingsPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.muroInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 5.5)
            .glassCapsule(fill: 0.09, stroke: 0.15)
    }

    private func row(
        icon: SettingsIcon, title: String, subtitle: String, subtitleColor: Color? = nil,
        @ViewBuilder control: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            SettingsIconView(icon: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.muroInk)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(subtitleColor ?? Color.muroSecondary)
            }
            Spacer()
            // The control keeps its own size in every language; the title
            // and subtitle beside it wrap instead (2026-12-09).
            control()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Window chrome

/// Only touches the window chrome: transparent, full-size-content,
/// separator-less titlebar so the SwiftUI background shows through it
/// seamlessly. It does NOT insert any view (that previously covered the
/// content and blanked the window).
struct SettingsWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { configure(view.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
    }
}

/// A group of settings: System Settings' grouped box, a 3% fill of the text
/// colour on the window.
private struct SettingsBox: ViewModifier {
    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.sysGroupFill)
        )
    }
}
