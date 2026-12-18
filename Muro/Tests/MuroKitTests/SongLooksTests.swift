import CoreGraphics
import XCTest
@testable import MuroKit

/// Match the Song's looks (6.4): how far into the song it is, the song's
/// words from LRCLIB, where the words go over each look, the sizes the looks
/// are made at, and what Muro tells the lock screen.
final class SongLooksTests: XCTestCase {
    // MARK: - How far into the song

    func testSpotifyNotificationSaysHowFarAndHowLong() {
        let report = PlayerReports.spotify([
            "Player State": "Playing", "Track ID": "spotify:track:abc",
            "Name": "Song", "Artist": "Artist", "Album": "Album",
            "Playback Position": 42.5, "Duration": 215_000,
        ])
        XCTAssertEqual(report.position ?? -1, 42.5, accuracy: 0.001)
        XCTAssertEqual(report.duration ?? -1, 215, accuracy: 0.001, "Spotify gives the length in milliseconds")
    }

    func testAppleMusicNotificationSaysOnlyHowLong() {
        let report = PlayerReports.appleMusic([
            "Player State": "Playing", "Name": "Song", "Artist": "Artist", "Album": "Album",
            "PersistentID": NSNumber(value: 12_345 as Int64), "Total Time": 183_000,
        ])
        XCTAssertNil(report.position, "Apple Music's notification never says how far into the song it is")
        XCTAssertEqual(report.duration ?? -1, 183, accuracy: 0.001)
    }

    func testScriptAnswerSaysHowFarInEveryLanguage() {
        // AppleScript writes a decimal the way the Mac's language does.
        let spotify = PlayerReports.fromScript(
            "playing\nspotify:track:abc\nSong\nArtist\nAlbum\nhttps://i.scdn.co/image/xyz\n61,25\n200.5\n",
            player: .spotify
        )
        XCTAssertEqual(spotify?.position ?? -1, 61.25, accuracy: 0.001)
        XCTAssertEqual(spotify?.duration ?? -1, 200.5, accuracy: 0.001)
        // Apple Music prints no cover link: its sixth line is empty.
        let music = PlayerReports.fromScript(
            "paused\nA1B2C3D4E5F60718\nSong\nArtist\nAlbum\n\n12.5\n180\n", player: .appleMusic
        )
        XCTAssertEqual(music?.position ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(music?.duration ?? -1, 180, accuracy: 0.001)
        XCTAssertNil(music?.track?.artworkURL)
    }

    func testTheClockRunsOnlyWhileTheSongPlays() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let playing = SongClock(position: 10, at: start, playing: true)
        XCTAssertEqual(playing.position(at: start.addingTimeInterval(2.5)), 12.5, accuracy: 0.001)
        let paused = SongClock(position: 10, at: start, playing: false)
        XCTAssertEqual(paused.position(at: start.addingTimeInterval(30)), 10, accuracy: 0.001)
    }

    // MARK: - The song's words

    func testTimedLinesAreReadInOrder() {
        let lines = SongLyrics.parseLRC("""
        [00:12.50] Second line
        [00:05.00][01:05.00] Chorus
        [00:20.00]
        not a timed line
        """)
        XCTAssertEqual(lines.map(\.text), ["Chorus", "Second line", "", "Chorus"])
        XCTAssertEqual(lines[0].start, 5, accuracy: 0.001)
        XCTAssertEqual(lines[0].end, 12.5, accuracy: 0.001, "a line lasts until the next one starts")
        XCTAssertEqual(lines[3].start, 65, accuracy: 0.001, "a line with two times is sung twice")
        XCTAssertEqual(lines[3].end, 70, accuracy: 0.001, "the last line gets five seconds")
        XCTAssertEqual(lines[2].shown, "♪", "an empty line is a pause in the singing")
    }

    func testAWordTimedFileIsRead() {
        let lines = SongLyrics.parseFile("""
        version: 1
        lines:
        - text: "Hello world"
          start_ms: 1000
          end_ms: 3000
          words:
          - text: "Hello "
            start_ms: 1000
            end_ms: 1800
          - text: "world"
            start_ms: 1800
            end_ms: 3000
        - text: 'It''s me'
          start_ms: 3500
          end_ms: 5000
        metadata: {}
        """)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "Hello world")
        XCTAssertEqual(lines[0].start, 1, accuracy: 0.001)
        XCTAssertEqual(lines[0].end, 3, accuracy: 0.001)
        XCTAssertEqual(lines[0].words.map(\.text), ["Hello ", "world"])
        XCTAssertEqual(lines[0].words[1].start, 1.8, accuracy: 0.001)
        XCTAssertEqual(lines[1].text, "It's me")
        XCTAssertTrue(lines[1].words.isEmpty)
    }

    func testALineWithoutWordTimesSharesItsTime() {
        let line = SongLyrics.spread(SongLyricLine(text: "one two three", start: 10, end: 14, words: []))
        XCTAssertEqual(line.words.map(\.text), ["one ", "two ", "three"])
        XCTAssertEqual(line.words.first?.start ?? -1, 10, accuracy: 0.001)
        for (word, next) in zip(line.words, line.words.dropFirst()) {
            XCTAssertEqual(word.end, next.start, accuracy: 0.0001, "the words follow each other")
        }
        XCTAssertLessThanOrEqual(line.words.last?.end ?? 99, 14)
    }

    func testWordTimingWinsThenTheAlbumThenTheLength() {
        let plain: [String: Any] = [
            "albumName": "Hot Fuss", "duration": 222, "syncedLyrics": "[00:01.00] plain",
        ]
        let timed: [String: Any] = [
            "albumName": "Other", "duration": 300, "hasWordSync": true,
            "lyricsfile": "lines:\n- text: \"timed\"\n  start_ms: 1000\n  end_ms: 2000\n  words:\n  - text: \"timed\"\n    start_ms: 1000\n    end_ms: 2000\n",
        ]
        let best = SongLyrics.best(of: [plain, timed], album: "Hot Fuss", duration: 222)
        XCTAssertEqual(best.lines.first?.text, "timed")
        XCTAssertTrue(best.wordTimed)

        let wrongAlbum: [String: Any] = ["albumName": "Live", "duration": 240, "syncedLyrics": "[00:01.00] live"]
        let rightAlbum: [String: Any] = ["albumName": "Hot Fuss", "duration": 240, "syncedLyrics": "[00:01.00] album"]
        XCTAssertEqual(SongLyrics.best(of: [wrongAlbum, rightAlbum], album: "hot fuss", duration: 222).lines.first?.text, "album")

        let untimed: [String: Any] = ["plainLyrics": "no times"]
        XCTAssertEqual(SongLyrics.best(of: [untimed], album: "", duration: nil).kind, .missing,
                       "words with no times cannot be lit up")
        XCTAssertEqual(SongLyrics.best(of: [["instrumental": true]], album: "", duration: nil).kind, .instrumental)
    }

    func testTheLineBeingSungIsFound() {
        let words = SongWords(kind: .found, lines: [
            SongLyricLine(text: "a", start: 1, end: 2, words: []),
            SongLyricLine(text: "b", start: 2, end: 4, words: []),
        ])
        XCTAssertEqual(words.lineIndex(at: 0.5), -1, "before the first line")
        XCTAssertEqual(words.lineIndex(at: 1), 0)
        XCTAssertEqual(words.lineIndex(at: 3.9), 1)
        XCTAssertEqual(words.lineIndex(at: 60), 1)
    }

    // MARK: - Where the words go

    func testTheWordsBoxFollowsTheVideoAsItFillsTheScreen() {
        let layout = SongLyricsLayout(x: 0.5, y: 0.25, width: 0.25, height: 0.5, size: 0.05, leading: true, aspect: 16.0 / 9.0)
        // The same shape: the box is the same parts of the screen.
        let same = layout.place(in: CGSize(width: 1600, height: 900))
        XCTAssertEqual(same.box.minX, 800, accuracy: 0.01)
        XCTAssertEqual(same.box.minY, 225, accuracy: 0.01)
        XCTAssertEqual(same.box.width, 400, accuracy: 0.01)
        XCTAssertEqual(same.size, 45, accuracy: 0.01)
        // A taller screen: the video is scaled to its height and cut at the
        // sides, like a live wallpaper, and the box with it.
        let taller = layout.place(in: CGSize(width: 1440, height: 900))
        XCTAssertEqual(taller.box.minX, (1440 - 1600) / 2 + 800, accuracy: 0.01)
        XCTAssertEqual(taller.box.width, 400, accuracy: 0.01)
        XCTAssertEqual(taller.size, 45, accuracy: 0.01)
    }

    func testOnlyLyricsAndVerseHaveWordsAndTheyGoBelowTheClock() {
        XCTAssertNotNil(SongLyricsLayout.of(.lyrics, aspect: 16.0 / 9.0, variant: .full))
        XCTAssertNotNil(SongLyricsLayout.of(.verse, aspect: 16.0 / 9.0, variant: .full))
        for look in SongLook.allCases where !look.showsWords {
            XCTAssertNil(SongLyricsLayout.of(look, aspect: 16.0 / 9.0, variant: .full))
            XCTAssertEqual(look.variant(for: .lockScreen), .full, "\(look) is one picture everywhere")
        }
        XCTAssertEqual(SongLook.lyrics.variant(for: .lockScreen), .belowClock)
        XCTAssertEqual(SongLook.verse.variant(for: .desktop), .full)
        let full = SongLyricsLayout.verse(aspect: 16.0 / 9.0, variant: .full)
        let lower = SongLyricsLayout.verse(aspect: 16.0 / 9.0, variant: .belowClock)
        XCTAssertGreaterThan(lower.y, full.y)
        XCTAssertGreaterThanOrEqual(lower.y, 0.3, "the clock keeps the top of the lock screen")
        let lyrics = SongLyricsLayout.lyrics(aspect: 16.0 / 9.0, variant: .full)
        XCTAssertGreaterThan(lyrics.x, 0.3, "the cover is on the left of the words")
        XCTAssertLessThanOrEqual(lyrics.x + lyrics.width, 1)
    }

    // MARK: - The looks

    func testFifteenLooksAndTheirLoops() {
        XCTAssertEqual(SongLook.allCases.count, 15)
        XCTAssertEqual(SongLook.allCases.filter(\.isNew), [.moon, .cd, .coverWall])
        XCTAssertEqual(SongLook.coverWall.loopSeconds, 60, "a row of covers passes in a minute")
        XCTAssertEqual(SongLook.vinyl.loopSeconds, 15)
        for look in SongLook.allCases {
            XCTAssertEqual(look.frameCount, look.loopSeconds * look.framesPerSecond)
        }
    }

    func testLooksAreMadeAtTheScreensShape() {
        let mac = SongLookSize.fitting(pixelWidth: 2560, pixelHeight: 1664)
        XCTAssertEqual(mac.width, 2560)
        XCTAssertEqual(mac.height, 1664)
        let hd = SongLookSize.fitting(pixelWidth: 1920, pixelHeight: 1080)
        XCTAssertEqual(hd.width, 1920)
        XCTAssertEqual(hd.height, 1080)
        let small = SongLookSize.fitting(pixelWidth: 1280, pixelHeight: 800)
        XCTAssertEqual(small.width, 1920, "never made smaller than 1920 wide")
        XCTAssertEqual(small.height, 1200)
        let wide = SongLookSize.fitting(pixelWidth: 5120, pixelHeight: 1440)
        XCTAssertEqual(wide.width, 2560, "never made bigger than 2560 wide")
        XCTAssertEqual(Double(wide.width) / Double(wide.height), 21.0 / 9.0, accuracy: 0.01)
        for size in [mac, hd, small, wide] {
            XCTAssertEqual(size.width % 2, 0)
            XCTAssertEqual(size.height % 2, 0, "video sizes are even")
        }
    }

    func testEachScreenShapeGetsItsOwnVideo() {
        let dell = SongLookSize.fitting(CGSize(width: 1920, height: 1080), scale: 1)
        let macBook = SongLookSize.fitting(CGSize(width: 1470, height: 956), scale: 2)
        let bigDell = SongLookSize.fitting(CGSize(width: 2560, height: 1440), scale: 1)
        let shapes = SongLookSize.shapes(of: [dell, macBook, bigDell])
        XCTAssertEqual(shapes, [dell, macBook], "the main screen first; one more for the other shape")
        XCTAssertTrue(bigDell.sameShape(as: dell), "another 16:9 screen shares the main one's video")
        XCTAssertFalse(macBook.sameShape(as: dell))
        XCTAssertEqual(SongLookSize.shapes(of: [macBook]), [macBook])

        let words = SongWords(kind: .found, lines: [SongLyricLine(text: "a", start: 1, end: 2, words: [])])
        let main = SongLyricsLayout.lyrics(aspect: dell.aspect, variant: .full)
        let other = SongLyricsLayout.lyrics(aspect: macBook.aspect, variant: .full)
        let overlay = SongLyricsOverlay(
            words: words, layout: main, shapes: [macBook: other], clock: nil, finding: "", missing: ""
        )
        XCTAssertEqual(overlay.placed(for: macBook).layout, other)
        XCTAssertEqual(overlay.placed(for: nil).layout, main, "a screen playing the main video")
        XCTAssertNotEqual(main, other, "the words move with the shape")
    }

    // MARK: - What Muro tells the lock screen

    func testTheLockScreenFindsTheWordsOfTheFileItPlays() throws {
        let words = SongWords(kind: .found, lines: [SongLyricLine(text: "a", start: 1, end: 2, words: [])])
        let layout = SongLyricsLayout.lyrics(aspect: 16.0 / 10.0, variant: .belowClock)
        let file = SongLyricsShare.Video(inode: 42, size: 1_000)
        let share = SongLyricsShare(
            track: "spotify|abc",
            clock: SongClock(position: 3, at: Date(timeIntervalSinceReferenceDate: 0), playing: true),
            entries: [SongLyricsShare.Entry(track: "spotify|abc", video: file, layout: layout, words: words)],
            finding: "Finding", missing: "None"
        )
        let read = try JSONDecoder().decode(SongLyricsShare.self, from: JSONEncoder().encode(share))
        XCTAssertEqual(read, share)
        XCTAssertEqual(read.entry(for: file)?.words, words)
        XCTAssertNil(read.entry(for: SongLyricsShare.Video(inode: 42, size: 999)),
                     "another file behind the same id, a playlist step, gets no words")
        XCTAssertNil(read.entry(for: nil))
    }
}
