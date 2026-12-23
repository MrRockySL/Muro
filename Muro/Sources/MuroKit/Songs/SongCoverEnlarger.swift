import CoreImage
import CoreMedia
import CoreVideo
import VideoToolbox

/// Makes a browser's small picture (about 120 pixels) a cover, with the
/// scaler macOS has for video. Plain enlarging leaves steps on every edge.
/// Nil where this Mac has no such scaler, and the plain way is used.
@available(macOS 26, *)
enum SongCoverEnlarger {
    /// The scaler takes no picture smaller than 96 pixels.
    private static let smallest = 160

    static func enlarged(_ picture: CGImage, side: Int) async -> CGImage? {
        typealias Scaler = VTLowLatencySuperResolutionScalerConfiguration
        guard Scaler.isSupported, picture.width == picture.height else { return nil }
        var source = picture
        var factors = Scaler.supportedScaleFactors(frameWidth: source.width, frameHeight: source.height)
        if factors.isEmpty, source.width < smallest, let bigger = SongCovers.resized(source, to: smallest) {
            source = bigger
            factors = Scaler.supportedScaleFactors(frameWidth: smallest, frameHeight: smallest)
        }
        // The smallest step that reaches the size wanted, or the biggest.
        let small = source.width
        guard let factor = factors.sorted().first(where: { Float(small) * $0 >= Float(side) }) ?? factors.max(),
              factor > 1
        else { return nil }
        let large = Int((Float(small) * factor).rounded())
        let configuration = Scaler(frameWidth: small, frameHeight: small, scaleFactor: factor)
        guard let input = buffer(configuration.sourcePixelBufferAttributes, side: small),
              let output = buffer(configuration.destinationPixelBufferAttributes, side: large),
              let from = VTFrameProcessorFrame(buffer: input, presentationTimeStamp: .zero),
              let to = VTFrameProcessorFrame(buffer: output, presentationTimeStamp: .zero)
        else { return nil }
        let context = CIContext(options: [.cacheIntermediates: false])
        context.render(CIImage(cgImage: source), to: input)
        let processor = VTFrameProcessor()
        do {
            try processor.startSession(configuration: configuration)
            defer { processor.endSession() }
            try await processor.process(parameters: VTLowLatencySuperResolutionScalerParameters(
                sourceFrame: from, destinationFrame: to
            ))
        } catch { return nil }
        let made = CIImage(cvPixelBuffer: output)
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let image = context.createCGImage(made, from: made.extent, format: .RGBA8, colorSpace: sRGB)
        else { return nil }
        return large == side ? image : SongCovers.resized(image, to: side)
    }

    /// The scaler names the kinds of pixels it takes, one or a list.
    private static func buffer(_ attributes: [String: any Sendable], side: Int) -> CVPixelBuffer? {
        let key = kCVPixelBufferPixelFormatTypeKey as String
        let format = (attributes[key] as? [NSNumber])?.first ?? attributes[key] as? NSNumber
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, side, side,
            format?.uint32Value ?? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            attributes as CFDictionary, &buffer
        )
        return buffer
    }
}
