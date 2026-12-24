import AppKit
import SwiftUI
import MuroKit

extension WallpaperItem {
    /// One of a day and night pair (`HostedDayNight`): a live wallpaper of its
    /// own, set together with the other one.
    var isDayNight: Bool { HostedDayNight.isDayNight(id) }
    /// Which of the two it is.
    var dayNightPart: HostedDayNight.Part? { HostedDayNight.parse(id)?.part }
    /// The night one. Explore and the Library show the pair through its day
    /// one, so the night one is reached from the page.
    var isNightPart: Bool { dayNightPart == .night }
}

/// Day and night live wallpapers in the app (owner, 2026-12-16, akki's idea):
/// a few scenes made twice by their creators, by day and by night, from their
/// own list on the server (`HostedDayNight`), so only a Muro that knows them
/// sees them.
///
/// Explore lists the day one of each, with a DAY & NIGHT tag, in All, in its
/// own category and in a Day and Night section after Colors. The page shows a
/// Day and a Night button above its bar, to see the other one at once.
/// Download takes both, and Set Wallpaper puts up the pair: the one for this
/// hour shows, and Muro swaps in the other by itself when the day or the night
/// starts, on the desktop, the lock screen and the screen saver. People choose
/// the hours in Settings, Playback (6:00 AM and 6:00 PM unless they do).
extension AppStore {

    // MARK: - The list

    /// Where their list is read: beside the catalog, or the `dayNightListURL`
    /// default when it is set for testing, the way `catalogURL` can be.
    var hostedDayNightListURL: URL? {
        let override = UserDefaults.standard.string(forKey: "dayNightListURL") ?? ""
        return URL(string: override)
            ?? URL(string: catalogURLString).map(HostedDayNight.listURL(catalogURL:))
    }

    /// Reads the list again, at the same moments as the catalog. Offline, or
    /// with a list that cannot be read, the last one read stays.
    func refreshHostedDayNight() async {
        guard let listURL = hostedDayNightListURL,
              let list = try? await HostedDayNight.fetchList(from: listURL)
        else { return }
        guard list != hostedDayNight else { return }
        hostedDayNight = list
        try? HostedDayNight.saveLocalList(list, root: root)
        objectWillChange.send()
    }

    // MARK: - Pairs

    /// The pair a live wallpaper is in, by either of the two.
    func dayNightPair(of id: String) -> HostedDayNight.Pair? {
        guard let pair = HostedDayNight.parse(id)?.pair else { return nil }
        return dayNightPairs[pair]
    }

    /// Whether any pair is listed, which is when Explore shows its Day and
    /// Night section.
    var hasDayNight: Bool { !dayNightPairs.isEmpty }

    /// The other one of the pair, as a live wallpaper.
    func dayNightPartner(of item: WallpaperItem) -> WallpaperItem? {
        HostedDayNight.partner(of: item.id).flatMap { self.item(id: $0) }
    }

    /// Both of the pair, the day one first. Just `item` for any other.
    func dayNightMembers(of item: WallpaperItem) -> [WallpaperItem] {
        guard item.isDayNight, let pair = HostedDayNight.parse(item.id)?.pair else { return [item] }
        return HostedDayNight.Part.allCases.compactMap { self.item(id: HostedDayNight.id(pair: pair, part: $0)) }
    }

    /// These items with the other one of every day and night pair among
    /// them that is downloaded: a Delete takes both.
    func withDayNightPartners(_ items: [WallpaperItem]) -> [WallpaperItem] {
        var seen = Set(items.map(\.id))
        var out = items
        for item in items where item.isDayNight {
            if let partner = dayNightPartner(of: item), partner.local != nil, seen.insert(partner.id).inserted {
                out.append(partner)
            }
        }
        return out
    }

    /// The night one of a pair whose day one is downloaded too. The Library
    /// and the playlist pickers show the pair once, as its day one.
    func isNightBesideDay(_ item: WallpaperItem) -> Bool {
        item.isNightPart && dayNightPartner(of: item)?.local != nil
    }

    /// These items with every night one left out whose day one is among
    /// them: one card for each pair.
    func dayNightCollapsed(_ items: [WallpaperItem]) -> [WallpaperItem] {
        let ids = Set(items.map(\.id))
        return items.filter { item in
            guard item.isNightPart, let partner = HostedDayNight.partner(of: item.id) else { return true }
            return !ids.contains(partner)
        }
    }

    /// What the pair weighs, both videos together: what Download fetches.
    func dayNightSize(of item: WallpaperItem) -> Int64 {
        dayNightMembers(of: item).reduce(0) { $0 + $1.sizeBytes }
    }

    /// The Day and Night section's order for these items: the list's own
    /// order, pinned first, then newest first (`HostedDayNight.sorted`).
    func dayNightOrder(_ items: [WallpaperItem]) -> [WallpaperItem] {
        let rank = Dictionary(
            HostedDayNight.sorted(Array(dayNightPairs.values)).enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return items.enumerated().sorted { a, b in
            let x = HostedDayNight.parse(a.element.id).flatMap { rank[$0.pair] }
            let y = HostedDayNight.parse(b.element.id).flatMap { rank[$0.pair] }
            switch (x, y) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }

    // MARK: - The hours

    static let dayStartsKey = "dayNightDayStarts"
    static let nightStartsKey = "dayNightNightStarts"

    /// When the day and the night start, as chosen in Settings.
    var dayNightHours: HostedDayNight.Hours {
        let defaults = UserDefaults.standard
        let standard = HostedDayNight.Hours.standard
        return HostedDayNight.Hours(
            dayStarts: defaults.object(forKey: Self.dayStartsKey) as? Int ?? standard.dayStarts,
            nightStarts: defaults.object(forKey: Self.nightStartsKey) as? Int ?? standard.nightStarts
        )
    }

    /// Settings, Playback. Every day and night live wallpaper showing turns
    /// at once if the new hours ask for the other one.
    func setDayNightHours(dayStarts: Int? = nil, nightStarts: Int? = nil) {
        let defaults = UserDefaults.standard
        if let dayStarts { defaults.set(((dayStarts % 1440) + 1440) % 1440, forKey: Self.dayStartsKey) }
        if let nightStarts { defaults.set(((nightStarts % 1440) + 1440) % 1440, forKey: Self.nightStartsKey) }
        objectWillChange.send()
        DayNightClock.shared.reschedule()
        evaluateDayNight()
    }

    /// A time typed in Settings, to the minute. False for the other one's
    /// time, which would leave no night: the field then puts the old time
    /// back (`HostedDayNight.Hours.typed`).
    func typeDayNightHours(day: Bool, minute: Int) -> Bool {
        guard let next = dayNightHours.typed(day: day, minute: minute) else { return false }
        if next != dayNightHours {
            setDayNightHours(dayStarts: next.dayStarts, nightStarts: next.nightStarts)
        }
        return true
    }

    /// Settings' arrows: half an hour on, to the next half hour
    /// (`HostedDayNight.Hours.stepped`).
    func stepDayNightHours(day: Bool, up: Bool) {
        let next = dayNightHours.stepped(day: day, up: up)
        setDayNightHours(dayStarts: next.dayStarts, nightStarts: next.nightStarts)
    }

    static let followsLookKey = "dayNightFollowsLightAndDark"

    /// The Mac's own Light and Dark say which one plays, not the two times
    /// (asked for on Discord, 2026-12-24). Off until turned on in Settings.
    var dayNightFollowsLook: Bool { UserDefaults.standard.bool(forKey: Self.followsLookKey) }

    /// Settings, Playback. Turns every pair showing at once, like the hours.
    func setDayNightFollowsLook(_ on: Bool) {
        guard on != dayNightFollowsLook else { return }
        UserDefaults.standard.set(on, forKey: Self.followsLookKey)
        objectWillChange.send()
        DayNightClock.shared.reschedule()
        evaluateDayNight()
    }

    /// Day or night, now: by the Mac's Light and Dark, or by the two times.
    /// It is always the Mac's own look, whatever Muro itself is set to.
    var dayNightPartNow: HostedDayNight.Part {
        guard dayNightFollowsLook else { return dayNightHours.part(at: Date()) }
        return HostedDayNight.part(isDark: Appearance.savedSystemLook() == .dark)
    }

    /// The id of the one of this pair that this hour asks for.
    func dayNightIDNow(for id: String) -> String? {
        guard let pair = HostedDayNight.parse(id)?.pair else { return nil }
        return HostedDayNight.id(pair: pair, part: dayNightPartNow)
    }

    /// "Day from 6:00 AM, night from 6:00 PM", on the page.
    var dayNightHoursLine: String {
        guard !dayNightFollowsLook else { return L("Day in Light Mode, night in Dark Mode") }
        let hours = dayNightHours
        return L("Day from %@, night from %@", clockLabel(hours.dayStarts), clockLabel(hours.nightStarts))
    }

    /// "Day now, night from 6:00 PM", in the Set Wallpaper panel.
    var dayNightNowLine: String {
        guard !dayNightFollowsLook else {
            return dayNightPartNow == .day ? L("Day now, night in Dark Mode") : L("Night now, day in Light Mode")
        }
        let hours = dayNightHours
        return dayNightPartNow == .day
            ? L("Day now, night from %@", clockLabel(hours.nightStarts))
            : L("Night now, day from %@", clockLabel(hours.dayStarts))
    }

    // MARK: - On the page

    /// The Day or the Night button on the page: the page turns to that one at
    /// once, and its bar is for that one.
    func showDayNight(_ id: String) {
        guard previewItem?.id != id, let other = item(id: id) else { return }
        withAnimation(.easeInOut(duration: 0.3)) { previewItem = other }
    }

    /// Fetches the other one's 720p preview while the page is open, so the
    /// button changes the page at once.
    func prefetchDayNightPreviews(for id: String) {
        guard let partnerID = HostedDayNight.partner(of: id),
              let partner = item(id: partnerID), !partner.isDownloaded,
              let remote = partner.remote?.preview720,
              PreviewCache.cachedURL(id: partnerID) == nil
        else { return }
        Task.detached(priority: .utility) {
            _ = try? await PreviewCache.fetch(id: partnerID, from: remote)
        }
    }

    // MARK: - Download

    /// Download on either of a pair fetches both, one after the other, under
    /// one progress shown on both pages. `then` runs once both are here.
    func downloadDayNight(_ item: WallpaperItem, quietly: Bool = false, then done: (() -> Void)? = nil) {
        let members = dayNightMembers(of: item)
        let pending = members.filter { $0.local == nil && $0.remote != nil }
        guard !pending.isEmpty else {
            done?()
            return
        }
        // Already on its way.
        guard members.allSatisfy({ downloads[$0.id] == nil }) else { return }
        // The progress shows on both of the pair, so the page shows it
        // whichever of the two it is on.
        let ids = members.map(\.id)
        let total = max(1, pending.reduce(Int64(0)) { $0 + max(1, $1.sizeBytes) })
        for id in ids { downloads[id] = 0 }
        let jobs = pending.compactMap { member in member.remote.map { (member.id, $0, max(1, member.sizeBytes)) } }
        let root = self.root
        Task {
            var finished: Int64 = 0
            do {
                for (_, remote, size) in jobs {
                    let before = finished
                    try await downloadRemoteWallpaper(remote, root: root) { progress in
                        Task { @MainActor in
                            let fraction = min(1, Double(before + Int64(Double(size) * progress)) / Double(total))
                            for id in ids where AppStore.shared.downloads[id] != nil {
                                AppStore.shared.downloads[id] = fraction
                            }
                        }
                    }
                    finished += size
                }
            } catch {
                for id in ids { downloads[id] = nil }
                reloadFromDisk()
                recomputeSize()
                if !quietly { applyError = error.localizedDescription }
                return
            }
            for id in ids { downloads[id] = nil }
            reloadFromDisk()
            recomputeSize()
            done?()
            // One that was waiting for its other half can turn now.
            evaluateDayNight()
        }
    }

    /// Set Wallpaper on a pair not downloaded yet: both are downloaded, with
    /// the same progress as Download, then the pair is set exactly as if they
    /// had been.
    func applyDayNightAfterDownload(
        _ item: WallpaperItem, mode: String, target: ApplyTarget,
        surface: ApplySurface?, fromSchedule: Bool
    ) {
        let id = item.id
        downloadDayNight(item) { [weak self] in
            guard let self, let fresh = self.item(id: id) else { return }
            // Only once both are really here, so a failed one never loops.
            guard self.dayNightMembers(of: fresh).allSatisfy({ $0.local != nil }) else { return }
            self.setWallpaper(fresh, mode: mode, target: target, surface: surface, fromSchedule: fromSchedule)
        }
    }
}

// MARK: - The clock

private extension UserDefaults {
    /// macOS's own setting: "Dark", or nothing at all in Light Mode. It has
    /// the setting's name because that is what is watched.
    @objc dynamic var AppleInterfaceStyle: String? { string(forKey: "AppleInterfaceStyle") }
}

/// Wakes Muro when the day or the night starts, and whenever the time could
/// have jumped past one: after sleep, when the clock or the time zone
/// changes. Each time it asks the store to put up the right one of every pair
/// showing (`AppStore.evaluateDayNight`), which changes nothing when nothing
/// is due. One timer, set for the next change only, so it costs nothing in
/// between.
///
/// With Follow Light and Dark Mode on there is no timer at all: macOS says
/// when the Mac's look changes.
@MainActor
final class DayNightClock {
    static let shared = DayNightClock()

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var lookWatch: NSKeyValueObservation?
    private var lookCheck: DispatchWorkItem?

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { DayNightClock.shared.fire() }
        })
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { DayNightClock.shared.fire() }
            })
        }
        // Told at once. Without `deliverImmediately` macOS holds this back
        // until Muro is the app in front, which it nearly never is.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(lookChanged(_:)), name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, suspensionBehavior: .deliverImmediately
        )
        // And the setting itself. When a small tool changes the look and quits
        // at once, that notification can be lost with it: 2 of 8 were, and
        // this told of all 8 (measured 2026-12-24).
        lookWatch = UserDefaults.standard.observe(\.AppleInterfaceStyle) { _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { DayNightClock.shared.lookChanged(nil) }
            }
        }
        reschedule()
    }

    /// The Mac went from Light to Dark, or back: by hand, or by itself on
    /// Auto. Told twice for most changes, and looked at once.
    @objc private func lookChanged(_ note: Notification?) {
        lookCheck?.cancel()
        let check = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard AppStore.shared.dayNightFollowsLook else { return }
                AppStore.shared.objectWillChange.send()
                AppStore.shared.evaluateDayNight()
            }
        }
        lookCheck = check
        // A moment later, when macOS has surely written its setting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: check)
    }

    /// Sets the one timer for the next change, after the hours change too.
    func reschedule() {
        timer?.invalidate()
        timer = nil
        guard !AppStore.shared.dayNightFollowsLook else { return }
        guard let next = AppStore.shared.dayNightHours.nextChange(after: Date()) else { return }
        // A second late, so the hour has really turned when it fires.
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { DayNightClock.shared.fire() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fire() {
        reschedule()
        AppStore.shared.evaluateDayNight()
    }
}

// MARK: - Views

/// Marks a day and night live wallpaper on its card, wherever cards are
/// shown: a small sun and moon, then DAY & NIGHT. The same small dark tag as
/// `StaticBadge`.
struct DayNightBadge: View {
    var body: some View {
        HStack(spacing: 4.5) {
            HStack(spacing: 2) {
                Image(systemName: "sun.max.fill")
                Image(systemName: "moon.fill")
            }
            .font(.system(size: 8, weight: .bold))
            Text(L("DAY & NIGHT"))
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.9)
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.leading, 7.5)
        .padding(.trailing, 9.5)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }
}

/// Which of the two is showing, under its name: "Island House" with "Night"
/// under it on Home, in the menu bar and in the playlist picker.
struct DayNightNameLine: View {
    let part: HostedDayNight.Part
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: size * 0.4) {
            Image(systemName: part == .day ? "sun.max.fill" : "moon.fill")
                .font(.system(size: size * 0.8, weight: .semibold))
            Text(part == .day ? L("Day", ctx: "daynight") : L("Night", ctx: "daynight"))
                .font(.system(size: size, weight: .semibold))
                .lineLimit(1)
        }
    }
}

/// The Day and Night buttons on a day and night live wallpaper's page, above
/// its bar, in the same glass as the colour dots: the one showing is ringed,
/// and the line beside them says when each one plays.
struct DayNightBar: View {
    @EnvironmentObject var store: AppStore
    let item: WallpaperItem

    var body: some View {
        HStack(spacing: 6) {
            ForEach(HostedDayNight.Part.allCases, id: \.self) { part in
                button(part)
            }
            Text(store.dayNightHoursLine)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, 6)
        }
        .padding(.leading, 6)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.black.opacity(0.28)))
        .appleGlass(Capsule())
        .environment(\.colorScheme, .dark)
    }

    private func button(_ part: HostedDayNight.Part) -> some View {
        let selected = item.dayNightPart == part
        let name = part == .day ? L("Day", ctx: "daynight") : L("Night", ctx: "daynight")
        return Button {
            guard let pair = HostedDayNight.parse(item.id)?.pair else { return }
            store.showDayNight(HostedDayNight.id(pair: pair, part: part))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: part == .day ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(selected ? 0.18 : 0)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(selected ? L("Selected") : L("Not selected"))
    }
}

/// The top of the Set Wallpaper panel for a day and night live wallpaper:
/// both go up, and which one shows now.
struct DayNightPanelRow: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Image(systemName: "sun.max.fill")
                    Image(systemName: "moon.fill")
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.muroSecondary)
                Text(store.dayNightNowLine)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .lineLimit(1)
                    // Smaller, never cut short, in a long language.
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            Rectangle()
                .fill(Color.muroInk.opacity(0.08))
                .frame(height: 1)
        }
    }
}

/// A time of day in Settings, nudged half an hour at a time, in the same
/// capsule as the dropdowns beside it. As wide as the widest time in the
/// language, so the arrows never move under the pointer while it changes.
struct SettingsTimeStepper: View {
    let minute: Int
    /// The row's name, for VoiceOver.
    let title: String
    /// A typed time. False when it cannot be taken.
    var type: (Int) -> Bool
    /// The arrows: true for later.
    var step: (Bool) -> Void

    /// Times with the most characters in a 12 and a 24 hour clock.
    private static let widest = [10 * 60 + 30, 22 * 60 + 30, 12 * 60 + 30, 23 * 60 + 30, 30]

    var body: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                ForEach(Self.widest, id: \.self) { label($0).hidden() }
                DayNightTimeField(minute: minute, title: title, commit: type, step: step)
                    .fixedSize()
            }
            VStack(spacing: 0) {
                nudge("chevron.up", up: true)
                nudge("chevron.down", up: false)
            }
            // To VoiceOver the two arrows are one stepper with the row's name
            // and its time, like macOS's own.
            .accessibilityRepresentation {
                Stepper(title) { stepFromVoiceOver(true) } onDecrement: { stepFromVoiceOver(false) }
                    .accessibilityValue(clockLabel(minute))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .padding(.vertical, 2)
        .glassCapsule(fill: 0.09, stroke: 0.15)
    }

    private func label(_ minute: Int) -> some View {
        Text(clockLabel(minute))
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }

    /// VoiceOver uses the arrows without the click that ends an edit, so what
    /// was typed is taken first.
    private func stepFromVoiceOver(_ up: Bool) {
        DayNightTimePicker.takeTypedTime()
        step(up)
    }

    private func nudge(_ icon: String, up: Bool) -> some View {
        Button {
            step(up)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(Color.muroInk.opacity(0.65))
                .frame(width: 18, height: 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The time in Settings' Day Starts and Night Starts, to the minute, in
/// macOS's own time field (the one Night Shift uses): click the hour or the
/// minutes and type, or use the up and down keys. It follows the Mac's 12 or
/// 24 hour clock and Muro's language.
///
/// Nothing changes until the edit ends, with Return, Tab out of it, a click
/// anywhere else or the window losing focus, so a half-typed time never
/// switches a wallpaper. Escape puts the time back, and so does a time the
/// other one already has, with the system's beep.
///
/// With VoiceOver it is a time field like macOS's own: it takes the keyboard
/// when VoiceOver reaches it, it goes up and down by the arrows' half hour,
/// and a typed time is taken after a short pause too, since VoiceOver reads
/// on without leaving it (`DayNightTimeCell`, 2026-12-23).
struct DayNightTimeField: NSViewRepresentable {
    let minute: Int
    let title: String
    var commit: (Int) -> Bool
    var step: (Bool) -> Void

    func makeNSView(context: Context) -> DayNightTimePicker {
        let picker = DayNightTimePicker()
        picker.datePickerStyle = .textField
        picker.datePickerElements = .hourMinute
        picker.datePickerMode = .single
        picker.isBezeled = false
        picker.isBordered = false
        picker.drawsBackground = false
        picker.focusRingType = .none
        picker.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        picker.calendar = DayNightTimePicker.calendar
        picker.timeZone = DayNightTimePicker.calendar.timeZone
        picker.show(minute)
        return picker
    }

    func updateNSView(_ picker: DayNightTimePicker, context: Context) {
        picker.commit = commit
        picker.step = step
        let locale = Localization.shared.formattingLocale
        if picker.locale != locale { picker.locale = locale }
        picker.textColor = NSColor(Color.muroInk)
        picker.setAccessibilityLabel(title)
        if !picker.isHalfTyped { picker.show(minute) }
    }
}

final class DayNightTimePicker: NSDatePicker {
    /// The field shows a time on 1 January 2001 in UTC, a day with no clock
    /// change, so every minute of the day exists on it.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    override class var cellClass: AnyClass? {
        get { DayNightTimeCell.self }
        set {}
    }

    var commit: ((Int) -> Bool)?
    /// The arrows' half hour, for VoiceOver: true for later.
    var step: ((Bool) -> Void)?
    private(set) var isEditing = false
    /// The field being edited, if one is.
    private static weak var edited: DayNightTimePicker?
    /// The time Settings has, which the field goes back to.
    private var shownMinute = 0
    private var cancelling = false
    /// VoiceOver, or another of the Mac's helpers, is asking for the focus.
    private var askedByHelper = false
    /// The edit going on is VoiceOver's: Return takes the time and stays, and
    /// so does a short pause.
    private var isSpoken = false
    private var pause: Timer?
    private var clickMonitor: Any?
    private var resignObserver: NSObjectProtocol?

    func show(_ minute: Int) {
        shownMinute = minute
        let date = Date(timeIntervalSinceReferenceDate: TimeInterval(minute * 60))
        if dateValue != date { dateValue = date }
    }

    private var typedMinute: Int {
        let parts = Self.calendar.dateComponents([.hour, .minute], from: dateValue)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Something is typed that Settings does not have yet.
    var isHalfTyped: Bool { isEditing && typedMinute != shownMinute }

    /// Only a click on it, the Tab key or VoiceOver brings the field into
    /// focus, never the window opening, which would start an edit nobody
    /// asked for.
    override var acceptsFirstResponder: Bool {
        if askedByHelper { return true }
        guard let event = NSApp.currentEvent, event.window === window else { return false }
        return event.type == .leftMouseDown || event.type == .keyDown
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        beginEditing()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        endEditing(keep: !cancelling)
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36 where isSpoken, 76 where isSpoken:
            // Done, and VoiceOver stays where it is.
            takeTyped()
        case 36, 76:
            // Return or Enter: done.
            window?.makeFirstResponder(nil)
        case 53 where isSpoken:
            pause?.invalidate()
            show(shownMinute)
        case 53:
            // Escape: the old time back.
            cancelling = true
            window?.makeFirstResponder(nil)
            cancelling = false
        default:
            super.keyDown(with: event)
            if isSpoken { takeAfterPause() }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        guard let window else {
            endEditing(keep: true)
            return
        }
        // Another window or app in front ends the edit and keeps the time.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isEditing else { return }
                self.window?.makeFirstResponder(nil)
            }
        }
    }

    private func beginEditing() {
        guard !isEditing else { return }
        isEditing = true
        Self.edited = self
        isSpoken = askedByHelper || NSWorkspace.shared.isVoiceOverEnabled
        // A click anywhere but the field ends the edit and keeps the time. A
        // click on its own arrows does too, before they move it.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isEditing else { return event }
            let inside = event.window === self.window
                && self.bounds.contains(self.convert(event.locationInWindow, from: nil))
            if !inside { self.window?.makeFirstResponder(nil) }
            return event
        }
    }

    private func endEditing(keep: Bool) {
        guard isEditing else { return }
        isEditing = false
        if Self.edited === self { Self.edited = nil }
        isSpoken = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        pause?.invalidate()
        if keep { takeTyped() } else { show(shownMinute) }
    }

    /// Settings takes what is in the field, or the old time comes back with
    /// the system's beep.
    private func takeTyped() {
        pause?.invalidate()
        take(typedMinute)
    }

    private func take(_ minute: Int) {
        guard minute != shownMinute else {
            show(shownMinute)
            return
        }
        if commit?(minute) == true {
            show(minute)
        } else {
            NSSound.beep()
            show(shownMinute)
        }
    }

    // MARK: - VoiceOver

    /// Takes the time half typed in either field, if one is, before the
    /// arrows move on from it.
    static func takeTypedTime() { edited?.takeTyped() }

    /// VoiceOver reads on without taking the focus along, so a time typed
    /// with it is also taken once the typing stops. One that cannot be taken
    /// stays in the field until Return: there may be more to type.
    private func takeAfterPause() {
        pause?.invalidate()
        pause = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isHalfTyped else { return }
                let typed = self.typedMinute
                if self.commit?(typed) == true { self.show(typed) }
            }
        }
    }

    func focusFromHelper(_ focused: Bool) {
        guard isEnabled, let window else { return }
        if focused {
            askedByHelper = true
            window.makeFirstResponder(self)
            askedByHelper = false
        } else if window.firstResponder === self {
            window.makeFirstResponder(nil)
        }
    }

    func stepFromHelper(_ up: Bool) {
        if isEditing { takeTyped() }
        step?(up)
    }

    /// The time in the field on a day in the Mac's own time zone, the one
    /// VoiceOver reads a time field in. The field itself is in UTC.
    var timeForHelper: Date? {
        get {
            Self.localCalendar.date(from: DateComponents(
                year: 2001, month: 1, day: 1, hour: typedMinute / 60, minute: typedMinute % 60
            ))
        }
        set {
            guard let newValue else { return }
            let parts = Self.localCalendar.dateComponents([.hour, .minute], from: newValue)
            take((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }
    }

    private static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}

/// What VoiceOver and the Mac's other helpers use of the time field. Their
/// requests come to a control's cell, with no click or key before them.
final class DayNightTimeCell: NSDatePickerCell {
    private var picker: DayNightTimePicker? { controlView as? DayNightTimePicker }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityFocused(_:)) { return isEnabled }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        picker?.focusFromHelper(focused)
    }

    override func accessibilityValue() -> Any? {
        picker?.timeForHelper ?? super.accessibilityValue()
    }

    override func setAccessibilityValue(_ value: Any?) {
        guard let date = value as? Date else { return }
        picker?.timeForHelper = date
    }

    override func accessibilityPerformIncrement() -> Bool {
        picker?.stepFromHelper(true)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        picker?.stepFromHelper(false)
        return true
    }
}

/// The pair as one, under its name where its day one stands for both: a sun
/// and a moon, then "Day and Night". In the playlist pickers.
struct DayNightPairLine: View {
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: size * 0.4) {
            HStack(spacing: size * 0.15) {
                Image(systemName: "sun.max.fill")
                Image(systemName: "moon.fill")
            }
            .font(.system(size: size * 0.75, weight: .semibold))
            Text(categoryTitle(HostedDayNight.section))
                .font(.system(size: size, weight: .semibold))
                .lineLimit(1)
        }
    }
}
