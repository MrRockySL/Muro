import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Static wallpapers of the person's own: pictures added in the Library
/// (Discord, 2026-12-18: a live wallpaper on the lock screen and a picture of
/// one's own on the desktop). Muro shows one exactly as it shows a static from
/// its own list (`HostedStatics`): the picture on the desktop in the engine's
/// own window, and a still video made from it on the lock screen and the
/// screen saver. macOS's own wallpaper setting is never used for them.
///
/// Each is a library entry like an imported video, filed under the imported
/// category so it carries the Imported tag and syncs as the person's own, with
/// an id that starts like every static's so Muro shows it as a picture. Its
/// files live in a folder of its own, so the still video made beside the
/// picture is its alone:
///
///     Pictures/<id>/picture.<ext>   the picture, byte for byte as it was added
///     Pictures/<id>/still.mov       made the first time a lock screen needs it
///     Thumbnails/<id>.jpg           its card
public enum OwnStatics {
    /// The start of every id: a static's (`HostedStatics.idPrefix`), so Muro
    /// shows it as a picture, then "own-". The ids of Muro's own statics are
    /// a bare UUID after the prefix, which never starts with "own-", so the
    /// two can never be taken for each other: a heart on a picture of the
    /// person's own is never counted in Most Loved, and sync never asks
    /// Muro's server for it.
    public static let idPrefix = HostedStatics.idPrefix + "own-"
    /// The folder inside the library the pictures live in.
    public static let folderName = "Pictures"
    /// The name each picture is kept under in its folder, before its type.
    static let pictureName = "picture"
    /// Picture types Muro takes. A GIF is a picture only when it holds still:
    /// one that moves comes in as a video (`transcodeGIF`).
    public static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "gif"]
    public static let largestImport: Int64 = 250 * 1024 * 1024
    /// 16384 by 16384. A picture is decoded at the size a screen needs, but a
    /// PNG still has to be read whole first.
    public static let largestPixelCount = 16384 * 16384
    /// The card, as the cards of Muro's own statics are made.
    static let cardWidth = 1280
    static let cardHeight = 720

    public enum ImportError: Error, Equatable {
        case tooLarge
        /// Not a picture Muro can read, whatever its name says.
        case unreadable
    }

    public static func isOwnID(_ id: String) -> Bool {
        id.hasPrefix(idPrefix) && HostedStatics.isSafeID(id)
    }

    public static func canImport(_ url: URL) -> Bool {
        let type = url.pathExtension.lowercased()
        if type == "gif" {
            return CGImageSourceCreateWithURL(url as CFURL, nil).map(CGImageSourceGetCount) == 1
        }
        return extensions.contains(type)
    }

    /// A short identity for a picture, so the same one added twice is noticed.
    public static func fingerprint(of url: URL) -> String? {
        guard let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        var hasher = SHA256()
        while let chunk = try? input.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return "picture-" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Whether `path` is where Muro keeps the picture of the own static
    /// `id`: a picture file in that id's own folder, and nothing else.
    public static func isPicturePath(_ path: String, id: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == folderName, parts[1] == id,
              isOwnID(id), !parts[2].hasPrefix(".")
        else { return false }
        return extensions.contains((parts[2] as NSString).pathExtension.lowercased())
    }

    /// Copies a picture into the library, makes its card and lists it.
    /// Blocking: call off the main thread.
    @discardableResult
    public static func importPicture(
        source: URL, root: URL = LibraryManifest.defaultRoot(), sourceFingerprint: String? = nil
    ) throws -> WallpaperEntry {
        let manager = FileManager.default
        let size = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard size <= largestImport else { throw ImportError.tooLarge }
        guard size > 0, canImport(source),
              let pixels = StaticStill.pixelSize(of: source),
              pixels.width >= 1, pixels.height >= 1
        else { throw ImportError.unreadable }
        guard Int(pixels.width) * Int(pixels.height) <= largestPixelCount else { throw ImportError.tooLarge }

        let id = idPrefix + UUID().uuidString.lowercased()
        let type = source.pathExtension.lowercased()
        let file = "\(folderName)/\(id)/\(pictureName).\(type)"
        let thumbnail = "Thumbnails/\(id).jpg"
        let home = root.appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        let card = root.appendingPathComponent(thumbnail)
        do {
            try manager.createDirectory(at: home, withIntermediateDirectories: true)
            try manager.createDirectory(at: card.deletingLastPathComponent(), withIntermediateDirectories: true)
            let picture = root.appendingPathComponent(file)
            try manager.copyItem(at: source, to: picture)
            // Made from the copy, which is also the proof it can be decoded.
            try writeCard(from: picture, to: card)
            let entry = WallpaperEntry(
                id: id,
                title: source.deletingPathExtension().lastPathComponent,
                category: importedVideoCategory,
                file: file,
                thumbnail: thumbnail,
                width: Int(pixels.width), height: Int(pixels.height), fps: 0, duration: 0,
                sizeBytes: size,
                sourceFingerprint: sourceFingerprint
            )
            try LibraryWriter.update(root: root) { manifest in
                manifest.wallpapers.append(entry)
            }
            return entry
        } catch {
            try? manager.removeItem(at: home)
            try? manager.removeItem(at: card)
            throw error
        }
    }

    /// The card: the picture the right way up, filling 1280 by 720 and cut
    /// from its middle, like the cards of Muro's own statics. A see-through
    /// part shows black, as it does on the lock screen.
    public static func writeCard(from picture: URL, to destination: URL) throws {
        let card = CGSize(width: cardWidth, height: cardHeight)
        guard let size = StaticStill.pixelSize(of: picture),
              let image = StaticStill.image(
                  at: picture, maxPixels: StaticStill.fillPixels(picture: size, screen: card)
              ),
              image.width > 0, image.height > 0,
              let context = CGContext(
                  data: nil, width: cardWidth, height: cardHeight, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw ImportError.unreadable }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: card))
        context.interpolationQuality = .high
        let scale = max(card.width / CGFloat(image.width), card.height / CGFloat(image.height))
        let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(
            x: (card.width - drawn.width) / 2, y: (card.height - drawn.height) / 2,
            width: drawn.width, height: drawn.height
        ))
        guard let made = context.makeImage(),
              let output = CGImageDestinationCreateWithURL(
                  destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil
              )
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(output, made, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    }
}

extension WallpaperEntry {
    /// A static wallpaper of the person's own: a picture they added, kept in a
    /// folder of its own in `Pictures` (`OwnStatics`).
    public var isOwnPicture: Bool { OwnStatics.isPicturePath(file, id: id) }
}
