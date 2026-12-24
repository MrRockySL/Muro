import ImageIO
import XCTest
@testable import MuroKit

/// Match the Song with a browser (6.4): what the helper says, which app it
/// comes from, and the rules for when a song starts, pauses and is over.
/// Which titles are songs is in `SongJudgeTests`.
final class BrowserSongsTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    // MARK: - What the helper says

    func testAnItemLineIsRead() throws {
        let line = try XCTUnwrap(NowPlayingLine(json: Data(#"""
        {"type":"item","app":"com.google.Chrome","parent":"","playing":1,"title":"Blinding Lights","artist":"The Weeknd",
        "album":"After Hours","picture":"abc","duration":200.6,"elapsed":12.5,"rate":1,"at":1798000000.25,"width":120,"height":120,"skips":1}
        """#.utf8)))
        guard case .item(let item) = line else { return XCTFail("\(line)") }
        XCTAssertEqual(item.owner, "com.google.Chrome")
        XCTAssertTrue(item.playing)
        XCTAssertEqual(item.identity, "Blinding Lights|The Weeknd|After Hours")
        XCTAssertEqual(item.duration, 200.6)
        XCTAssertEqual(item.skips, true)
        XCTAssertEqual(try XCTUnwrap(item.position(at: Date(timeIntervalSince1970: 1_798_000_010.25))), 22.5, accuracy: 0.01)
    }

    func testALiveStreamHasNoLengthAndABadLineIsNothing() {
        guard case .item(let item)? = NowPlayingLine(json: Data(#"{"type":"item","app":"com.apple.WebKit.GPU","parent":"com.apple.Safari","playing":0,"title":"News","duration":0}"#.utf8))
        else { return XCTFail() }
        XCTAssertNil(item.duration)
        XCTAssertEqual(item.owner, "com.apple.Safari", "the app the person sees, not the engine's process")
        XCTAssertFalse(item.playing)
        XCTAssertNil(item.skips)
        XCTAssertNil(NowPlayingLine(json: Data("not json".utf8)))
        XCTAssertNil(NowPlayingLine(json: Data(#"{"type":"something else"}"#.utf8)))
        XCTAssertEqual(NowPlayingLine(json: Data(#"{"type":"unavailable"}"#.utf8)), .unavailable)
    }

    func testAPictureLineIsRead() {
        let line = NowPlayingLine(json: Data(#"{"type":"picture","title":"A","artist":"B","data":"aGVsbG8="}"#.utf8))
        XCTAssertEqual(line, .picture(title: "A", artist: "B", data: Data("hello".utf8)))
    }

    func testThePositionFollowsTheSpeedAndStopsAtTheEnd() {
        var item = song("A", playing: true)
        item.elapsed = 10
        item.at = start
        item.rate = 2
        XCTAssertEqual(item.position(at: at(20)), 50)
        XCTAssertEqual(item.position(at: at(500)), 200, "never past the end")
        item.playing = false
        XCTAssertEqual(item.position(at: at(20)), 10, "a paused song stands still")
        item.elapsed = nil
        XCTAssertNil(item.position(at: at(20)))
    }

    // MARK: - Which app

    func testTheKindsOfAppsAreToldApart() {
        func source(_ id: String, _ name: String? = nil, _ browsers: Set<String> = []) -> NowPlayingSource {
            NowPlayingSource(owner: id, name: name, browsers: browsers)
        }
        XCTAssertEqual(source("com.google.Chrome", "Google Chrome"), .browser)
        XCTAssertEqual(source("com.apple.Safari", "Safari"), .browser)
        XCTAssertEqual(source("company.thebrowser.Browser", "Arc"), .browser)
        XCTAssertEqual(source("com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod", nil), .youTubeMusic)
        XCTAssertEqual(source("com.apple.Safari.WebApp.1B2C", "YouTube Music"), .youTubeMusic)
        XCTAssertEqual(source("com.github.th-ch.youtube-music", "YouTube Music"), .youTubeMusic)
        XCTAssertEqual(source("com.google.Chrome.app.agimnkijcaahngcdmfeangaknmldooml", "YouTube"), .browser)
        XCTAssertEqual(source("com.apple.Safari.WebApp.1B2C", "SoundCloud"), .browser)
        XCTAssertEqual(source("com.new.browser", "New", ["com.new.browser"]), .browser, "any app that opens web links")
        XCTAssertEqual(source("com.apple.Music", "Music"), .other)
        XCTAssertEqual(source("com.spotify.client", "Spotify", ["com.spotify.client"]), .other)
        XCTAssertEqual(source("com.colliderli.iina", "IINA"), .other)
    }

    /// Asked for on Discord on 2026-12-24, with BitChord.
    func testAnotherMusicAppIsToldFromTheRest() {
        func source(_ id: String, _ name: String, _ browsers: Set<String> = [], music: Bool) -> NowPlayingSource {
            NowPlayingSource(owner: id, name: name, browsers: browsers, isMusicApp: music)
        }
        XCTAssertEqual(source("in.bitchord.desktop", "BitChord", music: true), .musicApp)
        XCTAssertEqual(source("in.bitchord.desktop", "BitChord", ["in.bitchord.desktop"], music: true), .musicApp,
                       "one that opens web links too is still a music app")
        XCTAssertEqual(source("com.colliderli.iina", "IINA", music: false), .other, "a video player")
        // Muro hears these two another way, and both call themselves music apps.
        XCTAssertEqual(source("com.apple.Music", "Music", music: true), .other)
        XCTAssertEqual(source("com.spotify.client", "Spotify", music: true), .other)
        XCTAssertEqual(source("com.github.th-ch.youtube-music", "YouTube Music", music: true), .youTubeMusic)
        XCTAssertTrue(NowPlayingSource.musicApp.isForMusic)
        XCTAssertTrue(NowPlayingSource.youTubeMusic.isForMusic)
        XCTAssertFalse(NowPlayingSource.browser.isForMusic)
        XCTAssertFalse(NowPlayingSource.other.isForMusic)
    }

    func testAnAppSaysItselfThatItIsAMusicApp() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("muro-music-apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func app(_ name: String, category: String?) throws -> URL {
            let app = folder.appendingPathComponent(name + ".app")
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            var info = ["CFBundleIdentifier": "com.example." + name, "CFBundlePackageType": "APPL"]
            info["LSApplicationCategoryType"] = category
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: app.appendingPathComponent("Contents/Info.plist"))
            return app
        }
        XCTAssertTrue(NowPlayingSource.isMusicApp(at: try app("Songs", category: "public.app-category.music")))
        XCTAssertFalse(NowPlayingSource.isMusicApp(at: try app("Films", category: "public.app-category.video")))
        XCTAssertFalse(NowPlayingSource.isMusicApp(at: try app("Quiet", category: nil)))
        XCTAssertFalse(NowPlayingSource.isMusicApp(at: folder.appendingPathComponent("Gone.app")))
    }

    /// Measured in Chrome and in Safari's engine on 2026-12-23.
    func testYouTubeMusicIsToldFromYouTube() {
        func isMusicSite(album: String = "", _ width: Int, _ height: Int, skips: Bool?) -> Bool {
            NowPlayingItem(app: "x", title: "T", artist: "A", album: album, pictureWidth: width, pictureHeight: height, skips: skips).isMusicSite
        }
        XCTAssertTrue(isMusicSite(album: "Random Access Memories", 120, 120, skips: true), "a song, Chrome")
        XCTAssertTrue(isMusicSite(album: "Random Access Memories", 544, 544, skips: true), "a song, Safari")
        XCTAssertTrue(isMusicSite(150, 84, skips: true), "a music video, Chrome")
        XCTAssertTrue(isMusicSite(400, 225, skips: true), "a music video, Safari")
        XCTAssertFalse(isMusicSite(150, 83, skips: false), "YouTube, Chrome")
        XCTAssertFalse(isMusicSite(336, 188, skips: false), "YouTube, Safari")
        XCTAssertFalse(isMusicSite(336, 188, skips: true), "a YouTube playlist has the buttons too")
        XCTAssertFalse(isMusicSite(400, 225, skips: false))
        XCTAssertFalse(isMusicSite(150, 84, skips: nil))
    }

    // MARK: - The rules

    private func song(
        _ title: String, artist: String = "Artist", album: String = "", playing: Bool = true, duration: Double? = 200,
        elapsed: Double? = nil, skips: Bool? = nil
    ) -> NowPlayingItem {
        NowPlayingItem(
            app: "com.google.Chrome", playing: playing, title: title, artist: artist, album: album, duration: duration,
            elapsed: elapsed, at: elapsed == nil ? nil : start, rate: 1, skips: skips
        )
    }
    private func answer(_ name: String, _ artist: String = "Artist") -> SongJudge.Answer {
        .init(name: name, artist: artist, album: "The Album", seconds: 200, artwork: "https://example.com/600x600bb.jpg")
    }

    /// Runs the rules with a clock of its own, answering every search at
    /// once from `known`.
    private struct Player {
        var songs: BrowserSongs
        var known: [String: [SongJudge.Answer]?] = [:]
        var searches: [String] = []
        var seen: [String] = []
        var showing: String?
        var playing = false

        mutating func hear(_ item: NowPlayingItem?, _ source: NowPlayingSource = .browser, at now: Date) {
            take(songs.hear(item, source: source, appName: "Google Chrome", at: now), at: now)
        }
        /// Lets the time pass up to `now`, ticking when it asks to be.
        mutating func wait(until now: Date) {
            var ticks = 0
            while let next = songs.next, next <= now {
                take(songs.tick(at: next), at: next)
                ticks += 1
                if ticks > 200 { return XCTFail("it asks for the same moment again and again") }
            }
        }
        mutating func take(_ steps: [BrowserSongs.Step], at now: Date) {
            for step in steps {
                switch step {
                case .search(let heard, let identity):
                    searches.append(heard.title)
                    if let answers = known[heard.title] { take(songs.found(answers, for: identity, at: now), at: now) }
                case .report(let report, let initial):
                    showing = report.track?.name
                    playing = report.state == .playing
                    seen.append((report.track?.name ?? "-") + (playing ? " plays" : " paused") + (initial ? " first" : ""))
                case .gone:
                    showing = nil
                    playing = false
                    seen.append("gone")
                }
            }
        }
    }
    private func player(musicApps: Bool = true, browsers: Bool = true, fresh: Bool = false) -> Player {
        var player = Player(songs: BrowserSongs(musicApps: musicApps, browsers: browsers, fresh: fresh))
        player.known = ["One": [answer("One")], "Two": [answer("Two")], "Cooking rice": [], "Advert": []]
        return player
    }

    func testASongShowsOnceItIsKnown() {
        var player = player()
        player.hear(song("One"), at: at(0))
        XCTAssertNil(player.showing, "its artist and album come half a second after its name")
        XCTAssertEqual(player.searches, [])
        player.wait(until: at(1))
        XCTAssertEqual(player.showing, "One")
        XCTAssertTrue(player.playing)
        XCTAssertEqual(player.searches, ["One"])
        player.hear(song("One"), at: at(5))
        XCTAssertEqual(player.seen, ["One plays"], "the same told twice changes nothing")
    }

    func testAnOrdinaryVideoShowsNothing() {
        var player = player()
        player.hear(song("Cooking rice", duration: 600), at: at(0))
        player.wait(until: at(600))
        XCTAssertEqual(player.seen, [])
        XCTAssertEqual(player.searches, ["Cooking rice"], "asked once, and remembered")
    }

    func testAnOrdinaryVideoAfterASongBringsTheOwnWallpaperBack() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(100))
        player.hear(song("Cooking rice", duration: 600), at: at(100))
        player.wait(until: at(103))
        XCTAssertEqual(player.showing, "One")
        XCTAssertFalse(player.playing)
        player.wait(until: at(107))
        XCTAssertEqual(player.seen, ["One plays", "One paused", "gone"])
    }

    func testAnAdvertKeepsTheSong() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(100))
        player.hear(song("Advert", duration: 15), at: at(100))
        player.wait(until: at(115))
        XCTAssertEqual(player.showing, "One")
        player.hear(song("Two"), at: at(115))
        player.wait(until: at(117))
        XCTAssertEqual(player.showing, "Two")
        XCTAssertFalse(player.seen.contains("gone"))
        XCTAssertFalse(player.searches.contains("Advert"), "too short to be a song, so never searched")
    }

    func testAdvertsDoNotKeepASongForever() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(100))
        for index in 0 ..< 8 {
            player.hear(song("Advert \(index)", duration: 20), at: at(100 + Double(index) * 20))
            player.wait(until: at(119 + Double(index) * 20))
        }
        XCTAssertNil(player.showing)
    }

    func testAPauseKeepsTheSongAndPlayingGoesOn() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(10))
        player.hear(song("One", playing: false, elapsed: 10), at: at(10))
        player.wait(until: at(5000))
        XCTAssertEqual(player.showing, "One", "a pause keeps the song, however long")
        XCTAssertFalse(player.playing)
        player.hear(song("One", elapsed: 10), at: at(5000))
        XCTAssertEqual(player.seen, ["One plays", "One paused", "One plays"])
    }

    func testAClosedTabEndsTheSongAMomentLater() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        player.hear(nil, at: at(50))
        player.wait(until: at(54))
        XCTAssertEqual(player.showing, "One")
        player.wait(until: at(56))
        XCTAssertNil(player.showing)
        XCTAssertNil(player.songs.next, "nothing waits any more")
    }

    /// Seen on the owner's Mac: with one page closed, macOS goes back to
    /// another that sits paused.
    func testAnotherPausedPageDoesNotKeepTheSong() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        player.hear(nil, at: at(50))
        player.wait(until: at(52))
        player.hear(song("Cooking rice", playing: false, duration: 600), at: at(52))
        player.wait(until: at(57))
        XCTAssertEqual(player.showing, "One")
        player.wait(until: at(58.5))
        XCTAssertNil(player.showing)
    }

    func testTheGapAfterAnAdvertIsAGapOfItsOwn() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        player.hear(song("Advert", duration: 20), at: at(50))
        player.wait(until: at(70))
        player.hear(nil, at: at(70))
        player.wait(until: at(72))
        XCTAssertEqual(player.showing, "One")
        player.hear(song("Two"), at: at(72))
        player.wait(until: at(74))
        XCTAssertEqual(player.showing, "Two")
        XCTAssertFalse(player.seen.contains("gone"))
    }

    func testAMomentBetweenTwoSongsDoesNotShow() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        player.hear(nil, at: at(50))
        player.wait(until: at(51))
        player.hear(song("Two"), at: at(51))
        player.wait(until: at(53))
        XCTAssertEqual(player.seen, ["One plays", "Two plays"])
    }

    func testAnotherAppPlayingPausesTheBrowsersSong() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        var other = song("Something")
        other.app = "com.spotify.client"
        player.hear(other, .other, at: at(50))
        player.wait(until: at(500))
        XCTAssertEqual(player.showing, "One")
        XCTAssertFalse(player.playing)
        player.hear(song("One"), at: at(500))
        XCTAssertTrue(player.playing)
        // The browser's tab is closed, and the paused app is what is left.
        other.playing = false
        player.hear(other, .other, at: at(600))
        player.wait(until: at(606))
        XCTAssertNil(player.showing)
    }

    func testABrowserThatQuitsEndsItsSongAtOnce() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        player.take(player.songs.quit("com.apple.Safari"), at: at(50))
        XCTAssertEqual(player.showing, "One")
        player.take(player.songs.quit("com.google.Chrome"), at: at(50))
        XCTAssertNil(player.showing)
    }

    func testASongPausedWhenMatchTheSongStartsShows() {
        var player = player(fresh: true)
        player.hear(song("One", playing: false), at: at(0))
        player.wait(until: at(1))
        XCTAssertEqual(player.seen, ["One paused first"])
        var later = self.player()
        later.hear(song("One", playing: false), at: at(0))
        later.wait(until: at(1))
        XCTAssertEqual(later.seen, [], "a song opened and not played yet is not on screen")
    }

    // MARK: - The two switches

    func testTheMusicAppsSwitchTakesYouTubeMusicOnly() {
        var player = player(browsers: false)
        player.hear(song("Cooking rice"), at: at(0))
        player.hear(song("One"), at: at(10))
        player.wait(until: at(20))
        XCTAssertEqual(player.searches, [], "what plays on other sites never leaves the Mac")
        XCTAssertEqual(player.seen, [])
        player.hear(song("One", album: "The Album", skips: true), at: at(20))
        player.wait(until: at(22))
        XCTAssertEqual(player.showing, "One")
        XCTAssertTrue(player.songs.skips)
    }

    func testTheBrowsersSwitchTakesEverySong() {
        var player = player(musicApps: false)
        player.hear(song("One", album: "The Album"), at: at(0))
        player.wait(until: at(1))
        XCTAssertEqual(player.showing, "One")
        player.hear(song("One"), .youTubeMusic, at: at(10))
        player.wait(until: at(20))
        XCTAssertNil(player.showing, "the YouTube Music app belongs to the other switch")
    }

    /// BitChord names no album, and its buttons and picture say nothing
    /// either: that it is a music app is all there is to go by.
    func testTheMusicAppsSwitchTakesEveryMusicApp() {
        var player = player(browsers: false)
        player.hear(song("One"), .musicApp, at: at(0))
        player.wait(until: at(1))
        XCTAssertEqual(player.showing, "One")
        XCTAssertTrue(player.playing)
        // One the search does not know, and one it gives no answer for.
        player.known["Home recording"] = []
        player.hear(song("Home recording"), .musicApp, at: at(200))
        player.wait(until: at(201))
        XCTAssertEqual(player.showing, "Home recording", "everything a music app plays is music")
        player.known["No internet"] = .some(nil)
        player.hear(song("No internet"), .musicApp, at: at(400))
        player.wait(until: at(401))
        XCTAssertEqual(player.showing, "No internet")
        // An advert between two songs, and a two hour show, are no songs.
        player.known["Try it free"] = []
        player.hear(song("Try it free", duration: 25), .musicApp, at: at(600))
        player.wait(until: at(620))
        XCTAssertEqual(player.showing, "No internet", "an advert keeps the song before it")
        player.hear(song("Two hours of talk", duration: 7200), .musicApp, at: at(630))
        player.wait(until: at(640))
        XCTAssertNil(player.showing)
        player.take(player.songs.quit("com.google.Chrome"), at: at(650))
        XCTAssertNil(player.showing)
    }

    func testAMusicAppIsLikeAnyOtherAppWithItsSwitchOff() {
        var player = player(musicApps: false)
        player.hear(song("One"), at: at(0))
        player.wait(until: at(50))
        player.hear(song("Two"), .musicApp, at: at(50))
        player.wait(until: at(500))
        XCTAssertEqual(player.showing, "One", "the browser's song waits, as it does for any other app")
        XCTAssertFalse(player.playing)
        XCTAssertEqual(player.searches, ["One"], "and nothing the music app plays is looked up")
        player.take(player.songs.allow(musicApps: true, browsers: true, at: at(500)), at: at(500))
        player.wait(until: at(501))
        XCTAssertEqual(player.showing, "Two", "turning it on shows what plays now")
        player.take(player.songs.allow(musicApps: false, browsers: true, at: at(600)), at: at(600))
        XCTAssertNil(player.showing, "and turning it off ends it at once")
    }

    func testTurningASwitchOffEndsItsSong() {
        var player = player()
        player.hear(song("One"), at: at(0))
        player.wait(until: at(5))
        player.take(player.songs.allow(musicApps: true, browsers: false, at: at(5)), at: at(5))
        XCTAssertNil(player.showing)
        player.take(player.songs.allow(musicApps: true, browsers: true, at: at(8)), at: at(8))
        XCTAssertEqual(player.showing, "One", "and turning it on shows what plays now")
    }

    func testASingleVideoHasNoNextSong() {
        var player = player()
        player.hear(song("One", skips: false), at: at(0))
        player.wait(until: at(1))
        XCTAssertFalse(player.songs.skips)
    }

    // MARK: - When the search does not answer

    func testASearchWithoutAnAnswerIsAskedAgain() {
        var player = player()
        player.known["Quiet"] = .some(nil)
        player.hear(song("Quiet"), at: at(0))
        player.wait(until: at(10))
        XCTAssertEqual(player.searches, ["Quiet"])
        XCTAssertNil(player.showing)
        player.known["Quiet"] = [answer("Quiet")]
        player.wait(until: at(25))
        XCTAssertEqual(player.searches, ["Quiet", "Quiet"])
        XCTAssertEqual(player.showing, "Quiet")
    }

    func testAnUnansweredSearchIsNotAskedForever() {
        var player = player()
        player.known["Quiet"] = .some(nil)
        player.hear(song("Quiet"), at: at(0))
        player.wait(until: at(10_000))
        XCTAssertEqual(player.searches.count, 4)
        XCTAssertNil(player.songs.next)
    }

    func testWithoutASearchAYouTubeMusicSongStillShows() {
        var player = player()
        player.known["Hidden Song"] = .some(nil)
        player.hear(song("Hidden Song", album: "An Album"), at: at(0))
        player.wait(until: at(1))
        XCTAssertEqual(player.showing, "Hidden Song")
    }

    func testAnAnswerForASongAlreadyOverIsOnlyRemembered() {
        var songs = BrowserSongs(musicApps: true, browsers: true)
        _ = songs.hear(song("One"), source: .browser, at: at(0))
        let steps = songs.tick(at: at(1))
        guard case .search(_, let identity)? = steps.first else { return XCTFail("\(steps)") }
        _ = songs.hear(song("Cooking rice", duration: 700), source: .browser, at: at(1.2))
        XCTAssertEqual(songs.found([answer("One")], for: identity, at: at(1.5)), [])
        guard case .report(let report, false)? = songs.hear(song("One"), source: .browser, at: at(30)).first
        else { return XCTFail("remembered, so it shows at once") }
        XCTAssertEqual(report.track?.name, "One")
    }

    // MARK: - What it tells

    func testWhatASongIsToldWith() throws {
        var songs = BrowserSongs(musicApps: true, browsers: true)
        _ = songs.hear(song("One (Official Video)", elapsed: 5), source: .browser, appName: "Google Chrome", at: at(0))
        guard case .search(_, let identity)? = songs.tick(at: at(1)).first,
              case .report(let report, false)? = songs.found([answer("One")], for: identity, at: at(2)).first
        else { return XCTFail() }
        let track = try XCTUnwrap(report.track)
        XCTAssertEqual(track.player, .browser)
        XCTAssertEqual(track.name, "One")
        XCTAssertEqual(track.album, "The Album")
        XCTAssertEqual(track.playedIn, "Google Chrome")
        XCTAssertEqual(track.appID, "com.google.Chrome")
        XCTAssertEqual(track.artworkURL, "https://example.com/600x600bb.jpg")
        XCTAssertEqual(report.position, 7, "5 s in, two seconds ago")
        XCTAssertEqual(report.duration, 200)
        XCTAssertTrue(songs.isPlaying(track))
    }

    func testTheFollowerTreatsTheBrowserAsAnApp() {
        var follower = SongFollower(allowed: [.appleMusic, .spotify, .browser])
        let web = SongTrack(player: .browser, identity: "One|A|", name: "One", artist: "A", album: "")
        let spotify = SongTrack(player: .spotify, identity: "s", name: "Two", artist: "B", album: "")
        XCTAssertTrue(follower.report(.init(state: .playing, track: web), from: .browser, at: at(0)))
        XCTAssertTrue(follower.report(.init(state: .playing, track: spotify), from: .spotify, at: at(5)))
        XCTAssertEqual(follower.showing?.name, "Two", "the one that started last")
        follower.report(.init(state: .paused, track: web), from: .browser, at: at(6))
        XCTAssertTrue(follower.quit(.spotify))
        XCTAssertNil(follower.showing, "a paused page does not come up by itself")
    }

    /// The sizes browsers give: a cover, a wide picture of YouTube's, one too
    /// small for macOS's own scaler, and one that is big enough as it is.
    func testABrowsersPictureBecomesASquareCover() async throws {
        for (width, height, side) in [(120, 120, 600), (336, 188, 600), (150, 84, 600), (640, 640, 640)] {
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )!
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: (width - height) / 2, y: 0, width: height, height: height))
            let data = NSMutableData()
            let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, context.makeImage()!, nil)
            CGImageDestinationFinalize(file)
            let made = await SongCovers.cover(fromBrowser: data as Data)
            let cover = try XCTUnwrap(made)
            XCTAssertEqual(cover.width, side, "\(width) x \(height)")
            XCTAssertEqual(cover.height, side, "\(width) x \(height)")
            let colours = SongPalette.colours(from: cover)
            XCTAssertTrue(
                colours.allSatisfy { $0.x > 0.5 && $0.z < 0.5 }, "only the middle square of \(width) x \(height): \(colours)"
            )
        }
        let nothing = await SongCovers.cover(fromBrowser: Data())
        XCTAssertNil(nothing)
    }

    func testABrowsersWordsAreForTheSameRecording() {
        let entry: [String: Any] = ["duration": 200.0]
        XCTAssertTrue(SongLyrics.isAsLong(entry, as: 202.5))
        XCTAssertFalse(SongLyrics.isAsLong(entry, as: 214), "a video with an intro")
        XCTAssertFalse(SongLyrics.isAsLong(entry, as: nil))
    }

    func testTheSongClockKeepsTheSpeed() throws {
        XCTAssertEqual(SongClock(position: 10, at: start, playing: true, rate: 1.5).position(at: at(10)), 25)
        // The lock screen's clock is told by an older or newer Muro too.
        let old = Data(#"{"position":3,"at":0,"playing":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(SongClock.self, from: old).rate, nil)
    }
}
