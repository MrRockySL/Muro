import XCTest
@testable import MuroKit

/// What an interactive wallpaper's page can reach, asked of a real page.
final class InteractivePageTests: XCTestCase {
    /// Loads a page with these files beside it, and gives back `window.found`
    /// once it holds an answer for every one of `asked`.
    private func found(_ asked: [String], script: String, files: [String: Data]) throws -> [String: String] {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("muro-page-\(UUID().uuidString)", isDirectory: true)
        let folder = home.appendingPathComponent("My Page", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("private".utf8).write(to: home.appendingPathComponent("private.txt"))
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }
        let index = folder.appendingPathComponent("index.html")
        try Data("<html><body><script>window.found = {};\(script)</script></body></html>".utf8).write(to: index)

        let page = InteractivePage(index: index, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        defer { page.close() }
        page.load()
        var answers: [String: String] = [:]
        let deadline = Date().addingTimeInterval(20)
        while !asked.allSatisfy({ answers[$0] != nil }), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            page.view.evaluateJavaScript("window.found") { value, _ in
                answers = value as? [String: String] ?? answers
            }
        }
        return answers
    }

    func testAPageUsesItsOwnFilesAndNothingElse() throws {
        let picture = try XCTUnwrap(Data(base64Encoded: """
        iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==
        """))
        let answers = try found(["data", "module", "picture", "above", "system", "internet"], script: """
        const read = (name, url) => fetch(url).then(r => r.text())
            .then(text => { found[name] = text; }, () => { found[name] = 'refused'; });
        read('data', 'data.json');
        read('above', '../private.txt');
        read('system', '/etc/hosts');
        read('internet', 'https://example.com/');
        const module = document.createElement('script');
        module.type = 'module'; module.src = 'part.js';
        module.onerror = () => { found.module = 'refused'; };
        document.body.append(module);
        const image = new Image();
        image.onload = () => {
            const pen = document.createElement('canvas').getContext('2d');
            pen.drawImage(image, 0, 0);
            try { pen.getImageData(0, 0, 1, 1); found.picture = 'read'; } catch (e) { found.picture = 'refused'; }
        };
        image.src = 'dot.png';
        """, files: [
            "data.json": Data("[1]".utf8), "part.js": Data("found.module = 'ran';".utf8), "dot.png": picture
        ])
        XCTAssertEqual(answers, [
            "data": "[1]", "module": "ran", "picture": "read",
            "above": "refused", "system": "refused", "internet": "refused"
        ])
    }
}
