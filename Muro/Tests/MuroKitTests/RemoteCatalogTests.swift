import XCTest
@testable import MuroKit

/// catalog.json is fetched from the network and is the one file that reaches
/// every installed copy of Muro at once, so decoding it must never be brittle.
final class RemoteCatalogTests: XCTestCase {
    private func decode(_ json: String) throws -> RemoteCatalog {
        try RemoteCatalog.makeDecoder().decode(RemoteCatalog.self, from: Data(json.utf8))
    }

    private func entryJSON(
        id: String,
        preview: Bool = true,
        published: Bool = true
    ) -> String {
        """
        {
          "id": "\(id)", "title": "Test", "category": "Nature",
          "width": 3840, "height": 2160, "fps": 30, "duration": 29.97,
          "sizeBytes": 41792484,
          "video": "https://example.com/masters/\(id).mov",
          "thumbnail": "https://example.com/thumbs/\(id).jpg"
          \(preview ? ", \"preview720\": \"https://example.com/p720/\(id).mov\"" : "")
          \(published ? ", \"publishedAt\": \"2026-08-03T10:00:00Z\"" : "")
        }
        """
    }

    func testDecodesAFullEntry() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "abc"))]}
        """)
        XCTAssertEqual(catalog.wallpapers.count, 1)
        let entry = catalog.wallpapers[0]
        XCTAssertEqual(entry.id, "abc")
        XCTAssertEqual(entry.width, 3840)
        XCTAssertNotNil(entry.preview720)
        XCTAssertNotNil(entry.publishedAt)
    }

    /// Catalogs published before these fields existed are still live for old
    /// installs, and 33 of the 99 entries have no publishedAt today.
    func testDecodesAnEntryMissingTheOptionalFields() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "abc", preview: false, published: false))]}
        """)
        XCTAssertNil(catalog.wallpapers[0].preview720)
        XCTAssertNil(catalog.wallpapers[0].publishedAt)
    }

    /// A duplicate id used to crash the app at launch, for everyone, until a
    /// new catalog was published. Decoding must simply hand both over.
    func testDuplicateIDsDecodeWithoutCrashing() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "same")), \(entryJSON(id: "same"))]}
        """)
        XCTAssertEqual(catalog.wallpapers.count, 2)
    }

    /// The lookup the app builds from that list, which is where the crash was.
    func testBuildingALookupFromDuplicateIDsKeepsTheFirst() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "same")), \(entryJSON(id: "same"))]}
        """)
        var first = catalog.wallpapers[0]
        first.title = "First"
        var second = catalog.wallpapers[1]
        second.title = "Second"
        let byID = Dictionary(
            [first, second].map { ($0.id, $0) },
            uniquingKeysWith: { earlier, _ in earlier }
        )
        XCTAssertEqual(byID.count, 1)
        XCTAssertEqual(byID["same"]?.title, "First")
    }

    /// The app decodes and muro-publish encodes, from different targets, so
    /// the date format has to survive a round trip.
    func testPublishedAtSurvivesARoundTrip() throws {
        let original = try decode("{\"wallpapers\": [\(entryJSON(id: "abc"))]}")
        let data = try RemoteCatalog.makeEncoder().encode(original)
        let again = try RemoteCatalog.makeDecoder().decode(RemoteCatalog.self, from: data)
        XCTAssertEqual(again.wallpapers[0].publishedAt, original.wallpapers[0].publishedAt)
        XCTAssertEqual(again.wallpapers[0].preview720, original.wallpapers[0].preview720)
    }

    func testMalformedJSONThrowsRatherThanCrashing() {
        XCTAssertThrowsError(try decode("{\"wallpapers\": \"not an array\"}"))
    }

    // MARK: - Shared by

    /// The person who shared a live wallpaper with Muro reaches the app with
    /// it; nearly every entry has none.
    func testSharedByDecodesAndIsAbsentByDefault() throws {
        let shared = entryJSON(id: "tree").replacingOccurrences(
            of: "\"title\": \"Test\"", with: "\"title\": \"Test\", \"sharedBy\": \"thoong\""
        )
        let catalog = try decode("{\"wallpapers\": [\(shared), \(entryJSON(id: "plain"))]}")
        XCTAssertEqual(catalog.wallpapers[0].sharedBy, "thoong")
        XCTAssertEqual(catalog.wallpapers[0].sharedByName, "thoong")
        XCTAssertNil(catalog.wallpapers[1].sharedBy)
        XCTAssertNil(catalog.wallpapers[1].sharedByName)
    }

    /// A blank name is no name: no empty "Shared by" tag.
    func testABlankSharedByIsNoName() throws {
        var entry = try decode("{\"wallpapers\": [\(entryJSON(id: "a"))]}").wallpapers[0]
        entry.sharedBy = "  \n"
        XCTAssertNil(entry.sharedByName)
        entry.sharedBy = " Fireball "
        XCTAssertEqual(entry.sharedByName, "Fireball")
    }

    /// muro-publish writes the whole catalog again on every drop, so the name
    /// has to survive a round trip, and an entry without one must not grow an
    /// empty key (the other 1,000 entries stay byte for byte as they were).
    func testSharedBySurvivesARoundTripAndIsLeftOutWhenNil() throws {
        var catalog = try decode("{\"wallpapers\": [\(entryJSON(id: "a")), \(entryJSON(id: "b"))]}")
        catalog.wallpapers[0].sharedBy = "Fireball"
        let data = try RemoteCatalog.makeEncoder().encode(catalog)
        let again = try RemoteCatalog.makeDecoder().decode(RemoteCatalog.self, from: data)
        XCTAssertEqual(again.wallpapers[0].sharedBy, "Fireball")
        XCTAssertNil(again.wallpapers[1].sharedBy)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "sharedBy").count - 1, 1)
    }

    /// A library entry carries the name from muro-import to muro-publish, and
    /// a library.json written before the field existed still reads.
    func testALibraryEntryKeepsSharedByAndOldLibrariesStillRead() throws {
        let entry = WallpaperEntry(
            id: "x", title: "Tree", category: "Christmas", file: "Masters/x.mov",
            thumbnail: "Thumbnails/x.jpg", width: 3840, height: 2160, fps: 30,
            duration: 13.5, sizeBytes: 1, sharedBy: "thoong"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let again = try decoder.decode(WallpaperEntry.self, from: encoder.encode(entry))
        XCTAssertEqual(again.sharedBy, "thoong")

        var old = try JSONSerialization.jsonObject(with: encoder.encode(entry)) as! [String: Any]
        old.removeValue(forKey: "sharedBy")
        let read = try decoder.decode(WallpaperEntry.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(read.sharedBy)
    }

    // MARK: - AI-generated

    private func marked(_ id: String, _ value: String) -> String {
        entryJSON(id: id).replacingOccurrences(
            of: "\"title\": \"Test\"", with: "\"title\": \"Test\", \"aiGenerated\": \(value)"
        )
    }

    /// Missing is every entry published before the field existed, and stays
    /// apart from false: nobody has said is not the same as "it is not".
    func testAIGeneratedDecodesMissingTrueAndFalse() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "a")), \(marked("b", "true")), \(marked("c", "false"))]}
        """)
        XCTAssertNil(catalog.wallpapers[0].aiGenerated)
        XCTAssertEqual(catalog.wallpapers[1].aiGenerated, true)
        XCTAssertEqual(catalog.wallpapers[2].aiGenerated, false)
    }

    /// muro-publish writes the whole catalog again on every drop: a mark made
    /// by hand has to survive it, and the other entries must not grow a key.
    func testAIGeneratedSurvivesARoundTripAndIsLeftOutWhenNil() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "a")), \(marked("b", "true")), \(marked("c", "false"))]}
        """)
        let data = try RemoteCatalog.makeEncoder().encode(catalog)
        let again = try RemoteCatalog.makeDecoder().decode(RemoteCatalog.self, from: data)
        XCTAssertEqual(again.wallpapers.map(\.aiGenerated), [nil, true, false])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "aiGenerated").count - 1, 2)
    }

    /// A download keeps the mark, and a library.json written before the field
    /// existed still reads.
    func testALibraryEntryKeepsAIGeneratedAndOldLibrariesStillRead() throws {
        let entry = keptEntry(aiGenerated: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let again = try decoder.decode(WallpaperEntry.self, from: encoder.encode(entry))
        XCTAssertEqual(again.aiGenerated, true)

        var old = try JSONSerialization.jsonObject(with: encoder.encode(entry)) as! [String: Any]
        old.removeValue(forKey: "aiGenerated")
        let read = try decoder.decode(WallpaperEntry.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(read.aiGenerated)
    }

    /// Only true marks a wallpaper. The catalog's word wins while it is there,
    /// so a mark taken back goes from a download too, and what the download
    /// kept speaks when the catalog cannot be reached.
    func testOnlyTrueMarksAndTheCatalogWins() throws {
        let catalog = try decode("""
        {"wallpapers": [\(entryJSON(id: "a")), \(marked("b", "true")), \(marked("c", "false"))]}
        """).wallpapers
        XCTAssertEqual(catalog.map { AIGenerated.isMarked(catalog: $0, kept: nil) }, [false, true, false])
        XCTAssertTrue(AIGenerated.isMarked(catalog: nil, kept: keptEntry(aiGenerated: true)))
        XCTAssertFalse(AIGenerated.isMarked(catalog: nil, kept: keptEntry(aiGenerated: nil)))
        XCTAssertFalse(AIGenerated.isMarked(catalog: nil, kept: nil))
        XCTAssertFalse(AIGenerated.isMarked(catalog: catalog[0], kept: keptEntry(aiGenerated: true)))
        XCTAssertTrue(AIGenerated.isMarked(catalog: catalog[1], kept: keptEntry(aiGenerated: nil)))
    }

    /// Explore shows no AI filter while nothing is marked, which is the whole
    /// catalog until the first mark is made. False is not a mark.
    func testTheAIFilterShowsOnlyOnceSomethingIsMarked() throws {
        func offers(_ entries: String...) throws -> Bool {
            let list = try decode("{\"wallpapers\": [\(entries.joined(separator: ","))]}").wallpapers
            return AIGenerated.offersFilter(marks: list.map { AIGenerated.isMarked(catalog: $0, kept: nil) })
        }
        XCTAssertFalse(try offers())
        XCTAssertFalse(try offers(entryJSON(id: "a"), entryJSON(id: "b")))
        XCTAssertFalse(try offers(entryJSON(id: "a"), marked("b", "false")))
        XCTAssertTrue(try offers(entryJSON(id: "a"), marked("b", "true")))
    }

    private func keptEntry(aiGenerated: Bool?) -> WallpaperEntry {
        WallpaperEntry(
            id: "x", title: "Tree", category: "Nature", file: "Masters/x.mov",
            thumbnail: "Thumbnails/x.jpg", width: 3840, height: 2160, fps: 30,
            duration: 13.5, sizeBytes: 1, aiGenerated: aiGenerated
        )
    }

    // MARK: - Why the catalog did not arrive
    //
    // A user reported an empty Explore as "how can I view the explore
    // section". The catalog was live and correct; his machine could not reach
    // it, and the app had no way to say so because every failure was swallowed
    // and answered with "Nothing matches that". These pin the three answers
    // apart.

    /// A static host answers a rate limit or a missing key with an HTML page,
    /// so the body decodes as garbage. Classifying on the body alone is what
    /// made a throttled CDN look like a badly filtered page, and it is why the
    /// status code is checked before the decoder ever sees the bytes.
    func testAnHTMLErrorPageIsNotMistakenForAnEmptyCatalog() {
        let html = Data("<!doctype html><html><title>Not Found</title></html>".utf8)
        XCTAssertThrowsError(
            try RemoteCatalog.makeDecoder().decode(RemoteCatalog.self, from: html)
        ) { error in
            XCTAssertEqual(CatalogError.classify(error), .unreadable)
        }
    }

    func testOfflineIsReportedAsUnreachable() {
        XCTAssertEqual(
            CatalogError.classify(URLError(.notConnectedToInternet)), .unreachable
        )
    }

    /// A blocked or unresolvable host is the shape a DNS filter, a VPN or a
    /// company network takes.
    func testABlockedHostIsReportedAsUnreachable() {
        for code in [URLError.cannotFindHost, .timedOut, .networkConnectionLost,
                     .secureConnectionFailed, .cannotConnectToHost] {
            XCTAssertEqual(CatalogError.classify(URLError(code)), .unreachable)
        }
    }

    func testAServerErrorKeepsItsStatusCode() {
        let rateLimited = CatalogError.server(status: 429)
        XCTAssertEqual(CatalogError.classify(rateLimited), rateLimited)
        XCTAssertTrue(rateLimited.detail.contains("429"))
    }

    /// Anything unrecognised has to land on unreachable: that sends someone to
    /// look at their connection rather than at filters that were never the
    /// problem.
    func testAnUnknownErrorFallsBackToUnreachable() {
        struct Odd: Error {}
        XCTAssertEqual(CatalogError.classify(Odd()), .unreachable)
    }

    /// Every case has to be sayable out loud, and the project does not put
    /// em-dashes in front of users.
    func testEveryCaseHasCopyAPersonCanRead() {
        for problem in [CatalogError.unreachable, .server(status: 503), .unreadable] {
            XCTAssertFalse(problem.title.isEmpty)
            XCTAssertFalse(problem.detail.isEmpty)
            XCTAssertFalse(problem.title.contains("—"), "em-dash in \(problem)")
            XCTAssertFalse(problem.detail.contains("—"), "em-dash in \(problem)")
            // Never the old message, which blamed the filters for a network
            // failure.
            XCTAssertFalse(problem.detail.lowercased().contains("category"))
        }
    }
}
