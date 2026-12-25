import XCTest
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
@testable import MuroKit

/// An animated GIF comes in as the HEVC video every other import becomes.
final class GIFImportTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("muro-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// No delay and a single hundredth both mean a tenth of a second.
    func testDelaysAreReadTheWayBrowsersDo() {
        func delay(_ gif: [CFString: Any]) -> Int64 { gifDelay(of: [kCGImagePropertyGIFDictionary: gif]) }
        XCTAssertEqual(delay([kCGImagePropertyGIFUnclampedDelayTime: 0.0]), 10)
        XCTAssertEqual(delay([kCGImagePropertyGIFUnclampedDelayTime: 0.01]), 10)
        XCTAssertEqual(delay([kCGImagePropertyGIFUnclampedDelayTime: 0.02]), 2)
        XCTAssertEqual(delay([kCGImagePropertyGIFUnclampedDelayTime: 0.07, kCGImagePropertyGIFDelayTime: 0.1]), 7)
        XCTAssertEqual(delay([kCGImagePropertyGIFDelayTime: 1.5]), 150)
        XCTAssertEqual(gifDelay(of: nil), 10)
    }

    func testEachFrameStaysUpForItsOwnDelay() throws {
        let source = try makeGIF(delays: [0.03, 0, 0.02, 0.5, 2])
        let entry = try importVideo(source: source, root: root, sourceFingerprint: "print")
        XCTAssertEqual(entry.duration, 2.65, accuracy: 0.001)
        XCTAssertEqual(entry.fps, 5 / 2.65, accuracy: 0.001)
        XCTAssertEqual(entry.category, importedVideoCategory)
        XCTAssertTrue(SyncOwnFiles.isOwn(entry), "it syncs like any imported video")
        XCTAssertNotNil(entry.previewFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(entry.thumbnail).path))
        XCTAssertEqual(LibraryManifest.load(root: root).wallpapers.map(\.id), [entry.id])

        let asset = AVURLAsset(url: root.appendingPathComponent(entry.file))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let format = try XCTUnwrap(track.formatDescriptions.first.map { $0 as! CMVideoFormatDescription })
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
        XCTAssertEqual(track.timeRange.duration.seconds, 2.65, accuracy: 0.001)
        // As the lock screen reads them, the last frame's own delay included.
        let frames = try storedFrames(of: track, in: asset)
        for (frame, expected) in zip(frames, [(0, 0.03), (0.03, 0.1), (0.13, 0.02), (0.15, 0.5), (0.65, 2)]) {
            XCTAssertEqual(frame.time, expected.0, accuracy: 0.001)
            XCTAssertEqual(frame.duration, expected.1, accuracy: 0.001)
        }
        XCTAssertEqual(frames.count, 5)
    }

    /// Less than one frame every two seconds: the preview's rate used to round
    /// to zero, which AVFoundation answers with an exception.
    func testASlowGIFHasItsPreview() throws {
        let entry = try importVideo(source: makeGIF(delays: [4, 4]), root: root)
        XCTAssertEqual(entry.duration, 8, accuracy: 0.001)
        XCTAssertNotNil(entry.previewFile)
    }

    func testOddSizesAreMadeEvenAndSeeThroughShowsBlack() throws {
        let entry = try importVideo(source: makeGIF(delays: [0.1, 0.1], width: 65, height: 49), root: root)
        XCTAssertEqual([entry.width, entry.height], [64, 48])
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: root.appendingPathComponent(entry.file)))
        let image = try generator.copyCGImage(at: .zero, actualTime: nil)
        XCTAssertEqual([image.width, image.height], [64, 48])
        // The left half is painted, the right half is see-through.
        XCTAssertGreaterThan(try brightness(of: image, x: 8, y: 24), 100)
        XCTAssertLessThan(try brightness(of: image, x: 56, y: 24), 10)
    }

    /// A download that stopped halfway keeps the frames that came whole.
    func testACutGIFKeepsItsWholeFrames() throws {
        let whole = try Data(contentsOf: makeGIF(delays: Array(repeating: 0.1, count: 10)))
        let cut = root.appendingPathComponent("cut.gif")
        try whole.prefix(whole.count * 6 / 10).write(to: cut)
        let entry = try importVideo(source: cut, root: root)
        XCTAssertGreaterThan(entry.duration, 0.35)
        XCTAssertLessThan(entry.duration, 0.75)
    }

    func testAGIFWithNoFrameLeavesNothingBehind() throws {
        let whole = try Data(contentsOf: makeGIF(delays: [0.1, 0.1]))
        let stub = root.appendingPathComponent("stub.gif")
        try whole.prefix(20).write(to: stub)
        XCTAssertThrowsError(try importVideo(source: stub, root: root)) { error in
            guard case TranscodeError.readerFailed = error else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(LibraryManifest.load(root: root).wallpapers.isEmpty)
        for folder in ["Masters", "Previews", "Thumbnails"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? []
            XCTAssertTrue(names.isEmpty, "\(folder): \(names)")
        }
    }

    /// One frame is a picture, and comes in as the statics do.
    func testAStillGIFIsAPicture() throws {
        XCTAssertFalse(OwnStatics.canImport(try makeGIF(delays: [0.1, 0.1])))
        let still = try makeGIF(delays: [0.1])
        XCTAssertTrue(OwnStatics.canImport(still))
        let entry = try OwnStatics.importPicture(source: still, root: root)
        XCTAssertTrue(entry.isOwnPicture)
        XCTAssertTrue(SyncOwnFiles.isOwn(entry))
    }

    // MARK: - Helpers

    /// A GIF whose frames are each a colour of their own on the left half and
    /// see-through on the right.
    private func makeGIF(delays: [Double], width: Int = 64, height: Int = 48) throws -> URL {
        let url = root.appendingPathComponent("\(UUID().uuidString).gif")
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, delays.count, nil
        ))
        for (index, delay) in delays.enumerated() {
            let context = try bitmap(width: width, height: height)
            context.setFillColor(CGColor(srgbRed: 1, green: CGFloat(index) / CGFloat(delays.count), blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay],
            ] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return url
    }

    private func bitmap(width: Int, height: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    }

    /// The brightest channel of one pixel.
    private func brightness(of image: CGImage, x: Int, y: Int) throws -> UInt8 {
        let context = try bitmap(width: image.width, height: image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let at = (y * image.width + x) * 4
        return max(pixels[at], pixels[at + 1], pixels[at + 2])
    }

    private func storedFrames(of track: AVAssetTrack, in asset: AVAsset) throws -> [(time: Double, duration: Double)] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var frames: [(time: Double, duration: Double)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            frames.append((
                CMSampleBufferGetPresentationTimeStamp(sample).seconds, CMSampleBufferGetDuration(sample).seconds
            ))
        }
        return frames
    }
}
