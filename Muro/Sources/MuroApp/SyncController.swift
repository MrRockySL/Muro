import AppKit
import Combine
import MuroKit
import os
import Network

/// Cloud sync in the app: the Settings switch, the folder and the rounds.
///
/// Off by default. Nothing here touches any folder until the person turns
/// sync on, so macOS asks about a cloud folder only then, never when Muro is
/// installed (owner, 2026-11-24). The rules are `SyncEngine`'s; this reads
/// what the Mac has, runs a round, applies the result through the same store
/// functions the interface uses, and writes this Mac's file.
///
/// A round runs a few seconds after something that syncs changes here, when
/// the folder changes, when Muro comes to the front, and every two minutes.
/// Each is a handful of small files, so playback never notices.
@MainActor
final class SyncController: ObservableObject {
    static let shared = SyncController()

    enum Status: Equatable {
        case off
        case starting
        case synced(Date)
        case syncing(done: Int, total: Int, fraction: Double?)
        /// The cloud app has not brought the files down yet.
        case waiting(String)
        /// The folder is not there: the cloud app is quit, signed out or gone.
        case missing(String?)
        case newerMuro
        /// This Mac has no room for the person's own live wallpapers: the
        /// bytes they need.
        case noSpace(Int64)
        /// The cloud cannot take this Mac's files: the person's storage there
        /// is full. The cloud's name.
        case cloudFull(String)
        /// The cloud cannot upload: it says it cannot reach its servers, which
        /// is also what a full iCloud says. The cloud's name.
        case cloudStuck(String)
        /// The cloud app could not upload this Mac's files: its name and why.
        case notUploading(String, String)
        /// This Mac has no internet, so nothing can go either way.
        case offline
        /// The cloud has not uploaded this Mac's changes for a long while and
        /// gives no reason, which is what a paused cloud looks like from here.
        case cloudSlow(String)
        case failed(String)
    }

    /// The cards Settings shows on the way to turning sync on.
    enum Sheet: Identifiable, Equatable {
        /// What sync is, before the folder is picked.
        case turnOn
        /// The folder already has Muro Sync from another Mac.
        case join(JoinInfo)

        var id: String {
            switch self {
            case .turnOn: return "turn-on"
            case .join(let info): return "join-" + info.folder.path
            }
        }
    }

    struct JoinInfo: Equatable {
        let folder: URL
        let macNames: [String]
        let lastWritten: Date?
        let downloads: Int
        /// Of `downloads`, the ones that are not live wallpapers, so the
        /// card can name what it is really counting.
        var stills: Int = 0
        var interactive: Int = 0
        let bytes: Int64
    }

    @Published private(set) var isOn: Bool
    @Published private(set) var status: Status = .off
    @Published private(set) var folderLabel = ""
    @Published private(set) var otherMacs: [String] = []
    @Published var sheet: Sheet?
    /// Something to tell the person, such as a folder that cannot be used.
    @Published var message: String?

    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "com.mrrockysl.muro", category: "sync")
    private var folder: URL?
    /// The Muro Sync folder while sync is on, for the Download Folder, which
    /// may not move into it.
    var folderURL: URL? { isOn ? folder : nil }
    private var state: SyncState?
    private var timer: Timer?
    private var pumpTimer: Timer?
    private var watcher: DispatchSourceFileSystemObject?
    private var pendingRound: DispatchWorkItem?
    private var running = false
    private var runAgain = false
    /// True while a round applies what came from other Macs, so those
    /// changes are not taken for the person's own.
    private(set) var applying = false
    private var accessing: URL?
    private var downloadQueue: [String] = []
    private var downloadAttempts: [String: Int] = [:]
    private var downloadsDone = 0
    /// A wallpaper's own Pause After, from another Mac, for a live wallpaper
    /// this Mac is bringing in. It goes on the moment it arrives, before the
    /// next round, or that round would find it without one and send that on.
    private var pendingPauseAfter: [String: Int] = [:]

    /// Whether this Mac downloads every live wallpaper in the Library, or
    /// only the ones it plays (his picture of five Macs: each keeps only what
    /// it plays). Per Mac, never synced.
    enum LibraryMode: String {
        case all, played
    }
    @Published private(set) var libraryMode: LibraryMode
    /// The live wallpapers in the Library that are not on this Mac, newest
    /// first, for the Library's "On your other Macs" part.
    @Published private(set) var otherMacsLibrary: [OtherMacsEntry] = []
    /// What a schedule wanted to show on a place while its live wallpaper was
    /// still on its way here. It goes on the moment it arrives.
    private var waitingSteps: [SchedulePlace: String] = [:]
    private var usageTimer: Timer?
    /// The ones this Mac has played since they came. Only these are taken off
    /// once they stop playing: one downloaded by hand stays until it is used.
    private var usedHere: Set<String> = []
    /// When each one this Mac has stopped playing stopped, so a copy is not
    /// taken off the moment something else goes up. In memory only: after a
    /// restart they simply wait again.
    private var stoppedPlaying: [String: Date] = [:]

    // The person's own live wallpapers: their files go through the folder.
    /// The ones whose files are in the folder, as their records list them.
    /// Only these are in the Library list another Mac reads, so a Mac never
    /// hears of one before its files are whole.
    private var ownSent: [String: OwnWallpaper] = [:]
    private var sending: String?
    private var sendFraction: Double?
    private var sendAttempts: [String: Int] = [:]
    /// Own live wallpapers of other Macs to copy here, one at a time.
    private var ownQueue: [(id: String, own: OwnWallpaper, pauseAfter: Int?)] = []
    /// Kept by `keepIfDeletedOnTheWay` since the last round finished.
    private var lateKept: Set<String> = []
    private var receiving: String?
    private var receiveFraction: Double?
    private var receiveAttempts: [String: Int] = [:]
    /// When a transfer that has used up its three tries may try again.
    ///
    /// Nothing cleared those tries. A cloud app restarting, or a folder that
    /// went away for a minute, was enough to strand one of the person's own
    /// live wallpapers for good: it never went up, or never came down, until
    /// sync was turned off and on, and nothing anywhere said so.
    private var retryAfter: [String: Date] = [:]
    private static let retryCoolOff: TimeInterval = 600
    /// The cloud app has not brought some files down yet.
    private var waitingForCloud = false
    private var spaceNeeded: Int64?
    /// The cloud app could not upload this Mac's file or its own live
    /// wallpapers, as the last round found.
    private var uploadProblem: SyncFolder.UploadProblem?
    /// When that problem was first seen. A cloud that is only slow for a
    /// moment is given time to sort itself out before Muro says a word.
    ///
    /// Kept in the app's settings, not only in memory. It used to start again
    /// at every launch, so quitting Muro and opening it hid the warning for
    /// another ten minutes and a tester took that for a fix (2026-11-30).
    private var uploadProblemSince: Date? {
        get { defaults.object(forKey: Key.uploadProblemSince) as? Date }
        set {
            // Every round sets it, and a write to the preferences wakes every
            // part of Muro that listens to them: only a real change is written.
            guard newValue != uploadProblemSince else { return }
            if let newValue { defaults.set(newValue, forKey: Key.uploadProblemSince) }
            else { defaults.removeObject(forKey: Key.uploadProblemSince) }
        }
    }
    /// The cloud still has something of this Mac's to upload and says nothing
    /// about why, as the last round found.
    private var cloudNotUploading = false
    /// Whether this Mac has a network at all. A Mac with the wifi off can
    /// sync nothing, and saying "Synced just now" there is a lie (a tester
    /// turned the wifi off and Muro said exactly that, 2026-12-01).
    private var online = true
    private var network: NWPathMonitor?
    /// Settings from other Macs this Muro could not use, such as a choice a
    /// newer Muro added, with this Mac's value at the time. While this Mac's
    /// value stays the same, sync reports the other Macs' value as its own,
    /// so an older Muro never sends its own value back over a newer one.
    private var unapplied: [String: (remote: SyncValue, local: SyncValue)] = [:]
    private var observers: [AnyCancellable] = []
    private var watchedDefaults = ""
    private lazy var macID = SyncIdentity.macID()

    private enum Key {
        static let on = "syncOn"
        static let bookmark = "syncFolderBookmark"
        static let path = "syncFolderPath"
        static let notHere = "syncNotHereIDs"
        static let libraryMode = "syncLibraryMode"
        static let usedHere = "syncUsedHereIDs"
        static let uploadProblemSince = "syncUploadProblemSince"
    }

    private init() {
        isOn = UserDefaults.standard.bool(forKey: Key.on)
        libraryMode = LibraryMode(rawValue: UserDefaults.standard.string(forKey: Key.libraryMode) ?? "") ?? .all
        usedHere = Set(UserDefaults.standard.stringArray(forKey: Key.usedHere) ?? [])
    }

    private var store: AppStore { AppStore.shared }
    private var syncDirectory: URL { store.root.appendingPathComponent("Sync", isDirectory: true) }
    private var stateURL: URL { syncDirectory.appendingPathComponent("state.json") }
    private var ownURL: URL { syncDirectory.appendingPathComponent("own.json") }
    private var backupsURL: URL { syncDirectory.appendingPathComponent("Backups", isDirectory: true) }

    // MARK: - Starting

    /// Called once the store is ready. While sync is off this only listens,
    /// and touches no folder at all.
    func start() {
        listenForLocalChanges()
        guard isOn else { status = .off; return }
        guard let url = resolveFolder() else {
            status = .missing(nil)
            scheduleTimer()
            return
        }
        folder = url
        folderLabel = Self.label(for: url)
        state = loadState()
        ownSent = loadOwn()
        status = .starting
        beginWatching()
        scheduleRound(after: 4)
    }

    // MARK: - Turning on and off

    /// The switch, turned on: the card that says what sync is comes first.
    func requestTurnOn() {
        sheet = .turnOn
    }

    /// Choose Folder on that card, and Change in Settings.
    func chooseFolder() {
        sheet = nil
        // The card closes first: one sheet at a time on the Settings window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.showFolderPanel()
        }
    }

    private func showFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("Sync Here")
        panel.message = L("Pick a folder in any cloud you use, like iCloud Drive, Google Drive, OneDrive or Dropbox. Muro makes a folder called %@ in it.", SyncFolder.folderName)
        let iCloud = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        panel.directoryURL = folder?.deletingLastPathComponent() ?? iCloud
        NSApp.activate(ignoringOtherApps: true)
        let chosen: (URL) -> Void = { url in
            Task { @MainActor in await SyncController.shared.picked(url) }
        }
        if let settings = window(titled: MuroWindow.settings), settings.isVisible {
            panel.beginSheetModal(for: settings) { response in
                guard response == .OK, let url = panel.url else { return }
                chosen(url)
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            chosen(url)
        }
    }

    /// A folder was picked: make Muro Sync in it, and see whether other Macs
    /// already sync there.
    private func picked(_ url: URL) async {
        let library = store.root
        let outcome: Result<(URL, [SyncMacFile]), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let folder = try SyncFolder.prepare(picked: url, library: library)
                return .success((folder, SyncFolder.readMacFiles(folder).files))
            } catch {
                return .failure(error)
            }
        }.value
        switch outcome {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let (found, files)):
            if files.isEmpty {
                turnOn(found)
            } else {
                sheet = .join(joinInfo(found, files))
            }
        }
    }

    /// Combine and Sync on the join card, with its choice of what comes here.
    /// Joining takes nothing off this Mac: it only decides what comes in.
    /// Nil, when the card had no choice to show, keeps the one this Mac has.
    func confirmJoin(onlyWhenPlayed: Bool?) {
        guard case .join(let info) = sheet else { return }
        sheet = nil
        if let onlyWhenPlayed { libraryMode = onlyWhenPlayed ? .played : .all }
        defaults.set(libraryMode.rawValue, forKey: Key.libraryMode)
        turnOn(info.folder)
    }

    private func turnOn(_ url: URL) {
        saveBookmark(url)
        defaults.set(true, forKey: Key.on)
        isOn = true
        watchedDefaults = defaultsSignature()
        folder = url
        folderLabel = Self.label(for: url)
        // Joining: everything here counts as new and nothing as deleted.
        state = nil
        try? FileManager.default.removeItem(at: stateURL)
        // The folder may not be the one these went to before: they go again.
        ownSent = [:]
        try? FileManager.default.removeItem(at: ownURL)
        resetTransfers()
        downloadsDone = 0
        status = .starting
        beginWatching()
        scheduleRound(after: 0.2)
    }

    /// Stop Syncing in the alert. This Mac keeps everything it has, and the
    /// folder stays for the other Macs.
    func turnOff() {
        isOn = false
        defaults.set(false, forKey: Key.on)
        for key in [Key.bookmark, Key.path, Key.notHere, Key.libraryMode, Key.usedHere,
                    Key.uploadProblemSince] {
            defaults.removeObject(forKey: key)
        }
        libraryMode = .all
        usedHere = []
        stoppedPlaying = [:]
        usageTimer?.invalidate()
        usageTimer = nil
        otherMacsLibrary = []
        stopWatching()
        timer?.invalidate()
        timer = nil
        pumpTimer?.invalidate()
        pumpTimer = nil
        pendingRound?.cancel()
        downloadQueue = []
        downloadAttempts = [:]
        unapplied = [:]
        state = nil
        try? FileManager.default.removeItem(at: stateURL)
        ownSent = [:]
        try? FileManager.default.removeItem(at: ownURL)
        resetTransfers()
        accessing?.stopAccessingSecurityScopedResource()
        accessing = nil
        folder = nil
        folderLabel = ""
        otherMacs = []
        status = .off
    }

    // MARK: - What the person does

    /// Something that syncs changed on this Mac.
    func localChanged() {
        guard isOn, !applying else { return }
        scheduleRound(after: 3)
    }

    /// The person deleted something that syncs. Only a delete written down
    /// here is ever sent to other Macs.
    func noteDeleted(_ kind: SyncKind, _ ids: [String]) {
        guard isOn, !applying, state != nil, !ids.isEmpty else { return }
        let now = Date()
        for id in ids { state?.deletions[SyncKey.make(kind, id)] = now }
        saveState()
        scheduleRound(after: 3)
    }

    /// Live wallpapers taken off this Mac only, by Remove Download or Clear.
    /// They stay in the Library on every Mac, and this Mac does not download
    /// them again by itself.
    func noteRemovedHere(_ ids: [String]) {
        guard isOn, !applying, !ids.isEmpty else { return }
        var removed = Set(defaults.stringArray(forKey: Key.notHere) ?? [])
        removed.formUnion(ids)
        defaults.set(Array(removed), forKey: Key.notHere)
        scheduleRound(after: 3)
    }

    /// Whether a Delete in the Library deletes on every Mac.
    var deletesEverywhere: Bool { isOn }

    /// Whether one of the person's own live wallpapers has its files in the
    /// cloud folder, so taking it off this Mac does not lose it.
    func keepsInCloud(_ id: String) -> Bool { isOn && ownSent[id] != nil }

    // MARK: - Only when this Mac plays them

    /// One live wallpaper of the Library that is not on this Mac.
    struct OtherMacsEntry: Identifiable, Equatable {
        let id: String
        /// One of the person's own, which comes through the folder. Nil for
        /// one each Mac downloads from Muro's server.
        let own: OwnWallpaper?
        let changed: Date
    }

    /// Live Wallpapers on This Mac in Settings. Nothing is taken off at once:
    /// from now on this Mac brings in only what it plays, and takes a copy off
    /// once it has played it and plays it no more. All brings every one in on
    /// the next round.
    func setLibraryMode(_ mode: LibraryMode) {
        guard mode != libraryMode else { return }
        libraryMode = mode
        defaults.set(mode.rawValue, forKey: Key.libraryMode)
        usedHere = []
        defaults.removeObject(forKey: Key.usedHere)
        stoppedPlaying = [:]
        if mode == .all { waitingSteps = [:] }
        guard isOn else { return }
        if mode == .played {
            // What All had queued and this Mac does not play stays where it
            // is. One already downloading finishes.
            let played = store.playedUsage().bring
            downloadQueue.removeAll { !played.contains($0) && store.downloads[$0] == nil }
            ownQueue.removeAll { !played.contains($0.id) && receiving != $0.id }
            refreshStatus()
        }
        scheduleRound(after: 0.5)
        usageChanged()
    }

    /// Something about what this Mac plays changed. Looked at a moment later,
    /// so a playlist's step or a change of screens settles first. Never
    /// touches the store here: the store calls this while it starts.
    func usageChanged() {
        guard isOn, libraryMode == .played else { return }
        scheduleUsageReview(after: 4)
    }

    private func scheduleUsageReview(after seconds: TimeInterval) {
        usageTimer?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in
            Task { @MainActor in SyncController.shared.reviewUsage() }
        }
        timer.tolerance = min(30, seconds / 4)
        RunLoop.main.add(timer, forMode: .common)
        usageTimer = timer
    }

    /// Brings in what this Mac plays now and next, and takes off the copies it
    /// has played and plays no more. Only copies that can come back: from
    /// Muro's server, or the person's own whose files are in the folder.
    private func reviewUsage() {
        usageTimer = nil
        guard isOn, libraryMode == .played, state != nil else { return }
        if applying || running { usageChanged(); return }
        let usage = store.playedUsage()
        for id in usage.bring.sorted() { bringHere(id, byHand: false) }
        let review = SyncUsage.review(
            here: Set(removableHere()), keep: usage.keep, used: usedHere, stopped: stoppedPlaying
        )
        if review.used != usedHere {
            usedHere = review.used
            defaults.set(Array(usedHere), forKey: Key.usedHere)
        }
        stoppedPlaying = review.stopped
        // Some are only waiting out their time: look again when the first
        // of them is due, or nothing would ever take it off.
        if let next = review.next {
            scheduleUsageReview(after: max(5, next.timeIntervalSinceNow))
        }
        let items = review.remove.sorted().compactMap { store.item(id: $0) }
        guard !items.isEmpty else { return }
        log.notice("Sync took \(items.count, privacy: .public) live wallpapers off this Mac that it no longer plays")
        // Not a removal the person made: no "not on this Mac" mark, so All
        // brings them back.
        applying = true
        store.deleteWallpapers(items, onlyThisMac: true)
        applying = false
    }

    /// The live wallpapers on this Mac that can come back once taken off.
    private func removableHere() -> [String] {
        guard let folder else { return [] }
        let inFolder = SyncOwnFiles.idsInFolder(folder)
        return store.items.compactMap { item -> String? in
            guard item.isDownloaded, !AppleAerials.isAppleID(item.id) else { return nil }
            if item.isBuiltInInteractive { return item.id }
            if item.isStatic { return item.remote != nil ? item.id : nil }
            guard let entry = item.local else { return nil }
            if Self.syncsInLibrary(entry) { return item.remote != nil ? entry.id : nil }
            if SyncOwnFiles.isOwn(entry), ownSent[entry.id] != nil, inFolder.contains(entry.id) { return entry.id }
            return nil
        }
    }

    /// Brings one live wallpaper of the Library here: the Download button in
    /// "On your other Macs", and what this Mac plays when it keeps only what
    /// it plays. False when it is not in the Library or cannot come.
    @discardableResult
    func bringHere(_ id: String, byHand: Bool = true) -> Bool {
        guard isOn else { return false }
        if store.item(id: id)?.isDownloaded == true { return true }
        guard !AppleAerials.isAppleID(id),
              let record = state?.applied[SyncKey.make(.library, id)], !record.deleted,
              let value = record.value
        else { return false }
        if let own = Self.own(in: value) {
            if byHand { receiveAttempts[id] = nil }
            queueOwn(id, own, pauseAfter: Self.pauseAfter(in: value))
            pumpReceives()
            refreshStatus()
            return true
        }
        guard let item = store.item(id: id), item.remote != nil || item.isBuiltInInteractive else { return false }
        if let seconds = Self.pauseAfter(in: value) { pendingPauseAfter[id] = seconds }
        if byHand {
            downloadAttempts[id] = nil
            downloadQueue.removeAll { $0 == id }
            downloadQueue.insert(id, at: 0)
        } else if !downloadQueue.contains(id) {
            downloadQueue.append(id)
        }
        pumpDownloads()
        return true
    }

    /// A schedule's step on a place, for a live wallpaper not on this Mac.
    /// When this Mac keeps only what it plays, it is brought in and goes on
    /// the moment it arrives. True when the step waits for that.
    func bringsHereFirst(_ item: WallpaperItem, on place: SchedulePlace) -> Bool {
        guard isOn, libraryMode == .played, !item.isDownloaded, bringHere(item.id, byHand: false) else {
            waitingSteps[place] = nil
            return false
        }
        waitingSteps[place] = item.id
        return true
    }

    /// Whether a step can wait for this one to come here first, the same
    /// question as `bringsHereFirst` without starting anything, so a playlist
    /// knows it can go to it.
    func canBringFirst(_ id: String) -> Bool {
        libraryMode == .played && canBring(id)
    }

    /// Whether `bringHere` can bring one that is not on this Mac.
    func canBring(_ id: String) -> Bool {
        guard isOn, store.item(id: id)?.isDownloaded != true, !AppleAerials.isAppleID(id),
              let record = state?.applied[SyncKey.make(.library, id)], !record.deleted,
              let value = record.value
        else { return false }
        if Self.own(in: value) != nil { return true }
        return store.item(id: id).map { $0.remote != nil || $0.isBuiltInInteractive } ?? false
    }

    /// One that was on its way here has arrived.
    private func arrived(_ id: String) {
        let deletedOnTheWay = keepIfDeletedOnTheWay(id)
        for (place, waiting) in waitingSteps where waiting == id {
            waitingSteps[place] = nil
            if !deletedOnTheWay { store.showArrivedStep(id, on: place) }
        }
        refreshOtherMacs()
        usageChanged()
    }

    /// Whether this Mac keeps a live wallpaper another Mac deleted only
    /// because it uses it (`SyncState.keptInUse`).
    private func isKept(_ id: String) -> Bool {
        state?.keptInUse.contains(SyncKey.make(.library, id)) == true
    }

    /// Sync brought it here for a record another Mac deleted while it was on
    /// its way. It came anyway, but that was sync's doing, not the person's:
    /// the delete stands, and the next round takes it away again. Taken for
    /// the person's own doing, it went back to every Mac. Returns whether it
    /// was.
    @discardableResult
    private func keepIfDeletedOnTheWay(_ id: String, roundAfter: Bool = true) -> Bool {
        let key = SyncKey.make(.library, id)
        guard state?.applied[key]?.deleted == true else { return false }
        if state?.keptInUse.contains(key) == false {
            state?.keptInUse.insert(key)
            // A round that is running writes its own state over this one.
            lateKept.insert(key)
            saveState()
            if roundAfter { scheduleRound(after: 1) }
        }
        return true
    }

    /// Another Mac deleted something this Mac was still waiting to bring
    /// here: it stays away. One already on its way finishes, and
    /// `keepIfDeletedOnTheWay` takes it from there.
    private func dropDeletedFromQueues(_ applied: [String: SyncRecord]) {
        guard !(downloadQueue.isEmpty && ownQueue.isEmpty) else { return }
        func gone(_ id: String) -> Bool { applied[SyncKey.make(.library, id)]?.deleted == true }
        downloadQueue.removeAll { gone($0) && store.downloads[$0] == nil }
        ownQueue.removeAll { gone($0.id) && receiving != $0.id }
    }

    /// "On your other Macs": the live wallpapers in the Library that are not
    /// on this Mac, whatever kept them off it.
    func refreshOtherMacs() {
        guard isOn, let applied = state?.applied else {
            if !otherMacsLibrary.isEmpty { otherMacsLibrary = [] }
            return
        }
        var list: [OtherMacsEntry] = []
        for (key, record) in applied where !record.deleted {
            guard let (kind, id) = SyncKey.split(key), kind == .library, let value = record.value,
                  !AppleAerials.isAppleID(id) else { continue }
            if let item = store.item(id: id) {
                if item.isDownloaded { continue }
                list.append(OtherMacsEntry(id: id, own: nil, changed: record.changed))
            } else if let own = Self.own(in: value), SyncOwnFiles.isUsable(own, id: id) {
                // The same video added here before the Macs synced: this Mac
                // already has it.
                if let print = own.sourceFingerprint,
                   store.manifest.wallpapers.contains(where: { $0.sourceFingerprint == print }) { continue }
                list.append(OtherMacsEntry(id: id, own: own, changed: record.changed))
            }
        }
        list.sort { $0.changed == $1.changed ? $0.id < $1.id : $0.changed > $1.changed }
        if list != otherMacsLibrary { otherMacsLibrary = list }
    }

    /// The picture of one of the person's own in the folder, for its card.
    func folderPicture(of own: OwnWallpaper) -> URL? {
        folder.map { SyncOwnFiles.folderURL(own.thumbnail, in: $0) }
    }

    /// How far one in "On your other Macs" has come, while it comes here.
    func arrivingFraction(_ id: String) -> Double? {
        if receiving == id { return receiveFraction ?? 0 }
        if ownQueue.contains(where: { $0.id == id }) { return 0 }
        return nil
    }

    // MARK: - Rounds

    private func scheduleRound(after seconds: Double) {
        pendingRound?.cancel()
        let work = DispatchWorkItem {
            Task { @MainActor in await SyncController.shared.runRound() }
        }
        pendingRound = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 120, repeats: true) { _ in
            Task { @MainActor in SyncController.shared.scheduleRound(after: 0) }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func runRound() async {
        guard isOn else { return }
        guard let folder else {
            // The folder could not be found at start. Look again.
            if let url = resolveFolder() {
                self.folder = url
                folderLabel = Self.label(for: url)
                if state == nil { state = loadState() }
                if ownSent.isEmpty { ownSent = loadOwn() }
                beginWatching()
            } else {
                status = .missing(nil)
                return
            }
            return await runRound()
        }
        if running { runAgain = true; return }
        running = true
        defer {
            running = false
            if runAgain { runAgain = false; scheduleRound(after: 1) }
        }
        let cloud = Self.cloudName(for: folder)
        // What this Mac put in the folder, to see whether the cloud took it.
        let sentHere = [SyncFolder.macFileURL(folder, mac: macID)]
            + ownSent.values.flatMap { own in own.files.map { SyncOwnFiles.folderURL($0.path, in: folder) } }
        let read = await Task.detached(priority: .utility) {
            () -> (reachable: Bool, files: [SyncMacFile], unreadable: Int,
                   upload: SyncFolder.UploadProblem?, waiting: Bool) in
            guard SyncFolder.isReachable(folder) else { return (false, [], 0, nil, false) }
            let found = SyncFolder.readMacFiles(folder)
            return (true, found.files, found.unreadable,
                    SyncFolder.uploadProblem(sentHere), SyncFolder.notUploaded(sentHere))
        }.value
        // Turned off, or moved to another folder, while the files were read.
        guard isOn, self.folder == folder else { return }
        guard read.reachable else {
            status = .missing(cloud)
            return
        }
        if read.upload != uploadProblem, let problem = read.upload {
            log.notice("\(cloud, privacy: .public) could not upload: \(problem.detail, privacy: .public)")
        }
        clearSpentTries()
        // One clock for both halves of a cloud that is not uploading: the
        // loud one, which marks a file with an error, and the quiet one,
        // which just never finishes. It survives a relaunch, so quitting
        // Muro cannot hide either of them.
        if read.upload == nil && !read.waiting {
            uploadProblemSince = nil
        } else if uploadProblemSince == nil {
            uploadProblemSince = Date()
        }
        uploadProblem = read.upload
        cloudNotUploading = read.waiting
        adoptOwnAlreadyInFolder(read.files, folder: folder)

        applyPendingPauseAfter()
        // A download sync started that landed before the pump saw it.
        for id in downloadQueue where store.item(id: id)?.isDownloaded == true {
            keepIfDeletedOnTheWay(id, roundAfter: false)
        }
        // Whatever was kept so far is in the state this round starts from.
        lateKept = []
        let result = SyncEngine.round(
            snapshot: makeSnapshot(), state: state, remote: read.files,
            me: macID, name: SyncIdentity.macName(), muroVersion: AppStore.appVersion, now: Date()
        )
        if result.newerMuro {
            status = .newerMuro
            return
        }
        if !result.restored.isEmpty {
            log.notice("Sync put back \(result.restored.count, privacy: .public) things that were missing here")
        }
        if result.changes.takesAwayOrReplaces { backUp() }
        waitingForCloud = false
        spaceNeeded = nil
        // Before `apply` starts the next download.
        dropDeletedFromQueues(result.state.applied)
        applying = true
        let keptInUse = apply(result.changes)
        applying = false
        let previous = state
        state = result.state
        // Every delete this round asked for was either started or kept, so
        // the answer is written fresh: the ones still in use, and the ones
        // being deleted, go back in. The next round drops the ones that went.
        if !result.changes.libraryToDelete.isEmpty || !keptInUse.isEmpty {
            state?.keptInUse.subtract(result.changes.libraryToDelete.map { SyncKey.make(.library, $0) })
            state?.keptInUse.formUnion(keptInUse)
        }
        // Kept while `apply` ran, by a download it found landed.
        if !lateKept.isEmpty {
            state?.keptInUse.formUnion(lateKept)
            lateKept = []
        }
        // A round every two minutes mostly changes nothing, and then nothing
        // is written to the disk either.
        if state != previous { saveState() }

        if let file = result.file, read.files.first(where: { $0.mac == macID })?.records != file.records {
            let failure = await Task.detached(priority: .utility) { () -> String? in
                do { try SyncFolder.write(file, to: folder); return nil } catch { return error.localizedDescription }
            }.value
            if let failure {
                status = .failed(failure)
                return
            }
        }
        otherMacs = read.files.filter { $0.mac != macID }.map(\.name).sorted()
        clearDeletedOwnFiles(result.state, in: folder)
        pumpSends()
        pumpReceives()
        refreshOtherMacs()
        usageChanged()
        if read.files.isEmpty, read.unreadable > 0 {
            status = .waiting(cloud)
        } else {
            refreshStatus()
        }
    }

    // MARK: - This Mac, as sync sees it

    /// The settings that are about the person, not about this Mac. What is on
    /// each screen, the Dock and menu bar icons, start at login, the energy
    /// rules, the screen saver time and the download folder stay per Mac.
    private func currentSettings() -> [String: SyncValue] {
        [
            "appearance": .string(Appearance.shared.mode.rawValue),
            "menuBarIcon": .string(defaults.string(forKey: MenuBarIconStyle.defaultsKey) ?? MenuBarIconStyle.standard.rawValue),
            "language": .string(Self.chosenLanguage()?.rawValue ?? "system"),
            "defaultMode": .string(defaults.string(forKey: "defaultMode") ?? "smooth"),
            "playbackSpeed": .number(store.playbackSpeed),
            "sound": .bool(store.config.sound ?? false),
            "pauseAfterSeconds": .number(Double(store.pauseAfterSeconds)),
            "replayOnClearDesktop": .bool(store.replayOnClearDesktop),
            // Most Loved: the person's Macs send their hearts with one id,
            // so a heart given on two of them counts once.
            "heartsID": .string(store.heartsID),
        ]
    }

    private func makeSnapshot() -> SyncSnapshot {
        let root = store.root
        var settings = currentSettings()
        for (name, held) in unapplied where settings[name] == held.local {
            settings[name] = held.remote
        }
        return SyncSnapshot(
            likes: store.likedIDs,
            hidden: store.hiddenIDs,
            playlists: PlaylistStore.isReadable(root: root) ? store.playlists : nil,
            automations: AutomationStore.isReadable(root: root) ? store.automations : nil,
            settings: settings,
            library: store.libraryUnreadable ? nil : libraryValues()
        )
    }

    /// The Library list: live wallpapers from Explore (their colours
    /// included, each a live wallpaper of its own in `library.json`), Muro's
    /// own interactive wallpapers, static wallpapers, and the person's own
    /// videos and interactive wallpapers once their files are in the folder.
    /// Apple's are not in it.
    private func libraryValues() -> [String: SyncValue] {
        let applied = state?.applied ?? [:]
        // Fields a newer Muro added are kept as they came.
        func value(_ id: String, pauseAfter: Int?, own: OwnWallpaper? = nil) -> SyncValue {
            var fields: [String: SyncValue] = [:]
            if case .object(let known)? = applied[SyncKey.make(.library, id)]?.value { fields = known }
            fields["pauseAfterSeconds"] = pauseAfter.map { .number(Double($0)) }
            if let own {
                // The record as it came, while it reads the same: a newer
                // Muro's extra fields stay in it.
                if let raw = fields["own"], (try? raw.decoded(as: OwnWallpaper.self)) == own {
                } else {
                    fields["own"] = try? SyncValue(encoding: own)
                }
            }
            return .object(fields)
        }
        var out: [String: SyncValue] = [:]
        for entry in store.manifest.wallpapers where Self.syncsInLibrary(entry) {
            out[entry.id] = value(entry.id, pauseAfter: entry.pauseAfterSeconds ?? pendingPauseAfter[entry.id])
        }
        for entry in store.manifest.wallpapers where SyncOwnFiles.isOwn(entry) {
            // Deleted on another Mac and kept here while it is in use. Its
            // files left the folder with the delete, but it is still here,
            // and saying so is what has the delete asked for again on every
            // round until it is free. Left out, it was forgotten: it stayed
            // here for good, or went back to every Mac.
            if isKept(entry.id) {
                out[entry.id] = value(entry.id, pauseAfter: entry.pauseAfterSeconds)
                continue
            }
            // Not in the folder yet: other Macs hear of it once it is.
            guard var own = ownSent[entry.id] else { continue }
            own.title = entry.title
            out[entry.id] = value(entry.id, pauseAfter: entry.pauseAfterSeconds ?? pendingPauseAfter[entry.id], own: own)
        }
        for id in store.interactiveLibraryIDs { out[id] = value(id, pauseAfter: nil) }
        // Static wallpapers are not in `library.json`: a downloaded one is
        // its files (`HostedStatics`). Other Macs download them from the
        // statics list, like a live wallpaper from the catalog.
        for id in downloadedStaticIDs() { out[id] = value(id, pauseAfter: nil) }
        // Removed from this Mac only: still in the Library, as it was.
        var removedHere = Set(defaults.stringArray(forKey: Key.notHere) ?? [])
        let downloadedAgain = removedHere.intersection(out.keys)
        if !downloadedAgain.isEmpty {
            removedHere.subtract(downloadedAgain)
            defaults.set(Array(removedHere), forKey: Key.notHere)
        }
        for id in removedHere {
            if let record = applied[SyncKey.make(.library, id)], !record.deleted, let kept = record.value {
                out[id] = kept
            }
        }
        // Only when this Mac plays them: the ones it has not brought in are
        // still in the Library, as they are. Not one the person has just
        // deleted here: its delete must go out.
        if libraryMode == .played {
            for (key, record) in applied where !record.deleted && state?.deletions[key] == nil {
                guard let (kind, id) = SyncKey.split(key), kind == .library, out[id] == nil,
                      let kept = record.value else { continue }
                out[id] = kept
            }
        }
        return out
    }

    /// The static wallpapers downloaded on this Mac. Not the person's own
    /// pictures: those travel through the folder like their videos.
    private func downloadedStaticIDs() -> [String] {
        store.items.filter { $0.isStatic && $0.local != nil && !$0.isOwnPicture }.map(\.id)
    }

    static func syncsInLibrary(_ entry: WallpaperEntry) -> Bool {
        entry.category != importedVideoCategory && !entry.isInteractive
            && !AppleAerials.isAppleID(entry.id) && !entry.file.hasPrefix("/")
    }

    /// The ids among `items` that are in the synced Library list.
    static func libraryIDs(_ items: [WallpaperItem]) -> [String] {
        items.compactMap { item in
            if item.isBuiltInInteractive { return item.id }
            guard let entry = item.local, syncsInLibrary(entry) || SyncOwnFiles.isOwn(entry) else { return nil }
            return entry.id
        }
    }

    /// The language picked for Muro alone; nil when it follows the Mac.
    private static func chosenLanguage() -> MuroLanguage? {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let own = UserDefaults.standard.persistentDomain(forName: bundleID)?["AppleLanguages"] as? [String],
              let first = own.first
        else { return nil }
        return MuroLanguage.allCases.first { $0.rawValue == first }
            ?? MuroLanguage.allCases.first { first.hasPrefix($0.rawValue) }
    }

    // MARK: - Applying what came from other Macs

    /// Returns the keys of live wallpapers another Mac deleted that this one
    /// kept because it is using them, and of the ones it is deleting now.
    /// They go into `SyncState.keptInUse` so the delete is not undone on the
    /// next round.
    @discardableResult
    private func apply(_ changes: SyncChanges) -> Set<String> {
        guard !changes.isEmpty else { return [] }
        store.applySyncedLikes(add: changes.likesToAdd, remove: changes.likesToRemove)
        store.applySyncedHidden(add: changes.hiddenToAdd, remove: changes.hiddenToRemove)
        store.applySyncedPlaylists(save: changes.playlistsToSave, delete: changes.playlistsToDelete)
        store.applySyncedAutomations(save: changes.automationsToSave, delete: changes.automationsToDelete)
        for name in changes.settings.keys.sorted() {
            if let value = changes.settings[name] { applySetting(name, value) }
        }

        var removedHere = Set(defaults.stringArray(forKey: Key.notHere) ?? [])
        if !removedHere.isDisjoint(with: changes.libraryToDelete) {
            removedHere.subtract(changes.libraryToDelete)
            defaults.set(Array(removedHere), forKey: Key.notHere)
        }
        // A live wallpaper deleted on another Mac goes here too, but not
        // while this Mac is using it: on a screen, the lock screen, the screen
        // saver or in a playlist. It goes on a later round, once it is free,
        // and until then its key is kept so the next round does not write it
        // back and undo the delete everywhere (`SyncState.keptInUse`).
        let inUse = store.protectedWallpaperIDs
        var keptInUse: Set<String> = []
        var doomed: [WallpaperItem] = []
        for id in changes.libraryToDelete.sorted() {
            guard let item = store.item(id: id), item.isDownloaded else { continue }
            if inUse.contains(id) {
                keptInUse.insert(SyncKey.make(.library, id))
                continue
            }
            doomed.append(item)
        }
        if !keptInUse.isEmpty {
            log.notice("Sync is keeping \(keptInUse.count, privacy: .public) deleted live wallpapers this Mac is using")
        }
        if !doomed.isEmpty {
            store.deleteWallpapers(doomed, onlyThisMac: true)
            // The delete takes a moment. Until the next round finds them gone
            // they count as kept, so nothing reads them as the person's own
            // doing: one of the person's own videos was sent to the folder
            // again as it was being deleted.
            keptInUse.formUnion(doomed.map { SyncKey.make(.library, $0.id) })
        }
        for (id, value) in changes.libraryToUpdate {
            guard let item = store.item(id: id), let local = item.local else { continue }
            let seconds = Self.pauseAfter(in: value)
            if local.pauseAfterSeconds != seconds { store.setPauseAfter(seconds, for: item) }
            if let own = Self.own(in: value), SyncOwnFiles.isOwn(local), !own.title.isEmpty, own.title != local.title {
                store.setTitle(own.title, for: item)
            }
        }
        // Only when this Mac plays them: a new one from another Mac comes here
        // only if this Mac plays it now or next.
        let played = libraryMode == .played ? store.playedUsage().bring : nil
        for id in changes.libraryToGet.keys.sorted() where !removedHere.contains(id) {
            if let played, !played.contains(id) { continue }
            guard let value = changes.libraryToGet[id] else { continue }
            if let seconds = Self.pauseAfter(in: value) { pendingPauseAfter[id] = seconds }
            if let own = Self.own(in: value) {
                queueOwn(id, own, pauseAfter: Self.pauseAfter(in: value))
            } else if !downloadQueue.contains(id) {
                downloadQueue.append(id)
            }
        }
        pumpDownloads()
        pumpReceives()
        return keptInUse
    }

    /// A wallpaper's own Pause After in a Library record.
    static func pauseAfter(in value: SyncValue) -> Int? {
        guard case .object(let fields) = value, let number = fields["pauseAfterSeconds"]?.numberValue else { return nil }
        return Int(number)
    }

    /// The files and details of one of the person's own, in a Library record.
    static func own(in value: SyncValue) -> OwnWallpaper? {
        guard case .object(let fields) = value, let raw = fields["own"] else { return nil }
        return try? raw.decoded(as: OwnWallpaper.self)
    }

    /// The Pause After another Mac gave a live wallpaper that has just arrived
    /// here goes on before the round reads this Mac.
    private func applyPendingPauseAfter() {
        for (id, seconds) in pendingPauseAfter {
            guard let item = store.item(id: id), let local = item.local else { continue }
            pendingPauseAfter[id] = nil
            guard local.pauseAfterSeconds == nil else { continue }
            applying = true
            store.setPauseAfter(seconds, for: item)
            applying = false
        }
    }

    private func applySetting(_ name: String, _ value: SyncValue) {
        let before = currentSettings()[name]
        var used = true
        switch name {
        case "appearance":
            if let raw = value.stringValue, let mode = AppearanceMode(rawValue: raw) {
                if Appearance.shared.mode != mode { Appearance.shared.set(mode) }
            } else { used = false }
        case "menuBarIcon":
            if let raw = value.stringValue, MenuBarIconStyle(rawValue: raw) != nil {
                defaults.set(raw, forKey: MenuBarIconStyle.defaultsKey)
            } else { used = false }
        case "language":
            if value.stringValue == "system" {
                store.setLanguage(nil)
            } else if let raw = value.stringValue, let language = MuroLanguage(rawValue: raw) {
                store.setLanguage(language)
            } else { used = false }
        case "defaultMode":
            if let raw = value.stringValue, raw == "smooth" || raw == "efficient" {
                defaults.set(raw, forKey: "defaultMode")
            } else { used = false }
        case "playbackSpeed":
            if let speed = value.numberValue, (0.25...4).contains(speed) {
                store.setPlaybackSpeed(speed)
            } else { used = false }
        case "sound":
            if let on = value.boolValue { store.setSoundEnabled(on) } else { used = false }
        case "pauseAfterSeconds":
            if let seconds = value.numberValue, seconds >= 0 {
                store.setPauseAfter(Int(seconds))
            } else { used = false }
        case "replayOnClearDesktop":
            if let on = value.boolValue { store.setReplayOnClearDesktop(on) } else { used = false }
        case "heartsID":
            if let id = value.stringValue, MostLoved.isID(id) { store.adoptHeartsID(id) } else { used = false }
        default:
            used = false
        }
        if used {
            unapplied[name] = nil
        } else if let before {
            unapplied[name] = (value, before)
        }
    }

    // MARK: - Downloads that sync brings

    /// One at a time, through the ordinary download, so each one shows its
    /// progress like any other. A download that keeps failing waits for the
    /// next round, and nothing starts while Low Power Mode is on.
    private func pumpDownloads() {
        pumpTimer?.invalidate()
        pumpTimer = nil
        guard isOn else { downloadQueue = []; return }
        while let id = downloadQueue.first {
            guard let item = store.item(id: id), item.remote != nil || item.isBuiltInInteractive else {
                // Not in the catalog, or the catalog is not here yet.
                downloadQueue.removeFirst()
                continue
            }
            if item.isDownloaded {
                downloadQueue.removeFirst()
                downloadsDone += 1
                downloadAttempts[id] = nil
                arrived(id)
                continue
            }
            if store.downloads[id] != nil { break }
            if ProcessInfo.processInfo.isLowPowerModeEnabled { break }
            let attempts = downloadAttempts[id, default: 0]
            if attempts >= 2 {
                downloadQueue.removeFirst()
                downloadAttempts[id] = nil
                continue
            }
            downloadAttempts[id] = attempts + 1
            store.download(item, quietly: true)
            break
        }
        refreshStatus()
        guard !downloadQueue.isEmpty else { return }
        let timer = Timer(timeInterval: 2, repeats: false) { _ in
            Task { @MainActor in SyncController.shared.pumpDownloads() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pumpTimer = timer
    }

    // MARK: - The person's own live wallpapers

    /// Finds this Mac's own live wallpapers already sitting in the folder.
    ///
    /// Turning sync off and on, or picking the folder again, threw away the
    /// list of what had been sent, so every one of the person's own videos
    /// went up a second time: minutes of copying and, on a metered
    /// connection, real money, for files already there. The records in the
    /// folder name every file with its size, so they are read back instead.
    /// One whose files are all there, and still the size they were, counts
    /// as sent; only what is really missing goes up.
    private func adoptOwnAlreadyInFolder(_ files: [SyncMacFile], folder: URL) {
        guard ownSent.isEmpty, !files.isEmpty else { return }
        var known: [String: OwnWallpaper] = [:]
        for file in files {
            for (key, record) in file.records {
                guard !record.deleted,
                      let (kind, id) = SyncKey.split(key), kind == .library,
                      known[id] == nil,
                      case .object(let fields)? = record.value,
                      let raw = fields["own"],
                      let own = try? raw.decoded(as: OwnWallpaper.self)
                else { continue }
                known[id] = own
            }
        }
        guard !known.isEmpty else { return }
        var found: [String: OwnWallpaper] = [:]
        let root = store.root
        for entry in store.manifest.wallpapers where SyncOwnFiles.isOwn(entry) {
            guard let own = known[entry.id],
                  SyncOwnFiles.matchesLibrary(own, entry: entry, library: root),
                  SyncOwnFiles.arrival(of: own, in: folder) == .ready
            else { continue }
            found[entry.id] = own
        }
        guard !found.isEmpty else { return }
        ownSent = found
        saveOwn()
        log.notice("Found \(found.count, privacy: .public) of your own live wallpapers already in the folder")
    }

    /// Sends this Mac's own live wallpapers into the folder, one at a time.
    /// Each joins the Library list other Macs read once its files are whole.
    private func pumpSends() {
        guard isOn, let folder, sending == nil else { return }
        let manager = FileManager.default
        let root = store.root
        // One whose files went missing from the folder, taken out by hand
        // say, is sent again.
        for (id, own) in ownSent where store.manifest.wallpapers.contains(where: { $0.id == id })
            && SyncOwnFiles.arrival(of: own, in: folder) == .notYet {
            ownSent[id] = nil
        }
        let now = Date()
        guard let entry = store.manifest.wallpapers.first(where: { entry in
            guard SyncOwnFiles.isOwn(entry), ownSent[entry.id] == nil,
                  sendAttempts[entry.id, default: 0] < 3,
                  // Deleted on another Mac and kept here only while this Mac
                  // uses it: the delete took its files out of the folder, and
                  // they stay out. Sent again, the next round took them out
                  // once more, and the whole video was copied to the cloud
                  // every second until it was free (found 2026-12-08).
                  !isKept(entry.id) else { return false }
            // An interactive one's picture is taken a moment after it is added.
            guard entry.isInteractive else { return true }
            return manager.fileExists(atPath: resolveLibraryFile(entry.thumbnail, root: root).path)
                || now.timeIntervalSince(entry.dateAdded) > 60
        }) else { return }
        sending = entry.id
        sendFraction = 0
        sendAttempts[entry.id, default: 0] += 1
        if sendAttempts[entry.id, default: 0] >= 3 {
            retryAfter[entry.id] = Date().addingTimeInterval(Self.retryCoolOff)
        }
        refreshStatus()
        Task.detached(priority: .utility) {
            var shown = -1.0
            let result = Result {
                try SyncOwnFiles.send(entry, library: root, to: folder) { fraction in
                    guard fraction - shown >= 0.01 || fraction >= 1 else { return }
                    shown = fraction
                    Task { @MainActor in SyncController.shared.transferMoved(entry.id, fraction) }
                }
            }
            await MainActor.run { SyncController.shared.sent(entry, result, folder: folder) }
        }
    }

    private func sent(_ entry: WallpaperEntry, _ result: Result<OwnWallpaper, Error>, folder: URL) {
        if sending == entry.id {
            sending = nil
            sendFraction = nil
        }
        guard isOn, self.folder == folder else { return }
        switch result {
        case .success(let own):
            sendAttempts[entry.id] = nil
            if store.manifest.wallpapers.contains(where: { $0.id == entry.id }) {
                ownSent[entry.id] = own
                saveOwn()
                scheduleRound(after: 1)
            } else {
                // Deleted while it was on its way.
                Task.detached(priority: .utility) { SyncOwnFiles.remove(id: entry.id, from: folder) }
            }
        case .failure(let error):
            log.error("A live wallpaper of the person's own could not be sent: \(error.localizedDescription, privacy: .public)")
        }
        pumpSends()
        refreshStatus()
    }

    private func transferMoved(_ id: String, _ fraction: Double) {
        if sending == id { sendFraction = fraction }
        if receiving == id { receiveFraction = fraction }
        refreshStatus()
    }

    /// Another Mac's own live wallpaper, to copy here.
    private func queueOwn(_ id: String, _ own: OwnWallpaper, pauseAfter: Int?) {
        guard SyncOwnFiles.isUsable(own, id: id), receiving != id,
              receiveAttempts[id, default: 0] < 3,
              !ownQueue.contains(where: { $0.id == id }),
              store.item(id: id)?.isDownloaded != true
        else { return }
        // The same video added on two Macs before they synced: each Mac keeps
        // the copy it has, rather than showing it twice.
        if let print = own.sourceFingerprint,
           store.manifest.wallpapers.contains(where: { $0.sourceFingerprint == print }) { return }
        ownQueue.append((id, own, pauseAfter))
    }

    /// Copies other Macs' own live wallpapers here, one at a time, once there
    /// is room. One whose files are not in the folder yet waits for a later
    /// round, and nothing starts while Low Power Mode is on.
    private func pumpReceives() {
        guard isOn, let folder, receiving == nil else { return }
        while let next = ownQueue.first, store.item(id: next.id)?.isDownloaded == true {
            ownQueue.removeFirst()
        }
        guard let next = ownQueue.first, !ProcessInfo.processInfo.isLowPowerModeEnabled else {
            refreshStatus()
            return
        }
        receiving = next.id
        receiveFraction = 0
        let root = store.root
        refreshStatus()
        Task.detached(priority: .utility) {
            var shown = -1.0
            let result = Result {
                try SyncOwnFiles.receive(
                    next.own, id: next.id, from: folder, library: root, pauseAfterSeconds: next.pauseAfter
                ) { fraction in
                    guard fraction - shown >= 0.01 || fraction >= 1 else { return }
                    shown = fraction
                    Task { @MainActor in SyncController.shared.transferMoved(next.id, fraction) }
                }
            }
            await MainActor.run { SyncController.shared.received(next.id, next.own, result, folder: folder) }
        }
    }

    private func received(_ id: String, _ own: OwnWallpaper, _ result: Result<WallpaperEntry, Error>, folder: URL) {
        if receiving == id {
            receiving = nil
            receiveFraction = nil
        }
        ownQueue.removeAll { $0.id == id }
        guard isOn, self.folder == folder else { return }
        switch result {
        case .success(let entry):
            receiveAttempts[id] = nil
            spaceNeeded = nil
            ownSent[id] = own
            saveOwn()
            downloadsDone += 1
            store.reloadFromDisk()
            store.recomputeSize()
            store.takePictureIfMissing(entry)
            arrived(id)
        case .failure(let error):
            switch error as? SyncOwnFiles.TransferError {
            case .notReady?, .changedOnTheWay?:
                // The cloud app is still bringing it down: a later round.
                waitingForCloud = true
            case .notEnoughSpace(let needed, _)?:
                spaceNeeded = needed
                ownQueue.removeAll()
            case .unusable?, .missingHere?:
                receiveAttempts[id] = 3
                retryAfter[id] = Date().addingTimeInterval(Self.retryCoolOff)
            case nil:
                receiveAttempts[id, default: 0] += 1
                if receiveAttempts[id, default: 0] >= 3 {
                    retryAfter[id] = Date().addingTimeInterval(Self.retryCoolOff)
                }
                log.error("A live wallpaper of the person's own could not be copied here: \(error.localizedDescription, privacy: .public)")
            }
        }
        pumpReceives()
        refreshStatus()
    }

    /// Takes the files of the person's own live wallpapers out of the folder
    /// once they are deleted. Any Mac does it, and only for a delete that won:
    /// files no Mac has listed yet may be another Mac's, still on their way.
    private func clearDeletedOwnFiles(_ state: SyncState, in folder: URL) {
        let deleted = Set(state.applied.compactMap { key, record -> String? in
            guard record.deleted, let (kind, id) = SyncKey.split(key), kind == .library else { return nil }
            return id
        })
        let forgotten = deleted.intersection(ownSent.keys)
        if !forgotten.isEmpty {
            for id in forgotten { ownSent[id] = nil }
            saveOwn()
        }
        guard !deleted.isEmpty else { return }
        Task.detached(priority: .utility) {
            for id in SyncOwnFiles.idsInFolder(folder).intersection(deleted) {
                SyncOwnFiles.remove(id: id, from: folder)
            }
        }
    }

    /// Gives back the tries of anything whose cool-off has passed.
    private func clearSpentTries() {
        let now = Date()
        for (id, when) in retryAfter where when <= now {
            retryAfter[id] = nil
            sendAttempts[id] = nil
            receiveAttempts[id] = nil
        }
    }

    private func resetTransfers() {
        waitingSteps = [:]
        ownQueue = []
        sendAttempts = [:]
        receiveAttempts = [:]
        retryAfter = [:]
        pendingPauseAfter = [:]
        waitingForCloud = false
        spaceNeeded = nil
        uploadProblem = nil
        uploadProblemSince = nil
        cloudNotUploading = false
    }

    private func refreshStatus() {
        guard isOn else { status = .off; return }
        // Nothing can go either way without a network, whatever is queued and
        // whatever the cloud said last time it could speak.
        guard online else { status = .offline; return }
        let pending = downloadQueue.count + ownQueue.count + (sending == nil ? 0 : 1)
        if pending > 0 {
            let fraction = downloadQueue.first.flatMap { store.downloads[$0] }
                ?? (receiving == nil ? nil : receiveFraction) ?? sendFraction
            status = .syncing(done: downloadsDone, total: downloadsDone + pending, fraction: fraction)
            return
        }
        downloadsDone = 0
        if let needed = spaceNeeded {
            status = .noSpace(needed)
        } else if let problem = uploadProblem, let folder,
                  SyncFolder.worthSaying(problem, since: uploadProblemSince) {
            switch problem {
            case .full: status = .cloudFull(Self.cloudName(for: folder))
            case .unreachable: status = .cloudStuck(Self.cloudName(for: folder))
            case .failed(let reason, _): status = .notUploading(Self.cloudName(for: folder), reason)
            }
        } else if cloudNotUploading, let folder,
                  SyncFolder.worthSaying(.unreachable(detail: ""), since: uploadProblemSince) {
            status = .cloudSlow(Self.cloudName(for: folder))
        } else if waitingForCloud, let folder {
            status = .waiting(Self.cloudName(for: folder))
        } else {
            status = .synced(Date())
        }
    }

    // MARK: - Listening

    /// Everything that syncs, watched where it lives. A change made anywhere
    /// in Muro, in Settings, the menu bar or a Library card, starts a round a
    /// few seconds later. Changes sync itself makes while applying a round
    /// are not counted.
    private func listenForLocalChanges() {
        guard observers.isEmpty else { return }
        observers.append(store.$playlists.dropFirst().removeDuplicates().sink { _ in
            Task { @MainActor in SyncController.shared.localChanged() }
        })
        observers.append(store.$automations.dropFirst().removeDuplicates().sink { _ in
            Task { @MainActor in SyncController.shared.localChanged() }
        })
        observers.append(store.$config.dropFirst().map { config in
            "\(config.playbackSpeed ?? 1)|\(config.sound ?? false)|\(config.pauseAfterSeconds ?? 0)|\(config.replayOnClearDesktop ?? false)"
        }.removeDuplicates().sink { _ in
            Task { @MainActor in SyncController.shared.localChanged() }
        })
        observers.append(store.$manifest.dropFirst().map { manifest in
            manifest.wallpapers.filter { SyncController.syncsInLibrary($0) || SyncOwnFiles.isOwn($0) }
                .map { "\($0.id)=\($0.pauseAfterSeconds.map(String.init) ?? "")|\($0.title)" }.sorted()
        }.removeDuplicates().sink { _ in
            Task { @MainActor in SyncController.shared.localChanged() }
        })
        // What is on this Mac, for "On your other Macs".
        observers.append(store.$manifest.dropFirst().sink { _ in
            Task { @MainActor in SyncController.shared.refreshOtherMacs() }
        })
        // What plays on the screens, for "Only when this Mac plays them".
        observers.append(store.$config.dropFirst().map { config in
            ([config.allDisplays?.wallpaperID ?? ""] + config.perDisplay.values.map(\.wallpaperID)).sorted()
        }.removeDuplicates().sink { _ in
            Task { @MainActor in SyncController.shared.usageChanged() }
        })
        watchedDefaults = defaultsSignature()
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                let controller = SyncController.shared
                // While sync is off this does nothing at all.
                guard controller.isOn else { return }
                let now = controller.defaultsSignature()
                guard now != controller.watchedDefaults else { return }
                controller.watchedDefaults = now
                controller.localChanged()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if SyncController.shared.isOn { SyncController.shared.scheduleRound(after: 1) }
            }
        }
    }

    /// The settings and lists kept in Muro's preferences, in one string.
    private func defaultsSignature() -> String {
        let liked = (defaults.stringArray(forKey: "likedIDs") ?? []).sorted().joined(separator: ",")
        let interactive = (defaults.stringArray(forKey: "interactiveLibraryIDs") ?? []).sorted().joined(separator: ",")
        let language = Self.chosenLanguage()?.rawValue ?? "system"
        return [
            liked, interactive, language,
            defaults.string(forKey: Appearance.defaultsKey) ?? "",
            defaults.string(forKey: MenuBarIconStyle.defaultsKey) ?? "",
            defaults.string(forKey: "defaultMode") ?? "",
        ].joined(separator: "|")
    }

    /// The Macs folder changes when another Mac writes its file.
    private func beginWatching() {
        stopWatching()
        scheduleTimer()
        watchNetwork()
        guard let folder else { return }
        let macs = folder.appendingPathComponent("Macs", isDirectory: true)
        let fd = open(macs.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { SyncController.shared.scheduleRound(after: 2) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func stopWatching() {
        watcher?.cancel()
        watcher = nil
        network?.cancel()
        network = nil
        online = true
    }

    /// Whether this Mac has a network, watched rather than asked for: the
    /// moment it comes back, a round runs instead of waiting out the two
    /// minutes. It costs nothing while nothing changes.
    private func watchNetwork() {
        guard network == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let up = path.status == .satisfied
            Task { @MainActor in SyncController.shared.networkChanged(to: up) }
        }
        monitor.start(queue: DispatchQueue(label: "com.mrrockysl.muro.sync.network"))
        network = monitor
    }

    private func networkChanged(to up: Bool) {
        guard up != online else { return }
        online = up
        refreshStatus()
        // Back online: whatever could not go out while it was down goes now.
        if up, isOn { scheduleRound(after: 2) }
    }

    // MARK: - Kept on this Mac

    private func loadState() -> SyncState? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        // One that cannot be read means joining again, which never deletes.
        return try? SyncCoding.decoder().decode(SyncState.self, from: data)
    }

    private func loadOwn() -> [String: OwnWallpaper] {
        guard let data = try? Data(contentsOf: ownURL),
              let saved = try? SyncCoding.decoder().decode([String: OwnWallpaper].self, from: data)
        else { return [:] }
        return saved
    }

    private func saveOwn() {
        try? FileManager.default.createDirectory(at: syncDirectory, withIntermediateDirectories: true)
        if let data = try? SyncCoding.encoder().encode(ownSent) {
            try? data.write(to: ownURL, options: .atomic)
        }
    }

    private func saveState() {
        guard let state else { return }
        try? FileManager.default.createDirectory(at: syncDirectory, withIntermediateDirectories: true)
        if let data = try? SyncCoding.encoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    /// A copy of what a round is about to take away or write over: the
    /// library list, playlists, automations, the engine settings and the
    /// likes. The last ten are kept. Nothing in Muro shows them; they are
    /// there to put things right by hand if sync ever gets something wrong.
    private func backUp() {
        let manager = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = backupsURL.appendingPathComponent(formatter.string(from: Date()), isDirectory: true)
        guard (try? manager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        for name in ["library.json", "playlists.json", "automations.json", "config.json"] {
            let source = store.root.appendingPathComponent(name)
            if manager.fileExists(atPath: source.path) {
                try? manager.copyItem(at: source, to: folder.appendingPathComponent(name))
            }
        }
        var preferences: [String: SyncValue] = currentSettings()
        preferences["likedIDs"] = .array(store.likedIDs.sorted().map { .string($0) })
        preferences["interactiveLibraryIDs"] = .array(store.interactiveLibraryIDs.sorted().map { .string($0) })
        preferences["staticLibraryIDs"] = .array(downloadedStaticIDs().sorted().map { .string($0) })
        if let data = try? SyncCoding.encoder().encode(preferences) {
            try? data.write(to: folder.appendingPathComponent("preferences.json"), options: .atomic)
        }
        let kept = ((try? manager.contentsOfDirectory(atPath: backupsURL.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
        for old in kept.dropLast(10) {
            try? manager.removeItem(at: backupsURL.appendingPathComponent(old, isDirectory: true))
        }
    }

    private func saveBookmark(_ url: URL) {
        let data = (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        defaults.set(data, forKey: Key.bookmark)
        defaults.set(url.path, forKey: Key.path)
    }

    private func resolveFolder() -> URL? {
        if let data = defaults.data(forKey: Key.bookmark) {
            var stale = false
            let url = (try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale))
                ?? (try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale))
            if let url {
                if accessing == nil, url.startAccessingSecurityScopedResource() { accessing = url }
                if stale { saveBookmark(url) }
                return url
            }
        }
        return defaults.string(forKey: Key.path).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    // MARK: - Joining

    private func joinInfo(_ folder: URL, _ files: [SyncMacFile]) -> JoinInfo {
        let preview = SyncEngine.round(
            snapshot: makeSnapshot(), state: nil, remote: files,
            me: macID, name: SyncIdentity.macName(), muroVersion: AppStore.appVersion, now: Date()
        )
        // What the combined Library has that this Mac does not, by the rules
        // of "On your other Macs": the card's choice is about these. Not what
        // the round would fetch, which went wrong two ways (found in testing,
        // 2026-11-28): this Mac's own videos are in its list only once they
        // are in the folder, so joining a folder it synced with before
        // counted them as downloads; and with "Only when this Mac plays
        // them" its list already holds the ones it never brought in, so
        // Change counted nothing and the card hid its choice.
        let removedHere = Set(defaults.stringArray(forKey: Key.notHere) ?? [])
        var downloads = 0
        var stills = 0
        var interactive = 0
        var bytes: Int64 = 0
        for (key, record) in preview.state.applied where !record.deleted {
            guard let (kind, id) = SyncKey.split(key), kind == .library, let value = record.value,
                  !AppleAerials.isAppleID(id), !removedHere.contains(id) else { continue }
            if let item = store.item(id: id) {
                if item.isDownloaded { continue }
                downloads += 1
                if item.isStatic { stills += 1 } else if item.isInteractive { interactive += 1 }
                bytes += item.sizeBytes
            } else if let own = Self.own(in: value), SyncOwnFiles.isUsable(own, id: id) {
                // The same video added here before the Macs synced.
                if let print = own.sourceFingerprint,
                   store.manifest.wallpapers.contains(where: { $0.sourceFingerprint == print }) { continue }
                downloads += 1
                if HostedStatics.isStatic(id) { stills += 1 } else if own.isInteractive { interactive += 1 }
                bytes += own.totalBytes
            }
        }
        let others = files.filter { $0.mac != macID }
        let names = others.isEmpty ? [L("This Mac, before")] : others.map(\.name).sorted()
        // The time belongs to the Macs the card names. Taken from every file,
        // this Mac's own included, it read "last synced a minute ago" for a
        // folder whose other Mac had not synced in days.
        let named = others.isEmpty ? files : others
        return JoinInfo(
            folder: folder,
            macNames: names,
            lastWritten: named.map(\.written).max(),
            downloads: downloads,
            stills: stills,
            interactive: interactive,
            bytes: bytes
        )
    }

    // MARK: - Words

    var subtitle: String {
        switch status {
        case .off: return L("Keep Muro the same on all your Macs")
        case .starting: return L("Getting ready")
        case .synced(let date): return Self.syncedText(date)
        case .syncing(let done, let total, let fraction):
            let percent = fraction.map { " \(Int(($0 * 100).rounded()))%" } ?? ""
            return L("Syncing %@ of %@", min(done + 1, total), total) + percent
        case .waiting(let cloud): return L("Waiting for %@ to download your files", cloud)
        case .missing(let cloud):
            return cloud.map { L("The Muro Sync folder is missing. Is %@ running?", $0) }
                ?? L("The Muro Sync folder is missing.")
        case .newerMuro: return L("Muro on another Mac is newer. Update Muro to keep syncing.")
        case .noSpace(let needed):
            return SyncOwnFiles.TransferError.notEnoughSpace(needed: needed, available: 0).localizedDescription
        case .cloudFull(let cloud):
            return L("%@ is full, so your other Macs cannot get changes from this Mac.", cloud)
        case .cloudStuck(let cloud):
            return L("%@ cannot upload this Mac's changes. Check that it is not full and that this Mac is online.", cloud)
        case .notUploading(let cloud, let reason): return L("%@ could not upload: %@", cloud, reason)
        case .offline: return L("This Mac is offline. Muro syncs as soon as it is back.")
        case .cloudSlow(let cloud): return L("Waiting for %@ to upload this Mac's changes.", cloud)
        case .failed(let reason): return L("Could not sync: %@", reason)
        }
    }

    var subtitleIsProblem: Bool {
        switch status {
        case .missing, .newerMuro, .noSpace, .cloudFull, .cloudStuck, .notUploading,
             .offline, .cloudSlow, .failed:
            return true
        default: return false
        }
    }

    static func syncedText(_ date: Date, now: Date = Date()) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return L("Synced just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Localization.shared.locale
        return L("Synced %@", formatter.localizedString(for: date, relativeTo: now))
    }

    var macsSubtitle: String {
        otherMacs.isEmpty
            ? L("Only this Mac so far")
            : L("This Mac and %@", ListFormatter.localizedString(byJoining: otherMacs))
    }

    var macsCount: String {
        otherMacs.isEmpty ? L("1 Mac") : LN("%@ Macs", otherMacs.count + 1)
    }

    /// The name of the cloud a folder is in, or the folder above it.
    static func cloudName(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path.contains("/Library/Mobile Documents/com~apple~CloudDocs") { return "iCloud Drive" }
        if let provider = cloudStorageProvider(path) { return provider.name }
        return url.deletingLastPathComponent().lastPathComponent
    }

    /// The folder the way the person knows it: "iCloud Drive › Muro Sync".
    static func label(for url: URL) -> String {
        let parts = url.standardizedFileURL.pathComponents
        if let index = parts.firstIndex(of: "com~apple~CloudDocs"), index > 0, parts[index - 1] == "Mobile Documents" {
            return (["iCloud Drive"] + parts[(index + 1)...]).joined(separator: " › ")
        }
        if let index = parts.firstIndex(of: "CloudStorage"), index + 1 < parts.count,
           let provider = cloudStorageProvider(url.standardizedFileURL.path) {
            return ([provider.name] + parts[(index + 2)...]).joined(separator: " › ")
        }
        return DownloadFolderController.displayPath(url)
    }

    private static func cloudStorageProvider(_ path: String) -> (name: String, folder: String)? {
        guard let range = path.range(of: "/Library/CloudStorage/") else { return nil }
        let folder = path[range.upperBound...].split(separator: "/").first.map(String.init) ?? ""
        if folder.hasPrefix("GoogleDrive") { return ("Google Drive", folder) }
        if folder.hasPrefix("Dropbox") { return ("Dropbox", folder) }
        if folder.hasPrefix("OneDrive") { return ("OneDrive", folder) }
        if folder.hasPrefix("Box") { return ("Box", folder) }
        return (folder.components(separatedBy: "-").first ?? folder, folder)
    }
}
