import Combine
import Foundation
import MuroKit

/// Most Loved in the app (owner, 2026-12-09): every heart counts once,
/// everyone sees the same numbers, and Home has a row of the twenty most
/// loved live wallpapers (`MostLoved`, `HeartLedger`).
///
/// A heart goes to the server a couple of seconds after it is given, a few
/// together, and waits on this Mac while the server cannot be reached. The
/// counts come back as `likes.json` beside catalog.json, read at the same
/// moments as the catalog. The order of Home's row and of Explore's Most
/// Loved sort changes only when a list is read, never under the pointer;
/// a number changes the moment its heart is given.
///
/// The hearts from before Most Loved are sent once, so the numbers start
/// with every heart already given, as each Muro updates.
///
/// With cloud sync on, the person's Macs share one id (`heartsID`, synced
/// like a setting), so a heart given on two of them counts once.
///
/// `defaults write com.mrrockysl.muro sendHearts -bool false` stops the
/// sending (SECURITY.md); the numbers still show.
extension AppStore {

    // MARK: - Who

    /// The random id this Muro sends its hearts with, made the first time it
    /// is needed. Nothing else about the person goes with it.
    var heartsID: String {
        if let saved = UserDefaults.standard.string(forKey: "heartsID"), MostLoved.isID(saved) { return saved }
        let made = MostLoved.newID()
        UserDefaults.standard.set(made, forKey: "heartsID")
        return made
    }

    /// Cloud sync brought the id the person's other Macs use. The hearts of
    /// this one move to it on the server, a heart both gave counted once.
    func adoptHeartsID(_ shared: String) {
        guard MostLoved.isID(shared) else { return }
        let own = heartsID
        guard shared != own else { return }
        UserDefaults.standard.set(shared, forKey: "heartsID")
        heartLedger.merge(from: own, liked: Set(likedIDs.filter(countsHearts)))
        saveHeartLedger()
        objectWillChange.send()
        sendHeartsSoon(after: 1)
    }

    private var sendsHearts: Bool {
        UserDefaults.standard.object(forKey: "sendHearts") as? Bool ?? true
    }

    // MARK: - Which hearts count

    /// Whether a heart on this id counts in Most Loved: Muro's own live
    /// wallpapers, their colours, day and night pairs (once, under the day
    /// one), statics and Muro's interactive wallpapers. Never the person's
    /// own videos, pictures or interactive wallpapers, or Apple's.
    func countsHearts(_ id: String) -> Bool {
        guard MostLoved.isCountable(id), !AppleAerials.isAppleID(id), !OwnStatics.isOwnID(id) else { return false }
        if HostedStatics.isStatic(id) || HostedColors.isColor(id) || HostedDayNight.isDayNight(id) { return true }
        if id.hasPrefix("interactive-") { return InteractiveWallpapers.isBuiltIn(id) }
        // A bare id is a catalog live wallpaper, or one of the person's own
        // videos or interactive wallpapers, which are in the library with
        // their own category or kind.
        if let entry = manifest.wallpapers.first(where: { $0.id == id }) {
            return entry.category != importedVideoCategory && !entry.isInteractive
        }
        return true
    }

    /// Hearts on a wallpaper from everyone, as this Muro shows them; nil for
    /// one that is not counted, or before any list has been read.
    func heartCount(for item: WallpaperItem) -> Int? {
        let id = HostedDayNight.heartID(for: item.id)
        guard let list = mostLovedList, countsHearts(id) else { return nil }
        return heartLedger.count(id, liked: item.liked, in: list)
    }

    // MARK: - Home's row and Explore's order

    /// Home's Most Loved row: the twenty live wallpapers with the most
    /// hearts, in the list's order. Live wallpapers only, like Muro's Pick:
    /// colours, statics and interactive wallpapers stay in their own
    /// sections (owner, 2026-12-01). A day and night pair is one card, its
    /// day one.
    var mostLovedItems: [WallpaperItem] {
        if let cachedMostLovedItems { return cachedMostLovedItems }
        guard let list = mostLovedList else { return [] }
        let pool = newestFirstItems.filter {
            !$0.isPersonalImport && !$0.isColorVariant && !$0.isStatic && !$0.isInteractive
                && !$0.isNightPart && !isHidden($0) && countsHearts($0.id)
        }
        let out = MostLoved.row(pool, by: list.ranking, id: \.id)
        cachedMostLovedItems = out
        return out
    }

    /// Whether Home's row ranks by the last seven days, for its subtitle.
    var mostLovedIsWeekly: Bool { mostLovedList?.rank == .week }

    /// Explore's Most Loved order: the most hearts first, equal ones newest
    /// first.
    func mostLovedOrder(_ items: [WallpaperItem]) -> [WallpaperItem] {
        MostLoved.sorted(items, by: mostLovedList?.all ?? [:], id: \.id)
    }

    // MARK: - Reading the counts

    private var mostLovedListURL: URL? {
        let override = UserDefaults.standard.string(forKey: "likesListURL") ?? ""
        return URL(string: override)
            ?? URL(string: catalogURLString).map(MostLoved.listURL(catalogURL:))
    }

    /// The saved list and queue, then the hearts from before Most Loved.
    /// Runs with every reload of the library, so it does each thing once.
    func loadMostLoved() {
        if !heartLedgerLoaded {
            heartLedgerLoaded = true
            if let data = UserDefaults.standard.data(forKey: "heartLedger"),
               let saved = try? JSONDecoder().decode(HeartLedger.self, from: data) {
                heartLedger = saved
            }
        }
        if mostLovedList == nil, let saved = MostLoved.loadLocalList(root: root) {
            mostLovedList = saved
        }
        if !heartLedger.imported {
            heartLedger.importEarlier(Set(likedIDs.filter(countsHearts)))
            saveHeartLedger()
        }
    }

    /// Reads the counts again. Offline, or with a list that cannot be read,
    /// the last one stays.
    func refreshMostLoved() async {
        guard let url = mostLovedListURL,
              let list = try? await MostLoved.fetchList(from: url)
        else { return }
        let before = heartLedger
        heartLedger.forget(seenIn: list)
        if heartLedger != before { saveHeartLedger() }
        guard list != mostLovedList else { return }
        objectWillChange.send()
        mostLovedList = list
        try? MostLoved.saveLocalList(list, root: root)
    }

    /// With the Dock icon off Muro never becomes the active app, so the
    /// counts were read only at launch: someone who keeps Muro running saw
    /// the same numbers for days. Opening the gallery reads them again. Only
    /// then, never while it stays open, so nothing reorders under the
    /// pointer while someone is looking.
    func watchGalleryForMostLoved() {
        mostLovedWatch = GalleryVisibility.shared.$isHidden
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in
                Task { @MainActor in await self?.refreshMostLoved() }
            }
    }

    // MARK: - Sending

    /// The person gave or took back hearts, here or on another Mac.
    func noteHearts<S: Sequence>(_ ids: S) where S.Element == String {
        var changed = false
        for id in ids where countsHearts(id) {
            heartLedger.note(id, liked: likedIDs.contains(id))
            changed = true
        }
        guard changed else { return }
        saveHeartLedger()
        sendHeartsSoon()
    }

    func saveHeartLedger() {
        if let data = try? JSONEncoder().encode(heartLedger) {
            UserDefaults.standard.set(data, forKey: "heartLedger")
        }
    }

    /// Sends what is waiting after a short pause, so a few quick hearts go
    /// as one request.
    func sendHeartsSoon(after delay: TimeInterval = 2) {
        guard heartLedger.hasWork, sendsHearts else { return }
        heartsTimer?.invalidate()
        heartsTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.sendHearts() }
        }
    }

    /// Everything waiting, one request at a time. A request the server could
    /// not take waits and goes again later, longer each time; one it refused
    /// is dropped rather than sent forever.
    func sendHearts() async {
        guard !heartsSending, sendsHearts else { return }
        heartsSending = true
        defer { heartsSending = false }
        while let request = heartLedger.next() {
            let id = heartsID
            if case .merge(let from) = request, from == id {
                heartLedger.drop(request)
                saveHeartLedger()
                continue
            }
            let status: Int
            let at: Int?
            do {
                let (data, response) = try await URLSession.shared.data(for: MostLoved.request(request, id: id))
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                at = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["at"] as? Int
            } catch {
                status = 0
                at = nil
            }
            if status == 200, let at {
                heartLedger.sent(request, at: at)
                heartsFailures = 0
                saveHeartLedger()
                objectWillChange.send()
            } else if status == 400 || status == 413 {
                heartLedger.drop(request)
                saveHeartLedger()
            } else {
                heartsFailures += 1
                let wait = min(600, 15 * pow(2, Double(min(heartsFailures - 1, 6))))
                sendHeartsSoon(after: wait)
                return
            }
        }
    }
}
