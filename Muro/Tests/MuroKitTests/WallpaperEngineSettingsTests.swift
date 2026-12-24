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
        WallpaperEngineSettings.forget(folder.lastPathComponent)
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

    // MARK: - What the person can change

    private func settings(_ properties: String, _ localization: String = "{}", _ language: MuroLanguage = .english) throws
        -> [WallpaperEngineSettings.Setting] {
        try write(
            #"{"type": "web", "general": {"properties": \#(properties), "localization": \#(localization)}}"#,
            to: "project.json"
        )
        return WallpaperEngineSettings.settings(in: folder, language: language)
    }

    func testSettingsAreReadInTheirMakersOrder() throws {
        let settings = try settings(#"""
        {"late": {"type": "bool", "value": true, "order": 100}, "b": {"type": "bool", "value": false, "index": 2},
         "a": {"type": "bool", "value": true, "index": 10}, "tint": {"type": "color", "value": "1 0.5 0", "order": 0},
         "no_order": {"type": "textinput", "value": "hi"},
         "speed": {"type": "slider", "value": 5, "min": 1, "max": 10, "order": 3},
         "fine": {"type": "slider", "value": 0.5, "min": 0, "max": 1, "order": 4, "fraction": true, "precision": 1},
         "size": {"type": "combo", "value": "2", "order": 5,
                  "options": [{"label": "Small", "value": "1"}, {"label": "<b>Big</b><br/>one", "value": "2"}]},
         "group": {"type": "group", "order": 1}, "line": {"type": "text", "text": "Hi", "order": 2},
         "picture": {"type": "file", "value": "", "order": 2}, "new": {"type": "hologram", "value": 1, "order": 2}}
        """#)
        XCTAssertEqual(settings.map(\.id), ["tint", "speed", "fine", "size", "late", "b", "a", "no_order"])
        XCTAssertEqual(settings.last?.title, "No order")
        guard case .slider(1...10, step: 1) = settings[1].kind else { return XCTFail("\(settings[1].kind)") }
        guard case .slider(0...1, step: 0.1) = settings[2].kind else { return XCTFail("\(settings[2].kind)") }
        guard case .choice(let sizes) = settings[3].kind else { return XCTFail("\(settings[3].kind)") }
        XCTAssertEqual(sizes.map(\.title), ["Small", "Big one"])
        XCTAssertEqual(sizes.map(\.value), [.text("1"), .text("2")])
    }

    func testNamesAreTranslated() throws {
        let properties = #"""
        {"schemecolor": {"type": "color", "value": "0 0 0", "text": "ui_browse_properties_scheme_color", "order": 1},
         "stars": {"type": "bool", "value": true, "text": "ui_stars", "order": 2},
         "clouds": {"type": "bool", "value": true, "text": "user_clouds", "order": 3},
         "star_speed": {"type": "bool", "value": true, "text": "ui_unknown", "order": 4},
         "plain": {"type": "bool", "value": true, "text": "Rain <b>&amp;</b> snow<br>1 < 2", "order": 5},
         "mode": {"type": "combo", "value": "x", "order": 6,
                  "options": [{"label": "ui_stars", "value": "x"}, {"label": "ui_unknown", "value": "slow_one"}]}}
        """#
        let words = #"{"en-us": {"ui_stars": "Stars", "user_clouds": "Clouds"}, "fr-fr": {"ui_stars": "Étoiles", "user_clouds": 3}}"#
        let french = try settings(properties, words, .french)
        XCTAssertEqual(french.map(\.title), [L("Theme Color"), "Étoiles", "Clouds", "Star speed", "Rain & snow 1 < 2", "Mode"])
        guard case .choice(let choices)? = french.last?.kind else { return XCTFail("not a list") }
        XCTAssertEqual(choices.map(\.title), ["Étoiles", "Slow one"])
        XCTAssertEqual(try settings(properties, words, .german)[1].title, "Stars")
        XCTAssertEqual(try settings(properties, "[1]", .german)[1].title, "Stars")
    }

    /// The file comes from the internet and can hold anything.
    func testAFileThatMakesNoSenseIsHarmless() throws {
        let odd = try settings(#"""
        {"nan": {"type": "slider", "value": NaN, "min": 0, "max": 1}, "endless": {"type": "slider", "value": 1, "max": Infinity},
         "list": [1], "number": 3, "nothing": null, "no type": {"value": 1}, "odd type": {"type": 4, "value": 1},
         "bool": {"type": "bool", "value": "true"}, "color": {"type": "color", "value": "1 nan 0"},
         "short": {"type": "color", "value": "1 1"}, "empty": {"type": "combo", "value": "1", "options": []},
         "no list": {"type": "combo", "value": "1", "options": {"a": 1}}, "text": {"type": "textinput", "value": {"a": 1}},
         "flat": {"type": "slider", "value": 1, "min": 1, "max": 1},
         "wide": {"type": "slider", "value": 1, "min": -1.7e308, "max": 1.7e308},
         "1": {"type": "slider", "value": 5000, "min": 10, "max": -10, "step": -4, "order": 1},
         "2": {"type": "slider", "value": 0, "min": "low", "step": 1e-300, "text": 7, "order": 2},
         "3": {"type": "slider", "value": 0, "max": 1.7e308, "step": 1e300, "precision": 1e300, "order": 3},
         "4": {"type": "color", "value": "7 -1 0.5", "order": 4}}
        """#)
        XCTAssertEqual(odd.map(\.id), ["1", "2", "3", "4"])
        for setting in odd {
            guard case .slider(let range, let step) = setting.kind else { continue }
            XCTAssertGreaterThan(step, 0)
            XCTAssertLessThanOrEqual(step, range.upperBound - range.lowerBound)
            for value in [-Double.greatestFiniteMagnitude, range.lowerBound, 0.3, range.upperBound, .greatestFiniteMagnitude] {
                XCTAssertTrue(range.contains(WallpaperEngineSettings.snapped(value, in: range, step: step)), setting.id)
            }
        }
        guard case .slider(-10...10, step: 1)? = odd.first?.kind else { return XCTFail("\(odd[0].kind)") }
        XCTAssertEqual(WallpaperEngineSettings.rgb("7 -1 0.5"), [1, 0, 0.5])
        // The page is still told what can be told, and Muro is still there.
        let script = try XCTUnwrap(WallpaperEngineSettings.script(folder: folder, language: .english))
        XCTAssertTrue(script.contains("no list"))
        XCTAssertFalse(script.contains("endless"))

        let many = (0..<5000).map { #""s\#($0)": {"type": "bool", "value": true}"# }.joined(separator: ",")
        XCTAssertEqual(try settings("{\(many)}").count, WallpaperEngineSettings.mostShown)
        let options = (0..<5000).map { #"{"label": "\#($0)", "value": "\#($0)"}"# }.joined(separator: ",")
        guard case .choice(let choices)? = try settings(#"{"c": {"type": "combo", "value": "1", "options": [\#(options)]}}"#)
            .first?.kind else { return XCTFail("not a list") }
        XCTAssertEqual(choices.count, WallpaperEngineSettings.mostShown)

        // Not a file of its own, or far too large for one.
        let file = folder.appendingPathComponent("project.json")
        try write(#"{"type": "web"}"# + String(repeating: " ", count: 4_000_000), to: "project.json")
        XCTAssertNil(WallpaperEngineSettings.script(folder: folder, language: .english))
        try FileManager.default.removeItem(at: file)
        try write(project, to: "elsewhere.json")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: folder.appendingPathComponent("elsewhere.json"))
        XCTAssertTrue(WallpaperEngineSettings.settings(in: folder).isEmpty)
    }

    func testASliderStopsAtItsSteps() {
        XCTAssertEqual(WallpaperEngineSettings.snapped(0.31, in: 0...1, step: 0.1), 0.3)
        XCTAssertEqual(WallpaperEngineSettings.snapped(7.4, in: 1...10, step: 2), 7)
        XCTAssertEqual(WallpaperEngineSettings.snapped(12, in: 1...10, step: 2), 10)
        XCTAssertEqual(WallpaperEngineSettings.color(red: 1, green: 0.5, blue: 1.0 / 3), .text("1 0.5 0.3333"))
    }

    /// Only what was changed goes to a page that is open, and all of it to one
    /// that opens later. Putting it back leaves nothing behind.
    func testAPageIsToldWhatThePersonChanges() throws {
        try write(project, to: "project.json")
        try write("""
        <html><body><script>
        window.told = [];
        window.wallpaperPropertyListener = {
          applyGeneralProperties: p => told.push('general'),
          applyUserProperties: p => told.push(Object.keys(p).sort().map(k => k + ' ' + JSON.stringify(p[k].value)
            + ' ' + p[k].type).join('|'))
        };
        </script></body></html>
        """, to: "index.html")
        let settings = WallpaperEngineSettings.settings(in: folder)
        XCTAssertEqual(settings.map(\.id), ["schemecolor", "size", "speed", "stars"])

        func open() -> InteractivePage {
            let page = InteractivePage(
                index: folder.appendingPathComponent("index.html"), frame: CGRect(x: 0, y: 0, width: 100, height: 100)
            )
            page.load()
            return page
        }
        func told(_ count: Int, _ page: InteractivePage) -> [String] {
            var told: [String] = []
            let deadline = Date().addingTimeInterval(20)
            while told.count < count, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                page.view.evaluateJavaScript("window.told") { value, _ in told = value as? [String] ?? told }
            }
            return told
        }

        let page = open()
        defer { page.close() }
        XCTAssertEqual(told(2, page).first, "general")
        WallpaperEngineSettings.save(["speed": .number(4)], for: settings, in: folder)
        XCTAssertEqual(told(3, page).dropFirst(2), ["speed 4 slider"])
        // Said again, or about another wallpaper, it tells the page nothing.
        WallpaperEngineSettings.save(["speed": .number(4)], for: settings, in: folder)
        let other = folder.deletingLastPathComponent().appendingPathComponent("other \(UUID().uuidString)")
        defer { WallpaperEngineSettings.forget(other.lastPathComponent) }
        WallpaperEngineSettings.save(["speed": .number(9)], for: settings, in: other)
        WallpaperEngineSettings.save(["speed": .number(4), "stars": .flag(false)], for: settings, in: folder)
        XCTAssertEqual(told(4, page).dropFirst(3), ["stars false bool"])

        let later = open()
        defer { later.close() }
        XCTAssertEqual(told(2, later).last,
                       #"none "" file|other "" file|picture "" file|schemecolor "1 0.5 0" color|"#
                           + #"size "2" combo|speed 4 slider|stars false bool"#)

        WallpaperEngineSettings.save([:], for: settings, in: folder)
        XCTAssertEqual(told(5, page).last, "speed 2.5 slider|stars true bool")
        XCTAssertTrue(WallpaperEngineSettings.changes(in: folder).isEmpty)
    }

    func testDeletingTheWallpaperForgetsWhatWasChanged() throws {
        try write(project, to: "project.json")
        let settings = WallpaperEngineSettings.settings(in: folder)
        WallpaperEngineSettings.save(["stars": .flag(false)], for: settings, in: folder)
        XCTAssertEqual(WallpaperEngineSettings.changes(in: folder), ["stars": .flag(false)])
        try LibraryWriter.delete(ids: [folder.lastPathComponent], root: folder)
        XCTAssertTrue(WallpaperEngineSettings.changes(in: folder).isEmpty)
    }
}
