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
    /// Half of what it measured goes into the estimate, and never more than
    /// twice what was thought before: one slow moment (the Mac busy with
    /// something else, or asleep in the middle) moves it a little, and a Mac
    /// that really is that slow gets there in a few songs.
    public mutating func learn(seconds: Double, frames: Int, pixels: Int, quick: Bool) {
        guard seconds.isFinite, seconds > 0, frames > 0, pixels > 0 else { return }
        let measured = seconds / Double(frames) / (Double(pixels) / 1_000_000)
        let assumed = quick ? Self.assumed.quick : Self.assumed.full
        let thought = quick ? self.quick : full
        let kept = max(min(measured, thought * 2, assumed * 10), assumed / 10)
        if quick {
            self.quick = (self.quick + kept) / 2
        } else {
            full = (full + kept) / 2
        }
    }
}

/// The quick video a look is first shown with while its full loop is made:
/// the loop's own frames a second, from the frame the song's picture on the
/// screens shows (`SongPicture`), for as long as making the full loop takes,
/// so it does not run out before the loop takes over from it at the same
/// moment. Should it run out, it holds its last frame until then.
///
/// Its frames sit at the loop's own times, the ones before its first left
/// empty, so the engine joins the full loop to it by time alone
/// (`LoopRange.joinTime`). It may run past the loop's end, into the loop's
/// start again.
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
    /// The most of the full loop's making its own may take. Past this the
    /// song's picture may as well wait for the loop.
    static let worthIt = 0.7

    /// The frame of a loop of `loopSeconds` at `fps` that is on screen at
    /// `time`, or its first when nothing is: a new song's picture shows the
    /// moment the song before it was at. A time that is a frame's own is that
    /// frame, whatever became of its last digits.
    public static func frame(at time: TimeInterval?, loopSeconds: Int, fps: Int) -> Int {
        guard let time, time.isFinite, time > 0, loopSeconds > 0, fps > 0 else { return 0 }
        let inLoop = time.truncatingRemainder(dividingBy: Double(loopSeconds))
        return Int((inLoop * Double(fps) + 0.01).rounded(.down)) % (loopSeconds * fps)
    }

    /// The quick video for a loop of `loopSeconds` at `fps`, frames of
    /// `pixels` pixels, starting at the loop's frame `firstFrame`. Nil when
    /// it would be nearly as long as the loop itself, or take nearly as long
    /// to make: a Mac that slow makes the full loop straight away.
    public static func quickWindow(
        from firstFrame: Int, loopSeconds: Int, fps: Int, pixels: Int, speed: SongMakingSpeed
    ) -> SongQuickWindow? {
        guard loopSeconds > 0, fps > 0, pixels > 0 else { return nil }
        let megapixels = Double(pixels) / 1_000_000
        let loopFrames = loopSeconds * fps
        let making = setup + Double(loopFrames) * speed.full * megapixels
        let length = max(shortest, making + opening + takeoverSeconds + margin + marginShare * making)
        guard length < Double(loopSeconds) * 0.9 else { return nil }
        let frames = Int((length * Double(fps)).rounded(.up))
        // Made with the encoder's speed first, a quick video is never slower
        // than a loop. A number saying so was learned in one bad moment, and
        // believed, it left a Mac without quick videos for good: only making
        // one could put it right (2026-12-25).
        let quickMaking = setup + Double(frames) * min(speed.quick, speed.full) * megapixels
        guard quickMaking < making * worthIt else { return nil }
        return SongQuickWindow(firstFrame: ((firstFrame % loopFrames) + loopFrames) % loopFrames, frames: frames)
    }
}
