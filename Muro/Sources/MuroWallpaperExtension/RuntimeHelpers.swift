// Runtime remapping technique derived from Phosphene (MIT),
// copyright 2026 kageroumado; see THIRD_PARTY_NOTICES.md.
import Foundation
import ObjectiveC

func createRemoteContextXPC(contextId: UInt32) -> AnyObject? {
    guard let runtimeClass = objc_getClass("WallpaperRemoteContextXPC") as? AnyClass,
          let instance = class_createInstance(runtimeClass, 0)
    else {
        extensionLog("could not create WallpaperRemoteContextXPC")
        return nil
    }

    let offset = class_getInstanceVariable(runtimeClass, "box").map(ivar_getOffset) ?? 8
    let instanceSize = class_getInstanceSize(runtimeClass)
    guard offset >= 0,
          offset + MemoryLayout<UInt32>.size <= instanceSize
    else {
        extensionLog("unexpected WallpaperRemoteContextXPC layout")
        return nil
    }

    let object = instance as AnyObject
    Unmanaged.passUnretained(object).toOpaque()
        .advanced(by: offset)
        .storeBytes(of: contextId, as: UInt32.self)
    return object
}

func extractWallpaperUUID(from value: Any?) -> UUID? {
    guard let value else { return nil }
    return searchWallpaperUUID(value, depth: 0)
}

private func searchWallpaperUUID(_ value: Any, depth: Int) -> UUID? {
    guard depth < 8 else { return nil }
    if let uuid = value as? UUID { return uuid }
    for child in Mirror(reflecting: value).children {
        if let uuid = searchWallpaperUUID(child.value, depth: depth + 1) { return uuid }
    }
    return nil
}

/// Keeps the lock screen and the screen saver out of Screen Time, the same
/// way the app keeps its desktop out (`ScreenTime` in MuroKit, which says
/// why). macOS 27.2 and later report every shown video to Screen Time under
/// the bundle identifier, and only Apple's own wallpaper extension is left
/// out. The two calls that tell Screen Time do nothing here, both or neither.
/// Before the first video is shown.
func stopCountingVideoInScreenTime() {
    let path = "/System/Library/PrivateFrameworks/UsageTracking.framework/UsageTracking"
    guard dlopen(path, RTLD_LAZY) != nil, let report = NSClassFromString("USVideoUsage") else {
        extensionLog("screen time: no video report on this macOS")
        return
    }
    let selectors = ["_startVideoUsage", "_stopVideoUsage"].map(NSSelectorFromString)
    let methods = selectors.compactMap { class_getInstanceMethod(report, $0) }
    guard methods.count == selectors.count else {
        extensionLog("screen time: video report has changed, playback is counted")
        return
    }
    let nothing: @convention(block) (AnyObject) -> Void = { _ in }
    let doNothing = imp_implementationWithBlock(nothing)
    for (selector, method) in zip(selectors, methods) {
        class_replaceMethod(report, selector, doNothing, method_getTypeEncoding(method))
    }
    extensionLog("screen time: video report off")
}
