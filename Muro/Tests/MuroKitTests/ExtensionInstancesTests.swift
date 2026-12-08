import XCTest
@testable import MuroKit

final class ExtensionInstancesTests: XCTestCase {
    /// Two accounts, each with its own, read from `ps` as macOS prints it. A
    /// command that only names the extension is not one.
    func testEachAccountsOwnIsFound() {
        let ps = """
          501  2530 /Applications/Muro.app/Contents/Extensions/MuroWallpaperExtension.appex/Contents/MacOS/MuroWallpaperExtension
          502  1276 /Applications/Muro.app/Contents/Extensions/MuroWallpaperExtension.appex/Contents/MacOS/MuroWallpaperExtension
          501   862 /Applications/Muro.app/Contents/MacOS/Muro
          501  2469 /usr/bin/pluginkit
          501   900 /Users/a b/My Apps/Muro.app/Contents/Extensions/MuroWallpaperExtension.appex/Contents/MacOS/MuroWallpaperExtension
        """
        let found = ExtensionInstance.parse(ps)
        XCTAssertEqual(found.map(\.pid), [2530, 1276, 900])
        XCTAssertEqual(found.map(\.uid), [501, 502, 501])
        XCTAssertTrue(found[2].executable.hasPrefix("/Users/a b/My Apps/"))
        XCTAssertTrue(ExtensionInstance.parse("").isEmpty)
    }
}
