import Foundation

/// Day and night live wallpapers (owner, 2026-12-16, akki's idea): one scene
/// made twice by its creator, once by day and once by night. Muro plays the
/// day one in the day hours and the night one in the night hours, by itself,
/// on the desktop, the lock screen and the screen saver.
///
/// On the server, beside catalog.json:
///
///     daynight.json                                   the list (`List`)
///     daynight/<pair id>/<day|night>/<version>/<file> each one's files
///
/// A Muro that does not know them never reads the list, and catalog.json
/// carries none of them, so an older Muro sees nothing of them.
///
/// Each of the two is a live wallpaper of its own, with its own id
/// (`id(pair:part:)`) and its own master, 720p preview and card picture, so it
/// is downloaded, set and played exactly like any other live wallpaper, at the
/// same low CPU. What makes them a pair is only this list: Explore shows the
/// day one for both, Download and Set Wallpaper take both, and Muro puts the
/// other one up wherever one of them is showing when the day or the night
/// starts.
public enum HostedDayNight {
    /// The name of the list on the server and of its copy in the library.
    public static let listName = "daynight.json"
    /// Every day and night live wallpaper's id starts with this.
    public static let idPrefix = "daynight-"
    /// The folder on the server their files live in.
    public static let serverFolder = "daynight"
    /// Explore's section for them, after Colors, and the Library's kind.
    /// Not a category: every pair keeps its own. Shown as "Day and Night".
    public static let section = "Day and Night"
    /// The file names inside each one's folder on the server.
    public static let masterName = "master.mov"
    public static let previewName = "p720.mov"
    public static let thumbnailName = "thumb.jpg"
    public static let largestMaster: Int64 = 1024 * 1024 * 1024
    public static let largestPreview: Int64 = 40 * 1024 * 1024
    public static let largestThumbnail: Int64 = 5 * 1024 * 1024

    /// Which of the two a live wallpaper is.
    public enum Part: String, Codable, CaseIterable, Sendable {
        case day, night

        /// The other one.
        public var other: Part { self == .day ? .night : .day }
    }

    /// The list on the server.
    public struct List: Codable, Equatable {
        public var wallpapers: [Pair]

        public init(wallpapers: [Pair] = []) {
            self.wallpapers = wallpapers
        }

        private enum CodingKeys: String, CodingKey { case wallpapers }

        /// One entry this Muro cannot read is left out, never the whole list.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            var items = try container.nestedUnkeyedContainer(forKey: .wallpapers)
            var read: [Pair] = []
            while !items.isAtEnd {
                if let pair = try? items.decode(Pair.self) {
                    read.append(pair)
                } else {
                    _ = try? items.decode(Skipped.self)
                }
            }
            wallpapers = read
        }

        private struct Skipped: Decodable {}
    }

    /// One scene, by day and by night.
    public struct Pair: Codable, Equatable {
        /// Lower case, like a catalog id. The two live wallpapers' ids are
        /// made from it (`id(pair:part:)`).
        public var id: String
        public var title: String
        /// One of the catalog's categories, which Explore files it under too.
        public var category: String
        /// Pinned to the front of the Day and Night section, lowest first.
        public var order: Int?
        /// The day it was first published, `yyyy-MM-dd`.
        public var added: String
        public var day: Version
        public var night: Version

        public init(
            id: String, title: String, category: String, order: Int?, added: String,
            day: Version, night: Version
        ) {
            self.id = id
            self.title = title
            self.category = category
            self.order = order
            self.added = added
            self.day = day
            self.night = night
        }

        public func version(_ part: Part) -> Version { part == .day ? day : night }
    }

    /// One of the two live wallpapers of a pair.
    public struct Version: Codable, Equatable {
        /// Changes whenever any of its files does (`version(master:preview:thumbnail:)`).
        public var version: String
        public var width: Int
        public var height: Int
        public var fps: Double
        public var duration: Double
        public var master: HostedInteractive.File
        public var preview: HostedInteractive.File
        public var thumbnail: HostedInteractive.File

        public init(
            version: String, width: Int, height: Int, fps: Double, duration: Double,
            master: HostedInteractive.File, preview: HostedInteractive.File,
            thumbnail: HostedInteractive.File
        ) {
            self.version = version
            self.width = width
            self.height = height
            self.fps = fps
            self.duration = duration
            self.master = master
            self.preview = preview
            self.thumbnail = thumbnail
        }
    }

    // MARK: - Ids

    /// One of the two live wallpapers' id: "daynight-day-<pair id>".
    public static func id(pair: String, part: Part) -> String {
        "\(idPrefix)\(part.rawValue)-\(pair)"
    }

    public static func isDayNight(_ id: String) -> Bool { parse(id) != nil }

    /// Which of the two an id is, and its pair's id.
    public static func parse(_ id: String) -> (part: Part, pair: String)? {
        guard id.hasPrefix(idPrefix) else { return nil }
        let rest = id.dropFirst(idPrefix.count)
        guard let dash = rest.firstIndex(of: "-"),
              let part = Part(rawValue: String(rest[..<dash]))
        else { return nil }
        let pair = String(rest[rest.index(after: dash)...])
        guard isSafePairID(pair) else { return nil }
        return (part, pair)
    }

    /// The other one of the pair this id is in.
    public static func partner(of id: String) -> String? {
        guard let (part, pair) = parse(id) else { return nil }
        return Self.id(pair: pair, part: part.other)
    }

    /// The id a heart on this one is kept and counted under. A pair is one
    /// card, so it has one heart, its day one's, whichever of the two is on
    /// the page (2026-12-23). Any other id is its own.
    public static func heartID(for id: String) -> String {
        guard let pair = parse(id)?.pair else { return id }
        return Self.id(pair: pair, part: .day)
    }

    // MARK: - What the list may say

    public static func isSafePairID(_ id: String) -> Bool {
        (1...64).contains(id.count)
            && id.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
            && id.first != "-" && id.last != "-"
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) }
    }

    private static func isSafeFile(_ file: HostedInteractive.File, name: String, largest: Int64) -> Bool {
        file.path == name && (1...largest).contains(file.size) && isSHA256(file.sha256)
    }

    private static func isSafeText(_ text: String, longest: Int) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= longest
    }

    public static func isUsable(_ version: Version) -> Bool {
        HostedInteractive.isSafeVersion(version.version)
            && (1...16384).contains(version.width) && (1...16384).contains(version.height)
            && version.fps > 0 && version.fps <= 240
            && version.duration > 0 && version.duration <= 3600
            && isSafeFile(version.master, name: masterName, largest: largestMaster)
            && isSafeFile(version.preview, name: previewName, largest: largestPreview)
            && isSafeFile(version.thumbnail, name: thumbnailName, largest: largestThumbnail)
    }

    /// Whether Muro will offer this pair at all. One of the two it cannot use
    /// takes the pair out, so a day never shows without its night.
    public static func isUsable(_ pair: Pair) -> Bool {
        isSafePairID(pair.id) && isSafeText(pair.title, longest: 80) && isSafeText(pair.category, longest: 40)
            && pair.added.count == 10
            && isUsable(pair.day) && isUsable(pair.night)
    }

    /// A version: the start of a SHA-256 over its files' names, sizes and
    /// SHA-256s, so a change to any of them gives a new one.
    public static func version(
        master: HostedInteractive.File, preview: HostedInteractive.File, thumbnail: HostedInteractive.File
    ) -> String {
        HostedInteractive.version(of: [master, preview, thumbnail])
    }

    /// The Day and Night section's order: the pinned ones first, lowest
    /// `order` first, then everything else newest first.
    public static func sorted(_ pairs: [Pair]) -> [Pair] {
        pairs.sorted { a, b in
            switch (a.order, b.order) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                if a.added != b.added { return a.added > b.added }
                return a.id < b.id
            }
        }
    }

    // MARK: - Where things are

    /// The list sits beside catalog.json on the same server.
    public static func listURL(catalogURL: URL) -> URL {
        catalogURL.deletingLastPathComponent().appendingPathComponent(listName)
    }

    /// Where one of a pair's files is on the server whose list is at `base`
    /// (the folder the list is in).
    public static func fileURL(
        base: URL, pair: String, part: Part, version: Version, file: HostedInteractive.File
    ) -> URL {
        base.appendingPathComponent(serverFolder, isDirectory: true)
            .appendingPathComponent(pair, isDirectory: true)
            .appendingPathComponent(part.rawValue, isDirectory: true)
            .appendingPathComponent(version.version, isDirectory: true)
            .appendingPathComponent(file.path)
    }

    // MARK: - Fetching

    /// The list, always from the network, never from a cache. A server with
    /// no list yet answers an empty one.
    public static func fetchList(from url: URL) async throws -> List {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 { return List() }
            guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        }
        return try JSONDecoder().decode(List.self, from: data)
    }

    /// The last list read, kept beside library.json.
    public static func saveLocalList(_ list: List, root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(list).write(to: root.appendingPathComponent(listName), options: .atomic)
    }

    /// The list `saveLocalList` kept, so they show offline too.
    public static func loadLocalList(root: URL) -> List? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(listName)) else { return nil }
        return try? JSONDecoder().decode(List.self, from: data)
    }

    // MARK: - As live wallpapers

    /// One of the two in the shape of a catalog entry, so it is downloaded,
    /// listed and set like any live wallpaper.
    public static func catalogEntry(for pair: Pair, part: Part, base: URL) -> CatalogEntry {
        let days = ISO8601DateFormatter()
        days.formatOptions = [.withFullDate]
        let version = pair.version(part)
        return CatalogEntry(
            id: id(pair: pair.id, part: part),
            title: pair.title,
            category: pair.category,
            width: version.width, height: version.height,
            fps: version.fps, duration: version.duration,
            sizeBytes: version.master.size,
            video: fileURL(base: base, pair: pair.id, part: part, version: version, file: version.master),
            thumbnail: fileURL(base: base, pair: pair.id, part: part, version: version, file: version.thumbnail),
            preview720: fileURL(base: base, pair: pair.id, part: part, version: version, file: version.preview),
            publishedAt: days.date(from: pair.added)
        )
    }

    /// Both live wallpapers of every usable pair, day first, as catalog
    /// entries, in the section's order.
    public static func catalogEntries(list: List, base: URL) -> [CatalogEntry] {
        var out: [CatalogEntry] = []
        var seen = Set<String>()
        for pair in sorted(list.wallpapers) where isUsable(pair) && seen.insert(pair.id).inserted {
            for part in Part.allCases {
                out.append(catalogEntry(for: pair, part: part, base: base))
            }
        }
        return out
    }

    // MARK: - Light and Dark

    /// The one for the Mac's own look, when that decides and not the hours
    /// (2026-12-24): the day one in Light, the night one in Dark.
    public static func part(isDark: Bool) -> Part { isDark ? .night : .day }

    // MARK: - The hours

    /// When the day starts and when the night starts, as minutes after
    /// midnight (owner, 2026-12-16: people choose them; 6:00 AM and 6:00 PM
    /// unless they do). The day runs from its start to the night's start,
    /// across midnight when it starts later than the night.
    public struct Hours: Equatable, Sendable {
        public var dayStarts: Int
        public var nightStarts: Int

        public static let standard = Hours(dayStarts: 6 * 60, nightStarts: 18 * 60)

        public init(dayStarts: Int, nightStarts: Int) {
            self.dayStarts = Self.clamped(dayStarts)
            self.nightStarts = Self.clamped(nightStarts)
        }

        private static func clamped(_ minute: Int) -> Int {
            ((minute % 1440) + 1440) % 1440
        }

        /// Which of the two is showing at this minute of the day. Both times
        /// the same means it is always day.
        public func part(atMinute minute: Int) -> Part {
            let m = Self.clamped(minute)
            if dayStarts == nightStarts { return .day }
            if dayStarts < nightStarts {
                return (dayStarts..<nightStarts).contains(m) ? .day : .night
            }
            return (nightStarts..<dayStarts).contains(m) ? .night : .day
        }

        /// Which of the two is showing at this moment, on this calendar.
        public func part(at date: Date, calendar: Calendar = .current) -> Part {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return part(atMinute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }

        /// A time typed in Settings, to the minute, or nil when it is the
        /// other one's time, which would leave no night.
        public func typed(day: Bool, minute: Int) -> Hours? {
            let minute = Self.clamped(minute)
            guard minute != (day ? nightStarts : dayStarts) else { return nil }
            return day
                ? Hours(dayStarts: minute, nightStarts: nightStarts)
                : Hours(dayStarts: dayStarts, nightStarts: minute)
        }

        /// Settings' arrows: the next half hour later or earlier, so 6:02
        /// goes up to 6:30 and down to 6:00. Never onto the other time, which
        /// would make it day all the time: it steps over it.
        public func stepped(day: Bool, up: Bool) -> Hours {
            func next(_ minute: Int) -> Int {
                up ? (minute / 30 + 1) * 30 : (minute % 30 == 0 ? minute - 30 : minute / 30 * 30)
            }
            let other = day ? nightStarts : dayStarts
            var target = Self.clamped(next(day ? dayStarts : nightStarts))
            if target == other { target = Self.clamped(next(target)) }
            return day
                ? Hours(dayStarts: target, nightStarts: nightStarts)
                : Hours(dayStarts: dayStarts, nightStarts: target)
        }

        /// The first moment after `date` when one of the two starts. Nil when
        /// it never changes.
        public func nextChange(after date: Date, calendar: Calendar = .current) -> Date? {
            guard dayStarts != nightStarts else { return nil }
            var best: Date?
            for minute in [dayStarts, nightStarts] {
                let match = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
                guard let next = calendar.nextDate(
                    after: date, matching: match, matchingPolicy: .nextTime, direction: .forward
                ) else { continue }
                if best == nil || next < best! { best = next }
            }
            return best
        }
    }
}

extension WallpaperEntry {
    /// One of a day and night pair (`HostedDayNight`).
    public var isDayNight: Bool { HostedDayNight.isDayNight(id) }
}
