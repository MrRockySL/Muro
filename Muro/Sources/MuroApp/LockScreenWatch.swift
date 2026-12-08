import AppKit
import CoreGraphics

/// Keeps this account's lock screen drawn when something outside this Muro
/// ends its extension.
///
/// Every account runs the extension for itself, and macOS ends them all at
/// once whenever Muro is opened in any account: it registers an app signed
/// the way Muro is again each time it is opened, and registering is
/// uninstalling and installing. The surfaces macOS drew the lock screen with
/// are then dead. It makes new ones after a while in the account that did it
/// and never in another one, so that account's lock screen stayed black until
/// a wallpaper was set there again (a Discord report, November 2026).
///
/// Now each Muro waits for its own extension to end, which costs nothing
/// until it does, and has macOS draw the lock screen again if macOS has not.
/// Only in the account on screen. One behind another has no real displays,
/// and what macOS built there came up black when its turn came (seen on a
/// real Mac, 2026-12-08). It is looked at the moment it is on screen again;
/// until then the screen before the password is a picture macOS draws itself.
@MainActor
final class LockScreenWatch {
    /// What the watch has to know from the app.
    struct Source {
        /// Muro has a lock screen in this account.
        var hasLockScreen: () -> Bool
        /// Muro's own windows cover every display's desktop, so macOS drawing
        /// its wallpapers again behind them is not seen.
        var coversDesktop: () -> Bool
        /// A lock screen or screen saver is being set right now.
        var isSetting: () -> Bool
    }

    private let source: Source
    private var exit: DispatchSourceProcess?
    private var check: Task<Void, Never>?
    private var restarts: [Date] = []

    /// How long macOS has to draw the lock screen again by itself. Short when
    /// nobody sees it being done, and long enough for macOS's own way, which
    /// took 27 to 58 seconds, when it would blank a desktop somebody sees.
    private static let patienceUnseen: TimeInterval = 2
    private static let patienceSeen: TimeInterval = 75

    /// At most this many restarts in ten minutes: enough for somebody opening
    /// Muro again and again when nobody sees it being done, and three when it
    /// blanks a desktop. Then it looks again after a minute rather than
    /// giving up.
    private static let limitUnseen = 20
    private static let limitSeen = 3
    private static let within: TimeInterval = 600

    init(_ source: Source) {
        self.source = source
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // The account's own displays are back, and Muro's windows with
            // them.
            Task { @MainActor in self?.look(after: 1, patience: 0) }
        }
    }

    /// Looks after `delay` whether the lock screen is drawn, and has macOS
    /// draw it if it still is not after `patience`.
    func look(after delay: TimeInterval = 0, patience: TimeInterval? = nil) {
        check?.cancel()
        check = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            await self?.settle(patience: patience)
        }
    }

    private func settle(patience given: TimeInterval?) async {
        let patience = given ?? (source.coversDesktop() ? Self.patienceUnseen : Self.patienceSeen)
        var deadline = Date().addingTimeInterval(patience)
        while !Task.isCancelled {
            guard Self.isOnScreen else { return }
            let (pid, drawn) = await Task.detached(priority: .utility) {
                (LockScreenService.ownExtensionPID(), LockScreenService.lockScreenIsDrawn())
            }.value
            if drawn || !source.hasLockScreen() {
                if let pid { wait(for: pid) }
                return
            }
            // Setting one starts it fresh by itself.
            if source.isSetting() { deadline = Date().addingTimeInterval(Self.patienceUnseen) }
            if Date() >= deadline { break }
            try? await Task.sleep(for: .seconds(1))
        }
        guard !Task.isCancelled else { return }
        restarts.removeAll { $0.timeIntervalSinceNow < -Self.within }
        guard restarts.count < (source.coversDesktop() ? Self.limitUnseen : Self.limitSeen) else {
            look(after: 60)
            return
        }
        restarts.append(Date())
        await Task.detached(priority: .userInitiated) { LockScreenService.drawLockScreenAgain() }.value
        guard !Task.isCancelled else { return }
        look(after: 2, patience: 10)
    }

    private func wait(for pid: pid_t) {
        exit?.cancel()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.exit?.cancel()
                self?.exit = nil
                self?.look(after: 1)
            }
        }
        source.resume()
        exit = source
    }

    /// Whether this account is the one on screen, rather than logged in
    /// behind another.
    private static var isOnScreen: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["kCGSSessionOnConsoleKey"] as? Bool ?? true
    }
}
