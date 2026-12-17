import XCTest
import ObjectiveC
@testable import MuroKit

/// A live wallpaper must not count as time spent in Muro. macOS 27.2 and
/// later report every shown video to Screen Time; `ScreenTime` switches that
/// report off inside Muro.
final class ScreenTimeTests: XCTestCase {

    private let calls = ["_startVideoUsage", "_stopVideoUsage"]

    func testItSaysSwitchedOffExactlyWhenThisMacOSHasTheReport() {
        _ = dlopen("/System/Library/PrivateFrameworks/UsageTracking.framework/UsageTracking", RTLD_LAZY)
        let report: AnyClass? = NSClassFromString("USVideoUsage")
        let hasBoth = report.map { report in
            calls.allSatisfy { class_getInstanceMethod(report, NSSelectorFromString($0)) != nil }
        } ?? false
        XCTAssertEqual(ScreenTime.stopCountingVideo(), hasBoth)
    }

    func testStartAndStopNoLongerRunApplesReport() throws {
        try XCTSkipUnless(ScreenTime.stopCountingVideo(), "This macOS has no video report for Screen Time")
        let report: AnyClass = try XCTUnwrap(NSClassFromString("USVideoUsage"))
        for name in calls {
            let method = try XCTUnwrap(class_getInstanceMethod(report, NSSelectorFromString(name)))
            var info = Dl_info()
            if dladdr(UnsafeRawPointer(method_getImplementation(method)), &info) != 0, let image = info.dli_fname {
                XCTAssertFalse(String(cString: image).contains("UsageTracking"), "\(name) still runs Apple's report")
            }
        }
    }

    func testSwitchingOffAgainChangesNothing() {
        let first = ScreenTime.stopCountingVideo()
        XCTAssertEqual(ScreenTime.stopCountingVideo(), first)
    }
}
