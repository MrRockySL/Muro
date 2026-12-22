import AppKit
import Combine
import MuroKit
@preconcurrency import UserNotifications

/// A notification when a new version of Muro is out (6.4).
///
/// Muro never used notifications before, and macOS shows its own box the
/// first time an app asks. So Muro asks in its own words first, once: a card
/// on Home right after the 6.4 What's New closes, or after the welcome on a
/// new install ("Know when Muro updates", Turn On or Not Now). Only Turn On
/// brings up the macOS box. Settings has the same choice as a switch, under
/// Software Update.
///
/// Notifications are for updates only, one per new version.
@MainActor
final class UpdateNotifications: NSObject, ObservableObject {
    static let shared = UpdateNotifications()

    static let enabledKey = "updateNotifications"
    private static let askedKey = "updateNotificationsAsked"
    private static let askDueKey = "updateNotificationsAskDue"
    private static let announcedKey = "lastAnnouncedUpdate"

    enum Permission { case unknown, notAsked, allowed, denied }

    /// What macOS says Muro may do.
    @Published private(set) var permission: Permission = .unknown
    /// Muro's own switch, in Settings.
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: UpdateNotifications.enabledKey)
    /// The ask card is on Home.
    @Published private(set) var askShowing = false
    /// The ask card was on screen this time (`HomeUpdateCard`). Behind an
    /// update card, or with another page open, it was not, and putting the
    /// gallery away then does not use up the one time it shows.
    private var askSeen = false

    private var watchers: [AnyCancellable] = []
    private var observers: [NSObjectProtocol] = []

    private override init() { super.init() }

    /// A real app bundle only: outside one (a `swift run` build),
    /// `UNUserNotificationCenter` stops the process.
    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return UNUserNotificationCenter.current()
    }

    /// From `applicationWillFinishLaunching`, so a click that opens Muro is
    /// not lost.
    func installDelegate() {
        center?.delegate = self
    }

    /// Once the app has launched.
    func start() {
        refreshPermission()
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { UpdateNotifications.shared.refreshPermission() }
        })
        // The ask shows once. If the gallery is put away while it is on
        // screen, it counts as answered and never comes back.
        GalleryVisibility.shared.$isHidden
            .removeDuplicates()
            .sink { hidden in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let notes = UpdateNotifications.shared
                        if hidden {
                            if notes.askShowing {
                                notes.askShowing = false
                                if notes.askSeen { UserDefaults.standard.set(true, forKey: Self.askedKey) }
                            }
                            notes.askSeen = false
                        } else {
                            notes.considerAsk()
                        }
                    }
                }
            }
            .store(in: &watchers)
    }

    /// Settings opening, and Muro coming to the front: the person may have
    /// changed it in System Settings.
    func refreshPermission() {
        guard let center else { return }
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { UpdateNotifications.shared.apply(status) }
            }
        }
    }

    private func apply(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: permission = .notAsked
        case .denied: permission = .denied
        default: permission = .allowed
        }
        // Allowed already (in System Settings) and never chosen in Muro.
        if permission == .allowed, UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
            setEnabled(true)
        }
        considerAsk()
    }

    private func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
    }

    // MARK: - The ask

    /// What's New closed after an update, or the welcome finished: the ask
    /// may show on Home now.
    func askSoon() {
        UserDefaults.standard.set(true, forKey: Self.askDueKey)
        considerAsk()
    }

    private func considerAsk() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.askDueKey), !defaults.bool(forKey: Self.askedKey) else {
            askShowing = false
            return
        }
        switch permission {
        case .unknown:
            return
        case .allowed, .denied:
            // Already decided, in System Settings or here: nothing to ask.
            defaults.set(true, forKey: Self.askedKey)
            askShowing = false
        case .notAsked:
            if !GalleryVisibility.shared.isHidden { askShowing = true }
        }
    }

    /// The ask card is on screen (`HomeUpdateCard`).
    func askWasSeen() {
        if askShowing { askSeen = true }
    }

    /// Turn On, on the ask card: now the macOS box.
    func turnOn() {
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        askShowing = false
        requestPermission()
    }

    /// Not Now, on the ask card. Settings can still turn it on.
    func notNow() {
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        askShowing = false
        setEnabled(false)
    }

    private func requestPermission() {
        guard let center else { return }
        setEnabled(true)
        center.requestAuthorization(options: [.alert]) { granted, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let notes = UpdateNotifications.shared
                    notes.setEnabled(granted)
                    notes.refreshPermission()
                }
            }
        }
    }

    // MARK: - Settings

    /// The switch under Software Update.
    var switchIsOn: Bool { enabled && permission != .denied }

    func setFromSettings(_ on: Bool) {
        guard on else {
            setEnabled(false)
            return
        }
        switch permission {
        case .notAsked:
            UserDefaults.standard.set(true, forKey: Self.askedKey)
            askShowing = false
            requestPermission()
        case .allowed, .unknown:
            setEnabled(true)
        case .denied:
            openSystemSettings()
        }
    }

    /// Notifications are turned off for Muro in System Settings, so only
    /// System Settings can turn them back on.
    func openSystemSettings() {
        let link = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id="
            + (Bundle.main.bundleIdentifier ?? "com.mrrockysl.muro")
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    // MARK: - The notification

    /// A new version was found. Once per version, and only when it is on.
    func announce(_ offer: UpdateOffer) {
        guard enabled, let center else { return }
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.announcedKey) != offer.key else { return }
        let title = L("A new version of Muro is available")
        let body = L("Muro %@ is ready. Click to update.", offer.version)
        let key = offer.key
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.threadIdentifier = "muro-update"
            let request = UNNotificationRequest(identifier: "muro-update", content: content, trigger: nil)
            center.add(request) { error in
                if let error {
                    updateLog.error("update notification not shown: \(error.localizedDescription, privacy: .public)")
                }
            }
            DispatchQueue.main.async {
                UserDefaults.standard.set(key, forKey: Self.announcedKey)
            }
        }
    }
}

extension UpdateNotifications: UNUserNotificationCenterDelegate {
    /// No banner while the gallery is in front: its card says it already.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let onScreen = !GalleryVisibility.shared.isHidden && NSApp.isActive
                completionHandler(onScreen ? [] : [.banner, .list])
            }
        }
    }

    /// A click opens Muro on Home, where the card has the Update button.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                UpdateCenter.shared.showHomeCard()
                // The same as pressing Home in the top bar.
                AppStore.shared.switchTab(.home)
                AppStore.shared.previewItem = nil
                StatusBarController.shared?.closePanel()
                showMainWindow()
                completionHandler()
            }
        }
    }
}
