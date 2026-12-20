import Foundation

/// How fast this Mac makes a song's video, learned from the videos it has
/// made: the seconds one frame takes for each million pixels of it. A full
/// loop is made with the video encoder's quality first; the quick video
/// shown while it is made, with the encoder's speed first. The encoder is
/// what limits both: on the owner's M2 (measured 2026-12-20) a 1920 by 1080
/// frame took 5.3 ms in a full loop and 3.6 ms in a quick video, however
/// many frames were drawn at once.
public struct SongMakingSpeed: Codable, Equatable, Sendable {
    public var full: Double
    public var quick: Double

    public init(full: Double, quick: Double) {
        self.full = full
        self.quick = quick
    }

    /// Until this Mac has made one: a little slower than the owner's M2, so
    /// the first quick video errs long rather than short.
    public static let assumed = SongMakingSpeed(full: 0.0035, quick: 0.0025)

    /// A video just made: `seconds` for `frames` frames of `pixels` pixels.
    /// Half of what it measured goes into the estimate, so one slow moment
    /// (the Mac busy with something else) moves it without taking it over.
    public mutating func learn(seconds: Double, frames: Int, pixels: Int, quick: Bool) {
        guard seconds.isFinite, seconds > 0, frames > 0, pixels > 0 else { return }
        let measured = seconds / Double(frames) / (Double(pixels) / 1_000_000)
        // Ten times off what is assumed is something else than speed: the
        // Mac sleeping in the middle, say.
        let assumed = quick ? Self.assumed.quick : Self.assumed.full
        let kept = min(max(measured, assumed / 10), assumed * 10)
        if quick {
            self.quick = (self.quick + kept) / 2
        } else {
            full = (full + kept) / 2
        }
    }
}

/// The quick video a look is first shown with while its full loop is made:
/// the loop's own frames a second, from the moment the screens are at, for
/// as long as making the full loop takes, so it never runs out before the
/// loop takes over from it at the same moment.
///
/// Its frames sit at the loop's own times, the ones before its first left
/// empty, so the engine joins it to the video on screen, and the full loop
/// to it, by time alone (`LoopRange.joinTime`). It may run past the loop's
/// end, into the loop's start again.
public struct SongQuickWindow: Equatable, Sendable {
    /// The loop's frame it starts at.
    public let firstFrame: Int
    /// How many frames it has.
    public let frames: Int

    public init(firstFrame: Int, frames: Int) {
        self.firstFrame = firstFrame
        self.frames = frames
    }
}

public enum SongMaking {
    /// How long the full loop blends in over its quick video. They show the
    /// same picture at the same moment, so this only hides the change from
    /// one file to the other.
    public static let takeoverSeconds = 0.3

    // What a quick video has to last through, in seconds.
    /// A screen a little behind the one asked, which starts within it too.
    static let lead = 0.25
    /// Starting a video's making.
    static let setup = 0.15
    /// The engine opening the full loop, before it blends in.
    static let opening = 0.3
    /// A margin, and a share of the full loop's making, for a Mac busier
    /// than when its speed was learned.
    static let margin = 0.5
    static let marginShare = 0.3
    /// Never shorter: below this the quick video saves next to nothing.
    static let shortest = 2.0

    /// The quick video for a loop of `loopSeconds` at `fps`, frames of
    /// `pixels` pixels, on screens `seconds` into the song's loop now (nil
    /// when no song is on screen, which starts at the loop's start). Nil
    /// when it would be nearly as long as the loop itself: a Mac that slow
    /// makes the full loop straight away.
    public static func quickWindow(
        at seconds: Double?, loopSeconds: Int, fps: Int, pixels: Int, speed: SongMakingSpeed
    ) -> SongQuickWindow? {
        guard loopSeconds > 0, fps > 0, pixels > 0 else { return nil }
        let megapixels = Double(pixels) / 1_000_000
        let making = setup + Double(loopSeconds * fps) * speed.full * megapixels
        let wait = lead + setup + making + opening + takeoverSeconds + margin + marginShare * making
        // A second of quick video takes this long to make, and the quick
        // video has to cover its own making as well.
        let perSecond = Double(fps) * speed.quick * megapixels
        guard perSecond < 0.5 else { return nil }
        let length = max(shortest, wait / (1 - perSecond))
        let loop = Double(loopSeconds)
        guard length < loop * 0.9 else { return nil }
        var start = 0.0
        if let seconds, seconds.isFinite, seconds > 0 {
            start = max(0, seconds.truncatingRemainder(dividingBy: loop) - lead)
        }
        return SongQuickWindow(
            firstFrame: Int((start * Double(fps)).rounded(.down)),
            frames: Int((length * Double(fps)).rounded(.up))
        )
    }
}
