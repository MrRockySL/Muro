import XCTest
@testable import MuroKit

final class ScreenLockTests: XCTestCase {
    func testReadsTheLockFromTheSession() {
        XCTAssertTrue(ScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": NSNumber(value: true)]))
        XCTAssertTrue(ScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": NSNumber(value: 1)]))
        XCTAssertFalse(ScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": NSNumber(value: 0)]))
    }

    /// An unlocked session has no such key at all.
    func testNoKeyIsNotLocked() {
        XCTAssertFalse(ScreenLock.isLocked(session: ["kCGSSessionOnConsoleKey": NSNumber(value: 1)]))
        XCTAssertFalse(ScreenLock.isLocked(session: nil))
    }
}
