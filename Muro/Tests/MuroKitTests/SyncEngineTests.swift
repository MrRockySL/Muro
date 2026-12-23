import XCTest
@testable import MuroKit

/// Cloud sync's rules. The one thing these must never allow is losing what a
/// person has: a thing that is only missing must never travel to other Macs
/// as a delete, joining must never delete, and a delete must never be undone
/// by an older copy.
final class SyncEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - A pretend Mac

    /// A Mac reduced to what sync sees: what it has, and what it kept from
    /// its last round. `apply` does what the app does with a round's changes.
    private struct FakeMac {
        let id: String
        var snapshot: SyncSnapshot
        var state: SyncState?
        /// Live wallpapers this Mac is using right now: on a screen, the lock
        /// screen, the screen saver or in a playlist. The app will not delete
        /// one of these when another Mac does (`AppStore.protectedWallpaperIDs`).
        var using: Set<String> = []

        init(_ id: String, likes: Set<String> = [], hidden: Set<String> = [], playlists: [Playlist] = [],
             settings: [String: SyncValue] = ["appearance": .string("system")],
             library: [String: SyncValue] = [:]) {
            self.id = id
            snapshot = SyncSnapshot(likes: likes, hidden: hidden, playlists: playlists, automations: [],
                                    settings: settings, library: library)
        }

        mutating func round(_ folder: [String: SyncMacFile], now: Date) -> SyncRound {
            let result = SyncEngine.round(
                snapshot: snapshot, state: state, remote: Array(folder.values),
                me: id, name: "Mac " + id, muroVersion: "6.3", now: now
            )
            let keptInUse = apply(result.changes)
            state = result.state
            state?.keptInUse.subtract(result.changes.libraryToDelete.map { SyncKey.make(.library, $0) })
            state?.keptInUse.formUnion(keptInUse)
            return result
        }

        @discardableResult
        mutating func apply(_ changes: SyncChanges) -> Set<String> {
            snapshot.likes?.formUnion(changes.likesToAdd)
            snapshot.likes?.subtract(changes.likesToRemove)
            snapshot.hidden?.formUnion(changes.hiddenToAdd)
            snapshot.hidden?.subtract(changes.hiddenToRemove)
            if var playlists = snapshot.playlists {
                playlists.removeAll { changes.playlistsToDelete.contains($0.id) }
                for playlist in changes.playlistsToSave {
                    if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
                        playlists[index] = playlist
                    } else {
                        playlists.append(playlist)
                    }
                }
                // As `AppStore.applySyncedPlaylists` does.
                snapshot.playlists = withDistinctNames(playlists, id: \.id, name: \.name)
            }
            for (name, value) in changes.settings { snapshot.settings?[name] = value }
            for (id, value) in changes.libraryToGet { snapshot.library?[id] = value }
            for (id, value) in changes.libraryToUpdate { snapshot.library?[id] = value }
            var keptInUse: Set<String> = []
            for id in changes.libraryToDelete {
                guard snapshot.library?[id] != nil else { continue }
                if using.contains(id) {
                    keptInUse.insert(SyncKey.make(.library, id))
                    continue
                }
                snapshot.library?[id] = nil
            }
            return keptInUse
        }

        /// What the app does when the person deletes something: it goes, and
        /// the delete is written down.
        mutating func unlike(_ id: String, at time: Date) {
            snapshot.likes?.remove(id)
            state?.deletions[SyncKey.make(.like, id)] = time
        }

        mutating func deletePlaylist(_ id: String, at time: Date) {
            snapshot.playlists?.removeAll { $0.id == id }
            state?.deletions[SyncKey.make(.playlist, id)] = time
        }

        mutating func deleteWallpaper(_ id: String, at time: Date) {
            snapshot.library?[id] = nil
            state?.deletions[SyncKey.make(.library, id)] = time
        }
    }

    /// The folder: one file per Mac.
    private var folder: [String: SyncMacFile] = [:]

    @discardableResult
    private func sync(_ mac: inout FakeMac, at time: Date) -> SyncRound {
        let result = mac.round(folder, now: time)
        if let file = result.file { folder[mac.id] = file }
        return result
    }

    private func playlist(_ id: String, _ name: String, _ wallpapers: [String] = ["w1"]) -> Playlist {
        Playlist(id: id, name: name, wallpaperIDs: wallpapers, intervalMinutes: 30, shuffle: false)
    }

    // MARK: - Joining

    func testFirstMacIntoAnEmptyFolderWritesEverything() {
        var a = FakeMac("aaa", likes: ["w1", "w2"], playlists: [playlist("p1", "Morning")],
                        settings: ["appearance": .string("dark")])
        let result = sync(&a, at: at(0))
        XCTAssertTrue(result.changes.isEmpty)
        let records = folder["aaa"]!.records
        XCTAssertEqual(records["like:w1"]?.deleted, false)
        XCTAssertEqual(records["like:w2"]?.deleted, false)
        XCTAssertNotNil(records["playlist:p1"]?.value)
        // The first Mac's settings are real choices, not the oldest possible.
        XCTAssertEqual(records["setting:appearance"]?.changed, at(0))
    }

    func testJoiningCombinesBothSidesAndDeletesNothing() {
        var a = FakeMac("aaa", likes: ["w1"], playlists: [playlist("p1", "Morning")])
        sync(&a, at: at(0))
        var b = FakeMac("bbb", likes: ["w2"], playlists: [playlist("p2", "Night")])
        sync(&b, at: at(10))
        XCTAssertEqual(b.snapshot.likes, ["w1", "w2"])
        XCTAssertEqual(Set(b.snapshot.playlists!.map(\.id)), ["p1", "p2"])
        sync(&a, at: at(20))
        XCTAssertEqual(a.snapshot.likes, ["w1", "w2"])
        XCTAssertEqual(Set(a.snapshot.playlists!.map(\.id)), ["p1", "p2"])
    }

    func testJoiningTakesTheSettingsAlreadyInTheFolder() {
        var a = FakeMac("zzz", settings: ["appearance": .string("dark"), "playbackSpeed": .number(1.5)])
        sync(&a, at: at(0))
        // A fresh install, with the defaults. Its id sorts first, so a tie
        // would go its way: the settings must win on time, not on luck.
        var b = FakeMac("aaa", settings: ["appearance": .string("system"), "playbackSpeed": .number(1)])
        let result = sync(&b, at: at(10))
        XCTAssertEqual(result.changes.settings["appearance"], .string("dark"))
        XCTAssertEqual(b.snapshot.settings?["appearance"], .string("dark"))
        XCTAssertEqual(b.snapshot.settings?["playbackSpeed"], .number(1.5))
        // And the first Mac keeps its own.
        sync(&a, at: at(20))
        XCTAssertEqual(a.snapshot.settings?["appearance"], .string("dark"))
    }

    func testJoiningBringsBackSomethingAnotherMacDeleted() {
        // A Mac that joins with a like the folder says was taken away keeps
        // it: joining never deletes.
        var a = FakeMac("aaa", likes: ["w1"])
        sync(&a, at: at(0))
        a.unlike("w1", at: at(5))
        sync(&a, at: at(6))
        var b = FakeMac("bbb", likes: ["w1"])
        sync(&b, at: at(10))
        XCTAssertEqual(b.snapshot.likes, ["w1"])
        sync(&a, at: at(20))
        XCTAssertEqual(a.snapshot.likes, ["w1"])
    }

    // MARK: - Changes and deletes

    func testALikeOnOneMacReachesTheOther() {
        var a = FakeMac("aaa"), b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1)); sync(&a, at: at(2))
        a.snapshot.likes?.insert("w9")
        sync(&a, at: at(10))
        let result = sync(&b, at: at(11))
        XCTAssertEqual(result.changes.likesToAdd, ["w9"])
        XCTAssertEqual(b.snapshot.likes, ["w9"])
    }

    func testAnUnlikeWrittenDownTravelsAsADelete() {
        var a = FakeMac("aaa", likes: ["w1", "w2"]), b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1))
        XCTAssertEqual(b.snapshot.likes, ["w1", "w2"])
        a.unlike("w1", at: at(5))
        let sent = sync(&a, at: at(6))
        XCTAssertEqual(sent.sentDeletions, ["like:w1"])
        XCTAssertTrue(a.state!.deletions.isEmpty)
        let result = sync(&b, at: at(7))
        XCTAssertEqual(result.changes.likesToRemove, ["w1"])
        XCTAssertEqual(b.snapshot.likes, ["w2"])
    }

    func testHiddenOnOneMacIsHiddenOnTheOtherAndShownAgainThere() {
        var a = FakeMac("aaa"), b = FakeMac("bbb", hidden: ["w2"])
        sync(&a, at: at(0)); sync(&b, at: at(1)); sync(&a, at: at(2))
        XCTAssertEqual(a.snapshot.hidden, ["w2"])
        a.snapshot.hidden?.insert("w1")
        sync(&a, at: at(10))
        let hidden = sync(&b, at: at(11))
        XCTAssertEqual(hidden.changes.hiddenToAdd, ["w1"])
        XCTAssertEqual(b.snapshot.hidden, ["w1", "w2"])
        XCTAssertEqual(b.snapshot.likes, [])
        // Shown again, written down like any delete.
        b.snapshot.hidden?.remove("w1")
        b.state?.deletions["hidden:w1"] = at(15)
        sync(&b, at: at(16))
        let shown = sync(&a, at: at(17))
        XCTAssertEqual(shown.changes.hiddenToRemove, ["w1"])
        XCTAssertEqual(a.snapshot.hidden, ["w2"])
    }

    func testSomethingMissingWithoutADeleteIsPutBackNotDeleted() {
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning"), playlist("p2", "Night")])
        var b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1))
        // The playlists file went wrong: they are gone, and nobody deleted them.
        a.snapshot.playlists = []
        let result = sync(&a, at: at(10))
        XCTAssertTrue(result.sentDeletions.isEmpty)
        XCTAssertEqual(result.restored, ["playlist:p1", "playlist:p2"])
        XCTAssertEqual(Set(a.snapshot.playlists!.map(\.id)), ["p1", "p2"])
        let other = sync(&b, at: at(11))
        XCTAssertTrue(other.changes.playlistsToDelete.isEmpty)
        XCTAssertEqual(Set(b.snapshot.playlists!.map(\.id)), ["p1", "p2"])
    }

    func testAPartThatCannotBeReadIsLeftAlone() {
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning")])
        sync(&a, at: at(0))
        var b = FakeMac("bbb", playlists: [playlist("p2", "Night")])
        b.snapshot.playlists = nil // could not be read
        let result = sync(&b, at: at(5))
        XCTAssertTrue(result.changes.playlistsToSave.isEmpty)
        XCTAssertTrue(result.changes.playlistsToDelete.isEmpty)
        // What the folder had is still there for the next round.
        XCTAssertNotNil(result.state.applied["playlist:p1"])
        // And a written-down delete of an unreadable kind waits.
        b.snapshot.playlists = [playlist("p1", "Morning"), playlist("p2", "Night")]
        sync(&b, at: at(6))
        b.snapshot.playlists = nil
        b.state?.deletions["playlist:p1"] = at(7)
        let held = sync(&b, at: at(8))
        XCTAssertTrue(held.sentDeletions.isEmpty)
    }

    func testADeleteOfAPartThatCouldNotBeReadGoesOutOnceItCan() {
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning"), playlist("p2", "Night")])
        var b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1))
        // The playlists file cannot be read at the moment the person deletes
        // one: the delete waits, it is not lost.
        a.deletePlaylist("p1", at: at(5))
        let gone = a.snapshot.playlists
        a.snapshot.playlists = nil
        let held = sync(&a, at: at(6))
        XCTAssertTrue(held.sentDeletions.isEmpty)
        XCTAssertNotNil(a.state?.deletions["playlist:p1"])
        // Readable again: it goes out, and nothing is put back.
        a.snapshot.playlists = gone
        let sent = sync(&a, at: at(7))
        XCTAssertEqual(sent.sentDeletions, ["playlist:p1"])
        XCTAssertTrue(sent.restored.isEmpty)
        XCTAssertEqual(a.snapshot.playlists?.map(\.id), ["p2"])
        sync(&b, at: at(8))
        XCTAssertEqual(b.snapshot.playlists?.map(\.id), ["p2"])
    }

    func testAChangeHereBeatsTheRecordItChangesWhateverTheClocksSay() {
        // A's clock runs an hour ahead.
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning")]), b = FakeMac("bbb")
        sync(&a, at: at(3600)); sync(&b, at: at(10))
        XCTAssertEqual(b.snapshot.playlists?.first?.name, "Morning")
        // A minute later by B's own clock, B renames it. It must not be
        // taken back on B, and it must reach A.
        b.snapshot.playlists = [playlist("p1", "Morning B")]
        let result = sync(&b, at: at(70))
        XCTAssertTrue(result.changes.playlistsToSave.isEmpty)
        XCTAssertEqual(b.snapshot.playlists?.first?.name, "Morning B")
        sync(&a, at: at(3700))
        XCTAssertEqual(a.snapshot.playlists?.first?.name, "Morning B")
    }

    func testADeleteHereBeatsTheRecordItDeletesWhateverTheClocksSay() {
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning")]), b = FakeMac("bbb")
        sync(&a, at: at(3600)); sync(&b, at: at(10))
        b.deletePlaylist("p1", at: at(60))
        let result = sync(&b, at: at(61))
        XCTAssertEqual(result.sentDeletions, ["playlist:p1"])
        XCTAssertTrue(result.changes.playlistsToSave.isEmpty)
        XCTAssertEqual(b.snapshot.playlists?.count, 0)
        sync(&a, at: at(3700))
        XCTAssertEqual(a.snapshot.playlists?.count, 0)
    }

    func testTwoMacsWithANewPlaylistEachSettleOnTheSameNames() {
        // Each Mac made a "New Playlist" before they synced.
        var a = FakeMac("aaa", playlists: [playlist("p-a", "New Playlist")])
        var b = FakeMac("bbb", playlists: [playlist("p-b", "New Playlist")])
        sync(&a, at: at(0))
        var time = 0.0
        for _ in 0..<4 {
            time += 5; sync(&b, at: at(time))
            time += 5; sync(&a, at: at(time))
        }
        // The same names on both, told apart, and no number on a number.
        let names = Dictionary(uniqueKeysWithValues: a.snapshot.playlists!.map { ($0.id, $0.name) })
        XCTAssertEqual(names, ["p-a": "New Playlist", "p-b": "New Playlist 2"])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: b.snapshot.playlists!.map { ($0.id, $0.name) }), names)
        // And it stays put: more rounds change nothing and write nothing new.
        let before = folder
        for _ in 0..<3 {
            time += 5; XCTAssertTrue(sync(&b, at: at(time)).changes.isEmpty)
            time += 5; XCTAssertTrue(sync(&a, at: at(time)).changes.isEmpty)
        }
        XCTAssertEqual(folder.mapValues(\.records), before.mapValues(\.records))
    }

    func testADeletedPlaylistCannotComeBackFromAnOlderCopy() {
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning")]), b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1))
        // B goes offline. A deletes the playlist.
        a.deletePlaylist("p1", at: at(5))
        sync(&a, at: at(6))
        // B comes back and has not touched it: the delete wins.
        let result = sync(&b, at: at(100))
        XCTAssertEqual(result.changes.playlistsToDelete, ["p1"])
        XCTAssertTrue(b.snapshot.playlists!.isEmpty)
        sync(&a, at: at(101))
        XCTAssertTrue(a.snapshot.playlists!.isEmpty)
    }

    func testTheLaterChangeWins() {
        var a = FakeMac("aaa", playlists: [playlist("p1", "Morning")]), b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1)); sync(&a, at: at(2))
        a.snapshot.playlists = [playlist("p1", "Morning A")]
        b.snapshot.playlists = [playlist("p1", "Morning B")]
        sync(&a, at: at(10))
        sync(&b, at: at(20))
        sync(&a, at: at(30))
        XCTAssertEqual(a.snapshot.playlists?.first?.name, "Morning B")
        XCTAssertEqual(b.snapshot.playlists?.first?.name, "Morning B")
    }

    func testAChangeAtTheSameMomentIsDecidedTheSameWayEverywhere() {
        let early = SyncRecord(value: .string("x"), changed: at(5), mac: "aaa")
        let late = SyncRecord(value: .string("y"), changed: at(5), mac: "bbb")
        XCTAssertTrue(early.wins(over: late))
        XCTAssertFalse(late.wins(over: early))
        let deleted = SyncRecord(value: nil, changed: at(5), deleted: true, mac: "aaa")
        XCTAssertTrue(deleted.wins(over: early))
        XCTAssertFalse(early.wins(over: deleted))
    }

    func testASettingChangedOnOneMacReachesTheOthers() {
        var a = FakeMac("aaa"), b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1))
        b.snapshot.settings?["appearance"] = .string("light")
        sync(&b, at: at(10))
        let result = sync(&a, at: at(11))
        XCTAssertEqual(result.changes.settings, ["appearance": .string("light")])
    }

    func testASettingANewerMuroAddsDoesNotOverrideOtherMacs() {
        var a = FakeMac("aaa"), b = FakeMac("bbb")
        sync(&a, at: at(0)); sync(&b, at: at(1))
        a.snapshot.settings?["newThing"] = .bool(true)
        sync(&a, at: at(10))
        // B updates and only then has the setting, with its default.
        b.snapshot.settings?["newThing"] = .bool(false)
        sync(&b, at: at(20))
        XCTAssertEqual(b.snapshot.settings?["newThing"], .bool(true))
    }

    func testTheLibraryListIsDownloadedChangedAndDeleted() {
        var a = FakeMac("aaa", library: ["w1": .object([:])]), b = FakeMac("bbb")
        sync(&a, at: at(0))
        let first = sync(&b, at: at(1))
        XCTAssertEqual(Array(first.changes.libraryToGet.keys), ["w1"])
        a.snapshot.library?["w1"] = .object(["pauseAfterSeconds": .number(10)])
        sync(&a, at: at(5))
        let second = sync(&b, at: at(6))
        XCTAssertEqual(second.changes.libraryToUpdate["w1"], .object(["pauseAfterSeconds": .number(10)]))
        a.snapshot.library?["w1"] = nil
        a.state?.deletions["library:w1"] = at(7)
        sync(&a, at: at(8))
        let third = sync(&b, at: at(9))
        XCTAssertEqual(third.changes.libraryToDelete, ["w1"])
    }

    // MARK: - A delete the other Mac cannot carry out yet

    /// A tester deleted a live wallpaper on one Mac and it stayed on the
    /// other (fredthechicken's Macs are a different bug; this is Igor's,
    /// 2026-12-01). The Mac that kept it was playing it, and on its next
    /// round it wrote the wallpaper down as its own change, which beat the
    /// delete and would have brought it back everywhere.
    func testADeleteIsNotUndoneByTheMacThatIsStillUsingTheWallpaper() {
        var a = FakeMac("aaa", library: ["w1": .object([:])])
        var b = FakeMac("bbb")
        sync(&a, at: at(0))
        sync(&b, at: at(1))
        XCTAssertNotNil(b.snapshot.library?["w1"])
        b.using = ["w1"]

        a.deleteWallpaper("w1", at: at(10))
        sync(&a, at: at(11))
        let kept = sync(&b, at: at(12))
        XCTAssertEqual(kept.changes.libraryToDelete, ["w1"])
        XCTAssertNotNil(b.snapshot.library?["w1"], "it is playing, so it stays for now")
        XCTAssertEqual(b.state?.keptInUse, ["library:w1"])

        // B's next round must not write it back as its own.
        let again = sync(&b, at: at(13))
        XCTAssertEqual(folder["bbb"]?.records["library:w1"]?.deleted, true)
        XCTAssertEqual(again.changes.libraryToDelete, ["w1"], "asked for again, round after round")
        XCTAssertEqual(again.changes.libraryDeleteRetried, ["w1"], "not news, so no backup")
        XCTAssertFalse(again.changes.takesAwayOrReplaces)

        // And A, which deleted it, must not be told to download it again.
        let back = sync(&a, at: at(14))
        XCTAssertTrue(back.changes.libraryToGet.isEmpty)
        XCTAssertNil(a.snapshot.library?["w1"])
    }

    func testTheDeleteHappensAsSoonAsTheWallpaperIsFree() {
        var a = FakeMac("aaa", library: ["w1": .object([:])])
        var b = FakeMac("bbb")
        sync(&a, at: at(0))
        sync(&b, at: at(1))
        b.using = ["w1"]
        a.deleteWallpaper("w1", at: at(10))
        sync(&a, at: at(11))
        sync(&b, at: at(12))
        XCTAssertNotNil(b.snapshot.library?["w1"])

        b.using = []
        sync(&b, at: at(13))
        XCTAssertNil(b.snapshot.library?["w1"], "free now, so it goes")
        XCTAssertTrue(b.state?.keptInUse.isEmpty ?? false)
        let after = sync(&b, at: at(14))
        XCTAssertTrue(after.changes.isEmpty)
        XCTAssertEqual(folder["bbb"]?.records["library:w1"]?.deleted, true)
    }

    /// Downloaded again on the Mac that deleted it: that is a real change,
    /// newer than the delete, so the wallpaper lives on both Macs again and
    /// the one that kept it stops holding the delete open.
    func testDownloadingItAgainBeatsTheKeptDelete() {
        var a = FakeMac("aaa", library: ["w1": .object([:])])
        var b = FakeMac("bbb")
        sync(&a, at: at(0))
        sync(&b, at: at(1))
        b.using = ["w1"]
        a.deleteWallpaper("w1", at: at(10))
        sync(&a, at: at(11))
        sync(&b, at: at(12))
        XCTAssertEqual(b.state?.keptInUse, ["library:w1"])

        a.snapshot.library?["w1"] = .object([:])
        sync(&a, at: at(20))
        let result = sync(&b, at: at(21))
        XCTAssertTrue(result.changes.libraryToDelete.isEmpty)
        XCTAssertTrue(b.state?.keptInUse.isEmpty ?? false)
        XCTAssertNotNil(b.snapshot.library?["w1"])
        XCTAssertEqual(folder["bbb"]?.records["library:w1"]?.deleted, false)
    }

    /// A state file written by a Muro that had no `keptInUse` must still
    /// read, or the Mac counts as joining again and sends every delete twice.
    func testOldStateFilesStillRead() throws {
        let old = #"{"applied":{},"deletions":{}}"#
        let state = try SyncCoding.decoder().decode(SyncState.self, from: Data(old.utf8))
        XCTAssertTrue(state.keptInUse.isEmpty)
    }

    // MARK: - Newer Muro and unknown records

    func testANewerMuroStopsEverything() {
        var a = FakeMac("aaa", likes: ["w1"])
        folder["zzz"] = SyncMacFile(format: SyncMacFile.currentFormat + 1, mac: "zzz", name: "New",
                                    muroVersion: "9.0", written: at(0), records: [:])
        let result = sync(&a, at: at(1))
        XCTAssertTrue(result.newerMuro)
        XCTAssertNil(result.file)
        XCTAssertNil(folder["aaa"])
    }

    func testRecordsOfAnUnknownKindAreKeptAndPassedOn() {
        let odd = SyncRecord(value: .string("later"), changed: at(0), mac: "zzz")
        folder["zzz"] = SyncMacFile(mac: "zzz", name: "New", muroVersion: "7.0", written: at(0),
                                    records: ["sticker:s1": odd])
        var a = FakeMac("aaa")
        let result = sync(&a, at: at(1))
        XCTAssertTrue(result.changes.isEmpty)
        XCTAssertEqual(folder["aaa"]?.records["sticker:s1"], odd)
    }

    func testAPlaylistWithFieldsFromANewerMuroIsNotSentBackEveryRound() throws {
        // The newer Mac's playlist has a field this Muro does not know.
        var value = try SyncValue(encoding: playlist("p1", "Morning"))
        if case .object(var fields) = value { fields["colour"] = .string("blue"); value = .object(fields) }
        let record = SyncRecord(value: value, changed: at(0), mac: "zzz")
        folder["zzz"] = SyncMacFile(mac: "zzz", name: "New", muroVersion: "6.4", written: at(0),
                                    records: ["playlist:p1": record])
        var a = FakeMac("aaa")
        sync(&a, at: at(1))
        XCTAssertEqual(a.snapshot.playlists?.first?.name, "Morning")
        // Nothing changed here, so nothing goes back, and the field survives.
        let again = sync(&a, at: at(2))
        XCTAssertTrue(again.changes.isEmpty)
        XCTAssertEqual(folder["aaa"]?.records["playlist:p1"], record)
    }

    // MARK: - Three Macs

    func testThreeMacsInAnyOrderEndTheSame() {
        var a = FakeMac("aaa", likes: ["w1"], playlists: [playlist("p1", "Morning")])
        var b = FakeMac("bbb", likes: ["w2"])
        var c = FakeMac("ccc", likes: ["w3"], playlists: [playlist("p3", "Evening")])
        sync(&a, at: at(0)); sync(&b, at: at(1)); sync(&c, at: at(2))
        a.unlike("w1", at: at(10))
        c.snapshot.playlists?.append(playlist("p4", "Rain"))
        b.deletePlaylist("p1", at: at(12))
        sync(&c, at: at(13)); sync(&a, at: at(14)); sync(&b, at: at(15))
        for _ in 0..<2 { sync(&a, at: at(20)); sync(&b, at: at(21)); sync(&c, at: at(22)) }
        for mac in [a, b, c] {
            XCTAssertEqual(mac.snapshot.likes, ["w2", "w3"], mac.id)
            XCTAssertEqual(Set(mac.snapshot.playlists!.map(\.id)), ["p3", "p4"], mac.id)
        }
        XCTAssertEqual(folder["aaa"]?.records, folder["bbb"]?.records)
        XCTAssertEqual(folder["bbb"]?.records, folder["ccc"]?.records)
    }

    // MARK: - Writing and reading

    func testATimeSurvivesBeingWrittenAndRead() throws {
        let odd = Date(timeIntervalSince1970: 1_800_000_000.123_456_7)
        let record = SyncRecord(value: .bool(true), changed: SyncCoding.stamp(odd), mac: "aaa")
        let data = try SyncCoding.encoder().encode(record)
        let back = try SyncCoding.decoder().decode(SyncRecord.self, from: data)
        XCTAssertEqual(back, record)
        XCTAssertFalse(back.wins(over: record))
        XCTAssertFalse(record.wins(over: back))
    }

    func testAPlaylistSurvivesTheTripThroughJSON() throws {
        let original = playlist("p1", "Morning", ["w1", "w2"])
        let value = try SyncValue(encoding: original)
        XCTAssertEqual(try value.decoded(as: Playlist.self), original)
    }
}

/// The folder in a person's cloud.
final class SyncFolderTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    private var base: URL!
    private var library: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        base = manager.temporaryDirectory.appendingPathComponent("muro-sync-tests-\(UUID().uuidString)", isDirectory: true)
        library = base.appendingPathComponent("Library", isDirectory: true)
        try manager.createDirectory(at: library, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? manager.removeItem(at: base)
    }

    private func place(_ name: String) throws -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testMakesItsOwnFolderWithAMarker() throws {
        let cloud = try place("iCloud Drive")
        let folder = try SyncFolder.prepare(picked: cloud, library: library)
        XCTAssertEqual(folder.lastPathComponent, SyncFolder.folderName)
        XCTAssertTrue(SyncFolder.isOurs(folder))
        XCTAssertTrue(SyncFolder.isReachable(folder))
        // Picking the Muro Sync folder itself uses it, rather than nesting another.
        XCTAssertEqual(try SyncFolder.prepare(picked: folder, library: library).path, folder.path)
    }

    func testRefusesAFolderWithTheNameThatHoldsOtherFiles() throws {
        let cloud = try place("Dropbox")
        let theirs = cloud.appendingPathComponent(SyncFolder.folderName, isDirectory: true)
        try manager.createDirectory(at: theirs, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: theirs.appendingPathComponent("notes.txt"))
        XCTAssertThrowsError(try SyncFolder.prepare(picked: cloud, library: library)) { error in
            XCTAssertEqual(error as? SyncFolder.FolderError, .folderInUse)
        }
    }

    func testRefusesMurosOwnFolder() {
        XCTAssertThrowsError(try SyncFolder.prepare(picked: library, library: library)) { error in
            XCTAssertEqual(error as? SyncFolder.FolderError, .insideLibrary)
        }
    }

    /// The top of Google Drive takes no files; only My Drive inside it does.
    /// Muro says so in words, rather than passing on macOS's message about
    /// the "Macs" folder it was making.
    func testAPlaceItCannotSaveInSaysSo() throws {
        let top = try place("GoogleDrive")
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: top.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: top.path) }
        XCTAssertThrowsError(try SyncFolder.prepare(picked: top, library: library)) { error in
            XCTAssertEqual(error as? SyncFolder.FolderError, .notWritable)
        }
        XCTAssertFalse(manager.fileExists(atPath: top.appendingPathComponent(SyncFolder.folderName).path))
    }

    /// The Download Folder, which `Masters` links to once moved. Muro sweeps
    /// what no wallpaper refers to out of it, and a Muro Sync folder inside
    /// would be swept away, from the cloud too.
    func testRefusesTheDownloadFolder() throws {
        let drive = try place("Drive")
        let downloads = drive.appendingPathComponent(DownloadFolder.folderName, isDirectory: true)
        try manager.createDirectory(at: downloads, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: library.appendingPathComponent("Masters"), withDestinationURL: downloads)
        XCTAssertThrowsError(try SyncFolder.prepare(picked: downloads, library: library)) { error in
            XCTAssertEqual(error as? SyncFolder.FolderError, .insideLibrary)
        }
        // Beside it, on the same drive, is fine.
        XCTAssertNoThrow(try SyncFolder.prepare(picked: drive, library: library))
    }

    func testAMissingFolderIsNotReachable() throws {
        let cloud = try place("Google Drive")
        let folder = try SyncFolder.prepare(picked: cloud, library: library)
        try manager.removeItem(at: cloud)
        XCTAssertFalse(SyncFolder.isReachable(folder))
        XCTAssertEqual(SyncFolder.readMacFiles(folder).files.count, 0)
    }

    func testWritesAndReadsMacFiles() throws {
        let folder = try SyncFolder.prepare(picked: try place("Cloud"), library: library)
        let record = SyncRecord(value: .bool(true), changed: SyncCoding.stamp(Date()), mac: "aaa")
        let file = SyncMacFile(mac: "aaa", name: "MacBook Air", muroVersion: "6.3",
                               written: SyncCoding.stamp(Date()), records: ["like:w1": record])
        try SyncFolder.write(file, to: folder)
        // A half-arrived file is skipped, not fatal.
        try Data("{ \"format\": 1, ".utf8).write(to: SyncFolder.macFileURL(folder, mac: "bbb"))
        let read = SyncFolder.readMacFiles(folder)
        XCTAssertEqual(read.files, [file])
        XCTAssertEqual(read.unreadable, 1)
    }

    func testTheMacIDIsStable() {
        let first = SyncIdentity.macID()
        XCTAssertEqual(first, SyncIdentity.macID())
        XCTAssertEqual(first.count, 20)
    }
    /// The whole way round, through real files in a real folder: two Macs,
    /// `SyncFolder` writing and reading their JSON, and a delete that the
    /// second Mac cannot carry out because it is playing the wallpaper. This
    /// is the shape of a tester's two Macs (2026-12-01), and it also proves
    /// the state file survives a write and a read with its kept list in it.
    func testADeleteSurvivesRealFilesWhileTheOtherMacIsPlayingIt() throws {
        let cloud = try place("Cloud")
        let folder = try SyncFolder.prepare(picked: cloud, library: library)
        let w1 = SyncKey.make(.library, "w1")

        var aState: SyncState?
        var bState: SyncState?
        var aLibrary: [String: SyncValue] = ["w1": .object([:])]
        var bLibrary: [String: SyncValue] = [:]

        func roundA(_ now: Date) throws -> SyncRound {
            let result = SyncEngine.round(
                snapshot: SyncSnapshot(likes: [], playlists: [], automations: [], settings: [:], library: aLibrary),
                state: aState, remote: SyncFolder.readMacFiles(folder).files,
                me: "aaa", name: "Mac A", muroVersion: "6.3", now: now
            )
            for (id, value) in result.changes.libraryToGet { aLibrary[id] = value }
            for id in result.changes.libraryToDelete { aLibrary[id] = nil }
            aState = result.state
            if let file = result.file { try SyncFolder.write(file, to: folder) }
            return result
        }
        /// B is playing w1, so it keeps it and writes the key down, the way
        /// `SyncController.apply` does.
        func roundB(_ now: Date, playing: Bool) throws -> SyncRound {
            let result = SyncEngine.round(
                snapshot: SyncSnapshot(likes: [], playlists: [], automations: [], settings: [:], library: bLibrary),
                state: bState, remote: SyncFolder.readMacFiles(folder).files,
                me: "bbb", name: "Mac B", muroVersion: "6.3", now: now
            )
            for (id, value) in result.changes.libraryToGet { bLibrary[id] = value }
            var kept: Set<String> = []
            for id in result.changes.libraryToDelete {
                if playing, bLibrary[id] != nil { kept.insert(SyncKey.make(.library, id)); continue }
                bLibrary[id] = nil
            }
            bState = result.state
            bState?.keptInUse.subtract(result.changes.libraryToDelete.map { SyncKey.make(.library, $0) })
            bState?.keptInUse.formUnion(kept)
            // Saved and read back, like the app's state.json.
            let data = try SyncCoding.encoder().encode(bState)
            bState = try SyncCoding.decoder().decode(SyncState.self, from: data)
            if let file = result.file { try SyncFolder.write(file, to: folder) }
            return result
        }

        _ = try roundA(at(0))
        _ = try roundB(at(1), playing: false)
        XCTAssertNotNil(bLibrary["w1"])

        aLibrary["w1"] = nil
        aState?.deletions[w1] = at(10)
        _ = try roundA(at(11))
        let kept = try roundB(at(12), playing: true)
        XCTAssertEqual(kept.changes.libraryToDelete, ["w1"])
        XCTAssertNotNil(bLibrary["w1"])
        XCTAssertEqual(bState?.keptInUse, [w1], "and it came back through JSON")

        // Three more rounds of both Macs: the delete must hold all the way.
        for (index, time) in [at(13), at(14), at(15)].enumerated() {
            _ = try roundB(time, playing: true)
            _ = try roundA(time.addingTimeInterval(0.5))
            XCTAssertNil(aLibrary["w1"], "round \(index): it came back on the Mac that deleted it")
            let onDisk = SyncFolder.readMacFiles(folder).files
            for file in onDisk {
                XCTAssertEqual(file.records[w1]?.deleted, true, "round \(index): \(file.mac) put it back")
            }
        }

        // B stops playing it: now it goes, and stays gone.
        _ = try roundB(at(20), playing: false)
        XCTAssertNil(bLibrary["w1"])
        XCTAssertTrue(bState?.keptInUse.isEmpty ?? false)
        let last = try roundA(at(21))
        XCTAssertTrue(last.changes.isEmpty)
    }
}
