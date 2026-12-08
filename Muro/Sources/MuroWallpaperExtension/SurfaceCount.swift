import Foundation

/// How many surfaces this extension is drawing, for the app.
///
/// Running is not the same as drawing the lock screen. When macOS ends the
/// extension and the screen saver starts next, macOS starts it again for the
/// screen saver alone, and the lock screen's surfaces stay dead: black, with
/// the extension up and well (seen on a real Mac, 2026-12-08). The app reads
/// this to know whether the lock screen is really there.
struct SurfaceCount: Codable, Equatable {
    var pid: Int32
    /// Surfaces macOS shows as the desktop and the lock screen.
    var lockScreen: Int
    var screenSaver: Int

    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("surfaces.json")
    }

    private static let queue = DispatchQueue(label: "com.mrrockysl.muro.surface-count", qos: .utility)
    nonisolated(unsafe) private static var written: SurfaceCount?

    /// Written only when it changed, which is when macOS adds or takes away a
    /// surface.
    static func record(_ wallpapers: [ActiveWallpaper]) {
        let count = SurfaceCount(
            pid: getpid(),
            lockScreen: wallpapers.filter(\.drawsStill).count,
            screenSaver: wallpapers.filter(\.isScreenSaverSurface).count
        )
        queue.async {
            guard count != written, let data = try? JSONEncoder().encode(count) else { return }
            try? data.write(to: url, options: .atomic)
            written = count
        }
    }
}
