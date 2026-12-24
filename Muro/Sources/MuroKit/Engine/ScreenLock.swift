import CoreGraphics

/// Whether the screen is locked right now.
///
/// `com.apple.screenIsLocked` is only posted when the screen locks. A
/// wallpaper put up while it is already locked, on a display plugged in then
/// or by Muro starting again, never hears it, and played behind the lock
/// screen until the next lock.
enum ScreenLock {
    static var isLocked: Bool {
        isLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    /// macOS only has the key while the screen is locked, so no key, or no
    /// session at all, is not locked.
    static func isLocked(session: [String: Any]?) -> Bool {
        session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
