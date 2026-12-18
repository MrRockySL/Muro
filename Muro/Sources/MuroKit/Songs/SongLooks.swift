import CoreGraphics
import Foundation

/// The three places Match the Song can show a song (owner, 2026-12-17): each
/// with a switch of its own and a look of its own, in any mix.
public enum SongPlace: String, CaseIterable, Codable, Sendable, Identifiable {
    case desktop, lockScreen, screenSaver

    public var id: String { rawValue }
}

/// How a song looks (owner, 2026-12-17): the twelve kinds of look Wallper
/// has, drawn by us, and three of our own (Moon, CD and Cover Wall). The
/// approved demo is `diagnostics/song-looks-2026-12-17/`.
///
/// Every look but Lyrics and Verse is a looping video made once per song:
/// every motion in it turns a whole number of times in `loopSeconds`, so it
/// runs into its own start and then costs only video playback. Lyrics and
/// Verse are a looping video too, of everything but the words, and the words
/// are drawn live over it (`SongLyricsLayer`), since they follow the song.
public enum SongLook: String, CaseIterable, Codable, Sendable, Identifiable {
    case colors, artwork, lyrics, vinyl, record, sleeve, turntable, glassTurntable, ambient, split, type, verse
    case moon, cd, coverWall

    public var id: String { rawValue }

    /// The three of our own, which carry a NEW badge in the Looks panel.
    public var isNew: Bool { self == .moon || self == .cd || self == .coverWall }

    /// The song's words are drawn over it, in time with the song.
    public var showsWords: Bool { self == .lyrics || self == .verse }

    /// Every look turns whole times in 15 seconds. The Cover Wall's rows take
    /// a minute to pass, so it loops in one.
    public var loopSeconds: Int { self == .coverWall ? 60 : 15 }

    /// Frames a second of its video. The looks with a record or a disc that
    /// turns get a few more, so the turning stays smooth; the slow ones keep
    /// the 20 of Muro's colours, since frames a second is what playback
    /// costs most.
    public var framesPerSecond: Int {
        switch self {
        case .vinyl, .turntable, .glassTurntable: return 24
        default: return SongMotion.framesPerSecond
        }
    }

    public var frameCount: Int { loopSeconds * framesPerSecond }

    /// Which of its pictures a place gets. On the lock screen macOS puts its
    /// clock at the top, so the looks with words start lower there; every
    /// other look is the same picture in all three places, one video.
    public func variant(for place: SongPlace) -> SongLookVariant {
        showsWords && place == .lockScreen ? .belowClock : .full
    }
}

/// The two ways a look can be laid out.
public enum SongLookVariant: String, Codable, Sendable {
    /// The whole screen.
    case full
    /// Its words below the lock screen's clock, which takes the top 30%.
    case belowClock

    /// How far down the screen the look's words start.
    public var top: CGFloat { self == .belowClock ? 0.3 : 0 }
}

/// The size a song's look video is made at: the main screen's shape, so a
/// look's layout fills it without being cut, at its pixel width up to 2560.
public struct SongLookSize: Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// From a screen's size in pixels. Kept between 4:3 and 21:9, and even
    /// in both directions, as the video encoder wants.
    public static func fitting(pixelWidth: CGFloat, pixelHeight: CGFloat) -> SongLookSize {
        guard pixelWidth > 0, pixelHeight > 0 else { return SongLookSize(width: 1920, height: 1080) }
        let aspect = min(21.0 / 9.0, max(4.0 / 3.0, Double(pixelWidth / pixelHeight)))
        let width = Int(min(2560, max(1920, pixelWidth)))
        let even = { (value: Double) in Int((value / 2).rounded()) * 2 }
        return SongLookSize(width: even(Double(width)), height: even(Double(width) / aspect))
    }

    public var aspect: Double { Double(width) / Double(height) }

    /// The size a screen's looks are made at: its shape, at its pixels.
    public static func fitting(_ screen: CGSize, scale: CGFloat) -> SongLookSize {
        fitting(pixelWidth: screen.width * scale, pixelHeight: screen.height * scale)
    }

    /// Whether a video of this size fills a screen of `other`'s shape
    /// without losing more of its edges than a pixel or two: within 1%.
    public func sameShape(as other: SongLookSize) -> Bool {
        abs(aspect - other.aspect) / other.aspect < 0.01
    }

    /// The sizes looks are made at for screens of these sizes: the first
    /// screen's (the main one), then one for each other shape. A screen of
    /// a shape already there shares its video, whatever its pixels.
    public static func shapes(of screens: [SongLookSize]) -> [SongLookSize] {
        var made: [SongLookSize] = []
        for size in screens where !made.contains(where: { $0.sameShape(as: size) }) {
            made.append(size)
        }
        return made
    }
}
