import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import VideoToolbox

/// How long a GIF holds a frame, in hundredths of a second, the unit a GIF
/// counts in. No delay, or one of a single hundredth, means a tenth of a
/// second: GIFs are made that way by mistake, and every browser plays them so.
func gifDelay(of properties: [CFString: Any]?) -> Int64 {
    let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
    let seconds = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0
    let hundredths = Int64((seconds * 100).rounded())
    return hundredths > 1 ? hundredths : 10
}

/// Writes an animated GIF as the HEVC master `transcodeToHEVC` makes of a
/// video. AVFoundation opens no GIF, so ImageIO hands over its frames, one at
/// a time: a long GIF is never in memory whole.
///
/// Each frame is written once and stays up for its own delay, so the video
/// lasts exactly as long as the GIF. A see-through part shows black, like a
/// static's. ImageIO counts whole frames only, so a GIF that was cut short
/// comes in with the frames it still has.
func transcodeGIF(
    source: URL, destination: URL, progress: ((Double) -> Void)? = nil
) throws -> TranscodeResult {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let gif = CGImageSourceCreateWithURL(source as CFURL, options),
          let first = CGImageSourceCreateImageAtIndex(gif, 0, options)
    else { throw TranscodeError.readerFailed("no frames") }
    // HEVC wants even sizes.
    let width = max(2, first.width & ~1)
    let height = max(2, first.height & ~1)
    let count = CGImageSourceGetCount(gif)
    let delays = (0..<count).map {
        gifDelay(of: CGImageSourceCopyPropertiesAtIndex(gif, $0, options) as? [CFString: Any])
    }
    let duration = CMTime(value: delays.reduce(0, +), timescale: 100)
    let fps = Double(count) / duration.seconds

    try? FileManager.default.removeItem(at: destination)
    let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
    writer.shouldOptimizeForNetworkUse = true
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: recommendedBitrate(width: width, height: height, fps: fps),
            AVVideoExpectedSourceFrameRateKey: max(1, Int(fps.rounded())),
            AVVideoMaxKeyFrameIntervalKey: max(1, Int(fps.rounded()) * 2),
            // Stored in the order they are shown, so every frame carries its own
            // delay: the lock screen's loop starts again where the last one ends.
            AVVideoAllowFrameReorderingKey: false,
            AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
        ],
    ])
    input.expectsMediaDataInRealTime = false
    writer.add(input)
    func writerFailure() -> TranscodeError {
        .writerFailed(writer.error.map { "\($0)" } ?? "status \(writer.status.rawValue)")
    }
    guard writer.startWriting() else { throw writerFailure() }
    defer { if writer.status == .writing { writer.cancelWriting() } }
    writer.startSession(atSourceTime: .zero)

    var time: Int64 = 0
    for (index, delay) in delays.enumerated() {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writerFailure() }
            usleep(2_000)
        }
        try autoreleasepool {
            guard let frame = CGImageSourceCreateImageAtIndex(gif, index, options) else {
                throw TranscodeError.readerFailed("frame \(index) of \(count)")
            }
            let buffer = try StaticStill.pixelBuffer(of: frame, width: width, height: height, pool: nil)
            // Its own delay goes with it. The last frame would otherwise be
            // stored with the one before it's, and the lock screen's loop
            // starts again by what is stored.
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: delay, timescale: 100),
                presentationTimeStamp: CMTime(value: time, timescale: 100),
                decodeTimeStamp: .invalid
            )
            var format: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format
            )
            var sample: CMSampleBuffer?
            if let format {
                CMSampleBufferCreateReadyWithImageBuffer(
                    allocator: nil, imageBuffer: buffer, formatDescription: format,
                    sampleTiming: &timing, sampleBufferOut: &sample
                )
            }
            guard let sample, input.append(sample) else { throw writerFailure() }
        }
        time += delay
        // A step for each hundredth, not for each frame.
        let done = index + 1
        if done * 100 / count > index * 100 / count { progress?(Double(done) / Double(count)) }
    }
    input.markAsFinished()
    let finished = DispatchSemaphore(value: 0)
    writer.finishWriting { finished.signal() }
    finished.wait()
    guard writer.status == .completed else { throw writerFailure() }
    removeSafeSaveLeftovers(for: destination)

    return TranscodeResult(width: width, height: height, fps: fps, duration: duration.seconds)
}
