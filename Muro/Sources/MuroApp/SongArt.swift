import AppKit
import MuroKit
import simd
import SwiftUI

// Match the Song's 15 looks (6.4), drawn exactly as the approved demo drew
// them (`diagnostics/song-looks-2026-12-17/`): the twelve kinds of look
// Wallper has, drawn by us, and Moon, CD and Cover Wall of our own.
//
// Each is drawn into a looping video once per song (`SongVideoMaker`), so
// what plays costs only video playback. The words of Lyrics and Verse are
// left out of their video and drawn over it live (`SongLyricsLayer`); the
// Looks panel draws them here, in SwiftUI, only while it is open.

// MARK: - The song, ready to draw

/// A song as the looks draw it: its name, its cover, the cover's colours and
/// the brightest of them for the glows.
@available(macOS 15, *)
struct SongArt {
    let identity: String
    let title: String
    let artist: String
    let cover: CGImage
    let image: NSImage
    let colours: [SIMD3<Float>]
    /// The most vivid of the song's colours at full brightness, for glows.
    let glowRGB: SIMD3<Float>
    var glow: Color { songColor(glowRGB) }

    init(identity: String, title: String, artist: String, cover: CGImage, colours: [SIMD3<Float>]) {
        self.identity = identity
        self.title = title
        self.artist = artist
        self.cover = cover
        image = NSImage(cgImage: cover, size: NSSize(width: cover.width, height: cover.height))
        self.colours = colours
        var best = colours.first ?? SIMD3<Float>(0.5, 0.5, 0.5)
        var bestScore: Float = -1
        for c in colours {
            let top = max(c.x, c.y, c.z), bottom = min(c.x, c.y, c.z)
            let saturation = top > 0 ? (top - bottom) / top : 0
            let score = saturation * 0.75 + top * 0.25
            if score > bestScore {
                bestScore = score
                best = c
            }
        }
        glowRGB = best / max(best.x, best.y, best.z, 0.001)
    }
}

/// What Settings and the Looks panel draw before any song was heard, or for
/// a song with no cover anywhere: a cover of Muro's own, a deep violet into a
/// warm pink with a note on it, and words that say what to do.
@available(macOS 15, *)
extension SongArt {
    static let sampleIdentity = "muro|sample"

    static func sample(title: String? = nil, artist: String? = nil, identity: String = sampleIdentity) -> SongArt {
        let cover = sampleCover
        return SongArt(
            identity: identity,
            title: title ?? L("Your Song"),
            artist: artist ?? L("Play one and it shows here"),
            cover: cover,
            colours: sampleColours
        )
    }

    private static let sampleColours: [SIMD3<Float>] = SongPalette.quantized(SongPalette.colours(from: sampleCover))

    private static let sampleCover: CGImage = {
        let side = 600
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let colors = [
            CGColor(srgbRed: 0.16, green: 0.09, blue: 0.38, alpha: 1),
            CGColor(srgbRed: 0.55, green: 0.18, blue: 0.62, alpha: 1),
            CGColor(srgbRed: 0.93, green: 0.36, blue: 0.48, alpha: 1),
        ] as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1])!
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: CGFloat(side)), end: CGPoint(x: CGFloat(side), y: 0), options: []
        )
        let glow = CGGradient(
            colorsSpace: space,
            colors: [CGColor(srgbRed: 1, green: 0.72, blue: 0.45, alpha: 0.55), CGColor(srgbRed: 1, green: 0.72, blue: 0.45, alpha: 0)] as CFArray,
            locations: [0, 1]
        )!
        context.drawRadialGradient(
            glow, startCenter: CGPoint(x: CGFloat(side) * 0.78, y: CGFloat(side) * 0.2), startRadius: 0,
            endCenter: CGPoint(x: CGFloat(side) * 0.78, y: CGFloat(side) * 0.2), endRadius: CGFloat(side) * 0.6, options: []
        )
        let configuration = NSImage.SymbolConfiguration(pointSize: CGFloat(side) * 0.36, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white.withAlphaComponent(0.92)]))
        if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let size = note.size
            note.draw(in: NSRect(
                x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                width: size.width, height: size.height
            ))
            NSGraphicsContext.restoreGraphicsState()
        }
        return context.makeImage()!
    }()
}

extension SongWords {
    /// The sample song's words, a line every four seconds, said again every
    /// twelve.
    static var sample: SongWords {
        let lines = [
            L("Play a song you love"),
            L("and its words show here,"),
            L("lighting up word by word."),
        ]
        var made: [SongLyricLine] = []
        for (index, text) in lines.enumerated() {
            let start = Double(index) * 4 + 0.3
            let end = start + 3.4
            let parts = text.split(separator: " ").map(String.init)
            let step = (end - start) / Double(max(1, parts.count))
            let words = parts.enumerated().map { offset, part in
                SongLyricWord(
                    text: offset == parts.count - 1 ? part : part + " ",
                    start: start + Double(offset) * step,
                    end: start + Double(offset + 1) * step
                )
            }
            made.append(SongLyricLine(text: text, start: start, end: end, words: words))
        }
        return SongWords(kind: .found, lines: made, wordTimed: true, duration: 12)
    }

    static let sampleLoop: Double = 12
}

func songColor(_ c: SIMD3<Float>) -> Color {
    Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z))
}

// MARK: - Names and words

extension SongLook {
    var name: String {
        switch self {
        case .colors: return L("Colors", ctx: "songlook")
        case .artwork: return L("Artwork", ctx: "songlook")
        case .lyrics: return L("Lyrics", ctx: "songlook")
        case .vinyl: return L("Vinyl", ctx: "songlook")
        case .record: return L("Record", ctx: "songlook")
        case .sleeve: return L("Sleeve", ctx: "songlook")
        case .turntable: return L("Turntable", ctx: "songlook")
        case .glassTurntable: return L("Glass Turntable", ctx: "songlook")
        case .ambient: return L("Ambient", ctx: "songlook")
        case .split: return L("Split", ctx: "songlook")
        case .type: return L("Type", ctx: "songlook")
        case .verse: return L("Verse", ctx: "songlook")
        case .moon: return L("Moon", ctx: "songlook")
        case .cd: return L("CD", ctx: "songlook")
        case .coverWall: return L("Cover Wall", ctx: "songlook")
        }
    }

    var blurb: String {
        switch self {
        case .colors: return L("The cover's colors, slowly moving.")
        case .artwork: return L("The cover in the middle, over its own colors.")
        case .lyrics: return L("The cover, with the song's words beside it, lighting up word by word.")
        case .vinyl: return L("A record spins in the middle, with the cover on its label.")
        case .record: return L("A big record at the edge of the screen, the song name beside it.")
        case .sleeve: return L("The cover, with the record half out of it.")
        case .turntable: return L("A record player with the album beside it. The record spins.")
        case .glassTurntable: return L("The same record player on black glass, with its reflection.")
        case .ambient: return L("The cover blurred across the whole screen, the song in the corner.")
        case .split: return L("The cover fills half the screen, the song name the other half.")
        case .type: return L("Just the song name and the artist, big.")
        case .verse: return L("The song's words in the middle of the screen, word by word.")
        case .moon: return L("The cover becomes a glowing moon, rising over a dark hill.")
        case .cd: return L("A shiny CD spins with the cover printed on it.")
        case .coverWall: return L("Rows of the covers you played lately slide by, the one playing in front.")
        }
    }
}

extension SongPlace {
    var name: String {
        switch self {
        case .desktop: return L("Desktop")
        case .lockScreen: return L("Lock Screen", ctx: "songplace")
        case .screenSaver: return L("Screen Saver", ctx: "songplace")
        }
    }

    var detail: String {
        switch self {
        case .desktop: return L("On every screen")
        case .lockScreen: return L("While your Mac is locked")
        case .screenSaver: return L("When the screen saver starts")
        }
    }

    var symbol: String {
        switch self {
        case .desktop: return "desktopcomputer"
        case .lockScreen: return "lock.fill"
        case .screenSaver: return "sparkles.tv"
        }
    }
}

/// The words a look shows in the Looks panel: the song's, where the song is,
/// and the two notes for when there are none yet.
struct SongWordsShown {
    var words: SongWords
    var position: Double?
}

// MARK: - Shared pieces of the looks

/// Where a look is drawn: its size, the time, and the angle of its 15 second
/// loop (every motion turns a whole number of times per loop, so the video
/// runs into its own start).
struct LookSpace {
    let W: CGFloat
    let H: CGFloat
    let t: Double
    var a: Double { 2 * Double.pi * t.truncatingRemainder(dividingBy: 15) / 15 }
}

/// Muro's colours, exactly as Match the Song draws them, with a darkening
/// for looks that put something on top.
@available(macOS 15, *)
private struct Mesh: View {
    let art: SongArt
    let a: Double
    var dim: Double = 0

    var body: some View {
        MeshGradient(
            width: SongPalette.side, height: SongPalette.side, points: SongMotion.points(angle: a),
            colors: art.colours.map(songColor), smoothsColors: true, colorSpace: .perceptual
        )
        .overlay(SongGrain())
        .overlay(Color.black.opacity(dim))
    }
}

@available(macOS 15, *)
private struct TitleBlock: View {
    let art: SongArt
    let size: CGFloat
    var leading = false

    var body: some View {
        VStack(alignment: leading ? .leading : .center, spacing: size * 0.22) {
            Text(art.title).font(.system(size: size, weight: .semibold))
            Text(art.artist).font(.system(size: size * 0.8)).opacity(0.7)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .multilineTextAlignment(leading ? .leading : .center)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: size * 0.35)
    }
}

@available(macOS 15, *)
private struct CoverArt: View {
    let art: SongArt
    let size: CGFloat
    var corner: CGFloat = 0.025
    var shadow = true

    var body: some View {
        Image(nsImage: art.image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * corner, style: .continuous))
            .shadow(color: .black.opacity(shadow ? 0.5 : 0), radius: size * 0.07, y: size * 0.03)
    }
}

/// A ring between two radii, as parts of the radius of the frame.
private struct Ring: Shape {
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.addEllipse(in: CGRect(x: c.x - r * outer, y: c.y - r * outer, width: 2 * r * outer, height: 2 * r * outer))
        p.addEllipse(in: CGRect(x: c.x - r * inner, y: c.y - r * inner, width: 2 * r * inner, height: 2 * r * inner))
        return p
    }
}

/// A black record, the cover on its label. The grooves and the light on
/// them stay still; the label turns, as on a real record.
@available(macOS 15, *)
private struct RecordDisc: View {
    let art: SongArt
    let d: CGFloat
    let spin: Double
    var labelRatio: CGFloat = 0.36

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(
                colors: [Color(white: 0.13), Color(white: 0.05), Color(white: 0.09)],
                center: .center, startRadius: 0, endRadius: d / 2
            ))
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r0 = d * labelRatio / 2 + d * 0.02, r1 = d / 2 - d * 0.012
                let n = max(8, Int(d / 6))
                for i in 0 ..< n {
                    let r = r0 + (r1 - r0) * CGFloat(i) / CGFloat(n - 1)
                    let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                    context.stroke(
                        Path(ellipseIn: rect), with: .color(.white.opacity(i % 4 == 0 ? 0.07 : 0.03)),
                        lineWidth: max(0.4, d * 0.0012)
                    )
                }
            }
            Circle()
                .fill(AngularGradient(gradient: Gradient(stops: [
                    .init(color: .white.opacity(0), location: 0), .init(color: .white.opacity(0.13), location: 0.12),
                    .init(color: .white.opacity(0), location: 0.25), .init(color: .white.opacity(0), location: 0.5),
                    .init(color: .white.opacity(0.10), location: 0.62), .init(color: .white.opacity(0), location: 0.75),
                    .init(color: .white.opacity(0), location: 1),
                ]), center: .center, angle: .degrees(-20)))
                .blendMode(.screen)
            Image(nsImage: art.image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: d * labelRatio, height: d * labelRatio)
                .clipShape(Circle())
                .rotationEffect(.radians(spin))
            Circle().fill(Color(white: 0.08)).frame(width: d * 0.03, height: d * 0.03)
            Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: max(0.5, d * 0.003))
        }
        .frame(width: d, height: d)
    }
}

private struct Tonearm: View {
    let h: CGFloat
    let w: CGFloat

    var body: some View {
        let pivot = CGPoint(x: w - h * 0.13, y: h * 0.17)
        let elbow = CGPoint(x: w - h * 0.19, y: h * 0.60)
        let head = CGPoint(x: h * 0.80, y: h * 0.70)
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: h * 0.15, height: h * 0.15)
                .position(pivot)
            Circle().fill(Color(white: 0.24)).frame(width: h * 0.08, height: h * 0.08).position(pivot)
            Capsule().fill(Color(white: 0.3)).frame(width: h * 0.05, height: h * 0.09)
                .position(x: pivot.x + h * 0.005, y: pivot.y - h * 0.08)
            Path { p in
                p.move(to: pivot)
                p.addLine(to: elbow)
                p.addLine(to: head)
            }
            .stroke(
                LinearGradient(colors: [Color(white: 0.97), Color(white: 0.62)], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: h * 0.02, lineCap: .round, lineJoin: .round)
            )
            .shadow(color: .black.opacity(0.35), radius: h * 0.012, x: h * 0.006, y: h * 0.012)
            RoundedRectangle(cornerRadius: h * 0.008)
                .fill(Color(white: 0.2))
                .frame(width: h * 0.07, height: h * 0.035)
                .rotationEffect(.radians(Double(atan2(head.y - elbow.y, head.x - elbow.x))))
                .position(head)
        }
        .frame(width: w, height: h)
    }
}

/// A light record player, drawn: plinth, platter, the record, the arm.
@available(macOS 15, *)
private struct TurntableDeck: View {
    let art: SongArt
    let h: CGFloat
    let spin: Double
    var shadow = true

    var body: some View {
        let w = h * 1.2
        let centre = CGPoint(x: h * 0.52, y: h * 0.5)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: h * 0.05, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.94, green: 0.93, blue: 0.91), Color(red: 0.78, green: 0.76, blue: 0.73)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .overlay(
                    RoundedRectangle(cornerRadius: h * 0.05, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.9), .black.opacity(0.15)], startPoint: .top, endPoint: .bottom),
                            lineWidth: max(0.5, h * 0.005)
                        )
                )
                .frame(width: w, height: h)
                .shadow(color: .black.opacity(shadow ? 0.55 : 0), radius: h * 0.07, y: h * 0.04)
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                .frame(width: h * 0.88, height: h * 0.88)
                .position(centre)
            RecordDisc(art: art, d: h * 0.84, spin: spin).position(centre)
            Tonearm(h: h, w: w)
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.62)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: h * 0.075, height: h * 0.075)
                .shadow(color: .black.opacity(0.3), radius: h * 0.01, y: h * 0.005)
                .position(x: w - h * 0.10, y: h * 0.88)
        }
        .frame(width: w, height: h)
    }
}

/// The song's words, for the Looks panel only: the line being sung in the
/// middle, its words lighting up one by one, the lines around it soft. What
/// plays on the desktop and the lock screen draws them the same way with
/// Core Animation (`SongLyricsLayer`), which costs far less.
private struct LyricsLines: View {
    let shown: SongWordsShown
    let size: CGFloat
    var leading = false

    var body: some View {
        switch shown.words.kind {
        case .finding: note(L("Finding the words…"))
        case .missing: note(L("No words found for this song"))
        case .instrumental: note("♪")
        case .found: lines(shown.words)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: size * 0.75, weight: .semibold))
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .leading : .center)
    }

    /// For still pictures: partway through the third line.
    static func stillPosition(_ words: SongWords) -> Double {
        guard !words.lines.isEmpty else { return 0 }
        let line = words.lines[min(2, words.lines.count - 1)]
        return line.start + (line.end - line.start) * 0.45
    }

    private func lines(_ words: SongWords) -> some View {
        let all = words.lines
        let p = shown.position ?? Self.stillPosition(words)
        let current = all.lastIndex(where: { $0.start <= p }) ?? -1
        let since = current >= 0 ? p - all[current].start : 0
        let f = min(1, max(0, since / 0.4))
        let eased = f * f * (3 - 2 * f)
        let scroll = current >= 0 ? Double(current) - 1 + eased : -1
        let low = max(0, current - 3)
        let high = min(all.count - 1, max(current, 0) + 4)
        return ZStack(alignment: leading ? .leading : .center) {
            if low <= high {
                ForEach(low ... high, id: \.self) { k in
                    let distance = abs(Double(k) - scroll)
                    let lit = k == current
                    row(all[k], lit: lit, p: p)
                        .opacity(lit ? 1 : 0.32)
                        .blur(radius: lit ? 0 : size * 0.035 * CGFloat(min(distance, 3)))
                        .offset(y: CGFloat(Double(k) - scroll) * size * 1.9)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .leading : .center)
    }

    private func row(_ line: SongLyricLine, lit: Bool, p: Double) -> some View {
        let words = line.shown
        let text: Text
        if lit, !line.words.isEmpty, words != "♪" {
            var a = AttributedString()
            for word in line.words {
                let f = min(1, max(0, (p - word.start) / max(0.08, word.end - word.start)))
                var part = AttributedString(word.text)
                part.foregroundColor = Color(white: 1, opacity: 0.38 + 0.62 * f)
                a += part
            }
            text = Text(a)
        } else {
            text = Text(words).foregroundColor(.white)
        }
        return text
            .font(.system(size: size, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.45)
            .multilineTextAlignment(leading ? .leading : .center)
    }
}

/// The lock screen's clock, drawn only in the previews, to show where it sits.
struct LockClock: View {
    let date: Date
    let H: CGFloat

    var body: some View {
        VStack(spacing: H * 0.002) {
            Text(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.system(size: H * 0.024, weight: .semibold))
                .opacity(0.85)
            Text(date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
                .font(.system(size: H * 0.135, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: H * 0.012)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, H * 0.06)
        .allowsHitTesting(false)
    }
}

private struct SoftEdges: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                .init(color: .black, location: 0.8), .init(color: .clear, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }
}

// MARK: - The 12 looks Wallper has, drawn by us

@available(macOS 15, *)
private struct ArtworkLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.42)
            VStack(spacing: s.H * 0.04) {
                CoverArt(art: art, size: s.H * 0.42)
                TitleBlock(art: art, size: s.H * 0.03)
            }
        }
    }
}

@available(macOS 15, *)
private struct LyricsLook: View {
    let art: SongArt
    let s: LookSpace
    let shown: SongWordsShown?
    let variant: SongLookVariant

    var body: some View {
        // On the lock screen the clock sits at the top, so the words start lower.
        let top = s.H * variant.top
        let h = s.H - top
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.5)
            HStack(spacing: s.W * 0.05) {
                VStack(alignment: .leading, spacing: s.H * 0.03) {
                    CoverArt(art: art, size: h * 0.34)
                    TitleBlock(art: art, size: s.H * 0.026, leading: true)
                        .frame(width: h * 0.34, alignment: .leading)
                }
                Group {
                    if let shown {
                        LyricsLines(shown: shown, size: s.H * 0.042, leading: true).mask(SoftEdges())
                    } else {
                        Color.clear
                    }
                }
                .frame(width: s.W * 0.5, height: h * 0.8)
            }
            .frame(width: s.W, height: h)
            .position(x: s.W / 2, y: top + h / 2)
        }
    }
}

@available(macOS 15, *)
private struct VinylLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.7)
            RadialGradient(
                colors: [art.glow.opacity(0.3), .clear], center: UnitPoint(x: 0.5, y: 0.44),
                startRadius: 0, endRadius: s.H * 0.6
            )
            .blendMode(.screen)
            RecordDisc(art: art, d: s.H * 0.58, spin: s.a * 8)
                .shadow(color: .black.opacity(0.5), radius: s.H * 0.04, y: s.H * 0.02)
                .position(x: s.W / 2, y: s.H * 0.44)
            TitleBlock(art: art, size: s.H * 0.028)
                .position(x: s.W / 2, y: s.H * 0.83)
        }
    }
}

@available(macOS 15, *)
private struct RecordLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.72)
            RecordDisc(art: art, d: s.H * 1.2, spin: s.a * 4, labelRatio: 0.34)
                .shadow(color: .black.opacity(0.55), radius: s.H * 0.05)
                .position(x: s.W * 0.08, y: s.H * 0.5)
            TitleBlock(art: art, size: s.H * 0.05, leading: true)
                .frame(width: s.W * 0.4, alignment: .leading)
                .position(x: s.W * 0.71, y: s.H * 0.5)
        }
    }
}

@available(macOS 15, *)
private struct SleeveLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.5)
            RadialGradient(
                colors: [art.glow.opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.44),
                startRadius: 0, endRadius: s.H * 0.55
            )
            .blendMode(.screen)
            ZStack {
                RecordDisc(art: art, d: s.H * 0.42, spin: 0.35 + 0.08 * sin(s.a))
                    .shadow(color: .black.opacity(0.5), radius: s.H * 0.02)
                    .offset(x: s.H * 0.25 + s.H * 0.008 * CGFloat(sin(s.a)))
                CoverArt(art: art, size: s.H * 0.44, corner: 0.008)
            }
            .offset(x: -s.H * 0.125)
            .position(x: s.W / 2, y: s.H * 0.44)
            TitleBlock(art: art, size: s.H * 0.028)
                .position(x: s.W / 2, y: s.H * 0.82)
        }
    }
}

@available(macOS 15, *)
private struct TurntableLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.45)
            HStack(alignment: .center, spacing: s.H * 0.08) {
                VStack(alignment: .leading, spacing: s.H * 0.03) {
                    CoverArt(art: art, size: s.H * 0.40, corner: 0.008)
                    TitleBlock(art: art, size: s.H * 0.026, leading: true)
                        .frame(width: s.H * 0.40, alignment: .leading)
                }
                .offset(y: s.H * 0.035)
                TurntableDeck(art: art, h: s.H * 0.5, spin: s.a * 8)
            }
        }
    }
}

@available(macOS 15, *)
private struct GlassTurntableLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        let scene = HStack(alignment: .bottom, spacing: s.H * 0.08) {
            CoverArt(art: art, size: s.H * 0.36, corner: 0.008, shadow: false)
            TurntableDeck(art: art, h: s.H * 0.42, spin: s.a * 8, shadow: false)
        }
        ZStack {
            LinearGradient(colors: [Color(white: 0.07), .black], startPoint: .top, endPoint: .bottom)
            Mesh(art: art, a: s.a, dim: 0.8)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            VStack(spacing: s.H * 0.006) {
                scene
                scene
                    .scaleEffect(x: 1, y: -1)
                    .opacity(0.22)
                    .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .center))
            }
            .offset(y: s.H * 0.16)
            TitleBlock(art: art, size: s.H * 0.026)
                .position(x: s.W / 2, y: s.H * 0.11)
        }
    }
}

@available(macOS 15, *)
private struct AmbientLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image(nsImage: art.image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: s.W, height: s.H)
                .scaleEffect(1.3 + 0.05 * CGFloat(sin(s.a)))
                .offset(x: s.W * 0.02 * CGFloat(cos(s.a)), y: s.H * 0.02 * CGFloat(sin(s.a)))
                .blur(radius: s.H * 0.07)
                .overlay(Color.black.opacity(0.3))
                .frame(width: s.W, height: s.H)
                .clipped()
            HStack(spacing: s.H * 0.022) {
                CoverArt(art: art, size: s.H * 0.09, corner: 0.06)
                TitleBlock(art: art, size: s.H * 0.022, leading: true)
            }
            .padding(s.H * 0.06)
        }
        .frame(width: s.W, height: s.H)
    }
}

@available(macOS 15, *)
private struct SplitLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.42)
            HStack(spacing: 0) {
                Image(nsImage: art.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: s.W * 0.5, height: s.H)
                    .clipped()
                    .mask(LinearGradient(
                        stops: [
                            .init(color: .black, location: 0), .init(color: .black, location: 0.8),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading, endPoint: .trailing
                    ))
                TitleBlock(art: art, size: s.H * 0.045)
                    .frame(width: s.W * 0.42)
                    .frame(width: s.W * 0.5)
            }
        }
    }
}

@available(macOS 15, *)
private struct TypeLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.58)
            VStack(spacing: s.H * 0.02) {
                Text(art.title)
                    .font(.system(size: s.H * 0.09, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                Text(art.artist)
                    .font(.system(size: s.H * 0.038))
                    .opacity(0.7)
                    .lineLimit(1)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .frame(width: s.W * 0.8)
        }
    }
}

@available(macOS 15, *)
private struct VerseLook: View {
    let art: SongArt
    let s: LookSpace
    let shown: SongWordsShown?
    let variant: SongLookVariant

    var body: some View {
        let top = s.H * variant.top
        let h = s.H - top
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.6)
            if let shown {
                LyricsLines(shown: shown, size: s.H * 0.05)
                    .frame(width: s.W * 0.86, height: h * 0.78)
                    .mask(SoftEdges())
                    .position(x: s.W / 2, y: top + h * 0.47)
            }
            HStack(spacing: s.H * 0.016) {
                Text(art.title.uppercased()).fontWeight(.semibold)
                Text(art.artist.uppercased()).opacity(0.7)
            }
            .font(.system(size: s.H * 0.017))
            .tracking(s.H * 0.002)
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
            .position(x: s.W / 2, y: s.H * 0.93)
        }
    }
}

// MARK: - The 3 new looks

/// The cover wrapped on a lit sphere, drawn by the processor: each point of
/// the moon looks up where it sits on the cover. The moon turns a little to
/// each side and back, once a loop.
@available(macOS 15, *)
@MainActor
final class MoonRenderer {
    static let shared = MoonRenderer()

    private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private let side = 1024
    private var textures: [String: [UInt32]] = [:]
    private struct Geometry {
        let lon: [Float]
        let lat: [Float]
        let light: [Float]
        let alpha: [Float]
        let rim: [Float]
    }
    private var geometries: [Int: Geometry] = [:]

    private func texture(_ art: SongArt) -> [UInt32] {
        if let hit = textures[art.identity] { return hit }
        let n = side
        var pixels = [UInt32](repeating: 0, count: n * n)
        pixels.withUnsafeMutableBytes { buffer in
            if let context = CGContext(
                data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                context.interpolationQuality = .high
                context.draw(art.cover, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
        }
        if textures.count > 6 { textures.removeAll() }
        textures[art.identity] = pixels
        return pixels
    }

    private func geometry(_ n: Int) -> Geometry {
        if let hit = geometries[n] { return hit }
        var lon = [Float](repeating: 0, count: n * n)
        var lat = lon
        var light = lon
        var alpha = lon
        var rim = lon
        let sun = simd_normalize(SIMD3<Float>(-0.42, -0.48, 0.77))
        for y in 0 ..< n {
            for x in 0 ..< n {
                var nx = (Float(x) + 0.5) / Float(n) * 2 - 1
                var ny = (Float(y) + 0.5) / Float(n) * 2 - 1
                let r = (nx * nx + ny * ny).squareRoot()
                let i = y * n + x
                alpha[i] = max(0, min(1, (1 - r) * Float(n) * 0.5 + 0.5))
                if alpha[i] <= 0 { continue }
                if r > 0.999 {
                    nx *= 0.999 / r
                    ny *= 0.999 / r
                }
                let nz = max(0, 1 - nx * nx - ny * ny).squareRoot()
                lon[i] = atan2(nx, nz)
                lat[i] = asin(ny)
                let lambert = max(0, simd_dot(SIMD3<Float>(nx, ny, nz), sun))
                light[i] = (0.34 + 0.9 * lambert) * (0.72 + 0.28 * nz)
                let edge = 1 - nz
                rim[i] = edge * edge * edge
            }
        }
        let made = Geometry(lon: lon, lat: lat, light: light, alpha: alpha, rim: rim)
        if geometries.count > 4 { geometries.removeAll() }
        geometries[n] = made
        return made
    }

    func render(_ art: SongArt, size n: Int, angle: Double) -> CGImage? {
        let tex = texture(art)
        let g = geometry(n)
        let side = self.side
        let yaw = Float(0.34 * sin(angle))
        let tilt = Float(0.05 * cos(angle))
        let glow = art.glowRGB * 255
        var out = [UInt32](repeating: 0, count: n * n)
        g.rim.withUnsafeBufferPointer { rimAt in
            tex.withUnsafeBufferPointer { texel in
                g.lon.withUnsafeBufferPointer { lonAt in
                    g.lat.withUnsafeBufferPointer { latAt in
                        g.light.withUnsafeBufferPointer { lightAt in
                            g.alpha.withUnsafeBufferPointer { alphaAt in
                                out.withUnsafeMutableBufferPointer { pixel in
                                    let scale = Float(side - 1)
                                    for i in 0 ..< n * n {
                                        let a = alphaAt[i]
                                        if a <= 0 { continue }
                                        var u = (lonAt[i] + yaw) / Float.pi + 0.5
                                        var v = (latAt[i] + tilt) / Float.pi + 0.5
                                        if u < 0 { u = -u } else if u > 1 { u = 2 - u }
                                        if v < 0 { v = -v } else if v > 1 { v = 2 - v }
                                        let p = texel[Int(v * scale) * side + Int(u * scale)]
                                        let k = lightAt[i]
                                        let shine = 0.09 + 0.95 * rimAt[i]
                                        let al = min(255, a * 255)
                                        let r = min(al, (Float(p & 0xFF) * k + glow.x * shine) * a)
                                        let gg = min(al, (Float((p >> 8) & 0xFF) * k + glow.y * shine) * a)
                                        let b = min(al, (Float((p >> 16) & 0xFF) * k + glow.z * shine) * a)
                                        pixel[i] = UInt32(r) | (UInt32(gg) << 8) | (UInt32(b) << 16) | (UInt32(al) << 24)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        let data = out.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

@available(macOS 15, *)
private struct MoonSphere: View {
    let art: SongArt
    let d: CGFloat
    let a: Double
    @Environment(\.displayScale) private var scale

    var body: some View {
        let pixels = max(24, min(900, Int(d * scale)))
        if let moon = MoonRenderer.shared.render(art, size: pixels, angle: a) {
            Image(decorative: moon, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: d, height: d)
        }
    }
}

private struct Stars: View {
    let a: Double

    struct Star {
        let x: CGFloat
        let y: CGFloat
        let r: CGFloat
        let phase: Double
        let speed: Double
    }

    static let all: [Star] = {
        var seed: UInt64 = 0x2545_F491_4F6C_DD1D
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(UInt64(1) << 53)
        }
        return (0 ..< 140).map { _ in
            Star(
                x: CGFloat(next()), y: CGFloat(next()), r: CGFloat(0.35 + 1.25 * pow(next(), 2.2)),
                phase: next() * 6.283, speed: Double(1 + Int(next() * 3))
            )
        }
    }()

    var body: some View {
        Canvas { context, size in
            let unit = size.height / 640
            for star in Self.all {
                let twinkle = 0.55 + 0.45 * sin(a * star.speed + star.phase)
                let r = star.r * unit
                let rect = CGRect(x: star.x * size.width - r, y: star.y * size.height - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.9 * twinkle * Double(min(1, star.r)))))
            }
        }
    }
}

private struct Hill: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX - r.width * 0.05, y: r.minY + r.height * 0.84))
        p.addQuadCurve(
            to: CGPoint(x: r.maxX + r.width * 0.05, y: r.minY + r.height * 0.84),
            control: CGPoint(x: r.midX, y: r.minY + r.height * 0.64)
        )
        p.addLine(to: CGPoint(x: r.maxX + r.width * 0.05, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX - r.width * 0.05, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

private struct HillEdge: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX - r.width * 0.05, y: r.minY + r.height * 0.84))
        p.addQuadCurve(
            to: CGPoint(x: r.maxX + r.width * 0.05, y: r.minY + r.height * 0.84),
            control: CGPoint(x: r.midX, y: r.minY + r.height * 0.64)
        )
        return p
    }
}

@available(macOS 15, *)
private struct MoonLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        let moonY = s.H * 0.6 + s.H * 0.006 * CGFloat(sin(s.a))
        let d = s.H * 0.5
        ZStack {
            Mesh(art: art, a: s.a)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.88), location: 0), .init(color: .black.opacity(0.62), location: 0.5),
                    .init(color: .black.opacity(0.38), location: 0.76),
                ],
                startPoint: .top, endPoint: .bottom
            )
            Stars(a: s.a)
                .frame(width: s.W, height: s.H * 0.72)
                .position(x: s.W / 2, y: s.H * 0.36)
            RadialGradient(
                colors: [art.glow.opacity(0.55), art.glow.opacity(0.14), .clear],
                center: UnitPoint(x: 0.5, y: moonY / s.H), startRadius: d * 0.45, endRadius: d * 1.45
            )
            .blendMode(.screen)
            MoonSphere(art: art, d: d, a: s.a)
                .position(x: s.W / 2, y: moonY)
            Hill().fill(LinearGradient(
                colors: [Color(red: 0.035, green: 0.04, blue: 0.07), .black], startPoint: .top, endPoint: .bottom
            ))
            HillEdge().stroke(art.glow.opacity(0.7), lineWidth: max(0.5, s.H * 0.0025)).blur(radius: s.H * 0.004)
            HillEdge().stroke(art.glow.opacity(0.45), lineWidth: max(0.5, s.H * 0.0012))
            TitleBlock(art: art, size: s.H * 0.026)
                .position(x: s.W / 2, y: s.H * 0.89)
        }
    }
}

/// A CD with the cover printed on it. The print turns; the rainbow light
/// stays with the light and drifts a little, as on a real disc.
@available(macOS 15, *)
private struct CDDisc: View {
    let art: SongArt
    let d: CGFloat
    let spin: Double
    let shimmer: Double

    static let lobes = Gradient(stops: [
        .init(color: .clear, location: 0.00), .init(color: .clear, location: 0.04),
        .init(color: Color(red: 1, green: 0.25, blue: 0.35), location: 0.07), .init(color: .yellow, location: 0.10),
        .init(color: .green, location: 0.13), .init(color: .cyan, location: 0.16), .init(color: .blue, location: 0.19),
        .init(color: .purple, location: 0.22), .init(color: .clear, location: 0.27), .init(color: .clear, location: 0.54),
        .init(color: Color(red: 1, green: 0.25, blue: 0.35), location: 0.57), .init(color: .yellow, location: 0.60),
        .init(color: .green, location: 0.63), .init(color: .cyan, location: 0.66), .init(color: .blue, location: 0.69),
        .init(color: .purple, location: 0.72), .init(color: .clear, location: 0.77), .init(color: .clear, location: 1.0),
    ])

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(
                colors: [Color(white: 0.93), Color(white: 0.72), Color(white: 0.88)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            Image(nsImage: art.image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: d, height: d)
                .rotationEffect(.radians(spin))
                .mask(Ring(inner: 0.345, outer: 0.975).fill(style: FillStyle(eoFill: true)))
            Ring(inner: 0.125, outer: 0.345).fill(Color.white.opacity(0.28), style: FillStyle(eoFill: true))
            Ring(inner: 0.125, outer: 0.345)
                .fill(
                    AngularGradient(gradient: Self.lobes, center: .center, angle: .radians(shimmer * 0.2)),
                    style: FillStyle(eoFill: true)
                )
                .opacity(0.65)
                .blendMode(.screen)
            Circle().stroke(Color.white.opacity(0.45), lineWidth: max(0.5, d * 0.004)).frame(width: d * 0.5, height: d * 0.5)
            Circle().stroke(Color.black.opacity(0.25), lineWidth: max(0.5, d * 0.003)).frame(width: d * 0.69, height: d * 0.69)
            Circle()
                .fill(AngularGradient(gradient: Self.lobes, center: .center, angle: .radians(0.6 + 0.25 * sin(shimmer))))
                .opacity(0.3)
                .blendMode(.screen)
            Ring(inner: 0.975, outer: 1.0)
                .fill(
                    AngularGradient(
                        colors: [Color(white: 0.95), Color(white: 0.6), Color(white: 0.95), Color(white: 0.6), Color(white: 0.95)],
                        center: .center
                    ),
                    style: FillStyle(eoFill: true)
                )
            Ellipse()
                .fill(LinearGradient(
                    colors: [.white.opacity(0), .white.opacity(0.22), .white.opacity(0)],
                    startPoint: .leading, endPoint: .trailing
                ))
                .frame(width: d * 0.9, height: d * 0.18)
                .rotationEffect(.degrees(-35))
                .blendMode(.screen)
        }
        .frame(width: d, height: d)
        .mask(Ring(inner: 0.125, outer: 1.0).fill(style: FillStyle(eoFill: true)))
    }
}

@available(macOS 15, *)
private struct CDLook: View {
    let art: SongArt
    let s: LookSpace
    var body: some View {
        ZStack {
            Mesh(art: art, a: s.a, dim: 0.55)
            RadialGradient(
                colors: [art.glow.opacity(0.25), .clear], center: UnitPoint(x: 0.5, y: 0.44),
                startRadius: 0, endRadius: s.H * 0.6
            )
            .blendMode(.screen)
            CDDisc(art: art, d: s.H * 0.6, spin: s.a * 2, shimmer: s.a)
                .shadow(color: .black.opacity(0.5), radius: s.H * 0.04, y: s.H * 0.02)
                .position(x: s.W / 2, y: s.H * 0.44)
            TitleBlock(art: art, size: s.H * 0.028)
                .position(x: s.W / 2, y: s.H * 0.84)
        }
    }
}

/// Each row of the wall is drawn once, three times over so it can slide
/// without an end, then only moved.
@available(macOS 15, *)
@MainActor
enum WallStrips {
    private static var images: [String: NSImage] = [:]
    static let perRow = 12

    static func strip(_ row: Int, wall: [NSImage], cell: CGFloat, gap: CGFloat) -> NSImage {
        let ids = wall.prefix(perRow * 2).map { String(ObjectIdentifier($0).hashValue) }.joined(separator: ",")
        let key = "\(row)|\(wall.count)|\(ids.hashValue)|\(Int(cell * 10))"
        if let hit = images[key] { return hit }
        let n = wall.count
        let covers = (0 ..< perRow).map { k in n == 0 ? NSImage() : wall[(row * 7 + k * 11) % n] }
        let content = HStack(spacing: gap) {
            ForEach(0 ..< perRow * 3, id: \.self) { i in
                Image(nsImage: covers[i % perRow])
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: cell, height: cell)
                    .clipShape(RoundedRectangle(cornerRadius: cell * 0.03, style: .continuous))
            }
        }
        .padding(.trailing, gap)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        let made = renderer.nsImage ?? NSImage()
        if images.count > 48 { images.removeAll() }
        images[key] = made
        return made
    }

    /// Lets the rows go. A row drawn for a video is about 17 MB, and every
    /// new song draws 8 of them: kept until there were 48, six songs held
    /// close to 1 GB (measured 2026-12-23). A row asked for again is drawn
    /// again.
    static func letGo() { images.removeAll() }
}

/// Rows of covers slide slowly sideways, each row the other way from the one
/// above it. One full row passes every 60 seconds, so it loops without a jump.
@available(macOS 15, *)
private struct CoverWallLook: View {
    let art: SongArt
    let wall: [NSImage]
    let s: LookSpace

    var body: some View {
        let H = s.H
        let cell = H * 0.2, gap = H * 0.022
        let step = cell + gap
        let period = CGFloat(WallStrips.perRow) * step
        let rows = 8
        let wide = s.W * 1.5
        let covers = wall.isEmpty ? [art.image] : wall
        ZStack {
            Color.black
            VStack(spacing: gap) {
                ForEach(0 ..< rows, id: \.self) { r in
                    let phase = CGFloat((s.t / 60 + Double(r) * 0.37).truncatingRemainder(dividingBy: 1))
                    Image(nsImage: WallStrips.strip(r, wall: covers, cell: cell, gap: gap))
                        .resizable()
                        .frame(width: period * 3, height: cell)
                        .offset(x: r % 2 == 0 ? -phase * period : (phase - 1) * period)
                        .frame(width: wide, height: cell, alignment: .leading)
                        .clipped()
                }
            }
            .frame(width: wide, height: CGFloat(rows) * step)
            .rotation3DEffect(.degrees(-14), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .frame(width: s.W, height: s.H)
            .clipped()
            .blur(radius: H * 0.0035)
            Color.black.opacity(0.5)
            RadialGradient(colors: [.clear, .black.opacity(0.78)], center: .center, startRadius: s.H * 0.22, endRadius: s.W * 0.72)
            RadialGradient(
                colors: [art.glow.opacity(0.28), .clear], center: UnitPoint(x: 0.5, y: 0.44),
                startRadius: 0, endRadius: s.H * 0.55
            )
            .blendMode(.screen)
            CoverArt(art: art, size: s.H * 0.46, corner: 0.012)
                .rotation3DEffect(.degrees(4 * sin(s.a)), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                .rotation3DEffect(.degrees(2 * cos(s.a)), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                .position(x: s.W / 2, y: s.H * 0.44)
            TitleBlock(art: art, size: s.H * 0.028)
                .position(x: s.W / 2, y: s.H * 0.82)
        }
    }
}

// MARK: - Any look, at any size

/// A look at one moment, at its frame's size. `shown` draws the words of
/// Lyrics and Verse into it (the Looks panel); nil leaves their place empty,
/// for the video the words are drawn over.
@available(macOS 15, *)
struct SongLookView: View {
    let look: SongLook
    let art: SongArt
    var wall: [NSImage] = []
    let t: Double
    var variant: SongLookVariant = .full
    var shown: SongWordsShown?

    var body: some View {
        GeometryReader { geo in
            let s = LookSpace(W: geo.size.width, H: geo.size.height, t: t)
            content(s)
                .frame(width: s.W, height: s.H)
                .clipped()
        }
    }

    @ViewBuilder
    private func content(_ s: LookSpace) -> some View {
        switch look {
        case .colors: Mesh(art: art, a: s.a)
        case .artwork: ArtworkLook(art: art, s: s)
        case .lyrics: LyricsLook(art: art, s: s, shown: shown, variant: variant)
        case .vinyl: VinylLook(art: art, s: s)
        case .record: RecordLook(art: art, s: s)
        case .sleeve: SleeveLook(art: art, s: s)
        case .turntable: TurntableLook(art: art, s: s)
        case .glassTurntable: GlassTurntableLook(art: art, s: s)
        case .ambient: AmbientLook(art: art, s: s)
        case .split: SplitLook(art: art, s: s)
        case .type: TypeLook(art: art, s: s)
        case .verse: VerseLook(art: art, s: s, shown: shown, variant: variant)
        case .moon: MoonLook(art: art, s: s)
        case .cd: CDLook(art: art, s: s)
        case .coverWall: CoverWallLook(art: art, wall: wall, s: s)
        }
    }
}
