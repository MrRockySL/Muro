import XCTest
@testable import MuroKit

/// The person's own live wallpapers through the cloud folder. A video or an
/// interactive wallpaper must arrive whole and the same, or not at all, and
/// nothing a record says may write outside its own files.
final class SyncOwnFilesTests: XCTestCase {
    private var base: URL!
    private var macA: URL!
    private var macB: URL!
    private var cloud: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        base = manager.temporaryDirectory.appendingPathComponent("muro-own-tests-\(UUID().uuidString)", isDirectory: true)
        macA = base.appendingPathComponent("Mac A", isDirectory: true)
        macB = base.appendingPathComponent("Mac B", isDirectory: true)
        for folder in [macA!, macB!] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        cloud = try SyncFolder.prepare(picked: try place("Google Drive"), library: macA)
    }

    override func tearDownWithError() throws {
        try? manager.removeItem(at: base)
    }

    private func place(_ name: String) throws -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ bytes: Int, _ seed: UInt8, to url: URL) throws {
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) }).write(to: url)
    }

    /// A video imported on `library`, with its preview and picture.
    private func importVideo(_ id: String, into library: URL) throws -> WallpaperEntry {
        try write(300_000, 1, to: library.appendingPathComponent("Masters/\(id).mov"))
        try write(40_000, 2, to: library.appendingPathComponent("Previews/\(id)-p720.mov"))
        try write(5_000, 3, to: library.appendingPathComponent("Thumbnails/\(id).jpg"))
        let entry = WallpaperEntry(
            id: id, title: "Rain on Glass", category: importedVideoCategory, file: "Masters/\(id).mov",
            previewFile: "Previews/\(id)-p720.mov", thumbnail: "Thumbnails/\(id).jpg",
            width: 3840, height: 2160, fps: 30, duration: 12, sizeBytes: 300_000,
            dateAdded: Date(timeIntervalSince1970: 1_800_000_000.123456), hasSound: true
        )
        try LibraryWriter.update(root: library) { $0.wallpapers.append(entry) }
        return entry
    }

    private func importPage(_ id: String, into library: URL) throws -> WallpaperEntry {
        let home = library.appendingPathComponent("Interactive/\(id)")
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("<html><title>Waves</title></html>".utf8).write(to: home.appendingPathComponent("index.html"))
        try write(2_000, 4, to: home.appendingPathComponent("js/app.js"))
        try write(1_000, 5, to: library.appendingPathComponent("Thumbnails/\(id).jpg"))
        let entry = WallpaperEntry(
            id: id, title: "Waves", category: importedVideoCategory, file: "Interactive/\(id)/index.html",
            thumbnail: "Thumbnails/\(id).jpg", width: 0, height: 0, fps: 0, duration: 0, sizeBytes: 3_000
        )
        try LibraryWriter.update(root: library) { $0.wallpapers.append(entry) }
        return entry
    }

    private func same(_ path: String) throws {
        XCTAssertEqual(try Data(contentsOf: macA.appendingPathComponent(path)),
                       try Data(contentsOf: macB.appendingPathComponent(path)), path)
    }

    // MARK: -

    func testAVideoGoesThroughTheFolderToTheOtherMac() throws {
        let entry = try importVideo("a1b2c3d4-0001", into: macA)
        var steps: [Double] = []
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud) { steps.append($0) }
        XCTAssertEqual(Set(own.files.map(\.path)), [entry.file, entry.previewFile!, entry.thumbnail])
        XCTAssertEqual(steps.last ?? 0, 1, accuracy: 0.0001)
        XCTAssertTrue(manager.fileExists(atPath: cloud.appendingPathComponent("Live Wallpapers/a1b2c3d4-0001.mov").path))
        XCTAssertEqual(SyncOwnFiles.idsInFolder(cloud), ["a1b2c3d4-0001"])

        // The record survives the trip through a Mac file.
        let value = try SyncValue(encoding: own)
        let read = try value.decoded(as: OwnWallpaper.self)
        XCTAssertEqual(read, own)

        let taken = try SyncOwnFiles.receive(read, id: entry.id, from: cloud, library: macB)
        for path in [entry.file, entry.previewFile!, entry.thumbnail] { try same(path) }
        XCTAssertEqual(taken.title, "Rain on Glass")
        XCTAssertEqual(taken.hasSound, true)
        XCTAssertEqual(taken.category, importedVideoCategory)
        XCTAssertEqual(LibraryManifest.load(root: macB).wallpapers.map(\.id), [entry.id])
        // Nothing temporary is left in either place.
        for folder in [macB.appendingPathComponent("Masters"), cloud.appendingPathComponent("Live Wallpapers")] {
            let names = try manager.contentsOfDirectory(atPath: folder.path)
            XCTAssertFalse(names.contains { $0.hasSuffix(".muro-partial") }, "\(names)")
        }
    }

    func testAnInteractiveWallpaperTravelsAsAWholeFolder() throws {
        let entry = try importPage("e5f6a7b8-0002", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        XCTAssertEqual(Set(own.files.map(\.path)),
                       [entry.file, "Interactive/e5f6a7b8-0002/js/app.js", entry.thumbnail])
        XCTAssertTrue(manager.fileExists(atPath: cloud.appendingPathComponent("Interactive/e5f6a7b8-0002/js/app.js").path))
        try SyncOwnFiles.receive(own, id: entry.id, from: cloud, library: macB)
        for path in own.files.map(\.path) { try same(path) }
        XCTAssertEqual(LibraryManifest.load(root: macB).wallpapers.first?.file, entry.file)
    }

    func testAFileNotInTheFolderYetIsWaitedFor() throws {
        let entry = try importVideo("a1b2c3d4-0003", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        try manager.removeItem(at: cloud.appendingPathComponent("Live Wallpapers/a1b2c3d4-0003.mov"))
        XCTAssertEqual(SyncOwnFiles.arrival(of: own, in: cloud), .notYet)
        XCTAssertThrowsError(try SyncOwnFiles.receive(own, id: entry.id, from: cloud, library: macB)) { error in
            XCTAssertEqual(error as? SyncOwnFiles.TransferError, .notReady)
        }
        XCTAssertTrue(LibraryManifest.load(root: macB).wallpapers.isEmpty)
    }

    func testACopyThatDoesNotMatchIsThrownAway() throws {
        let entry = try importVideo("a1b2c3d4-0004", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        // The same size, other bytes: a file still on its way.
        try write(300_000, 9, to: cloud.appendingPathComponent("Live Wallpapers/a1b2c3d4-0004.mov"))
        XCTAssertThrowsError(try SyncOwnFiles.receive(own, id: entry.id, from: cloud, library: macB)) { error in
            XCTAssertEqual(error as? SyncOwnFiles.TransferError, .changedOnTheWay)
        }
        XCTAssertTrue(LibraryManifest.load(root: macB).wallpapers.isEmpty)
        for folder in ["Masters", "Previews", "Thumbnails"] {
            let names = (try? manager.contentsOfDirectory(atPath: macB.appendingPathComponent(folder).path)) ?? []
            XCTAssertTrue(names.isEmpty, "\(folder): \(names)")
        }
    }

    func testARecordCannotWriteAnywhereElse() throws {
        let entry = try importVideo("a1b2c3d4-0005", into: macA)
        var own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        own.files.append(.init(path: "Masters/../../escape.mov", size: 1, sha256: String(repeating: "0", count: 64)))
        XCTAssertFalse(SyncOwnFiles.isUsable(own, id: entry.id))
        XCTAssertThrowsError(try SyncOwnFiles.receive(own, id: entry.id, from: cloud, library: macB)) { error in
            XCTAssertEqual(error as? SyncOwnFiles.TransferError, .unusable)
        }
        XCTAssertFalse(SyncOwnFiles.isUsable(try SyncOwnFiles.send(entry, library: macA, to: cloud), id: "../x"))
        XCTAssertFalse(manager.fileExists(atPath: base.appendingPathComponent("escape.mov").path))
    }

    func testAPictureGoesThroughTheFolderToTheOtherMac() throws {
        let source = try OwnStaticsTests.makePicture(named: "Beach.png", width: 1200, height: 800,
                                                     in: base.appendingPathComponent("Downloads"))
        let entry = try OwnStatics.importPicture(source: source, root: macA)
        XCTAssertTrue(SyncOwnFiles.isOwn(entry))
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        XCTAssertEqual(Set(own.files.map(\.path)), [entry.file, entry.thumbnail])
        XCTAssertTrue(manager.fileExists(atPath: cloud.appendingPathComponent(entry.file).path))
        XCTAssertTrue(manager.fileExists(atPath: cloud.appendingPathComponent("Live Wallpapers/\(entry.id).jpg").path))
        XCTAssertEqual(SyncOwnFiles.idsInFolder(cloud), [entry.id])
        XCTAssertTrue(SyncOwnFiles.isUsable(own, id: entry.id))

        let taken = try SyncOwnFiles.receive(own, id: entry.id, from: cloud, library: macB)
        for path in [entry.file, entry.thumbnail] { try same(path) }
        XCTAssertTrue(taken.isOwnPicture)
        XCTAssertTrue(taken.isStatic)
        XCTAssertEqual(taken.title, "Beach")
        XCTAssertEqual(LibraryManifest.load(root: macB).wallpapers.map(\.id), [entry.id])

        SyncOwnFiles.remove(id: entry.id, from: cloud)
        XCTAssertEqual(SyncOwnFiles.idsInFolder(cloud), [])
        XCTAssertFalse(manager.fileExists(atPath: cloud.appendingPathComponent("Pictures/\(entry.id)").path))
    }

    func testARecordCannotPutAPictureAnywhereElse() throws {
        let source = try OwnStaticsTests.makePicture(named: "Beach.png", width: 640, height: 480,
                                                     in: base.appendingPathComponent("Downloads"))
        let entry = try OwnStatics.importPicture(source: source, root: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        let zeros = String(repeating: "0", count: 64)
        for path in ["Pictures/static-own-other/picture.png", "Pictures/\(entry.id)/../escape.png",
                     "Pictures/\(entry.id)/still.mov", "Pictures/\(entry.id)/.hidden.png"] {
            var bad = own
            bad.files.append(.init(path: path, size: 1, sha256: zeros))
            XCTAssertFalse(SyncOwnFiles.isUsable(bad, id: entry.id), path)
        }
        // A picture only ever goes under an id kept for the person's own.
        XCTAssertFalse(SyncOwnFiles.isAllowed("Pictures/a1b2c3d4-0010/picture.png", id: "a1b2c3d4-0010", interactive: false))
    }

    func testNotEnoughSpaceTakesNothing() throws {
        let entry = try importVideo("a1b2c3d4-0006", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        XCTAssertThrowsError(try SyncOwnFiles.receive(own, id: entry.id, from: cloud, library: macB, freeSpace: { _ in 1_000 })) { error in
            guard case .notEnoughSpace? = error as? SyncOwnFiles.TransferError else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(LibraryManifest.load(root: macB).wallpapers.isEmpty)
    }

    func testRemoveTakesItsFilesOutOfTheFolder() throws {
        let video = try importVideo("a1b2c3d4-0007", into: macA)
        let page = try importPage("e5f6a7b8-0008", into: macA)
        _ = try SyncOwnFiles.send(video, library: macA, to: cloud)
        _ = try SyncOwnFiles.send(page, library: macA, to: cloud)
        XCTAssertEqual(SyncOwnFiles.idsInFolder(cloud), [video.id, page.id])
        SyncOwnFiles.remove(id: video.id, from: cloud)
        SyncOwnFiles.remove(id: page.id, from: cloud)
        XCTAssertEqual(SyncOwnFiles.idsInFolder(cloud), [])
    }

    /// A folder no cloud app keeps never reads as a cloud that cannot upload,
    /// and neither does a file that is not there.
    func testAFolderOutsideACloudHasNoUploadProblem() throws {
        let video = try importVideo("a1b2c3d4-0009", into: macA)
        let own = try SyncOwnFiles.send(video, library: macA, to: cloud)
        let sent = own.files.map { SyncOwnFiles.folderURL($0.path, in: cloud) }
        XCTAssertNil(SyncFolder.uploadProblem(sent))
        XCTAssertNil(SyncFolder.uploadProblem([cloud.appendingPathComponent("Macs/missing.json")]))
    }

    /// A full cloud is found under an error whose own words blame the
    /// servers, the way iCloud Drive wraps it.
    func testAFullCloudIsFoundUnderAnotherError() {
        let quota = NSError(domain: "CKErrorDomain", code: 25)
        let servers = NSError(domain: NSCocoaErrorDomain, code: NSUbiquitousFileUbiquityServerNotAvailable,
                              userInfo: [NSUnderlyingErrorKey: quota])
        XCTAssertTrue(SyncFolder.errorChain(servers).contains(where: SyncFolder.isFullStorage))
        XCTAssertEqual(SyncFolder.errorChain(servers).count, 2)
        // Alone, it is what a full iCloud tells apps: not "full" by itself.
        let alone = NSError(domain: NSCocoaErrorDomain, code: NSUbiquitousFileUbiquityServerNotAvailable)
        XCTAssertFalse(SyncFolder.errorChain(alone).contains(where: SyncFolder.isFullStorage))
        let over = NSError(domain: NSCocoaErrorDomain, code: NSUbiquitousFileNotUploadedDueToQuotaError)
        XCTAssertTrue(SyncFolder.errorChain(over).contains(where: SyncFolder.isFullStorage))
    }

    func testOnlyThePersonsOwnSync() {
        let download = WallpaperEntry(
            id: "abc", title: "x", category: "Nature", file: "Masters/abc.mov", thumbnail: "Thumbnails/abc.jpg",
            width: 1, height: 1, fps: 30, duration: 1, sizeBytes: 1
        )
        XCTAssertFalse(SyncOwnFiles.isOwn(download))
        var own = download
        own.category = importedVideoCategory
        XCTAssertTrue(SyncOwnFiles.isOwn(own))
        own.file = "/Applications/Muro.app/Contents/Resources/snow.mov"
        XCTAssertFalse(SyncOwnFiles.isOwn(own))
    }

    // MARK: - Finding one that is already in the folder

    /// Turning sync off and on used to send every one of the person's own
    /// live wallpapers again. What is already in the folder is recognised.
    func testOneAlreadyInTheFolderIsRecognised() throws {
        let entry = try importVideo("own-1", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        XCTAssertTrue(SyncOwnFiles.matchesLibrary(own, entry: entry, library: macA))
        XCTAssertEqual(SyncOwnFiles.arrival(of: own, in: cloud), .ready)
    }

    func testAnInteractiveOneAlreadyInTheFolderIsRecognised() throws {
        let entry = try importPage("own-2", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        XCTAssertTrue(SyncOwnFiles.matchesLibrary(own, entry: entry, library: macA))
    }

    /// A different video under the same id is not the one in the folder, so
    /// it has to go up again.
    func testAFileOfAnotherSizeIsNotRecognised() throws {
        let entry = try importVideo("own-3", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        try write(300_111, 9, to: macA.appendingPathComponent("Masters/own-3.mov"))
        XCTAssertFalse(SyncOwnFiles.matchesLibrary(own, entry: entry, library: macA))
    }

    /// A picture or preview that is gone from this Mac means the record no
    /// longer describes what is here.
    func testAMissingFileIsNotRecognised() throws {
        let entry = try importVideo("own-4", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        try manager.removeItem(at: macA.appendingPathComponent("Previews/own-4-p720.mov"))
        XCTAssertFalse(SyncOwnFiles.matchesLibrary(own, entry: entry, library: macA))
    }

    /// One whose files never reached the folder is not taken as sent.
    func testOneThatIsNotInTheFolderIsNotReady() throws {
        let entry = try importVideo("own-5", into: macA)
        let own = try SyncOwnFiles.send(entry, library: macA, to: cloud)
        try manager.removeItem(at: cloud.appendingPathComponent("Live Wallpapers/own-5.mov"))
        XCTAssertTrue(SyncOwnFiles.matchesLibrary(own, entry: entry, library: macA))
        XCTAssertEqual(SyncOwnFiles.arrival(of: own, in: cloud), .notYet)
    }
}
