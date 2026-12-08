import Foundation
import MuroKit

/// Playlists and what is on this Mac.
///
/// A playlist can hold a wallpaper that is not here any more: one of Apple's
/// aerials macOS deleted for space, one whose file was deleted outside Muro,
/// one taken off this Mac with cloud sync on. A step used to pick it all the
/// same, nothing went up, and nobody was told, so a playlist of five with
/// three gone went back and forth between two (a Discord report, November
/// 2026). Now a playlist goes past it, its card says so, and Muro keeps its
/// own copy of the aerials a playlist or an automation uses.
extension AppStore {
    /// Whether a playlist's step can put this wallpaper on a place now. The
    /// same paths `setWallpaper` and `performScheduledStep` take, asked
    /// before the step instead of failing inside it.
    func canShowInSchedule(_ id: String, on place: SchedulePlace) -> Bool {
        // Sync brings it here first, when this Mac keeps only what it plays.
        if SyncController.shared.canBringFirst(id) { return true }
        guard let item = item(id: id) else { return false }
        if AppleAerials.isMacOSOnly(id) { return place == .desktop }
        if item.isInteractive, place != .desktop { return false }
        guard item.local != nil else {
            // On the desktop a still picture or another colour of a live
            // wallpaper is fetched first, then shown.
            return place == .desktop && item.remote != nil && (item.isStatic || colorFamily(of: id) != nil)
        }
        return missingVideo(item) == nil
    }

    /// The wallpapers in a playlist that are not on this Mac, so the playlist
    /// leaves them out.
    func notHere(in playlist: Playlist) -> [String] {
        playlist.wallpaperIDs.filter { !isHere($0) }
    }

    /// Whether a wallpaper's files are on this Mac, or come by themselves.
    func isHere(_ id: String) -> Bool {
        if SyncController.shared.canBringFirst(id) { return true }
        guard let item = item(id: id) else { return false }
        if AppleAerials.isMacOSOnly(id) { return true }
        return item.local != nil && missingVideo(item) == nil
    }

    /// Whether Download can bring a wallpaper back: from Muro's server, from
    /// Apple, or from the sync folder. Not a video of the person's own whose
    /// file is gone.
    func canDownloadAgain(_ id: String) -> Bool {
        item(id: id)?.remote != nil || SyncController.shared.canBring(id)
    }

    /// Asks Apple how big an aerial is, so the question can say it.
    func askAerialSize(_ id: String) {
        guard let aerial = AppleAerials.cachedAerials(libraryRoot: root)?.first(where: { $0.id == id }) else { return }
        AppleAerialFetcher.shared.ensureSize(for: aerial)
    }

    /// Brings back what a playlist is missing, the Download on its card.
    func downloadAgain(_ ids: [String]) {
        for id in ids {
            guard let item = item(id: id), item.remote != nil else {
                SyncController.shared.bringHere(id)
                continue
            }
            // Its entry is here and its file is not, so Download would take
            // it for one already here. The entry goes, the playlist and the
            // likes keep the wallpaper, and the download puts it back.
            if let entry = item.local, !item.isStatic, !AppleAerials.isAppleID(id), missingVideo(item) != nil {
                if let updated = try? LibraryWriter.update(root: root, { fresh in
                    fresh.wallpapers.removeAll { $0.id == entry.id }
                }) { manifest = updated }
            }
            if let again = self.item(id: id) { download(again) }
        }
    }

    // MARK: - Apple's aerials in playlists and automations

    /// Muro's own copy of every aerial a playlist or an automation uses, made
    /// while macOS still has it. macOS deletes its copies when it wants the
    /// space, and the playlist then lost the wallpaper without a word.
    ///
    /// Beside macOS's copy on the same disk it is a clone, so it takes no
    /// space until macOS deletes its own. It counts as one of the person's
    /// downloads from the Apple section, and Clear keeps it while a schedule
    /// uses it.
    func keepScheduledAerials() {
        guard !keepingAerials else { return }
        let used = scheduledWallpaperIDs.filter { AppleAerials.isAppleID($0) && !AppleAerials.isMacOSOnly($0) }
        guard !used.isEmpty else { return }
        let keep = (AppleAerials.cachedAerials(libraryRoot: root) ?? []).filter {
            used.contains($0.id) && $0.kind == .video && !$0.hasMuroCopy
                && FileManager.default.fileExists(atPath: $0.applePath)
        }
        guard !keep.isEmpty else { return }
        keepingAerials = true
        Task {
            let kept = await Task.detached(priority: .utility) {
                keep.filter { (try? AppleAerials.keepCopy(of: $0.applePath, at: $0.cachePath)) == true }.count
            }.value
            keepingAerials = false
            if kept > 0 { finishedAppleAerialChange() }
        }
    }
}
