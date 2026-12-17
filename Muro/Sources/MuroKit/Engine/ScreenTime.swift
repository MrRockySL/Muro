import Foundation
import ObjectiveC
import os

/// Keeps Muro's live wallpapers out of Screen Time.
///
/// Since macOS 27.2 the video player under AVFoundation reports to Screen
/// Time whenever it shows video, through a private class in
/// UsageTracking.framework, `USVideoUsage`. One is made when frames start
/// reaching the screen, and two seconds after they stop it is told to stop.
/// `_startVideoUsage` and `_stopVideoUsage` are what tell UsageTrackingAgent,
/// which files the time under the app's bundle identifier. A live wallpaper
/// shows video for as long as the Mac is on, so Screen Time counted Muro for
/// hours nobody spent in it (reported by email on 2026-11-28; on macOS 27.3
/// the agent logs "stopping video usage for com.mrrockysl.muro" each time
/// Muro quits).
///
/// macOS has no setting for it. Its only exceptions are Apple's own: its
/// wallpaper extension, WebKit and Notification Center. So inside Muro's own
/// process those two calls do nothing, and the agent never hears from Muro.
/// Measured on macOS 27.3 with a test player: recorded without this, no
/// connection to the agent at all with it, and the video played the same.
/// The reporter itself is still made and freed as usual; it is never left
/// out, because the player is not built to go without one.
///
/// Muro is still counted like any app while its window is in front, which is
/// a different report. Both calls are replaced or neither: a start that still
/// worked with a stop that did nothing would leave the time running until
/// Muro quits. On a macOS without them nothing changes and Muro is simply
/// counted again.
///
/// The wallpaper extension does the same for the lock screen and the screen
/// saver (`stopCountingVideoInScreenTime` there).
public enum ScreenTime {
    /// Before the first video player is made, so no report is running when
    /// the calls stop doing anything. True when they are switched off.
    @discardableResult
    public static func stopCountingVideo() -> Bool {
        switchedOff
    }

    private static let switchedOff: Bool = {
        let log = Logger(subsystem: "com.mrrockysl.muro", category: "screentime")
        let path = "/System/Library/PrivateFrameworks/UsageTracking.framework/UsageTracking"
        guard dlopen(path, RTLD_LAZY) != nil, let report = NSClassFromString("USVideoUsage") else {
            log.notice("This macOS has no video report for Screen Time")
            return false
        }
        let selectors = ["_startVideoUsage", "_stopVideoUsage"].map(NSSelectorFromString)
        let methods = selectors.compactMap { class_getInstanceMethod(report, $0) }
        guard methods.count == selectors.count else {
            log.error("Screen Time video report has changed, Muro's playback is counted")
            return false
        }
        let nothing: @convention(block) (AnyObject) -> Void = { _ in }
        let doNothing = imp_implementationWithBlock(nothing)
        for (selector, method) in zip(selectors, methods) {
            class_replaceMethod(report, selector, doNothing, method_getTypeEncoding(method))
        }
        log.notice("Live wallpapers are kept out of Screen Time")
        return true
    }()
}
