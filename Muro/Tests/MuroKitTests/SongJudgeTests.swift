import XCTest
@testable import MuroKit

/// Which titles in a browser are songs (6.4), on real titles from YouTube and
/// real answers of Apple's search, collected on 2026-12-22 and 2026-12-23.
/// The whole measurement is in `diagnostics/browser-songs-2026-12-22`: of 213
/// ordinary videos none was taken for a song.
final class SongJudgeTests: XCTestCase {
    private typealias Answer = SongJudge.Answer
    private func heard(_ title: String, _ channel: String, _ seconds: Double? = 210, album: String = "", music: Bool = false) -> SongJudge.Heard {
        .init(title: title, artist: channel, album: album, duration: seconds, fromMusicSite: music)
    }
    private func song(_ heard: SongJudge.Heard, _ answers: [Answer]? = []) -> SongJudge.Song? {
        if case .song(let song) = SongJudge.decide(heard, answers: answers) { return song }
        return nil
    }

    // MARK: - Ordinary videos

    func testOrdinaryVideosAreNoSongs() {
        let videos: [(String, String, Double)] = [
            ("How To Cook The Perfect Rice | Gordon Ramsay", "Gordon Ramsay", 145),
            ("The world of 'Money Heist' continues | Official Announcement | Netflix", "Netflix", 72),
            ("How 'Wild' was the Wild West (Short Animated Documentary)", "History Matters", 199),
            ("This Scene Proves Nazriya is a BADASS | Scene | Netflix India", "Netflix India", 246),
            ("Alien Mothership Invades Earth (4K Blu-ray) Fight Scene | Independence Day: Resurgence | Movie", "Clips", 311),
            ("EVERYDAY SIMPLE MAKEUP TUTORIAL | සිංහල", "Shamalka", 480),
            ("Spotify vs Apple Music | ලංකාවේ අපිට හොඳම App එක මොකක්ද ?", "Tech Track", 420),
            ("LYRIC WRITING HACKS", "Redlight Blue", 104),
            ("Joe Hendry saves Chad Gable from Ethan Page's: Raw highlights, Dec. 21", "WWE", 160),
            ("Becky Lynch defeats Roxanne Perez after a Raquel: Raw highlights, Dec. 21", "WWE", 187),
            ("Kenny Sebastian & Kanan Gill | Comedy Sketch - Flat Lime Soda", "Kenny Sebastian", 330),
            ("මේ දැන් නිකුත්කල පුවතක් 🔴 LIVE | BREAKING News | Hiru News today", "Hiru News", 300),
            ("Easy guitar lesson | chords", "Piyamanne", 400),
            ("MV Agusta F3 800 RC first ride", "Moto Man", 412),
            ("The MV Dali bridge collapse, one year on", "Ships", 380),
            ("Ost-Berlin 1985: ein Tag in der Stadt", "Archiv", 420),
            ("iPhone 18 Pro Review: one month later", "Tech", 560),
            ("Top 20 Arabic songs this week", "Arabsounds", 158),
            ("my top 100 favorite songs of 2026", "kpop stuffs", 531),
            ("2026 New Trending Dj Nonstop | Sinhala Songs Dj Remix 2026 | Bass Boosted", "Dewagana Music", 850),
            ("[FREE] Sad Piano Type Beat \"Lovers in the Rain\" | Emotional Piano Ballad", "GAXILLIC", 160),
            ("TikTok Lyrics Test: Can You Finish These Viral Hits of 2026?", "SongPop", 873),
            ("Vocal Coach Reacts to Queen - Bohemian Rhapsody (Official Video)", "Coach", 700),
            ("Taylor Swift - The Life of a Showgirl (Behind The Scenes)", "Taylor Swift", 300),
            ("Dune: Part Three | Official Trailer", "Warner Bros. Pictures", 170),
        ]
        for (title, channel, seconds) in videos {
            XCTAssertEqual(SongJudge.decide(heard(title, channel, seconds), answers: []), .notASong, title)
        }
    }

    func testAVideoIsNotTakenForASongApplesSearchHappensToKnow() {
        // Real answers to a question made of an ordinary title.
        let answers = [
            Answer(name: "Rice", artist: "Young Thug", album: "Slime Language", seconds: 171),
            Answer(name: "Perfect", artist: "Ed Sheeran", album: "÷", seconds: 263),
            Answer(name: "Gordon Ramsay", artist: "Rich Brian", album: "Single", seconds: 145),
        ]
        XCTAssertEqual(SongJudge.decide(heard("How To Cook The Perfect Rice | Gordon Ramsay", "Gordon Ramsay", 145), answers: answers), .notASong)
        XCTAssertEqual(
            SongJudge.decide(heard("Home | A short film", "Film Riot", 200), answers: [Answer(name: "Home", artist: "Michael Bublé", album: "", seconds: 225)]),
            .notASong, "the name alone is not enough"
        )
    }

    func testAReactionToASongIsNotTheSong() {
        let queen = [Answer(name: "Bohemian Rhapsody", artist: "Queen", album: "A Night at the Opera", seconds: 354)]
        XCTAssertEqual(SongJudge.decide(heard("Queen - Bohemian Rhapsody (Reaction)", "Rob Squad", 600), answers: queen), .notASong)
        XCTAssertEqual(SongJudge.decide(heard("How to play Bohemian Rhapsody - Queen", "Piano", 500), answers: queen), .notASong)
        XCTAssertEqual(song(heard("Queen – Bohemian Rhapsody (Official Video Remastered)", "Queen Official", 360), queen)?.name, "Bohemian Rhapsody")
        // A song whose own name has such a word.
        let news = [Answer(name: "Bad News", artist: "Kanye West", album: "808s", seconds: 239)]
        XCTAssertEqual(song(heard("Kanye West - Bad News", "Kanye West", 239), news)?.name, "Bad News")
    }

    func testTooShortTooLongAndNamelessAreSaidWithoutASearch() {
        XCTAssertEqual(SongJudge.beforeSearching(heard("Official Music Video", "Brand", 15)), .notASong, "an advert")
        XCTAssertEqual(SongJudge.beforeSearching(heard("lofi hip hop radio", "Lofi Girl", 3600)), .notASong)
        XCTAssertEqual(SongJudge.beforeSearching(heard("A clip", "")), .notASong)
        XCTAssertEqual(SongJudge.beforeSearching(heard("🔥🔥", "Someone")), .notASong)
        XCTAssertNil(SongJudge.beforeSearching(heard("Blinding Lights", "The Weeknd")))
        XCTAssertNil(SongJudge.beforeSearching(heard("Blinding Lights", "The Weeknd", nil)), "no length said yet")
    }

    // MARK: - Songs their title tells

    func testSongsAreKnownByTheirTitle() {
        let songs: [(title: String, channel: String, name: String, artist: String)] = [
            ("Piyath Rajapakse - Adare Wediwela (ආදරේ වැඩිවෙලා) Official Music Video", "Piyath Rajapakse", "Adare Wediwela (ආදරේ වැඩිවෙලා)", "Piyath Rajapakse"),
            ("Tharuka Niwa (තාරුකා නිවා) | Cover by Thirathi Amoda", "Thirathi Amoda", "Tharuka Niwa (තාරුකා නිවා)", "Thirathi Amoda"),
            ("Manike Mage Hithe  මැණිකේ මගේ හිතේ  - Official Cover - Yohani & Satheeshan", "Yohani", "Manike Mage Hithe මැණිකේ මගේ හිතේ", "Yohani & Satheeshan"),
            ("Kesha - TiK ToK (Lyrics)", "7clouds", "TiK ToK", "Kesha"),
            ("TXT (투모로우바이투게더) 'Angel Bite' Official MV", "HYBE LABELS and TOMORROW X TOGETHER", "Angel Bite", "TXT (투모로우바이투게더)"),
            ("[MV] MeloMance(멜로망스) _ Love, Maybe(사랑인가 봐) (사내맞선 OST 스페셜 트랙(A Business Proposal OST Special Track))", "1theK (원더케이)", "Love, Maybe(사랑인가 봐)", "MeloMance(멜로망스)"),
            ("10cm – Spring Snow (봄눈) [Lovely Runner OST Part 8] [Rom|Eng Lyric]", "ElyDha Subs", "Spring Snow (봄눈)", "10cm"),
            ("Metallica: Ride the Lightning (Live in Uncasville, Connecticut - November 21, 2026)", "Metallica", "Metallica: Ride the Lightning (Live in Uncasville, Connecticut - November 21, 2026)", "Metallica"),
            ("ABBA - Slipping Through My Fingers (Live from Dick Cavett Meets ABBA)", "ABBA", "Slipping Through My Fingers (Live from Dick Cavett Meets ABBA)", "ABBA"),
            ("ABBA - Tiger", "ABBA", "Tiger", "ABBA"),
            ("Rema - Oh No", "Rema", "Oh No", "Rema"),
            ("SMOKIO - KUDDAH (Reply Diss) O.M.V", "Smokio and 2 more", "KUDDAH (Reply Diss)", "SMOKIO"),
            ("Shake Karaan - 8K/4K Music Video | Nidhhi Agerwal | Meet Bros", "Sony Music India", "Shake Karaan", "Sony Music India"),
            ("Tokyo Ghoul Opening | \"Unravel\" by TK from Ling Toshite Sigure", "Crunchyroll", "Unravel", "TK from Ling Toshite Sigure"),
            ("New Song 2026 | New Hindi Song | Dil Tujse Juda | Kriti Sanon", "Prakash Jojawar", "Dil Tujse Juda", "Prakash Jojawar"),
            ("Row Row Row Your Boat with Lyrics | LIV Kids Nursery Rhymes and Songs | HD", "LIV Kids", "Row Row Row Your Boat", "LIV Kids"),
            ("Morgan Wallen - I Got Better (Official Music Video)", "MorganWallenVEVO", "I Got Better", "Morgan Wallen"),
            ("Shakira - Chantaje (Video Oficial)", "shakiraVEVO", "Chantaje", "Shakira"),
            ("Клава Кока - Покинула чат (Премьера клипа)", "Клава Кока", "Покинула чат", "Клава Кока"),
        ]
        for (title, channel, name, artist) in songs {
            let found = song(heard(title, channel))
            XCTAssertEqual(found?.name, name, title)
            XCTAssertEqual(found?.artist, artist, title)
            XCTAssertNil(found?.artworkURL)
        }
    }

    func testAnOwnTitleCountsOnlyAtASongsLength() {
        XCTAssertNil(song(heard("Ali Abdaal - My Morning", "Ali Abdaal", 720)))
        XCTAssertNil(song(heard("BMW - The Drive", "BMW", 45)))
        XCTAssertNil(song(heard("My Morning | Ali Abdaal", "Ali Abdaal", 300)), "a name after a bar is on every kind of video")
    }

    // MARK: - Songs with an album, and YouTube Music

    func testASongWithItsAlbumNeedsNoSearch() {
        let found = song(heard("Obata Noheka", "Centigradz", 242, album: "Centigradz"), nil)
        XCTAssertEqual(found, SongJudge.Song(name: "Obata Noheka", artist: "Centigradz", album: "Centigradz", artworkURL: nil))
        XCTAssertNil(song(heard("Episode 4", "A Series", 800, album: "Season 2")), "longer than a song, the search has to know it")
    }

    func testAMusicVideoOnYouTubeMusicIsASong() {
        XCTAssertEqual(song(heard("Adare Wediwela", "Piyath Rajapakse", 222, music: true))?.artist, "Piyath Rajapakse")
        XCTAssertNil(song(heard("Official Trailer", "A Film", 120, music: true)))
    }

    // MARK: - What Apple's search knows

    func testTheSongIsPickedFromTheAnswers() {
        let weeknd = [
            Answer(name: "Blinding Lights (Remix)", artist: "The Weeknd & ROSALÍA", album: "Single", seconds: 216),
            Answer(name: "Blinding Lights", artist: "The Weeknd", album: "After Hours", seconds: 200, artwork: "https://a/600x600bb.jpg"),
            Answer(name: "Blinding Lights", artist: "Karaoke Hits", album: "Karaoke", seconds: 200),
        ]
        let found = song(heard("The Weeknd - Blinding Lights (Official Video)", "TheWeekndVEVO", 263), weeknd)
        XCTAssertEqual(found, SongJudge.Song(name: "Blinding Lights", artist: "The Weeknd", album: "After Hours", artworkURL: "https://a/600x600bb.jpg"))
        XCTAssertEqual(song(heard("The Weeknd & ROSALÍA - Blinding Lights (Remix)", "TheWeekndVEVO", 216), weeknd)?.name, "Blinding Lights (Remix)")
    }

    func testTheAlbumHeardWins() {
        let answers = [
            Answer(name: "Yellow", artist: "Coldplay", album: "Parachutes", seconds: 267, artwork: "p"),
            Answer(name: "Yellow (Live)", artist: "Coldplay", album: "Live in Buenos Aires", seconds: 267, artwork: "l"),
        ]
        XCTAssertEqual(song(heard("Yellow", "Coldplay", 267, album: "Parachutes", music: true), answers)?.artworkURL, "p")
        XCTAssertEqual(song(heard("Yellow (Live)", "Coldplay", 270, album: "Live in Buenos Aires", music: true), answers)?.artworkURL, "l")
    }

    /// Seen on YouTube Music: a single has the song's own name, and so does
    /// the single of its instrumental.
    func testTheSongWinsOverItsInstrumentalOnASingleOfTheSameName() {
        let answers = [
            Answer(name: "Blinding Lights (Instrumental)", artist: "The Weeknd", album: "Blinding Lights (Instrumental) - Single", seconds: 202, artwork: "i"),
            Answer(name: "Blinding Lights", artist: "The Weeknd", album: "After Hours", seconds: 200, artwork: "s"),
        ]
        XCTAssertEqual(song(heard("Blinding Lights", "The Weeknd", 202, album: "Blinding Lights", music: true), answers)?.artworkURL, "s")
        let live = [
            Answer(name: "Yellow (Live)", artist: "Coldplay", album: "Live in Buenos Aires", seconds: 270, artwork: "l"),
            Answer(name: "Yellow", artist: "Coldplay", album: "Parachutes", seconds: 267, artwork: "p"),
        ]
        XCTAssertEqual(song(heard("Yellow", "Coldplay", 270, album: "Live in Buenos Aires", music: true), live)?.artworkURL, "l", "the album says it is live")
    }

    func testAFilmSongIsFoundByItsWholeNameAndLength() {
        let answers = [Answer(name: "Kannan Varum Velai", artist: "Yuvan Shankar Raja, Anuradha Sriram", album: "Deepavali", seconds: 233, artwork: "k")]
        let title = "Kannan Varum Velai | 8K Video Song | கண்ணன் வரும் வேளை|  Deepavali | Jayam Ravi | Bhavana"
        XCTAssertEqual(song(heard(title, "Ayngaran Music", 237), answers)?.artworkURL, "k")
        XCTAssertNil(song(heard(title, "Ayngaran Music", 301), answers)?.artworkURL, "another recording")
        XCTAssertNil(song(heard("Kannan Varum Velai | Deepavali", "Someone", 237), answers), "nothing says it is a song")
    }

    func testAccentsScriptsAndFeaturedArtistsDoNotHideASong() {
        let bey = [Answer(name: "Déjà Vu (feat. Jay-Z)", artist: "Beyoncé", album: "B'Day", seconds: 240)]
        XCTAssertNotNil(song(heard("Beyonce - Deja Vu ft. Jay-Z", "beyonceVEVO", 245), bey)?.album)
        let yohani = [Answer(name: "Manike Mage Hithe (feat. Dulan ARX)", artist: "Satheeshan", album: "Single", seconds: 193, artwork: "m")]
        XCTAssertEqual(
            song(heard("Manike Mage Hithe  මැණිකේ මගේ හිතේ  - Official Cover - Yohani & Satheeshan", "Yohani", 168), yohani)?.artworkURL, "m",
            "its name in two scripts at once"
        )
    }

    func testNoAnswerIsNotANo() {
        XCTAssertEqual(SongJudge.decide(heard("Blinding Lights", "Someone"), answers: nil), .unknown)
        XCTAssertEqual(SongJudge.decide(heard("iPhone Review", "Someone"), answers: nil), .notASong)
        XCTAssertNotNil(song(heard("Kesha - TiK ToK (Lyrics)", "7clouds"), nil))
    }

    // MARK: - The questions

    func testWhatTheSearchIsAsked() {
        let questions: [(SongJudge.Heard, String)] = [
            (heard("The Weeknd - Blinding Lights (Official Video)", "TheWeekndVEVO"), "the weeknd blinding lights"),
            (heard("Blinding Lights", "The Weeknd", album: "After Hours"), "blinding lights the weeknd"),
            (heard("Shimmer", "Meghan Trainor - Topic"), "shimmer meghan trainor"),
            (heard("TXT (투모로우바이투게더) 'Angel Bite' Official MV", "HYBE LABELS"), "txt angel bite"),
            (heard("Manike Mage Hithe  මැණිකේ මගේ හිතේ  - Official Cover - Yohani & Satheeshan", "Yohani"), "manike mage hithe yohani and satheeshan"),
            (heard("Sumudu Walawaka | සුමුදු වළාවක - Cover by Thiwanka Mihiran", "Thiwanka Mihiran"), "sumudu walawaka thiwanka mihiran"),
            (heard("Acoustica Unlimited | Centigradz - Obata Noheka | ITN", "ITN Sri Lanka"), "centigradz obata noheka"),
            (heard("Lil Baby, GloRilla - Lil Baby & GloRilla - Redbone (Official Video)", "Lil Baby Official"), "lil baby glorilla redbone"),
            (heard("සඳකඩ පහන | Amal Perera | Official Video", "Amal Perera"), "සඳකඩ පහන amal perera"),
            (heard("Singin' in the Rain - Gene Kelly", "Turner"), "singin in the rain gene kelly"),
        ]
        for (heard, words) in questions { XCTAssertEqual(SongJudge.words(for: heard), words, heard.title) }
    }

    func testWhichStoresAreAsked() {
        XCTAssertEqual(SongJudge.stores(for: heard("Blinding Lights", "The Weeknd"), country: "us"), ["us"])
        XCTAssertEqual(SongJudge.stores(for: heard("Blinding Lights", "The Weeknd"), country: "lk"), ["us"])
        XCTAssertEqual(SongJudge.stores(for: heard("Blinding Lights", "The Weeknd"), country: "in"), ["us", "in"])
        XCTAssertEqual(SongJudge.stores(for: heard("夜に駆ける", "YOASOBI"), country: "us"), ["us", "jp"])
        XCTAssertEqual(SongJudge.stores(for: heard("봄날", "BTS"), country: "de"), ["us", "kr"])
        XCTAssertEqual(SongJudge.stores(for: heard("तुम ही हो", "T-Series"), country: "de"), ["us", "in"])
        XCTAssertEqual(SongJudge.searchURL("a b", country: "jp")?.absoluteString, "https://itunes.apple.com/search?term=a%20b&entity=song&limit=15&country=jp")
        XCTAssertNil(SongJudge.searchURL("", country: "us"))
    }

    func testApplesAnswersAreRead() throws {
        let answers = try XCTUnwrap(SongJudge.answers(from: Data(#"""
        {"resultCount":2,"results":[{"trackName":"Blinding Lights","artistName":"The Weeknd","collectionName":"After Hours","trackTimeMillis":200040,
        "artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/a/100x100bb.jpg"},{"artistName":"no name"}]}
        """#.utf8)))
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(answers[0].seconds, 200.04)
        XCTAssertTrue(answers[0].artwork.contains("600x600"), answers[0].artwork)
        XCTAssertNil(SongJudge.answers(from: Data("<html>".utf8)))
    }
}
