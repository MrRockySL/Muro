import XCTest
@testable import MuroKit

/// Carrying on with a download that was cut, instead of starting it again.
final class DownloadResumeTests: XCTestCase {
    private let address = URL(string: "https://example.com/masters/a.mov")!

    private func answer(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: address, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    private func part(_ version: String?) -> PartialDownload {
        PartialDownload(resumeData: Data([1]), version: version)
    }

    private func rest(_ version: String?, of whole: String = "1000") -> HTTPURLResponse {
        var headers = ["Content-Range": "bytes 600-999/\(whole)"]
        headers["ETag"] = version
        return answer(206, headers)
    }

    func testTheRestOfTheSameFileIsTaken() {
        XCTAssertTrue(DownloadResume.fits(rest("\"v1\""), size: 1000, after: part("\"v1\"")))
    }

    /// Muro's server sends the rest of the new file when the old one was
    /// replaced, and the two halves would make a video that does not play.
    func testTheRestOfAnotherFileIsRefused() {
        XCTAssertFalse(DownloadResume.fits(rest("\"v2\""), size: 1000, after: part("\"v1\"")))
        XCTAssertFalse(DownloadResume.fits(rest(nil), size: 1000, after: part("\"v1\"")))
    }

    /// The part already here was cleared from the disk, by macOS or by a
    /// cleaning app, and the system hands over the rest as the whole file.
    func testTheRestAloneIsRefused() {
        XCTAssertFalse(DownloadResume.fits(rest("\"v1\""), size: 400, after: part("\"v1\"")))
        XCTAssertFalse(DownloadResume.fits(rest("\"v1\""), size: nil, after: part("\"v1\"")))
        XCTAssertFalse(DownloadResume.fits(rest("\"v1\"", of: "*"), size: 1000, after: part("\"v1\"")))
        XCTAssertFalse(DownloadResume.fits(answer(206, ["ETag": "\"v1\""]), size: 1000, after: part("\"v1\"")))
    }

    func testAWholeFileIsTakenWhateverWasKept() {
        XCTAssertTrue(DownloadResume.fits(answer(200, ["ETag": "\"v2\""]), size: 1000, after: part("\"v1\"")))
        XCTAssertTrue(DownloadResume.fits(answer(200, [:]), size: 1000, after: nil))
    }

    /// Cut, the file replaced, and cut again: what is here started as the old
    /// file, so the rest of the new one must still be refused.
    func testMoreOfAnotherFileDoesNotMakeThePartNewer() {
        XCTAssertEqual(DownloadResume.version(after: answer(200, ["ETag": "\"v1\""]), continuing: nil), "\"v1\"")
        XCTAssertEqual(DownloadResume.version(after: rest("\"v2\""), continuing: part("\"v1\"")), "\"v1\"")
        // Cut before the server answered: still the earlier part.
        XCTAssertEqual(DownloadResume.version(after: nil, continuing: part("\"v1\"")), "\"v1\"")
        // The server sent the whole file instead, so it is the new one.
        XCTAssertEqual(DownloadResume.version(after: answer(200, ["ETag": "\"v2\""]), continuing: part("\"v1\"")), "\"v2\"")
    }

    func testTheVersionIsTheTagOrElseTheDate() {
        let date = "Wed, 23 Dec 2026 11:44:34 GMT"
        XCTAssertEqual(DownloadResume.version(of: answer(200, ["Etag": "\"v1\"", "Last-Modified": date])), "\"v1\"")
        XCTAssertEqual(DownloadResume.version(of: answer(200, ["Last-Modified": date])), date)
        XCTAssertNil(DownloadResume.version(of: answer(200, [:])))
        XCTAssertNil(DownloadResume.version(of: nil))
    }

    func testACutDownloadIsTriedAgainAFewTimes() {
        for tries in DownloadResume.pauses.indices {
            XCTAssertEqual(
                DownloadResume.pause(
                    afterRetries: tries, error: URLError(.networkConnectionLost),
                    resumed: false, left: part("\"v1\"")),
                DownloadResume.pauses[tries])
        }
        XCTAssertNil(DownloadResume.pause(
            afterRetries: DownloadResume.pauses.count, error: URLError(.networkConnectionLost),
            resumed: true, left: part("\"v1\"")))
    }

    func testARefusedResumeStartsOver() {
        XCTAssertNotNil(DownloadResume.pause(
            afterRetries: 0, error: URLError(.badServerResponse), resumed: true, left: nil))
    }

    /// An error page, no connection at all, or a file that arrived whole and
    /// could not be put in place, which another download would not help.
    func testAnyOtherFailureIsNotTriedAgain() {
        XCTAssertNil(DownloadResume.pause(
            afterRetries: 0, error: URLError(.badServerResponse), resumed: false, left: nil))
        XCTAssertNil(DownloadResume.pause(
            afterRetries: 0, error: URLError(.notConnectedToInternet), resumed: false, left: nil))
        XCTAssertNil(DownloadResume.pause(
            afterRetries: 0, error: CocoaError(.fileWriteOutOfSpace), resumed: true, left: nil))
    }
}
