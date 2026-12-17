import AVFoundation
import ImageIO
import MuroKit
import SwiftUI
import UniformTypeIdentifiers
import VideoToolbox

/// Match the Song: makes a song's moving colours into a short looping video,
/// once per set of colours, which Muro's own engine and its lock screen then
/// play like any live wallpaper.
///
/// Drawn the way the approved demo drew them, by SwiftUI's mesh gradient with
/// the same light grain over it, so what plays is what the owner saw. Playing
/// a video rather than drawing live is what keeps it as light as any other
/// live wallpaper: the Mac's video hardware decodes it, and the lock screen
/// can show it at all.
///
/// 1920 by 1080, 20 frames a second, 15 seconds that run into their own
/// start (`SongMotion`), about 5 MB, made in about two seconds. A new song
/// first gets a quick one, the same loop at 5 frames a second, made in under
/// half a second and shown while the full one is made. The main thread only
/// describes each frame (well under a millisecond); drawing and encoding
/// happen on a thread of their own.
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

    enum Failure: Error {
        case cancelled
        case couldNotWrite
    }

    /// Writes the loop to `video`, at `fps` frames a second, and its first
    /// frame, as a JPEG, to `still` when one is asked for. Both are written
    /// beside their place and moved in once complete. `quick` asks the
    /// encoder for speed over quality, for the quick video. `isCancelled` is
    /// asked between frames: a song skipped while its video is being made
    /// stops the making.
    static func make(
        colours: [SIMD3<Float>],
        video: URL,
        still: URL?,
        fps: Int = SongMotion.framesPerSecond,
        quick: Bool = false,
        isCancelled: @escaping @MainActor () -> Bool
    ) async throws {
        let manager = FileManager.default
        let folder = video.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".making-\(UUID().uuidString).mov")
        let partialStill = folder.appendingPathComponent(".making-\(UUID().uuidString).jpg")
        defer {
            try? manager.removeItem(at: partial)
            try? manager.removeItem(at: partialStill)
        }

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: 4_000_000,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalKey: fps * 2,
            AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
        ]
        if quick {
            compression[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = true
        }
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: compression,
        ])
        input.expectsMediaDataInRealTime = false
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
        writer.startSession(atSourceTime: .zero)
        let frames = SongMotion.frameCount(fps: fps)
        let encoder = Encoder(writer: writer, input: input, adaptor: adaptor, fps: fps, frames: frames)

        let renderer = ImageRenderer(content: SongFrame(colours: colours, angle: 0))
        renderer.scale = 1
        do {
            for frame in 0 ..< frames {
                if isCancelled() { throw Failure.cancelled }
                renderer.content = SongFrame(colours: colours, angle: SongMotion.angle(frame: frame, fps: fps))
                // Only described here; the drawing happens when the encoder
                // draws it into its buffer, on its own thread.
                guard let image = renderer.cgImage else { throw Failure.couldNotWrite }
                try await encoder.append(image, frame: frame, stillTo: frame == 0 && still != nil ? partialStill : nil)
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
    }

    /// The writing half, on a queue of its own.
    private final class Encoder: @unchecked Sendable {
        private let writer: AVAssetWriter
        private let input: AVAssetWriterInput
        private let adaptor: AVAssetWriterInputPixelBufferAdaptor
        private let queue = DispatchQueue(label: "com.mrrockysl.muro.song-video", qos: .utility)
        private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        private let fps: Int
        private let frames: Int

        init(
            writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor,
            fps: Int, frames: Int
        ) {
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
            self.fps = fps
            self.frames = frames
        }

        func append(_ image: CGImage, frame: Int, stillTo still: URL?) async throws {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                queue.async {
                    do {
                        try self.appendNow(image, frame: frame, stillTo: still)
                        done.resume()
                    } catch {
                        done.resume(throwing: error)
                    }
                }
            }
        }

        private func appendNow(_ image: CGImage, frame: Int, stillTo still: URL?) throws {
            var waited = 0
            while !input.isReadyForMoreMediaData {
                waited += 1
                if waited > 2000 || writer.status != .writing { throw writer.error ?? Failure.couldNotWrite }
                usleep(2000)
            }
            var made: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made)
            }
            guard let buffer = made else { throw Failure.couldNotWrite }
            CVPixelBufferLockBaseAddress(buffer, [])
            guard let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: SongMotion.width,
                height: SongMotion.height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else {
                CVPixelBufferUnlockBaseAddress(buffer, [])
                throw Failure.couldNotWrite
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: SongMotion.width, height: SongMotion.height))
            if let still, let picture = context.makeImage() {
                try Self.writeJPEG(picture, to: still)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? Failure.couldNotWrite
            }
        }

        func finish() async throws {
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps)))
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                writer.finishWriting { done.resume() }
            }
            guard writer.status == .completed else { throw writer.error ?? Failure.couldNotWrite }
        }

        func cancel() {
            if writer.status == .writing { writer.cancelWriting() }
        }

        private static func writeJPEG(_ image: CGImage, to url: URL) throws {
            guard let output = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
            ) else { throw Failure.couldNotWrite }
            CGImageDestinationAddImage(
                output, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
            )
            guard CGImageDestinationFinalize(output) else { throw Failure.couldNotWrite }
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
