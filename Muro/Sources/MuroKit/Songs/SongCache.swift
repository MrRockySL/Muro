import Foundation
import simd

/// Where Match the Song keeps what it made: a looping video and a picture of
/// its first frame for each set of colours, and a short list of which song
/// had which colours, so a song heard again needs neither its cover nor the
/// internet.
///
/// In Caches, because every file here can be made again. Kept to
/// `maxVideos` sets (about 5 MB each), the ones used longest ago going
/// first, so a long evening of music never grows it past about 200 MB.
public struct SongCache: Sendable {
    public let folder: URL
    public var maxVideos: Int

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Muro", isDirectory: true)
            .appendingPathComponent("Songs", isDirectory: true)
    }

    public init(folder: URL = SongCache.defaultFolder, maxVideos: Int = 40) {
        self.folder = folder
        self.maxVideos = maxVideos
    }

    public func video(for key: String) -> URL { folder.appendingPathComponent("\(key).mov") }
    public func still(for key: String) -> URL { folder.appendingPathComponent("\(key).jpg") }

    /// The quick video of a set (`SongQuickWindow`), shown only while its
    /// full loop is being made, starting at the loop's frame `firstFrame`.
    /// In a folder of its own, which `prune` does not count, and taken away
    /// once the loop has taken its place (`removeQuickVideos`). Its name
    /// differs from the loop's as well as its folder: the engine tells a
    /// song's videos apart by name. Each starts where the screens were, so
    /// that is in its name too: one made again later is a new video.
    public func quickVideo(for key: String, from firstFrame: Int) -> URL {
        folder.appendingPathComponent(Self.quickFolder, isDirectory: true)
            .appendingPathComponent("\(key)-quick-\(firstFrame).mov")
    }

    /// Where the quick videos are, which the engine knows them by.
    static let quickFolder = "Quick"

    /// `quick` is the name of a quick video of the loop named `full`, the
    /// two the engine blends between quickly, since they show the same.
    public static func isQuickVideo(named quick: String, of full: String) -> Bool {
        guard full.hasSuffix(".mov") else { return false }
        return quick.hasPrefix(String(full.dropLast(4)) + "-quick-")
    }

    /// `name` is a video of the set `key`: its loop, or a quick video of it.
    /// The engine knows by it that a video takes over from the song's
    /// picture on the screens (`SongPicture`).
    public static func isVideo(named name: String, of key: String) -> Bool {
        name == "\(key).mov" || isQuickVideo(named: name, of: "\(key).mov")
    }

    /// Takes away every quick video but those of the set `keeping`. One
    /// still being written is left to its maker.
    public func removeQuickVideos(keeping: String? = nil) {
        let manager = FileManager.default
        let quickFolder = folder.appendingPathComponent(Self.quickFolder, isDirectory: true)
        guard let names = try? manager.contentsOfDirectory(at: quickFolder, includingPropertiesForKeys: nil)
        else { return }
        for url in names {
            let name = url.lastPathComponent
            guard !name.hasPrefix(".making-") else { continue }
            if let keeping, Self.isQuickVideo(named: name, of: "\(keeping).mov") { continue }
            try? manager.removeItem(at: url)
        }
    }

    /// What a Muro that quit in the middle of making left: quick videos, and
    /// files it was still writing, which nothing would ever take away. Only
    /// at launch, when nothing is being made.
    public func removeLeftovers() {
        let manager = FileManager.default
        try? manager.removeItem(at: folder.appendingPathComponent(Self.quickFolder, isDirectory: true))
        guard let names = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return }
        for url in names where url.lastPathComponent.hasPrefix(".making-") {
            try? manager.removeItem(at: url)
        }
    }

    /// Both files of a set are there.
    public func has(_ key: String) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: video(for: key).path) && manager.fileExists(atPath: still(for: key).path)
    }

    /// Marks a set as just used, for `prune`.
    public func touch(_ key: String) {
        let now = Date()
        for url in [video(for: key), still(for: key)] {
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        }
    }

    /// Takes the sets used longest ago away until `maxVideos` are left, and
    /// the pictures without a video: a song skipped before its video was made
    /// leaves one. `keeping` are never taken: the set on screen, and one
    /// being made.
    public func prune(keeping: Set<String>) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ) else { return }
        let videos = names.filter { $0.pathExtension == "mov" }
        let made = Set(videos.map { $0.deletingPathExtension().lastPathComponent })
        for url in names where url.pathExtension == "jpg" {
            let key = url.deletingPathExtension().lastPathComponent
            if !made.contains(key), !keeping.contains(key) { try? manager.removeItem(at: url) }
        }
        guard videos.count > maxVideos else { return }
        func used(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        let oldestFirst = videos.sorted { used($0) < used($1) }
        var left = videos.count
        for url in oldestFirst where left > maxVideos {
            let key = url.deletingPathExtension().lastPathComponent
            guard !keeping.contains(key) else { continue }
            try? manager.removeItem(at: url)
            try? manager.removeItem(at: still(for: key))
            left -= 1
        }
    }

    /// How much room the sets take.
    public func sizeOnDisk() -> Int64 {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        return names.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: - Which song had which colours

    /// One song's colours, rounded, and when it was last heard.
    struct Remembered: Codable {
        var colours: [Float]
        var heard: Date
    }

    /// At most this many songs are remembered, the ones heard longest ago
    /// going first.
    static let maxSongs = 600

    private var listURL: URL { folder.appendingPathComponent("songs.json") }

    private func loadList() -> [String: Remembered] {
        guard let data = try? Data(contentsOf: listURL),
              let list = try? JSONDecoder().decode([String: Remembered].self, from: data)
        else { return [:] }
        return list
    }

    /// The colours a song had last time, or nil for one never heard here.
    public func colours(forSong identity: String) -> [SIMD3<Float>]? {
        guard let remembered = loadList()[identity], remembered.colours.count == 48 else { return nil }
        let values = remembered.colours
        return (0..<16).map { SIMD3(values[$0 * 3], values[$0 * 3 + 1], values[$0 * 3 + 2]) }
    }

    /// Remembers a song's colours.
    public func remember(_ colours: [SIMD3<Float>], forSong identity: String) {
        guard colours.count == 16 else { return }
        var list = loadList()
        let flat = colours.flatMap { [$0.x, $0.y, $0.z] }.map { ($0 * 10_000).rounded() / 10_000 }
        list[identity] = Remembered(colours: flat, heard: Date())
        if list.count > Self.maxSongs {
            let oldest = list.sorted { $0.value.heard < $1.value.heard }.prefix(list.count - Self.maxSongs)
            for (key, _) in oldest { list[key] = nil }
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: listURL, options: .atomic) }
    }

    /// Everything here goes, for a Clear in Settings.
    public func clear() {
        try? FileManager.default.removeItem(at: folder)
    }
}
