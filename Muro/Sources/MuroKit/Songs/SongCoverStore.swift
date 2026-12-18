import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension SongCovers {
    /// A short name for a song's files, the same every time: its identity
    /// hashed (FNV-1a), so names never carry the song's title.
    public static func fileName(_ identity: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in identity.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

/// The covers of the songs heard lately, kept on the Mac: every look but
/// Colors draws the cover, a song heard again needs no internet for it, and
/// the Cover Wall is made of them. At most `limit`, the oldest going first.
/// The last song heard is remembered too, for the Looks panel to show when
/// nothing is playing.
public struct SongCoverStore: Sendable {
    public let folder: URL
    public var limit: Int

    public init(
        folder: URL = SongCache.defaultFolder.appendingPathComponent("Covers", isDirectory: true),
        limit: Int = 120
    ) {
        self.folder = folder
        self.limit = limit
    }

    private func file(_ identity: String) -> URL {
        folder.appendingPathComponent(SongCovers.fileName(identity) + ".jpg")
    }

    private var lastSongURL: URL { folder.appendingPathComponent("last-song.json") }

    /// A song's cover, if it was kept, marked as just used.
    public func cover(for identity: String) -> CGImage? {
        let url = file(identity)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return image
    }

    /// Keeps a song's cover, at most 600 pixels square.
    public func keep(_ image: CGImage, for identity: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let small = Self.shrunk(image, to: 600) ?? image
        guard let output = CGImageDestinationCreateWithURL(
            file(identity) as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return }
        CGImageDestinationAddImage(output, small, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(output)
        prune()
    }

    /// The covers kept, most recently heard first.
    public func recent(_ count: Int) -> [CGImage] {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return files.filter { $0.pathExtension == "jpg" }
            .sorted { date($0) > date($1) }
            .prefix(count)
            .compactMap { url in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
    }

    public func rememberLast(_ track: SongTrack) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(track) { try? data.write(to: lastSongURL, options: .atomic) }
    }

    public func lastSong() -> SongTrack? {
        guard let data = try? Data(contentsOf: lastSongURL) else { return nil }
        return try? JSONDecoder().decode(SongTrack.self, from: data)
    }

    private func prune() {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ) else { return }
        let covers = files.filter { $0.pathExtension == "jpg" }
        guard covers.count > limit else { return }
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        for url in covers.sorted(by: { date($0) < date($1) }).prefix(covers.count - limit) {
            try? manager.removeItem(at: url)
        }
    }

    static func shrunk(_ image: CGImage, to side: Int) -> CGImage? {
        guard image.width > side || image.height > side else { return image }
        let scale = Double(side) / Double(max(image.width, image.height))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
