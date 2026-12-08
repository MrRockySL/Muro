import XCTest
@testable import MuroKit

/// A cloud app that has just been handed a file can answer "not now" for a
/// moment and then upload it perfectly well. Muro used to say so at once, and
/// a tester with 119 GB of free iCloud storage left iCloud Drive over it
/// (2026-11-29). A problem has to last before it is worth a word.
final class SyncUploadProblemTests: XCTestCase {
    private let stuck = SyncFolder.UploadProblem.unreachable(detail: "NSCocoaErrorDomain 4355")

    func testNothingIsSaidWhenThereIsNoProblem() {
        XCTAssertFalse(SyncFolder.worthSaying(nil, since: Date()))
    }

    func testAHiccupIsNeverSaid() {
        let seen = Date()
        XCTAssertFalse(SyncFolder.worthSaying(stuck, since: seen, now: seen))
        XCTAssertFalse(SyncFolder.worthSaying(stuck, since: seen, now: seen.addingTimeInterval(60)))
        XCTAssertFalse(SyncFolder.worthSaying(stuck, since: seen, now: seen.addingTimeInterval(599)))
    }

    func testAProblemStillThereTenMinutesLaterIsSaid() {
        let seen = Date()
        XCTAssertTrue(SyncFolder.worthSaying(stuck, since: seen, now: seen.addingTimeInterval(600)))
        XCTAssertTrue(SyncFolder.worthSaying(stuck, since: seen, now: seen.addingTimeInterval(3600)))
    }

    /// A full cloud never sorts itself out, and the person has to go and free
    /// some room, so that one is said at once.
    func testAFullCloudIsSaidStraightAway() {
        let seen = Date()
        XCTAssertTrue(SyncFolder.worthSaying(.full(detail: "CKErrorDomain 25"), since: seen, now: seen))
    }

    func testAnyOtherReasonWaitsTheSameAsAStuckCloud() {
        let seen = Date()
        let other = SyncFolder.UploadProblem.failed("Google Drive is not running", detail: "NSPOSIXErrorDomain 2")
        XCTAssertFalse(SyncFolder.worthSaying(other, since: seen, now: seen.addingTimeInterval(120)))
        XCTAssertTrue(SyncFolder.worthSaying(other, since: seen, now: seen.addingTimeInterval(600)))
    }

    /// Neither half of "the cloud is not uploading" may fire on an ordinary
    /// local folder, which is what a Dropbox or Google Drive folder looks
    /// like to these keys.
    func testAPlainFolderIsNeverAccusedOfNotUploading() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("muro-upload-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.json")
        try Data("{}".utf8).write(to: file)
        XCTAssertNil(SyncFolder.uploadProblem([file]))
        XCTAssertFalse(SyncFolder.notUploaded([file]))
        XCTAssertNil(SyncFolder.uploadProblem([folder.appendingPathComponent("gone.json")]))
        XCTAssertFalse(SyncFolder.notUploaded([folder.appendingPathComponent("gone.json")]))
    }

    /// Without a first-seen time Muro stays quiet rather than guessing.
    func testNoFirstSeenTimeStaysQuiet() {
        XCTAssertFalse(SyncFolder.worthSaying(stuck, since: nil))
    }
}
