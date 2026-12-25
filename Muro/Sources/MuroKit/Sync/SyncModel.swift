import Foundation

// Cloud sync, the data.
//
// A person turns sync on and picks a folder in their own cloud: iCloud Drive,
// Google Drive or Dropbox. Muro makes a folder called "Muro Sync" in it, and
// every Mac that picks the same folder ends up with the same likes,
// playlists, automations, settings and Library list. Muro has no server and
// no account here: the folder is the whole of it.
//
// Each Mac writes one file of its own in `Muro Sync/Macs/` and reads every
// other Mac's file. Two Macs never write the same file, so a cloud never has
// two versions of one file to choose between, and never makes the
// "conflicted copy" files it makes when that happens.
//
// Every file holds a record for each thing that syncs: its value, when it
// last changed and on which Mac. Combining files is taking, for each thing,
// the record that changed last. A delete is a record too, so a playlist
// deleted on one Mac cannot come back from another.

/// Any JSON value.
///
/// Every record carries its value as plain JSON, so a record this Muro does
/// not understand, written by a newer one, is kept and passed on unchanged
/// rather than dropped on the floor.
public enum SyncValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SyncValue])
    case object([String: SyncValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([SyncValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: SyncValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Any Codable value, as JSON.
    public init<T: Encodable>(encoding value: T) throws {
        let data = try SyncCoding.encoder().encode(value)
        self = try SyncCoding.decoder().decode(SyncValue.self, from: data)
    }

    /// This JSON, read back as a Codable value.
    public func decoded<T: Decodable>(as type: T.Type) throws -> T {
        let data = try SyncCoding.encoder().encode(self)
        return try SyncCoding.decoder().decode(type, from: data)
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }
}

/// One thing that syncs: its value and when it last changed, and where.
public struct SyncRecord: Codable, Equatable, Sendable {
    /// Nil when `deleted`.
    public var value: SyncValue?
    public var changed: Date
    public var deleted: Bool
    /// The sync id of the Mac the change was made on. Two records changed at
    /// the very same moment are told apart by it, the same way on every Mac.
    public var mac: String

    public init(value: SyncValue?, changed: Date, deleted: Bool = false, mac: String) {
        self.value = deleted ? nil : value
        self.changed = changed
        self.deleted = deleted
        self.mac = mac
    }

    /// Whether this record beats `other` for the same thing: the later change
    /// wins, and at the very same moment the Mac whose id sorts first does.
    public func wins(over other: SyncRecord) -> Bool {
        if changed != other.changed { return changed > other.changed }
        if mac != other.mac { return mac < other.mac }
        // The same change from the same Mac. A delete beats a value, so the
        // answer never depends on which file was read first.
        return deleted && !other.deleted
    }
}

/// What a record is about. A key is written "kind:id", like
/// "playlist:6a1f..." or "setting:appearance".
public enum SyncKind: String, CaseIterable, Sendable {
    case like
    /// A wallpaper hidden from Explore and Home (`HiddenWallpapers`). A Muro
    /// from before it passes these on untouched, like any kind it lacks.
    case hidden
    case playlist
    case automation
    case setting
    /// A live wallpaper in the person's Library. One from Explore (one of
    /// its colours included), one of Muro's own interactive wallpapers or a
    /// static wallpaper is downloaded by each Mac from Muro's server, and its
    /// file never goes into the cloud folder. A video or an interactive
    /// wallpaper of the person's own exists nowhere else, so its files go
    /// through the folder, and its record lists them (`OwnWallpaper`).
    case library
}

public enum SyncKey {
    public static func make(_ kind: SyncKind, _ id: String) -> String { kind.rawValue + ":" + id }

    /// The kind and id of a key. Nil for a kind this Muro does not know, which
    /// a newer Muro may have written.
    public static func split(_ key: String) -> (kind: SyncKind, id: String)? {
        guard let colon = key.firstIndex(of: ":") else { return nil }
        guard let kind = SyncKind(rawValue: String(key[..<colon])) else { return nil }
        let id = String(key[key.index(after: colon)...])
        return id.isEmpty ? nil : (kind, id)
    }

    public static func kindName(_ key: String) -> String {
        key.firstIndex(of: ":").map { String(key[..<$0]) } ?? key
    }
}

/// The file one Mac writes in `Muro Sync/Macs/`.
public struct SyncMacFile: Codable, Equatable, Sendable {
    /// Bumped only when an older Muro would misread the file. A Muro that
    /// finds a newer format stops syncing and asks to be updated, rather than
    /// guessing.
    public static let currentFormat = 1

    public var format: Int
    /// The Mac's sync id, which is also the file's name.
    public var mac: String
    /// The Mac's name, like "MacBook Air", for the Your Macs line in Settings.
    public var name: String
    public var muroVersion: String
    public var written: Date
    /// Every record this Mac knows of, by key: its own changes and the ones
    /// it took from other Macs. Any one file is enough to rebuild the whole.
    public var records: [String: SyncRecord]

    public init(
        format: Int = SyncMacFile.currentFormat, mac: String, name: String,
        muroVersion: String, written: Date, records: [String: SyncRecord]
    ) {
        self.format = format
        self.mac = mac
        self.name = name
        self.muroVersion = muroVersion
        self.written = written
        self.records = records
    }
}

/// What this Mac has right now, read by the app at the start of a round.
///
/// Each part is optional: nil means it could not be read this time, such as a
/// playlists file that would not decode. A part that could not be read is left
/// out of the round entirely. It is never taken to mean "there are none",
/// which would send a delete for every playlist to every Mac.
public struct SyncSnapshot: Equatable {
    public var likes: Set<String>?
    public var hidden: Set<String>?
    public var playlists: [Playlist]?
    public var automations: [Automation]?
    public var settings: [String: SyncValue]?
    /// Library items by id, each with its own synced details.
    public var library: [String: SyncValue]?

    public init(
        likes: Set<String>? = nil, hidden: Set<String>? = nil, playlists: [Playlist]? = nil,
        automations: [Automation]? = nil, settings: [String: SyncValue]? = nil,
        library: [String: SyncValue]? = nil
    ) {
        self.likes = likes
        self.hidden = hidden
        self.playlists = playlists
        self.automations = automations
        self.settings = settings
        self.library = library
    }

    /// The kinds that could be read.
    public var readableKinds: Set<SyncKind> {
        var kinds: Set<SyncKind> = []
        if likes != nil { kinds.insert(.like) }
        if hidden != nil { kinds.insert(.hidden) }
        if playlists != nil { kinds.insert(.playlist) }
        if automations != nil { kinds.insert(.automation) }
        if settings != nil { kinds.insert(.setting) }
        if library != nil { kinds.insert(.library) }
        return kinds
    }

    /// Everything readable, as records would hold it, by key.
    public func values() -> [String: SyncValue] {
        var out: [String: SyncValue] = [:]
        for id in likes ?? [] { out[SyncKey.make(.like, id)] = .bool(true) }
        for id in hidden ?? [] { out[SyncKey.make(.hidden, id)] = .bool(true) }
        for playlist in playlists ?? [] {
            if let value = try? SyncValue(encoding: playlist) { out[SyncKey.make(.playlist, playlist.id)] = value }
        }
        for automation in automations ?? [] {
            if let value = try? SyncValue(encoding: automation) {
                out[SyncKey.make(.automation, automation.id)] = value
            }
        }
        for (name, value) in settings ?? [:] { out[SyncKey.make(.setting, name)] = value }
        for (id, value) in library ?? [:] { out[SyncKey.make(.library, id)] = value }
        return out
    }
}

/// What this Mac keeps about sync between rounds, on this Mac only.
public struct SyncState: Codable, Equatable, Sendable {
    /// Every record as of the last round, which is also what this Mac last
    /// wrote. A change is anything that differs from it.
    public var applied: [String: SyncRecord]
    /// Things deleted on this Mac since the last round, with when.
    ///
    /// A delete is only ever sent when it is written down here, at the moment
    /// the person deletes something. A thing that is simply no longer there,
    /// for whatever reason, is put back instead. Losing a playlist to a file
    /// that went wrong must never reach every other Mac as a delete.
    public var deletions: [String: Date]
    /// Things another Mac deleted that this Mac is still using, so it kept
    /// them for now: on a screen, the lock screen, the screen saver or in a
    /// playlist or an automation.
    ///
    /// Without this the delete came undone. The next round found the thing
    /// still here, counted it as a change made here, and wrote a brand new
    /// record that beat the delete, so it stayed on this Mac for good and
    /// came back on the Mac it was deleted from (found from a tester's two
    /// Macs, 2026-12-01). A key written down here is left out of "what
    /// changed here", so the delete stands and is carried out on a later
    /// round, the moment the thing is free.
    public var keptInUse: Set<String>

    public init(
        applied: [String: SyncRecord] = [:], deletions: [String: Date] = [:],
        keptInUse: Set<String> = []
    ) {
        self.applied = applied
        self.deletions = deletions
        self.keptInUse = keptInUse
    }

    private enum CodingKeys: String, CodingKey {
        case applied, deletions, keptInUse
    }

    /// Written by hand so a state file from a Muro without `keptInUse` still
    /// reads. A state file that will not decode counts as joining again,
    /// which would send every delete this Mac ever made a second time.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        applied = try container.decode([String: SyncRecord].self, forKey: .applied)
        deletions = try container.decode([String: Date].self, forKey: .deletions)
        keptInUse = try container.decodeIfPresent(Set<String>.self, forKey: .keptInUse) ?? []
    }
}

/// The one JSON style for everything sync writes and reads.
///
/// Times are whole milliseconds. A time written with less precision than it
/// was made with would read back as an earlier time than the one in memory,
/// and the same record could then lose to itself.
public enum SyncCoding {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    /// `date` cut to whole milliseconds, so it survives a write and a read.
    public static func stamp(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }
}
