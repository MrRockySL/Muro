import Foundation

/// A song's words for the Lyrics and Verse looks, from LRCLIB (lrclib.net), a
/// free lyrics database many music apps use, with no account and no key.
/// What leaves the Mac is the song's name, artist, album and length
/// (`SECURITY.md`). Asked only while a look with words is chosen somewhere,
/// or the Looks panel is open.
///
/// LRCLIB has each line's time for most songs, and for some each word's
/// (`lyricsfile`). Where only the lines are timed, a line's words share the
/// time it is sung, longer words a little more of it, as the approved demo
/// did.
public enum SongLyrics {
    /// LRCLIB asks every app to say who it is.
    public static func userAgent(version: String) -> String {
        "Muro/\(version) (https://github.com/MrRockySL/Muro)"
    }

    public static func getURL(title: String, artist: String, album: String, duration: Double) -> URL? {
        var parts = URLComponents(string: "https://lrclib.net/api/get")!
        parts.queryItems = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        return parts.url
    }

    public static func searchURL(title: String, artist: String) -> URL? {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title),
        ]
        return parts.url
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: configuration)
    }()

    private static func json(_ url: URL, agent: String) async -> Any? {
        var request = URLRequest(url: url)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// The song's words, or why there are none. Nil when LRCLIB could not be
    /// reached at all, which is not the same as no words: it is asked again
    /// next time.
    ///
    /// `sameLength` takes only words made for a recording as long as this
    /// one. A song's video can have an intro the song has not, and its words
    /// would light up at the wrong time.
    public static func find(
        title: String, artist: String, album: String, duration: Double?, agent: String, sameLength: Bool = false
    ) async -> SongWords? {
        var candidates: [[String: Any]] = []
        var reached = false
        if let duration, duration > 0,
           let url = getURL(title: title, artist: artist, album: album, duration: duration) {
            if let entry = await json(url, agent: agent) as? [String: Any] { candidates.append(entry) }
        }
        if let url = searchURL(title: title, artist: artist),
           let list = await json(url, agent: agent) as? [[String: Any]] {
            reached = true
            candidates += list
        }
        if !candidates.isEmpty { reached = true }
        guard reached else { return nil }
        return best(of: sameLength ? candidates.filter { isAsLong($0, as: duration) } : candidates, album: album, duration: duration)
    }

    static func isAsLong(_ entry: [String: Any], as duration: Double?) -> Bool {
        guard let duration, let length = number(entry["duration"]) else { return false }
        return abs(length - duration) <= 3
    }

    /// Word timing first, then the right album, then the right length.
    static func best(of candidates: [[String: Any]], album: String, duration: Double?) -> SongWords {
        func score(_ entry: [String: Any]) -> Double {
            guard entry["syncedLyrics"] is String || entry["lyricsfile"] is String else { return -1 }
            var points = 0.0
            if (entry["hasWordSync"] as? Bool) == true { points += 3 }
            if !album.isEmpty, let name = entry["albumName"] as? String,
               name.lowercased() == album.lowercased() { points += 1 }
            if let duration, let length = number(entry["duration"]), abs(length - duration) <= 3 { points += 1.5 }
            return points
        }
        if let entry = candidates.filter({ score($0) >= 0 }).max(by: { score($0) < score($1) }),
           let words = parse(entry) {
            return words
        }
        if candidates.contains(where: { ($0["instrumental"] as? Bool) == true }) { return .instrumental }
        return .missing
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text)
        default: return nil
        }
    }

    public static func parse(_ entry: [String: Any]) -> SongWords? {
        let duration = number(entry["duration"]) ?? 0
        var lines: [SongLyricLine] = []
        if let file = entry["lyricsfile"] as? String { lines = parseFile(file) }
        if lines.isEmpty, let lrc = entry["syncedLyrics"] as? String { lines = parseLRC(lrc) }
        guard !lines.isEmpty else { return nil }
        let wordTimed = lines.contains { !$0.words.isEmpty }
        return SongWords(
            kind: .found,
            lines: lines.map { $0.words.isEmpty ? spread($0) : $0 },
            wordTimed: wordTimed,
            duration: max(duration, (lines.last?.end ?? 0) + 5)
        )
    }

    /// LRCLIB's lyrics file: lines with a start and an end, and words when
    /// each one is timed.
    public static func parseFile(_ text: String) -> [SongLyricLine] {
        var lines: [SongLyricLine] = []
        var inLines = false
        var lineText: String?
        var lineStart = 0.0, lineEnd = 0.0
        var words: [SongLyricWord] = []
        var wordText: String?
        var wordStart = 0.0, wordEnd = 0.0
        func endWord() {
            if let word = wordText { words.append(SongLyricWord(text: word, start: wordStart, end: wordEnd)) }
            wordText = nil
        }
        func endLine() {
            endWord()
            if let line = lineText {
                lines.append(SongLyricLine(text: line, start: lineStart, end: lineEnd, words: words))
            }
            lineText = nil
            words = []
        }
        func seconds(_ value: Substring) -> Double {
            (Double(value.trimmingCharacters(in: .whitespaces)) ?? 0) / 1000
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if raw.hasPrefix("lines:") { inLines = true; continue }
            guard inLines else { continue }
            if raw.hasPrefix("- text:") {
                endLine()
                lineText = unquote(raw.dropFirst(7))
                lineStart = 0
                lineEnd = 0
            } else if raw.hasPrefix("  start_ms:") {
                lineStart = seconds(raw.dropFirst(11))
            } else if raw.hasPrefix("  end_ms:") {
                lineEnd = seconds(raw.dropFirst(9))
            } else if raw.hasPrefix("  - text:") {
                endWord()
                wordText = unquote(raw.dropFirst(9))
                wordStart = 0
                wordEnd = 0
            } else if raw.hasPrefix("    start_ms:") {
                wordStart = seconds(raw.dropFirst(13))
            } else if raw.hasPrefix("    end_ms:") {
                wordEnd = seconds(raw.dropFirst(11))
            } else if let first = raw.first, first != " ", first != "-" {
                endLine()
                inLines = false
            }
        }
        endLine()
        return lines
    }

    static func unquote(_ value: Substring) -> String {
        let text = value.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("\""),
           let decoded = (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)) as? String {
            return decoded
        }
        if text.count >= 2, text.hasPrefix("'"), text.hasSuffix("'") {
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return text
    }

    /// Timed lines: `[mm:ss.xx] words`. A line with several times is sung
    /// once at each.
    public static func parseLRC(_ text: String) -> [SongLyricLine] {
        var stamps: [(Double, String)] = []
        for raw in text.split(separator: "\n") {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let inside = rest[rest.index(after: rest.startIndex) ..< close]
                let parts = inside.split(separator: ":")
                guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { break }
                times.append(minutes * 60 + seconds)
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for time in times { stamps.append((time, words)) }
        }
        stamps.sort { $0.0 < $1.0 }
        return stamps.enumerated().map { index, item in
            SongLyricLine(
                text: item.1, start: item.0,
                end: index + 1 < stamps.count ? stamps[index + 1].0 : item.0 + 5,
                words: []
            )
        }
    }

    /// A line without word timing: its words share the time it is sung,
    /// longer words a little more of it.
    public static func spread(_ line: SongLyricLine) -> SongLyricLine {
        let parts = line.text.split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return line }
        let span = min(line.end - line.start, max(1.2, Double(parts.count) * 0.42))
        let weights = parts.map { Double($0.count) + 1.5 }
        let total = weights.reduce(0, +)
        var at = line.start
        var words: [SongLyricWord] = []
        for (index, part) in parts.enumerated() {
            let length = span * weights[index] / total
            words.append(SongLyricWord(
                text: index == parts.count - 1 ? part : part + " ", start: at, end: at + length
            ))
            at += length
        }
        return SongLyricLine(text: line.text, start: line.start, end: line.end, words: words)
    }
}

// MARK: - Where the words of each look go

extension SongLyricsLayout {
    /// The Lyrics look: the cover on the left, the words beside it, the two
    /// together in the middle of the screen (below the clock on the lock
    /// screen). The demo's numbers.
    public static func lyrics(aspect: Double, variant: SongLookVariant) -> SongLyricsLayout {
        let top = Double(variant.top)
        let tall = 1 - top
        let cover = tall * 0.34
        let gap = aspect * 0.05
        let wide = aspect * 0.5
        let left = (aspect - (cover + gap + wide)) / 2
        let high = tall * 0.8
        return SongLyricsLayout(
            x: (left + cover + gap) / aspect, y: top + tall / 2 - high / 2,
            width: wide / aspect, height: high, size: 0.042, leading: true, aspect: aspect
        )
    }

    /// The Verse look: the words alone, big, across the middle.
    public static func verse(aspect: Double, variant: SongLookVariant) -> SongLyricsLayout {
        let top = Double(variant.top)
        let tall = 1 - top
        let high = tall * 0.78
        return SongLyricsLayout(
            x: 0.07, y: top + tall * 0.47 - high / 2,
            width: 0.86, height: high, size: 0.05, leading: false, aspect: aspect
        )
    }

    public static func of(_ look: SongLook, aspect: Double, variant: SongLookVariant) -> SongLyricsLayout? {
        switch look {
        case .lyrics: return lyrics(aspect: aspect, variant: variant)
        case .verse: return verse(aspect: aspect, variant: variant)
        default: return nil
        }
    }
}

// MARK: - Kept on the Mac

/// Each song's words, once found, so a song heard again needs no internet.
/// A song with none is asked about again after a week, in case someone added
/// them. In Caches, like everything of Match the Song.
public struct SongLyricsCache: Sendable {
    public let folder: URL

    public init(folder: URL = SongCache.defaultFolder.appendingPathComponent("Lyrics", isDirectory: true)) {
        self.folder = folder
    }

    private struct Kept: Codable {
        var words: SongWords
        var saved: Date
    }

    private func file(_ identity: String) -> URL {
        folder.appendingPathComponent(SongCovers.fileName(identity) + ".json")
    }

    public func words(for identity: String, now: Date = Date()) -> SongWords? {
        guard let data = try? Data(contentsOf: file(identity)),
              let kept = try? JSONDecoder().decode(Kept.self, from: data)
        else { return nil }
        if kept.words.kind != .found, now.timeIntervalSince(kept.saved) > 7 * 24 * 3600 { return nil }
        return kept.words
    }

    public func save(_ words: SongWords, for identity: String, now: Date = Date()) {
        guard words.kind != .finding else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Kept(words: words, saved: now)) {
            try? data.write(to: file(identity), options: .atomic)
        }
        prune()
    }

    /// The 400 songs heard most recently are kept.
    private func prune() {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ), files.count > 400 else { return }
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        for url in files.sorted(by: { date($0) < date($1) }).prefix(files.count - 400) {
            try? manager.removeItem(at: url)
        }
    }
}

// MARK: - On Muro's own windows

/// The words over a song's video on Muro's own windows: what they are, where
/// they go, and how far into the song it is.
public struct SongLyricsOverlay: Equatable, Sendable {
    public var words: SongWords
    /// Where the words go over the main screen's video.
    public var layout: SongLyricsLayout
    /// Where they go over the video of each other screen shape, made for
    /// screens of a different shape than the main one.
    public var shapes: [SongLookSize: SongLyricsLayout]
    public var clock: SongClock?
    public var finding: String
    public var missing: String

    public init(
        words: SongWords, layout: SongLyricsLayout, shapes: [SongLookSize: SongLyricsLayout] = [:],
        clock: SongClock?, finding: String, missing: String
    ) {
        self.words = words
        self.layout = layout
        self.shapes = shapes
        self.clock = clock
        self.finding = finding
        self.missing = missing
    }

    /// The same words placed for a screen playing the video made for
    /// `shape`.
    public func placed(for shape: SongLookSize?) -> SongLyricsOverlay {
        guard let shape, let layout = shapes[shape] else { return self }
        var placed = self
        placed.layout = layout
        return placed
    }
}
