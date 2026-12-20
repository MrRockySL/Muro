import Foundation
import CryptoKit

// Cloud sync, the person's own live wallpapers.
//
// A video the person imported, an interactive wallpaper or a picture they
// added, exists only on their Mac, so another Mac cannot download it from
// Muro's server. Its files go into the cloud folder instead:
//
//   Muro Sync/
//     Live Wallpapers/<id>.mov  <id>-p720.mov  <id>.jpg
//     Interactive/<id>/...      an interactive wallpaper's whole folder
//     Pictures/<id>/<picture>   a static wallpaper's picture (its card is
//                               in Live Wallpapers, like a video's)
//
// Each file is copied under a temporary name and renamed once it is whole, and
// a Mac lists the wallpaper in its own file only after that, so another Mac
// never takes half a video. The list holds every file's size and SHA-256. A
// copy that does not match is thrown away and tried again later: a cloud app
// that has not finished bringing a file down is the usual reason.

/// One of the person's own live wallpapers, as its record in a Mac file
/// carries it: what its library entry needs, and its files.
public struct OwnWallpaper: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        /// Where the file lives in the library, like "Masters/<id>.mov".
        public var path: String
        public var size: Int64
        public var sha256: String

        public init(path: String, size: Int64, sha256: String) {
            self.path = path
            self.size = size
            self.sha256 = sha256
        }
    }

    public var title: String
    /// As in library.json: "Masters/<id>.mov", or an interactive one's page.
    public var file: String
    public var thumbnail: String
    public var previewFile: String?
    public var width: Int
    public var height: Int
    public var fps: Double
    public var duration: Double
    public var sizeBytes: Int64
    public var hasSound: Bool?
    public var dateAdded: Date
    /// The file it was made from, so the same video added on two Macs before
    /// they synced is not shown twice.
    public var sourceFingerprint: String?
    public var files: [File]

    public init(
        title: String, file: String, thumbnail: String, previewFile: String?,
        width: Int, height: Int, fps: Double, duration: Double, sizeBytes: Int64,
        hasSound: Bool?, dateAdded: Date, sourceFingerprint: String? = nil, files: [File]
    ) {
        self.title = title
        self.file = file
        self.thumbnail = thumbnail
        self.previewFile = previewFile
        self.width = width
        self.height = height
        self.fps = fps
        self.duration = duration
        self.sizeBytes = sizeBytes
        self.hasSound = hasSound
        self.dateAdded = dateAdded
        self.sourceFingerprint = sourceFingerprint
        self.files = files
    }

    public var isInteractive: Bool {
        let name = file.lowercased()
        return name.hasSuffix(".html") || name.hasSuffix(".htm")
    }

    /// What another Mac copies to take it home.
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Its entry in library.json on a Mac that takes it. A preview or picture
    /// that did not travel is left out, so nothing points at a missing file.
    public func entry(id: String, pauseAfterSeconds: Int? = nil) -> WallpaperEntry {
        let paths = Set(files.map(\.path))
        return WallpaperEntry(
            id: id, title: title, category: importedVideoCategory, file: file,
            previewFile: previewFile.flatMap { paths.contains($0) ? $0 : nil },
            thumbnail: thumbnail, width: width, height: height, fps: fps,
            duration: duration, sizeBytes: sizeBytes, dateAdded: dateAdded,
            pauseAfterSeconds: pauseAfterSeconds, sourceFingerprint: sourceFingerprint,
            hasSound: hasSound
        )
    }
}

public enum SyncOwnFiles {
    public static let videosFolderName = "Live Wallpapers"
    public static let interactiveFolderName = InteractiveWallpapers.folderName
    public static let picturesFolderName = OwnStatics.folderName
    static let partialSuffix = ".muro-partial"
    /// Room left free on this Mac after a copy, so a sync never fills a disk.
    static let spareSpace: Int64 = 512 * 1024 * 1024

    public enum TransferError: LocalizedError, Equatable {
        /// A file is not in the folder yet.
        case notReady
        /// A copy did not match its record, so it was thrown away.
        case changedOnTheWay
        case notEnoughSpace(needed: Int64, available: Int64)
        /// The record names files Muro does not write, so none is taken.
        case unusable
        /// One of this Mac's own files is not there to send.
        case missingHere

        /// Only running out of space is told to the person, in Settings. The
        /// rest are waited out or written to the log.
        public var errorDescription: String? {
            switch self {
            case .notEnoughSpace(let needed, _):
                return L("There is not enough space on this Mac for your own live wallpapers. They need %@.",
                         ByteCountFormatter.string(fromByteCount: needed, countStyle: .file))
            case .notReady: return "A file is not in the sync folder yet."
            case .changedOnTheWay: return "A copied file did not match its record."
            case .unusable: return "The record names files Muro does not write."
            case .missingHere: return "A file of this Mac's own is missing."
            }
        }
    }

    /// Whether `entry` is one of the person's own, a video, an interactive
    /// wallpaper or a picture they added, that syncs through the folder.
    public static func isOwn(_ entry: WallpaperEntry) -> Bool {
        entry.category == importedVideoCategory && !entry.file.hasPrefix("/") && isSafeID(entry.id)
            && isAllowed(entry.file, id: entry.id, interactive: entry.isInteractive)
    }

    /// Ids are file names in the folder, so only plain ones are used.
    static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64
            && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }

    /// Whether a path a record names is one Muro writes for `id`. Nothing a
    /// record says can put a file anywhere else in the library.
    static func isAllowed(_ path: String, id: String, interactive: Bool) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return false
        }
        if path == "Thumbnails/\(id).jpg" { return true }
        if interactive {
            return parts.count >= 3 && parts[0] == interactiveFolderName && parts[1] == id
                && !parts.contains(where: { $0.hasPrefix(".") })
        }
        return path == "Masters/\(id).mov" || path == "Previews/\(id)-p720.mov"
            || OwnStatics.isPicturePath(path, id: id)
    }

    /// Whether a record can be taken as it is.
    public static func isUsable(_ own: OwnWallpaper, id: String) -> Bool {
        guard isSafeID(id), !own.files.isEmpty, own.thumbnail == "Thumbnails/\(id).jpg" else { return false }
        let paths = own.files.map(\.path)
        guard Set(paths).count == paths.count, paths.contains(own.file),
              paths.allSatisfy({ isAllowed($0, id: id, interactive: own.isInteractive) }),
              isAllowed(own.file, id: id, interactive: own.isInteractive)
        else { return false }
        if let preview = own.previewFile, preview != "Previews/\(id)-p720.mov" { return false }
        return own.files.allSatisfy { $0.size >= 0 && $0.sha256.count == 64 }
    }

    /// Where a library file sits in the Muro Sync folder.
    static func folderPath(_ libraryPath: String) -> String {
        if libraryPath.hasPrefix(interactiveFolderName + "/") || libraryPath.hasPrefix(picturesFolderName + "/") {
            return libraryPath
        }
        return videosFolderName + "/" + (libraryPath as NSString).lastPathComponent
    }

    /// Where a library file of one of the person's own sits in a Muro Sync
    /// folder, such as its picture, for a card of one not on this Mac.
    public static func folderURL(_ libraryPath: String, in folder: URL) -> URL {
        folder.appendingPathComponent(folderPath(libraryPath))
    }

    // MARK: - Sending

    /// The files of one of the person's own in the library: a video's master,
    /// preview and picture, or every file in an interactive one's folder and
    /// its picture. A picture or preview that is not there is left out.
    static func libraryFiles(of entry: WallpaperEntry, library: URL) throws -> [String] {
        let manager = FileManager.default
        var paths: [String] = []
        if entry.isInteractive {
            let home = library.appendingPathComponent(interactiveFolderName, isDirectory: true)
                .appendingPathComponent(entry.id, isDirectory: true)
            guard let walker = manager.enumerator(
                at: home, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { throw TransferError.missingHere }
            let base = home.resolvingSymlinksInPath().standardizedFileURL.pathComponents.count
            for case let url as URL in walker {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let relative = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.dropFirst(base)
                let path = ([interactiveFolderName, entry.id] + relative).joined(separator: "/")
                if isAllowed(path, id: entry.id, interactive: true) { paths.append(path) }
            }
            guard paths.contains(entry.file) else { throw TransferError.missingHere }
        } else {
            guard manager.fileExists(atPath: resolveLibraryFile(entry.file, root: library).path) else {
                throw TransferError.missingHere
            }
            paths.append(entry.file)
            if let preview = entry.previewFile,
               manager.fileExists(atPath: resolveLibraryFile(preview, root: library).path) {
                paths.append(preview)
            }
        }
        if manager.fileExists(atPath: resolveLibraryFile(entry.thumbnail, root: library).path) {
            paths.append(entry.thumbnail)
        }
        return paths.sorted()
    }

    /// Whether what a record names is still exactly what this Mac holds: the
    /// same files, each the size it was when it went up.
    ///
    /// Muro writes an imported video once under an id of its own and never
    /// changes it, so the size is enough to tell one file from another. Used
    /// to find a wallpaper already sitting in the folder instead of sending
    /// every one of them again.
    public static func matchesLibrary(
        _ own: OwnWallpaper, entry: WallpaperEntry, library: URL
    ) -> Bool {
        guard let paths = try? libraryFiles(of: entry, library: library),
              Set(paths) == Set(own.files.map(\.path))
        else { return false }
        let manager = FileManager.default
        for file in own.files {
            let url = resolveLibraryFile(file.path, root: library)
            let size = ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
            if size != file.size { return false }
        }
        return true
    }

    /// Copies one of the person's own into the folder, and returns the record
    /// that lists its files. Blocking: call off the main thread.
    public static func send(
        _ entry: WallpaperEntry, library: URL, to folder: URL,
        progress: (Double) -> Void = { _ in }
    ) throws -> OwnWallpaper {
        guard isOwn(entry) else { throw TransferError.unusable }
        let paths = try libraryFiles(of: entry, library: library)
        let manager = FileManager.default
        let sizes = paths.map { path -> Int64 in
            let url = resolveLibraryFile(path, root: library)
            return ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        let total = max(1, sizes.reduce(0, +))
        var sent: Int64 = 0
        var files: [OwnWallpaper.File] = []
        // An interactive one's folder is gathered under a temporary name and
        // renamed whole, like a single file.
        let gathering = entry.isInteractive
            ? folder.appendingPathComponent(interactiveFolderName, isDirectory: true)
                .appendingPathComponent("." + entry.id + partialSuffix, isDirectory: true)
            : nil
        if let gathering { try? manager.removeItem(at: gathering) }
        do {
            for (path, size) in zip(paths, sizes) {
                let source = resolveLibraryFile(path, root: library)
                let target = folder.appendingPathComponent(folderPath(path))
                let hash: String
                if let gathering, path.hasPrefix(interactiveFolderName + "/") {
                    let relative = path.split(separator: "/").dropFirst(2).joined(separator: "/")
                    hash = try copy(source, to: gathering.appendingPathComponent(relative)) { bytes in
                        progress(Double(sent + bytes) / Double(total))
                    }
                } else {
                    let temporary = partial(for: target)
                    hash = try copy(source, to: temporary) { bytes in
                        progress(Double(sent + bytes) / Double(total))
                    }
                    try placeInCloud(temporary, at: target)
                }
                files.append(OwnWallpaper.File(path: path, size: size, sha256: hash))
                sent += size
            }
            if let gathering {
                let home = folder.appendingPathComponent(interactiveFolderName, isDirectory: true)
                    .appendingPathComponent(entry.id, isDirectory: true)
                try placeInCloud(gathering, at: home)
            }
        } catch {
            if let gathering { try? manager.removeItem(at: gathering) }
            throw error
        }
        return OwnWallpaper(
            title: entry.title, file: entry.file, thumbnail: entry.thumbnail,
            previewFile: entry.previewFile.flatMap { paths.contains($0) ? $0 : nil },
            width: entry.width, height: entry.height, fps: entry.fps, duration: entry.duration,
            sizeBytes: entry.sizeBytes, hasSound: entry.hasSound,
            dateAdded: SyncCoding.stamp(entry.dateAdded), sourceFingerprint: entry.sourceFingerprint,
            files: files
        )
    }

    // MARK: - Taking home

    public enum Arrival: Equatable {
        case ready
        /// Some file is not in the folder yet, or not whole.
        case notYet
    }

    /// Whether every file of a record is in the folder, by name and size. A
    /// file the cloud keeps online only counts: reading it brings it down.
    public static func arrival(of own: OwnWallpaper, in folder: URL) -> Arrival {
        let manager = FileManager.default
        for file in own.files {
            let url = folder.appendingPathComponent(folderPath(file.path))
            let size = ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
            if size == file.size { continue }
            // iCloud's older stand-in for a file it has not brought down.
            let standIn = url.deletingLastPathComponent()
                .appendingPathComponent("." + url.lastPathComponent + ".icloud")
            if manager.fileExists(atPath: standIn.path) {
                try? manager.startDownloadingUbiquitousItem(at: url)
            }
            return .notYet
        }
        return .ready
    }

    /// Copies one of the person's own from the folder into the library, checks
    /// every file against the record, and adds it to library.json. Nothing is
    /// left behind when any file fails. Blocking: call off the main thread.
    @discardableResult
    public static func receive(
        _ own: OwnWallpaper, id: String, from folder: URL, library: URL,
        pauseAfterSeconds: Int? = nil,
        progress: (Double) -> Void = { _ in },
        freeSpace: (URL) -> Int64? = SyncOwnFiles.freeSpace
    ) throws -> WallpaperEntry {
        guard isUsable(own, id: id) else { throw TransferError.unusable }
        guard arrival(of: own, in: folder) == .ready else { throw TransferError.notReady }
        let manager = FileManager.default
        let needed = own.totalBytes
        if let available = freeSpace(DownloadFolder.mastersURL(root: library)), needed + spareSpace > available {
            throw TransferError.notEnoughSpace(needed: needed, available: available)
        }

        let interactiveHome = library.appendingPathComponent(interactiveFolderName, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        let gathering = own.isInteractive
            ? interactiveHome.deletingLastPathComponent()
                .appendingPathComponent("." + id + partialSuffix, isDirectory: true)
            : nil
        var waiting: [(temporary: URL, final: URL)] = []
        func cleanUp() {
            if let gathering { try? manager.removeItem(at: gathering) }
            for item in waiting { try? manager.removeItem(at: item.temporary) }
        }
        if let gathering { try? manager.removeItem(at: gathering) }
        let total = max(1, needed)
        var copied: Int64 = 0
        do {
            for file in own.files {
                let source = folder.appendingPathComponent(folderPath(file.path))
                let temporary: URL
                if let gathering, file.path.hasPrefix(interactiveFolderName + "/") {
                    let relative = file.path.split(separator: "/").dropFirst(2).joined(separator: "/")
                    temporary = gathering.appendingPathComponent(relative)
                } else {
                    let final = library.appendingPathComponent(file.path)
                    temporary = partial(for: final)
                    waiting.append((temporary, final))
                }
                let hash = try readFromCloud(source) { readable in
                    try copy(readable, to: temporary) { bytes in
                        progress(Double(copied + bytes) / Double(total))
                    }
                }
                let size = ((try? manager.attributesOfItem(atPath: temporary.path))?[.size] as? NSNumber)?.int64Value
                guard hash == file.sha256, size == file.size else { throw TransferError.changedOnTheWay }
                copied += file.size
            }
            // Every file is whole and checked: into place.
            if let gathering {
                if manager.fileExists(atPath: interactiveHome.path) { try manager.removeItem(at: interactiveHome) }
                try manager.moveItem(at: gathering, to: interactiveHome)
            }
            for item in waiting {
                if manager.fileExists(atPath: item.final.path) {
                    _ = try manager.replaceItemAt(item.final, withItemAt: item.temporary)
                } else {
                    try manager.moveItem(at: item.temporary, to: item.final)
                }
            }
        } catch {
            cleanUp()
            throw error
        }

        let entry = own.entry(id: id, pauseAfterSeconds: pauseAfterSeconds)
        try LibraryWriter.update(root: library) { manifest in
            if let index = manifest.wallpapers.firstIndex(where: { $0.id == id }) {
                manifest.wallpapers[index] = entry
            } else {
                manifest.wallpapers.append(entry)
            }
        }
        return entry
    }

    // MARK: - Removing

    /// Takes one of the person's own out of the folder, once it is deleted.
    public static func remove(id: String, from folder: URL) {
        guard isSafeID(id) else { return }
        let videos = folder.appendingPathComponent(videosFolderName, isDirectory: true)
        for name in ["\(id).mov", "\(id)-p720.mov", "\(id).jpg"] {
            deleteInCloud(videos.appendingPathComponent(name))
        }
        deleteInCloud(folder.appendingPathComponent(interactiveFolderName, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true))
        deleteInCloud(folder.appendingPathComponent(picturesFolderName, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true))
    }

    /// The ids that have files in the folder.
    public static func idsInFolder(_ folder: URL) -> Set<String> {
        let manager = FileManager.default
        var ids = Set<String>()
        let videos = folder.appendingPathComponent(videosFolderName, isDirectory: true)
        for name in (try? manager.contentsOfDirectory(atPath: videos.path)) ?? [] where !name.hasPrefix(".") {
            let id = name.hasSuffix("-p720.mov")
                ? String(name.dropLast("-p720.mov".count))
                : (name as NSString).deletingPathExtension
            if isSafeID(id) { ids.insert(id) }
        }
        for folderName in [interactiveFolderName, picturesFolderName] {
            let kept = folder.appendingPathComponent(folderName, isDirectory: true)
            for name in (try? manager.contentsOfDirectory(atPath: kept.path)) ?? []
            where !name.hasPrefix(".") && isSafeID(name) {
                ids.insert(name)
            }
        }
        return ids
    }

    // MARK: - Files

    /// Free space where the videos are kept, links followed.
    public static func freeSpace(_ url: URL) -> Int64? {
        let values = try? url.resolvingSymlinksInPath()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// The temporary name a file is written under beside its final place. It
    /// starts with a dot, which the library's sweep and the folder listing
    /// both pass over.
    static func partial(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + partialSuffix)
    }

    /// Copies a file, hashing it on the way. Returns its SHA-256.
    static func copy(_ source: URL, to target: URL, progress: (Int64) -> Void) throws -> String {
        let manager = FileManager.default
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? manager.removeItem(at: target)
        guard manager.createFile(atPath: target.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path])
        }
        var hasher = SHA256()
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var copied: Int64 = 0
            while let chunk = try input.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
                try output.write(contentsOf: chunk)
                copied += Int64(chunk.count)
                progress(copied)
            }
        } catch {
            try? manager.removeItem(at: target)
            throw error
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a file in the cloud folder the way the cloud apps expect, which
    /// also brings down a file kept online only.
    static func readFromCloud<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var result: Result<T, Error>?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: [.withoutChanges], error: &coordinationError
        ) { readable in
            result = Result { try body(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw TransferError.notReady }
        return try result.get()
    }

    /// Renames a whole file or folder into its place in the cloud folder,
    /// through the coordinator the cloud apps listen to.
    static func placeInCloud(_ temporary: URL, at target: URL) throws {
        let manager = FileManager.default
        var moveError: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: target, options: [.forReplacing], error: &coordinationError
        ) { url in
            do {
                if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
                try manager.moveItem(at: temporary, to: url)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError {
            try? manager.removeItem(at: temporary)
            throw error
        }
    }

    static func deleteInCloud(_ url: URL) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return }
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: [.forDeleting], error: &coordinationError
        ) { target in
            try? manager.removeItem(at: target)
        }
    }
}
