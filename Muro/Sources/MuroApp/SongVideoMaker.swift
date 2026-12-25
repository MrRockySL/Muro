import AVFoundation
import ImageIO
import MuroKit
import os
import SwiftUI
import UniformTypeIdentifiers
import VideoToolbox

/// Match the Song: makes a song's moving colours, or a look of it, into a
/// short looping video, once per song, which Muro's own engine and its lock
/// screen then play like any live wallpaper.
///
/// Drawn the way the approved demo drew them, by SwiftUI, with the same
/// light grain over the colours, so what plays is what the owner saw.
/// Playing a video rather than drawing live is what keeps it as light as
/// any other live wallpaper: the Mac's video hardware decodes it, and the
/// lock screen can show it at all.
///
/// The main thread only describes each frame (well under a millisecond).
/// Drawing happens on other threads, a few frames at once, and the frames
/// go to the video encoder in order; the encoder is what sets the pace
/// (`SongMakingSpeed`). A new look is on the screens at once as a picture,
/// which needs no encoder (`picture`). Then it gets a quick video
/// (`SongQuickWindow`): the loop's own frames a second from the frame the
/// picture shows, made with the encoder's speed first, shown while the full
/// loop is made, which then takes over from it at the same moment.
///
/// Tagged sRGB, not BT.709 like Muro's other videos: on screen, a video
/// tagged 709 came out lighter and greyer than the same colours drawn as a
/// picture, and one tagged sRGB matched it exactly (measured 2026-12-17).
/// That tag needs macOS 15, as the mesh gradient does.
@available(macOS 15, *)
@MainActor
enum SongVideoMaker {
    static let width = SongMotion.width
    static let height = SongMotion.height
    /// The steady quality a full loop is made at (see `make`).
    static let loopQuality = 0.9
    /// Raised whenever the way a loop is made changes, so that the videos
    /// made before are made again. 2: a steady quality (2026-12-21).
    static let loopVersion = 2

    enum Failure: Error {
        case cancelled
        case couldNotWrite
        /// The Mac's video encoder took no frames, or hardly any.
        case encoderBusy
    }

    /// How a making shares the Mac's video encoder. There is one, and every
    /// app uses it.
    private enum Share {
        /// It takes what the others leave, so a recording or a video call
        /// never waits for it (measured 2026-12-25: a screen recording kept
        /// its pace). But another app making a video as fast as it can leaves
        /// nothing: 7 frames of 300 in 4 seconds.
        case whatIsLeft
        /// It gets its turn, whatever the others do: the same 300 frames in
        /// under 2 seconds. Held a recording up by 0.4 seconds meanwhile, so
        /// it is only for when nothing was left.
        case itsTurn
    }

    /// Until then the encoder counts as taken, and a making asks for its turn
    /// straight away. Set only by a making that was left nothing, so once the
    /// minute is over the next one tries politely again: the other app may be
    /// done, and a recording started since.
    private static var encoderTakenUntil = Date.distantPast
    private static let encoderTakenSeconds: TimeInterval = 60

    /// How hard a making works. The desktop's is waited for: drawn on the
    /// fast cores, three frames at once. The other screen shapes', the lock
    /// screen's and the screen saver's are not: gentler.
    enum Pace {
        case waitedFor, background

        var qos: DispatchQoS { self == .waitedFor ? .userInitiated : .utility }
        var framesAtOnce: Int { self == .waitedFor ? 3 : 2 }
    }

    // MARK: - The picture

    /// The song's colours at the loop's frame `frame`, drawn once. Nil only
    /// when the Mac cannot draw it.
    static func picture(colours: [SIMD3<Float>], frame: Int) async -> CGImage? {
        await picture(
            SongFrame(colours: colours, angle: SongMotion.angle(frame: frame, fps: SongMotion.framesPerSecond)),
            size: SongLookSize(width: width, height: height)
        )
    }

    /// A look of a song at the loop's frame `frame`, drawn once: exactly what
    /// its video has there.
    static func picture(
        look: SongLook, art: SongArt, wall: [NSImage], variant: SongLookVariant, size: SongLookSize, frame: Int
    ) async -> CGImage? {
        defer { if look == .coverWall { WallStrips.letGo() } }
        return await picture(
            SongLookView(look: look, art: art, wall: wall, t: Double(frame) / Double(look.framesPerSecond), variant: variant)
                .frame(width: CGFloat(size.width), height: CGFloat(size.height)),
            size: size
        )
    }

    /// Described here and drawn on another thread, like a video's frames, and
    /// drawn to the end: what comes back costs the screens nothing more.
    private static func picture<Frame: View>(_ view: Frame, size: SongLookSize) async -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let described = renderer.cgImage else { return nil }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: drawn(described, width: size.width, height: size.height))
            }
        }
    }

    nonisolated private static func drawn(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Keeps `picture`, the loop's first frame, as the song's still: the
    /// picture macOS has of the desktop, and the menu bar's. Written beside
    /// its place and moved in once complete.
    static func keepStill(_ picture: CGImage, at still: URL) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let manager = FileManager.default
                let folder = still.deletingLastPathComponent()
                let partial = folder.appendingPathComponent(".making-\(UUID().uuidString).jpg")
                do {
                    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                    defer { try? manager.removeItem(at: partial) }
                    try writeJPEG(picture, to: partial)
                    if manager.fileExists(atPath: still.path) { try manager.removeItem(at: still) }
                    try manager.moveItem(at: partial, to: still)
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    nonisolated private static func writeJPEG(_ image: CGImage, to url: URL) throws {
        guard let output = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw Failure.couldNotWrite }
        CGImageDestinationAddImage(
            output, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        )
        guard CGImageDestinationFinalize(output) else { throw Failure.couldNotWrite }
    }

    // MARK: - The video

    /// The song's colours, as Match the Song made them before it had looks:
    /// 1920 by 1080 whatever the screen, one video for every song with the
    /// same colours. Gives the seconds the making took.
    @discardableResult
    static func make(
        colours: [SIMD3<Float>],
        video: URL,
        still: URL?,
        window: SongQuickWindow? = nil,
        pace: Pace,
        isCancelled: @escaping @MainActor () -> Bool
    ) async throws -> Double {
        let fps = SongMotion.framesPerSecond
        return try await make(
            size: SongLookSize(width: width, height: height), fps: fps, loopFrames: SongMotion.frameCount,
            window: window, bitRate: 4_000_000, video: video, still: still, pace: pace, isCancelled: isCancelled
        ) { frame in
            SongFrame(colours: colours, angle: SongMotion.angle(frame: frame, fps: fps))
        }
    }

    /// A look of a song at `size`. Every motion of a look turns whole times
    /// in its loop (`SongLook.loopSeconds`), so the video runs into its own
    /// start. A quick video (`window`) holds only part of the loop.
    @discardableResult
    static func make(
        look: SongLook,
        art: SongArt,
        wall: [NSImage],
        variant: SongLookVariant,
        size: SongLookSize,
        video: URL,
        still: URL?,
        window: SongQuickWindow? = nil,
        pace: Pace,
        isCancelled: @escaping @MainActor () -> Bool
    ) async throws -> Double {
        let fps = look.framesPerSecond
        // Sharp edges (grooves, words) need more than soft colours do.
        let pixels = Double(size.width * size.height) / Double(1920 * 1080)
        let bitRate = Int(min(9_000_000, 5_000_000 * pixels))
        let width = CGFloat(size.width), height = CGFloat(size.height)
        // Made, failed or skipped, nothing needs the wall's big rows after it.
        defer { if look == .coverWall { WallStrips.letGo() } }
        return try await make(
            size: size, fps: fps, loopFrames: look.frameCount, window: window, bitRate: bitRate,
            video: video, still: still, pace: pace, isCancelled: isCancelled
        ) { frame in
            SongLookView(look: look, art: art, wall: wall, t: Double(frame) / Double(fps), variant: variant)
                .frame(width: width, height: height)
        }
    }

    /// Writes the loop of `loopFrames` frames to `video`, at `fps` frames a
    /// second, or only the part of it `window` holds, at the loop's own
    /// times; and with a loop its first frame, as a JPEG, to `still` when one
    /// is asked for. Both are written beside their place and moved in once
    /// complete. A quick video (`window`) asks the encoder for speed over
    /// quality. `isCancelled` is asked between frames: a song skipped while
    /// its video is being made stops the making. Gives the seconds it took.
    ///
    /// It takes what other apps leave of the video encoder, and when that is
    /// nothing, starts again asking for its turn (`Share`).
    static func make<Frame: View>(
        size: SongLookSize,
        fps: Int,
        loopFrames: Int,
        window: SongQuickWindow?,
        bitRate: Int,
        video: URL,
        still: URL?,
        pace: Pace,
        isCancelled: @escaping @MainActor () -> Bool,
        frame content: @escaping @MainActor (Int) -> Frame
    ) async throws -> Double {
        if encoderTakenUntil < Date() {
            do {
                return try await write(
                    size: size, fps: fps, loopFrames: loopFrames, window: window, bitRate: bitRate, video: video,
                    still: still, pace: pace, share: .whatIsLeft, isCancelled: isCancelled, frame: content
                )
            } catch Failure.encoderBusy {
                encoderTakenUntil = Date().addingTimeInterval(encoderTakenSeconds)
                log.notice("another app has the video encoder, asking for a turn")
                if isCancelled() { throw Failure.cancelled }
            }
        }
        return try await write(
            size: size, fps: fps, loopFrames: loopFrames, window: window, bitRate: bitRate, video: video,
            still: still, pace: pace, share: .itsTurn, isCancelled: isCancelled, frame: content
        )
    }

    private static let log = Logger(subsystem: "com.mrrockysl.muro", category: "songs")

    private static func write<Frame: View>(
        size: SongLookSize,
        fps: Int,
        loopFrames: Int,
        window: SongQuickWindow?,
        bitRate: Int,
        video: URL,
        still: URL?,
        pace: Pace,
        share: Share,
        isCancelled: @escaping @MainActor () -> Bool,
        frame content: @escaping @MainActor (Int) -> Frame
    ) async throws -> Double {
        let began = Date()
        let width = size.width, height = size.height
        let first = window?.firstFrame ?? 0
        let frames = window?.frames ?? loopFrames
        let manager = FileManager.default
        let folder = video.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".making-\(UUID().uuidString).mov")
        let partialStill = folder.appendingPathComponent(".making-\(UUID().uuidString).jpg")
        defer {
            try? manager.removeItem(at: partial)
            try? manager.removeItem(at: partialStill)
        }

        let writer = try AVAssetWriter(outputURL: partial, fileType: .mov)
        func settings(_ rate: [String: Any]) -> [String: Any] {
            [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: rate.merging([
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 2,
                    AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
                ]) { own, _ in own },
            ]
        }
        let toSize = settings([AVVideoAverageBitRateKey: bitRate])
        let outputSettings: [String: Any]
        if window != nil {
            // Plays once, never loops: made as fast as it can be.
            outputSettings = settings([
                AVVideoAverageBitRateKey: bitRate,
                kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: true,
            ])
        } else {
            // A loop is made at one steady quality, not to a size. Aiming at
            // a size, the encoder changes its quality at every keyframe,
            // and most between the loop's last frame and its first: the
            // still parts of the picture jumped there, a blip at every turn
            // of the loop (measured 2026-12-21, a look's still parts: 3.06
            // levels at the loop point, 0.74 at the other keyframes, 0.000
            // between other frames; at a steady 0.9, 0.000 everywhere).
            // 0.9 keeps soft gradients as smooth as before, where 0.75
            // showed bands; the videos come out about the size they were.
            // An encoder without a steady quality makes it to a size.
            let steady = settings([AVVideoQualityKey: Self.loopQuality])
            outputSettings = writer.canApply(outputSettings: steady, forMediaType: .video) ? steady : toSize
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        // Only this gets a making its turn. The encoder's own real time
        // property, given with the settings above, does not (2026-12-25).
        input.expectsMediaDataInRealTime = share == .itsTurn
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
        )
        guard writer.canAdd(input) else { throw Failure.couldNotWrite }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.couldNotWrite }
        // From zero, whatever the first frame: a quick video's frames then
        // sit at the loop's own times, the time before them left empty.
        writer.startSession(atSourceTime: .zero)
        let encoder = Encoder(
            writer: writer, input: input, adaptor: adaptor, fps: fps, first: first, frames: frames,
            width: width, height: height, pace: pace, takesWhatIsLeft: share == .whatIsLeft
        )

        let renderer = ImageRenderer(content: content(first % loopFrames))
        renderer.scale = 1
        do {
            for index in 0 ..< frames {
                if isCancelled() { throw Failure.cancelled }
                if !encoder.takeRoom() { try await encoder.waitForRoom() }
                renderer.content = content((first + index) % loopFrames)
                // Only described here; the drawing happens when the encoder
                // draws it into its buffer, on another thread.
                guard let image = renderer.cgImage else { throw Failure.couldNotWrite }
                encoder.add(image, index: index, stillTo: index == 0 && still != nil ? partialStill : nil)
            }
            try await encoder.finish()
        } catch {
            encoder.cancel()
            throw error
        }

        // Removed and moved rather than replaced, as `StaticStill` does.
        var finished = [(partial, video)]
        if let still { finished.insert((partialStill, still), at: 0) }
        for (made, place) in finished {
            try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            if manager.fileExists(atPath: place.path) { try manager.removeItem(at: place) }
            try manager.moveItem(at: made, to: place)
        }
        return Date().timeIntervalSince(began)
    }

    /// The drawing and writing half. Frames are drawn on a queue that runs
    /// a few at once (`Pace.framesAtOnce`), each into a buffer of its own,
    /// and appended in order on a queue of their own. A frame waits for room
    /// before it is described, and for one of a few buffers before it is
    /// drawn, so no more than those are ever held, however slow the encoder.
    private final class Encoder: @unchecked Sendable {
        private let writer: AVAssetWriter
        private let input: AVAssetWriterInput
        private let adaptor: AVAssetWriterInputPixelBufferAdaptor
        private let drawing: DispatchQueue
        private let appending: DispatchQueue
        private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        private let fps: Int
        private let first: Int
        private let frames: Int
        private let width: Int
        private let height: Int
        private let limit: Int
        /// The buffers a video is made with at first: those being drawn, those
        /// the encoder is on, and a few on their way. The owner's M2 gives
        /// none back before it has 7. Another Mac's may keep more, so when
        /// none has come back for `bufferWait` seconds there may be one more,
        /// up to `mostBuffers`.
        private static let buffers = 10
        private static let mostBuffers = 24
        private static let bufferWait = 0.5
        /// Taking what is left of the encoder, a making has been left nothing
        /// once it has waited `patience` seconds for one frame, or in all
        /// that and `patienceAFrame` for each frame taken so far (seconds for
        /// a million pixels). On the owner's M2 a frame waits 0.003, beside a
        /// screen recording 0.004.
        private let takesWhatIsLeft: Bool
        private static let patience = 0.7
        private static let patienceAFrame = 0.01
        /// With its turn asked for, it waits this long for any one frame.
        private static let longestWait = 6.0
        /// The seconds waited for the encoder so far. Only on `appending`.
        private var waited = 0.0

        // Guarded by `lock`.
        private let lock = NSLock()
        private var inFlight = 0
        private var allowedBuffers = Encoder.buffers
        private var failure: Error?
        private var roomWaiter: CheckedContinuation<Void, Error>?
        private var doneWaiter: CheckedContinuation<Void, Error>?
        private var appended = 0
        // Only on `appending`.
        private var drawn: [Int: CVPixelBuffer] = [:]

        init(
            writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor,
            fps: Int, first: Int, frames: Int, width: Int, height: Int, pace: Pace, takesWhatIsLeft: Bool
        ) {
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
            self.fps = fps
            self.first = first
            self.frames = frames
            self.width = width
            self.height = height
            self.takesWhatIsLeft = takesWhatIsLeft
            limit = pace.framesAtOnce
            drawing = DispatchQueue(label: "com.mrrockysl.muro.song-video.draw", qos: pace.qos, attributes: .concurrent)
            appending = DispatchQueue(label: "com.mrrockysl.muro.song-video", qos: pace.qos)
        }

        /// Room for one more frame, taken at once when there is some.
        func takeRoom() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard failure == nil, inFlight < limit else { return false }
            inFlight += 1
            return true
        }

        /// Waits for room for one more frame: a frame appended hands its room
        /// on. Throws when the writing has failed.
        func waitForRoom() async throws {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                lock.lock()
                if let failure {
                    lock.unlock()
                    waiter.resume(throwing: failure)
                } else if inFlight < limit {
                    inFlight += 1
                    lock.unlock()
                    waiter.resume()
                } else {
                    roomWaiter = waiter
                    lock.unlock()
                }
            }
        }

        /// Draws frame `index` of the video, room for it taken, and appends
        /// it once every frame before it is in.
        func add(_ image: CGImage, index: Int, stillTo still: URL?) {
            drawing.async {
                do {
                    let buffer = try self.draw(image, stillTo: still)
                    self.appending.async { self.arrived(buffer, index: index) }
                } catch {
                    self.fail(error)
                }
            }
        }

        private var hasFailed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return failure != nil
        }

        /// A buffer to draw a frame into: one the encoder is done with, or a
        /// new one while there are few. Asked for its turn, the encoder takes
        /// frames faster than it is through with them, and without this limit
        /// a slow one would leave the Mac holding a whole loop of them.
        private func buffer() throws -> CVPixelBuffer {
            guard let pool = adaptor.pixelBufferPool else { throw Failure.couldNotWrite }
            let began = Date()
            var asked = began
            while true {
                lock.lock()
                let allowed = allowedBuffers, stopped = failure != nil
                lock.unlock()
                if stopped { throw Failure.couldNotWrite }
                var made: CVPixelBuffer?
                let result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
                    kCFAllocatorDefault, pool, [kCVPixelBufferPoolAllocationThresholdKey: allowed] as CFDictionary, &made
                )
                if let made { return made }
                guard result == kCVReturnWouldExceedAllocationThreshold else { throw Failure.couldNotWrite }
                let now = Date()
                if now.timeIntervalSince(began) > Self.longestWait { throw Failure.encoderBusy }
                if now.timeIntervalSince(asked) > Self.bufferWait {
                    asked = now
                    lock.lock()
                    allowedBuffers = min(Self.mostBuffers, allowedBuffers + 1)
                    lock.unlock()
                }
                usleep(2000)
            }
        }

        private func draw(_ image: CGImage, stillTo still: URL?) throws -> CVPixelBuffer {
            let buffer = try buffer()
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { throw Failure.couldNotWrite }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            if let still, let picture = context.makeImage() {
                try writeJPEG(picture, to: still)
            }
            return buffer
        }

        /// On `appending`: frame `index` is drawn. Appends it and every
        /// drawn frame after it that is next in line.
        private func arrived(_ buffer: CVPixelBuffer, index: Int) {
            lock.lock()
            let cancelled = failure != nil
            lock.unlock()
            guard !cancelled else { return }
            drawn[index] = buffer
            while true {
                lock.lock()
                let next = appended
                let stopped = failure != nil
                lock.unlock()
                guard !stopped, let ready = drawn.removeValue(forKey: next) else { return }
                do {
                    try append(ready, frame: first + next)
                } catch {
                    fail(error)
                    return
                }
                lock.lock()
                appended += 1
                let room = roomWaiter
                roomWaiter = nil
                if room == nil { inFlight -= 1 }
                let done = appended == frames ? doneWaiter : nil
                if done != nil { doneWaiter = nil }
                lock.unlock()
                room?.resume()
                done?.resume()
            }
        }

        private func append(_ buffer: CVPixelBuffer, frame: Int) throws {
            if !input.isReadyForMoreMediaData {
                let began = Date()
                let megapixels = Double(width * height) / 1_000_000
                let left = Double(frame - first) * Self.patienceAFrame * megapixels - waited
                let longest = takesWhatIsLeft ? Self.patience + min(0, left) : Self.longestWait
                while !input.isReadyForMoreMediaData {
                    if hasFailed || writer.status != .writing { throw writer.error ?? Failure.couldNotWrite }
                    if Date().timeIntervalSince(began) > longest { throw Failure.encoderBusy }
                    usleep(2000)
                }
                waited += Date().timeIntervalSince(began)
            }
            let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? Failure.couldNotWrite
            }
        }

        private func fail(_ error: Error) {
            lock.lock()
            if failure == nil { failure = error }
            let room = roomWaiter, done = doneWaiter
            roomWaiter = nil
            doneWaiter = nil
            let failed = failure ?? error
            lock.unlock()
            room?.resume(throwing: failed)
            done?.resume(throwing: failed)
        }

        /// Waits for every frame to be appended, then closes the video.
        func finish() async throws {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                lock.lock()
                if let failure {
                    lock.unlock()
                    waiter.resume(throwing: failure)
                } else if appended == frames {
                    lock.unlock()
                    waiter.resume()
                } else {
                    doneWaiter = waiter
                    lock.unlock()
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: CMTimeValue(first + frames), timescale: CMTimeScale(fps)))
            // The last few frames may still be on their way through the
            // encoder, and another app may take it just then.
            let once = Once()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                writer.finishWriting { if once.isFirst { done.resume() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.longestWait) {
                    if once.isFirst { done.resume() }
                }
            }
            if writer.status == .writing { throw Failure.encoderBusy }
            guard writer.status == .completed else { throw writer.error ?? Failure.couldNotWrite }
        }

        /// True for the first to ask, from any thread.
        private final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var asked = false

            var isFirst: Bool {
                lock.lock()
                defer { lock.unlock() }
                defer { asked = true }
                return !asked
            }
        }

        /// Stops a making part way: frames still being drawn are dropped.
        func cancel() {
            fail(Failure.cancelled)
            appending.async {
                self.drawn.removeAll()
                if self.writer.status == .writing { self.writer.cancelWriting() }
            }
        }
    }
}

/// One frame of a song's colours: the demo's mesh, its points where the loop
/// has them at this moment, and the demo's grain over it.
@available(macOS 15, *)
struct SongFrame: View {
    let colours: [SIMD3<Float>]
    let angle: Double

    var body: some View {
        MeshGradient(
            width: SongPalette.side,
            height: SongPalette.side,
            points: SongMotion.points(angle: angle),
            colors: colours.map { Color(.sRGB, red: Double($0.x), green: Double($0.y), blue: Double($0.z)) },
            smoothsColors: true,
            colorSpace: .perceptual
        )
        .overlay(SongGrain())
        .frame(width: CGFloat(SongVideoMaker.width), height: CGFloat(SongVideoMaker.height))
    }
}

/// The demo's grain: fixed noise, 160 pixels square, tiled, faint, laid over
/// the colours so the long soft blends never band.
struct SongGrain: View {
    static let image: NSImage = {
        let n = 160
        var bytes = [UInt8](repeating: 0, count: n * n)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in 0 ..< bytes.count {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            bytes[i] = UInt8(truncatingIfNeeded: seed >> 56)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(
                  width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return NSImage() }
        return NSImage(cgImage: cg, size: NSSize(width: n, height: n))
    }()

    var body: some View {
        Image(nsImage: Self.image)
            .resizable(resizingMode: .tile)
            .opacity(0.045)
            .blendMode(.overlay)
            .allowsHitTesting(false)
    }
}
