import CoreGraphics
import CoreImage
import CoreText
import Foundation
import QuartzCore

// Match the Song's words (6.4): what a song's words are, where they go, how
// far into the song it is, and the layer that draws them.
//
// ONE FILE IN TWO PLACES. It is compiled into MuroKit, for the desktop, and
// into the lock screen's wallpaper extension, which cannot link MuroKit
// (`MuroWallpaperExtension.xcodeproj` lists it by path). So it uses nothing
// but Apple's frameworks, and the extension reads what Muro writes for it
// (`SongLyricsShare`) with these same types.

/// One word of a song and when it is sung, in seconds from the start.
public struct SongLyricWord: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// One line of a song, with its words.
public struct SongLyricLine: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public var words: [SongLyricWord]

    public init(text: String, start: Double, end: Double, words: [SongLyricWord]) {
        self.text = text
        self.start = start
        self.end = end
        self.words = words
    }

    /// What is drawn: the words as they are sung, or the line's text, or a
    /// note for a line with no words.
    public var shown: String {
        let joined = words.isEmpty ? text : words.map(\.text).joined()
        let trimmed = joined.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "♪" : trimmed
    }
}

/// A song's words, or why there are none.
public struct SongWords: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Being looked up.
        case finding
        case found
        /// None anywhere for this song.
        case missing
        /// A song with no words at all.
        case instrumental
    }

    public var kind: Kind
    public var lines: [SongLyricLine]
    /// Each word has its own time; otherwise each line's time is shared out
    /// among its words.
    public var wordTimed: Bool
    public var duration: Double

    public init(kind: Kind, lines: [SongLyricLine] = [], wordTimed: Bool = false, duration: Double = 0) {
        self.kind = kind
        self.lines = lines
        self.wordTimed = wordTimed
        self.duration = duration
    }

    public static let finding = SongWords(kind: .finding)
    public static let missing = SongWords(kind: .missing)
    public static let instrumental = SongWords(kind: .instrumental)

    /// The line being sung at `position`, or -1 before the first.
    public func lineIndex(at position: Double) -> Int {
        lines.lastIndex { $0.start <= position } ?? -1
    }
}

/// How far into the song it is: where it was at `at`, and whether it plays.
/// Between two readings from the music app it runs on the clock.
public struct SongClock: Codable, Equatable, Sendable {
    public var position: Double
    public var at: Date
    public var playing: Bool
    /// How fast it plays, when that is not its own speed: a video in a
    /// browser can play faster or slower. Nil is its own speed.
    public var rate: Double?

    public init(position: Double, at: Date, playing: Bool, rate: Double? = nil) {
        self.position = position
        self.at = at
        self.playing = playing
        self.rate = rate.flatMap { $0 > 0 && $0 != 1 ? $0 : nil }
    }

    public func position(at date: Date) -> Double {
        playing ? position + max(0, date.timeIntervalSince(at)) * (rate ?? 1) : position
    }
}

/// Where a look's words go, in parts of its video's width and height from
/// the top left, so the same layout fits the video on any screen it is
/// stretched to fill.
public struct SongLyricsLayout: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// The words' size, in parts of the video's height.
    public var size: Double
    /// Lined up on the left (Lyrics) or in the middle (Verse).
    public var leading: Bool
    /// The video's width over its height.
    public var aspect: Double

    public init(x: Double, y: Double, width: Double, height: Double, size: Double, leading: Bool, aspect: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.size = size
        self.leading = leading
        self.aspect = aspect
    }

    /// The box and the words' size on a surface the video fills, as a video
    /// layer fills it: scaled to cover it and cut evenly at the edges. The box
    /// is measured from the surface's top left.
    public func place(in surface: CGSize) -> (box: CGRect, size: CGFloat) {
        guard surface.width > 0, surface.height > 0, aspect > 0 else { return (.zero, 0) }
        let a = CGFloat(aspect)
        let scale = max(surface.width / a, surface.height)
        let originX = (surface.width - a * scale) / 2
        let originY = (surface.height - scale) / 2
        let box = CGRect(
            x: originX + CGFloat(x) * a * scale,
            y: originY + CGFloat(y) * scale,
            width: CGFloat(width) * a * scale,
            height: CGFloat(height) * scale
        )
        return (box, CGFloat(size) * scale)
    }
}

/// What Muro tells the lock screen's extension, in `fileName` in the
/// extension's own folder, followed by the Darwin notification
/// `notification`: the song playing and how far into it, and for each video
/// of a look with words that Muro staged for the lock screen or the screen
/// saver, the words and where they go. A surface shows the words when its
/// video is one of these, for the song playing now.
public struct SongLyricsShare: Codable, Equatable, Sendable {
    public static let fileName = "muro-song.json"
    public static let notification = "com.mrrockysl.muro.wallpaper.song-changed"

    /// A staged file, as `FileIdentity` in the extension knows it.
    public struct Video: Codable, Equatable, Sendable {
        public var inode: Int
        public var size: Int

        public init(inode: Int, size: Int) {
            self.inode = inode
            self.size = size
        }
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var track: String
        public var video: Video
        public var layout: SongLyricsLayout
        public var words: SongWords

        public init(track: String, video: Video, layout: SongLyricsLayout, words: SongWords) {
            self.track = track
            self.video = video
            self.layout = layout
            self.words = words
        }
    }

    /// The song playing, by `SongTrack.cacheIdentity`.
    public var track: String?
    public var clock: SongClock?
    public var entries: [Entry]
    /// The two notes the words can show, in Muro's language.
    public var finding: String
    public var missing: String

    public init(track: String?, clock: SongClock?, entries: [Entry], finding: String, missing: String) {
        self.track = track
        self.clock = clock
        self.entries = entries
        self.finding = finding
        self.missing = missing
    }

    /// The words for a surface showing `video`, if it shows the song playing.
    public func entry(for video: Video?) -> Entry? {
        guard let video, let track else { return nil }
        return entries.first { $0.video == video && $0.track == track }
    }
}

/// Draws a song's words over its video: the line being sung in the middle of
/// its box, its words lighting up one by one, the lines around it faint and
/// soft, as the approved demo drew them.
///
/// Built to cost almost nothing. Nothing is drawn per frame: each line is
/// drawn once, as a picture, and Core Animation, which runs outside this
/// process, does all the moving. Once a line starts, every word's fade is
/// handed over at once with the time it begins, and the next wake-up is the
/// start of the next line. A paused song is drawn once and left.
///
/// Every call must come on `queue`, which its own timer uses too. Each change
/// is committed and flushed at once, since the extension has no run loop to
/// do it.
public final class SongLyricsLayer {
    /// Add this to the surface's layer, above its video. It fills the
    /// surface.
    public let layer = CALayer()

    private let box = CALayer()
    private let edges = CAGradientLayer()
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?

    private var surface = CGSize.zero
    private var scale: CGFloat = 2
    private var words: SongWords?
    private var layout: SongLyricsLayout?
    private var notes = (finding: "", missing: "")
    private var clock: SongClock?
    private var active = false

    private var rows: [Int: Row] = [:]
    private var current = Int.min
    private var note: CALayer?
    private var metrics: Metrics?

    /// The demo's numbers.
    fileprivate enum Look {
        static let spacing: CGFloat = 1.9
        static let litFrom: Float = 0.38
        static let faint: Float = 0.32
        static let blurStep: CGFloat = 0.035
        static let move: CFTimeInterval = 0.4
        static let noteSize: CGFloat = 0.75
        static let noteOpacity: Float = 0.45
        static let smallest: CGFloat = 0.45
        static let window = (before: 3, after: 4)
    }

    fileprivate struct Metrics: Equatable {
        /// In the layer's own coordinates, origin at the bottom left.
        let box: CGRect
        let size: CGFloat
        let leading: Bool
        var spacing: CGFloat { size * Look.spacing }
        var pad: CGFloat { ceil(size * Look.blurStep * 3 * 2) + 2 }
    }

    public init(queue: DispatchQueue) {
        self.queue = queue
        layer.masksToBounds = true
        layer.actions = Self.noActions
        box.actions = Self.noActions
        edges.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        edges.locations = [0, 0.2, 0.8, 1]
        edges.startPoint = CGPoint(x: 0.5, y: 0)
        edges.endPoint = CGPoint(x: 0.5, y: 1)
        edges.actions = Self.noActions
        box.mask = edges
        layer.addSublayer(box)
        layer.isHidden = true
    }

    deinit { timer?.cancel() }

    // MARK: - What it is told

    /// The surface's size in points, and its pixels to a point.
    public func setSurface(_ size: CGSize, scale: CGFloat) {
        guard size != surface || scale != self.scale else { return }
        surface = size
        self.scale = max(1, scale)
        commit { layer.frame = CGRect(origin: .zero, size: size) }
        rebuild(fadeIn: false)
    }

    /// A song's words, or a note, and where they go. A different song's
    /// words fade in.
    public func show(_ words: SongWords, layout: SongLyricsLayout, finding: String, missing: String) {
        guard words != self.words || layout != self.layout || finding != notes.finding || missing != notes.missing
        else { return }
        let fades = self.words != nil
        self.words = words
        self.layout = layout
        notes = (finding, missing)
        rebuild(fadeIn: fades)
    }

    /// How far into the song it is. Small differences from where the clock
    /// already has it change nothing; a seek, a pause or a play redraws.
    public func setClock(_ clock: SongClock) {
        defer { self.clock = clock }
        guard let old = self.clock else {
            self.clock = clock
            refresh(animated: false)
            return
        }
        let now = Date()
        let drift = abs(old.position(at: now) - clock.position(at: now))
        guard old.playing != clock.playing || old.rate != clock.rate || drift > 0.35 else { return }
        self.clock = clock
        refresh(animated: false)
    }

    /// Shown and moving, or hidden and still: a surface nobody can see costs
    /// nothing.
    public func setActive(_ active: Bool) {
        guard active != self.active else { return }
        self.active = active
        if active {
            rebuild(fadeIn: false)
        } else {
            timer?.cancel()
            timer = nil
            commit { layer.isHidden = true }
        }
    }

    /// Comes in over `seconds`, slowly at first, the way a song's cover does.
    /// By name: this layer fades by itself for nothing (`noActions`).
    public func fadeIn(over seconds: TimeInterval) {
        fade(from: 0, to: 1, over: seconds)
    }

    /// Leaves over `seconds`, from as much of it as shows by now, and is then
    /// taken off the surface for good.
    public func fadeOut(over seconds: TimeInterval) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { [self] in remove() }
        fade(from: layer.presentation()?.opacity ?? layer.opacity, to: 0, over: seconds)
        CATransaction.commit()
    }

    private func fade(from start: Float, to end: Float, over seconds: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = start
        fade.toValue = end
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        commit {
            layer.opacity = end
            layer.add(fade, forKey: "fade")
        }
    }

    /// Taken off the surface for good.
    public func remove() {
        timer?.cancel()
        timer = nil
        commit { layer.removeFromSuperlayer() }
    }

    // MARK: - Drawing

    private func rebuild(fadeIn: Bool) {
        commit {
            for row in rows.values { row.layer.removeFromSuperlayer() }
            note?.removeFromSuperlayer()
        }
        rows = [:]
        note = nil
        current = Int.min
        metrics = nil
        refresh(animated: false)
        guard fadeIn, !layer.isHidden else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.6
        commit { box.add(fade, forKey: "song") }
    }

    private func refresh(animated: Bool) {
        timer?.cancel()
        timer = nil
        guard active, let words, let layout, surface.width > 0, surface.height > 0 else {
            commit { layer.isHidden = true }
            return
        }
        // Before the music app has said how far into the song it is, the
        // first lines wait below the middle, as at the start of the song.
        let clock = clock ?? SongClock(position: 0, at: Date(), playing: false)
        let placed = layout.place(in: surface)
        let next = Metrics(
            box: CGRect(
                x: placed.box.minX, y: surface.height - placed.box.maxY,
                width: placed.box.width, height: placed.box.height
            ),
            size: placed.size,
            leading: layout.leading
        )
        if next != metrics {
            commit {
                for row in rows.values { row.layer.removeFromSuperlayer() }
                note?.removeFromSuperlayer()
            }
            rows = [:]
            note = nil
            current = Int.min
            metrics = next
        }
        commit {
            layer.isHidden = false
            box.frame = next.box
            // As wide as the box and its blur's margin on both sides: a
            // line shrunk to fill the box would otherwise lose the soft edge
            // of its blur at the box's side.
            edges.frame = box.bounds.insetBy(dx: -next.pad, dy: 0)
        }

        switch words.kind {
        case .finding: showNote(notes.finding, metrics: next)
        case .missing: showNote(notes.missing, metrics: next)
        case .instrumental: showNote("♪", metrics: next)
        case .found:
            guard !words.lines.isEmpty else {
                showNote(notes.missing, metrics: next)
                return
            }
            let position = clock.position(at: Date())
            let line = words.lineIndex(at: position)
            place(line, of: words, at: position, playing: clock.playing,
                  animated: animated && line == current + 1, metrics: next)
            current = line
            guard clock.playing, let following = words.lines.first(where: { $0.start > position }) else { return }
            wake(after: (following.start - position) / (clock.rate ?? 1))
        }
    }

    private func wake(after seconds: Double) {
        let made = DispatchSource.makeTimerSource(queue: queue)
        made.schedule(deadline: .now() + max(0.02, seconds), leeway: .milliseconds(10))
        made.setEventHandler { [weak self] in self?.refresh(animated: true) }
        timer = made
        made.resume()
    }

    private func showNote(_ text: String, metrics: Metrics) {
        let drawn = Self.draw(text, size: metrics.size * Look.noteSize, scale: scale, pad: 2)
        commit {
            for row in rows.values { row.layer.removeFromSuperlayer() }
            note?.removeFromSuperlayer()
            rows = [:]
            current = Int.min
            guard let drawn else { return }
            let made = CALayer()
            made.actions = Self.noActions
            made.contents = drawn.image
            made.contentsScale = scale
            made.opacity = Look.noteOpacity
            let width = min(drawn.size.width, metrics.box.width)
            made.frame = CGRect(
                x: metrics.leading ? 0 : (metrics.box.width - width) / 2,
                y: (metrics.box.height - drawn.size.height) / 2,
                width: width, height: drawn.size.height
            )
            made.contentsGravity = metrics.leading ? .left : .center
            box.addSublayer(made)
            note = made
        }
    }

    /// Lays the lines out around `line`, the one being sung (-1 before the
    /// first: the first lines wait below the middle). With `animated` they
    /// move up one line, as the demo's do when a line starts.
    private func place(
        _ line: Int, of words: SongWords, at position: Double, playing: Bool,
        animated: Bool, metrics: Metrics
    ) {
        let count = words.lines.count
        let scroll = CGFloat(max(line, -1))
        let low = max(0, line - Look.window.before)
        let high = min(count - 1, max(line, 0) + Look.window.after)
        let wanted = low <= high ? Set(low ... high) : []
        let middle = metrics.box.height / 2

        func centre(_ k: Int, scroll: CGFloat) -> CGFloat {
            middle - (CGFloat(k) - scroll) * metrics.spacing
        }

        // New rows first, where they would have been a line ago, so they move
        // in with the rest.
        commit {
            note?.removeFromSuperlayer()
            note = nil
            for k in wanted where rows[k] == nil {
                let row = Row(line: words.lines[k], metrics: metrics, scale: scale)
                row.layer.position = CGPoint(
                    x: metrics.box.width / 2,
                    y: centre(k, scroll: animated ? scroll - 1 : scroll)
                )
                row.layer.opacity = animated ? 0 : Look.faint
                box.addSublayer(row.layer)
                rows[k] = row
            }
        }

        let duration = animated ? Look.move : 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setDisableActions(!animated)
        for (k, row) in rows where !wanted.contains(k) {
            row.layer.removeFromSuperlayer()
            rows[k] = nil
        }
        for k in wanted {
            guard let row = rows[k] else { continue }
            let lit = k == line
            row.layer.position = CGPoint(x: metrics.box.width / 2, y: centre(k, scroll: scroll))
            row.layer.opacity = lit ? 1 : Look.faint
            if lit {
                row.light(at: position, playing: playing)
            } else {
                let distance = min(3, max(1, Int(abs(CGFloat(k) - scroll).rounded())))
                row.dim(level: distance, metrics: metrics)
            }
        }
        CATransaction.commit()
        CATransaction.flush()
    }

    // MARK: - A line

    /// One line: a soft picture of it while it is not being sung, and its
    /// words, each a piece of one sharp picture of it, while it is.
    private final class Row {
        let layer = CALayer()
        private let soft = CALayer()
        private let sharp = CALayer()
        private let line: SongLyricLine
        private let scale: CGFloat
        private let text: String
        private var softLevel = 0
        private var softImages: [Int: CGImage] = [:]
        private var drawn: Drawn?
        private var words: [(layer: CALayer, word: SongLyricWord)] = []
        private let fit: CGFloat
        private let metrics: Metrics

        init(line: SongLyricLine, metrics: Metrics, scale: CGFloat) {
            self.line = line
            self.metrics = metrics
            self.scale = scale
            text = line.shown
            // Shrunk to fit its box, down to the demo's smallest.
            let natural = SongLyricsLayer.width(of: text, size: metrics.size)
            fit = natural > metrics.box.width
                ? max(Look.smallest, metrics.box.width / natural) : 1
            layer.actions = SongLyricsLayer.moves
            layer.bounds = CGRect(x: 0, y: 0, width: metrics.box.width, height: metrics.spacing)
            for part in [soft, sharp] {
                part.actions = SongLyricsLayer.fadeOnly
                layer.addSublayer(part)
            }
            sharp.opacity = 0
        }

        /// Placed in the row: at its left, or in its middle.
        private func frame(width: CGFloat, height: CGFloat) -> CGRect {
            let x = metrics.leading ? -metrics.pad * fit : (metrics.box.width - width) / 2
            return CGRect(x: x, y: (metrics.spacing - height) / 2, width: width, height: height)
        }

        func dim(level: Int, metrics: Metrics) {
            sharp.opacity = 0
            soft.opacity = 1
            guard level != softLevel else { return }
            softLevel = level
            let image: CGImage?
            if let made = softImages[level] {
                image = made
            } else {
                // Drawn at one pixel to a point: it is blurred anyway.
                let plain = SongLyricsLayer.draw(text, size: metrics.size * fit, scale: 1, pad: metrics.pad * fit)
                image = plain.flatMap {
                    SongLyricsLayer.blur($0.image, radius: metrics.size * fit * Look.blurStep * CGFloat(level))
                }
                softImages[level] = image
            }
            guard let image else { return }
            soft.contents = image
            soft.contentsScale = 1
            soft.frame = frame(width: CGFloat(image.width), height: CGFloat(image.height))
        }

        /// Lit: every word from its faint start to full, each over the time
        /// it is sung, handed to Core Animation all at once.
        func light(at position: Double, playing: Bool) {
            softLevel = 0
            if drawn == nil { build() }
            soft.opacity = 0
            sharp.opacity = 1
            let now = CACurrentMediaTime()
            for (wordLayer, word) in words {
                wordLayer.removeAnimation(forKey: "lit")
                let length = max(0.08, word.end - word.start)
                if position >= word.end {
                    wordLayer.opacity = 1
                    continue
                }
                let done = max(0, min(1, (position - word.start) / length))
                let from = Look.litFrom + (1 - Look.litFrom) * Float(done)
                wordLayer.opacity = from
                guard playing else { continue }
                let fill = CABasicAnimation(keyPath: "opacity")
                fill.fromValue = from
                fill.toValue = Float(1)
                fill.duration = position >= word.start ? word.end - position : length
                fill.beginTime = now + max(0, word.start - position)
                fill.fillMode = .both
                fill.isRemovedOnCompletion = false
                wordLayer.add(fill, forKey: "lit")
                wordLayer.opacity = 1
            }
        }

        private func build() {
            guard let made = SongLyricsLayer.draw(text, size: metrics.size * fit, scale: scale, pad: metrics.pad * fit)
            else { return }
            drawn = made
            sharp.frame = frame(width: made.size.width, height: made.size.height)
            // The words' places in the line, from the line as Core Text set
            // it, so each piece is exactly where the word is.
            let pieces: [(String, SongLyricWord)]
            let sungWords = line.words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            if line.words.isEmpty || sungWords.isEmpty {
                pieces = [(text, SongLyricWord(text: text, start: line.start, end: line.start + 0.4))]
            } else {
                pieces = line.words.map { ($0.text, $0) }
            }
            let joined = pieces.map(\.0).joined()
            let leadingSpaces = joined.prefix { $0 == " " }.utf16.count
            var at = 0
            for (index, piece) in pieces.enumerated() {
                let length = piece.0.utf16.count
                let start = max(0, at - leadingSpaces)
                let end = index == pieces.count - 1 ? Int.max : max(0, at + length - leadingSpaces)
                at += length
                let x0 = made.offset(start)
                let x1 = made.offset(end)
                guard x1 > x0 else { continue }
                let pixels = CGRect(
                    x: (made.pad + x0) * scale, y: 0,
                    width: (x1 - x0) * scale, height: CGFloat(made.image.height)
                ).integral
                let left = index == 0 ? 0 : pixels.minX
                let right = index == pieces.count - 1 ? CGFloat(made.image.width) : pixels.maxX
                let cut = CGRect(x: left, y: 0, width: max(1, right - left), height: CGFloat(made.image.height))
                guard let piecePicture = made.image.cropping(to: cut) else { continue }
                let wordLayer = CALayer()
                wordLayer.actions = SongLyricsLayer.noActions
                wordLayer.contents = piecePicture
                wordLayer.contentsScale = scale
                wordLayer.frame = CGRect(
                    x: cut.minX / scale, y: 0, width: cut.width / scale, height: made.size.height
                )
                wordLayer.opacity = Look.litFrom
                sharp.addSublayer(wordLayer)
                words.append((wordLayer, piece.1))
            }
        }
    }

    // MARK: - Pictures of words

    /// A line drawn once: its picture, its size in points, and where each of
    /// its characters starts.
    fileprivate struct Drawn {
        let image: CGImage
        let size: CGSize
        let pad: CGFloat
        let line: CTLine
        let length: Int

        func offset(_ index: Int) -> CGFloat {
            CTLineGetOffsetForStringIndex(line, min(index, length), nil)
        }
    }

    private static func font(_ size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.emphasizedSystem, max(1, size), nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, max(1, size), nil)
    }

    private static func line(_ text: String, size: CGFloat) -> CTLine {
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): white,
        ])
        return CTLineCreateWithAttributedString(attributed)
    }

    fileprivate static func width(of text: String, size: CGFloat) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, size: size), nil, nil, nil))
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    fileprivate static func draw(_ text: String, size: CGFloat, scale: CGFloat, pad: CGFloat) -> Drawn? {
        let set = line(text, size: size)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(set, &ascent, &descent, &leading))
        let size = CGSize(width: ceil(width + pad * 2), height: ceil(ascent + descent + pad * 2))
        let pixelsWide = Int(ceil(size.width * scale)), pixelsHigh = Int(ceil(size.height * scale))
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide < 16_384,
              let context = CGContext(
                  data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setShouldSmoothFonts(false)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: pad, y: pad + descent)
        CTLineDraw(set, context)
        guard let image = context.makeImage() else { return nil }
        return Drawn(
            image: image, size: CGSize(width: CGFloat(pixelsWide) / scale, height: CGFloat(pixelsHigh) / scale),
            pad: pad, line: set, length: text.utf16.count
        )
    }

    /// White words on clear: there are no colours to match, and matching
    /// them built a colour table for every picture, most of a blur's time.
    private static let images = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: NSNull(),
        .outputColorSpace: NSNull(),
    ])

    fileprivate static func blur(_ image: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard radius > 0.1,
              let filter = CIFilter(name: "CIGaussianBlur", parameters: [
                  kCIInputImageKey: input, kCIInputRadiusKey: radius,
              ]),
              let output = filter.outputImage
        else { return image }
        return images.createCGImage(
            output.cropped(to: input.extent), from: input.extent, format: .BGRA8, colorSpace: space
        ) ?? image
    }

    // MARK: - Core Animation

    // Never changed after they are made: each layer only reads them.
    nonisolated(unsafe) private static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "opacity": NSNull(),
        "contents": NSNull(), "hidden": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(),
        "onOrderOut": NSNull(), "transform": NSNull(),
    ]

    /// A row moves and fades with the lines; nothing else of it animates.
    nonisolated(unsafe) private static let moves: [String: CAAction] = [
        "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(), "sublayers": NSNull(),
        "onOrderIn": NSNull(), "onOrderOut": NSNull(), "hidden": NSNull(),
    ]

    /// Its opacity and picture change with the move of the lines.
    nonisolated(unsafe) private static let fadeOnly: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "sublayers": NSNull(),
        "onOrderIn": NSNull(), "onOrderOut": NSNull(),
    ]

    private func commit(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
        CATransaction.flush()
    }
}
