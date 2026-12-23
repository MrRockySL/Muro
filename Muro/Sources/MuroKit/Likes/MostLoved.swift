import Foundation

/// Most Loved (owner, 2026-12-09): the hearts everyone gives, counted on
/// Muro's own server and read back as one small list.
///
///     POST https://likes.murowallpaper.com/v1/hearts    what one Muro sends
///     https://cdn.murowallpaper.com/likes.json           the counts, every 5 minutes
///
/// A Muro sends a random id it made for itself and the ids of the wallpapers
/// it hearts or stops hearting: no name, no address, nothing else, and never
/// one of the person's own videos or Apple's. The server keeps one heart per
/// id and wallpaper, and its list carries only wallpapers that are in Muro's
/// own lists, so a made-up id never reaches anyone.
///
/// Home's row ranks by every heart ever given ("all", the owner's choice).
/// The server can switch the list to the last seven days ("week") without an
/// app update; the row then ranks by those, and every number stays the
/// all-time one.
public enum MostLoved {
    /// Where hearts are sent.
    public static let serverURL = URL(string: "https://likes.murowallpaper.com")!
    public static let listName = "likes.json"

    /// Home's row: the twenty most loved, shown once three have hearts.
    public static let rowSize = 20
    public static let rowMinimum = 3

    /// The list beside catalog.json.
    public static func listURL(catalogURL: URL) -> URL {
        catalogURL.deletingLastPathComponent().appendingPathComponent(listName)
    }

    public enum Rank: String, Codable, Sendable {
        case all, week
    }

    /// The counts, as the server last wrote them.
    public struct List: Codable, Equatable, Sendable {
        /// When the server read the counts, in seconds since 1970. A heart
        /// it took before then is in them (`HeartLedger.margin`).
        public var updated: Int
        /// What Home's row ranks by.
        public var rank: Rank
        /// Hearts from everyone, ever, by wallpaper. One that is missing has
        /// none.
        public var all: [String: Int]
        /// Hearts from the last seven days, when `rank` is `week`.
        public var week: [String: Int]?

        public init(updated: Int = 0, rank: Rank = .all, all: [String: Int] = [:], week: [String: Int]? = nil) {
            self.updated = updated
            self.rank = rank
            self.all = all
            self.week = week
        }

        private enum CodingKeys: String, CodingKey { case updated, rank, all, week }

        /// Anything this Muro does not know reads as the default, never as a
        /// list it cannot read: a later server may write more.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            updated = (try? container.decode(Int.self, forKey: .updated)) ?? 0
            rank = (try? container.decode(String.self, forKey: .rank)).flatMap(Rank.init(rawValue:)) ?? .all
            all = (try? container.decode([String: Int].self, forKey: .all)) ?? [:]
            week = try? container.decode([String: Int].self, forKey: .week)
        }

        /// What Home's row ranks by, as the list says.
        public var ranking: [String: Int] {
            rank == .week ? (week ?? [:]) : all
        }
    }

    // MARK: - Which wallpapers count

    private static let uuid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
    // Any pair Muro can show (`HostedDayNight.isSafePairID`).
    private static let pair = "[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?"
    // The server's own rule, word for word, so nothing is sent that it
    // would refuse.
    private static let countable = try! NSRegularExpression(
        pattern: "^(?:(?:static-|color-[a-z0-9]{1,24}-)?\(uuid)|interactive-[a-z0-9][a-z0-9-]{0,63}|daynight-day-\(pair))$"
    )

    /// Whether an id has the shape of one the server counts: a live
    /// wallpaper of the catalog, one of its colours, a static or an
    /// interactive wallpaper, or a day and night pair, which has one heart
    /// under its day one (`HostedDayNight.heartID`). Whether it really is one
    /// of Muro's own is for the app to say: the person's own videos have the
    /// same shape.
    public static func isCountable(_ id: String) -> Bool {
        countable.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) != nil
    }

    // MARK: - Order

    /// The most loved first. Equal ones keep their order in `items`, which
    /// is newest first everywhere the app asks.
    public static func sorted<T>(_ items: [T], by counts: [String: Int], id: (T) -> String) -> [T] {
        items.enumerated()
            .map { (offset: $0.offset, element: $0.element, count: counts[id($0.element)] ?? 0) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.offset < $1.offset }
            .map(\.element)
    }

    /// Home's row: up to `rowSize` with at least one heart, most first. Empty
    /// until `rowMinimum` have one, since a row of one or two reads as broken.
    public static func row<T>(_ items: [T], by counts: [String: Int], id: (T) -> String) -> [T] {
        let loved = sorted(items.filter { (counts[id($0)] ?? 0) > 0 }, by: counts, id: id)
        return loved.count >= rowMinimum ? Array(loved.prefix(rowSize)) : []
    }

    // MARK: - Reading the list

    /// The list on the server; nil when there is none yet.
    public static func fetchList(from url: URL) async throws -> List? {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 { return nil }
            guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        }
        return try JSONDecoder().decode(List.self, from: data)
    }

    /// The last list read, kept beside library.json, so the numbers show
    /// offline too.
    public static func saveLocalList(_ list: List, root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(list).write(to: root.appendingPathComponent(listName), options: .atomic)
    }

    public static func loadLocalList(root: URL) -> List? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(listName)) else { return nil }
        return try? JSONDecoder().decode(List.self, from: data)
    }

    // MARK: - Sending

    /// One request to the server.
    public static func request(_ request: HeartLedger.Request, id: String) -> URLRequest {
        var body: [String: Any] = ["v": 1, "id": id]
        let path: String
        switch request {
        case .merge(let from):
            path = "v1/merge"
            body["from"] = from
        case let .hearts(add, remove, before):
            path = "v1/hearts"
            if !add.isEmpty { body["add"] = add }
            if !remove.isEmpty { body["remove"] = remove }
            if !before.isEmpty { body["before"] = before }
        }
        var out = URLRequest(url: serverURL.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        out.httpMethod = "POST"
        out.setValue("application/json", forHTTPHeaderField: "Content-Type")
        out.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return out
    }

    /// A new id for one Muro: random, and nothing else.
    public static func newID() -> String { UUID().uuidString.lowercased() }

    public static func isID(_ value: String) -> Bool {
        value.range(of: "^\(uuid)$", options: .regularExpression) != nil
    }
}

/// What one Muro has told the server, and what it still has to.
///
/// A heart shows on its card the moment it is given, while the server hears
/// of it a few seconds later and the list counts it up to five minutes after
/// that. So every number is the list's, with this Muro's own heart taken as
/// it is now rather than as the list last saw it: `count`.
public struct HeartLedger: Codable, Equatable, Sendable {
    /// Hearts not sent yet: true given, false taken back. Only the last word
    /// for each wallpaper is kept, so a quick heart and un-heart sends one
    /// thing, or nothing the server notices.
    public var unsent: [String: Bool] = [:]
    /// Hearts given before Most Loved existed, sent once. They count like
    /// any other, but never as this week's.
    public var earlier: Set<String> = []
    /// Ids this Muro used before it took the one its other Macs use (cloud
    /// sync). Each is merged into that one before any heart is sent.
    public var merges: [String] = []
    /// The hearts the server holds for this Muro, as far as its answers say.
    public var counted: Set<String> = []
    /// Answers a list has not shown yet: when the server took each, and each
    /// wallpaper's heart before it.
    public var recent: [Sent] = []
    /// Whether the hearts from before Most Loved have been queued.
    public var imported = false

    public struct Sent: Codable, Equatable, Sendable {
        public var at: Int
        public var before: [String: Bool]

        public init(at: Int, before: [String: Bool]) {
            self.at = at
            self.before = before
        }
    }

    public enum Request: Equatable, Sendable {
        case merge(from: String)
        case hearts(add: [String], remove: [String], before: [String])
    }

    /// Seconds a heart the server took may still miss a list written just
    /// after it.
    public static let margin = 3
    /// The server's own limits for one request.
    public static let mostNow = 100
    public static let mostEarlier = 1000

    public init() {}

    public var hasWork: Bool { !unsent.isEmpty || !earlier.isEmpty || !merges.isEmpty }

    /// The person gave or took back a heart.
    public mutating func note(_ id: String, liked: Bool) {
        unsent[id] = liked
        if !liked { earlier.remove(id) }
    }

    /// Queues the hearts from before Most Loved, once.
    public mutating func importEarlier(_ ids: Set<String>) {
        guard !imported else { return }
        imported = true
        earlier.formUnion(ids)
    }

    /// This Muro now uses its other Macs' id (cloud sync). The hearts of the
    /// one it leaves move to that one on the server, a heart both gave
    /// counted once, before anything else is sent.
    public mutating func merge(from previous: String, liked: Set<String>) {
        if !merges.contains(previous) { merges.append(previous) }
        // Both Macs' hearts are one set from here on, and the list shows
        // them merged within minutes. Until then a number may be one high.
        counted = liked
        recent = []
    }

    /// The next request to send, merges first.
    public func next() -> Request? {
        if let from = merges.first { return .merge(from: from) }
        let now = unsent.keys.sorted().prefix(Self.mostNow)
        let add = now.filter { unsent[$0] == true }
        let remove = now.filter { unsent[$0] == false }
        let before = earlier.subtracting(unsent.keys).sorted().prefix(Self.mostEarlier)
        guard !add.isEmpty || !remove.isEmpty || !before.isEmpty else { return nil }
        return .hearts(add: add, remove: remove, before: Array(before))
    }

    /// The server took `request` at `at` (its own clock). What was sent
    /// leaves the queue, unless the person changed it again meanwhile.
    public mutating func sent(_ request: Request, at: Int) {
        switch request {
        case .merge(let from):
            merges.removeAll { $0 == from }
        case let .hearts(add, remove, before):
            var changed: [String: Bool] = [:]
            func mark(_ id: String) {
                if changed[id] == nil { changed[id] = counted.contains(id) }
            }
            for id in add {
                mark(id)
                counted.insert(id)
                if unsent[id] == true { unsent[id] = nil }
            }
            for id in remove {
                mark(id)
                counted.remove(id)
                if unsent[id] == false { unsent[id] = nil }
            }
            for id in before {
                mark(id)
                counted.insert(id)
                earlier.remove(id)
            }
            if !changed.isEmpty { recent.append(Sent(at: at, before: changed)) }
        }
    }

    /// The server refused `request` for good: it leaves the queue without
    /// counting, rather than being sent forever.
    public mutating func drop(_ request: Request) {
        switch request {
        case .merge(let from):
            merges.removeAll { $0 == from }
        case let .hearts(add, remove, before):
            for id in add where unsent[id] == true { unsent[id] = nil }
            for id in remove where unsent[id] == false { unsent[id] = nil }
            earlier.subtract(before)
        }
    }

    /// Whether `list` counts this Muro's heart on `id`.
    public func isCounted(_ id: String, in list: MostLoved.List) -> Bool {
        var state = counted.contains(id)
        // Newest first, so the one left is the oldest the list has not seen.
        for sent in recent.reversed() where sent.at + Self.margin > list.updated {
            if let before = sent.before[id] { state = before }
        }
        return state
    }

    /// Forgets the answers `list` already shows.
    public mutating func forget(seenIn list: MostLoved.List) {
        recent.removeAll { $0.at + Self.margin <= list.updated }
    }

    /// Hearts on `id` as this Muro shows them: everyone's from the list, with
    /// this Muro's own as it is now.
    public func count(_ id: String, liked: Bool, in list: MostLoved.List) -> Int {
        let everyone = list.all[id] ?? 0
        return max(0, everyone - (isCounted(id, in: list) ? 1 : 0)) + (liked ? 1 : 0)
    }
}
