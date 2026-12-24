import Foundation
import CryptoKit
import IOKit
import SystemConfiguration

/// The folder a person syncs through, in their own cloud.
///
/// Muro makes a folder called "Muro Sync" inside the one picked, and works
/// only inside it. Like the Download Folder, a folder Muro did not make is
/// never used: Muro's own carries a hidden marker, and a "Muro Sync" folder
/// without one is refused unless it is empty.
///
/// ```
/// Muro Sync/
///   .muro-sync         the marker
///   Read Me.txt
///   Macs/<mac id>.json one per Mac, written only by that Mac
///   Live Wallpapers/   the person's own videos (`SyncOwnFiles`)
///   Interactive/<id>/  the person's own interactive wallpapers
///   Pictures/<id>/     the person's own static wallpapers
/// ```
///
/// Reads and writes go through `NSFileCoordinator`, which is how iCloud Drive,
/// Google Drive and Dropbox learn that a file is being read or replaced. A
/// read through it also brings down a file the cloud keeps online only.
public enum SyncFolder {
    public static let folderName = "Muro Sync"
    static let markerName = ".muro-sync"
    static let macsName = "Macs"
    static let readMeName = "Read Me.txt"

    public enum FolderError: LocalizedError, Equatable {
        case notAFolder
        case insideLibrary
        case folderInUse
        /// A place Muro may not save in. The top of Google Drive is one: only
        /// My Drive and the shared drives inside it take files, and macOS's
        /// own message named the "Macs" folder Muro was making, which told
        /// the person nothing (found in testing, 2026-11-28).
        case notWritable

        public var errorDescription: String? {
            switch self {
            case .notAFolder:
                return L("That is not a folder Muro can use.")
            case .insideLibrary:
                return L("Pick a folder outside the one Muro uses for its own files.")
            case .folderInUse:
                return L("A folder called %@ is already there and holds other files. Pick another place.", SyncFolder.folderName)
            case .notWritable:
                return L("Muro cannot save files in this folder. Pick another one, like My Drive in Google Drive.")
            }
        }
    }

    /// The Muro Sync folder for a folder the person picked: the one inside
    /// it, or the picked folder itself when that is a Muro Sync folder Muro
    /// made. It is made, with its marker and Read Me, when it is not there.
    ///
    /// `library` is Muro's own folder, which the sync folder may not be in,
    /// and the other way round: Muro clears files out of its own folder. The
    /// same goes for the Download Folder, which `Masters` links to when the
    /// person has moved it: `LibraryWriter.sweepOrphans` in an older Muro
    /// deletes whatever in it no wallpaper refers to, and a Muro Sync folder
    /// inside it would go with the next sweep, from the cloud and every Mac.
    public static func prepare(picked: URL, library: URL) throws -> URL {
        let manager = FileManager.default
        guard isFolder(picked) else { throw FolderError.notAFolder }
        let folder: URL
        if picked.lastPathComponent == folderName, isOurs(picked) {
            folder = picked
        } else {
            folder = picked.appendingPathComponent(folderName, isDirectory: true)
        }
        guard !isInside(folder, library), !isInside(library, folder) else { throw FolderError.insideLibrary }
        let downloads = DownloadFolder.mastersURL(root: library)
        guard !isInside(folder, downloads), !isInside(downloads, folder) else { throw FolderError.insideLibrary }
        if manager.fileExists(atPath: folder.path) {
            guard isFolder(folder), isOurs(folder) || isEmpty(folder) else { throw FolderError.folderInUse }
        }
        do {
            try manager.createDirectory(at: macsURL(folder), withIntermediateDirectories: true)
        } catch where isNoPermission(error) {
            throw FolderError.notWritable
        }
        let marker = folder.appendingPathComponent(markerName)
        if !manager.fileExists(atPath: marker.path) {
            do {
                try Data("Muro".utf8).write(to: marker, options: .atomic)
            } catch where isNoPermission(error) {
                throw FolderError.notWritable
            }
        }
        let readMe = folder.appendingPathComponent(readMeName)
        if !manager.fileExists(atPath: readMe.path) {
            let text = """
            Muro keeps your sync here: your likes, playlists, automations, settings, \
            the list of live wallpapers in your Library, and your own live wallpapers.

            Every Mac that picks this folder in Muro's Settings gets the same Muro. \
            Please do not change or move these files. To stop syncing, turn off \
            Sync with Your Cloud in Muro's Settings.
            """
            try? Data(text.utf8).write(to: readMe, options: .atomic)
        }
        return folder
    }

    /// Whether `url` is a Muro Sync folder Muro made.
    public static func isOurs(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(markerName).path)
    }

    /// Whether the folder is there and still Muro's. A cloud app that is
    /// quit, signed out or not installed any more makes it vanish, and that
    /// must read as "cannot sync right now", never as "everything was
    /// deleted".
    public static func isReachable(_ folder: URL) -> Bool {
        isFolder(folder) && isOurs(folder)
    }

    static func macsURL(_ folder: URL) -> URL {
        folder.appendingPathComponent(macsName, isDirectory: true)
    }

    public static func macFileURL(_ folder: URL, mac: String) -> URL {
        macsURL(folder).appendingPathComponent(mac + ".json")
    }

    /// Every Mac file that could be read, and how many could not.
    ///
    /// A file that cannot be read yet, because it is still arriving or is
    /// kept online only, is skipped this time and read on a later round. An
    /// online-only file is asked for, so it is there next time.
    public static func readMacFiles(_ folder: URL) -> (files: [SyncMacFile], unreadable: Int) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: macsURL(folder).path) else { return ([], 0) }
        var files: [SyncMacFile] = []
        var unreadable = 0
        for name in names.sorted() {
            let url = macsURL(folder).appendingPathComponent(name)
            // Older iCloud Drive keeps an online-only file as ".<name>.icloud".
            if name.hasPrefix("."), name.hasSuffix(".json.icloud") {
                let real = macsURL(folder).appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                try? manager.startDownloadingUbiquitousItem(at: real)
                unreadable += 1
                continue
            }
            guard name.hasSuffix(".json"), !name.hasPrefix(".") else { continue }
            guard let data = coordinatedRead(url),
                  let file = try? SyncCoding.decoder().decode(SyncMacFile.self, from: data)
            else {
                try? manager.startDownloadingUbiquitousItem(at: url)
                unreadable += 1
                continue
            }
            files.append(file)
        }
        return (files, unreadable)
    }

    /// Writes this Mac's file in one piece: other Macs never see half of it.
    public static func write(_ file: SyncMacFile, to folder: URL) throws {
        let data = try SyncCoding.encoder().encode(file)
        let url = macFileURL(folder, mac: file.mac)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forReplacing, error: &coordinationError
        ) { target in
            do { try data.write(to: target, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    /// What a cloud app could not upload. Each cloud app says so on the file
    /// itself, iCloud Drive when the person's iCloud storage is full, through
    /// the same macOS file properties Finder shows. Without this, a full
    /// cloud looked synced on this Mac while the other Macs never got a thing
    /// (found in testing on a full iCloud, 2026-11-28).
    public enum UploadProblem: Equatable {
        /// The person's storage in that cloud is full.
        case full(detail: String)
        /// The cloud says it cannot reach its servers. A full iCloud says
        /// this too: on a Mac whose iCloud storage was full, Finder said so
        /// while apps were told only this (2026-11-28).
        case unreachable(detail: String)
        /// Anything else, in the cloud app's own words.
        case failed(String, detail: String)

        /// The errors' kinds and numbers, nothing else, for the log.
        public var detail: String {
            switch self {
            case .full(let detail), .unreachable(let detail), .failed(_, let detail): return detail
            }
        }
    }

    /// The first of `urls` its cloud app could not upload, or nil. A file
    /// still waiting its turn is not a problem, and neither is a folder no
    /// cloud app keeps.
    ///
    /// A file the cloud says it HAS uploaded is never a problem, whatever
    /// error is still hanging off it. iCloud Drive leaves an old error on a
    /// file it went on to upload perfectly well, and Muro was reading that
    /// error and telling the person their cloud was stuck (a tester's Mac,
    /// 2026-11-30).
    public static func uploadProblem(_ urls: [URL]) -> UploadProblem? {
        for var url in urls {
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: [
                .isUbiquitousItemKey, .ubiquitousItemUploadingErrorKey, .ubiquitousItemIsUploadedKey,
            ]),
                  values.isUbiquitousItem == true,
                  values.ubiquitousItemIsUploaded != true,
                  let error = values.ubiquitousItemUploadingError
            else { continue }
            let chain = errorChain(error)
            let detail = chain.map { "\($0.domain) \($0.code)" }.joined(separator: " < ")
            if chain.contains(where: isFullStorage) { return .full(detail: detail) }
            if chain.contains(where: { $0.domain == NSCocoaErrorDomain && $0.code == NSUbiquitousFileUbiquityServerNotAvailable }) {
                return .unreachable(detail: detail)
            }
            return .failed(error.localizedDescription, detail: detail)
        }
        return nil
    }

    /// Whether the cloud still has one of `urls` to upload, error or not.
    ///
    /// This is the quiet half of a cloud that is not working. iCloud Drive
    /// paused, for example when the Mac is offline, marks no file with an
    /// error at all: Finder says "Syncing with iCloud Paused" while every
    /// file simply sits there not uploaded, and Muro used to say "Synced
    /// just now" through the whole thing (a tester's Mac, 2026-12-01).
    public static func notUploaded(_ urls: [URL]) -> Bool {
        for var url in urls {
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: [
                .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
            ]),
                  values.isUbiquitousItem == true
            else { continue }
            // Only a definite no counts. A cloud that does not answer at all
            // is not accused of anything.
            if values.ubiquitousItemIsUploaded == false { return true }
        }
        return false
    }

    /// How long a cloud app is given to sort an upload out before Muro says
    /// anything about it. A cloud that has just been handed a file can answer
    /// "not now" for a while and then upload it perfectly well: iCloud Drive
    /// did exactly that on a tester's Mac with 119 GB free, and Muro called
    /// it a problem within seconds of the folder being picked (2026-11-29).
    /// A real problem is still there ten minutes later; a hiccup is not.
    public static let uploadProblemGrace: TimeInterval = 600

    /// Whether a problem first seen at `since` is worth telling the person
    /// about yet. A full cloud is a definite answer and is said at once;
    /// everything else is what a cloud also says while it is still trying,
    /// so it has to last `uploadProblemGrace` first.
    public static func worthSaying(
        _ problem: UploadProblem?, since: Date?, now: Date = Date()
    ) -> Bool {
        guard let problem else { return false }
        if case .full = problem { return true }
        guard let since else { return false }
        return now.timeIntervalSince(since) >= uploadProblemGrace
    }

    /// An error and the ones under it.
    static func errorChain(_ error: NSError) -> [NSError] {
        var chain: [NSError] = []
        var next: NSError? = error
        while let current = next, chain.count < 8 {
            chain.append(current)
            next = (current.userInfo[NSUnderlyingErrorKey] as? NSError)
                ?? (current.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError])?.first
        }
        return chain
    }

    /// The ways iCloud and the File Provider cloud apps say "full": Cocoa's
    /// over quota, File Provider's insufficient quota and CloudKit's quota
    /// exceeded. iCloud Drive can wrap one in another error whose own words
    /// blame the servers, while Finder says the storage is full.
    static func isFullStorage(_ error: NSError) -> Bool {
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSUbiquitousFileNotUploadedDueToQuotaError),
             ("NSFileProviderErrorDomain", -1003),
             ("CKErrorDomain", 25):
            return true
        default:
            return false
        }
    }

    static func coordinatedRead(_ url: URL) -> Data? {
        var data: Data?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: [], error: &coordinationError
        ) { source in
            data = try? Data(contentsOf: source)
        }
        return coordinationError == nil ? data : nil
    }

    // MARK: - Paths

    static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    static func isEmpty(_ url: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.allSatisfy { $0 == ".DS_Store" }
    }

    /// Whether `error` says the place cannot be written, in any of the ways
    /// Foundation and the cloud apps say it.
    static func isNoPermission(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain {
            if [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(error.code) { return true }
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error { return isNoPermission(underlying) }
        }
        return error.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM), Int(EROFS)].contains(error.code)
    }

    /// Whether `inner` is `outer` or anywhere inside it, links followed.
    static func isInside(_ inner: URL, _ outer: URL) -> Bool {
        let a = inner.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let b = outer.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return a.count >= b.count && Array(a.prefix(b.count)) == b
    }
}

/// Who this Mac is, for sync.
public enum SyncIdentity {
    /// A fixed id for this Mac: the Mac's own hardware id, scrambled so it
    /// cannot be read back. The same Mac gets the same id after Muro is
    /// reinstalled, so it finds its own file again instead of leaving an old
    /// one behind as a Mac that no longer exists.
    public static func macID() -> String {
        let salt = "muro-sync-mac-v1:"
        let source = hardwareUUID() ?? fallbackID()
        let digest = SHA256.hash(data: Data((salt + source).utf8))
        return digest.prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// The Mac's name as the person set it, like "MacBook Air".
    public static func macName() -> String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    private static func hardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? String
    }

    /// Kept in the app's settings, for the rare Mac that will not say.
    private static func fallbackID() -> String {
        let key = "syncFallbackMacID"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: key)
        return made
    }
}
