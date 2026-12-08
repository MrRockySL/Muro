import Foundation

/// A rotation of wallpapers: apply the next one every `intervalMinutes`, on
/// the clock (see `PlaylistClock`), in order or shuffled. Stored in
/// playlists.json next to the manifest.
public struct Playlist: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var wallpaperIDs: [String]
    public var intervalMinutes: Int
    public var shuffle: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        wallpaperIDs: [String] = [],
        intervalMinutes: Int = 30,
        shuffle: Bool = false
    ) {
        self.id = id
        self.name = name
        self.wallpaperIDs = wallpaperIDs
        self.intervalMinutes = intervalMinutes
        self.shuffle = shuffle
    }
}

public enum PlaylistStore {
    public static func url(root: URL) -> URL {
        root.appendingPathComponent("playlists.json")
    }

    public static func load(root: URL) -> [Playlist] {
        guard let data = try? Data(contentsOf: url(root: root)) else { return [] }
        return (try? JSONDecoder().decode([Playlist].self, from: data)) ?? []
    }

    /// Whether the playlists can be trusted: there is no file yet, or it
    /// reads. `load` answers a file that will not read with no playlists,
    /// which sync must never take as "they were all deleted".
    public static func isReadable(root: URL) -> Bool {
        let url = url(root: root)
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard let data = try? Data(contentsOf: url) else { return false }
        return (try? JSONDecoder().decode([Playlist].self, from: data)) != nil
    }

    /// Strips deleted wallpaper ids out of every playlist. Returns the pruned
    /// playlists plus the ids of the ones that just lost their last wallpaper,
    /// so a caller can stop one that is running instead of leaving it ticking
    /// over an empty list.
    public static func pruned(
        _ playlists: [Playlist],
        removing ids: Set<String>
    ) -> (playlists: [Playlist], emptied: [String]) {
        var emptied: [String] = []
        let out = playlists.map { playlist -> Playlist in
            var copy = playlist
            copy.wallpaperIDs.removeAll { ids.contains($0) }
            if copy.wallpaperIDs.isEmpty, !playlist.wallpaperIDs.isEmpty {
                emptied.append(playlist.id)
            }
            return copy
        }
        return (out, emptied)
    }

    public static func save(_ playlists: [Playlist], root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(playlists).write(to: url(root: root), options: .atomic)
    }
}

/// The first of "New Playlist", "New Playlist 2", "New Playlist 3" that nobody
/// has taken.
///
/// Playlists and automations are picked from by name, in the menu bar, in the
/// apply panel and in the Library, so two of them called the same thing cannot
/// be told apart. The editors refuse a duplicate typed by hand; this is what
/// stops the default name from walking into that refusal on its own.
public func uniqueName(base: String, taken: [String]) -> String {
    let used = Set(taken.map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    })
    guard used.contains(base.lowercased()) else { return base }
    var n = 2
    while used.contains("\(base) \(n)".lowercased()) { n += 1 }
    return "\(base) \(n)"
}

/// Playlists, or automations, with every name told apart the same way on
/// every Mac.
///
/// The editors refuse a name that is taken, so two of one name only come from
/// cloud sync: a "New Playlist" made on two Macs before they synced. The Mac
/// that received one used to rename the one it received. The other Mac
/// renamed the other one, each sent its rename back as a change, and the
/// names grew on every round, "New Playlist 2 2 2", for good (found in
/// testing, 2026-12-08). Here the answer depends on the list alone: of the
/// ones sharing a name, the one whose id sorts first keeps it and the others
/// get the first free number. Every Mac holding the same list names it the
/// same way, and a list whose names all differ comes back as it is.
public func withDistinctNames<T>(
    _ items: [T], id: (T) -> String, name: WritableKeyPath<T, String>
) -> [T] {
    func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    var out = items
    let order = out.indices.sorted {
        (key(out[$0][keyPath: name]), id(out[$0])) < (key(out[$1][keyPath: name]), id(out[$1]))
    }
    var kept = Set<String>()
    let clashing = order.filter { !kept.insert(key(out[$0][keyPath: name])).inserted }
    for index in clashing {
        let taken = out.indices.filter { $0 != index }.map { out[$0][keyPath: name] }
        let base = out[index][keyPath: name].trimmingCharacters(in: .whitespacesAndNewlines)
        out[index][keyPath: name] = uniqueName(base: base, taken: taken)
    }
    return out
}

/// Whether `name` is already taken, ignoring case, surrounding spaces and the
/// row being edited.
public func nameIsTaken(_ name: String, in existing: [(id: String, name: String)], excluding id: String?) -> Bool {
    let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !wanted.isEmpty else { return false }
    return existing.contains {
        $0.id != id
            && $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(wanted) == .orderedSame
    }
}
