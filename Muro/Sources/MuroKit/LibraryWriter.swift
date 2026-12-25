import Foundation

/// Serialises every read-modify-write of `library.json`.
///
/// Downloads run in parallel, imports run on their own task, and the app also
/// edits the manifest for likes and removals. Each of those used to load the
/// manifest, change it and save it on its own. Two finishing close together
/// both read the same starting point, so the later save silently dropped the
/// other's work: a downloaded wallpaper could vanish from the library while
/// its files sat on disk.
///
/// A lock rather than an actor, deliberately. The importer is synchronous
/// because it is also the `muro-import` command line tool, while the
/// downloader is async. A lock is the one thing both can share, and the
/// critical section is a small file read followed by a small file write.
public enum LibraryWriter {
    private static let lock = NSLock()

    public enum WriteError: LocalizedError {
        /// `library.json` is there and could not be read, so there is no safe
        /// starting point to change. Refusing is the whole point: the entries
        /// that cannot be read are still the only record of what the library
        /// holds, and a save would replace them with nothing.
        case manifestUnreadable

        public var errorDescription: String? {
            switch self {
            case .manifestUnreadable:
                return L("Muro could not read your wallpaper list, so it stopped rather than overwrite it. Your wallpaper files are untouched. The list is library.json in Muro's Application Support folder.")
            }
        }
    }

    /// Reads the manifest from disk, applies `change`, and writes it back,
    /// with no other caller able to interleave. Always work from the manifest
    /// handed to the closure, never from a copy read earlier, since that copy
    /// is exactly what goes stale.
    ///
    /// Throws `WriteError.manifestUnreadable` rather than write over a
    /// `library.json` it could not read. This used to load, apply and save
    /// unconditionally, and `load` answers an undecodable file with an empty
    /// manifest, so one damaged byte plus the next ordinary edit, a like or an
    /// import, replaced the whole listing with nothing and left every file
    /// stranded on disk with no entry pointing at it. One corrupt byte, one
    /// heart tap, entire library gone.
    ///
    /// A library with no manifest at all is a different case and still writes:
    /// that is simply a new library, and refusing there would mean the first
    /// import could never happen.
    @discardableResult
    public static func update(
        root: URL,
        _ change: (inout LibraryManifest) throws -> Void
    ) throws -> LibraryManifest {
        lock.lock()
        defer { lock.unlock() }
        // The in-process lock cannot see another process, and the app and the
        // command line tools share one library, so a file lock covers the case
        // of `muro-import` running while Muro is open. It is released when the
        // descriptor closes, including on a crash, so it cannot go stale.
        let descriptor = openLockFile(root: root)
        defer {
            if descriptor >= 0 {
                flock(descriptor, LOCK_UN)
                close(descriptor)
            }
        }
        if descriptor >= 0 { flock(descriptor, LOCK_EX) }

        // Inside the lock, deliberately: reading the state before taking it
        // would let another writer repair or damage the file in between.
        var manifest: LibraryManifest
        switch LibraryManifest.state(root: root) {
        case .loaded(let existing): manifest = existing
        case .missing: manifest = LibraryManifest()
        case .damaged: throw WriteError.manifestUnreadable
        }
        try change(&manifest)
        try manifest.save(root: root)
        return manifest
    }

    /// Removes wallpapers from the library for good: their entries leave the
    /// manifest, then their files leave the disk. Returns the saved manifest.
    ///
    /// Manifest first, deliberately. If the app dies between the two halves,
    /// this order leaves files that nothing points at, which costs disk space
    /// and is invisible. The other order leaves entries pointing at files
    /// that are gone, which is a broken card in the Library and a wallpaper
    /// that cannot play.
    ///
    /// The files are read from the manifest on disk rather than from the
    /// caller's copy of the entry, so a variant or preview generated since
    /// that copy was made is deleted too instead of being left behind.
    /// Deletes asset files that no manifest entry references, and reports how
    /// many bytes that freed.
    ///
    /// Importing writes the video, thumbnail and preview and appends the
    /// manifest row only at the end, and a download writes its master straight
    /// to its final path. A crash or a quit in between strands files nothing
    /// can reach again: no id anywhere names them, so no delete and no Clear
    /// will ever find them, and they sit there for the life of the library.
    ///
    /// That same ordering is why this cannot simply remove everything
    /// unreferenced. A file with no row yet may be one an import is still
    /// writing, and `muro-import` can be that import, in another process this
    /// one cannot see. A file being written keeps a fresh modification date,
    /// so anything touched within `grace` is spared and only files old enough
    /// to have outlived any plausible transcode are swept.
    ///
    /// The videos are swept only in the library's own `Masters`. A Download
    /// Folder the person chose can be one another Mac keeps its videos in
    /// too, on a shared drive or in a cloud folder. This library.json does not
    /// list those, so they look just like leftovers, and Clear deleted them,
    /// the other Mac's own imports included. Nothing there tells the two
    /// apart, so a real leftover stays as well.
    ///
    /// Runs inside `update` so it reads the manifest under the same lock every
    /// other writer takes, and cannot race a row being appended.
    @discardableResult
    public static func sweepOrphans(root: URL, grace: TimeInterval = 900) throws -> Int64 {
        // Every file is unreferenced when there is nothing to reference it,
        // so a manifest that failed to open reads exactly like a library
        // holding nothing and this would take all of it. Checked before
        // `update`, which would otherwise write an empty manifest over the
        // unreadable one and destroy the only copy of what was in it. A
        // library with no manifest yet is one import old at most and has
        // nothing worth sweeping.
        guard LibraryManifest.loadIfPresent(root: root) != nil else { return 0 }

        let manager = FileManager.default
        var freed: Int64 = 0
        _ = try update(root: root) { manifest in
            let referenced = Set(manifest.wallpapers.flatMap(\.relativeFiles))
            let cutoff = Date().addingTimeInterval(-grace)
            let ownMasters = DownloadFolder.location(root: root) == .builtIn
            for folder in (ownMasters ? ["Masters"] : []) + ["Thumbnails", "Previews"] {
                let directory = root.appendingPathComponent(folder, isDirectory: true)
                guard let names = try? manager.contentsOfDirectory(atPath: directory.path)
                else { continue }
                for name in names where !name.hasPrefix(".") {
                    guard !referenced.contains("\(folder)/\(name)") else { continue }
                    // Apple's aerials that Muro downloaded. They sit beside
                    // the other videos so they follow the Download Folder, and
                    // library.json never lists them, so without this every
                    // Clear would take them. See `AppleAerials.cacheDir`.
                    guard !name.hasPrefix(AppleAerials.idPrefix) else { continue }
                    let url = directory.appendingPathComponent(name)
                    let attributes = try? manager.attributesOfItem(atPath: url.path)
                    if let modified = attributes?[.modificationDate] as? Date, modified > cutoff {
                        continue
                    }
                    let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                    if (try? manager.removeItem(at: url)) != nil { freed += size }
                }
            }
        }
        return freed
    }

    @discardableResult
    public static func delete(ids: Set<String>, root: URL) throws -> LibraryManifest {
        var doomed: [String] = []
        let manifest = try update(root: root) { manifest in
            doomed = manifest.wallpapers
                .filter { ids.contains($0.id) }
                .flatMap(\.relativeFiles)
            manifest.wallpapers.removeAll { ids.contains($0.id) }
        }
        for relative in doomed {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(relative))
        }
        ids.forEach(WallpaperEngineSettings.forget)
        return manifest
    }

    /// Best effort: if the lock file cannot be opened the update still runs,
    /// protected by the in-process lock alone. Losing cross-process safety is
    /// better than refusing to save the user's library.
    private static func openLockFile(root: URL) -> Int32 {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent(".library.lock").path
        return open(path, O_CREAT | O_RDWR, 0o644)
    }
}
