import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MuroKit

/// Static wallpapers of the person's own: a picture added in the Library is
/// kept as it is, gets a card, and is shown like Muro's own statics, while
/// staying apart from them.
final class OwnStaticsTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        base = manager.temporaryDirectory.appendingPathComponent("muro-own-statics-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("Library", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? manager.removeItem(at: base)
    }

    /// A picture of `width` by `height` in two colours.
    static func makePicture(named name: String, width: Int, height: Int, in folder: URL) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        let image = try XCTUnwrap(context.makeImage())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        let type = url.pathExtension.lowercased() == "png" ? UTType.png : UTType.jpeg
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func pixelSize(_ url: URL) -> CGSize? {
        StaticStill.pixelSize(of: url)
    }

    // MARK: -

    func testAPictureBecomesAStaticWallpaperOfTheirOwn() throws {
        let source = try Self.makePicture(named: "Beach Sunset.png", width: 3000, height: 2000,
                                          in: base.appendingPathComponent("Downloads"))
        let print = OwnStatics.fingerprint(of: source)
        let entry = try OwnStatics.importPicture(source: source, root: root, sourceFingerprint: print)

        XCTAssertTrue(entry.id.hasPrefix("static-own-"))
        XCTAssertTrue(entry.isStatic, "shown like any static")
        XCTAssertTrue(entry.isOwnPicture)
        XCTAssertTrue(OwnStatics.isOwnID(entry.id))
        XCTAssertEqual(entry.title, "Beach Sunset")
        XCTAssertEqual(entry.category, importedVideoCategory, "carries the Imported tag")
        XCTAssertEqual(entry.width, 3000)
        XCTAssertEqual(entry.height, 2000)
        XCTAssertEqual(entry.fps, 0)
        XCTAssertEqual(entry.duration, 0)
        XCTAssertEqual(entry.sourceFingerprint, print)
        XCTAssertEqual(entry.file, "Pictures/\(entry.id)/picture.png")
        XCTAssertEqual(entry.thumbnail, "Thumbnails/\(entry.id).jpg")

        // The picture is kept byte for byte.
        let kept = root.appendingPathComponent(entry.file)
        XCTAssertEqual(try Data(contentsOf: kept), try Data(contentsOf: source))
        XCTAssertEqual(entry.sizeBytes, Int64(try Data(contentsOf: source).count))
        // Its card is the size of the cards of Muro's own statics.
        XCTAssertEqual(pixelSize(root.appendingPathComponent(entry.thumbnail)), CGSize(width: 1280, height: 720))

        XCTAssertEqual(LibraryManifest.load(root: root).wallpapers.map(\.id), [entry.id])
        // Its folder goes with it, the still video made in it included.
        XCTAssertEqual(entry.relativeFiles, ["Pictures/\(entry.id)", entry.thumbnail])
        XCTAssertEqual(HostedStatics.stillVideoFile(for: entry, root: root).path,
                       root.appendingPathComponent("Pictures/\(entry.id)/still.mov").path)
        // Never taken for one of Muro's own statics, and synced as theirs.
        XCTAssertFalse(HostedStatics.downloadedIDs(root: root).contains(entry.id))
        XCTAssertFalse(HostedStatics.libraryEntries(root: root).contains { $0.id == entry.id })
        XCTAssertTrue(SyncOwnFiles.isOwn(entry))
    }

    func testTheCardIsFilledAndCutFromTheMiddle() throws {
        // A tall picture: the card is filled edge to edge, never boxed in black.
        let source = try Self.makePicture(named: "Tall.jpg", width: 900, height: 2400,
                                          in: base.appendingPathComponent("Downloads"))
        let entry = try OwnStatics.importPicture(source: source, root: root)
        let card = root.appendingPathComponent(entry.thumbnail)
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(card as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(image.width, 1280)
        XCTAssertEqual(image.height, 720)
        // Draw it small and read its corners: none is black.
        var pixels = [UInt8](repeating: 0, count: 16 * 9 * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: 16, height: 9, bitsPerComponent: 8, bytesPerRow: 16 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 9))
        for (x, y) in [(0, 0), (15, 0), (0, 8), (15, 8)] {
            let i = (y * 16 + x) * 4
            XCTAssertGreaterThan(Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]), 60, "corner \(x),\(y)")
        }
    }

    func testDeletingTakesTheWholeFolder() throws {
        let source = try Self.makePicture(named: "Lake.jpg", width: 1600, height: 900,
                                          in: base.appendingPathComponent("Downloads"))
        let entry = try OwnStatics.importPicture(source: source, root: root)
        // The still video the lock screen made beside it.
        try Data([1, 2, 3]).write(to: HostedStatics.stillVideoFile(for: entry, root: root))

        let left = try LibraryWriter.delete(ids: [entry.id], root: root)
        XCTAssertTrue(left.wallpapers.isEmpty)
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("Pictures/\(entry.id)").path))
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent(entry.thumbnail).path))
    }

    func testTheSamePictureIsKnownAgain() throws {
        let folder = base.appendingPathComponent("Downloads")
        let one = try Self.makePicture(named: "One.png", width: 400, height: 300, in: folder)
        let copy = folder.appendingPathComponent("One copy.png")
        try manager.copyItem(at: one, to: copy)
        let other = try Self.makePicture(named: "Other.png", width: 500, height: 300, in: folder)

        let print = try XCTUnwrap(OwnStatics.fingerprint(of: one))
        XCTAssertTrue(print.hasPrefix("picture-"))
        XCTAssertEqual(OwnStatics.fingerprint(of: copy), print)
        XCTAssertNotEqual(OwnStatics.fingerprint(of: other), print)
    }

    func testWhatIsNotAPictureIsTurnedAwayAndLeavesNothing() throws {
        let fake = base.appendingPathComponent("Downloads/Not really.jpg")
        try manager.createDirectory(at: fake.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("just some words".utf8).write(to: fake)

        XCTAssertThrowsError(try OwnStatics.importPicture(source: fake, root: root)) { error in
            XCTAssertEqual(error as? OwnStatics.ImportError, .unreadable)
        }
        XCTAssertTrue(LibraryManifest.load(root: root).wallpapers.isEmpty)
        for folder in ["Pictures", "Thumbnails"] {
            let names = (try? manager.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? []
            XCTAssertTrue(names.isEmpty, "\(folder): \(names)")
        }
    }

    func testOnlyPictureTypesAreTaken() {
        for name in ["a.jpg", "a.JPEG", "a.png", "a.heic", "a.HEIF", "a.tiff", "a.tif", "a.webp"] {
            XCTAssertTrue(OwnStatics.canImport(URL(fileURLWithPath: "/x/\(name)")), name)
        }
        for name in ["a.gif", "a.mov", "a.mp4", "a.html", "a.saver", "a"] {
            XCTAssertFalse(OwnStatics.canImport(URL(fileURLWithPath: "/x/\(name)")), name)
        }
    }

    func testOnlyItsOwnFolderHoldsItsPicture() {
        let id = "static-own-1b2c3d4e-0000-4000-8000-000000000001"
        XCTAssertTrue(OwnStatics.isPicturePath("Pictures/\(id)/picture.jpg", id: id))
        XCTAssertTrue(OwnStatics.isPicturePath("Pictures/\(id)/picture.heic", id: id))
        XCTAssertFalse(OwnStatics.isPicturePath("Pictures/\(id)/still.mov", id: id))
        XCTAssertFalse(OwnStatics.isPicturePath("Pictures/\(id)/.picture.jpg", id: id))
        XCTAssertFalse(OwnStatics.isPicturePath("Pictures/\(id)/more/picture.jpg", id: id))
        XCTAssertFalse(OwnStatics.isPicturePath("Pictures/\(id)/../picture.jpg", id: id))
        XCTAssertFalse(OwnStatics.isPicturePath("Pictures/other/picture.jpg", id: id))
        XCTAssertFalse(OwnStatics.isPicturePath("Masters/\(id)/picture.jpg", id: id))
        // One of Muro's own statics is never one of the person's.
        let hosted = "static-7fb25bf2-4fad-4411-ae4a-0f049dc55672"
        XCTAssertFalse(OwnStatics.isOwnID(hosted))
        XCTAssertTrue(HostedStatics.isStatic(hosted))
        XCTAssertFalse(OwnStatics.isPicturePath("Pictures/\(hosted)/picture.jpg", id: hosted))
    }
}
