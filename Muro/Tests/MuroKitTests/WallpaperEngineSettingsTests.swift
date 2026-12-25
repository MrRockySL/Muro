import XCTest
@testable import MuroKit

/// Issue #83: a page made for Wallpaper Engine is told its settings.
final class WallpaperEngineSettingsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("muro engine \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    /// The commas at the end of the lists are how some of these files come.
    private let project = #"""
    {"file": "index.html", "type": "web", "general": {"properties": {
        "schemecolor": {"order": 0, "text": "ui_browse_properties_scheme_color", "type": "color", "value": "1 0.5 0"},
        "speed": {"min": 1, "max": 10, "type": "slider", "value": 2.5},
        "stars": {"type": "bool", "value": true},
        "size": {"type": "combo", "value": "2", "options": [{"label": "Small", "value": "1"}, {"label": "Big", "value": "2"},]},
        "picture": {"type": "file", "value": "my sky.png"},
        "other": {"type": "file", "value": "../private.png"},
        "none": {"type": "file", "value": ""},
    }}}
    """#

    func testAPageIsToldItsSettingsAndItsPauses() throws {
        try write(project, to: "project.json")
        try write("x", to: "my sky.png")
        try write("""
        <html><body><script>
        window.told = [];
        window.wallpaperPropertyListener = {
          applyGeneralProperties: p => told.push('general ' + p.fps + ' ' + p.language),
          applyUserProperties: p => told.push([p.schemecolor.value, p.speed.value, p.stars.value, p.size.value,
            p.size.options[1].label, decodeURIComponent(p.picture.value).split('/').pop(), p.picture.value.includes(' '),
            p.picture.value[0] !== '/', p.other.value === '', p.none.value === ''].join('|')),
          setPaused: paused => told.push('paused ' + paused)
        };
        </script></body></html>
        """, to: "index.html")

        let page = InteractivePage(
            index: folder.appendingPathComponent("index.html"), frame: CGRect(x: 0, y: 0, width: 100, height: 100)
        )
        defer { page.close() }
        page.setPaused(true)
        page.load()
        var told: [String] = []
        let deadline = Date().addingTimeInterval(20)
        while told.count < 3, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            page.view.evaluateJavaScript("window.told") { value, _ in told = value as? [String] ?? told }
        }
        let language = try XCTUnwrap(told.first?.split(separator: " ").last)
        XCTAssertEqual(told, [
            "general 60 \(language)",
            "1 0.5 0|2.5|true|2|Big|my sky.png|false|true|true|true",
            "paused true"
        ])
    }

    /// JSON has no such number, but the reading allows it, and writing it back
    /// stops the app.
    func testANumberThatIsNoneIsLeftOut() throws {
        try write(
            #"{"type": "web", "general": {"properties": {"speed": {"value": NaN}, "size": {"value": 7}}}}"#,
            to: "project.json"
        )
        let script = try XCTUnwrap(WallpaperEngineSettings.script(folder: folder, language: .english))
        XCTAssertFalse(script.contains("speed"))
        XCTAssertTrue(script.contains("size"))
    }

    func testOnlyAWallpaperEnginePageHasSettings() throws {
        XCTAssertNil(WallpaperEngineSettings.script(folder: folder, language: .english))
        try write(#"{"name": "site", "type": "module"}"#, to: "project.json")
        XCTAssertNil(WallpaperEngineSettings.script(folder: folder, language: .english))
        // One with nothing to change is still told the language.
        try write(#"{"type": "Web"}"#, to: "project.json")
        XCTAssertEqual(
            WallpaperEngineSettings.script(folder: folder, language: .simplifiedChinese)?.contains("zh-chs"), true
        )
    }
}
