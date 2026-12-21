import AppKit
import MuroKit
import SwiftUI

// Match the Song's Looks panel (6.4), as the approved demo drew it
// (`diagnostics/song-looks-2026-12-17/`): a pill for each place with the look
// it uses, a big live preview of the look picked, its name and what it does,
// the button that puts it on the place, and the 15 looks to pick from.
//
// The preview moves only while the panel can be seen. The 15 tiles are still
// pictures of their looks.

/// Which place the Looks panel chooses for, and the look picked in it.
@MainActor
final class LooksPanel: ObservableObject {
    static let shared = LooksPanel()

    @Published var place: SongPlace = .desktop
    @Published var selected: SongLook = .colors
    /// Where the previews count their time from.
    let start = Date()

    /// The panel can be seen, or a place is previewed full screen: the song's
    /// words and how far into it it is are kept ready for them.
    var panelVisible = false { didSet { tellSongs() } }
    var previewOpen = false { didSet { tellSongs() } }

    private func tellSongs() {
        SongMatching.shared.panelOpen = panelVisible || previewOpen
    }

    /// Opens the panel on a place, with the look it uses picked.
    ///
    /// Settings stays where it is. Once (2026-12-20, two screens, the gallery
    /// on another Space) opening the panel took Settings from the Dell to the
    /// MacBook screen with it. Nothing in Muro moves Settings there and it
    /// could not be made to happen again, so wherever the move comes from,
    /// Settings is put back where it was, and the panel opens on its screen.
    func open(for place: SongPlace) {
        self.place = place
        selected = SongMatching.shared.look(place)
        panelVisible = true
        let settings = window(titled: MuroWindow.settings)
        let settingsFrame = settings?.isVisible == true ? settings?.frame : nil
        NSApp.activate(ignoringOtherApps: true)
        WindowOpener.shared.looks?()
        Task { @MainActor in
            keepSettings(at: settingsFrame)
            placeLooksWindow(besideSettingsAt: settingsFrame)
        }
        // A move that comes a moment later is put back too.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { keepSettings(at: settingsFrame) }
    }

    func choose(_ place: SongPlace) {
        self.place = place
        selected = SongMatching.shared.look(place)
    }
}

/// Settings back where it was when the panel was asked for, if it moved to
/// another screen since. Nothing when it was not open.
@MainActor
private func keepSettings(at frame: NSRect?) {
    guard let frame, let settings = window(titled: MuroWindow.settings), settings.isVisible,
          screen(of: settings.frame) != screen(of: frame) else { return }
    settings.setFrame(frame, display: true)
}

/// The screen most of `frame` is on.
@MainActor
private func screen(of frame: NSRect) -> NSScreen? {
    NSScreen.screens.max { a, b in
        let sa = a.frame.intersection(frame), sb = b.frame.intersection(frame)
        return sa.width * sa.height < sb.width * sb.height
    }
}

/// On the screen Settings was on when the panel was asked for, or the main
/// one. A panel on the right screen already stays where it was put.
@MainActor
private func placeLooksWindow(besideSettingsAt settingsFrame: NSRect?) {
    guard let looks = window(titled: MuroWindow.looks) else { return }
    guard let target = settingsFrame.flatMap(screen(of:)) ?? NSScreen.main else { return }
    if looks.screen?.frame == target.frame, target.visibleFrame.intersects(looks.frame) { return }
    let visible = target.visibleFrame
    looks.setFrameOrigin(NSPoint(
        x: max(visible.minX, visible.midX - looks.frame.width / 2),
        y: max(visible.minY, visible.midY - looks.frame.height / 2)
    ))
}

/// The Looks window's content. The looks are drawn with macOS 15's mesh
/// gradients, as Match the Song needs macOS 15.
struct LooksWindowContent: View {
    var body: some View {
        if #available(macOS 15, *) {
            LooksView()
        } else {
            Text(L("Needs macOS 15 or later"))
                .foregroundStyle(Color.muroSecondary)
                .padding(40)
        }
    }
}

@available(macOS 15, *)
private struct LooksView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var songs = SongMatching.shared
    @ObservedObject private var panel = LooksPanel.shared
    /// The panel can be seen: only then does the preview move.
    @State private var visible = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let art = songs.art {
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 14) {
                        preview(art)
                        details(art)
                    }
                    .frame(width: 640)
                    grid(art)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 1048, height: 528)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 24)
        .background(Color.muroBG)
        .foregroundStyle(Color.muroInk)
        .onAppear {
            visible = true
            panel.panelVisible = true
            // A place this Mac cannot show a song on is never offered.
            if !places.contains(panel.place) { panel.choose(.desktop) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window.title == MuroWindow.looks else { return }
            let seen = window.isVisible && window.occlusionState.contains(.visible)
            visible = seen
            panel.panelVisible = seen
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard (note.object as? NSWindow)?.title == MuroWindow.looks else { return }
            visible = false
            panel.panelVisible = false
        }
    }

    /// The places this Mac can show a song on, in their order.
    private var places: [SongPlace] {
        let possible = store.songPlacesPossible
        return SongPlace.allCases.filter { possible.contains($0) }
    }

    // MARK: The header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Looks")).font(.system(size: 22, weight: .bold))
                HStack(spacing: 6) {
                    ForEach(places) { place in
                        placePill(place)
                    }
                }
            }
            Spacer()
            if let art = songs.art {
                HStack(spacing: 9) {
                    Image(nsImage: art.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 3.6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(art.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(songLine(art))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.muroSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: 260, alignment: .leading)
                }
            }
        }
    }

    /// "Artist, Spotify", or what to do for the sample song.
    private func songLine(_ art: SongArt) -> String {
        guard let track = songs.artTrack else { return art.artist }
        return track.artist.isEmpty ? track.player.name : track.artist + ", " + track.player.name
    }

    private func placePill(_ place: SongPlace) -> some View {
        let picked = panel.place == place
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { panel.choose(place) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: place.symbol).font(.system(size: 10.5, weight: .semibold))
                Text(place.name).font(.system(size: 12, weight: picked ? .semibold : .medium))
                Text(songs.isOn(place) ? songs.look(place).name : L("Off"))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.muroInk.opacity(picked ? 0.7 : 0.45))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(Color.muroInk.opacity(picked ? 0.16 : 0.06)))
            .overlay(Capsule().strokeBorder(Color.muroInk.opacity(picked ? 0.22 : 0), lineWidth: 1))
            .foregroundStyle(Color.muroInk.opacity(picked ? 1 : 0.65))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: The preview

    private func preview(_ art: SongArt) -> some View {
        let look = panel.selected
        let place = panel.place
        return ZStack {
            if visible {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    LookFrame(look: look, art: art, place: place, date: context.date, height: 400)
                }
            } else {
                LookFrame(look: look, art: art, place: place, date: nil, height: 400)
            }
        }
        .frame(width: 640, height: 400)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.muroInk.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: The look picked

    private func wordsNote(_ art: SongArt) -> String {
        let words = LookFrame.words(for: art)
        switch words.kind {
        case .finding: return L("Finding the words for this song…")
        case .missing, .instrumental: return L("No words found for this song")
        case .found:
            return words.wordTimed
                ? L("The real words of this song, word by word")
                : L("The real words of this song, line by line")
        }
    }

    private func details(_ art: SongArt) -> some View {
        let look = panel.selected
        let place = panel.place
        let inUse = songs.isOn(place) && songs.look(place) == look
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(look.name).font(.system(size: 17, weight: .semibold))
                    if look.isNew { NewBadge() }
                }
                Text(look.blurb)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.muroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                // The sample song's words are Muro's own, so there is
                // nothing to say about them.
                if look.showsWords, songs.artTrack != nil {
                    Label(wordsNote(art), systemImage: "text.quote")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.muroSecondary)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                Button {
                    store.setSongLook(look, for: place)
                } label: {
                    Text(inUse ? Self.onThe(place) : Self.useOn(place))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(inUse ? Color.muroInk.opacity(0.12) : Color.muroAccent))
                        .foregroundStyle(inUse ? Color.muroInk : Color.muroOnAccent)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(inUse)
                if place != .desktop {
                    Button {
                        LooksPreview.shared.show(place: place, look: look)
                    } label: {
                        Text(Self.previewThe(place))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.muroSecondary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize()
        }
    }

    /// Whole sentences, so each language can put the place where it goes.
    static func useOn(_ place: SongPlace) -> String {
        switch place {
        case .desktop: return L("Use on the Desktop")
        case .lockScreen: return L("Use on the Lock Screen")
        case .screenSaver: return L("Use on the Screen Saver")
        }
    }

    static func onThe(_ place: SongPlace) -> String {
        switch place {
        case .desktop: return L("On the Desktop")
        case .lockScreen: return L("On the Lock Screen")
        case .screenSaver: return L("On the Screen Saver")
        }
    }

    static func previewThe(_ place: SongPlace) -> String {
        switch place {
        case .desktop: return ""
        case .lockScreen: return L("Preview the Lock Screen")
        case .screenSaver: return L("Preview the Screen Saver")
        }
    }

    // MARK: The 15 looks

    private func grid(_ art: SongArt) -> some View {
        let looks = SongLook.allCases
        return VStack(spacing: 12) {
            ForEach(0 ..< 5, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(0 ..< 3, id: \.self) { column in
                        let index = row * 3 + column
                        if index < looks.count { tile(looks[index], art) }
                    }
                }
            }
        }
    }

    private func tile(_ look: SongLook, _ art: SongArt) -> some View {
        let isSelected = panel.selected == look
        let inUse = songs.isOn(panel.place) && songs.look(panel.place) == look
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) { panel.selected = look }
        } label: {
            VStack(spacing: 6) {
                LookFrame(look: look, art: art, place: panel.place, date: nil, height: 76, clock: false)
                    .frame(width: 122, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.muroInk : Color.muroInk.opacity(0.1),
                                lineWidth: isSelected ? 2 : 1
                            )
                    )
                    .overlay(alignment: .topTrailing) {
                        if inUse {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.muroAccent)
                                .padding(5)
                        }
                    }
                HStack(spacing: 4) {
                    Text(look.name)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                    if look.isNew { NewBadge(small: true) }
                }
                .foregroundStyle(Color.muroInk.opacity(isSelected ? 1 : 0.7))
            }
            .frame(width: 122)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One frame of a look as a place shows it: the lock screen's clock over it
/// where macOS puts the clock, and the song's words where it shows them. A
/// nil date is a still picture: the look at 4.2 seconds, the words partway
/// through a line.
@available(macOS 15, *)
private struct LookFrame: View {
    @ObservedObject private var songs = SongMatching.shared
    let look: SongLook
    let art: SongArt
    let place: SongPlace
    let date: Date?
    let height: CGFloat
    var clock = true

    var body: some View {
        let t = date.map { $0.timeIntervalSince(LooksPanel.shared.start) } ?? 4.2
        ZStack {
            SongLookView(
                look: look, art: art, wall: songs.wall, t: t,
                variant: look.variant(for: place),
                shown: look.showsWords ? shown(t: t) : nil
            )
            .id("\(look.rawValue)|\(art.identity)|\(place.rawValue)")
            .transition(.opacity)
            if clock, place == .lockScreen {
                LockClock(date: date ?? Date(), H: height)
            }
        }
    }

    /// The words of the song drawn, else the note for none yet. Muro's
    /// sample song says its own three lines, again every twelve seconds.
    static func words(for art: SongArt) -> SongWords {
        let songs = SongMatching.shared
        guard songs.artTrack != nil else { return .sample }
        return songs.wordsTrack == art.identity ? (songs.words ?? .finding) : .finding
    }

    private func shown(t: Double) -> SongWordsShown {
        let words = Self.words(for: art)
        guard let date else { return SongWordsShown(words: words, position: nil) }
        guard songs.artTrack != nil else {
            return SongWordsShown(words: words, position: t.truncatingRemainder(dividingBy: SongWords.sampleLoop))
        }
        let position = songs.clockTrack == art.identity ? songs.clock?.position(at: date) : nil
        return SongWordsShown(words: words, position: position)
    }
}

// MARK: - Full screen previews of the lock screen and the screen saver

/// The lock screen and the screen saver cannot be shown on demand, so a look
/// is shown full screen instead, with the lock screen's clock where macOS
/// puts it. Clicking anywhere, or any key, closes it.
@MainActor
final class LooksPreview {
    static let shared = LooksPreview()
    private var window: PreviewWindow?

    func show(place: SongPlace, look: SongLook) {
        guard #available(macOS 15, *) else { return }
        close()
        let screen = window(titled: MuroWindow.looks)?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let made = PreviewWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        made.level = .screenSaver
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        made.isOpaque = true
        made.hasShadow = false
        made.backgroundColor = .black
        made.isReleasedWhenClosed = false
        made.animationBehavior = .none
        made.onClose = { [weak self] in self?.close() }
        made.contentView = NSHostingView(rootView: PlacePreview(place: place, look: look) { [weak self] in
            self?.close()
        })
        made.setFrame(screen.frame, display: false)
        made.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = made
        LooksPanel.shared.previewOpen = true
    }

    func close() {
        guard let window else { return }
        self.window = nil
        window.orderOut(nil)
        window.contentView = nil
        LooksPanel.shared.previewOpen = false
    }

    private func window(titled title: String) -> NSWindow? {
        NSApp.windows.first { $0.title == title }
    }
}

private final class PreviewWindow: NSWindow {
    var onClose: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { onClose?() }
    override func cancelOperation(_ sender: Any?) { onClose?() }
}

@available(macOS 15, *)
private struct PlacePreview: View {
    @ObservedObject private var songs = SongMatching.shared
    let place: SongPlace
    let look: SongLook
    let close: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let art = songs.art {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        LookFrame(look: look, art: art, place: place, date: context.date, height: geo.size.height)
                    }
                }
                Text(place == .lockScreen
                     ? L("Lock screen preview. Click anywhere or press Esc to close.")
                     : L("Screen saver preview. Click anywhere or press Esc to close."))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.black.opacity(0.35)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 26)
            }
            .contentShape(Rectangle())
            .onTapGesture { close() }
        }
        .ignoresSafeArea()
    }
}

/// The picture on a place's look button in Settings: the look as it shows
/// the song, still.
struct SongLookThumbnail: View {
    let look: SongLook
    let place: SongPlace

    var body: some View {
        if #available(macOS 15, *) {
            Thumbnail(look: look, place: place)
        } else {
            Color.black
        }
    }

    @available(macOS 15, *)
    private struct Thumbnail: View {
        @ObservedObject private var songs = SongMatching.shared
        let look: SongLook
        let place: SongPlace

        var body: some View {
            if let art = songs.art {
                LookFrame(look: look, art: art, place: place, date: nil, height: 40, clock: false)
            } else {
                Color.black
            }
        }
    }
}
