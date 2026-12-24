import XCTest
@testable import MuroKit

/// Moving the wallpaper videos out of the library and back. The library path
/// `Masters/<id>.mov` must keep working wherever they are, and nothing may be
/// lost or deleted that Muro did not make.
final class DownloadFolderTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        base = manager.temporaryDirectory
            .appendingPathComponent("muro-folder-tests-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("Library", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? manager.removeItem(at: base)
    }

    // MARK: - Helpers

    private var masters: URL { DownloadFolder.mastersURL(root: root) }

    private func place(_ name: String) throws -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func addVideos(_ names: [String], to folder: URL) throws {
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, name) in names.enumerated() {
            try Data(repeating: UInt8(index + 1), count: 1000 * (index + 1))
                .write(to: folder.appendingPathComponent(name))
        }
    }

    private func isLink(_ url: URL) -> Bool {
        (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private func names(in folder: URL) -> [String] {
        ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    // MARK: - Moving

    // MARK: - Watching and stopping a move (full check, 2026-10-01)

    func testAReportedCopyIsWholeAndSaysHowFarItGot() throws {
        let source = base.appendingPathComponent("big.mov")
        try Data(repeating: 7, count: 24 * 1024 * 1024).write(to: source)
        let target = base.appendingPathComponent("copy.mov")
        var seen: [Int64] = []
        let report = DownloadFolder.CopyReport(onBytes: { seen.append($0) }, isCancelled: { false })
        try DownloadFolder.copy(source, to: target, size: 24 * 1024 * 1024, report: report)
        XCTAssertEqual(DownloadFolder.size(of: target), 24 * 1024 * 1024)
        XCTAssertFalse(seen.isEmpty, "copyfile reported its progress")
        XCTAssertEqual(seen, seen.sorted(), "only ever forwards")
    }

    func testAStoppedCopyLeavesNothingBehind() throws {
        let source = base.appendingPathComponent("big.mov")
        try Data(repeating: 9, count: 48 * 1024 * 1024).write(to: source)
        let target = base.appendingPathComponent("copy.mov")
        var started = false
        let report = DownloadFolder.CopyReport(onBytes: { _ in started = true }, isCancelled: { started })
        XCTAssertThrowsError(try DownloadFolder.copy(source, to: target, size: 48 * 1024 * 1024, report: report)) {
            XCTAssertEqual($0 as? DownloadFolder.MoveError, .cancelled)
        }
        XCTAssertNil(DownloadFolder.size(of: target))
        XCTAssertEqual(names(in: base).filter { $0.contains("copy") }, [], "no partial copy left")
        XCTAssertEqual(DownloadFolder.size(of: source), 48 * 1024 * 1024, "the original is untouched")
    }

    func testACancelledMoveChangesNothing() throws {
        try addVideos(["a.mov", "b.mov"], to: masters)
        let drive = try place("Drive")
        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: drive, isCancelled: { true })) {
            XCTAssertEqual($0 as? DownloadFolder.MoveError, .cancelled)
        }
        XCTAssertEqual(DownloadFolder.location(root: root), .builtIn)
        XCTAssertEqual(names(in: masters), ["a.mov", "b.mov"])
        XCTAssertFalse(manager.fileExists(atPath: drive.appendingPathComponent(DownloadFolder.folderName).path))
    }

    func testALibraryStartsWithItsOwnFolder() {
        XCTAssertEqual(DownloadFolder.location(root: root), .builtIn)
    }

    func testMovingOutLinksMastersToTheNewFolder() throws {
        try addVideos(["a.mov", "b.mov", "c.mov"], to: masters)
        let drive = try place("Drive")
        var steps: [Int] = []

        try DownloadFolder.move(root: root, into: drive) { done, _ in steps.append(done) }

        let folder = drive.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        XCTAssertEqual(DownloadFolder.location(root: root), .custom(folder))
        XCTAssertTrue(isLink(masters))
        XCTAssertEqual(names(in: folder), ["a.mov", "b.mov", "c.mov"])
        // The paths the rest of Muro uses still reach every video.
        XCTAssertEqual(try Data(contentsOf: masters.appendingPathComponent("c.mov")).count, 3000)
        XCTAssertTrue(DownloadFolder.isOurs(folder))
        XCTAssertEqual(steps, [0, 1, 2, 3])
        // Nothing is left behind in the library.
        XCTAssertEqual(names(in: root), ["Masters"])
    }

    func testMovingBackPutsARealFolderInTheLibrary() throws {
        try addVideos(["a.mov", "b.mov"], to: masters)
        let drive = try place("Drive")
        try DownloadFolder.move(root: root, into: drive)

        try DownloadFolder.move(root: root, into: nil)

        XCTAssertEqual(DownloadFolder.location(root: root), .builtIn)
        XCTAssertFalse(isLink(masters))
        XCTAssertEqual(names(in: masters), ["a.mov", "b.mov"])
        XCTAssertFalse(manager.fileExists(atPath: drive.appendingPathComponent(DownloadFolder.folderName).path))
        XCTAssertEqual(names(in: root), ["Masters"])
    }

    func testMovingBetweenTwoPlaces() throws {
        try addVideos(["a.mov"], to: masters)
        let first = try place("First")
        let second = try place("Second")
        try DownloadFolder.move(root: root, into: first)

        try DownloadFolder.move(root: root, into: second)

        let folder = second.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        XCTAssertEqual(DownloadFolder.location(root: root), .custom(folder))
        XCTAssertEqual(names(in: folder), ["a.mov"])
        XCTAssertFalse(manager.fileExists(atPath: first.appendingPathComponent(DownloadFolder.folderName).path))
    }

    func testAnEmptyLibraryMovesToo() throws {
        let drive = try place("Drive")
        try DownloadFolder.move(root: root, into: drive)
        let folder = drive.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        XCTAssertEqual(DownloadFolder.location(root: root), .custom(folder))
        // A download after the move lands in the new place.
        try Data([1, 2, 3]).write(to: masters.appendingPathComponent("new.mov"))
        XCTAssertEqual(names(in: folder), ["new.mov"])
    }

    func testMovingBackWhenAlreadyHomeDoesNothing() throws {
        try addVideos(["a.mov"], to: masters)
        try DownloadFolder.move(root: root, into: nil)
        XCTAssertEqual(DownloadFolder.location(root: root), .builtIn)
        XCTAssertEqual(names(in: masters), ["a.mov"])
    }

    // MARK: - Refusals

    func testAFolderThatHoldsOtherFilesIsNeverUsed() throws {
        try addVideos(["a.mov"], to: masters)
        let drive = try place("Drive")
        let theirs = drive.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        try manager.createDirectory(at: theirs, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: theirs.appendingPathComponent("notes.txt"))

        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: drive)) { error in
            XCTAssertEqual(error as? DownloadFolder.MoveError, .folderInUse)
        }
        XCTAssertEqual(DownloadFolder.location(root: root), .builtIn)
        XCTAssertEqual(names(in: masters), ["a.mov"])
        XCTAssertEqual(names(in: theirs), ["notes.txt"])
    }

    func testAPlaceInsideTheLibraryIsRefused() throws {
        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: root)) { error in
            XCTAssertEqual(error as? DownloadFolder.MoveError, .insideLibrary)
        }
    }

    /// The Download Folder may not go into the folder cloud sync uses, or
    /// every Mac would see the videos, and a sweep of the Download Folder
    /// would reach sync's own files.
    func testThePlaceSyncUsesIsRefused() throws {
        try addVideos(["a.mov"], to: masters)
        let cloud = try place("Google Drive")
        let sync = try SyncFolder.prepare(picked: cloud, library: root)
        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: sync, avoiding: sync)) { error in
            XCTAssertEqual(error as? DownloadFolder.MoveError, .insideSyncFolder)
        }
        // Beside it is fine.
        try DownloadFolder.move(root: root, into: cloud, avoiding: sync)
        XCTAssertEqual(DownloadFolder.location(root: root),
                       .custom(cloud.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)))
    }

    func testTheSamePlaceTwiceSaysSo() throws {
        let drive = try place("Drive")
        try DownloadFolder.move(root: root, into: drive)
        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: drive)) { error in
            XCTAssertEqual(error as? DownloadFolder.MoveError, .alreadyThere)
        }
    }

    func testPickingMurosOwnFolderIsRefused() throws {
        let drive = try place("Drive")
        try DownloadFolder.move(root: root, into: drive)
        let folder = drive.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: folder)) { error in
            XCTAssertEqual(error as? DownloadFolder.MoveError, .insideLibrary)
        }
    }

    func testAFolderThatIsGoneIsNotConnected() throws {
        try addVideos(["a.mov"], to: masters)
        let drive = try place("Drive")
        try DownloadFolder.move(root: root, into: drive)
        try manager.removeItem(at: drive)

        guard case .unavailable = DownloadFolder.location(root: root) else {
            return XCTFail("expected unavailable")
        }
        XCTAssertThrowsError(try DownloadFolder.move(root: root, into: nil)) { error in
            guard case .notConnected = error as? DownloadFolder.MoveError else {
                return XCTFail("expected notConnected, got \(error)")
            }
        }
        // Still a link: nothing was rebuilt on this disk while it was away.
        XCTAssertTrue(isLink(masters))
    }

    // MARK: - Pieces

    func testAVideoThatArrivedDuringTheMoveIsCarriedAcross() throws {
        let old = try place("Old")
        let new = try place("New")
        try addVideos(["late.mov"], to: old)
        try Data("marker".utf8).write(to: old.appendingPathComponent(DownloadFolder.markerName))

        DownloadFolder.finishLeaving(old, for: new, removeFolder: true)

        XCTAssertEqual(names(in: new), ["late.mov"])
        XCTAssertFalse(manager.fileExists(atPath: old.path))
    }

    func testItsOwnFolderIsReusedWithoutCopyingAgain() throws {
        try addVideos(["a.mov"], to: masters)
        let drive = try place("Drive")
        let folder = drive.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        try addVideos(["a.mov"], to: folder)
        try Data("marker".utf8).write(to: folder.appendingPathComponent(DownloadFolder.markerName))

        try DownloadFolder.move(root: root, into: drive)

        XCTAssertEqual(DownloadFolder.location(root: root), .custom(folder))
        XCTAssertEqual(names(in: folder), ["a.mov"])
    }

    /// Two Macs can keep their wallpapers in the same place, a shared drive or
    /// a cloud folder, and each has a library.json of its own. Clear on one
    /// swept the other's videos as leftovers, its own imports included.
    func testClearKeepsTheVideosOfAnotherLibrary() throws {
        let other = base.appendingPathComponent("Other Library", isDirectory: true)
        let shared = try place("Shared")
        for (library, id) in [(root!, "import-a"), (other, "import-b")] {
            try addVideos(["\(id).mov"], to: DownloadFolder.mastersURL(root: library))
            var manifest = LibraryManifest()
            manifest.wallpapers = [WallpaperEntry(
                id: id, title: id, category: "Imported", file: "Masters/\(id).mov",
                thumbnail: "Thumbnails/\(id).jpg", width: 3840, height: 2160, fps: 60,
                duration: 10, sizeBytes: 100
            )]
            try manifest.save(root: library)
            try DownloadFolder.move(root: library, into: shared)
        }
        let folder = shared.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)

        // No grace, so both videos are old enough to be swept.
        try LibraryWriter.sweepOrphans(root: other, grace: -60)

        XCTAssertEqual(names(in: folder), ["import-a.mov", "import-b.mov"])
    }

    func testPlaceNames() {
        XCTAssertEqual(DownloadFolder.placeName(URL(fileURLWithPath: "/Volumes/ALL/Muro Wallpapers")), "ALL")
        XCTAssertEqual(DownloadFolder.placeName(URL(fileURLWithPath: "/Users/someone/Movies/Muro Wallpapers")), "Movies")
    }
}
