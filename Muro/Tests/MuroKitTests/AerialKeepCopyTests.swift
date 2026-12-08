import XCTest
@testable import MuroKit

/// Muro's own copy of an aerial a playlist uses (`AppleAerials.keepCopy`),
/// with folders of its own standing in for macOS's.
final class AerialKeepCopyTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for name in ["apple", "Masters"] {
            try FileManager.default.createDirectory(
                at: dir.appendingPathComponent(name), withIntermediateDirectories: true
            )
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private var apple: URL { dir.appendingPathComponent("apple/A.mov") }
    private var mine: URL { dir.appendingPathComponent("Masters/apple-A.mov") }

    /// The copy stays when macOS deletes its own, and on the same disk it
    /// took no space while both were there.
    func testTheCopyOutlivesMacOSsOwnAndIsAClone() throws {
        let video = Data((0..<8_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try video.write(to: apple)
        let before = try freeSpace()
        XCTAssertTrue(try AppleAerials.keepCopy(of: apple.path, at: mine.path))
        let after = try freeSpace()
        XCTAssertLessThan(before - after, 4_000_000, "a clone takes no space of its own")
        try FileManager.default.removeItem(at: apple)
        XCTAssertEqual(try Data(contentsOf: mine), video)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: mine.deletingLastPathComponent().path), ["apple-A.mov"])
    }

    func testNothingToCopyOrAlreadyKept() throws {
        XCTAssertFalse(try AppleAerials.keepCopy(of: apple.path, at: mine.path))
        try Data("new".utf8).write(to: apple)
        try Data("mine".utf8).write(to: mine)
        XCTAssertFalse(try AppleAerials.keepCopy(of: apple.path, at: mine.path))
        XCTAssertEqual(try Data(contentsOf: mine), Data("mine".utf8))
    }

    /// The disk with the person's wallpapers is not connected.
    func testNoFolderNoCopy() throws {
        try Data("new".utf8).write(to: apple)
        let gone = dir.appendingPathComponent("Unplugged/apple-A.mov")
        XCTAssertFalse(try AppleAerials.keepCopy(of: apple.path, at: gone.path))
    }

    private func freeSpace() throws -> Int {
        // Space given back or taken lazily would make this jump around, so it
        // is read through the folder's own volume, uncached.
        var url = dir!
        url.removeAllCachedResourceValues()
        return try url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
    }
}
