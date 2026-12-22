import XCTest
@testable import MuroKit

/// The list of versions Sparkle reads (6.4).
final class AppcastTests: XCTestCase {
    private let release = Appcast.Release(
        version: "6.4",
        build: "222",
        minimumSystemVersion: "14.0",
        downloadURL: URL(string: "https://github.com/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg")!,
        length: 67_803_510,
        edSignature: "a1b2+c3/d4==",
        releaseNotesURL: URL(string: "https://github.com/MrRockySL/Muro/releases/tag/v6.4")!,
        published: Date(timeIntervalSince1970: 0)
    )

    func testTheFeedCarriesWhatSparkleReads() throws {
        let document = try XMLDocument(xmlString: Appcast.xml(for: release))
        let root = try XCTUnwrap(document.rootElement())
        XCTAssertEqual(root.name, "rss")
        XCTAssertEqual(root.namespace(forPrefix: "sparkle")?.stringValue,
                       "http://www.andymatuschak.org/xml-namespaces/sparkle")
        let items = root.elements(forName: "channel").first?.elements(forName: "item") ?? []
        XCTAssertEqual(items.count, 1, "only the newest release")
        let item = try XCTUnwrap(items.first)
        func text(_ name: String) -> String? { item.elements(forName: name).first?.stringValue }
        XCTAssertEqual(text("title"), "Muro 6.4")
        XCTAssertEqual(text("sparkle:version"), "222")
        XCTAssertEqual(text("sparkle:shortVersionString"), "6.4")
        XCTAssertEqual(text("sparkle:minimumSystemVersion"), "14.0")
        XCTAssertEqual(text("link"), "https://github.com/MrRockySL/Muro/releases/tag/v6.4")
        XCTAssertEqual(text("pubDate"), "Thu, 01 Jan 1970 00:00:00 +0000")
        let enclosure = try XCTUnwrap(item.elements(forName: "enclosure").first)
        XCTAssertEqual(enclosure.attribute(forName: "url")?.stringValue,
                       "https://github.com/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg")
        XCTAssertEqual(enclosure.attribute(forName: "length")?.stringValue, "67803510")
        XCTAssertEqual(enclosure.attribute(forName: "sparkle:edSignature")?.stringValue, "a1b2+c3/d4==")
    }

    func testTextIsEscaped() throws {
        var odd = release
        odd.version = "6.4 <test> & \"more\""
        let xml = Appcast.xml(for: odd)
        XCTAssertFalse(xml.contains("<test>"))
        let document = try XMLDocument(xmlString: xml)
        let item = document.rootElement()?.elements(forName: "channel").first?.elements(forName: "item").first
        XCTAssertEqual(item?.elements(forName: "sparkle:shortVersionString").first?.stringValue,
                       "6.4 <test> & \"more\"")
    }

    func testDownloadOpensOnlyMurosOwnReleases() {
        let dmg = URL(string: "https://github.com/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg")!
        XCTAssertEqual(Appcast.trustedDownload(dmg), dmg)
        let elsewhere = [
            "https://cdn.murowallpaper.com/updates-test/Muro-6.5.dmg",
            "https://evil.example/Muro-6.4.dmg",
            "http://github.com/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg",
            "https://github.com/someone/Muro/releases/download/v6.4/Muro-6.4.dmg",
            "https://github.com/MrRockySL/Muro/releases/download/../../../someone/x/releases/download/v1/a.dmg",
            "https://github.com:8443/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg",
            "https://user@github.com/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg",
            "https://github.com.evil.example/MrRockySL/Muro/releases/download/v6.4/Muro-6.4.dmg",
        ].map { URL(string: $0)! }
        for url in elsewhere {
            XCTAssertEqual(Appcast.trustedDownload(url), Appcast.releasesPage, url.absoluteString)
        }
        XCTAssertEqual(Appcast.trustedDownload(nil), Appcast.releasesPage)
    }
}
