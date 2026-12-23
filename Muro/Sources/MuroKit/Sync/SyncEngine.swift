import Foundation

/// What a round of sync wants changed on this Mac.
public struct SyncChanges: Equatable {
    public var likesToAdd: Set<String> = []
    public var likesToRemove: Set<String> = []
    public var hiddenToAdd: Set<String> = []
    public var hiddenToRemove: Set<String> = []
    /// New playlists and changed ones, in a fixed order.
    public var playlistsToSave: [Playlist] = []
    public var playlistsToDelete: Set<String> = []
    public var automationsToSave: [Automation] = []
    public var automationsToDelete: Set<String> = []
    /// Settings by name.
    public var settings: [String: SyncValue] = [:]
    /// Library items this Mac does not have yet, with their details.
    public var libraryToGet: [String: SyncValue] = [:]
    /// Library items this Mac has whose details changed elsewhere.
    public var libraryToUpdate: [String: SyncValue] = [:]
    public var libraryToDelete: Set<String> = []
    /// The ones in `libraryToDelete` this Mac already knows about and kept
    /// because it is using them (`SyncState.keptInUse`). They are asked for
    /// again on every round until they are free, so they are not news: no
    /// backup is made for them.
    public var libraryDeleteRetried: Set<String> = []
    /// Whether a playlist or automation this Mac has would be changed.
    public var replacesSomething = false

    public init() {}

    public var isEmpty: Bool {
        likesToAdd.isEmpty && likesToRemove.isEmpty
            && hiddenToAdd.isEmpty && hiddenToRemove.isEmpty && playlistsToSave.isEmpty
            && playlistsToDelete.isEmpty && automationsToSave.isEmpty && automationsToDelete.isEmpty
            && settings.isEmpty && libraryToGet.isEmpty && libraryToUpdate.isEmpty && libraryToDelete.isEmpty
    }

    /// Whether applying this takes anything away or writes over anything,
    /// which is when the app saves a backup first.
    public var takesAwayOrReplaces: Bool {
        replacesSomething || !likesToRemove.isEmpty || !playlistsToDelete.isEmpty
            || !automationsToDelete.isEmpty || !libraryToUpdate.isEmpty
            || !libraryToDelete.subtracting(libraryDeleteRetried).isEmpty
    }
}

/// The outcome of one round.
public struct SyncRound: Equatable {
    /// What to keep for the next round.
    public var state: SyncState
    /// This Mac's file, to write into the folder. Nil when nothing may be
    /// written, which is when another Mac runs a newer Muro.
    public var file: SyncMacFile?
    public var changes: SyncChanges
    /// Keys of things that were no longer on this Mac without having been
    /// deleted here. They come back with `changes`.
    public var restored: Set<String>
    /// The deletes written down on this Mac that this round sent.
    public var sentDeletions: Set<String>
    /// Another Mac runs a newer Muro. Nothing was changed or written.
    public var newerMuro: Bool
}

/// The rules of sync, with nothing else in them: no files, no app, no clock.
/// Everything they need is passed in, which is what makes them testable.
public enum SyncEngine {
    /// One round: what this Mac changed since the last one is found and given
    /// a time, every Mac's records are combined, and the result says what to
    /// change here and what to write.
    ///
    /// - Parameters:
    ///   - snapshot: what this Mac has right now.
    ///   - state: what this Mac kept from its last round. Nil when this Mac is
    ///     joining: everything it has counts as new, nothing it lacks counts
    ///     as deleted, and the settings already in the folder win over its own.
    ///     Its `keptInUse` names the things another Mac deleted that this one
    ///     could not let go of yet (`SyncState.keptInUse`).
    ///   - remote: every Mac file found in the folder, this Mac's own included.
    ///   - me: this Mac's sync id.
    public static func round(
        snapshot: SyncSnapshot,
        state: SyncState?,
        remote: [SyncMacFile],
        me: String,
        name: String,
        muroVersion: String,
        now: Date
    ) -> SyncRound {
        let now = SyncCoding.stamp(now)
        // A newer Muro may mean something different by a record. Guessing is
        // how data gets lost, so nothing happens until this one is updated.
        if remote.contains(where: { $0.format > SyncMacFile.currentFormat }) {
            return SyncRound(
                state: state ?? SyncState(), file: nil, changes: SyncChanges(),
                restored: [], sentDeletions: [], newerMuro: true
            )
        }

        let joining = state == nil
        let base = state?.applied ?? [:]
        let current = snapshot.values()
        let readable = snapshot.readableKinds
        let folderHasRecords = remote.contains { !$0.records.isEmpty }

        // 1. What changed here. A setting with no earlier record was never
        //    chosen in a way other Macs know of, so it counts as the oldest
        //    possible choice. That is what makes the settings already in the
        //    folder win when a Mac joins, and keeps a setting a newer Muro
        //    adds from overriding the other Macs the day it appears. The
        //    first Mac into an empty folder is the exception: its settings
        //    are the ones everybody starts from.
        let keptInUse = state?.keptInUse ?? []
        // A change made here is made to what this Mac last had, so it beats
        // that record whatever the clocks say. Without this, a Mac whose
        // clock ran ahead won every change made after it on the other Macs,
        // until real time caught up with it: an edit made here a minute
        // later was taken back on the next round (plan rule 5).
        func after(_ prior: SyncRecord?, _ time: Date) -> Date {
            guard let prior, prior.changed >= time else { return time }
            return SyncCoding.stamp(prior.changed.addingTimeInterval(0.01))
        }
        var mine: [String: SyncRecord] = [:]
        for (key, value) in current {
            // Deleted on another Mac and kept here only because this Mac is
            // using it. It is still here, but that is not a change made here:
            // writing it down again would beat the delete and put it back on
            // every Mac. The delete stands and `changes` asks for it again
            // below, round after round, until it is free.
            if keptInUse.contains(key), base[key]?.deleted == true { continue }
            if let prior = base[key], !prior.deleted, same(key, prior.value, value) { continue }
            let isSetting = SyncKey.split(key)?.kind == .setting
            let stamp: Date
            if isSetting && base[key] == nil {
                stamp = (joining && !folderHasRecords) ? now : .distantPast
            } else {
                stamp = after(base[key], now)
            }
            mine[key] = SyncRecord(value: value, changed: stamp, mac: me)
        }

        // 2. Deletes: only the ones written down when the person deleted
        //    something, and only for a thing that is still gone. A thing gone
        //    without one is put back below instead.
        var sentDeletions: Set<String> = []
        for (key, when) in state?.deletions ?? [:] {
            guard let kind = SyncKey.split(key)?.kind, readable.contains(kind), current[key] == nil
            else { continue }
            mine[key] = SyncRecord(
                value: nil, changed: after(base[key], SyncCoding.stamp(when)), deleted: true, mac: me
            )
            sentDeletions.insert(key)
        }

        // 3. Combine: for every key the record that changed last, wherever it
        //    came from. Keys this Muro does not know are carried along as
        //    they are.
        var merged = base
        func take(_ key: String, _ record: SyncRecord) {
            if let existing = merged[key], !record.wins(over: existing) { return }
            merged[key] = record
        }
        for file in remote {
            for (key, record) in file.records { take(key, record) }
        }
        for (key, record) in mine { take(key, record) }

        // 4. What that means for this Mac. Only kinds that could be read are
        //    touched; the rest wait for a round where they can be.
        var changes = SyncChanges()
        var restored: Set<String> = []
        for key in merged.keys.sorted() {
            guard let record = merged[key], let (kind, id) = SyncKey.split(key), readable.contains(kind)
            else { continue }
            let here = current[key]
            if record.deleted {
                guard here != nil else { continue }
                switch kind {
                case .like: changes.likesToRemove.insert(id)
                case .hidden: changes.hiddenToRemove.insert(id)
                case .playlist: changes.playlistsToDelete.insert(id)
                case .automation: changes.automationsToDelete.insert(id)
                case .library:
                    changes.libraryToDelete.insert(id)
                    if keptInUse.contains(key) { changes.libraryDeleteRetried.insert(id) }
                case .setting: break // a setting is never deleted, only changed
                }
                continue
            }
            guard let value = record.value, !same(key, here, value) else { continue }
            if here == nil, let prior = base[key], !prior.deleted, state?.deletions[key] == nil {
                restored.insert(key)
            }
            switch kind {
            case .like:
                changes.likesToAdd.insert(id)
            case .hidden:
                changes.hiddenToAdd.insert(id)
            case .playlist:
                guard let playlist = try? value.decoded(as: Playlist.self) else { continue }
                changes.playlistsToSave.append(playlist)
                if here != nil { changes.replacesSomething = true }
            case .automation:
                guard let automation = try? value.decoded(as: Automation.self) else { continue }
                changes.automationsToSave.append(automation)
                if here != nil { changes.replacesSomething = true }
            case .setting:
                changes.settings[id] = value
            case .library:
                if here == nil { changes.libraryToGet[id] = value } else { changes.libraryToUpdate[id] = value }
            }
        }

        let file = SyncMacFile(mac: me, name: name, muroVersion: muroVersion, written: now, records: merged)
        // Carried to the next round while the delete is still waiting and the
        // thing is still here. One that has gone, or that another Mac put
        // back, drops out.
        let stillKept = keptInUse.filter { merged[$0]?.deleted == true && current[$0] != nil }
        // A delete of a part that could not be read this time waits for a
        // round where it can be. Dropped, the thing the person deleted came
        // back from the other Macs.
        let waiting = (state?.deletions ?? [:]).filter { key, _ in
            SyncKey.split(key).map { !readable.contains($0.kind) } ?? false
        }
        return SyncRound(
            state: SyncState(applied: merged, deletions: waiting, keptInUse: stillKept),
            file: file,
            changes: changes,
            restored: restored,
            sentDeletions: sentDeletions,
            newerMuro: false
        )
    }

    /// Two values for one key, compared the way this Muro reads them.
    ///
    /// A playlist from a newer Muro may carry fields this one does not know.
    /// Read here, it is the same playlist as the one this Mac has; calling the
    /// two different would make this Mac send it back without those fields,
    /// and win, on every round.
    static func same(_ key: String, _ a: SyncValue?, _ b: SyncValue?) -> Bool {
        if a == b { return true }
        guard let a, let b, let kind = SyncKey.split(key)?.kind else { return false }
        switch kind {
        case .playlist: return sameReading(a, b, as: Playlist.self)
        case .automation: return sameReading(a, b, as: Automation.self)
        default: return false
        }
    }

    private static func sameReading<T: Decodable & Equatable>(_ a: SyncValue, _ b: SyncValue, as type: T.Type) -> Bool {
        guard let left = try? a.decoded(as: type), let right = try? b.decoded(as: type) else { return false }
        return left == right
    }
}
