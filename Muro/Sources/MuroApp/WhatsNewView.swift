import SwiftUI
import AppKit
import MuroKit

// MARK: - The release

/// What's New for the version that is running: one page, the new features
/// listed on the left and, beside them, a small scene that shows each one
/// working, playing by itself from one feature to the next.
///
/// The design is the "WHAT'S NEW POP-UP" row in the Muro Figma file (frames A
/// to T, 2026-12-21). Every size, colour and timing in this file and in
/// `WhatsNewScenes.swift` is a node or a prototype link there. The scenes are
/// drawn by Muro from small pictures in Resources/WhatsNew rather than played
/// as videos, so they read in every language and look, and cost next to
/// nothing while the window is open.
///
/// Writing the next release is replacing `WhatsNewFeature`'s four cases, their
/// scenes, `additions` and `fixes`, and moving `edition` on.
enum WhatsNew {
    /// The release these notes are for. It also decides the pop-up: Muro
    /// opens What's New by itself once, the first time its gallery is shown
    /// after an update to a new edition (`AppStore.presentWhatsNewIfDue`).
    static let edition = "6.4"
    /// The edition someone has seen, by opening What's New or having it opened
    /// for them.
    static let seenKey = "whatsNewSeenEdition"
    static let releasesURL = URL(string: "https://github.com/MrRockySL/Muro/releases")!

    static var seenCurrent: Bool {
        UserDefaults.standard.string(forKey: seenKey) == edition
    }

    static func markSeen() {
        UserDefaults.standard.set(edition, forKey: seenKey)
    }

    /// The smaller new things, right under the four with scenes: one line
    /// each and no scene. Listed because nobody finds them otherwise.
    static var additions: [String] {
        [
            L("Live wallpapers you import show an Imported tag"),
            L("Sort the Library by newest, name or size"),
            L("Muro updates itself now: press Update and it does the rest."),
        ]
    }

    /// The fixes, at the bottom of the list.
    static var fixes: [String] {
        [
            L("The menu bar matches your live wallpaper again"),
            L("Screen Time no longer counts live wallpapers"),
        ]
    }
}

/// One new feature: its row in the list, its words under the scene, and the
/// scene's frames.
enum WhatsNewFeature: Int, CaseIterable, Identifiable {
    case matchTheSong, dayAndNight, ownPictures, filterLibrary

    var id: Int { rawValue }

    var next: WhatsNewFeature {
        WhatsNewFeature(rawValue: (rawValue + 1) % Self.allCases.count) ?? .matchTheSong
    }

    var icon: SettingsIcon {
        switch self {
        case .matchTheSong: return .music
        case .dayAndNight: return .dayStarts
        case .ownPictures: return .pictures
        case .filterLibrary: return .filter
        }
    }

    // Built each time they are read, so they come out in the language Muro is
    // in at that moment and not the one it started in.

    var title: String {
        switch self {
        case .matchTheSong: return L("Match the Song")
        case .dayAndNight: return L("Day and Night", ctx: "category")
        case .ownPictures: return L("Your Own Pictures")
        case .filterLibrary: return L("Filter Your Library")
        }
    }

    /// The line under the name in the list.
    var subtitle: String {
        switch self {
        case .matchTheSong: return L("Live wallpapers follow the song you play")
        case .dayAndNight: return L("A day and a night version that change by themselves")
        case .ownPictures: return L("Add any picture as a static wallpaper")
        case .filterLibrary: return L("Show one kind at a time, like Day and Night")
        }
    }

    /// The sentence under the scene.
    var summary: String {
        switch self {
        case .matchTheSong:
            return L("Your live wallpaper takes on the colors, cover and words of the song you play.")
        case .dayAndNight:
            return L("Some live wallpapers come in a day and a night version, and change by themselves.")
        case .ownPictures:
            return L("Add any picture from your Mac and use it as a static wallpaper.")
        case .filterLibrary:
            return L("Show one kind at a time, like Day and Night, Static or Imported.")
        }
    }

    /// The three numbered steps under the sentence. The one the scene is on
    /// is lit.
    var steps: [String] {
        switch self {
        case .matchTheSong:
            return [L("Turn it on in Settings"), L("Play a song"), L("Your Mac follows along")]
        case .dayAndNight:
            return [L("Pick one marked Day and Night"), L("Choose when night starts"), L("It changes by itself")]
        case .ownPictures:
            return [L("Drop a picture in"), L("It shows up as Imported"), L("Set it on your desktop")]
        case .filterLibrary:
            return [L("Click Type"), L("Pick a kind"), L("See only that kind")]
        }
    }

    /// The scene's frames in order, A to I, J to O, P1 to P4 and R to T in
    /// the Figma file, each with how long it stays and how it moves on: the
    /// prototype's After Delay links, timed exactly. The last frame's move
    /// is the hand over to the next feature.
    var frames: [WhatsNewFrame] {
        switch self {
        case .matchTheSong:
            return [
                WhatsNewFrame(hold: 0.8, move: 0.7),            // A: Settings, Match the Song off
                WhatsNewFrame(hold: 0.2, move: 0.4, .easeOut),   // B: the pointer on its switch
                WhatsNewFrame(hold: 1.6, move: 0.6),            // C: on, and its places open
                WhatsNewFrame(hold: 0.35, move: 0.2, .easeOut),  // D: Music's mini player
                WhatsNewFrame(hold: 0.9, move: 0.9),            // E: the song playing
                WhatsNewFrame(hold: 0.01, move: 1.8, .linear),   // F: the desktop takes the Vinyl look
                WhatsNewFrame(hold: 0.3, move: 0.8),            // G: the record has turned
                // H and I: the lock screen, its line lighting word by word.
                WhatsNewFrame(hold: 1.2, move: 0.5, words: [0.3, 0.6, 0.9]),
                WhatsNewFrame(hold: 2.2, move: 0.6, words: [0.4, 0.8, 1.2, 1.6]),
            ]
        case .dayAndNight:
            return [
                WhatsNewFrame(hold: 1.0, move: 0.7),            // J: Taipei 101's page, Day
                WhatsNewFrame(hold: 0.25, move: 0.6, .easeOut),  // K: the pointer on Night
                WhatsNewFrame(hold: 1.4, move: 0.6),            // L: the night version
                WhatsNewFrame(hold: 1.6, move: 0.6),            // M: Settings, Night Starts
                WhatsNewFrame(hold: 1.2, move: 1.2),            // N: the desktop at 5:59 PM
                WhatsNewFrame(hold: 1.6, move: 0.6),            // O: 6:00 PM, night
            ]
        case .ownPictures:
            return [
                WhatsNewFrame(hold: 0.8, move: 0.8),            // P1: a photo picked up
                WhatsNewFrame(hold: 0.35, move: 0.5, .easeOut),  // P2: over the drop zone
                WhatsNewFrame(hold: 1.5, move: 0.7),            // P3: added, marked Imported
                WhatsNewFrame(hold: 1.6, move: 0.6),            // P4: on the desktop
            ]
        case .filterLibrary:
            return [
                WhatsNewFrame(hold: 0.8, move: 0.5, .easeOut),   // R: the pointer on Type
                WhatsNewFrame(hold: 0.5, move: 0.5),             // S: the menu, on Day and Night
                WhatsNewFrame(hold: 2.0, move: 0.45, .easeOut),  // T: only day and night ones
            ]
        }
    }

    /// Which of the three steps a frame shows.
    func step(at frame: Int) -> Int {
        switch self {
        case .matchTheSong: return frame <= 2 ? 0 : (frame <= 4 ? 1 : 2)
        case .dayAndNight: return frame <= 2 ? 0 : (frame == 3 ? 1 : 2)
        case .ownPictures: return frame <= 1 ? 0 : (frame == 2 ? 1 : 2)
        case .filterLibrary: return min(frame, 2)
        }
    }
}

/// One frame of a scene: how long it stays, and the move to the next.
struct WhatsNewFrame {
    enum Curve { case easeInOut, easeOut, linear }

    /// Seconds the scene rests on this frame before it moves on.
    var hold: Double
    /// Seconds the move to the next frame takes.
    var move: Double
    var curve: Curve
    /// Match the Song's lock screen: seconds into the hold at which each
    /// further word of the line lights.
    var words: [Double]

    init(hold: Double, move: Double, _ curve: Curve = .easeInOut, words: [Double] = []) {
        self.hold = hold
        self.move = move
        self.curve = curve
        self.words = words
    }

    var animation: Animation {
        switch curve {
        case .easeInOut: return .easeInOut(duration: move)
        case .easeOut: return .easeOut(duration: move)
        case .linear: return .linear(duration: move)
        }
    }
}

// MARK: - The player

/// Plays the scenes: every frame of a feature, then the next feature, round
/// and round, for as long as the window is open and seen.
@MainActor
final class WhatsNewPlayer: ObservableObject {
    @Published private(set) var feature: WhatsNewFeature = .matchTheSong
    @Published private(set) var frame = 0
    /// How many words of the lock screen's current line are lit.
    @Published private(set) var litWords = 1
    /// Counts the changes of feature, so the incoming scene always lies over
    /// the one dissolving away under it.
    @Published private(set) var turn = 0

    /// Reduce Motion in System Settings: each feature shows its last frame,
    /// still, and the list moves between them.
    let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private var task: Task<Void, Never>?

    /// Plays from the start of `start`, or of the feature showing. A click in
    /// the list dissolves to it, as the prototype's On Click links do.
    func play(from start: WhatsNewFeature? = nil, dissolve: Bool = false) {
        task?.cancel()
        task = nil
        let target = start ?? feature
        let show = {
            if target != self.feature { self.turn += 1 }
            self.feature = target
            self.frame = self.still ? target.frames.count - 1 : 0
            self.litWords = self.still ? 99 : 1
        }
        if dissolve {
            withAnimation(.easeOut(duration: 0.3)) { show() }
        } else {
            show()
        }
        guard !still else { return }
        task = Task { [weak self] in
            await self?.run(lead: dissolve ? 0.3 : 0)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func run(lead: Double) async {
        guard await wait(lead) else { return }
        while !Task.isCancelled {
            let frames = feature.frames
            for index in frames.indices {
                let current = frames[index]
                var waited = 0.0
                for at in current.words {
                    guard await wait(at - waited) else { return }
                    waited = at
                    withAnimation(.easeOut(duration: 0.2)) { litWords += 1 }
                }
                guard await wait(current.hold - waited) else { return }
                withAnimation(current.animation) {
                    if index + 1 < frames.count {
                        frame = index + 1
                    } else {
                        feature = feature.next
                        frame = 0
                        turn += 1
                    }
                    litWords = 1
                }
                guard await wait(current.move) else { return }
            }
        }
    }

    /// False once the player is stopped, so a stopped scene never moves on.
    private func wait(_ seconds: Double) async -> Bool {
        if seconds > 0 {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        return !Task.isCancelled
    }
}

// MARK: - The window

/// Lets Muro quit while the sheet this sits in is open. macOS refuses to quit
/// an app with a sheet open and never asks the app. What's New opens by itself
/// after an update, so left on screen it would stop Quit Muro, a restart of
/// the Mac and its own Update link (found 2026-12-22). There is nothing in it
/// to lose.
private struct QuitsWhileOpen: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }
}

/// What's New: the top bar's sparkle button, the menu bar's and Settings'
/// update links, and the first gallery after an update open it.
struct WhatsNewView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = WhatsNewPlayer()
    /// The window is a sheet on the gallery, so it goes when the gallery is
    /// put away. The scene stops with it rather than playing to nobody.
    @ObservedObject private var gallery = GalleryVisibility.shared
    @ObservedObject private var updates = UpdateCenter.shared
    /// Whether any of the window can be seen, for its scenes to move.
    @State private var isSeen = true

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                stage
                copy
                    .padding(.horizontal, 22)
                    .padding(.top, 28.5)
                Spacer(minLength: 10)
                footer
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
            }
            .frame(width: 612, height: 612, alignment: .topLeading)
        }
        .padding(14)
        .frame(width: 890, height: 640, alignment: .topLeading)
        .background(closeOnEscape)
        .background(QuitsWhileOpen())
        .sheetSurface(cornerRadius: 28)
        .onAppear { player.play(from: .matchTheSong) }
        .onDisappear {
            player.stop()
            WhatsNewPictures.release()
        }
        .onChange(of: gallery.isHidden) { _, hidden in
            if hidden { player.stop() } else { player.play() }
        }
        // Opened by itself after an update, it can stay open behind other
        // windows. Its scenes stop there, as the Looks panel does, and the
        // one showing starts again once any of the window is seen.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window.sheetParent?.title == MuroWindow.gallery else { return }
            let seen = window.isVisible && window.occlusionState.contains(.visible)
            guard seen != isSeen else { return }
            isSeen = seen
            if seen, !gallery.isHidden { player.play() } else { player.stop() }
        }
    }

    // MARK: List

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                MuroAppIcon()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("What's New"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(WhatsNewInk.opacity(0.92))
                    Text(verbatim: "Muro \(WhatsNew.edition)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(WhatsNewInk.opacity(0.5))
                }
            }
            .padding(.leading, 6)

            VStack(spacing: 4) {
                ForEach(WhatsNewFeature.allCases) { feature in
                    featureRow(feature)
                }
            }
            .padding(.top, 20)

            shortList(L("ALSO NEW"), WhatsNew.additions) { WhatsNewPlus() }
                .padding(.top, 22)
                .padding(.leading, 8)
                .padding(.trailing, 6)

            // 8 at the least: French and Portuguese need the room since the
            // third ALSO NEW line (6.4). Every other language keeps more.
            Spacer(minLength: 8)

            shortList(L("ALSO FIXED"), WhatsNew.fixes) { WhatsNewTick() }
                .padding(.leading, 8)
                .padding(.trailing, 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 18)
        .frame(width: 236, height: 612, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(WhatsNewInk.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WhatsNewInk.opacity(0.07), lineWidth: 1)
        )
    }

    private func featureRow(_ feature: WhatsNewFeature) -> some View {
        let selected = player.feature == feature
        return Button {
            // Clicking the one already playing would start it again from
            // the top, which reads as a jump rather than as a choice.
            guard !selected || player.still else { return }
            player.play(from: feature, dissolve: true)
        } label: {
            HStack(spacing: 11) {
                SettingsIconView(icon: feature.icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WhatsNewInk.opacity(selected ? 0.98 : 0.8))
                    Text(feature.subtitle)
                        .font(.system(size: 11))
                        .lineSpacing(0.9)
                        .foregroundStyle(WhatsNewInk.opacity(selected ? 0.6 : 0.46))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(WhatsNewInk.opacity(selected ? 0.09 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A heading and one line each: the smaller new things, and the fixes.
    private func shortList<Mark: View>(_ title: String, _ lines: [String],
                                       @ViewBuilder mark: @escaping () -> Mark) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(WhatsNewInk.opacity(0.42))
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    mark()
                        .padding(.top, 1.5)
                    Text(line)
                        .font(.system(size: 11.5))
                        .lineSpacing(1.3)
                        .foregroundStyle(WhatsNewInk.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Scene

    private var stage: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack(alignment: .topLeading) {
            Color.black
            WhatsNewScene(feature: player.feature, frame: player.frame, litWords: player.litWords)
                .id(player.feature)
                .zIndex(Double(player.turn))
                .transition(.whatsNewDissolve)
        }
        .frame(width: 612, height: 382.5, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(WhatsNewInk.opacity(0.08), lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(player.feature.summary)
    }

    // MARK: Words

    /// One feature's words at a time. Stacked rather than listed, so the
    /// outgoing words fade out in the same place the incoming ones fade in.
    private var copy: some View {
        ZStack(alignment: .topLeading) {
            copyBlock(player.feature)
                .id(player.feature)
                .transition(.opacity)
        }
    }

    private func copyBlock(_ feature: WhatsNewFeature) -> some View {
        let lit = feature == player.feature ? feature.step(at: player.frame) : 0
        return VStack(alignment: .leading, spacing: 12) {
            newBubble
            VStack(alignment: .leading, spacing: 6) {
                Text(feature.title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(WhatsNewInk.opacity(0.88))
                Text(feature.summary)
                    .font(.system(size: 13.5))
                    .lineSpacing(3.4)
                    .foregroundStyle(WhatsNewInk.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            steps(feature.steps, lit: lit)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var newBubble: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.muroAccent)
                .frame(width: 5, height: 5)
            Text(L("NEW"))
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .tracking(0.5)
                .foregroundStyle(Color.muroAccent)
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.muroAccent.opacity(0.14)))
        .overlay(Capsule().strokeBorder(Color.muroAccent.opacity(0.30), lineWidth: 1))
    }

    /// Three numbered steps on one line, or wrapped where a language needs
    /// more room than the line has.
    private func steps(_ labels: [String], lit: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 22) { stepItems(labels, lit: lit, wraps: false) }
            HStack(alignment: .top, spacing: 14) { stepItems(labels, lit: lit, wraps: true) }
        }
    }

    @ViewBuilder
    private func stepItems(_ labels: [String], lit: Int, wraps: Bool) -> some View {
        ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
            let on = index == lit
            HStack(alignment: wraps ? .top : .center, spacing: 7) {
                Text(verbatim: "\(index + 1)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(on ? Color.white : WhatsNewInk.opacity(0.6))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(on ? Color.muroAccent : WhatsNewInk.opacity(0.12)))
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(WhatsNewInk.opacity(on ? 0.85 : 0.4))
                    .fixedSize(horizontal: !wraps, vertical: true)
                    .padding(.top, wraps ? 1.5 : 0)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            // A newer Muro than this one. Rare while these notes are current;
            // the card on Home and the menu bar say it too.
            updateLink
            Spacer(minLength: 0)
            GhostPill(title: L("Earlier releases")) {
                NSWorkspace.shared.open(WhatsNew.releasesURL)
            }
            PrimaryPill(title: L("Done")) { dismiss() }
        }
        .frame(height: 38)
    }

    @ViewBuilder private var updateLink: some View {
        switch updates.status {
        case .none:
            EmptyView()
        case .available(let offer), .failed(let offer):
            Button { updates.install() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(offer.manualOnly || !updates.updatesItself
                         ? L("Download Muro %@", offer.version)
                         : L("Update to Muro %@", offer.version))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.muroAccent)
            }
            .buttonStyle(.plain)
        case .downloading(let offer, _, _):
            footerNote(L("Downloading Muro %@", offer.version))
        case .installing(let offer):
            footerNote(L("Installing Muro %@", offer.version))
        }
    }

    /// Where the update is up to, while it downloads or goes in.
    private func footerNote(_ text: String) -> some View {
        HStack(spacing: 7) {
            ProgressView()
                .controlSize(.mini)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WhatsNewInk.opacity(0.55))
        }
    }

    /// Escape closes it, as it closes every other sheet. The design has no
    /// close button to carry the shortcut, so an unseen one does.
    private var closeOnEscape: some View {
        Button("") { dismiss() }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(.plain)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}

/// White on Dark and black on Light, at full strength. The design is drawn in
/// white at set strengths on Dark; Light gets the same strengths in black.
let WhatsNewInk = Color.dynamic(light: .black, dark: .white)

/// A smaller new thing's mark: a soft circle in Muro's blue with a plus, 12
/// points, the same size as a fix's tick.
struct WhatsNewPlus: View {
    var body: some View {
        let blue = Color.muroAccent
        Canvas { context, _ in
            let ring = Path(ellipseIn: CGRect(x: 0.7, y: 0.7, width: 10.6, height: 10.6))
            context.fill(ring, with: .color(blue.opacity(0.16)))
            context.stroke(ring, with: .color(blue), lineWidth: 1.2)
            var plus = Path()
            plus.move(to: CGPoint(x: 6, y: 3.7))
            plus.addLine(to: CGPoint(x: 6, y: 8.3))
            plus.move(to: CGPoint(x: 3.7, y: 6))
            plus.addLine(to: CGPoint(x: 8.3, y: 6))
            context.stroke(plus, with: .color(blue),
                           style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        .frame(width: 12, height: 12)
    }
}

/// A fix's tick: a soft green circle with a check, 12 points.
struct WhatsNewTick: View {
    var body: some View {
        let green = Color.dynamic(light: NSColor(hex: 0x1E8E4E), dark: NSColor(hex: 0x7ED69C))
        Canvas { context, _ in
            let ring = Path(ellipseIn: CGRect(x: 0.7, y: 0.7, width: 10.6, height: 10.6))
            context.fill(ring, with: .color(green.opacity(0.16)))
            context.stroke(ring, with: .color(green), lineWidth: 1.2)
            var check = Path()
            check.move(to: CGPoint(x: 3.7, y: 6.1))
            check.addLine(to: CGPoint(x: 5.25, y: 7.65))
            check.addLine(to: CGPoint(x: 8.35, y: 4.45))
            context.stroke(check, with: .color(green),
                           style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 12, height: 12)
    }
}
