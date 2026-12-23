import Combine
import SwiftUI
import os
import AppKit
import MuroKit
import IOKit
import IOKit.ps

/// One wallpaper as the UI sees it: local library entry, remote catalog
/// entry, or both (downloaded catalog wallpaper).
struct WallpaperItem: Identifiable, Equatable {
    var local: WallpaperEntry?
    var remote: CatalogEntry?

    var id: String { local?.id ?? remote?.id ?? "" }
    var title: String { local?.title ?? remote?.title ?? "" }
    var category: String { local?.category ?? remote?.category ?? "" }
    var width: Int { local?.width ?? remote?.width ?? 0 }
    var height: Int { local?.height ?? remote?.height ?? 0 }
    var fps: Double { local?.fps ?? remote?.fps ?? 30 }
    var duration: Double { local?.duration ?? remote?.duration ?? 0 }
    var sizeBytes: Int64 { local?.sizeBytes ?? remote?.sizeBytes ?? 0 }
    /// Set from `AppStore.likedIDs` when the item is built, not read out of
    /// the library entry. A like has to work on a wallpaper that has never
    /// been downloaded, and an undownloaded one has no library entry to
    /// carry the flag. See `AppStore.likedIDs`.
    var liked: Bool = false
    /// False only for one of Muro's own interactive wallpapers whose copy is
    /// on this Mac without being in the Library. Download then only adds it.
    /// See `AppStore.interactiveLibraryIDs`.
    var inLibrary: Bool = true
    var isDownloaded: Bool { local != nil && inLibrary }
    /// A video the person imported themselves. It has no catalog entry, and
    /// the importer files it under its own category, which is what tells it
    /// apart from a download while the catalog cannot be reached (then no
    /// download has a catalog entry either).
    var isPersonalImport: Bool { remote == nil && local?.category == importedVideoCategory }
    /// The person who shared this live wallpaper with Muro, for "Shared by"
    /// on its page: the catalog's word, else what its download kept.
    var sharedBy: String? {
        if let name = remote?.sharedByName { return name }
        let kept = local?.sharedBy?.trimmingCharacters(in: .whitespacesAndNewlines)
        return kept?.isEmpty == false ? kept : nil
    }
    /// Whether the search field finds it: by its title, its category, in
    /// English or as the person reads it, or who shared it.
    func matches(_ search: SearchWords) -> Bool {
        search.matches([title, category, categoryTitle(category), sharedBy])
    }
    /// An interactive wallpaper (issue #59): a page that moves with the
    /// pointer and the Mac's sound, where a live wallpaper is a video. It
    /// plays on the desktop only, and has no size, frame rate or length.
    var isInteractive: Bool { local?.isInteractive ?? isBuiltInInteractive }
    /// One of Muro's own interactive wallpapers, hosted beside the live
    /// wallpapers (`HostedInteractive`). Like a live wallpaper it is
    /// downloaded only when the person asks, and deleting it from the
    /// Library deletes its files (owner, 2026-11-19).
    var isBuiltInInteractive: Bool { InteractiveWallpapers.isBuiltIn(id) }
    /// A static wallpaper: a still picture Muro shows itself, the way it
    /// shows a live wallpaper, listed under Static in Explore
    /// (`HostedStatics`).
    var isStatic: Bool { HostedStatics.isStatic(id) }
    /// A static wallpaper of the person's own: a picture they added in the
    /// Library (`OwnStatics`). Shown like any static, filed like their videos.
    var isOwnPicture: Bool { local?.isOwnPicture ?? false }
    /// One of a live wallpaper's other colours (`HostedColors`): a live
    /// wallpaper of its own, reached from its original's page, never listed
    /// in Explore by itself.
    var isColorVariant: Bool { HostedColors.isColor(id) }
    var resolutionLabel: String {
        width >= 3200 ? "4K" : (width >= 2200 ? "1440p" : "1080p")
    }
    var metaLine: String {
        if isInteractive { return categoryTitle(InteractiveWallpapers.category) }
        // A picture of the person's own is filed with their videos, but it
        // is a static wallpaper like any other.
        if isStatic {
            let kind = isOwnPicture ? HostedStatics.category : category
            return "\(categoryTitle(kind)) · \(width)×\(height) · \(formatSize(sizeBytes))"
        }
        return "\(categoryTitle(category)) · \(width)×\(height) · \(formatDuration(duration)) · \(formatSize(sizeBytes))"
    }

    /// When this wallpaper became available to look at, which is what Explore
    /// orders by.
    ///
    /// For anything in the catalog that is its publish date, downloaded or
    /// not. A local `dateAdded` would be the day *this user* downloaded it,
    /// so using it would float a wallpaper published a year ago to the top of
    /// Explore the moment someone downloaded it. Only a video the user
    /// imported themselves has no publish date to speak of, and for that one
    /// the day they added it is exactly right.
    ///
    /// Catalogs published before `publishedAt` existed have none, and those
    /// entries are genuinely the oldest, so sorting them last is correct.
    var availableAt: Date {
        if let remote { return remote.publishedAt ?? .distantPast }
        return local?.dateAdded ?? .distantPast
    }
}

enum ApplyTarget: Equatable {
    case all
    case display(String)
}

/// Where a wallpaper is being put.
///
/// `all` was called "Both" while there were two of them. The screen saver is
/// the third, and it is a separate key in Apple's own store from the one the
/// lock screen renders, so it is set separately here too.
enum ApplySurface: String, CaseIterable {
    case all = "All", desktop = "Desktop", lockscreen = "Lockscreen"
    case screensaver = "Screensaver"

    /// Whether this choice covers Muro's own desktop engine.
    var coversDesktop: Bool { self == .desktop || self == .all }
    /// Whether it covers the Apple-managed surface the lock screen renders.
    var coversLockScreen: Bool { self == .lockscreen || self == .all }
    /// Whether it covers the screen saver.
    var coversScreenSaver: Bool { self == .screensaver || self == .all }

    /// The Apple store roles this choice writes, in the order they are applied.
    var appleSurfaces: [AppleWallpaperStore.Surface] {
        var out: [AppleWallpaperStore.Surface] = []
        if coversLockScreen { out.append(.desktop) }
        if coversScreenSaver { out.append(.screenSaver) }
        return out
    }

    /// Whether macOS 26 is needed for this choice.
    var needsAppleExtension: Bool { self != .desktop }

    /// The name to show for it. The raw value is what gets saved, so it stays
    /// in English whatever language Muro is in.
    var title: String {
        switch self {
        case .all: return L("All", ctx: "places")
        case .desktop: return L("Desktop")
        case .lockscreen: return L("Lockscreen")
        case .screensaver: return L("Screensaver")
        }
    }
}

/// What to call the screen built into this Mac.
///
/// macOS calls it "Built-in Retina Display", which is accurate and is not how
/// anyone thinks about it. People call it their MacBook. It cannot simply be
/// hardcoded to that either: Muro runs on an iMac too, where the built-in
/// screen is not a MacBook, and the label has to be right on a machine nobody
/// working on Muro owns.
///
/// Two sources, because neither covers every Mac on its own. Apple Silicon
/// publishes a marketing name like "MacBook Pro (14-inch, M3, 2023)" in the
/// device tree, while its `hw.model` is only "Mac15,3" and names no product.
/// Intel Macs have no such device-tree entry but do have a readable
/// `hw.model`, "MacBookPro16,1". A battery settles it either way as a last
/// resort, since only a portable has one. Muro ships for both architectures,
/// so both paths are live.
enum MacHardware {
    /// Resolved once. None of this can change while the app is running.
    static let builtInName: String = {
        let model = (deviceTreeProductName() ?? modelIdentifier() ?? "").lowercased()
        if model.hasPrefix("macbook") { return "MacBook" }
        if model.hasPrefix("imac") { return "iMac" }
        if hasInternalBattery() { return "MacBook" }
        // A Mac mini, Studio or Pro has no built-in screen, so this is only
        // reached when the built-in test itself guessed. Say the honest thing
        // rather than name a machine this might not be.
        return ""
    }()

    /// The name to show, read each time so the honest fallback is in the
    /// language Muro is in now.
    static var builtInLabel: String { builtInName.isEmpty ? L("Built-in") : builtInName }

    private static func deviceTreeProductName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let raw = IORegistryEntryCreateCFProperty(
            entry, "product-name" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() else { return nil }
        // The device tree stores it as a null-terminated C string in a data
        // blob, not as a CFString.
        if let data = raw as? Data {
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        }
        return raw as? String
    }

    private static func modelIdentifier() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var chars = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &chars, &size, nil, 0) == 0 else { return nil }
        return String(cString: chars)
    }

    private static func hasInternalBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return sources.contains { source in
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any] else { return false }
            return desc[kIOPSTypeKey as String] as? String == kIOPSInternalBatteryType
        }
    }
}

/// One place a wallpaper can be showing.
///
/// A Mac with two monitors has five of these: a desktop and a lock screen on
/// each, and one screen saver for the whole machine. Muro can hold a different
/// wallpaper in every one, so a label that only ever named the display could
/// not tell them apart.
struct AppliedPlace: Identifiable, Equatable {
    enum Kind: String, Equatable {
        case desktop
        case lockScreen
        /// One setting for the whole Mac, so it has no display of its own.
        /// See LockScreenService.storeTargetKey.
        case screenSaver
    }

    /// Nil for the screen saver, which is not a per-display place.
    let display: DisplayInfo?
    let kind: Kind

    var id: String { (display?.id ?? "all") + "#" + kind.rawValue }

    /// For the small chip on a card. Upper case, and short, because it has a
    /// card corner to fit into.
    var chipLabel: String {
        switch kind {
        case .desktop: return display?.chipLabel ?? L("ALL DISPLAYS")
        case .lockScreen: return L("%@ LOCK", display?.chipLabel ?? L("ALL DISPLAYS"))
        case .screenSaver: return L("SCREEN SAVER")
        }
    }

    /// For anywhere there is room to read a sentence. One whole sentence for
    /// each place, so every language can order its own words.
    var appliedLabel: String {
        switch kind {
        case .desktop:
            return display.map { L("Applied on %@", $0.displayName) } ?? L("Applied on all displays")
        case .lockScreen:
            return display.map { L("Applied on the %@ lock screen", $0.displayName) }
                ?? L("Applied on all lock screens")
        case .screenSaver: return L("Applied on the screen saver")
        }
    }
}

struct DisplayInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let pixelsW: Int
    let pixelsH: Int
    let isMain: Bool
    /// The Mac's own panel rather than something plugged into it. Separate
    /// from `isMain`, because an external monitor can be the main display.
    let isBuiltIn: Bool

    /// What this display is, for the line under its name. "Main" wins when it
    /// applies, since that is the more useful thing to know about a display
    /// you are choosing between; otherwise say what it actually is.
    var kindLabel: String {
        isMain ? L("Main display") : (isBuiltIn ? L("Built-in display") : L("External display"))
    }

    var symbolName: String { isBuiltIn ? "laptopcomputer" : "display" }

    /// What to call this display anywhere it is named.
    ///
    /// The built-in screen is named after the machine; every other display is
    /// named by the display itself, which is what makes this work for any
    /// monitor of any brand without Muro knowing a single brand name.
    var displayName: String {
        isBuiltIn || name.localizedCaseInsensitiveContains("built-in")
            ? MacHardware.builtInLabel
            : name
    }

    var chipLabel: String { displayName.uppercased() }
}

/// A running playlist or automation that lost its last wallpaper to a delete.
///
/// The title travels with the message because both stop the same way, and the
/// alert used to hardcode "Playlist stopped" over both of them, so deleting the
/// last wallpaper out of a running automation announced a playlist that had not
/// stopped and might not exist.
struct StopNotice: Equatable {
    let title: String
    let message: String
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()
    let root = LibraryManifest.defaultRoot()
    let statsSampler = StatsSampler()

    enum Tab: String, CaseIterable, Identifiable {
        case home = "Home", explore = "Explore", apple = "Apple", library = "Library"
        var id: String { rawValue }
        /// The name on the tab. Apple is a name, so it is the same everywhere.
        var title: String {
            switch self {
            case .home: return L("Home")
            case .explore: return L("Explore")
            case .apple: return "Apple"
            case .library: return L("Library")
            }
        }
    }

    @Published var tab: Tab = .home
    // The merged wallpaper list is derived from exactly these two, so any
    // change to either is the one and only thing that can stale the cache
    // built from them (see `items`).
    @Published var manifest = LibraryManifest() { didSet { invalidateItemCache() } }
    @Published var catalog: [CatalogEntry] = [] { didSet { invalidateItemCache() } }
    @Published var config = EngineConfig()
    @Published var playlists: [Playlist] = []
    @Published var downloads: [String: Double] = [:]        // id → 0…1
    @Published var generating: Set<String> = []             // efficient variants in flight
    @Published var importStatus: String?
    /// How far through the file being imported now, 0 to 1, or nil when no
    /// import is running. The top bar's import button draws it as a ring, so
    /// an import started from Home is seen on Home.
    @Published private(set) var importProgress: Double?
    /// A short line for the import bar after an import, such as a video that
    /// was already there. It clears itself.
    @Published private(set) var importNote: String?
    @Published var searchText = ""
    @Published var searchActive = false
    /// The What's New window. On the store rather than in the top bar so
    /// everything that opens it (the top bar, the menu bar, Settings, the
    /// first gallery after an update) has one switch to flip. Opened by any
    /// of them, this release's notes count as seen.
    @Published var whatsNewOpen = false {
        didSet {
            if !whatsNewOpen, oldValue {
                // Closed: the one-time ask about update notifications may
                // show on Home now (6.4).
                UpdateNotifications.shared.askSoon()
            }
            guard whatsNewOpen, !oldValue else { return }
            WhatsNew.markSeen()
            whatsNewPending = false
        }
    }
    /// Muro was updated to a release whose What's New has not been seen. Set
    /// at launch; What's New opens by itself the first time the gallery is
    /// on screen after that (`presentWhatsNewIfDue`).
    var whatsNewPending = false
    /// The first-launch welcome (`WelcomeView.swift`) is in the gallery window.
    /// Kept until it is finished, so quitting halfway brings it back next time.
    @Published var welcomeActive = UserDefaults.standard.bool(forKey: AppStore.welcomePendingKey)
    /// The welcome's window has grown to the gallery's size and the gallery
    /// is built under its film, ready for the film to fade into it.
    @Published var welcomeHandoff = false
    static let welcomePendingKey = "welcomePending"

    /// A new install: the gallery window greets before it shows anything.
    func beginWelcome() {
        UserDefaults.standard.set(true, forKey: Self.welcomePendingKey)
        welcomeActive = true
    }

    func finishWelcome() {
        UserDefaults.standard.removeObject(forKey: Self.welcomePendingKey)
        welcomeActive = false
        welcomeHandoff = false
        // The welcome is a new person's introduction. What's New is for the
        // people who had Muro before, so it does not follow it.
        WhatsNew.markSeen()
        whatsNewPending = false
        // The one-time ask about update notifications, on Home.
        UpdateNotifications.shared.askSoon()
    }

    /// Opens What's New by itself, once, after an update: called when the
    /// gallery comes on screen. Never over the welcome, and never while it is
    /// already open.
    func presentWhatsNewIfDue() {
        guard whatsNewPending, !welcomeActive, !whatsNewOpen, pendingDelete == nil else { return }
        whatsNewOpen = true
    }

    /// The same, for the launch right after Update. The gallery is put on
    /// screen before What's New is marked as due then, so `RootView`, which
    /// waits for the gallery to appear, has already heard it and stays quiet
    /// (test update of 2026-12-22). If the gallery is put away within the
    /// moment, What's New stays due and opens with it the next time.
    func presentWhatsNewAfterUpdate() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard !GalleryVisibility.shared.isHiddenNow() else { return }
            self?.presentWhatsNewIfDue()
        }
    }
    /// Whether Home's banner is behind the top bar, for the light look's top
    /// bar, which stays white over the playing wallpaper and turns dark once
    /// the page scrolls under it. Set by Home only when it changes.
    @Published var heroUnderTopBar = true
    /// The Apple section's notice card (`AppleNoticeCard`). Raised each time
    /// the section opens, until the person ticks "Do not show this message
    /// again".
    @Published var appleNoticeOpen = false
    @Published var previewItem: WallpaperItem?
    @Published var previewMode = "smooth"
    @Published var applySurface: ApplySurface = .all
    @Published var heroID: String?
    @Published var libraryBytes: Int64 = 0
    /// The part of the library that came from the Apple section: aerials and
    /// Apple's still pictures. Shown on its own line in Settings.
    @Published var appleDownloadBytes: Int64 = 0
    /// What was downloaded in the Apple section, by id: Muro's own copies of
    /// aerials and the sides of Apple's still pictures. Read off the disk with
    /// the size, so the Library can list them without looking at every file
    /// each time it draws.
    @Published private(set) var appleDownloadedIDs: Set<String> = []
    /// Screen savers the person added, like XScreenSaver, for the Library.
    /// They live in macOS's own folders, so `refreshImportedScreenSavers()`
    /// reads them again when the Library opens and after an import or a
    /// delete.
    @Published var importedScreenSavers: [AppleAerial] = []
    /// What the last Clear actually did. Shown in Settings, because a Clear
    /// that frees nothing otherwise looks identical to one that never ran.
    @Published var clearStatus: String?
    @Published var recentIDs: [String] = []
    @Published var automations: [Automation] = []
    @Published var activePlaylistID: String?
    @Published var activeAutomationID: String?
    /// What each place is playing. The two above are the desktop's alone,
    /// which is what the menu bar's back, next and shuffle buttons move.
    @Published private(set) var nowPlaying: [SchedulePlace: ScheduleRef] = [:]
    @Published var applyingLockScreen = false
    @Published var applyError: String?
    /// Kept separate from `applyError` so each alert can say what actually
    /// went wrong instead of sharing one misleading title.
    @Published var importError: String?
    /// Set when a delete had a consequence the user did not ask for and
    /// cannot see, such as a running playlist losing its last wallpaper.
    @Published var deleteNotice: StopNotice?
    /// The lock screen is applied and every file is in place, but macOS has
    /// not picked it up yet. Its own alert, with the one step that finishes
    /// the job, rather than the old dead-end error.
    @Published var lockScreenNeedsSystemSettings = false
    /// A delete waiting on the confirmation sheet.
    @Published var pendingDelete: DeleteRequest?
    /// `library.json` is on disk and could not be read. Muro refuses to write
    /// over it, so every edit stops until it is repaired or removed, and the
    /// user has to be told that rather than left with an app that quietly
    /// ignores them.
    @Published var libraryUnreadable = false
    /// Why the last catalog fetch failed, or nil when it worked.
    ///
    /// Every failure used to be swallowed by a `try?` and Explore answered all
    /// of them with "Nothing matches that", so a blocked connection was
    /// indistinguishable from filters set too narrow. A user reported it as
    /// "how can I view the explore section", which is exactly the confusion
    /// that wording creates.
    @Published var catalogError: CatalogError?
    /// False until the first fetch has finished, either way. Explore must not
    /// accuse anyone of over-filtering an empty page while the first fetch is
    /// still in the air.
    @Published private(set) var catalogLoaded = false
    /// A retry the user asked for is in flight, so the button can say so
    /// instead of looking dead.
    @Published private(set) var catalogRefreshing = false

    private var watcher: DispatchSourceFileSystemObject?
    /// Apple's wallpaper store, watched for a lock screen macOS has replaced.
    /// See `watchForReplacedLockScreens`.
    private var appleStoreWatcher: DispatchSourceFileSystemObject?
    private var replacedLockScreenCheck: DispatchWorkItem?
    private let scheduler = AutomationScheduler()
    /// A playlist or automation played on the lock screen or the screen saver
    /// runs in one of these, beside the desktop's, so each place can play its
    /// own at the same time. Their state is saved under names of their own,
    /// and the desktop's stays where it always was.
    private let lockScheduler = AutomationScheduler(keyPrefix: "lockScreen.")
    private let saverScheduler = AutomationScheduler(keyPrefix: "screenSaver.")
    /// The last lock screen or screen saver step asked for. Every step waits
    /// for the one before it, on either place: the first step of each is a
    /// full apply to Apple's store, and two of those at once would each save
    /// the record the other had not finished writing.
    private var placeSteps: Task<Void, Never>?
    /// A copy of an aerial a schedule uses is being made. See
    /// `keepScheduledAerials`.
    var keepingAerials = false
    private let defaults = UserDefaults.standard
    private lazy var lockScreen = LockScreenService(root: root)
    /// Brings this account's lock screen back when another account's Muro
    /// ended it.
    private lazy var lockScreenWatch = LockScreenWatch(.init(
        hasLockScreen: { [weak self] in self?.lockScreen.hasLockScreen ?? false },
        coversDesktop: { [weak self] in
            guard let self, !self.displays.isEmpty else { return false }
            return self.displays.allSatisfy { self.config.assignment(forDisplayUUID: $0.id) != nil }
        },
        isSetting: { [weak self] in self?.applyingLockScreen ?? false }
    ))
    /// The still frame behind the video, so the desktop still shows the right
    /// wallpaper when Muro is not running. See DesktopStillService.
    private lazy var desktopStill = DesktopStillService(root: root)
    /// The person's own desktop picture, for a display where Muro is only the
    /// lock screen (#58). See `OwnDesktopPicture`.
    private lazy var ownDesktop = OwnDesktopPictureStore(root: root)
    /// Displays a lock screen is being set on right now. Their slot is as
    /// good as Muro's already, so the picture kept for them is not tidied
    /// away before the lock screen lands.
    private var lockScreensComing: Set<String> = []
    /// When Muro last put its lock screen back under a picture on each
    /// display, and how often macOS has undone that since. See
    /// `keepLockScreens(under:)`.
    private var takenBack: [String: (at: Date, undone: Int)] = [:]
    /// Originals already tried as a display's own picture and not readable,
    /// so they are not tried again on every look.
    private var unadoptable = Set<String>()
    private var adopting = Set<String>()
    private var stillsRefresh: DispatchWorkItem?
    /// Apple's pictures and drawn wallpapers, which only macOS can show.
    /// See MacOSWallpaperService.
    lazy var macOSWallpapers = MacOSWallpaperService(root: root)

    private init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reloadFromDisk()
        recentIDs = defaults.stringArray(forKey: "recents") ?? []
        scheduler.apply = { [weak self] id in
            guard let self, let item = self.item(id: id) else { return }
            // Not on this Mac, which keeps only what it plays: it comes first.
            if SyncController.shared.bringsHereFirst(item, on: .desktop) { return }
            self.setWallpaper(item, mode: self.defaultMode(for: item), fromSchedule: true)
        }
        scheduler.currentIDForOrdering = { [weak self] in self?.currentAppliedID }
        scheduler.canShow = { [weak self] in self?.canShowInSchedule($0, on: .desktop) ?? true }
        for (placeScheduler, role, place) in [
            (lockScheduler, AppleWallpaperStore.Surface.desktop, SchedulePlace.lockScreen),
            (saverScheduler, AppleWallpaperStore.Surface.screenSaver, SchedulePlace.screenSaver),
        ] {
            placeScheduler.apply = { [weak self] id in
                guard let self else { return }
                // A song on this place (Match the Song): the schedule goes on
                // under it, and the step it is on comes back when it goes.
                if self.songCovers(place) {
                    self.defaults.set(id, forKey: self.songSuspendedKey(place))
                    return
                }
                if let item = self.item(id: id), SyncController.shared.bringsHereFirst(item, on: place) { return }
                self.showScheduledStep(id, on: role)
            }
            placeScheduler.currentIDForOrdering = { [weak self] in
                guard let self else { return nil }
                if self.songCovers(place) { return self.defaults.string(forKey: self.songSuspendedKey(place)) }
                return self.lockScreen.rotationWallpaperID(role)
            }
            placeScheduler.canShow = { [weak self] in self?.canShowInSchedule($0, on: place) ?? true }
        }
        syncScheduler()
        watchRoot()
        recomputeSize()
        ShareFile.clear()
        power.onChange = { [weak self] in Task { @MainActor in self?.updatePowerPaused() } }
        power.start()
        updatePowerPaused()
        rememberDisplays()
        // Installs that applied a wallpaper before this shipped have never had
        // a still written, and a display plugged in while Muro was closed has
        // no still either.
        reconcileDesktopStills()
        // Every way a lock screen comes or goes ends here, so the desktop's
        // picture is looked at again after each of them. A moment later, not
        // at once: WallpaperAgent has just been restarted, and what it names
        // as a display's picture is only true once it is back.
        lockScreen.onLockScreensChanged = { [weak self] in
            DispatchQueue.main.async {
                self?.reconcileDesktopStillsSoon()
                SyncController.shared.usageChanged()
            }
        }
        if !lockScreen.isAvailable { applySurface = .desktop }
        // Seed the default so the Settings field shows the real URL instead
        // of an empty placeholder (getter also falls back when cleared).
        // Existing installs have an older default *stored*, which would keep
        // winning over the new one and silently leave Explore empty, so retire
        // superseded defaults on launch.
        let storedCatalogURL = defaults.string(forKey: "catalogURL") ?? ""
        if storedCatalogURL.isEmpty || AppStore.retiredCatalogURLs.contains(storedCatalogURL) {
            defaults.set(AppStore.defaultCatalogURL, forKey: "catalogURL")
        }
        // The power toggles used to be @AppStorage-only (and did nothing).
        // They now live in config.json where the engine reads them — migrate
        // a value the user had set, once.
        if config.autoPauseLowPower == nil, defaults.object(forKey: "autoPauseLowPower") != nil {
            config.autoPauseLowPower = defaults.bool(forKey: "autoPauseLowPower")
            try? config.save(root: root)
        }
        if config.autoPauseBattery == nil, defaults.object(forKey: "autoPauseBattery") != nil {
            config.autoPauseBattery = defaults.bool(forKey: "autoPauseBattery")
            try? config.save(root: root)
        }
        // Same story for the full screen toggle: it was @AppStorage-only and
        // the engine never read it, so switching it off did nothing at all.
        if config.autoPauseFullScreen == nil, defaults.object(forKey: "autoPauseFullScreen") != nil {
            config.autoPauseFullScreen = defaults.bool(forKey: "autoPauseFullScreen")
            try? config.save(root: root)
        }
        Task { await refreshCatalog() }
        Task { await refreshHostedInteractive() }
        Task { await refreshHostedStatics() }
        Task { await refreshHostedColors() }
        // Day and night live wallpapers: their list, then the clock that
        // turns them, which first puts up whatever this hour asks for.
        Task {
            await refreshHostedDayNight()
            DayNightClock.shared.start()
            evaluateDayNight()
        }
        Task { await refreshMostLoved() }
        sendHeartsSoon(after: 5)
        watchGalleryForMostLoved()
        // Cloud sync: off by default, and while it is off it touches no
        // folder. Started once this init is over, since it reads the store.
        DispatchQueue.main.async { SyncController.shared.start() }
        // Reads Apple's wallpaper plists and may run pluginkit and restart
        // WallpaperAgent, so it must never sit on the launch path.
        //
        // After an update the old version's wallpaper extension can still be
        // running, so the first launch of a new build ends it and brings up
        // the new one (`retireStaleExtensionIfNeeded`).
        let heal = Task {
            await lockScreen.healIfNeeded()
            await lockScreen.retireStaleExtensionIfNeeded(firstLaunchOfBuild: UpdateRelaunch.isFirstLaunchOfBuild)
        }
        // A lock screen or screen saver step due at launch writes the same
        // store, so the first one waits for this. See `placeSteps`.
        placeSteps = Task { await heal.value }
        if lockScreenAvailable {
            lockScreen.onHeldChanged = { [weak self] in
                DispatchQueue.main.async { self?.lockScreenWatch.look(after: 10) }
            }
            Task {
                await heal.value
                lockScreenWatch.look()
            }
        }
        watchForReplacedLockScreens()
        // A monitor plugged in after Muro started has no desktop picture of
        // its own yet, and one unplugged leaves a record to give back.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.rememberDisplays()
                self.reconcileDesktopStills()
            }
        }
        // Newly published wallpapers should show up without quitting the app,
        // so re-check whenever Muro is brought back to the front.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshCatalog()
                await self?.refreshHostedInteractive()
                await self?.refreshHostedStatics()
                await self?.refreshHostedColors()
                await self?.refreshHostedDayNight()
                await self?.refreshMostLoved()
                self?.sendHeartsSoon(after: 1)
            }
        }
    }

    // MARK: - Navigation

    /// There is no direction to record here any more. The three top level
    /// tabs crossfade rather than slide, because moving a whole window moves
    /// its background with it (see `.muroTab`). The panels inside a page still
    /// track direction; they keep it in their own view state.
    func switchTab(_ new: Tab) {
        guard new != tab else { return }
        tab = new
        // Each page searches on its own. One word typed in Explore went on
        // filtering the Library and the Apple section too, which read as
        // wallpapers gone missing (full check, 2026-10-01).
        searchText = ""
        searchActive = false
    }

    // MARK: - Items

    // Everything below is derived from `manifest` + `catalog` and was being
    // rebuilt on every single access. `items` allocated an array and a
    // dictionary of the whole catalog, and `item(id:)` did that and then
    // linear-scanned the result, from inside view bodies, once per card and
    // once per playlist thumbnail. At 99 wallpapers that is wasteful; at the
    // 1000 this library is aimed at it is quadratic, and the automations
    // feature calls `item(id:)` once per step on every tick.
    private var cachedItems: [WallpaperItem]?
    private var cachedItemsByID: [String: WallpaperItem]?
    private var cachedLocalItems: [WallpaperItem]?
    private var cachedLikedItems: [WallpaperItem]?
    private var cachedNewestFirstItems: [WallpaperItem]?
    private var cachedCategories: [String]?

    private var cachedColorFamilies: [String: HostedColors.Family]?
    private var cachedDayNightPairs: [String: HostedDayNight.Pair]?

    private func invalidateItemCache() {
        cachedItems = nil
        cachedItemsByID = nil
        cachedLocalItems = nil
        cachedLikedItems = nil
        cachedNewestFirstItems = nil
        cachedCategories = nil
        cachedColorFamilies = nil
        cachedDayNightPairs = nil
        cachedMostLovedItems = nil
    }

    /// The live wallpapers with colours (`HostedColors`) whose original is in
    /// the catalog, by the original's id.
    var colorFamilies: [String: HostedColors.Family] {
        if let cachedColorFamilies { return cachedColorFamilies }
        let inCatalog = Set(catalog.map(\.id))
        var out: [String: HostedColors.Family] = [:]
        for family in hostedColors.wallpapers
        where out[family.id] == nil && inCatalog.contains(family.id) && HostedColors.isUsable(family) {
            out[family.id] = family
        }
        cachedColorFamilies = out
        return out
    }

    /// The day and night pairs Muro can offer (`HostedDayNight`), by pair id.
    var dayNightPairs: [String: HostedDayNight.Pair] {
        if let cachedDayNightPairs { return cachedDayNightPairs }
        var out: [String: HostedDayNight.Pair] = [:]
        for pair in hostedDayNight.wallpapers where out[pair.id] == nil && HostedDayNight.isUsable(pair) {
            out[pair.id] = pair
        }
        cachedDayNightPairs = out
        return out
    }

    /// A static wallpaper was downloaded or deleted, so its card changes
    /// between waiting in Explore and being here.
    func staticFilesChanged() {
        invalidateItemCache()
        objectWillChange.send()
        // They are in the synced Library list, kept as files rather than in
        // `library.json`, so the manifest's change never tells sync.
        SyncController.shared.localChanged()
    }

    var items: [WallpaperItem] {
        if let cachedItems { return cachedItems }
        // `Dictionary(uniqueKeysWithValues:)` traps on a repeated key, and the
        // catalog is a file fetched from the network. One duplicate id in a
        // published catalog.json would therefore crash every installed copy of
        // Muro at launch, with no way for the user to recover. Keep the first
        // entry and carry on instead.
        // The other colours of a few live wallpapers, from their own list.
        // Each is a live wallpaper of its own, so one downloaded here finds
        // its entry below like any download.
        let colorEntries = hostedColorsListURL.map {
            HostedColors.catalogEntries(list: hostedColors, catalog: catalog, base: $0.deletingLastPathComponent())
        } ?? []
        // Day and night live wallpapers, from their own list. Each of a pair
        // is a live wallpaper of its own, so a downloaded one finds its entry
        // below like any download.
        let dayNightEntries = hostedDayNightListURL.map {
            HostedDayNight.catalogEntries(list: hostedDayNight, base: $0.deletingLastPathComponent())
        } ?? []
        let remoteByID = Dictionary(
            (catalog + colorEntries + dayNightEntries).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seen = Set<String>()
        var out: [WallpaperItem] = []
        out.reserveCapacity(manifest.wallpapers.count + catalog.count)
        let liked = likedIDs
        for entry in manifest.wallpapers where seen.insert(entry.id).inserted {
            out.append(WallpaperItem(
                local: entry, remote: remoteByID[entry.id],
                liked: liked.contains(HostedDayNight.heartID(for: entry.id))
            ))
        }
        // Muro's own interactive wallpapers that are downloaded here.
        let added = interactiveLibraryIDs
        for entry in InteractiveWallpapers.builtInEntries() where seen.insert(entry.id).inserted {
            out.append(WallpaperItem(
                local: entry, remote: nil, liked: liked.contains(entry.id),
                inLibrary: added.contains(entry.id)
            ))
        }
        // The rest of them, on the server only. They wait in Explore for
        // Download, like any live wallpaper.
        if let base = hostedInteractiveListURL?.deletingLastPathComponent() {
            for hosted in hostedInteractive.wallpapers
            where HostedInteractive.isUsable(hosted) && seen.insert(hosted.id).inserted {
                out.append(WallpaperItem(
                    local: nil, remote: HostedInteractive.catalogEntry(for: hosted, base: base),
                    liked: liked.contains(hosted.id)
                ))
            }
        }
        // Static wallpapers, from their own list. They wait in Explore for
        // Download too; downloaded, Muro shows them like a live wallpaper.
        let downloadedStatics = Dictionary(
            HostedStatics.libraryEntries(root: root).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        if let base = hostedStaticsListURL?.deletingLastPathComponent() {
            for hosted in HostedStatics.sorted(hostedStatics.wallpapers)
            where HostedStatics.isUsable(hosted) && seen.insert(hosted.id).inserted {
                out.append(WallpaperItem(
                    local: downloadedStatics[hosted.id],
                    remote: HostedStatics.catalogEntry(for: hosted, base: base),
                    liked: liked.contains(hosted.id)
                ))
            }
        }
        // One the list no longer has stays here until it is deleted.
        for entry in downloadedStatics.values.sorted(by: { $0.title < $1.title })
        where seen.insert(entry.id).inserted {
            out.append(WallpaperItem(local: entry, remote: nil, liked: liked.contains(entry.id)))
        }
        // The colours not downloaded yet. Only their original's page leads to
        // them; Explore lists the originals.
        for remote in colorEntries where seen.insert(remote.id).inserted {
            out.append(WallpaperItem(local: nil, remote: remote, liked: liked.contains(remote.id)))
        }
        // The day and night ones not downloaded yet. Explore lists the day
        // one of each; its page leads to the night one. The pair has one
        // heart, so both show it.
        for remote in dayNightEntries where seen.insert(remote.id).inserted {
            out.append(WallpaperItem(
                local: nil, remote: remote, liked: liked.contains(HostedDayNight.heartID(for: remote.id))
            ))
        }
        for remote in catalog where !seen.contains(remote.id) {
            out.append(WallpaperItem(
                local: nil, remote: remote, liked: liked.contains(remote.id)
            ))
        }
        cachedItems = out
        return out
    }

    /// Everything, newest publish first. This is the order Explore browses in.
    ///
    /// `items` lists the library before the catalog, which is right for the
    /// places that care about what you own, and wrong for the one place that
    /// is about what has just arrived: it pushed a fresh drop below every
    /// wallpaper the user had ever downloaded, so with nine downloads the
    /// newest batch started on the fourth row, and with fifty it started on
    /// the seventeenth. The app promises new wallpapers appear at the top of
    /// Explore, and for anyone actually using it they did not.
    ///
    /// A whole batch shares one publish timestamp, so the date alone cannot
    /// decide the order inside a drop. Catalog position breaks the tie, which
    /// keeps a batch in the order it was published in, and `id` backstops the
    /// rest. That total ordering is what stops the grid reshuffling itself
    /// between launches.
    var newestFirstItems: [WallpaperItem] {
        if let cachedNewestFirstItems { return cachedNewestFirstItems }
        var position: [String: Int] = [:]
        for (index, entry) in catalog.enumerated() where position[entry.id] == nil {
            position[entry.id] = index
        }
        let out = items.sorted { a, b in
            if a.availableAt != b.availableAt { return a.availableAt > b.availableAt }
            switch (position[a.id], position[b.id]) {
            case let (x?, y?): return x < y
            // A video the user imported has no catalog position. It only ties
            // with a catalog entry when both dates are missing, and then the
            // catalog entry goes first.
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.id < b.id
            }
        }
        cachedNewestFirstItems = out
        return out
    }

    /// What Explore browses: `newestFirstItems` without the videos the person
    /// imported. Those show in the Library only (owner, 2026-09-30); Explore
    /// is the catalog, and an import there added a "My Videos" pill and
    /// counted itself into the total (full check, 2026-10-01).
    var exploreItems: [WallpaperItem] {
        // A live wallpaper's other colours are reached from its page, each
        // original standing for all of its colours (owner, 2026-11-27).
        // A day and night pair shows as its day one (owner, 2026-12-16).
        newestFirstItems.filter { !$0.isPersonalImport && !$0.isColorVariant && !$0.isNightPart }
    }

    /// The most recent drop: every wallpaper sharing the newest publish date
    /// in the catalog.
    ///
    /// Membership is by publish date and nothing else, so downloading one does
    /// not remove it, and the set only changes when a newer batch is
    /// published. That is what lets Home keep showing the latest drop long
    /// after the NEW badges on it have faded.
    var latestDropItems: [WallpaperItem] {
        guard let newest = catalog.compactMap(\.publishedAt).max() else { return [] }
        return newestFirstItems.filter {
            $0.remote?.publishedAt == newest && !$0.isColorVariant && !$0.isNightPart && !isHidden($0)
        }
    }

    /// How many wallpapers Muro's Pick draws. Three to a page, four pages.
    static let pickCount = 12

    /// Muro's Pick: twelve wallpapers at random, drawn once a day.
    ///
    /// The row used to be every wallpaper in the catalog split into pages,
    /// which is a list, not a pick. Twelve drawn at random is small enough to
    /// feel chosen, and a new twelve each morning is a reason to open Home
    /// that a fixed list never gave anyone.
    ///
    /// A day, not a launch. The draw is written to defaults with the day it
    /// was made, so quitting and reopening five times before lunch shows the
    /// same twelve, and tomorrow shows a different twelve. It also means the
    /// row does not depend on how long the app happens to have been running,
    /// which matters here because Muro stays alive in the menu bar after its
    /// window closes.
    ///
    /// A draw made before the catalog arrived is provisional, and this is the
    /// one case that has to force a re-draw. A cold launch renders Home before
    /// the fetch lands, so the pool is only what is downloaded, and with
    /// twelve or more of those the draw still comes out full size. Counting
    /// the drawn ids could not tell that apart from a real draw, so the local
    /// twelve stuck for the whole day and the catalog never reached the row.
    /// The draw now records whether it saw a catalog, and one that did not is
    /// re-drawn as soon as one arrives.
    ///
    /// Everything else keeps today's draw. Deleting a wallpaper leaves an id
    /// that no longer resolves, and re-drawing on that would re-shuffle the
    /// row on every redraw for the rest of the day, which is why what was
    /// *drawn* is compared rather than what still resolves. Staying offline
    /// keeps the local twelve rather than re-shuffling them forever, because
    /// an empty catalog is not a better pool to draw from.
    ///
    /// The latest drop is excluded because it has its own row directly above.
    var pickItems: [WallpaperItem] {
        let drop = Set(latestDropItems.map(\.id))
        // The person's own videos are not Muro's to pick; they stay in the
        // Library like everywhere else outside it.
        // Still pictures and interactive wallpapers stay in their own
        // sections, here too: the main row on Home is live wallpapers
        // (owner, 2026-12-01).
        let pool = items.filter {
            !drop.contains($0.id) && !$0.isPersonalImport && !$0.isColorVariant
                && !$0.isStatic && !$0.isInteractive && !$0.isNightPart && !isHidden($0)
        }
        let today = Calendar.current.startOfDay(for: Date())
        let drawnIDs = defaults.stringArray(forKey: "pickIDs") ?? []
        let sawCatalog = !catalog.isEmpty
        let provisional = sawCatalog && !defaults.bool(forKey: "pickDrewFromCatalog")
        if let drawnDay = defaults.object(forKey: "pickDrawDay") as? Date,
           drawnDay == today,
           !provisional,
           drawnIDs.count >= min(AppStore.pickCount, pool.count) {
            // Today's draw may have been made under an older rule, so it is
            // read back through the same filter rather than trusted. Too few
            // left and the day is drawn again.
            let saved = drawnIDs.compactMap { item(id: $0) }
                .filter { !$0.isStatic && !$0.isInteractive }
            if saved.count >= min(AppStore.pickCount, pool.count) {
                // One hidden since only leaves the row, which is not drawn
                // again under the pointer until none of it is left.
                let shown = saved.filter { !isHidden($0) }
                if !shown.isEmpty || pool.isEmpty { return shown }
            }
        }
        let drawn = Array(pool.shuffled().prefix(AppStore.pickCount))
        defaults.set(today, forKey: "pickDrawDay")
        defaults.set(drawn.map(\.id), forKey: "pickIDs")
        defaults.set(sawCatalog, forKey: "pickDrewFromCatalog")
        return drawn
    }

    var localItems: [WallpaperItem] {
        if let cachedLocalItems { return cachedLocalItems }
        // Muro's own interactive wallpapers count as downloaded only once they
        // are here and in the Library (`isDownloaded`), so only those are
        // listed.
        let out = items.filter(\.isDownloaded)
        cachedLocalItems = out
        return out
    }

    var likedItems: [WallpaperItem] {
        if let cachedLikedItems { return cachedLikedItems }
        let out = items.filter(\.liked)
        cachedLikedItems = out
        return out
    }

    /// Explore's category buttons, in the catalog's order.
    ///
    /// The order used to be first appearance in `items`, which lists what is
    /// downloaded first, so downloading an Abstract wallpaper moved Abstract
    /// to second place and deleting it moved it back: the buttons jumped
    /// under the pointer (full check, 2026-10-01). The catalog decides now,
    /// and a category only downloads still have (one the catalog dropped, or
    /// any while offline) follows it.
    var categories: [String] {
        if let cachedCategories { return cachedCategories }
        var seen = Set<String>()
        let local = items.filter { !$0.isPersonalImport }.map(\.category)
        let out = (catalog.map(\.category) + local).filter { seen.insert($0).inserted }
        cachedCategories = out
        return out
    }

    /// A dictionary lookup. This is called from view bodies far more often
    /// than anything else here, so it must not walk the library.
    func item(id: String) -> WallpaperItem? {
        // Apple's aerials are not in `items`, and must not be: Explore and the
        // Library list what Muro publishes and what the user owns, and Apple's
        // library has a page of its own. Everything that resolves an id rather
        // than browsing a list still has to find them, though, or the menu bar
        // and the Home header go blank the moment one is applied.
        if AppleAerials.isAppleID(id) { return appleItem(id: id) }
        if let cachedItemsByID { return cachedItemsByID[id] }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cachedItemsByID = byID
        return byID[id]
    }

    /// One of Apple's aerials, read straight from Apple's manifest.
    ///
    /// Cheap: `AppleAerials.cachedAerials` re-reads only when Apple's manifest
    /// itself changes, and this is a lookup in the result.
    func appleItem(id: String) -> WallpaperItem? {
        if id.hasPrefix(AppleScreenSavers.idPrefix) {
            return AppleScreenSavers.cached().first { $0.id == id }.map(appleWallpaperItem)
        }
        return AppleAerials.cachedAerials(libraryRoot: root)?
            .first { $0.id == id }
            .map(appleWallpaperItem)
    }

    /// The hero only ever plays LOCAL files (owner, 2026-07-19): a fresh
    /// install always shows exactly one wallpaper — the bundled 4K — and once
    /// the user has downloads, the hero moves among those. It never streams.
    ///
    /// The person's own imported videos are never featured here: whatever is
    /// imported shows only in the Library (owner, 2026-09-30). The full check
    /// found them in the hero strip as well as in Explore (2026-10-01).
    var heroItem: WallpaperItem? {
        if let heroID, let item = item(id: heroID), heroPlayable(item), !item.isPersonalImport {
            return item
        }
        if let applied = currentAppliedID, let item = item(id: applied), heroPlayable(item),
           !item.isPersonalImport {
            return item
        }
        if let firstLocal = localItems.first(where: { !$0.isPersonalImport }) { return firstLocal }
        if let bundled = item(id: BundledWallpaper.id) { return bundled }
        return BundledWallpaper.fallbackEntry.map {
            WallpaperItem(local: nil, remote: $0, liked: likedIDs.contains($0.id))
        }
    }

    func heroPlayable(_ item: WallpaperItem) -> Bool {
        // The banner plays videos. An interactive wallpaper is a page, and a
        // static wallpaper a picture.
        if item.isInteractive || item.isStatic { return false }
        return item.isDownloaded
            || (item.id == BundledWallpaper.id && BundledWallpaper.videoURL != nil)
    }

    /// Selector strip under the hero: everything the hero can actually play.
    var heroSelectorItems: [WallpaperItem] {
        var out = localItems.filter { !$0.isPersonalImport }
        if BundledWallpaper.videoURL != nil,
           !out.contains(where: { $0.id == BundledWallpaper.id }) {
            if let bundled = item(id: BundledWallpaper.id) {
                out.insert(bundled, at: 0)
            } else if let entry = BundledWallpaper.fallbackEntry {
                out.insert(
                    WallpaperItem(local: nil, remote: entry, liked: likedIDs.contains(entry.id)),
                    at: 0
                )
            }
        }
        return out
    }

    /// Local file for the hero: a downloaded master, or the bundled 4K.
    func heroVideoURL(for item: WallpaperItem) -> URL? {
        videoURL(for: item, mode: "smooth")
            ?? (item.id == BundledWallpaper.id ? BundledWallpaper.videoURL : nil)
    }

    var recentItems: [WallpaperItem] {
        recentIDs.compactMap { item(id: $0) }
    }

    // MARK: - Disk state

    func reloadFromDisk() {
        switch LibraryManifest.state(root: root) {
        case .loaded(let fresh):
            manifest = fresh
            libraryUnreadable = false
        case .missing:
            manifest = LibraryManifest()
            libraryUnreadable = false
        case .damaged:
            // Keep showing whatever was last read successfully. Replacing it
            // with an empty manifest would say the library is empty, which is
            // both untrue and the exact impression the old bug left behind
            // right before it made it true.
            libraryUnreadable = true
        }
        loadLikes()
        config = EngineConfig.load(root: root)
        if let saved = HostedInteractive.loadLocalList(root: root), saved != hostedInteractive {
            hostedInteractive = saved
        }
        if let saved = HostedStatics.loadLocalList(root: root), saved != hostedStatics {
            hostedStatics = saved
        }
        if let saved = HostedColors.loadLocalList(root: root), saved != hostedColors {
            hostedColors = saved
        }
        if let saved = HostedDayNight.loadLocalList(root: root), saved != hostedDayNight {
            hostedDayNight = saved
        }
        loadMostLoved()
        loadInteractiveLibrary()
        playlists = PlaylistStore.load(root: root)
        automations = AutomationStore.load(root: root)
        syncScheduler()
        // A wallpaper set from the command line, or by the engine, has to move
        // the desktop picture too. Cheap when nothing changed: a still that is
        // already on disk is set in this same turn, and a screen already
        // showing it is left alone.
        reconcileDesktopStills()
    }

    /// The scheduler owns the running schedule; the store owns what is on
    /// disk. This is the one place the two meet.
    private func syncScheduler() {
        scheduler.update(automations: automations, playlists: playlists)
        activePlaylistID = scheduler.activePlaylistID
        activeAutomationID = scheduler.activeAutomationID
        lockScheduler.update(automations: automations, playlists: playlists)
        saverScheduler.update(automations: automations, playlists: playlists)
        var playing: [SchedulePlace: ScheduleRef] = [:]
        for place in SchedulePlace.allCases {
            let runner = placeScheduler(for: place)
            if let id = runner.activePlaylistID {
                playing[place] = .playlist(id)
            } else if let id = runner.activeAutomationID {
                playing[place] = .automation(id)
            }
        }
        // Only on a change: this runs on every write to the library folder.
        if playing != nowPlaying { nowPlaying = playing }
        // A playlist started, stopped or changed: what this Mac plays. Later,
        // since this also runs while the store itself starts.
        DispatchQueue.main.async {
            SyncController.shared.usageChanged()
            AppStore.shared.keepScheduledAerials()
        }
    }

    /// The desktop's is the scheduler Muro always had. The lock screen and the
    /// screen saver have one each beside it.
    private func placeScheduler(for place: SchedulePlace) -> AutomationScheduler {
        switch place {
        case .desktop: return scheduler
        case .lockScreen: return lockScheduler
        case .screenSaver: return saverScheduler
        }
    }

    private func watchRoot() {
        let fd = open(root.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write], queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.reloadFromDisk()
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    // MARK: - Lock screens macOS replaced

    /// Notices a lock screen macOS has given to something else, so Muro
    /// stops saying "Applied" for it (#58).
    ///
    /// A picture set in System Settings or Finder lands in the same slot as
    /// Muro's lock screen, and macOS writes it into its wallpaper store, so a
    /// change there is the moment to look. Coming back to Muro is the other
    /// one, for anything that happened while the store could not be watched.
    private func watchForReplacedLockScreens() {
        guard lockScreen.isAvailable else { return }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.noticeReplacedLockScreens() }
        }
        let fd = open(LockScreenService.wallpaperStoreDirectoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write], queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleReplacedLockScreenCheck()
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        appleStoreWatcher = source
    }

    /// WallpaperAgent writes its store more than once for one change, and
    /// Muro's own applies write it too, so look once, after it has gone quiet.
    private func scheduleReplacedLockScreenCheck() {
        replacedLockScreenCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.noticeReplacedLockScreens() }
        replacedLockScreenCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// Queued behind any lock screen or screen saver step, which writes the
    /// same store, and never while an apply is running: the store is between
    /// two answers then.
    private func noticeReplacedLockScreens() {
        guard lockScreenAvailable, !applyingLockScreen else { return }
        let previous = placeSteps
        placeSteps = Task { [weak self] in
            await previous?.value
            await self?.forgetReplacedLockScreens()
        }
    }

    private func forgetReplacedLockScreens() async {
        guard !applyingLockScreen else { return }
        // What macOS names as each display's desktop picture. While Muro holds
        // a slot this is a file of the extension's; see LockScreenReplacement.
        var pictures: [String: URL] = [:]
        for screen in NSScreen.screens {
            guard let uuid = displayUUID(for: screen),
                  let url = NSWorkspace.shared.desktopImageURL(for: screen)
            else { continue }
            pictures[uuid] = url
        }
        // First the displays where Muro is only the lock screen and the
        // person set a picture: Muro keeps the picture on the desktop and
        // goes back into the slot. Whatever is still replaced after that is
        // let go below, exactly as before.
        let kept = await keepLockScreens(under: pictures)
        guard !applyingLockScreen else { return }
        let changed = await lockScreen.forgetReplacedLockScreens(
            connectedDisplays: Set(displays.map(\.id)),
            desktopPictures: pictures
        )
        if changed || !kept.isEmpty { objectWillChange.send() }
        if changed { reconcileDesktopStills() }
    }

    func recomputeSize() {
        let root = self.root
        Task.detached(priority: .utility) {
            // Videos kept in another folder sit behind a link, which counting
            // the library does not follow. See `DownloadFolder`.
            var folders = [root]
            if case .custom(let folder) = DownloadFolder.location(root: root) {
                folders.append(folder)
            }
            // The copies staged for the lock screen and the screen saver are
            // Muro's disk use too, and they were in no number anywhere: a
            // deleted wallpaper could sit there at 135 MB a copy with the
            // Storage row none the wiser. A playlist's step there is a hard
            // link to the library's own file, which is why every file is
            // counted once however many folders link it.
            folders.append(LockScreenService.stagedVideosURL)
            let sum = uniqueFileBytes(folders)
            let apple = AppleAerials.cacheSize(libraryRoot: root)
            let appleIDs = Set(AppleAerials.downloadedFiles(libraryRoot: root)
                .map { $0.deletingPathExtension().lastPathComponent })
            await MainActor.run {
                AppStore.shared.libraryBytes = sum
                AppStore.shared.appleDownloadBytes = apple
                if AppStore.shared.appleDownloadedIDs != appleIDs {
                    AppStore.shared.appleDownloadedIDs = appleIDs
                }
            }
        }
    }

    // MARK: - Remote catalog

    /// Baked-in default (PLAN §2.7): catalog.json on Cloudflare R2, served
    /// from the bucket's public URL. The app fetches it anonymously — it
    /// carries no credentials; only muro-publish (owner's machine) can write.
    /// Overridable via `defaults write com.mrrockysl.muro catalogURL …`;
    /// empty falls back here.
    ///
    /// Served from the bucket's own domain. This replaced the free r2.dev
    /// development URL, which some networks block outright: `r2.dev` is one
    /// shared hostname for every Cloudflare R2 bucket, so filtering it takes
    /// out every bucket at once, and Explore arrived empty for anyone behind
    /// such a filter (issue #7, Turkey). A hostname nobody else is on cannot
    /// be caught by somebody else's block. The r2.dev endpoint stays enabled
    /// on the bucket permanently for installs that never update.
    static let defaultCatalogURL =
        "https://cdn.murowallpaper.com/catalog.json"

    /// Former defaults. An install that still has one of these stored gets
    /// migrated to `defaultCatalogURL`; anything else is treated as a
    /// deliberate user override and left alone. A stored value always beats a
    /// new default, so a URL retired without being listed here would keep
    /// every existing install on the old host for good.
    static let retiredCatalogURLs = [
        "https://raw.githubusercontent.com/MrRockySL/Muro/main/catalog.json",
        "https://raw.githubusercontent.com/MrRockySL/Muro-Wallpapers/main/catalog.json",
        "https://pub-e910bedfcb17480a8067dba142403816.r2.dev/catalog.json",
    ]

    var catalogURLString: String {
        get {
            let stored = defaults.string(forKey: "catalogURL") ?? ""
            return stored.isEmpty ? AppStore.defaultCatalogURL : stored
        }
        set { defaults.set(newValue, forKey: "catalogURL"); Task { await refreshCatalog() } }
    }

    /// Fetches the catalog and remembers what happened.
    ///
    /// It used to be a silent no-op on every failure, which is right for the
    /// app still working offline and wrong for the user, who was left with an
    /// empty Explore and no way to know the network was the reason. The last
    /// good catalog still stays in memory, so one failed refresh never empties
    /// an Explore that was working a moment ago.
    func refreshCatalog() async {
        defer { catalogLoaded = true }
        guard let url = URL(string: catalogURLString) else {
            catalogError = .unreachable
            return
        }
        do {
            let fetched = try await RemoteCatalog.fetch(from: url)
            catalog = fetched.wallpapers
            catalogError = nil
            noteCatalogArrivals()
        } catch {
            catalogError = CatalogError.classify(error)
        }
    }

    // MARK: - Interactive wallpapers on the server

    private var hostedInteractiveRefreshing = false

    /// The interactive wallpapers on the server (`HostedInteractive`), as last
    /// read. Kept beside library.json, so Explore lists them offline too.
    private var hostedInteractive = HostedInteractive.List() {
        didSet { invalidateItemCache() }
    }

    /// The static wallpapers on the server (`HostedStatics`), as last read.
    /// Kept beside library.json, so Explore lists them offline too.
    var hostedStatics = HostedStatics.List() {
        didSet { invalidateItemCache() }
    }

    /// The live wallpapers with colours (`HostedColors`), as last read.
    /// Kept beside library.json, so the colours show offline too.
    var hostedColors = HostedColors.List() {
        didSet { invalidateItemCache() }
    }

    /// The day and night live wallpapers (`HostedDayNight`), as last read.
    /// Kept beside library.json, so they show offline too.
    var hostedDayNight = HostedDayNight.List() {
        didSet { invalidateItemCache() }
    }

    /// Where their list is read: beside the catalog, or the
    /// `interactiveListURL` default when it is set for testing, the way
    /// `catalogURL` can be.
    private var hostedInteractiveListURL: URL? {
        let override = defaults.string(forKey: "interactiveListURL") ?? ""
        return URL(string: override)
            ?? URL(string: catalogURLString).map(HostedInteractive.listURL(catalogURL:))
    }

    /// Their downloads and syncs, one at a time: each waits for the one
    /// before it, so a sync never removes or replaces a copy still arriving.
    private var hostedInteractiveWork: Task<Void, Never>?

    private func runHostedInteractive<T>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = hostedInteractiveWork
        let task = Task { @MainActor () -> T in
            await previous?.value
            return await work()
        }
        hostedInteractiveWork = Task { _ = await task.value }
        return await task.value
    }

    /// The ones the person has, which stay downloaded: in the Library, on a
    /// screen, in a playlist or an automation, or downloading right now.
    private var wantedHostedInteractive: Set<String> {
        interactiveLibraryIDs
            .union(protectedWallpaperIDs)
            .union(downloads.keys)
            .filter(InteractiveWallpapers.isBuiltIn)
    }

    /// Reads the list again, at the same moments as the catalog. A new one
    /// shows in Explore, waiting for Download like any live wallpaper. The
    /// ones the person has are downloaded when missing or changed (after an
    /// update from 6.1.1 the three that came inside the app arrive this way,
    /// so nothing goes missing), and a copy nobody has any more is removed.
    /// Offline, or with a list that cannot be read, everything stays.
    func refreshHostedInteractive() async {
        guard !hostedInteractiveRefreshing, let listURL = hostedInteractiveListURL else { return }
        hostedInteractiveRefreshing = true
        defer { hostedInteractiveRefreshing = false }
        guard let list = try? await HostedInteractive.fetchList(from: listURL) else { return }
        let listChanged = list != hostedInteractive
        if listChanged {
            hostedInteractive = list
            objectWillChange.send()
        }
        let base = listURL.deletingLastPathComponent()
        let root = self.root
        let result = await runHostedInteractive { [self] in
            await HostedInteractive.sync(
                list: list, base: base, root: root, wanted: wantedHostedInteractive
            )
        }
        if result.changed { hostedInteractiveChanged() }
        // The engine watches the library folder: this write is what makes it
        // look again and put an arrived page on a screen that was waiting.
        if listChanged || result.changed { try? HostedInteractive.saveLocalList(list, root: root) }
    }

    /// After copies arrive or go: everything that lists them reads again.
    private func hostedInteractiveChanged() {
        InteractiveWallpapers.reloadBuiltIn()
        invalidateItemCache()
        objectWillChange.send()
        reconcileDesktopStills()
    }

    /// Downloads one of them when the person asks: Download or Preview. Its
    /// progress shows like a live wallpaper's, then it is in the Library.
    private func downloadHostedInteractive(_ id: String, quietly: Bool) {
        guard downloads[id] == nil,
              let listURL = hostedInteractiveListURL,
              let entry = hostedInteractive.wallpapers.first(where: { $0.id == id })
        else { return }
        downloads[id] = 0
        let base = listURL.deletingLastPathComponent()
        let root = self.root
        let list = hostedInteractive
        Task {
            let arrived = await runHostedInteractive { [self] () -> Bool in
                do {
                    try await HostedInteractive.download(entry, base: base, root: root) { fraction in
                        Task { @MainActor in
                            guard AppStore.shared.downloads[id] != nil else { return }
                            AppStore.shared.downloads[id] = fraction
                        }
                    }
                } catch {
                    if !quietly { applyError = error.localizedDescription }
                    return false
                }
                // In the Library before the next sync can run, so it stays.
                addInteractiveToLibrary(id: id)
                return true
            }
            downloads[id] = nil
            guard arrived else { return }
            hostedInteractiveChanged()
            try? HostedInteractive.saveLocalList(list, root: root)
            recomputeSize()
        }
    }

    /// Removes the copies of ones that just left the Library.
    private func deleteHostedInteractiveCopies(_ ids: Set<String>) async {
        let root = self.root
        let gone = await runHostedInteractive { () -> Bool in
            let home = HostedInteractive.folder(root: root)
            var removed = false
            for id in ids where HostedInteractive.isSafeID(id) {
                if (try? FileManager.default.removeItem(at: home.appendingPathComponent(id))) != nil {
                    removed = true
                }
            }
            return removed
        }
        if gone {
            hostedInteractiveChanged()
            recomputeSize()
        }
    }

    /// Who made an interactive wallpaper, for its page: from its copy, or
    /// from the list when it is not downloaded.
    func interactiveAuthor(of id: String) -> String? {
        if let author = InteractiveWallpapers.author(of: id) { return author }
        let listed = hostedInteractive.wallpapers.first { $0.id == id }?.author?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return listed?.isEmpty == false ? listed : nil
    }

    /// The full-size picture on the server of one that is not downloaded,
    /// and the name its saved copy is kept under.
    func hostedStill(for id: String) -> (url: URL, cacheID: String)? {
        guard let base = hostedInteractiveListURL?.deletingLastPathComponent(),
              let entry = hostedInteractive.wallpapers.first(where: { $0.id == id })
        else { return nil }
        return (
            HostedInteractive.fileURL(base: base, entry: entry, path: InteractiveWallpapers.stillName),
            "\(id)-\(entry.version)-still"
        )
    }

    /// The Try Again button in Explore.
    func retryCatalog() {
        guard !catalogRefreshing else { return }
        Task {
            catalogRefreshing = true
            await refreshCatalog()
            catalogRefreshing = false
        }
    }

    // MARK: - "NEW" badges

    /// Catalog ids this install has already displayed at least once.
    /// Persisted, because the whole point is to survive relaunches.
    private var seenCatalogIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: "seenCatalogIDs") ?? []) }
        set { defaults.set(Array(newValue), forKey: "seenCatalogIDs") }
    }

    /// Ids that showed up in the catalog during *this* launch. Deliberately
    /// not persisted: a badge marks "this arrived since you last looked", so
    /// it lasts the session and is gone next time the app opens.
    @Published private(set) var newlyArrivedIDs: Set<String> = []

    /// A wallpaper is NEW when it has appeared in the catalog since this
    /// install last saw it. The old rule — "not downloaded means new" — badged
    /// the entire catalog on every fresh install, and for downloaded ones it
    /// measured the local `dateAdded`, i.e. when *this user* downloaded it
    /// rather than when it was published.
    ///
    /// A first run seeds the seen-set instead of badging: everything is new to
    /// a new user, so badging all of it says nothing.
    private func noteCatalogArrivals() {
        let ids = Set(catalog.map(\.id))
        guard defaults.object(forKey: "seenCatalogIDs") != nil else {
            seenCatalogIDs = ids
            return
        }
        let arrivals = ids.subtracting(seenCatalogIDs)
        // A long-absent user shouldn't return to a wall of badges, so only
        // recent publishes count. Entries with no publishedAt (catalogs from
        // before the field existed) are treated as not recent.
        let cutoff = Date().addingTimeInterval(-AppStore.newBadgeWindow)
        let recent = arrivals.filter { id in
            guard let at = catalog.first(where: { $0.id == id })?.publishedAt else { return false }
            return at > cutoff
        }
        newlyArrivedIDs.formUnion(recent)
        seenCatalogIDs = seenCatalogIDs.union(ids)
    }

    static let newBadgeWindow: TimeInterval = 30 * 86_400

    func isNew(_ item: WallpaperItem) -> Bool { newlyArrivedIDs.contains(item.id) }

    // MARK: - App version

    /// Where the "Support Muro" row in Settings goes.
    static let sponsorURL = URL(string: "https://github.com/sponsors/MrRockySL")!

    static let appVersion =
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

    // Looking for a new version of Muro, and putting it in, is
    // `UpdateCenter` (Updater.swift, 6.4).

    // MARK: - Apply

    /// What's actually showing, main display first. Per-display assignments
    /// override the all-displays fallback, so resolve through the connected
    /// displays instead of trusting a possibly-stale `allDisplays` entry
    /// (that stale read made the menu bar header show the wrong wallpaper).
    var currentAppliedID: String? {
        for display in displays {
            if let assignment = config.assignment(forDisplayUUID: display.id) {
                return assignment.wallpaperID
            }
        }
        return config.allDisplays?.wallpaperID ?? config.perDisplay.first?.value.wallpaperID
    }

    var isPaused: Bool { config.paused ?? false }

    /// Pause After has frozen every screen's wallpaper. The menu bar said
    /// Playing all through it (full check, 2026-10-01); it says Paused now,
    /// and its play button plays again. Set by the engine.
    @Published var desktopResting = false

    /// The power settings are pausing playback now: Low Power Mode or low
    /// battery, each with its switch on. Home's banner stops with the
    /// wallpapers; it went on playing in Low Power Mode (full check,
    /// 2026-10-01).
    @Published private(set) var powerPaused = false
    private let power = PowerMonitor()

    private func updatePowerPaused() {
        let now = powerPausesPlayback(
            lowPowerMode: power.isLowPowerMode,
            lowBattery: power.isLowBattery,
            autoPauseLowPower: autoPauseLowPower,
            autoPauseBattery: autoPauseBattery
        )
        if now != powerPaused { powerPaused = now }
    }
    /// Plays the resting wallpapers again. Set by the app delegate, which
    /// owns the engine.
    var replayDesktop: (() -> Void)?
    /// Shows a song's video on every display (Match the Song), with the
    /// videos made for other screen shapes and the seconds their loop
    /// takes, or nil for each display's own live wallpaper. Set by the app
    /// delegate too.
    var showSongVideo: ((URL?, [SongLookSize: URL], TimeInterval?) -> Void)?
    /// Shows the words of Lyrics and Verse over the song's video on every
    /// display, or nil for none. Set by the app delegate too.
    var showSongWords: ((SongLyricsOverlay?) -> Void)?
    /// The song last put on the lock screen and the screen saver, by place,
    /// and the one whose file is there now. See "Match the Song" at the end
    /// of this file.
    private var songShownOn: [SchedulePlace: String] = [:]
    private var songStagedOn: [SchedulePlace: String] = [:]
    /// What the wallpaper extension was last told about the song's words.
    private var lastSongShare: SongLyricsShare?
    private var songLinkedCache: (value: Bool, at: Date)?
    /// Muro is quitting, so the desktop picture is the person's own live
    /// wallpaper's again, not the song's.
    private var songLeaving = false

    func openPreview(_ item: WallpaperItem) {
        previewItem = item
        previewMode = defaultMode(for: item)
    }

    /// The 59 / 30 switch in the detail bar.
    ///
    /// It only chose what the next Set Wallpaper would use, so flipping it on
    /// a wallpaper already on screen changed nothing: the switch said 30, the
    /// bar said Applied, and the desktop went on playing 59 until the
    /// wallpaper was set again (full check, 2026-10-01). Where this wallpaper
    /// is on a desktop now, the switch takes effect there at once, making the
    /// 30 fps copy first if it is not made yet. The lock screen and the
    /// screen saver keep the copy they were given; they play for seconds at a
    /// time.
    func setPreviewMode(_ mode: String, for item: WallpaperItem) {
        previewMode = mode
        guard let entry = item.local, !AppleAerials.isAppleID(entry.id), entry.fps > 40 else { return }
        let onScreen = (config.allDisplays.map { $0.wallpaperID == entry.id && $0.mode != mode } ?? false)
            || config.perDisplay.values.contains { $0.wallpaperID == entry.id && $0.mode != mode }
        guard onScreen else { return }
        Task {
            if mode == "efficient", entry.efficientFile == nil {
                guard await ensureEfficientVariant(entry) else { return }
            }
            // Read again after the copy is made: the desktop may have moved on.
            if config.allDisplays?.wallpaperID == entry.id { config.allDisplays?.mode = mode }
            for (key, assignment) in config.perDisplay where assignment.wallpaperID == entry.id {
                config.perDisplay[key]?.mode = mode
            }
            saveConfig()
        }
    }

    func defaultMode(for item: WallpaperItem) -> String {
        // See `applyWallpaper`: an Apple aerial has no Efficient variant and
        // must never be offered one.
        if AppleAerials.isAppleID(item.id) { return "smooth" }
        let def = defaults.string(forKey: "defaultMode") ?? "smooth"
        return (def == "efficient" && item.fps > 40) ? "efficient" : "smooth"
    }

    /// Lock screens need macOS 26 and the embedded extension.
    var lockScreenAvailable: Bool { lockScreen.isAvailable }
    var lockScreenWallpaperID: String? { lockScreen.activeWallpaperID }
    var screenSaverWallpaperID: String? { lockScreen.screenSaverWallpaperID }

    /// Applying to one surface leaves the other alone.
    ///
    /// Desktop used to mean "desktop and not the lock screen", so setting a new
    /// desktop wallpaper silently tore the lock screen wallpaper out. Nobody
    /// asked for that: choosing where a wallpaper goes is not the same as
    /// asking for the wallpaper already somewhere else to be removed. Removing
    /// one is its own action, the Remove button on that surface.
    ///
    /// `fromSchedule` is set only by a playlist or automation step. Anything
    /// else is somebody choosing a wallpaper for a place, and that stops
    /// whatever schedule was playing there: left running, it put its own
    /// wallpaper back at its next step, so the choice lasted a minute and
    /// vanished with "Applied" still showing (full check, 2026-10-01).
    func setWallpaper(
        _ item: WallpaperItem,
        mode: String,
        target: ApplyTarget = .all,
        surface: ApplySurface? = nil,
        fromSchedule: Bool = false
    ) {
        // A day and night live wallpaper is set as a pair: both are
        // downloaded first, the one for this hour goes up, and Muro puts up
        // the other when the day or the night starts (`evaluateDayNight`).
        if item.isDayNight {
            if dayNightMembers(of: item).contains(where: { $0.local == nil }) {
                applyDayNightAfterDownload(
                    item, mode: mode, target: target, surface: surface, fromSchedule: fromSchedule
                )
                return
            }
            if let nowID = dayNightIDNow(for: item.id), nowID != item.id, let now = self.item(id: nowID) {
                setWallpaper(now, mode: mode, target: target, surface: surface, fromSchedule: fromSchedule)
                return
            }
        }
        // A wallpaper whose video was moved or deleted outside Muro keeps its
        // entry and its picture, and setting it used to say "Applied" while
        // nothing played and the desktop fell back to an old still (full
        // check, 2026-10-01). Checked before anything changes, so a failed
        // pick does not stop a playlist either. A playlist step just skips.
        if let missing = missingVideo(item) {
            if !fromSchedule {
                applyError = L("Muro can't find the video for “%@”. It was moved or deleted outside Muro. Delete it in the Library, then download or import it again.", missing)
            }
            return
        }
        // An interactive wallpaper reacts to the pointer and to sound, which
        // the lock screen and the screen saver cannot give it. It goes on the
        // desktop whatever was asked for.
        let surface = item.isInteractive ? ApplySurface.desktop : surface
        if !fromSchedule {
            let covered = placesCovered(by: item, surface: surface ?? .desktop)
            stopSchedules(on: covered)
            songGivesWay(to: covered)
        }
        // Apple's pictures and the ones macOS draws are handed to macOS.
        if AppleAerials.isMacOSOnly(item.id) {
            showThroughMacOS(item, target: target, surface: surface ?? .desktop)
            return
        }
        // A static wallpaper not downloaded yet is fetched first, then set
        // like any live wallpaper (`applyStaticAfterDownload`).
        if item.isStatic, item.local == nil {
            applyStaticAfterDownload(
                item, mode: mode, target: target, surface: surface, fromSchedule: fromSchedule
            )
            return
        }
        // A colour of a live wallpaper not downloaded yet, picked in the Set
        // Wallpaper panel's dots: fetched first, then set the same way
        // (`applyColorAfterDownload`).
        if item.local == nil, item.remote != nil, colorFamily(of: item.id) != nil {
            applyColorAfterDownload(
                item, mode: mode, target: target, surface: surface, fromSchedule: fromSchedule
            )
            return
        }
        guard item.local != nil else { return }
        // Whatever path it came by, one of Muro's own interactive wallpapers
        // on the desktop is in the Library.
        if item.isBuiltInInteractive { addInteractiveToLibrary(item) }
        Task {
            await applyWallpaper(
                item, mode: mode, target: target, surface: surface, fromSchedule: fromSchedule
            )
        }
    }

    /// A wallpaper whose card picture was deleted outside Muro gets a new one
    /// from its video. The lock screen and the screen saver carry a picture
    /// beside the video, and a playlist's step there went nowhere without it.
    private func ensureLibraryThumbnail(_ entry: WallpaperEntry) {
        guard !AppleAerials.isAppleID(entry.id), !entry.isStatic, !entry.isInteractive else { return }
        let picture = resolveLibraryFile(entry.thumbnail, root: root)
        guard !FileManager.default.fileExists(atPath: picture.path) else { return }
        try? FileManager.default.createDirectory(
            at: picture.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? generateThumbnail(video: resolveLibraryFile(entry.file, root: root), destination: picture)
    }

    /// The title of a wallpaper Muro has an entry for but no video file, or
    /// nil when its video is there (or it is one macOS shows itself).
    func missingVideo(_ item: WallpaperItem) -> String? {
        guard !AppleAerials.isMacOSOnly(item.id), let entry = item.local else { return nil }
        let master = resolveLibraryFile(entry.file, root: root)
        return FileManager.default.fileExists(atPath: master.path) ? nil : entry.title
    }

    private func applyWallpaper(
        _ item: WallpaperItem,
        mode: String,
        target: ApplyTarget,
        surface explicitSurface: ApplySurface?,
        fromSchedule: Bool = false,
        quiet: LinkProblems? = nil
    ) async {
        guard var entry = item.local else { return }
        let surface = explicitSurface ?? .desktop
        // Apple ships these at 240 fps, so the Efficient rule below would fire
        // on every one of them, transcode 170 MB of somebody else's video and
        // write the result into `library.json`. Smooth only.
        var resolvedMode = AppleAerials.isAppleID(entry.id)
            ? "smooth"
            : (entry.fps > 40 ? mode : "smooth")

        if resolvedMode == "efficient", entry.efficientFile == nil {
            let made = await ensureEfficientVariant(entry)
            // Deleted while its copy was being made.
            guard let refreshed = manifest.wallpapers.first(where: { $0.id == entry.id }) else { return }
            entry = refreshed
            // The 30 fps copy could not be made, a full disk for one. It
            // plays Smooth: pressing Set and seeing nothing happen, or a
            // playlist that never shows it, is worse.
            if !made { resolvedMode = "smooth" }
        }

        // An All apply is committed to the desktop engine only after the
        // Apple-side transaction succeeds, so a failed extension/store write
        // cannot leave the UI in a silently half-applied state.
        if surface == .desktop {
            applyAssignment(
                id: entry.id, mode: resolvedMode, target: target, resume: !fromSchedule
            )
        }

        let appleSurfaces = surface.appleSurfaces
        if !appleSurfaces.isEmpty {
            guard lockScreenAvailable else {
                couldNotSet(LockScreenServiceError.requiresTahoe.localizedDescription, quiet)
                return
            }
            ensureAerialThumbnail(entry)
            // A static wallpaper's lock screen and screen saver play its
            // picture as a still video, made once (`StaticStill`).
            let videoURL: URL
            if entry.isStatic {
                guard let still = await staticStillVideo(for: entry) else {
                    couldNotSet(L("The downloaded wallpaper files could not be found."), quiet)
                    return
                }
                videoURL = still
            } else {
                videoURL = resolveVideoURL(entry: entry, mode: resolvedMode, root: root)
            }
            let thumbnailURL = resolveLibraryFile(entry.thumbnail, root: root)
            guard FileManager.default.fileExists(atPath: videoURL.path),
                  FileManager.default.fileExists(atPath: thumbnailURL.path)
            else {
                couldNotSet(L("The downloaded wallpaper files could not be found."), quiet)
                return
            }

            applyingLockScreen = true
            defer { applyingLockScreen = false }
            // The lock screen is about to take the slot the desktop's picture
            // is in. The picture is kept first, so the desktop keeps it.
            if surface.coversLockScreen {
                await keepDesktopPictures(under: target)
            }
            defer { if surface.coversLockScreen { lockScreensArrived() } }
            do {
                // One pass per role. They write different keys in Apple's
                // store, so the screen saver does not displace the lock screen
                // and neither has to be given up for the other.
                for appleSurface in appleSurfaces {
                    let outcome = try await lockScreen.apply(
                        entry: entry,
                        videoURL: videoURL,
                        thumbnailURL: thumbnailURL,
                        target: target,
                        surface: appleSurface,
                        connectedDisplays: knownDisplayIDs
                    )
                    if outcome == .needsSystemSettings {
                        if let quiet {
                            quiet.list.append("macOS has not picked it up yet: choose Muro in System Settings > Wallpaper")
                        } else {
                            lockScreenNeedsSystemSettings = true
                        }
                    }
                }
                if surface == .all {
                    applyAssignment(
                        id: entry.id, mode: resolvedMode, target: target, resume: !fromSchedule
                    )
                } else {
                    pushRecent(entry.id)
                }
                objectWillChange.send()
                recomputeSize()
            } catch {
                couldNotSet(error.localizedDescription, quiet)
            }
        }
    }

    // MARK: - muro:// links

    /// What went wrong while a muro:// link's live wallpaper was being set.
    ///
    /// Somebody who sets one in Muro is looking at Muro, and is told in an
    /// alert on the gallery. Nobody is looking when a link runs, and an alert
    /// on a closed gallery opens the gallery. So what goes wrong for a link
    /// is collected here and written to the log. See `RemoteLinks`.
    final class LinkProblems {
        var list: [String] = []
    }

    private func couldNotSet(_ message: String, _ quiet: LinkProblems?) {
        if let quiet { quiet.list.append(message) } else { applyError = message }
    }

    /// What a `muro://set` link does: `setWallpaper`, for a caller nobody is
    /// watching. Three things differ.
    ///
    /// It returns once the live wallpaper is set, so the next link starts on
    /// a finished one (see `MuroLinkQueue`).
    ///
    /// A lock screen or a screen saver waits its turn in `placeSteps`, behind
    /// the repair at launch and any playlist step, and behind one that is
    /// being set in Muro itself. Links used to skip that, and two sent
    /// together each saved the record the other had not finished writing:
    /// Muro believed one display still had its old lock screen, and that
    /// one's staged video was deleted.
    ///
    /// What goes wrong is returned for the log and never shown. A link must
    /// not open a window.
    ///
    /// Only for a live wallpaper Muro plays itself. `RemoteLinks` turns the
    /// ones macOS shows away before this, and they are refused here too.
    func setWallpaper(
        fromLink original: WallpaperItem,
        target: ApplyTarget,
        surface asked: ApplySurface?
    ) async -> [String] {
        var item = original
        if let missing = missingVideo(item) {
            return ["the video for “\(missing)” was moved or deleted outside Muro"]
        }
        guard !AppleAerials.isMacOSOnly(item.id), let entry = item.local else {
            return ["not a live wallpaper in the Library"]
        }
        // An interactive wallpaper goes on the desktop whatever was asked
        // for, as in `setWallpaper`.
        let surface = item.isInteractive ? ApplySurface.desktop : asked
        let onApple = !(surface ?? .desktop).appleSurfaces.isEmpty
        // Before a playlist is stopped for something that cannot be set.
        if onApple, !lockScreenAvailable {
            return [LockScreenServiceError.requiresTahoe.localizedDescription]
        }
        let covered = placesCovered(by: item, surface: surface ?? .desktop)
        stopSchedules(on: covered)
        songGivesWay(to: covered)
        if item.isBuiltInInteractive { addInteractiveToLibrary(item) }
        let mode = defaultMode(for: item)
        // A 30 fps copy that is still to be made is made out here. It can
        // take a minute, and every lock screen step would wait behind it.
        if mode == "efficient", entry.efficientFile == nil {
            guard await ensureEfficientVariant(entry),
                  let refreshed = manifest.wallpapers.first(where: { $0.id == entry.id })
            else { return ["its 30 fps copy could not be made"] }
            item.local = refreshed
        }
        let problems = LinkProblems()
        guard onApple else {
            await applyWallpaper(item, mode: mode, target: target, surface: surface, quiet: problems)
            return problems.list
        }
        let previous = placeSteps
        let step = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            guard await self.lockScreenIsFree(within: 60) else {
                problems.list.append("Muro was still setting another lock screen")
                return
            }
            // Nothing waits between the check above and `applyWallpaper`
            // saying it is setting one, so nothing else starts in between.
            await self.applyWallpaper(item, mode: mode, target: target, surface: surface, quiet: problems)
        }
        placeSteps = step
        await step.value
        return problems.list
    }

    /// Waits until no lock screen or screen saver is being set. False when
    /// that takes longer than `seconds`.
    private func lockScreenIsFree(within seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while applyingLockScreen {
            guard Date() < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    /// `resume` is false for a playlist or automation step. A wallpaper chosen
    /// by hand is meant to be seen moving, so it lifts a pause; a step is the
    /// schedule moving on by itself, and it used to lift the pause too, so a
    /// paused desktop started playing again at the next step (full check,
    /// 2026-10-01). A step taken while paused shows the new wallpaper's first
    /// frame and stays paused.
    private func applyAssignment(id: String, mode: String, target: ApplyTarget, resume: Bool = true) {
        let assignment = EngineConfig.Assignment(wallpaperID: id, mode: mode)
        switch target {
        case .all:
            config.allDisplays = assignment
            config.perDisplay = [:]
        case .display(let uuid):
            config.perDisplay[uuid] = assignment
        }
        // Issue #54. A live wallpaper with sound chosen by hand is the one
        // heard: its sound comes on wherever it shows, and the other
        // displays' go quiet. A playlist or automation step leaves every
        // sound as it was.
        if resume, hasSound(id) {
            let off = WallpaperSound.off(
                afterApplying: id,
                off: Set(config.soundOff ?? []),
                displays: displays.map(\.id),
                wallpaper: { self.wallpaperID(onDisplay: $0) },
                hasSound: { uuid in self.wallpaperID(onDisplay: uuid).map(self.hasSound) ?? false }
            )
            config.soundOff = off.isEmpty ? nil : off.sorted()
        }
        if resume { config.paused = false }
        saveConfig()
        pushRecent(id)
    }

    // MARK: - Sound (issue #54)

    var soundEnabled: Bool { config.sound ?? false }

    func setSoundEnabled(_ on: Bool) {
        config.sound = on
        // Turning the sound on is asking to hear it.
        if on { config.soundOff = nil }
        saveConfig()
    }

    /// Whether a live wallpaper is a video the person added that kept its
    /// sound. Every live wallpaper from the catalogue is silent.
    func hasSound(_ id: String) -> Bool {
        manifest.wallpapers.first(where: { $0.id == id })?.hasSound == true
    }

    /// The live wallpaper on a display, the way the engine resolves it.
    func wallpaperID(onDisplay uuid: String) -> String? {
        config.assignment(forDisplayUUID: uuid)?.wallpaperID
    }

    /// Whether a display's page in the menu bar gets a sound button: Live
    /// Wallpaper Sound is on and the live wallpaper there has sound.
    func hasSoundButton(display uuid: String) -> Bool {
        guard soundEnabled, let id = wallpaperID(onDisplay: uuid) else { return false }
        return hasSound(id)
    }

    /// Whether the live wallpaper on a display is being heard, by the rule
    /// the engine plays it by (`WallpaperSound`). One live wallpaper on
    /// several displays plays its sound once, so every display showing it
    /// says the same.
    func soundIsOn(display uuid: String) -> Bool {
        guard soundEnabled, let id = wallpaperID(onDisplay: uuid) else { return false }
        let shown = displays.map(\.id).filter { wallpaperID(onDisplay: $0) != nil }
        let heard = WallpaperSound.displays(
            enabled: true,
            off: Set(config.soundOff ?? []),
            displays: shown,
            wallpaper: { self.wallpaperID(onDisplay: $0) },
            hasSound: { uuid in self.wallpaperID(onDisplay: uuid).map(self.hasSound) ?? false }
        )
        return heard.contains { wallpaperID(onDisplay: $0) == id }
    }

    /// A display's sound button in the menu bar. Turns the sound of the live
    /// wallpaper there on or off, never the live wallpaper itself. The same
    /// live wallpaper on other displays is the same sound, so it goes with
    /// it.
    func setSound(_ on: Bool, display uuid: String) {
        var showing: Set<String> = [uuid]
        if let id = wallpaperID(onDisplay: uuid) {
            showing.formUnion(displays.map(\.id).filter { wallpaperID(onDisplay: $0) == id })
        }
        var off = Set(config.soundOff ?? [])
        if on { off.subtract(showing) } else { off.formUnion(showing) }
        config.soundOff = off.isEmpty ? nil : off.sorted()
        saveConfig()
    }

    /// One step of a playlist or automation on the lock screen (`.desktop`,
    /// the role the lock screen renders) or the screen saver. Queued behind
    /// the step before it. See `placeSteps`.
    private func showScheduledStep(_ id: String, on role: AppleWallpaperStore.Surface) {
        // A day and night live wallpaper plays the one for this hour.
        let id = dayNightIDNow(for: id).flatMap { now in self.item(id: now)?.local != nil ? now : nil } ?? id
        guard let item = item(id: id), let entry = item.local else { return }
        let mode = defaultMode(for: item)
        let previous = placeSteps
        placeSteps = Task { [weak self] in
            await previous?.value
            await self?.performScheduledStep(entry: entry, mode: mode, on: role)
        }
    }

    private func performScheduledStep(
        entry original: WallpaperEntry,
        mode: String,
        on role: AppleWallpaperStore.Surface
    ) async {
        guard lockScreenAvailable else { return }
        var entry = original
        var resolvedMode = entry.fps > 40 ? mode : "smooth"
        if resolvedMode == "efficient", entry.efficientFile == nil {
            let made = await ensureEfficientVariant(entry)
            // Deleted while its copy was being made.
            guard let refreshed = manifest.wallpapers.first(where: { $0.id == entry.id }) else { return }
            entry = refreshed
            // Played Smooth rather than left out of the playlist for good.
            if !made { resolvedMode = "smooth" }
        }
        ensureAerialThumbnail(entry)
        ensureLibraryThumbnail(entry)
        // A static wallpaper plays its picture as a still video here, the one
        // made for it when it is set by hand (`staticStillVideo`).
        let videoURL: URL
        if entry.isStatic {
            guard let still = await staticStillVideo(for: entry) else { return }
            videoURL = still
        } else {
            videoURL = resolveVideoURL(entry: entry, mode: resolvedMode, root: root)
        }
        let thumbnailURL = resolveLibraryFile(entry.thumbnail, root: root)
        guard FileManager.default.fileExists(atPath: videoURL.path),
              FileManager.default.fileExists(atPath: thumbnailURL.path)
        else { return }
        // A playlist's first step on the lock screen takes every display's
        // slot, like a lock screen set by hand.
        if role == .desktop { await keepDesktopPictures(under: .all) }
        defer { if role == .desktop { lockScreensArrived() } }
        do {
            let outcome = try await lockScreen.showInRotation(
                entry: entry,
                videoURL: videoURL,
                thumbnailURL: thumbnailURL,
                role: role,
                connectedDisplays: knownDisplayIDs
            )
            if outcome == .needsSystemSettings { lockScreenNeedsSystemSettings = true }
            objectWillChange.send()
        } catch {
            // What failed here fails the same way at the next step, so the
            // schedule stops rather than raising the same alert every time.
            (role == .screenSaver ? saverScheduler : lockScheduler).stopEverything()
            syncScheduler()
            applyError = error.localizedDescription
        }
    }

    /// Applied on every connected display (drives the "✓ Applied" state).
    func isFullyApplied(_ item: WallpaperItem) -> Bool {
        let connected = displays
        guard !connected.isEmpty else { return false }
        return appliedDisplays(for: item.id).count == connected.count
    }

    func isApplied(_ item: WallpaperItem, surface: ApplySurface, target: ApplyTarget) -> Bool {
        // A day and night live wallpaper is set as a pair, and one or the
        // other shows by the hour, so the pair is applied wherever either is.
        if let partnerID = HostedDayNight.partner(of: item.id) {
            let ids: Set<String> = [item.id, partnerID]
            func onDesktop() -> Bool {
                switch target {
                case .all:
                    let connected = displays
                    return !connected.isEmpty && connected.allSatisfy { display in
                        config.assignment(forDisplayUUID: display.id).map { ids.contains($0.wallpaperID) } ?? false
                    }
                case .display(let uuid):
                    return config.assignment(forDisplayUUID: uuid).map { ids.contains($0.wallpaperID) } ?? false
                }
            }
            let onLock = ids.contains { lockScreen.isApplied(wallpaperID: $0, target: target) }
            let onSaver = ids.contains {
                lockScreen.isApplied(wallpaperID: $0, target: target, surface: .screenSaver)
            }
            switch surface {
            case .desktop: return onDesktop()
            case .lockscreen: return onLock
            case .screensaver: return onSaver
            case .all: return onDesktop() && onLock && onSaver
            }
        }
        if AppleAerials.isMacOSOnly(item.id) {
            return isAppliedThroughMacOS(item, surface: surface, target: target)
        }
        let desktopApplied: Bool
        switch target {
        case .all:
            desktopApplied = isFullyApplied(item)
        case .display(let uuid):
            desktopApplied = config.assignment(forDisplayUUID: uuid)?.wallpaperID == item.id
        }
        let lockApplied = lockScreen.isApplied(wallpaperID: item.id, target: target)
        let saverApplied = lockScreen.isApplied(
            wallpaperID: item.id, target: target, surface: .screenSaver
        )
        switch surface {
        case .desktop: return desktopApplied
        case .lockscreen: return lockApplied
        case .screensaver: return saverApplied
        case .all: return desktopApplied && lockApplied && saverApplied
        }
    }

    /// Removes the selected wallpaper from one target. If a per-display
    /// desktop removal came from the all-displays fallback, that fallback is
    /// first materialized so the other displays keep playing.
    func removeWallpaper(
        _ item: WallpaperItem,
        target: ApplyTarget,
        surface: ApplySurface = .desktop,
        pairDone: Bool = false
    ) {
        // A day and night live wallpaper comes off as a pair: whichever of
        // the two is on the desktop there goes too.
        if !pairDone, surface.coversDesktop, let partner = dayNightPartner(of: item) {
            removeWallpaper(partner, target: target, surface: .desktop, pairDone: true)
        }
        // Emptying a place by hand is a choice for that place too; a schedule
        // left running would fill it again at its next step.
        stopSchedules(on: placesCovered(by: item, surface: surface))
        if AppleAerials.isMacOSOnly(item.id) {
            removeFromMacOS(item, target: target, surface: surface)
            return
        }
        if surface.coversDesktop {
            switch target {
            case .all:
                if config.allDisplays?.wallpaperID == item.id { config.allDisplays = nil }
                config.perDisplay = config.perDisplay.filter { $0.value.wallpaperID != item.id }
            case .display(let uuid):
                if config.allDisplays?.wallpaperID == item.id {
                    splitAllDisplays(except: uuid)
                }
                if config.perDisplay[uuid]?.wallpaperID == item.id {
                    config.perDisplay[uuid] = nil
                }
            }
            saveConfig()
        }
        let appleSurfaces = surface.appleSurfaces
        guard !appleSurfaces.isEmpty else { return }
        Task {
            do {
                for appleSurface in appleSurfaces {
                    try await lockScreen.remove(target: target, surface: appleSurface)
                }
                objectWillChange.send()
                recomputeSize()
            } catch {
                applyError = error.localizedDescription
            }
        }
    }

    func setPaused(_ paused: Bool) {
        config.paused = paused
        saveConfig()
    }

    var playbackSpeed: Double { config.playbackSpeed ?? 1.0 }

    func setPlaybackSpeed(_ speed: Double) {
        config.playbackSpeed = speed
        saveConfig()
    }

    // Power auto-pause lives in config.json (not @AppStorage) because the
    // ENGINE is what acts on it — the same config hot-reload path as pause
    // and playback speed, and the muro-engine CLI honors it too.
    var autoPauseLowPower: Bool { config.autoPauseLowPower ?? false }
    var autoPauseBattery: Bool { config.autoPauseBattery ?? false }
    /// On by default: a covered wallpaper that keeps decoding is pure waste.
    var autoPauseFullScreen: Bool { config.autoPauseFullScreen ?? true }

    /// "Pause after": seconds of motion before a wallpaper freezes on a
    /// frame. 0 is off, which is how every existing install behaves.
    var pauseAfterSeconds: Int { config.pauseAfterSeconds ?? 0 }

    func setPauseAfter(_ seconds: Int) {
        config.pauseAfterSeconds = seconds > 0 ? seconds : nil
        saveConfig()
    }

    /// The value actually in force for one wallpaper: its own override, or
    /// the global setting when it has none.
    func effectivePauseAfter(for item: WallpaperItem) -> Int {
        guard let override = item.local?.pauseAfterSeconds else { return pauseAfterSeconds }
        return max(0, override)
    }

    func hasPauseAfterOverride(_ item: WallpaperItem) -> Bool {
        item.local?.pauseAfterSeconds != nil
    }

    /// `nil` clears the override and puts the wallpaper back on the setting.
    /// A negative value is how "never pause this one" is stored, so a
    /// wallpaper can opt out while the global setting stays on.
    func setPauseAfter(_ seconds: Int?, for item: WallpaperItem) {
        write { manifest in
            guard let index = manifest.wallpapers.firstIndex(where: { $0.id == item.id })
            else { return }
            manifest.wallpapers[index].pauseAfterSeconds = seconds
        }
    }

    /// A live wallpaper of the person's own, renamed on another Mac.
    func setTitle(_ title: String, for item: WallpaperItem) {
        write { manifest in
            guard let index = manifest.wallpapers.firstIndex(where: { $0.id == item.id }) else { return }
            manifest.wallpapers[index].title = title
        }
    }

    func setAutoPauseFullScreen(_ on: Bool) {
        config.autoPauseFullScreen = on
        saveConfig()
    }

    /// Issue #22. Both off by default, so no install behaves differently until
    /// someone turns one on.
    var playOnlyOnDesktop: Bool { config.playOnlyOnDesktop ?? false }
    var replayOnClearDesktop: Bool { config.replayOnClearDesktop ?? false }

    func setPlayOnlyOnDesktop(_ on: Bool) {
        config.playOnlyOnDesktop = on
        saveConfig()
    }

    func setReplayOnClearDesktop(_ on: Bool) {
        config.replayOnClearDesktop = on
        saveConfig()
    }

    func setAutoPauseLowPower(_ on: Bool) {
        config.autoPauseLowPower = on
        saveConfig()
        updatePowerPaused()
    }

    func setAutoPauseBattery(_ on: Bool) {
        config.autoPauseBattery = on
        saveConfig()
        updatePowerPaused()
    }

    func reapply() {
        config.paused = false
        saveConfig()
    }

    /// Internal rather than private so removing an Apple aerial can take it
    /// off the screen the same way a delete does, through the one path that
    /// also keeps the desktop picture in step.
    func saveConfig() {
        try? config.save(root: root)
        // Every apply, remove and clear lands here, including every playlist
        // and automation step, so this is the one place the desktop picture
        // has to be kept in step with.
        reconcileDesktopStills()
    }

    /// Brings every display's desktop picture into step with what Muro shows
    /// there. The one call every caller makes, so each of them hands over the
    /// same facts.
    private func reconcileDesktopStills() {
        let holding = muroLockScreenDisplays
        // A picture is kept only while Muro's lock screen is in that display's
        // slot. Once it is off, macOS shows the person's picture itself.
        // Not asked of a Muro that cannot see its lock screens at all (a
        // build run without its extension): no answer is not "none".
        if lockScreenAvailable { ownDesktop.forget(ownDesktop.displays.subtracting(holding)) }
        desktopStill.reconcile(
            config: config,
            manifest: stillManifest,
            lockScreenDisplays: lockScreenOwnedDisplays,
            muroLockScreens: holding,
            ownPictures: ownPictureFiles(holding: holding),
            song: songLeaving ? nil : songOnScreen?.places[.desktop]?.still
        )
    }

    private func reconcileDesktopStillsSoon() {
        stillsRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reconcileDesktopStills() }
        stillsRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Displays whose slot Muro's own lock screen holds, or is about to.
    /// Any display Muro has seen, so one that is only unplugged keeps the
    /// picture kept for it.
    private var muroLockScreenDisplays: Set<String> {
        guard lockScreenAvailable else { return [] }
        return Set(knownDisplayIDs.filter { lockScreen.ownsWallpaperSurface(displayUUID: $0) })
            .union(lockScreensComing)
    }

    /// The person's own picture for each display where Muro is the lock
    /// screen and plays nothing on the desktop (#58).
    ///
    /// A display with no picture kept yet may still have one on record from
    /// before: the picture Muro's first still went over, when Muro also
    /// played on that desktop. That is the person's desktop too, so it is
    /// taken up here, once.
    ///
    /// While Muro still plays on that desktop, a file of the person's own is
    /// not opened: Muro has no use for it yet, and opening it can make macOS
    /// ask them for permission, which somebody who uses Muro for the desktop
    /// too would be asked for nothing. It is taken up the moment the desktop
    /// wallpaper comes off. A picture that came with macOS can be read
    /// without asking anybody, so that one is made ready early and is
    /// already there to show.
    private func ownPictureFiles(holding: Set<String>) -> [String: URL] {
        var out: [String: URL] = [:]
        for uuid in holding {
            let muroPlaysHere = config.assignment(forDisplayUUID: uuid) != nil
            if let file = ownDesktop.picture(forDisplay: uuid) {
                if !muroPlaysHere { out[uuid] = file }
            } else if let original = desktopStill.originalPicture(forDisplay: uuid),
                      !muroPlaysHere || Self.cameWithMacOS(original) {
                adoptOriginal(original, forDisplay: uuid)
            }
        }
        return out
    }

    /// Whether this file came with macOS, so reading it never makes macOS ask
    /// the person whether Muro may.
    private static func cameWithMacOS(_ file: URL) -> Bool {
        let path = file.standardizedFileURL.path
        return path.hasPrefix("/System/") || path.hasPrefix("/Library/")
    }

    private func adoptOriginal(_ original: URL, forDisplay uuid: String) {
        let key = uuid + "|" + original.path
        guard !unadoptable.contains(key), !adopting.contains(key),
              let screen = screenPixels(forDisplay: uuid)
        else { return }
        adopting.insert(key)
        Task { [weak self] in
            guard let self else { return }
            let kept = await self.ownDesktop.remember(original, displayUUID: uuid, screen: screen)
            self.adopting.remove(key)
            if kept { self.reconcileDesktopStills() } else { self.unadoptable.insert(key) }
        }
    }

    private func screenPixels(forDisplay uuid: String) -> CGSize? {
        NSScreen.screens.first { displayUUID(for: $0) == uuid }.map {
            CGSize(
                width: $0.frame.width * $0.backingScaleFactor,
                height: $0.frame.height * $0.backingScaleFactor
            )
        }
    }

    /// Keeps the picture that is on each display's desktop, just before
    /// Muro's lock screen takes that display's slot (#58).
    ///
    /// Setting a lock screen used to change the desktop too, to a frame of
    /// the live wallpaper, because macOS has one slot for both. The picture
    /// is read here, while macOS still holds it, and handed to the extension
    /// before the lock screen is written, so the desktop goes on showing it.
    ///
    /// A display Muro's lock screen already holds is left as it is: what is
    /// in its slot is Muro, and the picture kept for it still stands. One
    /// whose slot holds a still of Muro's own is given the picture that still
    /// went over. Anything that is not one picture file (an aerial, a
    /// shuffling folder) is not kept, and that desktop falls back to a frame
    /// of the live wallpaper as before.
    private func keepDesktopPictures(under target: ApplyTarget) async {
        let wanted: [String]
        switch target {
        case .all: wanted = displays.map(\.id)
        case .display(let uuid): wanted = [uuid]
        }
        let fresh = Set(wanted.filter { !lockScreen.ownsWallpaperSurface(displayUUID: $0) })
        guard !fresh.isEmpty else { return }
        let occupants = await lockScreen.desktopOccupants(displays: fresh)
        for screen in NSScreen.screens {
            guard let uuid = displayUUID(for: screen), fresh.contains(uuid) else { continue }
            var source: URL?
            switch occupants[uuid] {
            case .picture(let file)?:
                source = desktopStill.isMuroStill(file)
                    ? desktopStill.originalPicture(forDisplay: uuid)
                    : file
            case .macOSDefault?:
                // macOS names the file of its own default wallpaper.
                source = NSWorkspace.shared.desktopImageURL(for: screen)
            default:
                source = nil
            }
            let pixels = CGSize(
                width: screen.frame.width * screen.backingScaleFactor,
                height: screen.frame.height * screen.backingScaleFactor
            )
            if let file = source,
               !desktopStill.isMuroStill(file),
               !file.path.contains(LockScreenService.extensionBundleID),
               // Not a file of the person's own while Muro plays on this
               // desktop: see `ownPictureFiles`.
               config.assignment(forDisplayUUID: uuid) == nil || Self.cameWithMacOS(file),
               await keepPicture(file, forDisplay: uuid, screen: pixels, patience: 4) {
                continue
            }
            ownDesktop.forget([uuid])
        }
        lockScreensComing = fresh
        LockScreenService.prepareExtensionFolder()
        reconcileDesktopStills()
    }

    /// Keeps one picture for one display, waiting only so long for it.
    ///
    /// The picture is the person's own file, and it can sit in a folder macOS
    /// guards (Desktop, Documents, Downloads, a drive). The first time Muro
    /// reads from one, macOS asks the person whether it may, and the read
    /// waits for their answer for as long as that takes. Nothing that is
    /// waiting on Muro may wait on that: the read runs off the main thread,
    /// and whoever asked moves on after `patience` seconds without the
    /// picture. If the answer comes later and it is yes, the picture is kept
    /// then, and the desktop is looked at again so it shows.
    private func keepPicture(
        _ file: URL, forDisplay uuid: String, screen: CGSize, patience: Double
    ) async -> Bool {
        let wait = Flag()
        let kept = await firstResult(within: patience) { [weak self] () -> Bool in
            guard let self else { return false }
            let kept = await self.ownDesktop.remember(file, displayUUID: uuid, screen: screen)
            if kept, wait.raised { self.reconcileDesktopStills() }
            return kept
        }
        wait.raised = true
        return kept ?? false
    }

    /// What `work` returns, or `nil` when it takes longer than `seconds`.
    /// The work is not stopped: it finishes by itself, unheard.
    private func firstResult<T>(
        within seconds: Double, of work: @escaping @MainActor () async -> T
    ) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let answered = Flag()
            Task { @MainActor in
                let value = await work()
                guard !answered.raised else { return }
                answered.raised = true
                continuation.resume(returning: value)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                guard !answered.raised else { return }
                answered.raised = true
                continuation.resume(returning: nil)
            }
        }
    }

    /// After the lock screen apply that `keepDesktopPictures` came before,
    /// whether it worked or not.
    private func lockScreensArrived() {
        lockScreensComing = []
        reconcileDesktopStills()
    }

    /// Puts Muro's lock screen back on each display where the person has just
    /// set a picture of their own over it, and keeps that picture on the
    /// desktop (#58). Returns the displays it did that for.
    ///
    /// Somebody who uses Muro only for the lock screen sets their desktop
    /// picture in System Settings or Finder, like on any Mac. macOS has one
    /// slot for both, so that picture pushed Muro's lock screen out. Now Muro
    /// takes the picture, shows it on the desktop itself, and goes back into
    /// the slot. Remove in Muro is how the lock screen comes off.
    ///
    /// Only where Muro plays nothing on that display's desktop. Where it
    /// does, its own window covers the desktop, so the lock screen is the
    /// only thing a picture set in System Settings can change, and taking it
    /// back would leave that choice doing nothing at all. There the lock
    /// screen is let go as before.
    ///
    /// **It must not fight macOS.** WallpaperAgent can write its own answer
    /// back over Muro's, and then this would run again, and again, with the
    /// screens blinking each time. A picture set after Muro last went back
    /// in is the person choosing again, and always counts. The same picture
    /// showing up again is macOS undoing the write: twice, and Muro lets go.
    private func keepLockScreens(under desktopPictures: [String: URL]) async -> Set<String> {
        guard lockScreenAvailable else { return [] }
        // Only the displays where Muro plays nothing on the desktop are
        // looked at, so on every other one nothing changes and no file of
        // the person's is opened.
        let connected = Set(displays.map(\.id).filter { config.assignment(forDisplayUUID: $0) == nil })
        guard !connected.isEmpty else { return [] }
        // Finding out whether it is a picture means reading the file, and
        // macOS may ask the person first (see `keepPicture`). A minute is
        // long enough to answer; after that the lock screen is let go, as it
        // would be had they said no.
        let found = await firstResult(within: 60) { [weak self] () -> [String: OwnDesktopPicture.Pick] in
            guard let self else { return [:] }
            return await self.lockScreen.picturesOverLockScreens(
                connectedDisplays: connected, desktopPictures: desktopPictures
            )
        } ?? [:]
        var wanted: [String: URL] = [:]
        for (uuid, pick) in found {
            guard config.assignment(forDisplayUUID: uuid) == nil,
                  // One of Muro's own files there is Muro's doing, not a
                  // picture the person set.
                  !OwnDesktopPicture.isInside(pick.file, root)
            else { continue }
            if let last = takenBack[uuid] {
                if let setAt = pick.setAt, setAt > last.at {
                    takenBack[uuid] = (last.at, 0)
                } else if last.undone >= 2 {
                    continue
                } else {
                    takenBack[uuid] = (last.at, last.undone + 1)
                }
            }
            wanted[uuid] = pick.file
        }
        for (uuid, file) in wanted {
            guard let screen = screenPixels(forDisplay: uuid),
                  await keepPicture(file, forDisplay: uuid, screen: screen, patience: 20)
            else {
                wanted[uuid] = nil
                continue
            }
        }
        guard !wanted.isEmpty, !applyingLockScreen else { return [] }
        // The extension has the picture before macOS asks it for the desktop.
        reconcileDesktopStills()
        applyingLockScreen = true
        defer { applyingLockScreen = false }
        let held = await lockScreen.takeBack(displays: Set(wanted.keys))
        let now = Date()
        for uuid in held { takenBack[uuid] = (now, takenBack[uuid]?.undone ?? 0) }
        return held
    }

    /// The library as the desktop picture sees it: Muro's own wallpapers and
    /// every aerial on this Mac. Apple's aerials are never written into
    /// `library.json`, so without them an aerial on the desktop had no picture
    /// to leave behind when Muro quits, and its still was swept as unknown.
    private var stillManifest: LibraryManifest {
        var combined = manifest
        combined.wallpapers += AppleAerials.libraryEntries(libraryRoot: root)
        combined.wallpapers += InteractiveWallpapers.builtInEntries()
        // Static wallpapers too: the picture Muro leaves behind is theirs.
        combined.wallpapers += HostedStatics.libraryEntries(root: root)
        return combined
    }

    /// Displays whose macOS wallpaper slot Muro's lock screen is sitting on.
    /// There is only one slot per display, so the desktop still has to leave
    /// those alone or it would throw the lock screen away.
    private var lockScreenOwnedDisplays: Set<String> {
        guard lockScreenAvailable else { return [] }
        return Set(displays.map(\.id).filter {
            lockScreen.ownsWallpaperSurface(displayUUID: $0)
                // An Apple picture set through macOS sits in the same slot.
                || macOSWallpapers.holdsDesktop(displayUUID: $0)
                // So does a picture the person set in System Settings or
                // Finder over Muro's lock screen (#58).
                || lockScreen.slotTakenByMacOS(displayUUID: $0)
        })
    }

    /// Whether Muro's own lock screen sits on this display's slot. For the
    /// wallpapers macOS shows, which take that slot over.
    func lockScreenOwnsDisplay(_ uuid: String) -> Bool {
        lockScreen.ownsWallpaperSurface(displayUUID: uuid)
    }

    /// Takes Muro's own lock screen or screen saver off before macOS is given
    /// one of Apple's wallpapers for the same place.
    func removeLockScreenForMacOS(
        target: ApplyTarget, surfaces: [AppleWallpaperStore.Surface]
    ) async throws {
        try await lockScreen.remove(target: target, surfaces: surfaces)
    }

    private func pushRecent(_ id: String) {
        // One of a day and night pair stands for both.
        let partner = HostedDayNight.partner(of: id)
        var ids = recentIDs.filter { $0 != id && $0 != partner }
        ids.insert(id, at: 0)
        recentIDs = Array(ids.prefix(10))
        defaults.set(recentIDs, forKey: "recents")
    }

    // MARK: - Displays

    var displays: [DisplayInfo] {
        NSScreen.screens.compactMap { screen in
            guard let uuid = displayUUID(for: screen) else { return nil }
            return DisplayInfo(
                id: uuid,
                name: screen.localizedName,
                pixelsW: Int(screen.frame.width * screen.backingScaleFactor),
                pixelsH: Int(screen.frame.height * screen.backingScaleFactor),
                isMain: screen == NSScreen.screens.first,
                // Ask the window server. If it cannot say, fall back to the
                // old assumption that the main display is the built-in one,
                // which is true for most people most of the time.
                isBuiltIn: displayIsBuiltIn(screen) ?? (screen == NSScreen.screens.first)
            )
        }
    }

    /// Every display Muro has seen, by UUID, whether it is plugged in now
    /// or not.
    var knownDisplayIDs: Set<String> {
        Set(defaults.stringArray(forKey: "knownDisplayIDs") ?? []).union(displays.map(\.id))
    }

    private func rememberDisplays() {
        let stored = defaults.stringArray(forKey: "knownDisplayIDs") ?? []
        let known = knownDisplayIDs
        if known.count != Set(stored).count { defaults.set(known.sorted(), forKey: "knownDisplayIDs") }
    }

    /// Takes one display out of an all-displays wallpaper: every other display
    /// keeps it as a wallpaper of its own, and `allDisplays` goes.
    ///
    /// Every display Muro has seen keeps it, not only the ones plugged in.
    /// Only the plugged-in ones used to, so changing the MacBook's wallpaper
    /// while the DELL was unplugged left the DELL with nothing; plugged back
    /// in, it showed a frozen still until it was set again (full check,
    /// 2026-10-01).
    func splitAllDisplays(except uuid: String) {
        guard let fallback = config.allDisplays else { return }
        for id in knownDisplayIDs where id != uuid && config.perDisplay[id] == nil {
            config.perDisplay[id] = fallback
        }
        config.allDisplays = nil
    }

    func appliedDisplays(for id: String) -> [DisplayInfo] {
        displays.filter { config.assignment(forDisplayUUID: $0.id)?.wallpaperID == id }
    }

    /// Everywhere this wallpaper is showing, desktops and lock screens both.
    ///
    /// The two are kept in different places, the desktop in `config` and the
    /// lock screen inside `LockScreenService`, which is why the chip used to
    /// know nothing about the lock screen and a wallpaper applied only there
    /// looked unapplied.
    func appliedPlaces(for id: String) -> [AppliedPlace] {
        if AppleAerials.isMacOSOnly(id) { return placesThroughMacOS(for: id) }
        // A day and night pair is applied wherever either one of it is.
        let ids: Set<String> = HostedDayNight.partner(of: id).map { [id, $0] } ?? [id]
        var out: [AppliedPlace] = []
        for display in displays {
            if let shown = config.assignment(forDisplayUUID: display.id)?.wallpaperID, ids.contains(shown) {
                out.append(AppliedPlace(display: display, kind: .desktop))
            }
            if lockScreenAvailable,
               ids.contains(where: { lockScreen.isApplied(wallpaperID: $0, target: .display(display.id)) }) {
                out.append(AppliedPlace(display: display, kind: .lockScreen))
            }
        }
        // One place however many displays there are, because the screen saver
        // is one setting for the whole Mac. It was missing here entirely, so a
        // wallpaper that was only the screen saver wore no chip at all and
        // there was nowhere in the library to see what the screen saver was
        // (owner, 2026-09-10).
        if lockScreenAvailable,
           ids.contains(where: { lockScreen.isApplied(wallpaperID: $0, target: .all, surface: .screenSaver) }) {
            out.append(AppliedPlace(display: nil, kind: .screenSaver))
        }
        return out
    }

    /// How much ground a wallpaper covers, once it is in more than one place.
    ///
    /// Both labels below read this rather than working it out for themselves,
    /// so the chip on a card and the sentence in the preview bar can never
    /// disagree about the same wallpaper.
    private enum AppliedSpread {
        case everywhere
        case allDisplays
        case allLockScreens
        case some(Int)
    }

    private func appliedSpread(_ places: [AppliedPlace]) -> AppliedSpread {
        let screens = displays.count
        let desktops = places.filter { $0.kind == .desktop }.count
        let locks = places.filter { $0.kind == .lockScreen }.count
        let saver = places.contains { $0.kind == .screenSaver }
        // A desktop and a lock screen per display, plus the one screen saver.
        let everyPlace = screens * (lockScreenAvailable ? 2 : 1)
            + (lockScreenAvailable ? 1 : 0)

        // "Everywhere" only reads as true when there is a lock screen it could
        // also have gone to. On a Mac that cannot do lock screens, covering
        // every display is covering every display, which is what it used to
        // say and still should.
        if places.count >= everyPlace {
            return lockScreenAvailable ? .everywhere : .allDisplays
        }
        // These two still have to mean what they say, so the screen saver
        // being in the list rules them both out.
        if locks == 0, !saver, desktops == screens { return .allDisplays }
        if desktops == 0, !saver, locks == screens { return .allLockScreens }
        return .some(places.count)
    }

    /// The one short label for the chip, whatever the wallpaper is covering.
    ///
    /// Naming the single place it is in is the useful answer and the common
    /// one. Past that a chip cannot list four names in a card corner, so it
    /// says how much ground is covered instead, and only claims "everywhere"
    /// when there is genuinely nothing left to apply it to.
    func appliedChipLabel(for id: String) -> String? {
        let places = appliedPlaces(for: id)
        guard let only = places.first else { return nil }
        if places.count == 1 { return only.chipLabel }
        switch appliedSpread(places) {
        case .everywhere: return L("EVERYWHERE")
        case .allDisplays: return L("ALL DISPLAYS")
        case .allLockScreens: return L("ALL LOCK SCREENS")
        case .some(let count): return LN("%@ PLACES", count)
        }
    }

    /// The same answer in words, for the preview bar.
    ///
    /// A card corner can only take an abbreviation; the bar under a
    /// full-screen preview has room for the sentence, and where a wallpaper
    /// is showing is the thing someone opening it wants to know.
    func appliedFullLabel(for id: String) -> String? {
        let places = appliedPlaces(for: id)
        guard let only = places.first else { return nil }
        if places.count == 1 { return only.appliedLabel }
        switch appliedSpread(places) {
        case .everywhere: return L("Applied everywhere")
        case .allDisplays: return L("Applied on all displays")
        case .allLockScreens: return L("Applied on all lock screens")
        case .some(let count): return LN("Applied in %@ places", count)
        }
    }

    // MARK: - Language

    /// Puts Muro into another language, everywhere and at once (issue #62).
    /// Nil follows the Mac's own language.
    ///
    /// The words themselves change through `Localization`, which every view
    /// that shows text is watching. What is done here is the rest: the lists
    /// that were built with the old language's names in them.
    func setLanguage(_ language: MuroLanguage?) {
        Localization.shared.choose(language)
        invalidateItemCache()
        objectWillChange.send()
    }

    // MARK: - Likes

    /// Every wallpaper this install has liked, downloaded or not.
    ///
    /// Likes used to be a flag inside `library.json`, and that file only holds
    /// wallpapers that have actually been downloaded. So the heart was switched
    /// off on everything else, and the only wallpapers anyone could like were
    /// the ones they already had, which is issue #30. A like says "I want this
    /// one", which is a thing to say before a download rather than after it, so
    /// the ids live in UserDefaults instead, the same way `seenCatalogIDs`
    /// does, and cover the whole catalog.
    private(set) var likedIDs: Set<String> = []

    // MARK: - Most Loved (MostLovedService.swift)

    /// Hearts from everyone (`MostLoved.List`), as last read. Nil until a
    /// list has been read once, which hides every number and the Home row.
    var mostLovedList: MostLoved.List? {
        didSet { cachedMostLovedItems = nil }
    }
    /// What this Muro has sent to the server and still has to.
    var heartLedger = HeartLedger()
    var cachedMostLovedItems: [WallpaperItem]?
    var heartsSending = false
    var heartsTimer: Timer?
    var heartsFailures = 0
    var heartLedgerLoaded = false
    /// Reads the counts again whenever the gallery opens (`watchGalleryForMostLoved`).
    var mostLovedWatch: AnyCancellable?

    /// Likes made by an older build sit in the manifest. They are folded in
    /// once so nobody opens this version and finds an empty Liked tab. The
    /// manifest flag is left alone: an older build reading the same library
    /// still works, and folding the same ids in again changes nothing.
    private func loadLikes() {
        var ids = Set(defaults.stringArray(forKey: "likedIDs") ?? [])
        let fromManifest = Set(manifest.wallpapers.filter(\.liked).map(\.id))
        if !fromManifest.isSubset(of: ids) {
            ids.formUnion(fromManifest)
            defaults.set(Array(ids), forKey: "likedIDs")
        }
        guard ids != likedIDs else { return }
        likedIDs = ids
        invalidateItemCache()
    }

    func toggleLike(_ item: WallpaperItem) {
        objectWillChange.send()
        // A day and night pair has one heart, on its card and on both of its
        // pages.
        let id = HostedDayNight.heartID(for: item.id)
        if likedIDs.contains(id) {
            likedIDs.remove(id)
            SyncController.shared.noteDeleted(.like, [id])
        } else {
            likedIDs.insert(id)
        }
        defaults.set(Array(likedIDs), forKey: "likedIDs")
        invalidateItemCache()
        noteHearts([id])
    }

    /// Hearts from the person's other Macs (cloud sync).
    func applySyncedLikes(add: Set<String>, remove: Set<String>) {
        guard !add.isEmpty || !remove.isEmpty else { return }
        objectWillChange.send()
        likedIDs.formUnion(add)
        likedIDs.subtract(remove)
        defaults.set(Array(likedIDs), forKey: "likedIDs")
        invalidateItemCache()
        noteHearts(add.union(remove))
    }

    // MARK: - Hidden

    /// The cards the person hid from Explore and Home (`HiddenWallpapers`),
    /// kept like `likedIDs`. No heart is touched and nothing is sent to
    /// Muro's server.
    private(set) lazy var hiddenIDs = Set(defaults.stringArray(forKey: "hiddenIDs") ?? [])

    func isHidden(_ item: WallpaperItem) -> Bool {
        HiddenWallpapers.isHidden(item.id, in: hiddenIDs)
    }

    /// Whether Explore has a Hidden section.
    var hasHidden: Bool { !hiddenIDs.isEmpty && exploreItems.contains(where: isHidden) }

    func toggleHidden(_ item: WallpaperItem) {
        let id = HiddenWallpapers.id(for: item.id)
        if hiddenIDs.contains(id) {
            setHidden(hiddenIDs.subtracting([id]))
            SyncController.shared.noteDeleted(.hidden, [id])
        } else {
            setHidden(hiddenIDs.union([id]))
            SyncController.shared.localChanged()
        }
    }

    /// Hidden or shown again on the person's other Macs (cloud sync).
    func applySyncedHidden(add: Set<String>, remove: Set<String>) {
        guard !add.isEmpty || !remove.isEmpty else { return }
        setHidden(hiddenIDs.union(add).subtracting(remove))
    }

    private func setHidden(_ ids: Set<String>) {
        objectWillChange.send()
        hiddenIDs = ids
        defaults.set(Array(ids), forKey: "hiddenIDs")
        cachedMostLovedItems = nil
    }

    /// Muro's own interactive wallpapers the person has put in the Library
    /// (owner, 2026-11-13). Download and Preview download one and add it
    /// here (owner, 2026-11-19), and deleting it from the Library takes it
    /// out and deletes its files, after which Explore offers Download and
    /// Preview once more, like any other wallpaper. Kept in UserDefaults like
    /// `likedIDs`, since `library.json` lists the person's own files. 6.1 and
    /// 6.1.1 kept the same list for the three inside the app, which is how an
    /// update knows which of them to download.
    private(set) var interactiveLibraryIDs: Set<String> = []

    /// One already on a desktop counts as added: it was set before the
    /// Library held these, and it is plainly the person's.
    private func loadInteractiveLibrary() {
        var ids = Set(defaults.stringArray(forKey: "interactiveLibraryIDs") ?? [])
        let shown = playingWallpaperIDs.filter(InteractiveWallpapers.isBuiltIn)
        if !shown.isSubset(of: ids) {
            ids.formUnion(shown)
            defaults.set(Array(ids), forKey: "interactiveLibraryIDs")
        }
        guard ids != interactiveLibraryIDs else { return }
        interactiveLibraryIDs = ids
        invalidateItemCache()
    }

    func addInteractiveToLibrary(_ item: WallpaperItem) {
        guard item.isBuiltInInteractive else { return }
        addInteractiveToLibrary(id: item.id)
    }

    private func addInteractiveToLibrary(id: String) {
        guard InteractiveWallpapers.isBuiltIn(id), !interactiveLibraryIDs.contains(id) else { return }
        objectWillChange.send()
        interactiveLibraryIDs.insert(id)
        defaults.set(Array(interactiveLibraryIDs), forKey: "interactiveLibraryIDs")
        invalidateItemCache()
    }

    /// Takes them off the desktop first, as with any wallpaper deleted while
    /// it shows, then out of the Library. Their files go in `performDelete`,
    /// once no playlist or automation holds them.
    private func removeInteractiveFromLibrary(_ ids: Set<String>) {
        var configChanged = false
        if let all = config.allDisplays?.wallpaperID, ids.contains(all) {
            config.allDisplays = nil
            configChanged = true
        }
        let kept = config.perDisplay.filter { !ids.contains($0.value.wallpaperID) }
        if kept.count != config.perDisplay.count {
            config.perDisplay = kept
            configChanged = true
        }
        if configChanged { saveConfig() }
        objectWillChange.send()
        interactiveLibraryIDs.subtract(ids)
        defaults.set(Array(interactiveLibraryIDs), forKey: "interactiveLibraryIDs")
        invalidateItemCache()
    }

    /// Every small manifest edit the interface makes, in one place.
    ///
    /// These used to be `try?`, which turned the one error worth reporting
    /// into nothing at all: with a damaged `library.json` the heart simply
    /// would not fill and Muro said nothing about why.
    private func write(_ change: @escaping (inout LibraryManifest) -> Void) {
        do {
            manifest = try LibraryWriter.update(root: root, change)
        } catch LibraryWriter.WriteError.manifestUnreadable {
            libraryUnreadable = true
        } catch {
            applyError = error.localizedDescription
        }
    }

    // MARK: - Download (remote catalog → local library)

    /// `quietly` is for a download nobody pressed a button for: one that
    /// fails says nothing.
    func download(_ item: WallpaperItem, quietly: Bool = false) {
        // Either of a day and night pair fetches both.
        if item.isDayNight {
            downloadDayNight(item, quietly: quietly)
            return
        }
        // Muro's own interactive wallpapers come from their own list on the
        // server. One whose copy is already here only goes in the Library.
        if item.isBuiltInInteractive {
            if item.local != nil {
                addInteractiveToLibrary(item)
            } else {
                downloadHostedInteractive(item.id, quietly: quietly)
            }
            return
        }
        // Apple's aerials are fetched from Apple, into Muro's own cache. The
        // catalog path below would write them into `library.json` and copy
        // them into `Masters/`, which is exactly what this feature promised
        // not to do.
        // A static wallpaper is one picture from Muro's own server.
        if item.isStatic {
            downloadStaticNow(item)
            return
        }
        if AppleAerials.isAppleID(item.id) {
            // A still picture comes as a zip to be cut in two. The ones macOS
            // draws have nothing to download.
            if item.id.hasPrefix(AppleAerials.picturePrefix) {
                downloadApplePictureNow(item)
            } else if !AppleAerials.isMacOSOnly(item.id) {
                downloadAppleAerial(item)
            }
            return
        }
        var remoteEntry = item.remote
        // The bundled wallpaper's master is already inside the app — "download"
        // it from there (file:// URL) instead of pulling 40 MB it already has.
        if item.id == BundledWallpaper.id, let fallback = BundledWallpaper.fallbackEntry {
            remoteEntry = fallback
        }
        guard let remote = remoteEntry, item.local == nil, downloads[item.id] == nil else { return }
        downloads[item.id] = 0
        let root = self.root
        let id = item.id
        Task.detached(priority: .utility) {
            do {
                try await downloadRemoteWallpaper(remote, root: root) { progress in
                    Task { @MainActor in AppStore.shared.downloads[id] = progress }
                }
                await MainActor.run {
                    AppStore.shared.downloads[id] = nil
                    AppStore.shared.reloadFromDisk()
                    AppStore.shared.recomputeSize()
                }
            } catch {
                await MainActor.run {
                    AppStore.shared.downloads[id] = nil
                    if !quietly { AppStore.shared.applyError = error.localizedDescription }
                }
            }
        }
    }

    // MARK: - Import (user's own videos)

    func importFiles(_ urls: [URL]) {
        // Interactive wallpapers: a page, or a folder with one in it.
        let pages = urls.filter(InteractiveWallpapers.canImport)
        if !pages.isEmpty { importInteractive(pages) }
        // Static wallpapers of the person's own: pictures (Discord,
        // 2026-12-18).
        let pictures = urls.filter { !pages.contains($0) && OwnStatics.canImport($0) }
        if !pictures.isEmpty { importPictures(pictures) }
        let urls = urls.filter { !pages.contains($0) && !pictures.contains($0) }
        let videos = urls.filter { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) }
        guard !videos.isEmpty else {
            // Dropping a folder or an unsupported file used to do nothing
            // whatsoever, with no hint as to why.
            if !urls.isEmpty {
                importError = L("Muro imports MP4, MOV and M4V videos, JPEG, PNG and HEIC pictures, .saver screen savers and interactive wallpapers (an HTML page, or a folder with one). Nothing was added.")
            }
            return
        }
        let skipped = urls.count - videos.count
        let root = self.root
        let known = manifest.wallpapers
        Task.detached(priority: .userInitiated) {
            var failures: [String] = []
            var already: [String] = []
            var library = known
            for (index, url) in videos.enumerated() {
                // The file name and the codec are not news to the person who
                // just dropped the file. One word, a count and a percentage
                // are the whole of what they need while they wait; a big file
                // used to sit at "Importing 1 of 4..." for most of a minute
                // with nothing moving (full check, 2026-10-01).
                let label = videos.count == 1 ? L("Importing") : L("Importing %@ of %@", index + 1, videos.count)
                await MainActor.run {
                    AppStore.shared.importStatus = label + "…"
                    AppStore.shared.importProgress = 0
                }
                // The same file twice used to make two identical wallpapers.
                // It is turned away like a second `.saver`, including the
                // same file picked twice in one go.
                let fingerprint = videoFingerprint(of: url)
                if let match = alreadyImported(source: url, fingerprint: fingerprint, in: library) {
                    already.append(match.title)
                    continue
                }
                do {
                    // A video the person adds keeps its sound (issue #54), so
                    // turning on Live Wallpaper Sound later needs no import
                    // again. It plays only while that switch is on.
                    library.append(try importVideo(
                        source: url, root: root, sourceFingerprint: fingerprint,
                        keepAudio: true
                    ) { done in
                        Task { @MainActor in
                            guard AppStore.shared.importProgress != nil else { return }
                            AppStore.shared.importProgress = done
                            AppStore.shared.importStatus = "\(label)… \(Int((done * 100).rounded()))%"
                        }
                    })
                } catch {
                    failures.append("\(url.lastPathComponent): \(importFailureReason(error))")
                }
                await MainActor.run { AppStore.shared.reloadFromDisk() }
            }
            let report = failures
            let duplicates = already
            await MainActor.run {
                AppStore.shared.importStatus = nil
                AppStore.shared.importProgress = nil
                AppStore.shared.recomputeSize()
                if !duplicates.isEmpty {
                    AppStore.shared.showImportNote(duplicates.count == 1
                        ? L("%@ is already in your Library.", duplicates[0])
                        : L("%@ of those videos are already in your Library.", duplicates.count))
                }
                // Silence here is what made a failed import look like a
                // no-op: the spinner stopped, nothing appeared, and the user
                // was told nothing at all.
                if !report.isEmpty {
                    let heading = report.count == 1
                        ? L("This video could not be imported.")
                        : L("%@ of %@ videos could not be imported.", report.count, videos.count)
                    AppStore.shared.importError =
                        ([heading] + report).joined(separator: "\n\n")
                } else if skipped > 0 {
                    AppStore.shared.importError =
                        LN("%@ files were skipped. Muro imports MP4, MOV and M4V videos.", skipped)
                }
            }
        }
    }

    /// Adds interactive wallpapers of the person's own (issue #59): each is
    /// copied into the library, then its picture is taken from the page
    /// itself. The same page added twice is turned away like a second video.
    private func importInteractive(_ picked: [URL]) {
        let root = self.root
        let known = manifest.wallpapers
        Task.detached(priority: .userInitiated) {
            var added: [WallpaperEntry] = []
            var already: [String] = []
            var failures: [String] = []
            var fingerprints = Set(known.compactMap(\.sourceFingerprint))
            for source in picked {
                let print = InteractiveWallpapers.fingerprint(of: source)
                if let print, fingerprints.contains(print) {
                    already.append(known.first { $0.sourceFingerprint == print }?.title
                        ?? source.deletingPathExtension().lastPathComponent)
                    continue
                }
                do {
                    let entry = try InteractiveWallpapers.importPage(source: source, root: root)
                    if let print { fingerprints.insert(print) }
                    added.append(entry)
                } catch InteractiveWallpapers.ImportError.tooLarge {
                    failures.append(L("%@ is too large. An interactive wallpaper can be up to 500 MB.", source.lastPathComponent))
                } catch InteractiveWallpapers.ImportError.noPage {
                    failures.append(L("%@ has no HTML page in it.", source.lastPathComponent))
                } catch {
                    failures.append("\(source.lastPathComponent): \(importFailureReason(error))")
                }
            }
            let new = added, duplicates = already, report = failures
            await MainActor.run {
                let store = AppStore.shared
                store.reloadFromDisk()
                store.recomputeSize()
                if !new.isEmpty {
                    store.showImportNote(new.count == 1
                        ? L("%@ added.", new[0].title)
                        : L("%@ interactive wallpapers added.", new.count))
                } else if !duplicates.isEmpty {
                    store.showImportNote(duplicates.count == 1
                        ? L("%@ is already in your Library.", duplicates[0])
                        : L("Those interactive wallpapers are already in your Library."))
                }
                if !report.isEmpty { store.importError = report.joined(separator: "\n\n") }
                for entry in new { store.takePicture(of: entry) }
            }
        }
    }

    /// Adds static wallpapers of the person's own: each picture is copied
    /// into the library as it is, with a card made from it. Muro shows them
    /// like the statics in Explore: the picture on the desktop, a still video
    /// of it on the lock screen and the screen saver. The same picture added
    /// twice is turned away like a second video.
    private func importPictures(_ picked: [URL]) {
        let root = self.root
        let known = manifest.wallpapers
        Task.detached(priority: .userInitiated) {
            var added: [WallpaperEntry] = []
            var already: [String] = []
            var failures: [String] = []
            var titles: [String: String] = [:]
            for entry in known { if let print = entry.sourceFingerprint { titles[print] = entry.title } }
            for (index, source) in picked.enumerated() {
                let label = picked.count == 1 ? L("Importing") : L("Importing %@ of %@", index + 1, picked.count)
                await MainActor.run { AppStore.shared.importStatus = label + "…" }
                let print = OwnStatics.fingerprint(of: source)
                if let print, let title = titles[print] {
                    already.append(title)
                    continue
                }
                do {
                    let entry = try OwnStatics.importPicture(source: source, root: root, sourceFingerprint: print)
                    if let print { titles[print] = entry.title }
                    added.append(entry)
                } catch OwnStatics.ImportError.tooLarge {
                    failures.append(L("%@ is too large. A picture can be up to 250 MB.", source.lastPathComponent))
                } catch OwnStatics.ImportError.unreadable {
                    failures.append(L("%@ could not be read as a picture.", source.lastPathComponent))
                } catch {
                    failures.append("\(source.lastPathComponent): \(importFailureReason(error))")
                }
            }
            let new = added, duplicates = already, report = failures
            await MainActor.run {
                let store = AppStore.shared
                store.importStatus = nil
                store.reloadFromDisk()
                store.recomputeSize()
                if !new.isEmpty {
                    store.showImportNote(new.count == 1
                        ? L("%@ added.", new[0].title)
                        : L("%@ static wallpapers added.", new.count))
                } else if !duplicates.isEmpty {
                    store.showImportNote(duplicates.count == 1
                        ? L("%@ is already in your Library.", duplicates[0])
                        : L("Those pictures are already in your Library."))
                }
                if !report.isEmpty { store.importError = report.joined(separator: "\n\n") }
            }
        }
    }

    /// The picture of an interactive wallpaper of the person's own that came
    /// from another Mac without one, before that Mac had taken it.
    func takePictureIfMissing(_ entry: WallpaperEntry) {
        guard entry.isInteractive,
              !FileManager.default.fileExists(atPath: resolveLibraryFile(entry.thumbnail, root: root).path)
        else { return }
        takePicture(of: entry)
    }

    /// Takes the picture an imported interactive wallpaper is shown by: the
    /// page itself, a moment after it has started.
    private func takePicture(of entry: WallpaperEntry) {
        let page = resolveLibraryFile(entry.file, root: root)
        let destination = resolveLibraryFile(entry.thumbnail, root: root)
        Task { @MainActor in
            guard await InteractiveSnapshot.save(page: page, to: destination) else { return }
            // The cards asked for this picture before it was there.
            self.objectWillChange.send()
        }
    }

    func showImportNote(_ text: String) {
        importNote = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if importNote == text { importNote = nil }
        }
    }

    // MARK: - Efficient variant

    func ensureEfficientVariant(_ entry: WallpaperEntry) async -> Bool {
        guard entry.fps > 40, entry.efficientFile == nil else { return true }
        generating.insert(entry.id)
        defer { generating.remove(entry.id) }
        let root = self.root
        let relative = "Masters/\(entry.id)-eff.mov"
        let source = root.appendingPathComponent(entry.file)
        let destination = root.appendingPathComponent(relative)
        // A video with sound keeps it in its 30 fps copy too (issue #54).
        let keepAudio = entry.hasSound == true
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try transcodeToHEVC(
                    source: source, destination: destination, halveFrameRate: true,
                    keepAudio: keepAudio
                )
            }.value
            manifest = try LibraryWriter.update(root: root) { fresh in
                guard let index = fresh.wallpapers.firstIndex(where: { $0.id == entry.id })
                else { return }
                fresh.wallpapers[index].efficientFile = relative
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Playlists

    var activePlaylist: Playlist? {
        playlists.first { $0.id == activePlaylistID }
    }

    func addPlaylist(_ playlist: Playlist) {
        playlists.append(playlist)
        savePlaylists()
    }

    func deletePlaylist(_ playlist: Playlist) {
        stopEverywhere(.playlist(playlist.id))
        playlists.removeAll { $0.id == playlist.id }
        savePlaylists()
        SyncController.shared.noteDeleted(.playlist, [playlist.id])
    }

    /// Playlists from the person's other Macs (cloud sync): new ones, changed
    /// ones and deleted ones. Two that end up with one name are told apart
    /// the same way on every Mac (`withDistinctNames`), since a playlist is
    /// picked by its name.
    func applySyncedPlaylists(save: [Playlist], delete: Set<String>) {
        guard !save.isEmpty || !delete.isEmpty else { return }
        for id in delete where playlists.contains(where: { $0.id == id }) {
            stopEverywhere(.playlist(id))
        }
        var updated = playlists.filter { !delete.contains($0.id) }
        for playlist in save {
            if let index = updated.firstIndex(where: { $0.id == playlist.id }) {
                updated[index] = playlist
            } else {
                updated.append(playlist)
            }
        }
        playlists = withDistinctNames(updated, id: \.id, name: \.name)
        savePlaylists()
    }

    func updatePlaylist(_ playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index] = playlist
        savePlaylists()
    }

    /// Stops the desktop's playlist.
    func stopPlaylist() {
        scheduler.stopPlaylist()
        syncScheduler()
    }

    func advancePlaylist(forward: Bool) {
        scheduler.advancePlaylist(forward: forward)
    }

    private func savePlaylists() {
        try? PlaylistStore.save(playlists, root: root)
        syncScheduler()
    }

    // MARK: - Automations

    var activeAutomation: Automation? {
        automations.first { $0.id == activeAutomationID }
    }

    /// Whatever schedule is driving the wallpaper right now, for the status
    /// line in the menu bar.
    var runningScheduleName: String? { scheduler.runningName }

    func addAutomation(_ automation: Automation) {
        automations.append(automation)
        saveAutomations()
    }

    func updateAutomation(_ automation: Automation) {
        guard let index = automations.firstIndex(where: { $0.id == automation.id }) else { return }
        automations[index] = automation
        saveAutomations()
    }

    func deleteAutomation(_ automation: Automation) {
        stopEverywhere(.automation(automation.id))
        automations.removeAll { $0.id == automation.id }
        saveAutomations()
        SyncController.shared.noteDeleted(.automation, [automation.id])
    }

    /// Automations from the person's other Macs, the same way as playlists.
    func applySyncedAutomations(save: [Automation], delete: Set<String>) {
        guard !save.isEmpty || !delete.isEmpty else { return }
        for id in delete where automations.contains(where: { $0.id == id }) {
            stopEverywhere(.automation(id))
        }
        var updated = automations.filter { !delete.contains($0.id) }
        for automation in save {
            if let index = updated.firstIndex(where: { $0.id == automation.id }) {
                updated[index] = automation
            } else {
                updated.append(automation)
            }
        }
        automations = withDistinctNames(updated, id: \.id, name: \.name)
        saveAutomations()
    }

    /// Stops the desktop's automation.
    func stopAutomation() {
        scheduler.stopAutomation()
        syncScheduler()
    }

    private func saveAutomations() {
        try? AutomationStore.save(automations, root: root)
        syncScheduler()
    }

    // MARK: - Playing on a place

    /// The places this Mac can play a playlist or an automation on. The lock
    /// screen and the screen saver need macOS 26 and the extension.
    var schedulePlaces: [SchedulePlace] {
        lockScreenAvailable ? SchedulePlace.allCases : [.desktop]
    }

    /// Plays a playlist or an automation on one place. Whatever that place was
    /// playing stops; every other place carries on as it was.
    func play(_ schedule: ScheduleRef, on place: SchedulePlace) {
        guard place == .desktop || lockScreenAvailable else {
            applyError = LockScreenServiceError.requiresTahoe.localizedDescription
            return
        }
        let runner = placeScheduler(for: place)
        switch schedule {
        case .playlist(let id):
            guard let playlist = playlists.first(where: { $0.id == id }),
                  !playlist.wallpaperIDs.isEmpty
            else { return }
            makeRoom(for: place)
            resumeForStart(on: place)
            if !songHandsOver(place) { rememberBefore(place) }
            runner.startPlaylist(playlist)
        case .automation(let id):
            guard let automation = automations.first(where: { $0.id == id }),
                  !automation.steps.isEmpty
            else { return }
            makeRoom(for: place)
            resumeForStart(on: place)
            if !songHandsOver(place) { rememberBefore(place) }
            runner.startAutomation(automation)
        }
        syncScheduler()
    }

    // MARK: - What a place showed before its schedule

    /// Turning a place's playlist or automation Off left its last step
    /// showing, not what the person had before it started (full check,
    /// 2026-10-01). So what a place shows is remembered when a schedule starts
    /// there, and put back when it is turned off or deleted. A wallpaper set
    /// there by hand in the meantime wins: the memory is dropped then.
    private func beforeKey(_ place: SchedulePlace) -> String { "scheduleBefore." + place.rawValue }

    private func rememberBefore(_ place: SchedulePlace) {
        let runner = placeScheduler(for: place)
        // Moving from one schedule to another keeps what was there before
        // the first one.
        guard runner.activePlaylistID == nil, runner.activeAutomationID == nil else { return }
        var shown: [String: String] = [:]
        switch place {
        case .desktop:
            if let all = config.allDisplays { shown["all"] = all.wallpaperID + "|" + all.mode }
            for (uuid, assignment) in config.perDisplay {
                shown[uuid] = assignment.wallpaperID + "|" + assignment.mode
            }
        case .lockScreen:
            shown = lockScreen.shownSelections(.desktop)
        case .screenSaver:
            shown = lockScreen.shownSelections(.screenSaver)
        }
        defaults.set(shown, forKey: beforeKey(place))
    }

    private func forgetBefore(_ places: [SchedulePlace]) {
        for place in places { defaults.removeObject(forKey: beforeKey(place)) }
    }

    /// The wallpapers a place showed before its schedule, which come back
    /// when that schedule stops.
    private func beforeWallpaperIDs(_ place: SchedulePlace) -> Set<String> {
        guard let shown = defaults.dictionary(forKey: beforeKey(place)) as? [String: String] else { return [] }
        // The desktop keeps "id|mode", the lock screen and the screen saver
        // the id alone.
        return Set(shown.values.compactMap { $0.split(separator: "|", maxSplits: 1).first.map(String.init) })
    }

    /// Puts a place back the way it was before its schedule started. Nothing
    /// remembered (a schedule started by an older build) keeps the last step,
    /// as before. A wallpaper deleted since is left out.
    ///
    /// `key` is where it was remembered: a schedule's by default, or a
    /// song's (Match the Song), put back the same way.
    private func restoreBefore(_ place: SchedulePlace, key: String? = nil) {
        let key = key ?? beforeKey(place)
        guard let shown = defaults.dictionary(forKey: key) as? [String: String] else { return }
        defaults.removeObject(forKey: key)
        if place == .desktop {
            var all: EngineConfig.Assignment?
            var perDisplay: [String: EngineConfig.Assignment] = [:]
            for (key, value) in shown {
                let parts = value.split(separator: "|", maxSplits: 1).map(String.init)
                guard let id = parts.first, item(id: id) != nil else { continue }
                let assignment = EngineConfig.Assignment(
                    wallpaperID: id, mode: parts.count > 1 ? parts[1] : "smooth"
                )
                if key == "all" { all = assignment } else { perDisplay[key] = assignment }
            }
            config.allDisplays = all
            config.perDisplay = perDisplay
            saveConfig()
            return
        }
        let role: AppleWallpaperStore.Surface = place == .lockScreen ? .desktop : .screenSaver
        let surface: ApplySurface = place == .lockScreen ? .lockscreen : .screensaver
        // `all` first: it replaces every display, then each display's own goes
        // on top of it.
        let keys = shown.keys.sorted { ($0 == "all" ? 0 : 1, $0) < ($1 == "all" ? 0 : 1, $1) }
        // Cloud sync's "Only when this Mac plays them" keeps these on this
        // Mac while they go back on, which takes a few seconds here: between
        // the schedule stopping and them being shown, nothing else says they
        // are in use.
        let restoring = Set(shown.values)
        restoringWallpaperIDs.formUnion(restoring)
        let previous = placeSteps
        placeSteps = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            defer {
                self.restoringWallpaperIDs.subtract(restoring)
                SyncController.shared.usageChanged()
            }
            if self.lockScreen.isRotating(role) {
                do {
                    try await self.lockScreen.removeRotation(role)
                } catch {
                    self.applyError = error.localizedDescription
                    return
                }
            }
            for key in keys {
                guard let id = shown[key], let item = self.item(id: id), item.local != nil else { continue }
                await self.applyWallpaper(
                    item,
                    mode: self.defaultMode(for: item),
                    target: key == "all" ? .all : .display(key),
                    surface: surface,
                    fromSchedule: true
                )
            }
            self.objectWillChange.send()
        }
    }

    /// What `restoreBefore` is putting back on the lock screen or the screen
    /// saver right now.
    private var restoringWallpaperIDs: Set<String> = []

    /// Starting a playlist or an automation is a choice made by hand, so it
    /// plays, the way it always did. Only the steps after it keep a pause
    /// (see `applyAssignment`).
    private func resumeForStart(on place: SchedulePlace) {
        guard place == .desktop, isPaused else { return }
        config.paused = false
        try? config.save(root: root)
    }

    /// Stops whatever a place is playing, and puts back what it showed before
    /// that started.
    func stopPlaying(on place: SchedulePlace) {
        let runner = placeScheduler(for: place)
        let wasPlaying = runner.activePlaylistID != nil || runner.activeAutomationID != nil
        runner.stopEverything()
        syncScheduler()
        // Back to what was there before it started. See `restoreBefore`.
        if wasPlaying { scheduleStopped(on: place) }
    }

    /// The places a playlist or an automation is playing on, in order.
    func places(playing schedule: ScheduleRef) -> [SchedulePlace] {
        SchedulePlace.allCases.filter { nowPlaying[$0] == schedule }
    }

    func name(of schedule: ScheduleRef) -> String? {
        switch schedule {
        case .playlist(let id): return playlists.first { $0.id == id }?.name
        case .automation(let id): return automations.first { $0.id == id }?.name
        }
    }

    /// Starts it again on every place it is playing, so an edit to it takes
    /// effect now rather than at its next step.
    func restartWherePlaying(_ schedule: ScheduleRef) {
        for place in places(playing: schedule) { play(schedule, on: place) }
    }

    /// For a delete: nothing may go on playing something that is gone.
    private func stopEverywhere(_ schedule: ScheduleRef) {
        let playing = places(playing: schedule)
        guard !playing.isEmpty else { return }
        for place in playing { placeScheduler(for: place).stopEverything() }
        syncScheduler()
        // A deleted schedule stops the way Off does.
        for place in playing { scheduleStopped(on: place) }
    }

    /// The places a wallpaper chosen by hand takes over. One of the wallpapers
    /// macOS shows itself (a still picture, a drawn one, a screen saver file)
    /// on the desktop is the lock screen too, because macOS keeps the two on
    /// one key; anything Muro plays keeps them apart.
    private func placesCovered(by item: WallpaperItem, surface: ApplySurface) -> [SchedulePlace] {
        var places: [SchedulePlace] = []
        if surface.coversDesktop { places.append(.desktop) }
        if surface.coversLockScreen || (AppleAerials.isMacOSOnly(item.id) && surface.coversDesktop) {
            places.append(.lockScreen)
        }
        if surface.coversScreenSaver { places.append(.screenSaver) }
        return places
    }

    /// Stops what these places are playing. Every other place carries on.
    private func stopSchedules(on places: [SchedulePlace]) {
        let playing = places.filter {
            let runner = placeScheduler(for: $0)
            return runner.activePlaylistID != nil || runner.activeAutomationID != nil
        }
        guard !playing.isEmpty else { return }
        for place in playing { placeScheduler(for: place).stopEverything() }
        syncScheduler()
        // The wallpaper chosen by hand is what stays, not what was there
        // before the schedule.
        forgetBefore(playing)
    }

    /// Where macOS keeps the lock screen and the screen saver on one key, the
    /// two are one place: starting on either stops the other, or each step
    /// would take the key back from the other one, with a flash every time.
    private func makeRoom(for place: SchedulePlace) {
        guard place != .desktop, lockScreen.lockAndSaverAreLinked else { return }
        let other: SchedulePlace = place == .lockScreen ? .screenSaver : .lockScreen
        placeScheduler(for: other).stopEverything()
        forgetBefore([other])
    }

    // MARK: - Delete

    /// The one delete path in the app.
    ///
    /// A wallpaper is referenced from seven places: its files on disk, the
    /// library manifest, the display assignments, the lock screen selection,
    /// the playlists, the recents strip and the hero. Every removal written
    /// before this one touched two of them, which is how a playlist could end
    /// up rotating through wallpapers that were no longer on the Mac.
    ///
    /// Order matters. The wallpaper is taken off the screen first, so the
    /// engine drops its layer while the file it is decoding still exists, and
    /// only then does the file go. That is also why an applied wallpaper no
    /// longer has to be protected from deletion: this un-applies it first.
    ///
    /// With cloud sync on, a Delete takes the live wallpapers in the synced
    /// Library list off every Mac. `onlyThisMac` is Remove Download, and a
    /// delete that came from another Mac: those take it off this Mac alone.
    func deleteWallpapers(_ items: [WallpaperItem], onlyThisMac: Bool = false) {
        // A day and night live wallpaper is one card for two videos: both go.
        let items = withDayNightPartners(items)
        let synced = SyncController.libraryIDs(items)
        if onlyThisMac {
            SyncController.shared.noteRemovedHere(synced)
        } else {
            SyncController.shared.noteDeleted(.library, synced)
        }
        // Static wallpapers leave every place they are shown, like a live
        // wallpaper, and then their downloaded picture goes.
        // A picture of the person's own is a library entry like their videos,
        // so it goes with those, its folder and all.
        let statics = Set(items.filter { $0.isStatic && !$0.isOwnPicture && isStaticDownloaded($0) }.map(\.id))
        let entries = items.filter {
            !AppleAerials.isAppleID($0.id) && !$0.isBuiltInInteractive && (!$0.isStatic || $0.isOwnPicture)
        }
            .compactMap(\.local)
        // Muro's own interactive wallpapers come out of the Library at once,
        // and their files go with a live wallpaper's below.
        let builtIn = Set(items.filter(\.isBuiltInInteractive).map(\.id))
        if !builtIn.isEmpty { removeInteractiveFromLibrary(builtIn) }
        let apple = items.map(\.id).filter { appleDownloadFile(id: $0) != nil }
        // The person's own screen savers go to the Trash (owner, 2026-09-30).
        let savers = items.map(\.id).filter(canDeleteScreenSaver)
        if !savers.isEmpty { Task { await deleteScreenSavers(savers) } }
        guard !entries.isEmpty || !apple.isEmpty || !builtIn.isEmpty || !statics.isEmpty else { return }
        // Taken off this Mac only, with cloud sync on: it is still in the
        // Library, so playlists and automations keep it. They sync, and
        // pruning them here would take it out of them on every Mac. A step
        // with it skips it here, or brings it back when this Mac keeps only
        // what it plays.
        let keepSchedules = onlyThisMac && SyncController.shared.isOn
        Task {
            await performDelete(
                entries, apple: apple, interactive: builtIn, statics: statics, keepSchedules: keepSchedules
            )
        }
    }

    /// What the interface calls. Nothing deletes without an answer, so the
    /// button, the menu item and the batch bar all end up in the same sheet.
    func requestDelete(_ items: [WallpaperItem], removingDownload: Bool = false) {
        // A day and night live wallpaper is one card for two videos, and
        // both go: the sheet shows both, with both their sizes.
        let items = withDayNightPartners(items)
        // From the Apple section, only what Muro downloaded can go: macOS's
        // own aerials are not Muro's to touch, and the ones macOS draws have
        // no file at all.
        let deletable = items.filter { item in
            // Muro's own interactive wallpapers come out of the Library, and
            // their files with them. Download brings one back.
            if item.isBuiltInInteractive { return item.isDownloaded }
            if item.isStatic { return isStaticDownloaded(item) }
            return (AppleAerials.isAppleID(item.id) ? appleDownloadFile(id: item.id) != nil : item.local != nil)
                || canDeleteScreenSaver(item.id)
        }
        guard !deletable.isEmpty else { return }
        pendingDelete = DeleteRequest(items: deletable, removingDownload: removingDownload)
    }

    func deleteWallpaper(_ item: WallpaperItem) {
        deleteWallpapers([item])
    }

    private func performDelete(
        _ entries: [WallpaperEntry], apple: [String] = [], interactive: Set<String> = [],
        statics: Set<String> = [], keepSchedules: Bool = false
    ) async {
        // A shared copy is a hard link and would keep a deleted video on disk.
        ShareFile.clear()
        // Downloads from the Apple section go the same way. An aerial macOS
        // keeps a copy of goes on playing from that copy, so it stays where
        // it is and only Muro's file goes. Muro's own interactive wallpapers
        // leave every list the same way too.
        let ids = Set(entries.map(\.id))
            .union(apple.filter { !macOSKeepsAerial($0) })
            .union(interactive)
            .union(statics)

        // Whether the desktop was showing one of them, for step 5: a playlist
        // or automation playing there has to put something else on.
        let desktopShowedDeleted = (config.allDisplays.map { ids.contains($0.wallpaperID) } ?? false)
            || config.perDisplay.values.contains { ids.contains($0.wallpaperID) }

        // 1. Off the desktop. A deleted all-displays wallpaper clears every
        //    display, which is what deleting the thing on screen means.
        var configChanged = false
        if let all = config.allDisplays?.wallpaperID, ids.contains(all) {
            config.allDisplays = nil
            configChanged = true
        }
        let keptPerDisplay = config.perDisplay.filter { !ids.contains($0.value.wallpaperID) }
        if keptPerDisplay.count != config.perDisplay.count {
            config.perDisplay = keptPerDisplay
            configChanged = true
        }
        if configChanged { saveConfig() }

        // 2. Off the lock screen and the screen saver. Those keep their own
        //    staged copy of the video inside the extension container and a
        //    record in Apple's wallpaper store, so removing the selection is
        //    what puts the user's real wallpaper back and releases the copy.
        //    Both roles are swept: a wallpaper deleted while it was only the
        //    screen saver used to leave its record and its staged file behind.
        for role in [AppleWallpaperStore.Surface.desktop, .screenSaver] {
            for target in lockScreen.targets(showing: ids, surface: role) {
                do {
                    try await lockScreen.remove(target: target, surface: role)
                } catch {
                    applyError = error.localizedDescription
                }
            }
        }
        //    Apple's pictures are shown by macOS itself, which reads them from
        //    the very file about to go, so macOS gets its own wallpaper back.
        for id in apple where macOSWallpapers.shownIDs.contains(id) {
            do {
                try await macOSWallpapers.remove(id: id, surface: .desktop, targetKey: "all")
            } catch {
                applyError = error.localizedDescription
            }
        }

        // 3. The manifest and the files, through the writer so a download
        //    finishing in the same moment cannot lose its own entry. Off the
        //    main actor: a batch delete can be dozens of large files.
        let root = self.root
        let muroIDs = Set(entries.map(\.id))
        if !muroIDs.isEmpty,
           let updated = try? await Task.detached(priority: .utility, operation: {
               try LibraryWriter.delete(ids: muroIDs, root: root)
           }).value {
            manifest = updated
        }
        //    Apple's files are not in the manifest. Each is only Muro's own
        //    download, so macOS's copies are never touched.
        let appleFiles = apple.compactMap { appleDownloadFile(id: $0) }
        if !appleFiles.isEmpty {
            await Task.detached(priority: .utility) {
                for file in appleFiles { try? FileManager.default.removeItem(at: file) }
            }.value
            finishedAppleAerialChange()
        }

        // 4. Every list that points at it by id. Left alone, these are the
        //    dead references the old removal paths kept leaving behind.
        //    What was playing is read first: saving a playlist or automation
        //    with nothing left in it stops it, and it could not be named after.
        let runningPlaylist = activePlaylistID
        let runningAutomation = activeAutomationID
        let (prunedPlaylists, emptied) = keepSchedules
            ? (playlists, [String]()) : PlaylistStore.pruned(playlists, removing: ids)
        if prunedPlaylists != playlists {
            playlists = prunedPlaylists
            savePlaylists()
        }
        if let running = runningPlaylist, emptied.contains(running) {
            let name = playlists.first { $0.id == running }?.name ?? L("The playlist")
            stopPlaylist()
            deleteNotice = StopNotice(
                title: L("Playlist stopped"),
                message: L("%@ has no wallpapers left, so it stopped.", name)
            )
        }
        let (prunedAutomations, emptiedAutomations) = keepSchedules
            ? (automations, [String]()) : AutomationStore.pruned(automations, removing: ids)
        if prunedAutomations != automations {
            automations = prunedAutomations
            saveAutomations()
        }
        if let running = runningAutomation, emptiedAutomations.contains(running) {
            let name = automations.first { $0.id == running }?.name ?? L("The automation")
            stopAutomation()
            deleteNotice = StopNotice(
                title: L("Automation stopped"),
                message: L("%@ has no wallpapers left, so it stopped.", name)
            )
        }

        // 5. A playlist or automation playing on the desktop whose wallpaper
        //    was just taken off it shows its next one now. Waiting for its next
        //    step left the desktop with nothing on it, for up to a whole clock
        //    window, while its card still said Playing (full check, 2026-10-01).
        if desktopShowedDeleted,
           scheduler.activePlaylistID != nil || scheduler.activeAutomationID != nil {
            scheduler.showCurrentAgain()
        }

        //    A playlist or automation on the lock screen or the screen saver
        //    shows its wallpaper behind a fixed id, which step 2 cannot see.
        //    Its video is a hard link, so a deleted file would stay on disk
        //    behind it until the next step. The next step is now. With nothing
        //    running there any more, the place goes back to the user's own.
        for (place, role) in [
            (lockScheduler, AppleWallpaperStore.Surface.desktop),
            (saverScheduler, AppleWallpaperStore.Surface.screenSaver),
        ] {
            guard let shown = lockScreen.rotationWallpaperID(role), ids.contains(shown)
            else { continue }
            if place.activePlaylistID != nil || place.activeAutomationID != nil {
                place.showCurrentAgain()
                // The step is queued behind any other; wait for it and check
                // it really replaced the deleted video. When nothing it has
                // left can play, the deleted wallpaper stayed on the lock
                // screen behind its hard link, kept its file on disk and came
                // back on the desktop after Quit (full check, 2026-10-01).
                await placeSteps?.value
                guard let still = lockScreen.rotationWallpaperID(role), ids.contains(still)
                else { continue }
            }
            do {
                // Only the playlist's own records; a display with a lock
                // screen of its own keeps it. See `removeRotation`.
                try await lockScreen.removeRotation(role)
            } catch {
                applyError = error.localizedDescription
            }
        }

        if recentIDs.contains(where: { ids.contains($0) }) {
            recentIDs.removeAll { ids.contains($0) }
            defaults.set(recentIDs, forKey: "recents")
        }
        if let heroID, ids.contains(heroID) { self.heroID = nil }
        // A catalog wallpaper still has a card to show after its download is
        // deleted. A personal import does not, so its open preview would sit
        // there as an empty layer.
        if let previewItem, ids.contains(previewItem.id), item(id: previewItem.id) == nil {
            self.previewItem = nil
        }

        // Muro's own interactive wallpapers: their files, now that no screen,
        // playlist or automation holds them (owner, 2026-11-19). Download
        // brings one back.
        if !interactive.isEmpty { await deleteHostedInteractiveCopies(interactive) }

        // Static wallpapers: their pictures, now that nothing shows them.
        if !statics.isEmpty {
            let root = self.root
            await Task.detached(priority: .utility) {
                for id in statics { HostedStatics.removeDownloads(id: id, root: root) }
            }.value
            staticFilesChanged()
        }

        recomputeSize()
    }

    // MARK: - Storage

    /// The wallpapers Clear keeps: whatever is on screen right now, on any
    /// display, the lock screen or the screen saver, and every wallpaper a
    /// playlist or an automation uses.
    ///
    /// Playlist members were left out for a while, so that a library kept
    /// entirely in one playlist could still be cleared. What that did in
    /// practice was empty playlists and automations behind the user's back:
    /// Clear is about freeing space, and nothing on its sheet said a playlist
    /// would lose half its wallpapers and an automation its steps. They are
    /// kept again (the rule of 2026-07-18), and the sheet now says so.
    var protectedWallpaperIDs: Set<String> {
        let ids = playingWallpaperIDs.union(scheduledWallpaperIDs)
        // A day and night live wallpaper needs both of its videos: the other
        // one goes up when the day or the night starts.
        return ids.union(ids.compactMap { HostedDayNight.partner(of: $0) })
    }

    /// Every wallpaper a playlist or an automation uses, playing or not.
    var scheduledWallpaperIDs: Set<String> {
        var ids = Set(playlists.flatMap(\.wallpaperIDs))
        for automation in automations { ids.formUnion(automation.steps.map(\.wallpaperID)) }
        return ids
    }

    /// For "Only when this Mac plays them" (cloud sync): `bring` is what this
    /// Mac plays now and next, which must be here; `keep` stays here as well,
    /// a running playlist's or automation's others it has already, so a short
    /// playlist never downloads the same live wallpaper twice, and what a
    /// place showed before its schedule, which comes back when the schedule
    /// stops (it was taken off and downloaded again, found in testing,
    /// 2026-11-28).
    func playedUsage() -> (bring: Set<String>, keep: Set<String>) {
        var bring = playingWallpaperIDs
        var keep = restoringWallpaperIDs
        for place in SchedulePlace.allCases {
            let runner = placeScheduler(for: place)
            bring.formUnion(runner.comingWallpaperIDs())
            if let playlist = runner.activePlaylist { keep.formUnion(playlist.wallpaperIDs) }
            if let automation = runner.activeAutomation { keep.formUnion(automation.steps.map(\.wallpaperID)) }
            if runner.activePlaylistID != nil || runner.activeAutomationID != nil {
                keep.formUnion(beforeWallpaperIDs(place))
            }
        }
        return (bring, keep.union(bring))
    }

    /// A schedule's step whose live wallpaper had to come to this Mac first
    /// (`SyncController.bringsHereFirst`) goes on now, if that schedule still
    /// runs there.
    func showArrivedStep(_ id: String, on place: SchedulePlace) {
        let runner = placeScheduler(for: place)
        guard runner.activePlaylistID != nil || runner.activeAutomationID != nil,
              let item = item(id: id), item.isDownloaded else { return }
        switch place {
        case .desktop: setWallpaper(item, mode: defaultMode(for: item), fromSchedule: true)
        case .lockScreen: showScheduledStep(id, on: .desktop)
        case .screenSaver: showScheduledStep(id, on: .screenSaver)
        }
    }

    /// Whatever is on screen right now, on any display, the lock screen or
    /// the screen saver.
    var playingWallpaperIDs: Set<String> {
        var ids = Set<String>()
        if let all = config.allDisplays?.wallpaperID { ids.insert(all) }
        for assignment in config.perDisplay.values { ids.insert(assignment.wallpaperID) }
        ids.formUnion(lockScreen.activeWallpaperIDs)
        // A playlist or automation on the lock screen or the screen saver is
        // held above by its fixed id, which names no wallpaper. What it is
        // showing is on screen as much as anything else here.
        for role in [AppleWallpaperStore.Surface.desktop, .screenSaver] {
            if let shown = lockScreen.rotationWallpaperID(role) { ids.insert(shown) }
        }
        return ids
    }

    /// What Clear is about to do, so the confirmation can say it out loud
    /// instead of describing the rules and leaving the user to do the sums.
    struct ClearPlan {
        var removed: [WallpaperEntry]
        var kept: Int
        /// Of `kept`, the ones staying only because a playlist or an
        /// automation uses them, so the sheet can say why they stay.
        var keptForSchedules: Int = 0
        var personal: Int
        /// Of `personal`, the person's own whose files are in the cloud sync
        /// folder: Clear takes them off this Mac, and they can come back.
        var personalInCloud: Int = 0
        /// The person's own pictures, counted apart from `personal` so the
        /// sheet never calls a picture a video.
        var personalPictures: Int = 0
        var personalPicturesInCloud: Int = 0
        var bytes: Int64
        /// Downloads from the Apple section that nothing is showing. Apple
        /// keeps every one, so each can be downloaded again.
        var apple: [URL] = []
        var appleBytes: Int64 = 0

        var isEmpty: Bool { removed.isEmpty && apple.isEmpty }

        /// What is going, by kind, so the sheet never calls a still picture
        /// or an interactive wallpaper a live wallpaper. Apple's downloads
        /// are its aerials, which are live wallpapers.
        var liveCount: Int {
            removed.filter { !HostedStatics.isStatic($0.id) && !$0.isInteractive }.count + apple.count
        }
        var stillCount: Int { removed.filter { HostedStatics.isStatic($0.id) }.count }
        var interactiveCount: Int { removed.filter(\.isInteractive).count }
    }

    var clearPlan: ClearPlan {
        let keep = protectedWallpaperIDs
        let playing = playingWallpaperIDs
        // What can be downloaded again: everything with an entry on the
        // server, the other colours of a live wallpaper included. Those have
        // a list of their own, so checking the catalog alone called them the
        // person's own videos that cannot be recovered (found 2026-11-28).
        let remote = Set(items.compactMap { $0.remote == nil && !$0.isBuiltInInteractive ? nil : $0.id })
        let removed = manifest.wallpapers.filter { !keep.contains($0.id) }
        let own = removed.filter { !remote.contains($0.id) }
        let ownPictures = own.filter(\.isOwnPicture)
        let ownOthers = own.filter { !$0.isOwnPicture }
        return ClearPlan(
            removed: removed,
            kept: manifest.wallpapers.count - removed.count,
            keptForSchedules: manifest.wallpapers.filter {
                keep.contains($0.id) && !playing.contains($0.id)
            }.count,
            personal: ownOthers.count,
            personalInCloud: ownOthers.filter { SyncController.shared.keepsInCloud($0.id) }.count,
            personalPictures: ownPictures.count,
            personalPicturesInCloud: ownPictures.filter { SyncController.shared.keepsInCloud($0.id) }.count,
            bytes: removed.reduce(0) { $0 + $1.sizeBytes } + PreviewCache.sizeOnDisk()
                + ThumbnailCache.sizeOnDisk(),
            apple: appleClearable,
            appleBytes: appleClearable.reduce(Int64(0)) { $0 + fileSize($1) }
                + ApplePreviews.fullPictures().reduce(Int64(0)) { $0 + fileSize($1) }
        )
    }

    /// Apple downloads nothing is showing: not on a desktop, the lock screen
    /// or the screen saver, whether Muro plays it or macOS does.
    private var appleClearable: [URL] {
        let inUse = protectedWallpaperIDs.union(macOSWallpapers.shownIDs)
        return AppleAerials.downloadedFiles(libraryRoot: root).filter {
            !inUse.contains($0.deletingPathExtension().lastPathComponent)
        }
    }

    private func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?
            .int64Value ?? 0
    }

    func clearDownloadedCache() {
        let plan = clearPlan
        // Clear frees space on this Mac only. With cloud sync on, what it
        // takes away stays in the Library on every Mac.
        SyncController.shared.noteRemovedHere(
            plan.removed.filter { SyncController.syncsInLibrary($0) || SyncOwnFiles.isOwn($0) }.map(\.id)
        )
        // Apple downloads are named after their card, so a name is an id.
        let doomed = plan.removed.map(\.id)
            + plan.apple.map { $0.deletingPathExtension().lastPathComponent }
        Task {
            // The Apple section's downloads and its full-screen pictures.
            // Apple keeps every one of them, and the cards stay.
            for file in plan.apple + ApplePreviews.fullPictures() {
                try? FileManager.default.removeItem(at: file)
            }
            if !plan.apple.isEmpty { finishedAppleAerialChange() }
            // Clear keeps whatever is playing, and the lock-screen wallpaper
            // is in that set. Tearing the lock screen down here contradicted
            // that: the file was spared and the wallpaper disappeared anyway,
            // because clearAll restores Apple's stores and unregisters the
            // extension. So it only runs when there is no selection to lose,
            // where its job is sweeping leftovers rather than undoing a
            // wallpaper the user is still using.
            if lockScreen.activeWallpaperIDs.isEmpty {
                await lockScreen.clearAll()
            }
            // Re-downloadable and never counted in the library size, so it is
            // never mentioned anywhere: 20 MB of streamed previews that only
            // Clear can reach.
            PreviewCache.clear()
            ShareFile.clear()
            // The saved Explore thumbnails, re-downloadable the same way.
            ThumbnailCache.clear()
            if let updated = try? await Task.detached(priority: .utility, operation: {
                [root] in try LibraryWriter.delete(ids: Set(doomed), root: root)
            }).value {
                manifest = updated
            }
            let (pruned, _) = PlaylistStore.pruned(playlists, removing: Set(doomed))
            if pruned != playlists {
                playlists = pruned
                savePlaylists()
            }
            let (prunedAutomations, _) = AutomationStore.pruned(automations, removing: Set(doomed))
            if prunedAutomations != automations {
                automations = prunedAutomations
                saveAutomations()
            }
            recentIDs.removeAll { doomed.contains($0) }
            defaults.set(recentIDs, forKey: "recents")
            if let heroID, doomed.contains(heroID) { self.heroID = nil }
            // After the delete, so files it has just released are seen as
            // unreferenced in the same pass.
            let swept = (try? await Task.detached(priority: .utility, operation: {
                [root] in try LibraryWriter.sweepOrphans(root: root)
            }).value) ?? 0
            clearStatus = Self.clearSummary(plan: plan, swept: swept)
            recomputeSize()
            objectWillChange.send()
        }
    }

    /// Clear says what it is about to do, but the confirmation cannot predict
    /// the swept leftovers: those files are not in the manifest, so nothing
    /// knows their size until they are found. Saying what actually happened is
    /// the only way that part is ever visible.
    private static func clearSummary(plan: ClearPlan, swept: Int64) -> String {
        var parts: [String] = []
        let count = plan.removed.count + plan.apple.count
        if count > 0 {
            parts.append(LN("%@ wallpapers removed", count))
            parts.append(L("about %@ freed", formatSize(plan.bytes + plan.appleBytes + swept)))
        } else if swept > 0 {
            parts.append(L("%@ of leftovers swept", formatSize(swept)))
        }
        return parts.isEmpty ? L("Nothing to clear") : parts.joined(separator: " · ")
    }

    /// Manual per-wallpaper space control: delete the local copy of one
    /// catalog wallpaper (it stays in Explore, re-downloadable anytime).
    /// It only removes the download, so it is the same job as a delete and
    /// goes through the same path rather than keeping a second, thinner one.
    /// That includes the confirmation: this was the last way to destroy a
    /// wallpaper without being asked first.
    func removeDownload(_ item: WallpaperItem) {
        // Apple's go through the same sheet and the same delete as the rest.
        if AppleAerials.isAppleID(item.id) { requestDelete([item], removingDownload: true); return }
        if item.isStatic { requestDelete([item], removingDownload: true); return }
        guard item.remote != nil, item.local != nil else { return }
        requestDelete([item], removingDownload: true)
    }

    // MARK: - Files

    func videoURL(for item: WallpaperItem, mode: String) -> URL? {
        // An interactive wallpaper has a page, not a video (`pageURL`), and
        // a static wallpaper a picture.
        guard let entry = item.local, !entry.isInteractive, !entry.isStatic else { return nil }
        let url = resolveVideoURL(entry: entry, mode: mode, root: root)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The page of an interactive wallpaper, when it is on disk.
    func pageURL(for item: WallpaperItem) -> URL? {
        guard let entry = item.local, entry.isInteractive else { return nil }
        let url = resolveLibraryFile(entry.file, root: root)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func thumbnailPath(for item: WallpaperItem) -> String? {
        // Apple leaves one still per aerial on the Mac, about 40 KB, whether or
        // not the video was ever downloaded. That is what makes a gallery of
        // 162 aerials free to show, so it is checked before anything else.
        if AppleAerials.isAppleID(item.id) {
            if let path = appleAerialThumbnailPath(id: item.id) { return path }
            return nil
        }
        // A downloaded static has its card picture on disk; until then the
        // one on the server is shown, like any wallpaper's.
        if item.isStatic { return staticThumbnailPath(item) }
        if let entry = item.local {
            let path = resolveLibraryFile(entry.thumbnail, root: root).path
            return FileManager.default.fileExists(atPath: path) ? path : nil
        }
        // Not downloaded, but the bundled wallpaper's thumb ships in the app —
        // no reason to fetch it over the network.
        if item.id == BundledWallpaper.id, let url = BundledWallpaper.thumbnailURL {
            return url.path
        }
        return nil
    }
}

// MARK: - Match the Song (6.4)

/// What goes on screen for a song (see `SongMatching`): on the desktop its
/// video on every display, through the engine, and the first frame of it as
/// every desktop picture; on the lock screen and the screen saver, with their
/// switches on, their own video of it, through the same fixed ids a playlist
/// there uses. Each place in its own look; the words of Lyrics and Verse
/// drawn over their video, by the engine on the desktop and by the wallpaper
/// extension on the lock screen and the screen saver. And what comes back
/// when it goes.
///
/// On the desktop nothing of the person's own is touched: the song covers it
/// in the engine alone, so a playlist there goes on underneath and is what
/// shows when the song goes. On the lock screen and the screen saver the
/// song takes the place the way a playlist does, and what was there is
/// remembered under "songBefore." to put back, like `rememberBefore`. A
/// playlist or automation running there is held while the song shows, and
/// picks up where it is when the song goes.
///
/// Whatever the person picks by hand for a place a song is on wins
/// (`songGivesWay`): Match the Song turns off there, and only there.
extension AppStore {
    /// Once, at launch, by the app delegate, after the engine is wired.
    func startSongMatching() {
        let songs = SongMatching.shared
        songs.onChange = { [weak self] in self?.songChanged() }
        songs.onWords = { [weak self] in self?.songWordsChanged() }
        songs.placesPossible = { [weak self] in self?.songPlacesPossible ?? [.desktop] }
        songs.start()
        // A song a Muro that quit or crashed left on the lock screen goes now,
        // unless the music is still playing: the apps get a few seconds to
        // say so first, so the lock screen is not put back and then taken
        // again at once.
        DispatchQueue.main.asyncAfter(deadline: .now() + (songs.isOn ? 8 : 1)) { [weak self] in
            self?.songChanged()
        }
    }

    /// Before Muro quits: the desktop picture goes back to the person's own
    /// live wallpaper's, so the song does not stay behind on the desktop. The
    /// lock screen keeps it until Muro is next opened, like a playlist's last
    /// step (`startSongMatching`).
    func songWillQuit() {
        SongMatching.shared.stop()
        guard songOnScreen != nil else { return }
        songLeaving = true
        reconcileDesktopStills()
    }

    /// The song on screen, if any.
    var songOnScreen: SongMatching.Showing? {
        let songs = SongMatching.shared
        return songs.isOn ? songs.showing : nil
    }

    /// Settings' switch. Turning it on is a choice made by hand, meant to
    /// be seen moving, so it lifts a pause, as starting a playlist does.
    func setSongMatching(_ on: Bool) {
        if on, isPaused {
            config.paused = false
            saveConfig()
        }
        SongMatching.shared.setOn(on)
    }

    /// A place's switch in Settings, lifting a pause the same way.
    func setSongPlace(_ place: SongPlace, on: Bool) {
        if on, isPaused {
            config.paused = false
            saveConfig()
        }
        SongMatching.shared.setPlace(place, on: on)
    }

    /// A look put on a place from the Looks panel, which turns the place on,
    /// lifting a pause the same way.
    func setSongLook(_ look: SongLook, for place: SongPlace) {
        if isPaused {
            config.paused = false
            saveConfig()
        }
        SongMatching.shared.setLook(look, for: place)
    }

    /// Where macOS keeps the screen saver on the lock screen's key (a
    /// `linked` node), they are one place, which shows the lock screen's
    /// look. Read from macOS's file at most every ten seconds.
    var songSaverFollowsLockScreen: Bool {
        if let cached = songLinkedCache, Date().timeIntervalSince(cached.at) < 10 { return cached.value }
        let linked = lockScreen.lockAndSaverAreLinked
        songLinkedCache = (linked, Date())
        return linked
    }

    /// The places this Mac can show a song on.
    var songPlacesPossible: Set<SongPlace> {
        var places: Set<SongPlace> = [.desktop]
        if lockScreenAvailable {
            places.insert(.lockScreen)
            if !songSaverFollowsLockScreen { places.insert(.screenSaver) }
        }
        return places
    }

    /// Makes the screens show what `SongMatching` says.
    func songChanged() {
        let showing = songOnScreen
        showSongVideo?(
            showing?.places[.desktop]?.playing, (showing?.desktopShapes ?? [:]).mapValues(\.playing),
            (showing?.places[.desktop]?.seconds).map(TimeInterval.init)
        )
        reconcileDesktopStills()
        let wanted = showing == nil ? [] : songPlaces
        for place in [SchedulePlace.lockScreen, .screenSaver] where !wanted.contains(place) && songHolds(place) {
            releaseSong(on: place)
        }
        // The lock screen and the screen saver wait for their full loop:
        // they keep the file they are given. Until then they keep what they
        // had.
        if let showing, !wanted.isEmpty { queueSongSteps(showing, on: wanted) }
        songWordsChanged()
        objectWillChange.send()
    }

    /// The places besides the desktop a song goes on: the lock screen and the
    /// screen saver with their switches on, and only the lock screen where
    /// macOS keeps the two on one key.
    private var songPlaces: [SchedulePlace] {
        let wanted = SongMatching.shared.placesWanted
        return [SchedulePlace.lockScreen, .screenSaver].filter { wanted.contains(SongPlace($0)) }
    }

    private func songBeforeKey(_ place: SchedulePlace) -> String { "songBefore." + place.rawValue }
    fileprivate func songSuspendedKey(_ place: SchedulePlace) -> String { "songSuspended." + place.rawValue }

    /// A song holds this place: what was there before it is remembered.
    /// Kept on disk, so a Muro that quits with a song there still knows.
    private func songHolds(_ place: SchedulePlace) -> Bool {
        place != .desktop && defaults.object(forKey: songBeforeKey(place)) != nil
    }

    private func partner(of place: SchedulePlace) -> SchedulePlace {
        place == .lockScreen ? .screenSaver : .lockScreen
    }

    /// A song holds this place, or the one macOS keeps on the same key.
    fileprivate func songCovers(_ place: SchedulePlace) -> Bool {
        guard place != .desktop else { return false }
        if songHolds(place) { return true }
        return songHolds(partner(of: place)) && lockScreen.lockAndSaverAreLinked
    }

    private func queueSongSteps(_ showing: SongMatching.Showing, on places: [SchedulePlace]) {
        let todo: [(SchedulePlace, SongMatching.PlaceVideo)] = places.compactMap { place in
            guard let video = showing.places[SongPlace(place)], video.isMade, songShownOn[place] != video.key
            else { return nil }
            return (place, video)
        }
        guard !todo.isEmpty else { return }
        // Marked at once, so a second call before the step runs adds none.
        for (place, video) in todo { songShownOn[place] = video.key }
        let previous = placeSteps
        placeSteps = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            for (place, video) in todo {
                // A newer song or look, none, or the switch turned off since.
                guard self.songShownOn[place] == video.key,
                      self.songOnScreen?.places[SongPlace(place)]?.key == video.key,
                      self.songPlaces.contains(place)
                else { continue }
                await self.performSongStep(video, track: showing.track, on: place)
            }
        }
    }

    /// One song on the lock screen or the screen saver, as
    /// `performScheduledStep` puts a playlist's step there.
    private func performSongStep(
        _ video: SongMatching.PlaceVideo, track: SongTrack, on place: SchedulePlace
    ) async {
        guard lockScreenAvailable, await lockScreenIsFree(within: 60),
              FileManager.default.fileExists(atPath: video.video.path),
              FileManager.default.fileExists(atPath: video.still.path)
        else {
            if songShownOn[place] == video.key { songShownOn[place] = nil }
            return
        }
        // Asked again after the wait: the song may have gone, or changed,
        // while another lock screen was being set. From here to remembering
        // what was there nothing waits, so a song leaving now finds it
        // remembered and puts it back after this step.
        guard songShownOn[place] == video.key, songOnScreen?.places[SongPlace(place)]?.key == video.key,
              songPlaces.contains(place)
        else { return }
        let role: AppleWallpaperStore.Surface = place == .screenSaver ? .screenSaver : .desktop
        if !songHolds(place) {
            let shown = lockScreen.shownSelections(role).filter { !$0.value.hasPrefix(SongMatching.idPrefix) }
            defaults.set(shown, forKey: songBeforeKey(place))
            // The step a playlist or automation here is on, for when the
            // song goes.
            let runner = placeScheduler(for: place)
            if runner.activePlaylistID != nil || runner.activeAutomationID != nil,
               let step = lockScreen.rotationWallpaperID(role), !step.hasPrefix(SongMatching.idPrefix) {
                defaults.set(step, forKey: songSuspendedKey(place))
            }
        }
        if role == .desktop { await keepDesktopPictures(under: .all) }
        defer { if role == .desktop { lockScreensArrived() } }
        do {
            let outcome = try await lockScreen.showInRotation(
                entry: video.entry(for: track),
                videoURL: video.video,
                thumbnailURL: video.still,
                role: role,
                connectedDisplays: knownDisplayIDs
            )
            if outcome == .needsSystemSettings { lockScreenNeedsSystemSettings = true }
            songStagedOn[place] = video.key
            songWordsChanged()
            objectWillChange.send()
        } catch {
            if songShownOn[place] == video.key { songShownOn[place] = nil }
            applyError = error.localizedDescription
            // The next song would fail the same way: the place turns off,
            // with the one macOS keeps on its key, and what was there comes
            // back.
            var off = [SongPlace(place)]
            if lockScreen.lockAndSaverAreLinked { off.append(SongPlace(partner(of: place))) }
            SongMatching.shared.turnOff(off)
        }
    }

    /// The song leaves this place. A playlist or automation held under it
    /// carries on from where it is; otherwise what was there before comes
    /// back.
    private func releaseSong(on place: SchedulePlace) {
        songShownOn[place] = nil
        songStagedOn[place] = nil
        var resumed = false
        for other in [place, partner(of: place)] {
            // The other place only where macOS keeps both on one key.
            if other != place, !lockScreen.lockAndSaverAreLinked { continue }
            let runner = placeScheduler(for: other)
            let step = defaults.string(forKey: songSuspendedKey(other))
            defaults.removeObject(forKey: songSuspendedKey(other))
            guard runner.activePlaylistID != nil || runner.activeAutomationID != nil else { continue }
            if !resumed { defaults.removeObject(forKey: songBeforeKey(place)) }
            resumed = true
            if let step { runner.apply?(step) } else { runner.showCurrentAgain() }
        }
        if !resumed { restoreBefore(place, key: songBeforeKey(place)) }
    }

    /// Forgets that a song holds this place, without putting anything back:
    /// a pick made by hand is going there instead. The other place goes with
    /// it only where macOS keeps both on one key, so the pick covers it too.
    /// Otherwise it keeps its memory, and the song leaving it puts back what
    /// was there.
    private func forgetSong(on place: SchedulePlace) {
        var places = [place]
        if lockScreen.lockAndSaverAreLinked { places.append(partner(of: place)) }
        for other in places {
            songShownOn[other] = nil
            songStagedOn[other] = nil
            defaults.removeObject(forKey: songBeforeKey(other))
            defaults.removeObject(forKey: songSuspendedKey(other))
        }
    }

    /// A live wallpaper, a playlist or an automation chosen by hand for a
    /// place a song is on wins, as in Wallper: Match the Song turns off
    /// there, and only there. A place the pick covers is not put back, since
    /// the pick goes there.
    private func songGivesWay(to covered: [SchedulePlace]) {
        let songs = SongMatching.shared
        guard songOnScreen != nil else { return }
        let lockPlaces = covered.filter { songCovers($0) }
        for place in lockPlaces { forgetSong(on: place) }
        var off: [SongPlace] = []
        if covered.contains(.desktop), songs.isOn(.desktop) { off.append(.desktop) }
        for place in lockPlaces {
            off.append(SongPlace(place))
            if lockScreen.lockAndSaverAreLinked { off.append(SongPlace(partner(of: place))) }
        }
        if !off.isEmpty { songs.turnOff(off) }
    }

    /// A playlist or an automation started by hand where a song is: the song
    /// gives way, and what it would have put back is what the schedule puts
    /// back when it stops. True when that was handed over, so the schedule
    /// does not remember the song instead.
    private func songHandsOver(_ place: SchedulePlace) -> Bool {
        guard songOnScreen != nil else { return false }
        guard place != .desktop else {
            songGivesWay(to: [.desktop])
            return false
        }
        guard songCovers(place) else { return false }
        let runner = placeScheduler(for: place)
        let running = runner.activePlaylistID != nil || runner.activeAutomationID != nil
        if !running, songHolds(place), let before = defaults.dictionary(forKey: songBeforeKey(place)) {
            defaults.set(before, forKey: beforeKey(place))
        }
        songGivesWay(to: [place])
        return true
    }

    /// A playlist or automation stopped. What it showed before comes back,
    /// unless a song is on the place: then the song stays, and what the
    /// schedule would have put back comes back when the song goes.
    private func scheduleStopped(on place: SchedulePlace) {
        guard songCovers(place) else {
            restoreBefore(place)
            return
        }
        if songHolds(place), let before = defaults.dictionary(forKey: beforeKey(place)) {
            defaults.set(before, forKey: songBeforeKey(place))
        }
        forgetBefore([place])
        defaults.removeObject(forKey: songSuspendedKey(place))
    }

    // MARK: The words

    /// The words of Lyrics and Verse, where a place shows one: on the desktop
    /// through the engine, on the lock screen and the screen saver through
    /// the wallpaper extension (`SongLyricsShare`). Words that are not of the
    /// song in the video are never shown over it.
    func songWordsChanged() {
        let songs = SongMatching.shared
        let showing = songOnScreen
        var desktop: SongLyricsOverlay?
        if let showing, let video = showing.places[.desktop] {
            desktop = songOverlay(video, track: showing.track, songs: songs)
            // Screens of another shape play a video made for it, with the
            // words placed for it.
            for (shape, other) in showing.desktopShapes {
                desktop?.shapes[shape] = SongLyricsLayout.of(other.look, aspect: other.size.aspect, variant: other.variant)
            }
        }
        showSongWords?(desktop)
        writeSongShare(showing, songs: songs)
    }

    private func songOverlay(
        _ video: SongMatching.PlaceVideo, track: SongTrack, songs: SongMatching
    ) -> SongLyricsOverlay? {
        guard video.look.showsWords,
              let layout = SongLyricsLayout.of(video.look, aspect: video.size.aspect, variant: video.variant)
        else { return nil }
        let identity = track.cacheIdentity
        let words = songs.wordsTrack == identity ? (songs.words ?? .finding) : .finding
        return SongLyricsOverlay(
            words: words, layout: layout, clock: songs.clockTrack == identity ? songs.clock : nil,
            finding: L("Finding the words…"), missing: L("No words found for this song")
        )
    }

    private func writeSongShare(_ showing: SongMatching.Showing?, songs: SongMatching) {
        guard lockScreenAvailable else { return }
        var entries: [SongLyricsShare.Entry] = []
        if let showing {
            for place in songPlaces {
                guard let video = showing.places[SongPlace(place)], songStagedOn[place] == video.key,
                      let overlay = songOverlay(video, track: showing.track, songs: songs),
                      let staged = LockScreenService.stagedRotationVideo(role: place == .screenSaver ? .screenSaver : .desktop)
                else { continue }
                entries.append(SongLyricsShare.Entry(
                    track: showing.track.cacheIdentity, video: staged, layout: overlay.layout, words: overlay.words
                ))
            }
        }
        let share = SongLyricsShare(
            track: songs.clockTrack, clock: songs.clock, entries: entries,
            finding: L("Finding the words…"), missing: L("No words found for this song")
        )
        // Nothing to say, and nothing said since: no file, no wake-up. The
        // first one is always written, over any a Muro before this left.
        if entries.isEmpty, let last = lastSongShare, last.entries.isEmpty { return }
        guard share != lastSongShare else { return }
        lastSongShare = share
        LockScreenService.writeSongShare(share)
    }
}

extension SongPlace {
    init(_ place: SchedulePlace) {
        switch place {
        case .desktop: self = .desktop
        case .lockScreen: self = .lockScreen
        case .screenSaver: self = .screenSaver
        }
    }
}

/// One yes or no shared between two pieces of work on the main actor.
@MainActor
private final class Flag {
    var raised = false
}

/// Readable reason for a failed import. The engine's own descriptions carry a
/// whole `NSError` dump inside them, which is right for a terminal and wrong
/// for an alert, so each case gets a plain sentence instead.
func importFailureReason(_ error: Error) -> String {
    if let transcode = error as? TranscodeError {
        switch transcode {
        case .noVideoTrack:
            return L("It has no video track.")
        case .readerFailed:
            return L("It could not be read. The file may be damaged, or in a format macOS cannot open.")
        case .writerFailed:
            return L("It could not be converted to HEVC.")
        }
    }
    if error is ThumbnailError { return L("A picture could not be taken from it.") }
    return error.localizedDescription
}

/// Bytes on disk across several folders, each file counted once even when it
/// is hard linked from more than one of them. Links to other files are not
/// followed; a folder kept elsewhere is passed in on its own.
func uniqueFileBytes(_ folders: [URL]) -> Int64 {
    var seen = Set<String>()
    var total: Int64 = 0
    for folder in folders {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        else { continue }
        for case let url as URL in files {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  seen.insert("\(info.st_dev):\(info.st_ino)").inserted
            else { continue }
            total += Int64(info.st_size)
        }
    }
    return total
}

// MARK: - Download worker (off the main actor)

/// Runs one master download and reports how far along it is.
///
/// Two things about `URLSession` shape this class. Iterating
/// `URLSession.bytes` yields one `UInt8` at a time, which turned a 60 MB
/// master into 60 million async iterations and held the transfer far below
/// what the connection could do, so the byte counts have to come from a
/// delegate. And a delegate handed to `download(from:delegate:)` is never
/// asked for them: `URLSession.shared` ignores per-task delegates entirely,
/// and even a session of our own only routes `didWriteData` to the delegate
/// it was **created** with. That is why the ring on the card sat at zero for
/// a whole download and then vanished. So this owns its session, is the
/// session's delegate, and bridges the classic callbacks back to `async`.
private final class MasterDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: (Double) -> Void

    /// Guards `continuation`, `settled` and `failure`, which the delegate
    /// queue and the awaiting task both touch.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var settled = false
    private var failure: Error?

    /// What an earlier try left, to carry on from.
    private let part: PartialDownload?
    /// What this one leaves when it is cut, set before `run` throws.
    private(set) var left: PartialDownload?

    /// Progress is published to the main actor, and a 60 MB file produces
    /// roughly a thousand callbacks. Publishing every one would redraw the
    /// grid a hundred times a second for a bar a hundred pixels wide, so a
    /// step of 1% is the most anyone can see anyway.
    private var lastReported = -1.0

    init(destination: URL, part: PartialDownload?, onProgress: @escaping (Double) -> Void) {
        self.destination = destination
        self.part = part
        self.onProgress = onProgress
    }

    /// Downloads `url` and leaves the file at `destination`.
    func run(url: URL) async throws {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        // The session holds its delegate strongly until it is invalidated,
        // so without this every download leaks a session and a delegate.
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            let task = part.map { session.downloadTask(withResumeData: $0.resumeData) }
                ?? session.downloadTask(with: url)
            task.resume()
        }
    }

    private func settle(_ result: Result<Void, Error>) {
        lock.lock()
        guard !settled, let waiting = continuation else { lock.unlock(); return }
        settled = true
        continuation = nil
        lock.unlock()
        waiting.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        // Capped below 1 so the bar never reads finished while the file is
        // still being moved into place and the thumbnail fetched.
        let value = min(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0.99)
        guard value - lastReported >= 0.01 || lastReported < 0 else { return }
        lastReported = value
        onProgress(value)
    }

    /// The temporary file is deleted the moment this returns, so the move has
    /// to happen here rather than after the download is awaited.
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let manager = FileManager.default
        // Without this an error page would be written straight into Masters
        // as a .mov and only fail later, when something tried to play it.
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            failure = URLError(.badServerResponse)
            return
        }
        let size = (try? manager.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value
        if let http = downloadTask.response as? HTTPURLResponse,
           !DownloadResume.fits(http, size: size, after: part) {
            failure = URLError(.badServerResponse)
            return
        }
        do {
            try? manager.removeItem(at: destination)
            try manager.moveItem(at: location, to: destination)
        } catch {
            failure = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            left = (error as? URLError)?.downloadTaskResumeData.map {
                PartialDownload(
                    resumeData: $0, version: DownloadResume.version(after: task.response, continuing: part))
            }
            settle(.failure(error))
        } else if let failure {
            settle(.failure(failure))
        } else {
            settle(.success(()))
        }
    }
}

/// What downloads that were cut have left, by address, until Muro quits.
private let cutDownloads = OSAllocatedUnfairLock<[URL: PartialDownload]>(initialState: [:])

/// Puts the master at `destination`: a copy for the bundled wallpaper's
/// `file://` URL, a real download with progress for anything else.
/// Internal rather than private so Apple's aerials download the same way
/// Muro's own wallpapers do, with the same progress reporting and the same
/// handling of a half-written file.
///
/// A download that is cut carries on from where it stopped: by itself a few
/// times, for a connection that comes straight back, and after that when the
/// person asks for the same file again.
func fetchMaster(
    from source: URL,
    to destination: URL,
    progress: @escaping (Double) -> Void
) async throws {
    let manager = FileManager.default
    try? manager.removeItem(at: destination)

    // The bundled 4K wallpaper is already inside the app, so its "download"
    // is a local copy and finishes immediately.
    if source.isFileURL {
        try manager.copyItem(at: source, to: destination)
        progress(0.99)
        return
    }

    var retries = 0
    while true {
        let part = cutDownloads.withLock { $0.removeValue(forKey: source) }
        let download = MasterDownload(destination: destination, part: part, onProgress: progress)
        do {
            return try await download.run(url: source)
        } catch {
            cutDownloads.withLock { $0[source] = download.left }
            guard let pause = DownloadResume.pause(
                afterRetries: retries, error: error, resumed: part != nil, left: download.left)
            else { throw error }
            retries += 1
            try await Task.sleep(for: pause)
        }
    }
}

/// Small reader that also works for the bundled wallpaper's `file://` URLs.
private func loadData(from url: URL) async throws -> Data {
    if url.isFileURL { return try Data(contentsOf: url) }
    let (data, response) = try await URLSession.shared.data(from: url)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        throw URLError(.badServerResponse)
    }
    return data
}

func downloadRemoteWallpaper(
    _ remote: CatalogEntry,
    root: URL,
    progress: @escaping (Double) -> Void
) async throws {
    let masters = root.appendingPathComponent("Masters", isDirectory: true)
    let thumbs = root.appendingPathComponent("Thumbnails", isDirectory: true)
    for dir in [masters, thumbs] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    let destination = masters.appendingPathComponent("\(remote.id).mov")
    let thumbDestination = thumbs.appendingPathComponent("\(remote.id).jpg")

    do {
        try await fetchMaster(from: remote.video, to: destination, progress: progress)
    } catch {
        try? FileManager.default.removeItem(at: destination)
        throw error
    }

    // Thumbnail: prefer the hosted JPEG, fall back to extracting a frame.
    if let data = try? await loadData(from: remote.thumbnail) {
        try? data.write(to: thumbDestination, options: .atomic)
    }
    if !FileManager.default.fileExists(atPath: thumbDestination.path) {
        try? generateThumbnail(video: destination, destination: thumbDestination)
    }

    let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? remote.sizeBytes

    let entry = WallpaperEntry(
        id: remote.id,
        title: remote.title,
        category: remote.category,
        file: "Masters/\(remote.id).mov",
        thumbnail: "Thumbnails/\(remote.id).jpg",
        width: remote.width,
        height: remote.height,
        fps: remote.fps,
        duration: remote.duration,
        sizeBytes: sizeBytes,
        sharedBy: remote.sharedByName
    )
    try LibraryWriter.update(root: root) { manifest in
        // Re-downloading something already listed replaces its entry rather
        // than adding a second one with the same id.
        manifest.wallpapers.removeAll { $0.id == entry.id }
        manifest.wallpapers.append(entry)
    }
    progress(1)
}

// MARK: - Day and night (DayNightOptions.swift)

private let dayNightLog = Logger(subsystem: "com.mrrockysl.muro", category: "daynight")

extension AppStore {
    /// Puts up the day one or the night one of every day and night live
    /// wallpaper showing, whichever this hour asks for, on the desktop, the
    /// lock screen and the screen saver, each exactly where it is. Called
    /// when the day or the night starts, after sleep, when the clock or the
    /// time zone changes, when the hours change in Settings, after a pair is
    /// downloaded and at launch, and when the Mac goes from Light to Dark or
    /// back while that is what decides. Changes nothing when nothing is due.
    ///
    /// A playlist or an automation showing one switches too, at the time,
    /// not at its next step; that step then plays the one for the hour
    /// (`showScheduledStep`, `setWallpaper`).
    func evaluateDayNight() {
        let part = dayNightPartNow
        func due(_ id: String) -> Bool { HostedDayNight.parse(id).map { $0.part != part } ?? false }
        // The desktop: every day and night id there that is the wrong one.
        var showing = Set<String>()
        if let id = config.allDisplays?.wallpaperID { showing.insert(id) }
        showing.formUnion(config.perDisplay.values.map(\.wallpaperID))
        for from in showing where due(from) {
            guard let to = dayNightReady(from, part: part) else { continue }
            Task {
                await swapDayNightOnDesktop(from: from, to: to)
                checkDayNight(isStill: part)
            }
        }
        guard lockScreenAvailable else { return }
        // The lock screen and the screen saver. One staged video serves every
        // display and both places holding the same id, so each id once.
        var swapped = Set<String>()
        for role in [AppleWallpaperStore.Surface.desktop, .screenSaver] {
            for held in lockScreen.dayNightHeld(role) where due(held.shown) && !swapped.contains(held.storeID) {
                swapped.insert(held.storeID)
                guard let to = dayNightReady(held.shown, part: part) else { continue }
                let storeID = held.storeID
                let previous = placeSteps
                placeSteps = Task { [weak self] in
                    await previous?.value
                    await self?.showOtherHalf(to, behind: storeID)
                    self?.checkDayNight(isStill: part)
                }
            }
            // Played by a playlist or an automation: the other one is its
            // step now, the same quiet swap a step makes.
            if let shown = lockScreen.rotationWallpaperID(role), due(shown),
               let to = dayNightReady(shown, part: part) {
                let previous = placeSteps
                placeSteps = Task { [weak self] in
                    await previous?.value
                    // A wake right at the change asks twice: once is enough.
                    guard let self, self.lockScreen.rotationWallpaperID(role) == shown,
                          let item = self.item(id: to), let entry = item.local
                    else { return }
                    await self.performScheduledStep(entry: entry, mode: self.defaultMode(for: item), on: role)
                    self.checkDayNight(isStill: part)
                }
            }
        }
    }

    /// Asked again once one is up. The lock screen can keep a change waiting
    /// for a minute, and the Mac can go from Light to Dark and back in less.
    private func checkDayNight(isStill part: HostedDayNight.Part) {
        if dayNightPartNow != part { evaluateDayNight() }
    }

    /// The other one of `id`'s pair for `part`, when it is downloaded and
    /// its video is here. When it is not, it is downloaded, and the swap
    /// happens after (`downloadDayNight` asks again).
    private func dayNightReady(_ id: String, part: HostedDayNight.Part) -> String? {
        guard let pair = HostedDayNight.parse(id)?.pair else { return nil }
        let to = HostedDayNight.id(pair: pair, part: part)
        guard let item = item(id: to) else { return nil }
        guard item.local != nil else {
            downloadDayNight(item, quietly: true)
            return nil
        }
        return missingVideo(item) == nil ? to : nil
    }

    /// The desktop: every display showing `from` shows `to`, in the same
    /// quality, and every other display stays exactly as it is. A paused
    /// desktop stays paused.
    private func swapDayNightOnDesktop(from: String, to: String) async {
        guard let item = item(id: to), var entry = item.local else { return }
        let held = ([config.allDisplays].compactMap { $0 } + Array(config.perDisplay.values))
            .filter { $0.wallpaperID == from }
        guard !held.isEmpty else { return }
        var efficient = entry.efficientFile != nil
        if entry.fps > 40, held.contains(where: { $0.mode == "efficient" }), entry.efficientFile == nil {
            efficient = await ensureEfficientVariant(entry)
            guard let refreshed = manifest.wallpapers.first(where: { $0.id == to }) else { return }
            entry = refreshed
        }
        func mode(_ old: String) -> String {
            guard entry.fps > 40 else { return "smooth" }
            return old == "efficient" && !efficient ? "smooth" : old
        }
        // Read again: the desktop may have changed while the copy was made.
        var changed = false
        if let all = config.allDisplays, all.wallpaperID == from {
            config.allDisplays = EngineConfig.Assignment(wallpaperID: to, mode: mode(all.mode))
            changed = true
        }
        for (uuid, assignment) in config.perDisplay where assignment.wallpaperID == from {
            config.perDisplay[uuid] = EngineConfig.Assignment(wallpaperID: to, mode: mode(assignment.mode))
            changed = true
        }
        guard changed else { return }
        saveConfig()
        objectWillChange.send()
    }

    /// The lock screen or the screen saver: `id`, the other one of a pair,
    /// goes behind `storeID`, the id they already read, in the quality a
    /// playlist step plays it (`LockScreenService.showOtherHalf`). Nothing
    /// is said when it fails: the next change, wake or launch tries again.
    private func showOtherHalf(_ id: String, behind storeID: String) async {
        guard lockScreenAvailable, let item = item(id: id), var entry = item.local,
              missingVideo(item) == nil
        else { return }
        guard await lockScreenIsFree(within: 60) else { return }
        // Still held, and not already this one: a wake right at the change
        // asks twice, and the place may have been changed meanwhile.
        guard let behind = lockScreen.dayNightBehind(storeID), behind != id else { return }
        var mode = entry.fps > 40 ? defaultMode(for: item) : "smooth"
        if mode == "efficient", entry.efficientFile == nil {
            let made = await ensureEfficientVariant(entry)
            guard let refreshed = manifest.wallpapers.first(where: { $0.id == entry.id }) else { return }
            entry = refreshed
            if !made { mode = "smooth" }
        }
        let videoURL = resolveVideoURL(entry: entry, mode: mode, root: root)
        let thumbnailURL = resolveLibraryFile(entry.thumbnail, root: root)
        guard FileManager.default.fileExists(atPath: videoURL.path),
              FileManager.default.fileExists(atPath: thumbnailURL.path)
        else { return }
        do {
            try await lockScreen.showOtherHalf(
                storeID: storeID, entry: entry, videoURL: videoURL, thumbnailURL: thumbnailURL
            )
            objectWillChange.send()
        } catch {
            dayNightLog.error("switch on the lock screen failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
