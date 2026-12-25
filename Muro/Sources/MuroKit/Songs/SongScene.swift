import CoreGraphics
import Foundation

/// A song drawn once, on the screens from the moment it is known until its
/// video is made (Match the Song).
///
/// Drawing it takes a few hundredths of a second and nothing but the Mac's
/// own drawing. A video needs the video encoder, which every app on the Mac
/// shares: another app exporting a video can keep it for minutes, and the
/// screens then kept the cover of the song before (found 2026-12-25).
public struct SongPicture: Equatable, @unchecked Sendable {
    /// The name the song's videos have in this look (`SongCache`).
    public let key: String
    /// The frame of the loop it shows, and the loop's frames a second. Its
    /// video starts from there, so the picture simply begins to move.
    public let frame: Int
    public let fps: Int
    public let image: CGImage

    public init(key: String, frame: Int, fps: Int, image: CGImage) {
        self.key = key
        self.frame = frame
        self.fps = fps
        self.image = image
    }

    /// How far into the loop it is, in seconds.
    public var time: TimeInterval { fps > 0 ? Double(frame) / Double(fps) : 0 }

    public static func == (a: SongPicture, b: SongPicture) -> Bool {
        a.key == b.key && a.frame == b.frame && a.fps == b.fps
    }
}

/// What Match the Song has for the screens: the song's video once there is
/// one, and its picture until then.
public struct SongScene: Equatable, Sendable {
    /// What is made of the song for screens of one shape.
    public struct Part: Equatable, Sendable {
        public var video: URL?
        public var picture: SongPicture?

        public init(video: URL? = nil, picture: SongPicture? = nil) {
            self.video = video
            self.picture = picture
        }
    }

    /// What one screen shows of it.
    public enum Shown: Equatable, Sendable {
        case video(URL)
        case picture(SongPicture)
    }

    /// For the main screen, and for every screen without a part of its own.
    public var main: Part
    /// For each screen shaped unlike the main one, so none is filled by a
    /// video cut at its edges.
    public var shapes: [SongLookSize: Part]
    /// The seconds the song's videos take to come round: 15 for most looks,
    /// 60 for the Cover Wall. A quick video holds only part of its loop, so
    /// its length is not its loop's (`LoopRange.joinTime`).
    public var loopSeconds: TimeInterval

    public init(main: Part, shapes: [SongLookSize: Part] = [:], loopSeconds: TimeInterval) {
        self.main = main
        self.shapes = shapes
        self.loopSeconds = loopSeconds
    }

    /// What a screen of `shape` shows, and which of `shapes` that was made
    /// for, nil for the main one. A screen with a picture of its own keeps
    /// it until its own video is made: the main one's would put everything
    /// somewhere else for a few seconds. Nil when there is nothing at all.
    public func shown(
        on shape: SongLookSize, isThere: (URL) -> Bool
    ) -> (what: Shown, madeFor: SongLookSize?)? {
        if let own = shapes.first(where: { $0.key.sameShape(as: shape) }) {
            if let video = own.value.video, isThere(video) { return (.video(video), own.key) }
            if let picture = own.value.picture { return (.picture(picture), own.key) }
        }
        if let video = main.video, isThere(video) { return (.video(video), nil) }
        if let picture = main.picture { return (.picture(picture), nil) }
        return nil
    }
}
