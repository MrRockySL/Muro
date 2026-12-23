import Foundation
import AppKit
import MuroKit

/// Runs one automation, and the playlist rotation too.
///
/// This replaces the old playlist timer rather than sitting beside it. That
/// timer counted ticks on the default run loop mode, so it stalled while a
/// menu was open, never fired across sleep, drifted, and forgot where it was
/// on every relaunch. All four are fixed here in one place:
///
/// - absolute deadlines held as a `Date`, never a tick count, so nothing drifts
/// - the timer is added in `.common` mode, so menus and scrolling cannot delay it
/// - it re-evaluates on wake, so sleeping through a step lands on the wallpaper
///   that should be showing now rather than the next one in the list
/// - where it is and when the step started are persisted, so quitting mid step
///   resumes in the right place
///
/// A playlist changes on the clock, at :00 and :30 for every 30 minutes and
/// so on (see `PlaylistClock`). An automation keeps the timing it always had.
///
/// Only one schedule runs at a time. Starting a playlist stops any automation
/// and the other way round, because both drive the same one wallpaper.
///
/// That is one schedule per place. The desktop has this scheduler, and the
/// lock screen and the screen saver each have one of their own beside it, so
/// all three can run at once. Each keeps its own state under its own
/// `keyPrefix`; the desktop's has none, so its saved state is where it always
/// was.
@MainActor
final class AutomationScheduler {
    /// What the scheduler should apply, handed back to the store rather than
    /// applied here, so there is still exactly one place that sets wallpapers.
    var apply: ((String) -> Void)?
    var currentIDForOrdering: (() -> String?)?
    /// Whether a playlist's step can put a wallpaper up here now. The
    /// playlist goes past one that cannot (see `PlaylistOrder`).
    var canShow: ((String) -> Bool)?

    private(set) var automations: [Automation] = []
    private(set) var playlists: [Playlist] = []

    private var timer: Timer?
    /// A shuffled playlist's turns (`PlaylistOrder.Shuffle`), kept between
    /// launches so quitting does not start its round over. What comes next is
    /// in it already, so a Mac that keeps only what it plays can have it
    /// ready.
    private var turns: PlaylistOrder.Shuffle? {
        didSet {
            guard turns != oldValue else { return }
            defaults.set(turns.flatMap { try? JSONEncoder().encode($0) }, forKey: prefix + Keys.shuffle)
        }
    }
    /// The wallpaper a playlist last asked for. It can take a moment to go
    /// up, or a download when this Mac keeps only what it plays, and until
    /// then the one before it is still what is showing.
    private var asked: String?
    private let defaults = UserDefaults.standard
    private let prefix: String

    private(set) var activeAutomationID: String? {
        didSet { defaults.set(activeAutomationID, forKey: prefix + Keys.automation) }
    }
    private(set) var activePlaylistID: String? {
        didSet { defaults.set(activePlaylistID, forKey: prefix + Keys.playlist) }
    }
    private var stepIndex: Int {
        didSet { defaults.set(stepIndex, forKey: prefix + Keys.stepIndex) }
    }
    private var stepStartedAt: Date {
        didSet { defaults.set(stepStartedAt.timeIntervalSince1970, forKey: prefix + Keys.stepStarted) }
    }

    private enum Keys {
        static let automation = "activeAutomation"
        static let playlist = "activePlaylist"
        static let stepIndex = "automationStepIndex"
        static let stepStarted = "automationStepStartedAt"
        static let shuffle = "playlistShuffle"
    }

    init(keyPrefix: String = "") {
        prefix = keyPrefix
        activeAutomationID = defaults.string(forKey: prefix + Keys.automation)
        activePlaylistID = defaults.string(forKey: prefix + Keys.playlist)
        stepIndex = defaults.integer(forKey: prefix + Keys.stepIndex)
        let stored = defaults.double(forKey: prefix + Keys.stepStarted)
        stepStartedAt = stored > 0 ? Date(timeIntervalSince1970: stored) : Date()
        turns = defaults.data(forKey: prefix + Keys.shuffle)
            .flatMap { try? JSONDecoder().decode(PlaylistOrder.Shuffle.self, from: $0) }

        // A Mac that slept through three steps must wake up showing the right
        // wallpaper, not carry on from where it dozed off.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reevaluate() }
        }

        // A playlist follows the clock, so it has to hear when the clock
        // itself moves: set by hand, or a new time zone after a flight.
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.clockChanged() }
            }
        }
    }

    // MARK: - What is running

    var activeAutomation: Automation? {
        automations.first { $0.id == activeAutomationID }
    }

    var activePlaylist: Playlist? {
        playlists.first { $0.id == activePlaylistID }
    }

    var runningName: String? {
        activeAutomation?.name ?? activePlaylist?.name
    }

    /// What this schedule shows now and next, which a Mac that keeps only what
    /// it plays must have here. Empty when nothing runs.
    func comingWallpaperIDs() -> [String] {
        if let automation = activeAutomation, !automation.steps.isEmpty {
            let steps = automation.steps
            switch automation.mode {
            case .timer:
                let index = min(max(stepIndex, 0), steps.count - 1)
                return [steps[index].wallpaperID, steps[(index + 1) % steps.count].wallpaperID]
            case .clock:
                let minute = Self.minuteOfDay()
                return [automation.clockStepOrLast(at: minute), automation.nextClockStep(after: minute)]
                    .compactMap { $0?.wallpaperID }
            }
        }
        guard let playlist = activePlaylist, !playlist.wallpaperIDs.isEmpty else { return [] }
        let ids = playlist.wallpaperIDs
        let current = currentIDForOrdering?()
        // Not showing one of its own yet, or a step still on its way here:
        // what it asked for last is what it wants, or the first before that.
        let asked = self.asked.flatMap { ids.contains($0) ? $0 : nil }
        let now = current.flatMap { ids.contains($0) ? $0 : nil } ?? asked ?? ids[0]
        var coming = [now]
        if let asked, asked != now { coming.append(asked) }
        guard ids.count > 1 else { return coming }
        let next: String?
        if playlist.shuffle {
            var round = turns(for: playlist)
            var random = SystemRandomNumberGenerator()
            next = round.peek(in: ids, current: asked ?? current, canShow: showable, using: &random)
            turns = round
        } else {
            next = PlaylistOrder.next(after: asked ?? now, in: ids, forward: true, canShow: showable)
        }
        return coming + (next.map { [$0] } ?? [])
    }

    /// Puts a playlist's wallpaper up, remembering it was asked for.
    private func show(_ id: String) {
        asked = id
        apply?(id)
    }

    private func showable(_ id: String) -> Bool { canShow?(id) ?? true }

    /// The round a shuffled playlist is in. A playlist that has none yet, or
    /// another one that played here before, starts a fresh one.
    private func turns(for playlist: Playlist) -> PlaylistOrder.Shuffle {
        if let turns, turns.playlistID == playlist.id { return turns }
        return PlaylistOrder.Shuffle(playlistID: playlist.id)
    }

    /// Called whenever the library's schedules change on disk or in the app.
    func update(automations: [Automation], playlists: [Playlist]) {
        let step = activeAutomation?.steps[safe: stepIndex]
        self.automations = automations
        self.playlists = playlists
        // A schedule that was edited, emptied or deleted while running must
        // not keep a stale timer alive.
        if activeAutomationID != nil, activeAutomation?.steps.isEmpty ?? true {
            stopAutomation()
        } else if activePlaylistID != nil, activePlaylist?.wallpaperIDs.isEmpty ?? true {
            stopPlaylist()
        } else {
            if let automation = activeAutomation, automation.mode == .timer {
                keepPlace(in: automation, on: step)
            }
            schedule()
        }
    }

    /// Deleting a wallpaper takes its steps out of a running automation, so
    /// the step it is on can move. Counting from the old place skipped a
    /// step, and past the end there was none to time: the automation stood
    /// still, still saying Playing, until the Mac next woke from sleep.
    private func keepPlace(in automation: Automation, on step: Automation.Step?) {
        if let step, let index = automation.steps.firstIndex(where: { $0.id == step.id }) {
            stepIndex = index
        } else if stepIndex >= automation.steps.count {
            stepIndex = 0
            stepStartedAt = Date()
            applyCurrent(of: automation)
        }
    }

    // MARK: - Start and stop

    func startAutomation(_ automation: Automation) {
        guard !automation.steps.isEmpty else { return }
        activePlaylistID = nil
        activeAutomationID = automation.id
        stepIndex = 0
        stepStartedAt = Date()
        applyCurrent(of: automation)
        schedule()
    }

    func stopAutomation() {
        activeAutomationID = nil
        cancelTimer()
    }

    func startPlaylist(_ playlist: Playlist) {
        guard !playlist.wallpaperIDs.isEmpty else { return }
        activeAutomationID = nil
        activePlaylistID = playlist.id
        stepIndex = 0
        stepStartedAt = Date()
        // A shuffled playlist starts a round of its own, on any of its
        // wallpapers. It used to start on the first one every time, shuffled
        // or not.
        let ids = playlist.wallpaperIDs
        var first: String?
        if playlist.shuffle {
            var round = PlaylistOrder.Shuffle(playlistID: playlist.id)
            var random = SystemRandomNumberGenerator()
            first = round.next(in: ids, current: currentIDForOrdering?(), canShow: showable, using: &random)
            turns = round
        }
        show(first ?? ids.first(where: showable) ?? ids[0])
        schedule()
    }

    func stopPlaylist() {
        activePlaylistID = nil
        cancelTimer()
    }

    func stopEverything() {
        activeAutomationID = nil
        activePlaylistID = nil
        cancelTimer()
    }

    /// Manual step, used by the menu bar's next/previous.
    func advancePlaylist(forward: Bool) {
        guard let playlist = activePlaylist else { return }
        let ids = playlist.wallpaperIDs
        guard !ids.isEmpty else { return }
        let current = currentIDForOrdering?()
        let next: String?
        if playlist.shuffle {
            var round = turns(for: playlist)
            var random = SystemRandomNumberGenerator()
            next = forward
                ? round.next(in: ids, current: current, canShow: showable, using: &random)
                : round.previous(in: ids, current: current, canShow: showable, using: &random)
            turns = round
        } else {
            next = PlaylistOrder.next(after: current, in: ids, forward: forward, canShow: showable)
        }
        // Nil when none of the others can be shown: what is up stays, and the
        // next step looks again.
        if let next { show(next) }
        stepStartedAt = Date()
        schedule()
    }

    /// Puts a wallpaper that still exists on screen now. For the lock screen
    /// and the screen saver, whose schedule was showing a wallpaper that has
    /// just been deleted: a playlist moves on to its next one, an automation
    /// shows whichever step is due.
    func showCurrentAgain() {
        if let automation = activeAutomation {
            if automation.mode == .timer, stepIndex >= automation.steps.count {
                stepIndex = 0
                stepStartedAt = Date()
            }
            if automation.mode == .clock {
                // What was showing is gone, so a gap has nothing to keep:
                // the last window to end takes over until the next one opens.
                if let step = automation.clockStepOrLast(at: Self.minuteOfDay()) {
                    apply?(step.wallpaperID)
                }
            } else {
                applyCurrent(of: automation)
            }
            schedule()
        } else if activePlaylist != nil {
            advancePlaylist(forward: true)
        }
    }

    // MARK: - The clock

    /// Works out what should be showing now and when to wake up next. Called
    /// on every start, edit, fire and wake, so there is one path and it is
    /// always driven by absolute time.
    private func reevaluate() {
        if let automation = activeAutomation {
            switch automation.mode {
            case .clock:
                applyCurrent(of: automation)
            case .timer:
                // Catch up through however many steps elapsed while asleep,
                // rather than stepping once and being wrong all day.
                var elapsed = Date().timeIntervalSince(stepStartedAt)
                var guardCount = 0
                let total = Double(automation.cycleSeconds)
                if total > 0, elapsed > total {
                    // Whole cycles are irrelevant, only the remainder matters.
                    elapsed = elapsed.truncatingRemainder(dividingBy: total)
                    stepStartedAt = Date().addingTimeInterval(-elapsed)
                }
                while elapsed >= Double(automation.steps[safe: stepIndex]?.duration ?? 0),
                      guardCount < automation.steps.count * 2 {
                    elapsed -= Double(automation.steps[safe: stepIndex]?.duration ?? 1)
                    stepIndex = (stepIndex + 1) % automation.steps.count
                    guardCount += 1
                }
                stepStartedAt = Date().addingTimeInterval(-max(0, elapsed))
                applyCurrent(of: automation)
            }
        } else if let playlist = activePlaylist {
            // Only when a change time has come since this wallpaper went up.
            // A wake at 4:15 after a sleep from 4:10 changes nothing; one at
            // 4:45 missed 4:30 and changes once.
            if PlaylistClock.isDue(shownAt: stepStartedAt, intervalMinutes: playlist.intervalMinutes) {
                advancePlaylist(forward: true)
                return
            }
        }
        schedule()
    }

    /// The clock was set by hand or the time zone changed. Only a playlist
    /// follows the clock; an automation keeps the timing it always had.
    private func clockChanged() {
        guard activePlaylist != nil else { return }
        NSTimeZone.resetSystemTimeZone()
        reevaluate()
    }

    private func applyCurrent(of automation: Automation) {
        switch automation.mode {
        case .timer:
            guard let step = automation.steps[safe: stepIndex] else { return }
            apply?(step.wallpaperID)
        case .clock:
            // A gap keeps whatever is playing, which is the documented rule.
            if let step = automation.clockStep(at: Self.minuteOfDay()) {
                apply?(step.wallpaperID)
            }
        }
    }

    /// One timer, always. A 24 hour clock schedule costs a single wake at the
    /// next boundary, not one per window.
    private func schedule() {
        cancelTimer()
        guard let interval = nextInterval(), interval > 0 else { return }
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.fire() }
        }
        // .common, so an open menu or a scroll cannot hold the wallpaper back.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fire() {
        if let automation = activeAutomation, automation.mode == .timer {
            stepIndex = (stepIndex + 1) % max(1, automation.steps.count)
            stepStartedAt = Date()
            applyCurrent(of: automation)
            schedule()
        } else {
            reevaluate()
        }
    }

    private func nextInterval() -> TimeInterval? {
        if let automation = activeAutomation {
            switch automation.mode {
            case .timer:
                guard let step = automation.steps[safe: stepIndex] else { return nil }
                let deadline = stepStartedAt.addingTimeInterval(Double(step.duration))
                return max(1, deadline.timeIntervalSinceNow)
            case .clock:
                return Double(automation.minutesToNextBoundary(from: Self.minuteOfDay())) * 60
                    - Double(Calendar.current.component(.second, from: Date()))
            }
        }
        if let playlist = activePlaylist {
            let deadline = PlaylistClock.nextChange(
                afterShownAt: stepStartedAt, intervalMinutes: playlist.intervalMinutes
            )
            return max(1, deadline.timeIntervalSinceNow)
        }
        return nil
    }

    private func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Time helpers

    static func minuteOfDay(_ date: Date = Date()) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
