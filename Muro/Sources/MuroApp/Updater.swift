import AppKit
import Combine
import Darwin
import MuroKit
@preconcurrency import Sparkle
import os

/// Muro updates itself, with Sparkle (MIT licence, THIRD_PARTY_NOTICES.md).
///
/// Muro looks for a new version by itself, about once an hour. Nothing is
/// downloaded until someone presses Update; then Muro downloads it, closes
/// for a moment, puts the new version in its place and opens again by
/// itself. Nobody downloads a DMG a second time.
///
/// Sparkle's own windows never show. `SparkleDriver` hands each step to
/// `UpdateCenter`, and Muro shows it in its own look: a card on Home, a card
/// in the menu bar panel, the Software Update row in Settings and a blue dot
/// on the menu bar icon (designed in Figma, row UPDATES INSIDE MURO).
///
/// Every update is signed. Sparkle installs one only when its EdDSA signature
/// matches the public key build-app.sh writes into Info.plist
/// (`SUPublicEDKey`). The private half is a file on the owner's Mac and
/// nowhere else, and it signs each release's DMG (`muro-publish appcast`).
/// The list Sparkle reads, the appcast, sits on Muro's own server beside the
/// catalog (`SUFeedURL`).
///
/// Where Muro cannot replace itself (opened straight from the DMG, moved
/// into a folder this account cannot write to, or a build without the key),
/// it asks GitHub instead, as every Muro before 6.4 did, and the card offers
/// the download.
///
/// Two hidden switches exist for testing, both off by default:
///
///     defaults write com.mrrockysl.muro updateFeedURL https://…/appcast.xml
///     defaults write com.mrrockysl.muro updateCheckSeconds 60
@MainActor
final class UpdateCenter: ObservableObject {
    static let shared = UpdateCenter()

    /// The hidden test switches above.
    nonisolated static let feedOverrideKey = "updateFeedURL"
    nonisolated static let intervalKey = "updateCheckSeconds"

    // MARK: What the screens show

    enum Status: Equatable {
        case none
        /// Found, waiting for someone to press Update.
        case available(UpdateOffer)
        case downloading(UpdateOffer, received: Int64, total: Int64)
        /// Downloaded and checked: Muro is about to close and open again.
        case installing(UpdateOffer)
        /// The download or the install stopped. Try Again starts over.
        case failed(UpdateOffer)

        var offer: UpdateOffer? {
            switch self {
            case .none: return nil
            case .available(let offer), .installing(let offer), .failed(let offer): return offer
            case .downloading(let offer, _, _): return offer
            }
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }

        /// The blue dot on the menu bar icon and on What's New: something is
        /// waiting for a press.
        var wantsAttention: Bool {
            switch self {
            case .available, .failed: return true
            default: return false
            }
        }
    }

    /// A check someone asked for, from Settings or the menu bar. Kept apart
    /// from `status`, so asking again while an update waits never hides it.
    enum CheckStatus: Equatable { case idle, checking, upToDate, failed }

    @Published private(set) var status: Status = .none
    @Published private(set) var checkStatus: CheckStatus = .idle
    /// The last check, asked for or not, found nothing newer. Settings then
    /// says "Muro 6.4 is the latest version" instead of only the number.
    @Published private(set) var lastCheckFoundNothing = false
    /// × on the Home card: hidden until the gallery opens again. The menu
    /// bar and Settings keep offering the update meanwhile.
    @Published private(set) var homeCardHidden = false
    /// Whether Sparkle runs, so Update puts the new version in by itself.
    @Published private(set) var updatesItself = false

    // MARK: Sparkle

    private var updater: SPUUpdater?
    private let driver = SparkleDriver()
    private let sparkleDelegate = SparkleDelegate()

    /// Sparkle's question "install it?", held until Update is pressed. A
    /// found update is never downloaded before that (owner, 2026-12-21).
    private var pendingReply: ((SPUUserUpdateChoice) -> Void)?
    private var pendingSince: Date?
    /// The stage of the held update. Anything but `.notDownloaded` means an
    /// earlier run already downloaded it, so Update only has to put it in.
    private var pendingStage: SPUUserUpdateStage = .notDownloaded
    private var cancelDownload: (() -> Void)?
    /// Update was pressed while Sparkle held no question, so the next update
    /// found is put in at once.
    private var wantsInstall = false
    /// A check someone asked for while a background one was running.
    private var userCheckQueued = false
    /// Sparkle asked Muro to quit for the update, and how to have it ask once
    /// more. Kept until Muro is gone.
    private var askToQuitAgain: (() -> Void)?
    private var sheetWatch: NSObjectProtocol?
    /// Looking again for a newer version while an older one waits.
    private enum Refresh { case none, dismissing, checking }
    private var refresh = Refresh.none
    private var expected: Int64 = 0
    private var received: Int64 = 0
    private var shownPercent = -1

    // MARK: Checking

    private var started = false
    private var timer: Timer?
    private var lastCheck = Date.distantPast
    private var checkStartedAt = Date.distantPast
    private var checkGeneration = 0
    private var watchers: [AnyCancellable] = []
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// How often Muro looks: once an hour, or the hidden test interval.
    private var interval: TimeInterval {
        let custom = UserDefaults.standard.double(forKey: Self.intervalKey)
        return custom >= 30 ? custom : 3600
    }

    // MARK: - Starting

    /// Once, at launch.
    func start() {
        guard !started else { return }
        started = true
        if let reason = Self.reasonItCannotUpdateItself() {
            updateLog.notice("Muro offers the download instead of updating itself: \(reason, privacy: .public)")
        } else {
            let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                     userDriver: driver, delegate: sparkleDelegate)
            do {
                try updater.start()
                // Muro decides when to look (`schedule`), and nothing is
                // downloaded before Update is pressed. Info.plist says the
                // same; this keeps it so if a stored setting ever says not.
                if updater.automaticallyChecksForUpdates { updater.automaticallyChecksForUpdates = false }
                if updater.automaticallyDownloadsUpdates { updater.automaticallyDownloadsUpdates = false }
                self.updater = updater
                updateLog.notice("updater started, feed \(updater.feedURL?.absoluteString ?? "none", privacy: .public)")
            } catch {
                updateLog.error("updater did not start: \(error.localizedDescription, privacy: .public)")
            }
        }
        updatesItself = updater != nil
        schedule()
        // × keeps the Home card away until the gallery is opened again.
        GalleryVisibility.shared.$isHidden
            .removeDuplicates()
            .sink { hidden in
                guard !hidden else { return }
                Task { @MainActor in UpdateCenter.shared.homeCardHidden = false }
            }
            .store(in: &watchers)
    }

    /// Why Sparkle cannot replace this copy of Muro, or nil when it can.
    /// Sparkle would ask for an administrator's password to write where this
    /// account cannot, and Muro never asks anyone for one.
    private static func reasonItCannotUpdateItself() -> String? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let key = info["SUPublicEDKey"] as? String, !key.isEmpty else { return "no signing key in this build" }
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return "not running from an app bundle" }
        if bundle.path.contains("/AppTranslocation/") { return "macOS opened a temporary copy" }
        if (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            return "running from a read-only disk"
        }
        let files = FileManager.default
        guard files.isWritableFile(atPath: bundle.path),
              files.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
        else { return "this account cannot write to \(bundle.deletingLastPathComponent().path)" }
        return nil
    }

    /// About 20 seconds after launch, every hour after that, and when Muro
    /// comes to the front after 15 minutes or more without a look.
    private func schedule() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            UpdateCenter.shared.checkInBackground()
        }
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            Task { @MainActor in UpdateCenter.shared.checkInBackground() }
        }
        timer.tolerance = min(60, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                let center = UpdateCenter.shared
                if Date().timeIntervalSince(center.lastCheck) > min(15 * 60, center.interval) {
                    center.checkInBackground()
                }
            }
        })
    }

    // MARK: - What people press

    /// Check for Updates, in the menu bar, and Check Now, in Settings.
    func checkNow() {
        guard started else { return }
        beginCheck()
        guard let updater else {
            Task { await checkGitHub(userInitiated: true) }
            return
        }
        switch status {
        case .downloading, .installing:
            // Already on its way, and the screens show it.
            endCheck(.idle)
            return
        default:
            break
        }
        lastCheck = Date()
        if updater.canCheckForUpdates {
            // With an update already waiting, Sparkle brings it forward
            // (`showUpdateInFocus`) instead of checking again.
            updater.checkForUpdates()
        } else {
            // A background look is running. Its answer, or the check that
            // follows it, settles this one.
            userCheckQueued = true
        }
    }

    /// Update, and Try Again after a failure.
    func install() {
        guard let offer = status.offer else { return }
        homeCardHidden = false
        if offer.manualOnly || updater == nil {
            openDownload()
            return
        }
        if case .installing = status { return }
        if case .downloading = status { return }
        if let reply = pendingReply {
            pendingReply = nil
            pendingSince = nil
            if pendingStage != .notDownloaded {
                // Downloaded on an earlier run: Sparkle unpacks it if it has
                // not yet, closes Muro and opens the new one straight away.
                UpdateRelaunch.arm(build: offer.build)
                status = .installing(offer)
            } else {
                startProgress(offer)
            }
            updateLog.notice("update pressed: \(offer.key, privacy: .public)")
            reply(.install)
            return
        }
        // Sparkle holds no question (the update failed, or a newer one is
        // being looked for). Look now and put in whatever is found.
        wantsInstall = true
        startProgress(offer)
        whenSparkleIsFree {
            let center = UpdateCenter.shared
            guard center.wantsInstall, let updater = center.updater else { return }
            center.lastCheck = Date()
            updater.checkForUpdates()
        } timedOut: {
            let center = UpdateCenter.shared
            guard center.wantsInstall else { return }
            center.wantsInstall = false
            center.status = .failed(offer)
        }
    }

    /// Cancel, while it downloads.
    func cancel() {
        guard case .downloading(let offer, _, _) = status else { return }
        wantsInstall = false
        let cancel = cancelDownload
        cancelDownload = nil
        status = .available(offer)
        cancel?()
        updateLog.notice("download cancelled")
    }

    /// Download, where Muro cannot put the new version in by itself, and
    /// beside Try Again: the DMG from GitHub.
    func openDownload() {
        guard let offer = status.offer else { return }
        NSWorkspace.shared.open(offer.manualURL)
    }

    /// × on the Home card.
    func hideHomeCard() {
        homeCardHidden = true
    }

    /// A notification about an update was clicked.
    func showHomeCard() {
        homeCardHidden = false
    }

    /// The menu bar panel opening: an old "up to date" or "could not check"
    /// would read as news.
    func clearCheckResult() {
        guard checkStatus == .upToDate || checkStatus == .failed else { return }
        checkStatus = .idle
    }

    // MARK: - Looking by itself

    func checkInBackground() {
        guard started else { return }
        switch status {
        case .downloading, .installing: return
        default: break
        }
        guard let updater else {
            lastCheck = Date()
            Task { await checkGitHub(userInitiated: false) }
            return
        }
        if pendingReply != nil {
            // Sparkle holds the waiting update, and while it does it cannot
            // look again. After about an interval, let it go and look, so a
            // newer version that came out meanwhile replaces it.
            guard let since = pendingSince, Date().timeIntervalSince(since) >= interval * 0.9 else { return }
            lookForNewerVersion()
            return
        }
        guard !updater.sessionInProgress else { return }
        lastCheck = Date()
        updater.checkForUpdatesInBackground()
    }

    private func lookForNewerVersion() {
        guard let reply = pendingReply else { return }
        pendingReply = nil
        pendingSince = nil
        refresh = .dismissing
        // Dismiss is not Skip: the same version is found again at once.
        reply(.dismiss)
        whenSparkleIsFree {
            let center = UpdateCenter.shared
            guard center.refresh == .dismissing, let updater = center.updater else { return }
            center.refresh = .checking
            center.lastCheck = Date()
            updater.checkForUpdatesInBackground()
        } timedOut: {
            UpdateCenter.shared.refresh = .none
        }
    }

    /// Runs `action` once Sparkle has no session going, or `timedOut` after
    /// about 30 seconds.
    private func whenSparkleIsFree(_ action: @escaping @MainActor () -> Void,
                                   timedOut: @escaping @MainActor () -> Void) {
        func attempt(_ tries: Int) {
            guard let updater = UpdateCenter.shared.updater else { return }
            if !updater.sessionInProgress {
                action()
            } else if tries <= 0 {
                timedOut()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    MainActor.assumeIsolated { attempt(tries - 1) }
                }
            }
        }
        attempt(60)
    }

    // MARK: - The GitHub check

    /// Where Sparkle cannot run: GitHub's newest release, as before 6.4. The
    /// card then offers its DMG.
    private func checkGitHub(userInitiated: Bool) async {
        guard let url = URL(string: "https://api.github.com/repos/MrRockySL/Muro/releases/latest") else { return }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let release = ReleaseInfo.from(json: json)
        else {
            if userInitiated { endCheck(.failed) }
            return
        }
        if AppVersion.isNewer(release.version, than: AppStore.appVersion) {
            let offer = UpdateOffer(version: release.version, build: "", size: nil,
                                    manualURL: release.downloadURL ?? release.page, manualOnly: true)
            lastCheckFoundNothing = false
            present(offer)
            if userInitiated { endCheck(.idle) }
        } else {
            lastCheckFoundNothing = true
            if case .available = status { status = .none }
            if userInitiated { endCheck(.upToDate) }
        }
    }

    // MARK: - Check status

    private func beginCheck() {
        checkGeneration += 1
        checkStartedAt = Date()
        checkStatus = .checking
    }

    /// The spinner stays at least 0.6 s, so a fast answer does not flicker.
    private func endCheck(_ result: CheckStatus) {
        guard checkStatus == .checking else {
            if result != .idle { checkStatus = result }
            return
        }
        let generation = checkGeneration
        let wait = max(0, 0.6 - Date().timeIntervalSince(checkStartedAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated {
                let center = UpdateCenter.shared
                guard center.checkGeneration == generation else { return }
                center.checkStatus = result
            }
        }
    }

    // MARK: - Showing an update

    /// A found update, waiting for Update.
    private func present(_ offer: UpdateOffer) {
        if status.offer?.key != offer.key { homeCardHidden = false }
        switch status {
        case .downloading, .installing: return
        default: status = .available(offer)
        }
        UpdateNotifications.shared.announce(offer)
    }

    private func startProgress(_ offer: UpdateOffer) {
        expected = offer.size ?? 0
        received = 0
        shownPercent = -1
        status = .downloading(offer, received: 0, total: expected)
    }

    /// Once per percent, not once per piece: a download arrives in thousands
    /// of pieces, and each one redrew Home, the menu bar and Settings.
    private func publishProgress(force: Bool = false) {
        guard case .downloading(let offer, _, _) = status else { return }
        let percent = expected > 0 ? Int(min(100, received * 100 / expected)) : 0
        guard force || percent != shownPercent else { return }
        shownPercent = percent
        status = .downloading(offer, received: received, total: expected)
    }

    /// "6.5", or "6.4 (223)" for a test build that only moves the build
    /// number, so it never reads as the version already here.
    private static func offer(from item: SUAppcastItem) -> UpdateOffer {
        let shown = item.displayVersionString
        let version = shown == AppStore.appVersion ? "\(shown) (\(item.versionString))" : shown
        return UpdateOffer(
            version: version,
            build: item.versionString,
            size: item.contentLength > 0 ? Int64(item.contentLength) : nil,
            manualURL: Appcast.trustedDownload(item.fileURL),
            manualOnly: item.isInformationOnlyUpdate
        )
    }

    // MARK: - Sparkle's steps (from SparkleDriver and SparkleDelegate)

    fileprivate func sparkleUserCheckStarted() {
        // Update and Try Again look at the list again before downloading.
        // That look is part of the download the screens already show, not a
        // check anyone asked for, so "Checking for updates" stays away.
        guard !wantsInstall else { return }
        if checkStatus != .checking { beginCheck() }
    }

    fileprivate func sparkleFound(_ item: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let offer = Self.offer(from: item)
        updateLog.notice("update found: \(offer.key, privacy: .public), stage \(state.stage.rawValue), asked \(state.userInitiated)")
        refresh = .none
        userCheckQueued = false
        lastCheckFoundNothing = false
        if checkStatus == .checking { endCheck(.idle) }

        if offer.manualOnly {
            // Nothing to download: the appcast points to a page instead.
            reply(.dismiss)
            present(offer)
            return
        }
        if wantsInstall {
            wantsInstall = false
            homeCardHidden = false
            if state.stage != .notDownloaded {
                UpdateRelaunch.arm(build: offer.build)
                status = .installing(offer)
            } else {
                startProgress(offer)
            }
            reply(.install)
            return
        }
        pendingReply = reply
        pendingSince = Date()
        pendingStage = state.stage
        present(offer)
    }

    fileprivate func sparkleNotFound(acknowledgement: @escaping () -> Void) {
        // Only for a check someone asked for.
        lastCheckFoundNothing = true
        if wantsInstall {
            // The version that was offered is gone from the list.
            wantsInstall = false
            status = .none
        } else if pendingReply == nil, case .available = status {
            status = .none
        }
        userCheckQueued = false
        endCheck(.upToDate)
        acknowledgement()
    }

    fileprivate func sparkleError(_ error: Error, acknowledgement: @escaping () -> Void) {
        updateLog.error("update error: \(error.localizedDescription, privacy: .public)")
        cancelDownload = nil
        stopAskingToQuit()
        switch status {
        case .downloading(let offer, _, _), .installing(let offer):
            pendingReply = nil
            status = .failed(offer)
            homeCardHidden = false
        default:
            break
        }
        if wantsInstall, let offer = status.offer {
            wantsInstall = false
            status = .failed(offer)
        }
        userCheckQueued = false
        if checkStatus == .checking { endCheck(.failed) }
        acknowledgement()
    }

    fileprivate func sparkleDownloadStarted(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        received = 0
        publishProgress(force: true)
    }

    fileprivate func sparkleExpected(_ length: UInt64) {
        expected = Int64(length)
        publishProgress(force: true)
    }

    fileprivate func sparkleReceived(_ length: UInt64) {
        received += Int64(length)
        publishProgress()
    }

    fileprivate func sparkleExtracting() {
        cancelDownload = nil
        guard let offer = status.offer else { return }
        status = .installing(offer)
    }

    fileprivate func sparkleReady(reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // Downloaded, checked and unpacked. Update was pressed already, so
        // Muro closes now and opens again as the new version.
        if let offer = status.offer {
            UpdateRelaunch.arm(build: offer.build)
            status = .installing(offer)
        }
        updateLog.notice("update ready, relaunching")
        reply(.install)
    }

    /// Sparkle has asked Muro to quit. macOS says no while a sheet is open (a
    /// playlist being edited, a question waiting for an answer), and the
    /// update would then wait for someone to quit Muro by hand. So Muro is
    /// asked again when that sheet closes, and nothing in it is lost. What's
    /// New never holds it up (`QuitsWhileOpen`).
    fileprivate func sparkleInstalling(terminated: Bool, askAgain: @escaping () -> Void) {
        guard let offer = status.offer else { return }
        status = .installing(offer)
        guard !terminated else { return }
        askToQuitAgain = askAgain
        guard sheetWatch == nil else { return }
        sheetWatch = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndSheetNotification, object: nil, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { UpdateCenter.shared.askToQuitAgain?() }
            }
        }
    }

    private func stopAskingToQuit() {
        askToQuitAgain = nil
        if let sheetWatch { NotificationCenter.default.removeObserver(sheetWatch) }
        sheetWatch = nil
    }

    fileprivate func sparkleDismissed() {
        pendingReply = nil
        pendingSince = nil
        cancelDownload = nil
        switch status {
        case .downloading(let offer, _, _):
            // Stopped without an error: cancelled.
            if !wantsInstall { status = .available(offer) }
        default:
            // Installing stays (Muro is closing), a failure stays on screen,
            // and a waiting update stays: Update looks again.
            break
        }
    }

    fileprivate func sparkleInFocus() {
        // Check for Updates while an update waits or downloads: it is on
        // screen already, so the check only stops spinning.
        homeCardHidden = false
        if checkStatus == .checking { endCheck(.idle) }
    }

    fileprivate func sparkleFoundNothing() {
        lastCheckFoundNothing = true
        if refresh == .checking, pendingReply == nil, case .available = status {
            // The waiting version is no longer in the list.
            status = .none
        }
    }

    fileprivate func sparkleCycleFinished(error: Error?) {
        if refresh == .checking { refresh = .none }
        if let error = error as NSError?, error.domain == SUSparkleErrorDomain, error.code != 1001 {
            updateLog.notice("update cycle ended: \(error.localizedDescription, privacy: .public)")
        }
        // A check asked for during a background look: if that look found
        // nothing to show, ask properly now, so the answer is said out loud.
        guard userCheckQueued else { return }
        userCheckQueued = false
        guard pendingReply == nil, status.offer == nil, updater != nil else {
            endCheck(.idle)
            return
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let center = UpdateCenter.shared
                if let updater = center.updater, updater.canCheckForUpdates {
                    updater.checkForUpdates()
                } else {
                    center.endCheck(.idle)
                }
            }
        }
    }

    fileprivate func sparkleWillRelaunch() {
        if let offer = status.offer { UpdateRelaunch.arm(build: offer.build) }
    }
}

/// One new version of Muro, as the cards show it.
struct UpdateOffer: Equatable {
    /// "6.5", the way people read it.
    var version: String
    /// The build number Sparkle compares. Empty for an offer from GitHub.
    var build: String
    /// The download's size in bytes, when the appcast says it.
    var size: Int64?
    /// The DMG, or the release page: where Download goes.
    var manualURL: URL
    /// Muro cannot put this one in by itself, so the card offers Download.
    var manualOnly: Bool

    var key: String { build.isEmpty ? version : "\(version) (\(build))" }
}

// MARK: - Sparkle's side

/// Sparkle's steps, passed to `UpdateCenter`. Sparkle calls every method
/// here on the main thread.
@MainActor
private final class SparkleDriver: NSObject, SPUUserDriver {
    private var center: UpdateCenter { UpdateCenter.shared }

    func show(_ request: SPUUpdatePermissionRequest,
              reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // Info.plist answers this, so Sparkle has no reason to ask. If it
        // ever does: Muro does its own checking, and nothing about this Mac
        // is sent.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        center.sparkleUserCheckStarted()
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        center.sparkleFound(appcastItem, state: state, reply: reply)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        center.sparkleNotFound(acknowledgement: acknowledgement)
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        center.sparkleError(error, acknowledgement: acknowledgement)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        center.sparkleDownloadStarted(cancellation: cancellation)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        center.sparkleExpected(expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        center.sparkleReceived(length)
    }

    func showDownloadDidStartExtractingUpdate() {
        center.sparkleExtracting()
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        center.sparkleReady(reply: reply)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        center.sparkleInstalling(terminated: applicationTerminated, askAgain: retryTerminatingApplication)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func showUpdateInFocus() {
        center.sparkleInFocus()
    }

    func dismissUpdateInstallation() {
        center.sparkleDismissed()
    }
}

@MainActor
private final class SparkleDelegate: NSObject, SPUUpdaterDelegate {
    private var center: UpdateCenter { UpdateCenter.shared }

    /// The hidden test list, when one is set; Info.plist's otherwise.
    func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: UpdateCenter.feedOverrideKey)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        center.sparkleFoundNothing()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        center.sparkleCycleFinished(error: error)
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        updateLog.notice("update stopped: \(error.localizedDescription, privacy: .public)")
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        updateLog.notice("installing \(item.displayVersionString, privacy: .public) (\(item.versionString, privacy: .public))")
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        center.sparkleWillRelaunch()
    }
}

// MARK: - After an update

/// What a launch needs to know about updates.
enum UpdateRelaunch {
    private static let armedBuildKey = "updateRelaunchBuild"
    private static let armedAtKey = "updateRelaunchAt"
    private static let lastRunBuildKey = "lastRunBuild"

    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    /// Set as the update goes in: the new Muro opens on its gallery, so
    /// What's New shows what changed.
    static func arm(build: String) {
        let defaults = UserDefaults.standard
        defaults.set(build, forKey: armedBuildKey)
        defaults.set(Date().timeIntervalSince1970, forKey: armedAtKey)
    }

    /// True once, on the first launch of the build Update installed, within
    /// ten minutes of it. A failed install leaves the old Muro, whose build
    /// does not match, so a later start never opens the gallery by itself.
    static func consume() -> Bool {
        let defaults = UserDefaults.standard
        defer {
            defaults.removeObject(forKey: armedBuildKey)
            defaults.removeObject(forKey: armedAtKey)
        }
        guard let build = defaults.string(forKey: armedBuildKey), !build.isEmpty else { return false }
        let at = defaults.double(forKey: armedAtKey)
        guard Date().timeIntervalSince1970 - at < 600 else { return false }
        return build == currentBuild
    }

    /// Whether this is the first launch of this build: after an update, from
    /// Update or a DMG, or a new test build. A Mac that never wrote it down
    /// (every Muro before 6.4) counts as one. Worked out once per launch.
    static let isFirstLaunchOfBuild: Bool = {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: lastRunBuildKey)
        defaults.set(currentBuild, forKey: lastRunBuildKey)
        return previous != currentBuild
    }()
}

/// When a process started, from the kernel's own record.
func processStartDate(_ pid: pid_t) -> Date? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)
        + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
}

let updateLog = Logger(subsystem: "com.mrrockysl.muro", category: "update")
