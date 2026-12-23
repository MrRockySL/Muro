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

    func testTheRestOfTheSameFileIsTaken() {
        XCTAssertTrue(DownloadResume.fits(answer(206, ["ETag": "\"v1\""]), after: part("\"v1\"")))
    }

    /// Muro's server sends the rest of the new file when the old one was
    /// replaced, and the two halves would make a video that does not play.
    func testTheRestOfAnotherFileIsRefused() {
        XCTAssertFalse(DownloadResume.fits(answer(206, ["ETag": "\"v2\""]), after: part("\"v1\"")))
        XCTAssertFalse(DownloadResume.fits(answer(206, [:]), after: part("\"v1\"")))
    }

    func testAWholeFileIsTakenWhateverWasKept() {
        XCTAssertTrue(DownloadResume.fits(answer(200, ["ETag": "\"v2\""]), after: part("\"v1\"")))
        XCTAssertTrue(DownloadResume.fits(answer(200, [:]), after: nil))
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
