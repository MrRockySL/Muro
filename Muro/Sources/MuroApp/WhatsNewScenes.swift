import SwiftUI
import AppKit
import MuroKit

// The four scenes What's New plays: Muro's own windows, drawn small, on the
// pictures in Resources/WhatsNew. Every place and size is in the design's
// points on its 612 by 382.5 stage, measured from the top left corner as in
// the Figma frames (A to T in the "WHAT'S NEW POP-UP" row), and each layer
// reads the frame number to know where it is. The player moves the frame
// inside an animation, so every change below glides from one frame to the
// next the way the prototype's Smart Animate links do.
//
// The windows follow Muro's look, Light or Dark, as the real ones do. What
// sits on a picture (the menu bar, the lock screen, the cards' names) stays
// white, as it does on a real desktop.

// MARK: - Stage

enum WhatsNewStage {
    static let width: CGFloat = 612
    static let height: CGFloat = 382.5
}

/// One scene at one frame.
struct WhatsNewScene: View {
    let feature: WhatsNewFeature
    let frame: Int
    let litWords: Int

    var body: some View {
        switch feature {
        case .matchTheSong: WNMatchTheSong(frame: frame, litWords: litWords)
        case .dayAndNight: WNDayAndNight(frame: frame)
        case .ownPictures: WNOwnPictures(frame: frame)
        case .filterLibrary: WNFilterLibrary(frame: frame)
        }
    }
}

/// Figma's Dissolve between two scenes: the incoming one fades in over the
/// outgoing one, which stays whole underneath until it is covered. A plain
/// crossfade dims both halfway and lets the black stage through.
extension AnyTransition {
    static var whatsNewDissolve: AnyTransition {
        .asymmetric(
            insertion: .opacity,
            removal: .modifier(active: WNStayOpaque(amount: 0.999), identity: WNStayOpaque(amount: 1))
        )
    }
}

private struct WNStayOpaque: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View { content.opacity(amount) }
}

// MARK: - Pictures

/// The pictures the scenes are drawn on: small JPEGs made from the Figma
/// file's own images. Loaded the first time a scene needs one, kept while
/// What's New is open, and let go when it closes.
@MainActor
enum WhatsNewPictures {
    private static var cache: [String: NSImage] = [:]

    static func image(_ name: String) -> NSImage? {
        if let image = cache[name] { return image }
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "WhatsNew"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache[name] = image
        return image
    }

    static func release() {
        cache.removeAll()
    }
}

/// One of the pictures, filling the frame it is given.
private struct WNPicture: View {
    let name: String

    var body: some View {
        if let image = WhatsNewPictures.image(name) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
        } else {
            Color(white: 0.16)
        }
    }
}

fileprivate extension View {
    /// Puts a layer at its place on the stage, or in the window it sits in.
    func at(_ x: CGFloat, _ y: CGFloat) -> some View {
        offset(x: x, y: y)
    }

    /// A picture across the whole stage.
    func stageFill() -> some View {
        frame(width: WhatsNewStage.width, height: WhatsNewStage.height).clipped()
    }

    /// A scene's own size, its layers placed from the top left.
    func stageFrame() -> some View {
        frame(width: WhatsNewStage.width, height: WhatsNewStage.height, alignment: .topLeading).clipped()
    }
}

/// The design's ink at a strength: white on Dark, black on Light.
private func ink(_ amount: Double) -> Color {
    WhatsNewInk.opacity(amount)
}

/// Picks a value by frame: the first whose range holds it.
private func pick<T>(_ frame: Int, _ choices: [(ClosedRange<Int>, T)], else fallback: T) -> T {
    choices.first { $0.0.contains(frame) }?.1 ?? fallback
}

// MARK: - Pieces every scene uses

/// The pointer, as macOS draws it.
private struct WNPointer: View {
    var body: some View {
        Canvas { context, _ in
            let scale = 0.8648
            let points: [(Double, Double)] = [
                (3.586, 2.152), (3.586, 19.555), (7.65, 15.73), (10.471, 22.233),
                (13.435, 20.99), (10.662, 14.583), (16.304, 14.583),
            ]
            var arrow = Path()
            arrow.move(to: CGPoint(x: points[0].0 * scale, y: points[0].1 * scale))
            for point in points.dropFirst() {
                arrow.addLine(to: CGPoint(x: point.0 * scale, y: point.1 * scale))
            }
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.black))
            context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 1.434, lineJoin: .round))
        }
        .frame(width: 17.2, height: 23.9)
        .shadow(color: .black.opacity(0.35), radius: 1.2, y: 1.24)
    }
}

/// The menu bar over the desktop: Muro's menus on the left, the date and
/// time on the right.
private struct WNMenuBar: View {
    let minute: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 12.43) {
                Text(verbatim: "Muro")
                    .font(.system(size: 9.6, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                ForEach(Self.menuTitles, id: \.self) { title in
                    Text(verbatim: title)
                        .font(.system(size: 9.6, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .at(15.3, 5.7)
            Text(verbatim: "\(Self.date)  \(clockLabel(minute))")
                .font(.system(size: 9.6, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .contentTransition(.numericText())
                .frame(width: 596.3, alignment: .trailing)
                .at(0, 5.7)
        }
        .lineLimit(1)
        .frame(width: WhatsNewStage.width, height: 23, alignment: .topLeading)
        .shadow(color: .black.opacity(0.3), radius: 1.45)
    }

    /// The menus Muro really has, in the words macOS shows them in.
    static var menuTitles: [String] {
        let titles = (NSApp?.mainMenu?.items ?? []).dropFirst()
            .filter { !$0.isHidden && !$0.title.isEmpty }
            .map(\.title)
        return titles.isEmpty ? ["File", "Edit", "View", "Window", "Help"] : Array(titles.prefix(5))
    }

    /// Today, the way the menu bar writes it ("Mon 21 Dec").
    static var date: String {
        let formatter = DateFormatter()
        formatter.locale = Localization.shared.formattingLocale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: Date())
    }
}

/// The soft dark at the foot of every scene, under the words below it.
private struct WNBottomFade: View {
    var body: some View {
        LinearGradient(colors: [.black.opacity(0), .black.opacity(0.32)], startPoint: .top, endPoint: .bottom)
            .frame(width: WhatsNewStage.width, height: 64)
            .at(0, 318.5)
    }
}

// MARK: - Settings

/// Muro's Settings window at the size it has in the scenes: the real one
/// scaled to 0.956, its rows in the same places and words.
private struct WNSettingsWindow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15.3, style: .continuous)
        ZStack(alignment: .topLeading) {
            Color.sysWindow
            content
                .frame(width: 482, alignment: .topLeading)
                .at(26.7, 44)
            // The page runs under the title bar, as in the real window.
            LinearGradient(stops: [
                .init(color: .sysWindow, location: 0),
                .init(color: Color.sysWindow.opacity(0.9), location: 0.62),
                .init(color: Color.sysWindow.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(width: 535.5, height: 44)
            HStack(spacing: 7.6) {
                Circle().fill(Color(hex: 0xFF5F57))
                Circle().fill(Color(hex: 0xFEBC2E))
                Circle().fill(Color(hex: 0x28C840))
            }
            .frame(height: 11.5)
            .frame(width: 49.7)
            .at(17.2, 17.2)
        }
        .frame(width: 535.5, height: 573.8, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(ink(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 21, y: 17.2)
    }
}

/// A section: its name, then its rows in a rounded box. The box clips, so
/// rows it grows to show come into view as it opens.
private struct WNSection<Rows: View>: View {
    let title: String
    let height: CGFloat
    @ViewBuilder var rows: Rows

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13.4, style: .continuous)
        ZStack(alignment: .topLeading) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Color.muroSecondary)
                .at(1.9, 0)
            ZStack(alignment: .topLeading) { rows }
                .frame(width: 482, height: height, alignment: .topLeading)
                .background(shape.fill(Color.sysGroupFill))
                .clipShape(shape)
                .at(0, 19.6)
        }
    }
}

private struct WNDivider: View {
    var body: some View {
        Rectangle().fill(ink(0.12)).frame(width: 426.5, height: 0.5)
    }
}

/// A row's name and the line under it.
private struct WNRowWords: View {
    let title: String
    let subtitle: String
    var width: CGFloat = 352

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(title)
                .font(.system(size: 12.4, weight: .medium))
                .foregroundStyle(Color.muroInk)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.muroSecondary)
                .at(0, 16.9)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: width, alignment: .leading)
    }
}

/// A row with a Settings icon, its words and, if given, a switch.
private struct WNRow: View {
    let icon: SettingsIcon
    let title: String
    let subtitle: String
    var on: Bool?

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNIcon(icon: icon).at(15.3, 12.1)
            WNRowWords(title: title, subtitle: subtitle).at(55.5, 11.5)
            if let on {
                WNSwitch(on: on).at(415, 15)
            }
        }
        .frame(width: 482, height: 53, alignment: .topLeading)
    }
}

/// The real Settings icon, at the window's size.
private struct WNIcon: View {
    let icon: SettingsIcon

    var body: some View {
        SettingsIconView(icon: icon)
            .scaleEffect(28.7 / 30, anchor: .topLeading)
            .frame(width: 28.7, height: 28.7, alignment: .topLeading)
    }
}

/// Muro's switch at the window's size.
private struct WNSwitch: View {
    let on: Bool

    var body: some View {
        Capsule()
            .fill(on ? Color.muroSwitch : Color.sysFill)
            .frame(width: 51.6, height: 23)
            .overlay(alignment: .topLeading) {
                Capsule()
                    .fill(Color.white)
                    .frame(width: 29.6, height: 19.1)
                    .shadow(color: .black.opacity(0.2), radius: 1.45, y: 0.5)
                    .offset(x: on ? 20.1 : 1.9, y: 1.95)
            }
    }
}

/// A look's small picture and name, as on Match the Song's place rows.
private enum WNLook {
    case vinyl, lyrics, colors

    var name: String {
        switch self {
        case .vinyl: return L("Vinyl", ctx: "songlook")
        case .lyrics: return L("Lyrics", ctx: "songlook")
        case .colors: return L("Colors", ctx: "songlook")
        }
    }
}

private struct WNLookThumbnail: View {
    let look: WNLook

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5.7, style: .continuous)
        ZStack(alignment: .topLeading) {
            WNPicture(name: look == .vinyl ? "vinyl" : "lyrics")
                .frame(width: 61.2, height: 38.3)
                .clipped()
            switch look {
            case .vinyl:
                WNPicture(name: "cover")
                    .frame(width: 8.03, height: 8.03)
                    .clipShape(Circle())
                    .at(26.58, 12.81)
            case .lyrics:
                WNPicture(name: "cover")
                    .frame(width: 9.08, height: 9.08)
                    .clipShape(RoundedRectangle(cornerRadius: 0.8))
                    .at(7.65, 16.26)
                Capsule().fill(.white.opacity(0.45)).frame(width: 24.86, height: 1.53).at(21.04, 16.73)
                Capsule().fill(.white.opacity(0.95)).frame(width: 29.64, height: 1.53).at(21.04, 20.08)
                Capsule().fill(.white.opacity(0.45)).frame(width: 21.04, height: 1.53).at(21.04, 23.43)
            case .colors:
                EmptyView()
            }
        }
        .frame(width: 61.2, height: 38.3, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.13), lineWidth: 0.96))
    }
}

/// One of Match the Song's places: its symbol, its words, the look it
/// shows, and its switch.
private struct WNPlaceRow: View {
    let place: SongPlace
    let look: WNLook

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(systemName: place.symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SettingsIcon.replay.glyph(for: Appearance.shared.look))
                .frame(width: 28.7, height: 28.7)
                .at(15.3, 13.4)
            WNRowWords(title: place.name, subtitle: place.detail, width: 196).at(55.5, 12.8)
            lookButton.at(257.3, 3.8)
            WNSwitch(on: true).at(415, 16.3)
        }
        .frame(width: 482, height: 63.1, alignment: .topLeading)
    }

    private var lookButton: some View {
        ZStack(alignment: .topLeading) {
            WNLookThumbnail(look: look).at(4.7, 4.8)
            Text(look.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ink(0.77))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 54, alignment: .leading)
                .at(74.5, 16.9)
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 3.3, y: 3.55))
                path.addLine(to: CGPoint(x: 0, y: 7.1))
            }
            .stroke(ink(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .frame(width: 3.3, height: 7.1)
            .at(132.2, 20.4)
        }
        .frame(width: 146.3, height: 47.8, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9.6, style: .continuous).fill(ink(0.08)))
    }
}

/// A row under the places: what Match the Song listens to.
private struct WNPlayerRow: View {
    let title: String
    let subtitle: String
    let on: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNIcon(icon: .replay).at(15.3, 4.4)
            WNRowWords(title: title, subtitle: subtitle).at(55.5, 3.8)
            WNSwitch(on: on).at(415, 7.3)
        }
        .frame(width: 482, height: 45.2, alignment: .topLeading)
    }
}

/// Settings > Energy, as it is out of the box.
private struct WNEnergy: View {
    var body: some View {
        WNSection(title: L("ENERGY"), height: 212.9) {
            WNRow(icon: .lowPower, title: L("Auto-pause in Low Power Mode"),
                  subtitle: L("Freeze while saving energy"), on: true)
            WNDivider().at(55.5, 52.9)
            WNRow(icon: .lowBattery, title: L("Auto-pause below 20% battery"),
                  subtitle: L("Resumes automatically on power"), on: true)
                .at(0, 53.4)
            WNDivider().at(55.5, 106.2)
            WNRow(icon: .covered, title: L("Auto-pause when covered"),
                  subtitle: L("Freeze when a window or full screen app covers it"), on: true)
                .at(0, 106.7)
            WNDivider().at(55.5, 159.6)
            WNRow(icon: .desktopOnly, title: L("Play only on desktop"),
                  subtitle: L("Freeze while a window is open on that screen"), on: false)
                .at(0, 160.1)
        }
    }
}

/// Settings > Music, with Match the Song off or on.
private struct WNMusicSettings: View {
    let on: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNSection(title: L("MUSIC"), height: on ? 340.8 : 52.9) {
                WNRow(icon: .music, title: L("Match the Song"),
                      subtitle: L("Live wallpapers follow the song playing"), on: on)
                Group {
                    WNPlaceRow(place: .desktop, look: .vinyl).at(0, 52.9)
                    WNPlaceRow(place: .lockScreen, look: .lyrics).at(0, 116)
                    WNPlaceRow(place: .screenSaver, look: .colors).at(0, 179.1)
                    WNDivider().at(55.5, 242.2)
                    WNPlayerRow(title: L("Music Apps"), subtitle: L("Apple Music, Spotify and YouTube Music"), on: true)
                        .at(0, 250.4)
                    WNPlayerRow(title: L("Browsers"), subtitle: L("Songs on YouTube and other websites"), on: false)
                        .at(0, 295.6)
                }
                .opacity(on ? 1 : 0)
            }
            Text(L("Each place has its own switch and its own look. Click a look to change it."))
                .font(.system(size: 10.5))
                .foregroundStyle(Color.muroSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 478, alignment: .leading)
                .opacity(on ? 1 : 0)
                .at(1.9, 370)
            WNEnergy().at(0, on ? 402.1 : 91.6)
        }
    }
}

/// The time field on Day Starts and Night Starts.
private struct WNTimeStepper: View {
    let minute: Int

    var body: some View {
        HStack(spacing: 8.6) {
            Text(clockLabel(minute))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(ink(0.85))
                .lineLimit(1)
                .fixedSize()
            Path { path in
                path.move(to: CGPoint(x: 0, y: 2.6))
                path.addLine(to: CGPoint(x: 2.2, y: 0.4))
                path.addLine(to: CGPoint(x: 4.4, y: 2.6))
                path.move(to: CGPoint(x: 0, y: 4.9))
                path.addLine(to: CGPoint(x: 2.2, y: 7.1))
                path.addLine(to: CGPoint(x: 4.4, y: 4.9))
            }
            .stroke(ink(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            .frame(width: 4.4, height: 7.5)
        }
        .padding(.leading, 11.5)
        .padding(.trailing, 9.6)
        .frame(height: 26.4)
        .background(Capsule().fill(ink(0.09)))
        .overlay(Capsule().strokeBorder(ink(0.15), lineWidth: 1))
    }
}

/// Settings > Playback's day and night rows.
private struct WNNightSettings: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            WNSection(title: L("PLAYBACK"), height: 106.2) {
                WNRow(icon: .dayStarts, title: L("Day Starts"),
                      subtitle: L("Day versions play from this time"))
                WNTimeStepper(minute: 6 * 60)
                    .frame(width: 466.7, alignment: .trailing)
                    .at(0, 13.3)
                WNDivider().at(55.5, 52.9)
                WNRow(icon: .nightStarts, title: L("Night Starts"),
                      subtitle: L("Night versions play from this time"))
                    .at(0, 53.4)
                WNTimeStepper(minute: 18 * 60)
                    .frame(width: 466.7, alignment: .trailing)
                    .at(0, 66.7)
            }
            WNEnergy().at(0, 145)
        }
    }
}

// MARK: - 1. Match the Song

/// The song in the scene. Made up for it, words and all.
private enum WNSong {
    static let title = "Slow Satellites"
    static let artist = "Mira Sol"
    static let lines = [
        "Paper lanterns on the water",
        "Every streetlight hums along",
        "Slow satellites above us",
        "Spinning softly till the dawn",
        "Hold the evening a little longer",
        "Every window turning gold",
        "Somewhere a radio plays",
    ]
}

/// A: Settings, Match the Song off. B: the pointer on its switch. C: on, its
/// places open. D: Music's mini player. E: the song playing. F: the desktop
/// in the Vinyl look. G: the record has turned. H and I: the lock screen in
/// the Lyrics look, a line lighting word by word.
private struct WNMatchTheSong: View {
    let frame: Int
    let litWords: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNPicture(name: "snowfall").stageFill()
            WNVinylLook(turned: frame >= 6)
                .opacity(frame >= 5 ? 1 : 0)
            WNSongLockScreen(current: frame >= 8 ? 3 : 2, litWords: litWords)
                .opacity(frame >= 7 ? 1 : 0)
            WNMenuBar(minute: 9 * 60 + 41)
                .opacity(frame == 5 || frame == 6 ? 1 : 0)
            WNSettingsWindow { WNMusicSettings(on: frame >= 2) }
                .opacity(frame <= 4 ? 1 : 0)
                .at(38.3, frame <= 4 ? 15.3 : 28.7)
            WNBottomFade()
            WNMiniPlayer(playing: frame >= 4)
                .opacity(frame == 3 || frame == 4 ? 1 : 0)
                .at(330.9, pick(frame, [(0...2, 292.6), (3...4, 269.7)], else: 279.2))
            WNPointer()
                .opacity(frame <= 4 ? 1 : 0)
                .at(pick(frame, [(0...0, 432.2), (1...2, 494.6), (3...4, 565.6)], else: 578.8),
                    pick(frame, [(0...0, 204.6), (1...2, 105.8), (3...4, 310.9)], else: 326.1))
        }
        .stageFrame()
    }
}

/// The Vinyl look on the desktop: the record with the song's cover as its
/// label, turning.
private struct WNVinylLook: View {
    let turned: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNPicture(name: "vinyl").stageFill()
            WNPicture(name: "cover")
                .frame(width: 79.8, height: 79.8)
                .clipShape(Circle())
                .rotationEffect(.degrees(turned ? 170 : 0))
                .at(306 - 39.9, 168.3 - 39.9)
            Circle()
                .fill(Color(hex: 0x141414))
                .frame(width: 6.7, height: 6.7)
                .at(306 - 3.35, 168.3 - 3.35)
            VStack(spacing: 2.4) {
                Text(verbatim: WNSong.title)
                    .font(.system(size: 10.7, weight: .semibold))
                    .foregroundStyle(.white)
                Text(verbatim: WNSong.artist)
                    .font(.system(size: 8.6))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .shadow(color: .black.opacity(0.3), radius: 1.9)
            .frame(width: WhatsNewStage.width)
            .at(0, 304.8)
        }
    }
}

/// The lock screen in the Lyrics look.
private struct WNSongLockScreen: View {
    let current: Int
    let litWords: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNPicture(name: "lyrics").stageFill()
            Text(Self.date)
                .font(.system(size: 9.6, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: WhatsNewStage.width)
                .at(0, 21)
            Text(verbatim: "9:41")
                .font(.system(size: 55.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: WhatsNewStage.width)
                .at(0, 31.6)
            WNPicture(name: "cover")
                .frame(width: 90.8, height: 90.8)
                .clipShape(RoundedRectangle(cornerRadius: 2.3, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 3.35, y: 2.9)
                .at(92.3, 186.9)
            Text(verbatim: WNSong.title)
                .font(.system(size: 9.9, weight: .semibold))
                .foregroundStyle(.white)
                .at(92.3, 289.3)
            Text(verbatim: WNSong.artist)
                .font(.system(size: 7.9))
                .foregroundStyle(.white.opacity(0.7))
                .at(92.3, 303.5)
            WNLyrics(current: current, litWords: litWords)
                .frame(width: 315.6, height: 214.2, alignment: .topLeading)
                .clipped()
                .at(213.7, 141.5)
        }
    }

    /// Today, as the lock screen writes it ("Monday, December 21").
    static var date: String {
        let formatter = DateFormatter()
        formatter.locale = Localization.shared.formattingLocale
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return formatter.string(from: Date())
    }
}

/// The song's lines, the one being sung lit word by word and the others
/// fading and softening the further they are from it.
private struct WNLyrics: View {
    let current: Int
    let litWords: Int

    private static let fade: [Double] = [1, 0.82, 0.51, 0.27]
    private static let blur: [CGFloat] = [0, 0.285, 0.48, 0.6]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(WNSong.lines.enumerated()), id: \.offset) { index, line in
                let distance = min(abs(index - current), 3)
                words(line, lit: index == current ? litWords : 0)
                    .opacity(Self.fade[distance])
                    .blur(radius: Self.blur[distance])
                    .at(0, 36.3 + 30.6 * CGFloat(index - current + 2))
            }
        }
    }

    private func words(_ line: String, lit: Int) -> some View {
        HStack(spacing: 4.4) {
            ForEach(Array(line.split(separator: " ").enumerated()), id: \.offset) { index, word in
                Text(verbatim: String(word))
                    .opacity(index < lit ? 1 : 0.55)
            }
        }
        .font(.system(size: 16.065, weight: .bold))
        .foregroundStyle(.white)
        .fixedSize()
    }
}

/// Music's mini player, playing the song.
private struct WNMiniPlayer: View {
    let playing: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15.3, style: .continuous)
        ZStack(alignment: .topLeading) {
            WNPicture(name: "cover")
                .frame(width: 49.7, height: 49.7)
                .clipShape(RoundedRectangle(cornerRadius: 7.7, style: .continuous))
                .at(10.5, 10.5)
            Text(verbatim: WNSong.title)
                .font(.system(size: 12.4, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .at(71.7, 14.2)
            Text(verbatim: WNSong.artist)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .at(71.7, 32.1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16)).frame(width: 130.1, height: 2.9)
                Capsule().fill(.white.opacity(0.8)).frame(width: playing ? 28.7 : 1.9, height: 2.9)
            }
            .at(71.7, 53.7)
            ZStack {
                Circle().fill(.white.opacity(0.92))
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x1E1E1E))
                    .contentTransition(.symbolEffect(.replace))
                    .offset(x: playing ? 0 : 1)
            }
            .frame(width: 32.5, height: 32.5)
            .at(213.2, 19.1)
        }
        .frame(width: 258.2, height: 70.8, alignment: .topLeading)
        .background(shape.fill(Color(hex: 0x2A2A2C).opacity(0.9)))
        .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 17.2, y: 13.4)
    }
}

// MARK: - 2. Day and Night

/// J: Taipei 101's page, Day. K: the pointer on Night. L: the night version.
/// M: Settings, Night Starts. N: the desktop at 5:59 PM. O: 6:00 PM, and the
/// desktop turns to night by itself.
private struct WNDayAndNight: View {
    let frame: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNPicture(name: "taipei-day").stageFill()
            WNPicture(name: "taipei-night").stageFill()
                .opacity(frame >= 5 ? 1 : 0)
            WNWallpaperPage(night: frame >= 2)
                .opacity(frame <= 2 ? 1 : 0)
            WNMenuBar(minute: frame >= 5 ? 18 * 60 : 17 * 60 + 59)
                .opacity(frame >= 4 ? 1 : 0)
            WNSettingsWindow { WNNightSettings() }
                .opacity(frame == 3 ? 1 : 0)
                .at(38.3, frame == 3 ? 15.3 : 28.7)
            WNBottomFade()
            WNPointer()
                .opacity(frame <= 3 ? 1 : 0)
                .at(pick(frame, [(0...0, 300), (1...2, 223.9), (3...3, 519.6)], else: 542.6),
                    pick(frame, [(0...0, 150), (1...2, 277.4), (3...3, 161.4)], else: 184.3))
        }
        .stageFrame()
    }
}

/// A day and night live wallpaper's page: the Day and Night buttons over
/// its bar.
private struct WNWallpaperPage: View {
    let night: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            WNPicture(name: "taipei-day").stageFill()
            WNPicture(name: "taipei-night").stageFill()
                .opacity(night ? 1 : 0)
            LinearGradient(stops: [
                .init(color: .black.opacity(0), location: 0.45),
                .init(color: .black.opacity(0.5), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(width: WhatsNewStage.width, height: WhatsNewStage.height)
            dayNightBar
                .frame(width: WhatsNewStage.width)
                .at(0, 255)
            pageBar
                .frame(width: WhatsNewStage.width)
                .at(0, 309)
        }
    }

    private var dayNightBar: some View {
        HStack(spacing: 6) {
            WNDayNightButton(day: true, selected: !night)
            WNDayNightButton(day: false, selected: night)
            Text(L("Day from %@, night from %@", clockLabel(6 * 60), clockLabel(18 * 60)))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 7)
        .padding(.trailing, 16)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.3)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }

    private var pageBar: some View {
        HStack(spacing: 14) {
            WNGlassCircle(symbol: "chevron.left")
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "Taipei 101")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(verbatim: "3840×2160, \(formatSize(36_000_000))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .lineLimit(1)
            .fixedSize()
            WNGlassCircle(symbol: "heart")
            Text(L("Set Wallpaper"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 20)
                .frame(minWidth: 125)
                .frame(height: 36)
                .background(Capsule().fill(Color.muroAccent))
        }
        .padding(8)
        .background(Capsule().fill(Color.black.opacity(0.3)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

private struct WNDayNightButton: View {
    let day: Bool
    let selected: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: day ? "sun.max.fill" : "moon.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(day ? L("Day", ctx: "daynight") : L("Night", ctx: "daynight"))
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Capsule().fill(Color.white.opacity(selected ? 0.18 : 0)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5))
    }
}

private struct WNGlassCircle: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 36, height: 36)
            .background(Circle().fill(Color.white.opacity(0.12)))
    }
}

// MARK: - The Library (3 and 4)

/// The live wallpapers in the Library in both scenes, in their order.
private struct WNCard: Identifiable {
    let id: String
    let picture: String
    let title: String
    let dayNight: Bool

    static let all: [WNCard] = [
        WNCard(id: "moonrise", picture: "card-blue-moonrise", title: "Blue Moonrise", dayNight: false),
        WNCard(id: "delorean", picture: "card-delorean", title: "DeLorean Christmas", dayNight: false),
        WNCard(id: "hogwarts", picture: "card-hogwarts", title: "Flight to Hogwarts", dayNight: false),
        WNCard(id: "taipei", picture: "taipei-day", title: "Taipei 101", dayNight: true),
        WNCard(id: "cozy", picture: "card-cozy", title: "Cozy Christmas Living Room", dayNight: false),
        WNCard(id: "tokyo", picture: "card-tokyo", title: "Tokyo Skyline", dayNight: true),
        WNCard(id: "island", picture: "card-island", title: "Island House", dayNight: true),
        WNCard(id: "snowy", picture: "card-snowy", title: "Snowy Mountain Cabin", dayNight: true),
    ]

    /// The picture added in Your Own Pictures.
    static let imported = WNCard(id: "imported", picture: "cliffs", title: "IMG_4821", dayNight: false)

    /// Where the grid's nth card sits: two to a row.
    static func slot(_ index: Int) -> CGPoint {
        CGPoint(x: index % 2 == 0 ? 24 : 312.5, y: 156 + 168.35 * CGFloat(index / 2))
    }
}

/// A card in the Library grid, at the scenes' size: the real card scaled
/// to 0.817, its tag the real one.
private struct WNCardView: View {
    let card: WNCard
    var imported = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13.1, style: .continuous)
        ZStack(alignment: .topLeading) {
            WNPicture(name: card.picture)
                .frame(width: 275.5, height: 155.3)
                .clipped()
            LinearGradient(stops: [
                .init(color: .black.opacity(0), location: 0.45),
                .init(color: .black.opacity(0.7), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            Text(verbatim: card.title)
                .font(.system(size: 10.6, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .at(11.4, 130.8)
            Group {
                if imported {
                    ImportedBadge()
                } else if card.dayNight {
                    DayNightBadge()
                }
            }
            .fixedSize()
            .scaleEffect(0.817, anchor: .topLeading)
            .at(9.8, 9.8)
        }
        .frame(width: 275.5, height: 155.3, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.07), lineWidth: 0.8))
    }
}

/// The Library page behind the cards: its colour, the count, Sort, Type and
/// Select, and the drop zone.
private struct WNLibraryBackdrop: View {
    var body: some View {
        LinearGradient(colors: [
            .dynamic(light: NSColor(hex: 0xF4F5F9), dark: NSColor(hex: 0x272B39)),
            .dynamic(light: NSColor(hex: 0xE7E9EF), dark: NSColor(hex: 0x1A1C23)),
        ], startPoint: .top, endPoint: .bottom)
        .frame(width: WhatsNewStage.width, height: WhatsNewStage.height)
    }
}

private struct WNLibraryBar: View {
    let count: String
    let type: String
    let typeSet: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(count)
                .font(.system(size: 10.2, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
                .lineLimit(1)
                .at(24, 25.2)
            HStack(spacing: 6.5) {
                WNFilterPill(title: L("Sort"), value: L("Newest"), set: false, fill: 0.09)
                WNFilterPill(title: L("Type", ctx: "filter"), value: type, set: typeSet, fill: 0.15)
                selectPill
            }
            .frame(width: 588, alignment: .trailing)
            .at(0, 14)
        }
    }

    private var selectPill: some View {
        HStack(spacing: 5.7) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 9, weight: .semibold))
            Text(L("Select"))
                .font(.system(size: 10.2, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(ink(0.88))
        .padding(.horizontal, 13.1)
        .frame(height: 34.3)
        .background(Capsule().fill(ink(0.09)))
        .overlay(Capsule().strokeBorder(ink(0.16), lineWidth: 0.8))
    }
}

/// Sort or Type: a grey name, the value, and a chevron.
private struct WNFilterPill: View {
    let title: String
    let value: String
    let set: Bool
    let fill: Double

    var body: some View {
        HStack(spacing: 6.5) {
            Text(title)
                .font(.system(size: 10.2, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
            Text(value)
                .font(.system(size: 10.6, weight: .semibold))
                .foregroundStyle(set ? Color.muroAccent : ink(0.95))
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 2.85, y: 2.8))
                path.addLine(to: CGPoint(x: 5.7, y: 0))
            }
            .stroke(ink(0.65), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            .frame(width: 5.7, height: 2.8)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 14.7)
        .frame(height: 34.3)
        .background(Capsule().fill(ink(fill)))
        .overlay(Capsule().strokeBorder(ink(0.16), lineWidth: 0.8))
    }
}

/// The drop zone at the top of the Library.
private struct WNDropZone: View {
    let lit: Bool
    let title: String
    let added: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack(alignment: .topLeading) {
            ZStack {
                Circle().fill(LinearGradient(colors: [ink(0.16), ink(0.07)], startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(ink(0.18), lineWidth: 0.8)
                PlusGlyph(span: 16.5, thickness: 2.5, colour: .muroAccent)
            }
            .frame(width: 45.8, height: 45.8)
            .at(20.4, 18)
            VStack(alignment: .leading, spacing: 3.3) {
                Text(title)
                    .font(.system(size: 11.4, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                Text(L("MP4, MOV and M4V videos, GIFs, JPEG, PNG and HEIC pictures, .saver screen savers, and interactive wallpapers (HTML)"))
                    .font(.system(size: 9.4))
                    .foregroundStyle(Color.muroSecondary)
            }
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(width: 429.9, height: 81.7, alignment: .leading)
            .at(82.6, 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13.1, weight: .semibold))
                .foregroundStyle(Color.muroGreen)
                .frame(width: 14.7, height: 14.7)
                .opacity(added ? 1 : 0)
                .at(528.9, 33.5)
        }
        .frame(width: 564, height: 81.7, alignment: .topLeading)
        .background(shape.fill(LinearGradient(
            colors: [ink(lit ? 0.12 : 0.075), ink(lit ? 0.05 : 0.03)],
            startPoint: .top, endPoint: .bottom
        )))
        .overlay(shape.strokeBorder(lit ? Color.muroAccent.opacity(0.65) : ink(0.12), lineWidth: lit ? 1.2 : 0.8))
    }

    static var invitation: String {
        L("Drop videos, pictures, screen savers or interactive wallpapers here, or click to import")
    }
}

// MARK: - 3. Your Own Pictures

/// P1: a photo picked up over the Library. P2: over the drop zone. P3: added,
/// first in the grid and marked Imported. P4: on the desktop.
private struct WNOwnPictures: View {
    let frame: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            WNPicture(name: "cliffs").stageFill()
            library
                .opacity(frame <= 2 ? 1 : 0)
            WNMenuBar(minute: 9 * 60 + 41)
                .opacity(frame == 3 ? 1 : 0)
            WNBottomFade()
            WNPointer()
                .opacity(frame <= 2 ? 1 : 0)
                .at(pick(frame, [(0...0, 492), (1...1, 318), (2...2, 194.8)], else: 218.8),
                    pick(frame, [(0...0, 268), (1...1, 90), (2...2, 241.4)], else: 265.4))
        }
        .stageFrame()
    }

    private var library: some View {
        let added = frame >= 2
        return ZStack(alignment: .topLeading) {
            WNLibraryBackdrop()
            WNLibraryBar(count: LN("%@ downloaded", added ? 28 : 27),
                         type: L("All", ctx: "filter"), typeSet: false)
            WNDropZone(lit: frame == 1,
                       title: added ? L("%@ added.", WNCard.imported.title) : WNDropZone.invitation,
                       added: added)
                .at(24, 60)
            WNCardView(card: WNCard.imported, imported: true)
                .opacity(added ? 1 : 0)
                .at(WNCard.slot(0).x, WNCard.slot(0).y)
            ForEach(Array(WNCard.all.enumerated()), id: \.element.id) { index, card in
                let slot = WNCard.slot(added ? index + 1 : index)
                WNCardView(card: card).at(slot.x, slot.y)
            }
            WNDraggedPhoto(frame: frame)
        }
    }
}

/// The photo being dragged in from Finder, with its name under it. Dropped,
/// it grows into the grid's first card as that card appears.
private struct WNDraggedPhoto: View {
    let frame: Int

    var body: some View {
        let dropped = frame >= 2
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack(alignment: .topLeading) {
            WNPicture(name: "cliffs")
                .frame(width: dropped ? 275.5 : 118, height: dropped ? 155.3 : 79)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.45), radius: 12, y: 10)
            Text(verbatim: "IMG_4821.jpg")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color(hex: 0x0060CC).opacity(0.95)))
                .opacity(dropped ? 0 : 1)
                .at(18.5, 83)
        }
        .rotationEffect(.degrees(pick(frame, [(0...0, -6.0), (1...1, -3.0)], else: 0)))
        .opacity(dropped ? 0 : 1)
        .at(pick(frame, [(0...0, 440), (1...1, 262)], else: 24),
            pick(frame, [(0...0, 236), (1...1, 58)], else: 156))
    }
}

// MARK: - 4. Filter Your Library

/// R: the pointer on Type. S: the menu, on Day and Night. T: only the day
/// and night live wallpapers, moved up to the top.
private struct WNFilterLibrary: View {
    let frame: Int

    var body: some View {
        let filtered = frame >= 2
        return ZStack(alignment: .topLeading) {
            WNLibraryBackdrop()
            WNLibraryBar(
                count: filtered ? LN("%@ day and night live wallpapers", 4) : LN("%@ downloaded", 28),
                type: filtered ? categoryTitle(HostedDayNight.section) : L("All", ctx: "filter"),
                typeSet: filtered
            )
            WNDropZone(lit: false, title: WNDropZone.invitation, added: false)
                .opacity(filtered ? 0 : 1)
                .at(24, filtered ? 52 : 60)
            WNCardView(card: WNCard.imported, imported: true)
                .opacity(filtered ? 0 : 1)
                .at(WNCard.slot(0).x, WNCard.slot(0).y)
            ForEach(Array(WNCard.all.enumerated()), id: \.element.id) { index, card in
                let place = position(of: card, index: index, filtered: filtered)
                WNCardView(card: card)
                    .opacity(filtered && !card.dayNight ? 0 : 1)
                    .at(place.x, place.y)
            }
            WNTypeMenu(hovering: frame == 1)
                .opacity(frame == 1 ? 1 : 0)
                .at(333.1, frame == 0 ? 48.9 : 54.9)
            WNBottomFade()
            WNPointer()
                .opacity(filtered ? 0 : 1)
                .at(frame == 0 ? 472.2 : 426.9, frame == 0 ? 33.9 : 169.9)
        }
        .stageFrame()
    }

    /// Unfiltered, every card is one place on from the picture just added.
    /// Filtered, the day and night ones fill the top two rows.
    private func position(of card: WNCard, index: Int, filtered: Bool) -> CGPoint {
        let dayNight = WNCard.all.filter(\.dayNight)
        if filtered, let rank = dayNight.firstIndex(where: { $0.id == card.id }) {
            return CGPoint(x: rank % 2 == 0 ? 24 : 312.5, y: 62 + 168.4 * CGFloat(rank / 2))
        }
        return WNCard.slot(index + 1)
    }
}

/// The Type menu, open.
private struct WNTypeMenu: View {
    let hovering: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13.1, style: .continuous)
        ZStack(alignment: .topLeading) {
            row(L("All", ctx: "filter"), checked: true).at(5.7, 5.7)
            line.at(9, 37.6)
            row(L("Live Wallpapers", ctx: "filter")).at(5.7, 42.5)
            row(categoryTitle(HostedColors.section)).at(5.7, 71.1)
            row(categoryTitle(HostedDayNight.section), hovered: hovering).at(5.7, 99.7)
            row(categoryTitle(HostedStatics.category)).at(5.7, 128.3)
            row(categoryTitle(InteractiveWallpapers.category)).at(5.7, 156.9)
            line.at(9, 188.8)
            row(L("Imported", ctx: "filter")).at(5.7, 193.7)
        }
        .frame(width: 171.7, height: 227.2, alignment: .topLeading)
        .background(shape.fill(Color.dynamic(
            light: NSColor.white.withAlphaComponent(0.96),
            dark: NSColor(hex: 0x24262D).withAlphaComponent(0.96)
        )))
        .overlay(shape.strokeBorder(ink(0.11), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.5), radius: 14.7, y: 13.1)
    }

    private var line: some View {
        Rectangle().fill(ink(0.09)).frame(width: 153.7, height: 0.5)
    }

    private func row(_ title: String, checked: Bool = false, hovered: Bool = false) -> some View {
        ZStack(alignment: .leading) {
            Text(title)
                .font(.system(size: 10.2, weight: checked ? .semibold : .regular))
                .foregroundStyle(ink(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 128, alignment: .leading)
                .padding(.leading, 9.8)
            if checked {
                Path { path in
                    path.move(to: CGPoint(x: 0.6, y: 3.9))
                    path.addLine(to: CGPoint(x: 3.4, y: 6.7))
                    path.addLine(to: CGPoint(x: 8.4, y: 0.7))
                }
                .stroke(Color.muroAccent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 9, height: 7.4)
                .offset(x: 141.4)
            }
        }
        .frame(width: 160.2, height: 27.8, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ink(hovered ? 0.08 : 0)))
    }
}
