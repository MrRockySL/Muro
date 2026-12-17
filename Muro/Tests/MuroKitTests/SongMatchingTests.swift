import CoreGraphics
import XCTest
@testable import MuroKit

/// Match the Song (6.4): reading the music apps, choosing the song on screen,
/// finding covers, the colours and their names, and the cache.
final class SongMatchingTests: XCTestCase {
    // MARK: - What the apps say

    func testSpotifyNotificationIsRead() {
        let report = PlayerReports.spotify([
            "Player State": "Playing",
            "Track ID": "spotify:track:4uLU6hMCjMI75M1A2tKUQC",
            "Name": "Mr. Brightside",
            "Artist": "The Killers",
            "Album": "Hot Fuss",
        ])
        XCTAssertEqual(report.state, .playing)
        XCTAssertFalse(report.isAd)
        XCTAssertEqual(report.track?.identity, "spotify:track:4uLU6hMCjMI75M1A2tKUQC")
        XCTAssertEqual(report.track?.spotifyID, "spotify:track:4uLU6hMCjMI75M1A2tKUQC")
        XCTAssertEqual(report.track?.name, "Mr. Brightside")
        XCTAssertEqual(report.track?.cacheIdentity, "spotify|spotify:track:4uLU6hMCjMI75M1A2tKUQC")
    }

    func testSpotifyAdvertChangesNothing() {
        let report = PlayerReports.spotify([
            "Player State": "Playing", "Track ID": "spotify:ad:000000012c603a6600000020316a17a1",
        ])
        XCTAssertTrue(report.isAd)
        XCTAssertNil(report.track)
    }

    func testAppleMusicNotificationIsRead() {
        let report = PlayerReports.appleMusic([
            "Player State": "Paused",
            "Name": "Highway to Hell",
            "Album Artist": "AC/DC",
            "Album": "Highway to Hell",
            "PersistentID": NSNumber(value: -3_242_884_455_993_377_321 as Int64),
            "Store URL": "itms://itunes.com/album?p=574050396&i=574050602",
        ])
        XCTAssertEqual(report.state, .paused)
        XCTAssertEqual(report.track?.artist, "AC/DC", "the album artist stands in for a missing artist")
        XCTAssertEqual(report.track?.identity, "-3242884455993377321")
        XCTAssertEqual(report.track?.storeURL, "itms://itunes.com/album?p=574050396&i=574050602")
    }

    func testAppleMusicStoppedWithNoSongHasNoTrack() {
        let report = PlayerReports.appleMusic(["Player State": "Stopped"])
        XCTAssertEqual(report.state, .stopped)
        XCTAssertNil(report.track)
    }

    func testStatesAreReadInAnyCase() {
        XCTAssertEqual(PlayerState(word: "playing"), .playing)
        XCTAssertEqual(PlayerState(word: "Fast Forwarding"), .playing)
        XCTAssertEqual(PlayerState(word: "PAUSED"), .paused)
        XCTAssertNil(PlayerState(word: "spinning"))
    }

    func testScriptAnswerIsRead() {
        let spotify = PlayerReports.fromScript(
            "playing\nspotify:track:abc\nSong\nArtist\nAlbum\nhttps://i.scdn.co/image/xyz\n", player: .spotify
        )
        XCTAssertEqual(spotify?.state, .playing)
        XCTAssertEqual(spotify?.track?.artworkURL, "https://i.scdn.co/image/xyz")
        let stopped = PlayerReports.fromScript("stopped", player: .appleMusic)
        XCTAssertEqual(stopped?.state, .stopped)
        XCTAssertNil(stopped?.track)
        XCTAssertNil(PlayerReports.fromScript("", player: .spotify), "a closed app prints nothing")
    }

    func testAppleScriptPersistentIDMatchesTheNotifications() {
        // AppleScript gives the 64 bits in hexadecimal; the notification as a
        // signed number. A song asked about and then heard of is one song.
        let fromScript = PlayerReports.fromScript(
            "playing\nD2FF1F7A0B3C4D5E\nSong\nArtist\nAlbum", player: .appleMusic
        )
        let bits = UInt64("D2FF1F7A0B3C4D5E", radix: 16)!
        XCTAssertEqual(fromScript?.track?.identity, String(Int64(bitPattern: bits)))
    }

    // MARK: - The song on screen

    private func track(_ player: MusicPlayer, _ id: String) -> SongTrack {
        SongTrack(player: player, identity: id, name: id, artist: "A", album: "B")
    }

    private func report(_ state: PlayerState, _ track: SongTrack?) -> PlayerReport {
        PlayerReport(state: state, track: track)
    }

    func testThePlayingAppWins() {
        var follower = SongFollower(allowed: [.appleMusic, .spotify])
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(follower.report(report(.playing, track(.spotify, "s1")), from: .spotify, at: t0))
        XCTAssertEqual(follower.showing?.identity, "s1")
        // Apple Music starts later: it wins.
        XCTAssertTrue(follower.report(report(.playing, track(.appleMusic, "m1")), from: .appleMusic, at: t0 + 5))
        XCTAssertEqual(follower.showing?.identity, "m1")
        // Apple Music pauses: Spotify still plays, so Spotify's song shows.
        XCTAssertTrue(follower.report(report(.paused, track(.appleMusic, "m1")), from: .appleMusic, at: t0 + 9))
        XCTAssertEqual(follower.showing?.identity, "s1")
    }

    func testAPauseKeepsTheColours() {
        var follower = SongFollower(allowed: [.spotify])
        follower.report(report(.playing, track(.spotify, "s1")), from: .spotify, at: Date())
        XCTAssertFalse(follower.report(report(.paused, track(.spotify, "s1")), from: .spotify, at: Date()))
        XCTAssertEqual(follower.showing?.identity, "s1")
        XCTAssertEqual(follower.showingState, .paused)
        // Stopped with no song: the colours still stay.
        XCTAssertFalse(follower.report(report(.stopped, nil), from: .spotify, at: Date()))
        XCTAssertEqual(follower.showing?.identity, "s1")
    }

    func testQuittingTakesTheSongAway() {
        var follower = SongFollower(allowed: [.spotify])
        follower.report(report(.playing, track(.spotify, "s1")), from: .spotify, at: Date())
        XCTAssertTrue(follower.quit(.spotify))
        XCTAssertNil(follower.showing)
    }

    func testAPausedSongShowsOnlyAtTheStart() {
        var later = SongFollower(allowed: [.spotify])
        XCTAssertFalse(later.report(report(.paused, track(.spotify, "s1")), from: .spotify, at: Date()))
        XCTAssertNil(later.showing, "a paused app noticed later does not push its song over the wallpaper")
        var start = SongFollower(allowed: [.spotify])
        XCTAssertTrue(start.report(report(.paused, track(.spotify, "s1")), from: .spotify, at: Date(), initial: true))
        XCTAssertEqual(start.showing?.identity, "s1")
    }

    func testAnAdvertKeepsTheSongBeforeIt() {
        var follower = SongFollower(allowed: [.spotify])
        follower.report(report(.playing, track(.spotify, "s1")), from: .spotify, at: Date())
        XCTAssertFalse(follower.report(PlayerReport(state: .playing, track: nil, isAd: true), from: .spotify, at: Date()))
        XCTAssertEqual(follower.showing?.identity, "s1")
    }

    func testAnAppSwitchedOffIsIgnored() {
        var follower = SongFollower(allowed: [.appleMusic])
        XCTAssertFalse(follower.report(report(.playing, track(.spotify, "s1")), from: .spotify, at: Date()))
        XCTAssertNil(follower.showing)
        // Switched on in Settings: its song shows at once.
        XCTAssertTrue(follower.allow([.appleMusic, .spotify]))
        XCTAssertEqual(follower.showing?.identity, "s1")
        XCTAssertTrue(follower.allow([.appleMusic]))
        XCTAssertNil(follower.showing)
    }

    func testTheSameSongToldAgainKeepsItsCoverLink() {
        var follower = SongFollower(allowed: [.spotify])
        var first = track(.spotify, "s1")
        first.artworkURL = "https://i.scdn.co/image/xyz"
        follower.report(report(.playing, first), from: .spotify, at: Date())
        XCTAssertFalse(follower.report(report(.paused, track(.spotify, "s1")), from: .spotify, at: Date()))
        XCTAssertEqual(follower.showing?.artworkURL, "https://i.scdn.co/image/xyz")
    }

    func testANewSongWhilePausedChangesTheColours() {
        var follower = SongFollower(allowed: [.spotify])
        follower.report(report(.playing, track(.spotify, "s1")), from: .spotify, at: Date())
        follower.report(report(.paused, track(.spotify, "s1")), from: .spotify, at: Date())
        XCTAssertTrue(follower.report(report(.paused, track(.spotify, "s2")), from: .spotify, at: Date()))
        XCTAssertEqual(follower.showing?.identity, "s2")
    }

    // MARK: - Covers

    func testSpotifyCoverLookup() {
        XCTAssertEqual(
            SongCovers.spotifyLookupURL(for: "spotify:track:4uLU6hMCjMI75M1A2tKUQC")?.absoluteString,
            "https://open.spotify.com/oembed?url=https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC"
        )
        XCTAssertNotNil(SongCovers.spotifyLookupURL(for: "spotify:episode:5Xt5DXGzch68nYYamXrNxZ"))
        XCTAssertNil(SongCovers.spotifyLookupURL(for: "spotify:local:Artist:Album:Song:200"))
        XCTAssertNil(SongCovers.spotifyLookupURL(for: "spotify:ad:123"))
        let answer = Data(#"{"thumbnail_url":"https://image-cdn.spotifycdn.com/image/ab67616d00001e02"}"#.utf8)
        XCTAssertEqual(
            SongCovers.artworkURL(spotifyAnswer: answer)?.absoluteString,
            "https://image-cdn.spotifycdn.com/image/ab67616d00001e02"
        )
    }

    func testAppleStoreLinkLookup() {
        XCTAssertEqual(
            SongCovers.lookupURL(storeURL: "itms://itunes.com/album?p=574050396&i=574050602")?.absoluteString,
            "https://itunes.apple.com/lookup?id=574050602"
        )
        XCTAssertEqual(
            SongCovers.lookupURL(storeURL: "https://music.apple.com/us/album/hot-fuss/id1440857781")?.absoluteString,
            "https://itunes.apple.com/lookup?id=1440857781"
        )
        XCTAssertNil(SongCovers.lookupURL(storeURL: "itms://itunes.com/album?p=abc"))
    }

    func testITunesAnswerPicksTheMatchingAlbumAtSixHundred() {
        let answer = Data("""
        {"resultCount":2,"results":[
          {"artistName":"Tribute Band","collectionName":"Nevermind (Covers)","artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100bb.jpg"},
          {"artistName":"Nirvana","collectionName":"Nevermind (Remastered)","artworkUrl100":"https://is1-ssl.mzstatic.com/b/100x100bb.jpg"}
        ]}
        """.utf8)
        XCTAssertEqual(
            SongCovers.artworkURL(itunesAnswer: answer, artist: "Nirvana", album: "Nevermind")?.absoluteString,
            "https://is1-ssl.mzstatic.com/b/600x600bb.jpg"
        )
        // Nothing matches: the first answer, as the demo took it.
        XCTAssertEqual(
            SongCovers.artworkURL(itunesAnswer: answer, artist: "Someone Else", album: "Other")?.absoluteString,
            "https://is1-ssl.mzstatic.com/a/600x600bb.jpg"
        )
        XCTAssertNil(SongCovers.artworkURL(itunesAnswer: Data(#"{"resultCount":0,"results":[]}"#.utf8)))
    }

    func testOnlySecureLinksAreFetched() {
        let answer = Data(#"{"thumbnail_url":"http://example.com/cover.jpg"}"#.utf8)
        XCTAssertNil(SongCovers.artworkURL(spotifyAnswer: answer))
    }

    func testSearchesAreBuiltFromTheNames() {
        let album = SongCovers.albumSearchURL(artist: "AC/DC", album: "Highway to Hell")
        XCTAssertEqual(album?.host, "itunes.apple.com")
        XCTAssertTrue(album?.absoluteString.contains("entity=album") == true)
        XCTAssertNil(SongCovers.albumSearchURL(artist: "", album: ""))
        XCTAssertNil(SongCovers.songSearchURL(artist: "AC/DC", song: ""))
    }

    // MARK: - Colours

    /// A picture of four flat blocks, for the colour reader.
    private func blocks(_ colours: [(UInt8, UInt8, UInt8)]) -> CGImage {
        let side = 64
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let index = (y < side / 2 ? 0 : 2) + (x < side / 2 ? 0 : 1)
                let (r, g, b) = colours[index]
                let at = (y * side + x) * 4
                bytes[at] = r
                bytes[at + 1] = g
                bytes[at + 2] = b
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    func testColoursAreSixteenAndTheSameEveryTime() {
        let image = blocks([(220, 40, 40), (30, 30, 200), (240, 200, 30), (20, 20, 20)])
        let first = SongPalette.colours(from: image)
        let second = SongPalette.colours(from: image)
        XCTAssertEqual(first.count, 16)
        XCTAssertEqual(first, second)
        for colour in first {
            for channel in [colour.x, colour.y, colour.z] {
                XCTAssertGreaterThanOrEqual(channel, 0)
                XCTAssertLessThanOrEqual(channel, 1)
            }
        }
    }

    func testTheNameOfColoursIsStable() {
        let colours = SongPalette.quantized(SongPalette.midnight)
        XCTAssertEqual(SongPalette.key(for: colours), SongPalette.key(for: colours))
        XCTAssertEqual(SongPalette.key(for: colours).count, 16)
        var other = colours
        other[0].x = min(1, other[0].x + 2 / 255)
        XCTAssertNotEqual(SongPalette.key(for: colours), SongPalette.key(for: other))
        // Rounding to a video's 256 steps does not change the name twice.
        XCTAssertEqual(SongPalette.quantized(colours), colours)
    }

    func testTheLoopEndsWhereItStarts() {
        let start = SongMotion.points(angle: SongMotion.angle(frame: 0))
        let end = SongMotion.points(angle: SongMotion.angle(frame: SongMotion.frameCount))
        XCTAssertEqual(start.count, 16)
        for (a, b) in zip(start, end) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-5)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-5)
        }
        // The corners never move.
        let later = SongMotion.points(angle: 1.3)
        for corner in [0, 3, 12, 15] {
            XCTAssertEqual(later[corner], start[corner])
        }
    }

    func testTheQuickVideoShowsTheFullLoopsMoments() {
        // Its frames are the full loop's every fourth, at the same times, so
        // the full loop takes over from it where it is.
        let step = SongMotion.framesPerSecond / SongMotion.quickFramesPerSecond
        XCTAssertEqual(step * SongMotion.quickFramesPerSecond, SongMotion.framesPerSecond)
        XCTAssertEqual(SongMotion.frameCount(fps: SongMotion.quickFramesPerSecond) * step, SongMotion.frameCount)
        for frame in 0 ..< SongMotion.frameCount(fps: SongMotion.quickFramesPerSecond) {
            XCTAssertEqual(
                SongMotion.angle(frame: frame, fps: SongMotion.quickFramesPerSecond),
                SongMotion.angle(frame: frame * step),
                accuracy: 1e-12
            )
        }
        // And it loops without a seam too.
        let start = SongMotion.points(angle: SongMotion.angle(frame: 0, fps: SongMotion.quickFramesPerSecond))
        let end = SongMotion.points(angle: SongMotion.angle(
            frame: SongMotion.frameCount(fps: SongMotion.quickFramesPerSecond), fps: SongMotion.quickFramesPerSecond
        ))
        for (a, b) in zip(start, end) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-5)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-5)
        }
    }

    // MARK: - The cache

    private func scratchCache(max: Int) throws -> SongCache {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("muro-song-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return SongCache(folder: folder, maxVideos: max)
    }

    func testTheCacheKeepsTheNewestAndWhatIsOnScreen() throws {
        let cache = try scratchCache(max: 2)
        for (index, key) in ["a", "b", "c"].enumerated() {
            try Data("v".utf8).write(to: cache.video(for: key))
            try Data("p".utf8).write(to: cache.still(for: key))
            let used = Date(timeIntervalSince1970: 1000 + Double(index) * 100)
            for url in [cache.video(for: key), cache.still(for: key)] {
                try FileManager.default.setAttributes([.modificationDate: used], ofItemAtPath: url.path)
            }
        }
        // "a" is the oldest but on screen; "b" goes instead.
        cache.prune(keeping: ["a"])
        XCTAssertTrue(cache.has("a"))
        XCTAssertFalse(cache.has("b"))
        XCTAssertTrue(cache.has("c"))
    }

    func testQuickVideosStayOutOfTheCacheCount() throws {
        let cache = try scratchCache(max: 1)
        let manager = FileManager.default
        // The engine tells a song's videos apart by file name.
        XCTAssertNotEqual(cache.quickVideo(for: "a").lastPathComponent, cache.video(for: "a").lastPathComponent)
        XCTAssertNotEqual(cache.quickVideo(for: "a").deletingLastPathComponent(), cache.folder)
        try manager.createDirectory(at: cache.quickVideo(for: "a").deletingLastPathComponent(), withIntermediateDirectories: true)
        for key in ["a", "b", "c"] { try Data("q".utf8).write(to: cache.quickVideo(for: key)) }
        let unfinished = cache.quickVideo(for: "a").deletingLastPathComponent().appendingPathComponent(".making-x.mov")
        try Data("q".utf8).write(to: unfinished)
        try Data("v".utf8).write(to: cache.video(for: "d"))
        try Data("p".utf8).write(to: cache.still(for: "d"))
        // Not counted: one set and three quick videos, with room for one.
        cache.prune(keeping: [])
        XCTAssertTrue(cache.has("d"))
        XCTAssertFalse(cache.has("a"), "a quick video is not a made set")
        // All go but the one on screen, and one still being written.
        cache.removeQuickVideos(keeping: "b")
        XCTAssertFalse(manager.fileExists(atPath: cache.quickVideo(for: "a").path))
        XCTAssertTrue(manager.fileExists(atPath: cache.quickVideo(for: "b").path))
        XCTAssertFalse(manager.fileExists(atPath: cache.quickVideo(for: "c").path))
        XCTAssertTrue(manager.fileExists(atPath: unfinished.path))
        // At launch, nothing is being made: what a quit left goes too.
        let unfinishedLoop = cache.folder.appendingPathComponent(".making-y.mov")
        try Data("v".utf8).write(to: unfinishedLoop)
        cache.removeLeftovers()
        XCTAssertFalse(manager.fileExists(atPath: cache.quickVideo(for: "b").path))
        XCTAssertFalse(manager.fileExists(atPath: unfinished.path))
        XCTAssertFalse(manager.fileExists(atPath: unfinishedLoop.path))
        XCTAssertTrue(cache.has("d"))
    }

    func testTheCacheRemembersASongsColours() throws {
        let cache = try scratchCache(max: 40)
        XCTAssertNil(cache.colours(forSong: "spotify|x"))
        let colours = SongPalette.quantized(SongPalette.midnight)
        cache.remember(colours, forSong: "spotify|x")
        let back = try XCTUnwrap(cache.colours(forSong: "spotify|x"))
        XCTAssertEqual(SongPalette.key(for: SongPalette.quantized(back)), SongPalette.key(for: colours))
        cache.remember(Array(colours.prefix(3)), forSong: "spotify|bad")
        XCTAssertNil(cache.colours(forSong: "spotify|bad"), "only a whole set of 16 is kept")
    }
}
