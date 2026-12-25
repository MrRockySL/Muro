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

    // A cover's lookup that is slow is asked again beside the first time.

    /// Counts the tries, and gives each its own answer after its own time.
    private actor Lookup {
        private(set) var asked = 0
        private let answers: [(after: TimeInterval, Data??)]
        init(_ answers: [(after: TimeInterval, Data??)]) { self.answers = answers }

        func ask() async -> Data?? {
            let answer = answers[min(asked, answers.count - 1)]
            asked += 1
            try? await Task.sleep(for: .seconds(answer.after))
            return Task.isCancelled ? nil : answer.1
        }
    }

    private func firstAnswer(_ answers: [(after: TimeInterval, Data??)]) async -> (Data?, asked: Int, seconds: TimeInterval) {
        let lookup = Lookup(answers), began = Date()
        let answer = await SongCovers.firstAnswer(askAgainAfter: [0.1, 0.3]) { await lookup.ask() }
        return (answer, await lookup.asked, Date().timeIntervalSince(began))
    }

    func testAQuickCoverIsAskedForOnce() async {
        let quick = await firstAnswer([(0, .some(Data([1])))])
        XCTAssertEqual(quick.0, Data([1]))
        XCTAssertEqual(quick.asked, 1)
    }

    func testASlowCoverIsAskedForAgain() async {
        let slow = await firstAnswer([(5, .some(Data([1]))), (0, .some(Data([2])))])
        XCTAssertEqual(slow.0, Data([2]), "the second try answered first")
        XCTAssertLessThan(slow.seconds, 2, "the first is not waited for")
    }

    func testNothingToFindIsAnAnswerAndNoAnswerIsNot() async {
        let nothing = await firstAnswer([(0, .some(nil)), (0, .some(Data([2])))])
        XCTAssertNil(nothing.0, "the server knows no cover")
        XCTAssertEqual(nothing.asked, 1, "the next place is looked in at once")
        let lost = await firstAnswer([(0, nil), (0, .some(Data([2])))])
        XCTAssertEqual(lost.0, Data([2]), "the first try got no answer")
        let none = await firstAnswer([(0, nil)])
        XCTAssertNil(none.0)
        XCTAssertEqual(none.asked, 3, "every try got no answer")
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

    // MARK: - The picture, then the quick video

    /// The owner's M2, measured 2026-12-20: 5.3 ms a 1920 by 1080 frame for
    /// a loop, 3.6 ms for a quick video.
    private let m2 = SongMakingSpeed(full: 0.0053 / 2.0736, quick: 0.0036 / 2.0736)
    private let fullHD = 1920 * 1080

    private func making(_ frames: Int, _ speed: Double, pixels: Int) -> Double {
        Double(frames) * speed * Double(pixels) / 1_000_000
    }

    func testAPictureShowsTheMomentTheScreensAreAt() {
        // Nothing on screen yet: the loop's start.
        XCTAssertEqual(SongMaking.frame(at: nil, loopSeconds: 15, fps: 24), 0)
        XCTAssertEqual(SongMaking.frame(at: .nan, loopSeconds: 15, fps: 24), 0)
        XCTAssertEqual(SongMaking.frame(at: -1, loopSeconds: 15, fps: 24), 0)
        XCTAssertEqual(SongMaking.frame(at: 7.3, loopSeconds: 15, fps: 24), 175)
        // The Cover Wall's minute on screen, a look of 15 seconds coming:
        // the same moment of its own loop.
        XCTAssertEqual(SongMaking.frame(at: 44, loopSeconds: 15, fps: 20), 280)
        // Never past the loop's last frame.
        XCTAssertEqual(SongMaking.frame(at: 14.9999, loopSeconds: 15, fps: 20), 0)
        // The moment a picture shows is that picture's own frame, so the
        // next song's picture stands exactly where this one's does.
        for look in SongLook.allCases {
            for frame in 0 ..< look.frameCount {
                let time = Double(frame) / Double(look.framesPerSecond)
                XCTAssertEqual(
                    SongMaking.frame(at: time, loopSeconds: look.loopSeconds, fps: look.framesPerSecond), frame
                )
            }
        }
    }

    func testAQuickVideoBeginsWithThePictureOnScreen() throws {
        for look in [SongLook.vinyl, .colors, .coverWall] {
            let fps = look.framesPerSecond, loop = Double(look.loopSeconds)
            for frame in stride(from: 0, to: look.frameCount, by: 17) {
                let window = try XCTUnwrap(SongMaking.quickWindow(
                    from: frame, loopSeconds: look.loopSeconds, fps: fps, pixels: fullHD, speed: m2
                ))
                XCTAssertEqual(window.firstFrame, frame)
                // The engine starts it at that very frame.
                let start = Double(frame) / Double(fps), end = start + Double(window.frames) / Double(fps)
                XCTAssertEqual(LoopRange.joinTime(now: start, loop: loop, start: start, end: end), start)
                // Its loop is made while it plays, and takes over from it at
                // the same moment, maybe round the loop's end.
                let made = start + 0.15 + making(look.frameCount, m2.full, pixels: fullHD)
                XCTAssertGreaterThan(end - made, SongMaking.takeoverSeconds + 0.5, "\(look) from \(frame)")
                XCTAssertEqual(
                    LoopRange.joinTime(now: made, loop: loop, start: 0, end: loop),
                    made.truncatingRemainder(dividingBy: loop), accuracy: 1e-9
                )
            }
        }
        // A frame past the loop's end is one of its start.
        XCTAssertEqual(
            SongMaking.quickWindow(from: 365, loopSeconds: 15, fps: 24, pixels: fullHD, speed: m2)?.firstFrame, 5
        )
    }

    func testAQuickVideoIsQuick() throws {
        for look in SongLook.allCases {
            let window = try XCTUnwrap(SongMaking.quickWindow(
                from: 0, loopSeconds: look.loopSeconds, fps: look.framesPerSecond, pixels: fullHD, speed: m2
            ))
            // Well under the loop, and made in about a second.
            XCTAssertLessThan(Double(window.frames), Double(look.frameCount) * 0.9, look.rawValue)
            XCTAssertLessThan(making(window.frames, m2.quick, pixels: fullHD), look == .coverWall ? 1.2 : 0.8, look.rawValue)
        }
    }

    func testASlowMacMakesTheLoopStraightAway() {
        let slow = SongMakingSpeed(full: 0.05, quick: 0.04)
        XCTAssertNil(SongMaking.quickWindow(from: 0, loopSeconds: 15, fps: 24, pixels: fullHD, speed: slow))
    }

    func testABiggerScreenGetsALongerQuickVideo() throws {
        let small = try XCTUnwrap(SongMaking.quickWindow(from: 0, loopSeconds: 15, fps: 20, pixels: fullHD, speed: m2))
        let big = try XCTUnwrap(SongMaking.quickWindow(from: 0, loopSeconds: 15, fps: 20, pixels: 2560 * 1440, speed: m2))
        XCTAssertGreaterThan(big.frames, small.frames)
    }

    /// The owner's Mac, 2026-12-24: a quick video made while another app had
    /// the video encoder took 4.87 seconds, and the speed learned from it
    /// said quick videos were not worth making. None was made again, so
    /// nothing could ever put it right.
    func testOneBadMomentNeverStopsTheQuickVideos() throws {
        let owners = SongMakingSpeed(full: 0.0026, quick: 0.013773)
        for size in [SongLookSize(width: 1920, height: 1080), SongLookSize(width: 2560, height: 1656)] {
            XCTAssertNotNil(SongMaking.quickWindow(
                from: 0, loopSeconds: 15, fps: 20, pixels: size.width * size.height, speed: owners
            ))
        }
        // The same moment on a Mac that has learned nothing wrong yet.
        var speed = m2
        speed.learn(seconds: 4.87, frames: 101, pixels: 2560 * 1656, quick: true)
        XCTAssertLessThanOrEqual(speed.quick, m2.quick * 1.5 + 1e-9)
        XCTAssertNotNil(SongMaking.quickWindow(from: 0, loopSeconds: 15, fps: 20, pixels: 2560 * 1656, speed: speed))
        // A few songs later the number is right again, the owner's too.
        for wrong in [speed, owners] {
            var speed = wrong
            for _ in 0 ..< 8 {
                speed.learn(seconds: making(100, m2.quick, pixels: fullHD), frames: 100, pixels: fullHD, quick: true)
            }
            XCTAssertEqual(speed.quick, m2.quick, accuracy: m2.quick * 0.05)
        }
    }

    func testTheMakingSpeedLearnsHalfOfEachMaking() {
        var speed = SongMakingSpeed(full: 0.004, quick: 0.002)
        // 300 frames of 2 million pixels in 1.8 s: 3 ms a megapixel.
        speed.learn(seconds: 1.8, frames: 300, pixels: 2_000_000, quick: false)
        XCTAssertEqual(speed.full, 0.0035, accuracy: 1e-9)
        XCTAssertEqual(speed.quick, 0.002)
        speed.learn(seconds: 0.4, frames: 100, pixels: 2_000_000, quick: true)
        XCTAssertEqual(speed.quick, 0.002, accuracy: 1e-9)
        // A making that took a sleep is not speed: it counts as twice what
        // was thought.
        speed.learn(seconds: 3600, frames: 300, pixels: 2_000_000, quick: false)
        XCTAssertEqual(speed.full, 0.0035 * 1.5, accuracy: 1e-9)
        // Nothing measured, nothing learned.
        let before = speed
        speed.learn(seconds: 0, frames: 300, pixels: 2_000_000, quick: false)
        XCTAssertEqual(speed, before)
        // A Mac that really is four times slower gets there all the same.
        for _ in 0 ..< 10 { speed.learn(seconds: 8.4, frames: 300, pixels: 2_000_000, quick: false) }
        XCTAssertEqual(speed.full, 0.014, accuracy: 0.0002)
    }

    func testAJoiningVideoShowsTheSameMoment() {
        // A full loop holds every moment.
        XCTAssertEqual(LoopRange.joinTime(now: 7.25, loop: 15, start: 0, end: 15), 7.25)
        // A longer loop on screen (the Cover Wall's minute): the same moment
        // of the joining one's own.
        XCTAssertEqual(LoopRange.joinTime(now: 44, loop: 15, start: 0, end: 15), 14, accuracy: 1e-9)
        // A quick video, from 7 to 11 seconds into its loop.
        XCTAssertEqual(LoopRange.joinTime(now: 7.6, loop: 15, start: 7, end: 11), 7.6)
        // One running past its loop's end: the screens came round to the
        // loop's start while it was made.
        XCTAssertEqual(LoopRange.joinTime(now: 0.4, loop: 15, start: 13.8, end: 17.8), 15.4, accuracy: 1e-9)
        // Its loop taking over from it there, at the same moment.
        XCTAssertEqual(LoopRange.joinTime(now: 15.4, loop: 15, start: 0, end: 15), 0.4, accuracy: 1e-9)
        // A moment it does not hold: from its first frame.
        XCTAssertEqual(LoopRange.joinTime(now: 3, loop: 15, start: 7, end: 11), 7)
        XCTAssertEqual(LoopRange.joinTime(now: .nan, loop: 15, start: 7, end: 11), 7)
    }

    // MARK: - What the screens show

    private func picture(_ key: String, frame: Int = 40) throws -> SongPicture {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return SongPicture(key: key, frame: frame, fps: 20, image: try XCTUnwrap(context.makeImage()))
    }

    func testASongIsAPictureUntilItsVideoIsThere() throws {
        let wide = SongLookSize(width: 1920, height: 1080), tall = SongLookSize(width: 2560, height: 1656)
        let video = URL(fileURLWithPath: "/songs/a.mov"), own = URL(fileURLWithPath: "/songs/a-wide.mov")
        let main = try picture("a"), small = try picture("a-wide")
        var there: Set<URL> = []
        func shown(_ scene: SongScene, on shape: SongLookSize) -> SongScene.Shown? {
            scene.shown(on: shape) { there.contains($0) }?.what
        }
        var scene = SongScene(main: .init(picture: main), shapes: [wide: .init(picture: small)], loopSeconds: 15)
        XCTAssertEqual(shown(scene, on: tall), .picture(main))
        XCTAssertEqual(shown(scene, on: wide), .picture(small))
        // The main screen's video is made. The other screen keeps its own
        // picture: the main one's video has everything somewhere else.
        scene.main = .init(video: video)
        there = [video]
        XCTAssertEqual(shown(scene, on: tall), .video(video))
        XCTAssertEqual(shown(scene, on: wide), .picture(small))
        XCTAssertEqual(scene.shown(on: wide) { there.contains($0) }?.madeFor, wide)
        // Then its own.
        scene.shapes[wide] = .init(video: own)
        there = [video, own]
        XCTAssertEqual(shown(scene, on: wide), .video(own))
        XCTAssertNil(scene.shown(on: tall) { there.contains($0) }?.madeFor)
        // Its file taken away meanwhile: the main one, cut at its edges, and
        // with that gone too, nothing of the song.
        there = [video]
        XCTAssertEqual(shown(scene, on: wide), .video(video))
        there = []
        XCTAssertNil(shown(scene, on: wide))
        XCTAssertNil(shown(scene, on: tall))
        // A screen that came after the song was drawn shows the main one's.
        scene = SongScene(main: .init(picture: main), loopSeconds: 15)
        XCTAssertEqual(shown(scene, on: wide), .picture(main))
    }

    func testAPictureIsTheSameByItsNameAndMoment() throws {
        XCTAssertEqual(try picture("a"), try picture("a"))
        XCTAssertNotEqual(try picture("a"), try picture("b"))
        XCTAssertNotEqual(try picture("a"), try picture("a", frame: 41))
        XCTAssertEqual(try picture("a").time, 2)
        XCTAssertEqual(SongPicture(key: "a", frame: 3, fps: 0, image: try picture("a").image).time, 0)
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

    /// A song skipped before its video was made leaves its picture behind.
    func testAPictureWithoutAVideoIsTakenAway() throws {
        let cache = try scratchCache(max: 40)
        for key in ["skipped", "on screen", "made"] { try Data("p".utf8).write(to: cache.still(for: key)) }
        try Data("v".utf8).write(to: cache.video(for: "made"))
        try Data("{}".utf8).write(to: cache.folder.appendingPathComponent("songs.json"))
        cache.prune(keeping: ["on screen"])
        let left = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path)
        XCTAssertEqual(left.sorted(), ["made.jpg", "made.mov", "on screen.jpg", "songs.json"])
    }

    func testASongsOwnVideosAreKnownByName() throws {
        let cache = try scratchCache(max: 1)
        XCTAssertTrue(SongCache.isVideo(named: cache.video(for: "a").lastPathComponent, of: "a"))
        XCTAssertTrue(SongCache.isVideo(named: cache.quickVideo(for: "a", from: 90).lastPathComponent, of: "a"))
        XCTAssertFalse(SongCache.isVideo(named: cache.video(for: "ab").lastPathComponent, of: "a"))
        XCTAssertFalse(SongCache.isVideo(named: cache.quickVideo(for: "ab", from: 0).lastPathComponent, of: "a"))
    }

    func testQuickVideosStayOutOfTheCacheCount() throws {
        let cache = try scratchCache(max: 1)
        let manager = FileManager.default
        // The engine tells a song's videos apart by file name, and a quick
        // video from its loop.
        let quickA = cache.quickVideo(for: "a", from: 0)
        XCTAssertNotEqual(quickA.lastPathComponent, cache.video(for: "a").lastPathComponent)
        XCTAssertNotEqual(quickA.deletingLastPathComponent(), cache.folder)
        XCTAssertNotEqual(cache.quickVideo(for: "a", from: 90), quickA, "one made again later is a new video")
        XCTAssertTrue(SongCache.isQuickVideo(named: cache.quickVideo(for: "a", from: 90).lastPathComponent, of: "a.mov"))
        XCTAssertFalse(SongCache.isQuickVideo(named: cache.quickVideo(for: "ab", from: 0).lastPathComponent, of: "a.mov"))
        XCTAssertFalse(SongCache.isQuickVideo(named: "a.mov", of: "a.mov"))
        try manager.createDirectory(at: quickA.deletingLastPathComponent(), withIntermediateDirectories: true)
        let quicks = [("a", 0), ("b", 0), ("b", 120), ("c", 0), ("bb", 0)].map { cache.quickVideo(for: $0.0, from: $0.1) }
        for url in quicks { try Data("q".utf8).write(to: url) }
        let unfinished = quickA.deletingLastPathComponent().appendingPathComponent(".making-x.mov")
        try Data("q".utf8).write(to: unfinished)
        try Data("v".utf8).write(to: cache.video(for: "d"))
        try Data("p".utf8).write(to: cache.still(for: "d"))
        // Not counted: one set and five quick videos, with room for one.
        cache.prune(keeping: [])
        XCTAssertTrue(cache.has("d"))
        XCTAssertFalse(cache.has("a"), "a quick video is not a made set")
        // All go but those of the set on screen, and one still being written.
        cache.removeQuickVideos(keeping: "b")
        XCTAssertEqual(quicks.map { manager.fileExists(atPath: $0.path) }, [false, true, true, false, false])
        XCTAssertTrue(manager.fileExists(atPath: unfinished.path))
        // At launch, nothing is being made: what a quit left goes too.
        let unfinishedLoop = cache.folder.appendingPathComponent(".making-y.mov")
        try Data("v".utf8).write(to: unfinishedLoop)
        cache.removeLeftovers()
        XCTAssertFalse(manager.fileExists(atPath: quicks[1].path))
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
