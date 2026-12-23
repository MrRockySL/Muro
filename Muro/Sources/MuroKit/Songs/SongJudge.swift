import Foundation

/// Tells a song from any other video, and which song it is, for what plays in
/// a browser (6.4). The owner's word (2026-12-23): only songs change the live
/// wallpaper, never an ordinary video.
///
/// A browser says a title, an artist and sometimes an album, and nothing
/// about what kind of thing plays. A song is one of three things:
///
/// - it comes with its album, which music sites give and video sites do not;
/// - Apple's music search knows it, with the title and the artist both the
///   same;
/// - its title says so ("Official Music Video", "Lyrics").
///
/// Measured on real YouTube titles (`diagnostics/browser-songs-2026-12-22`,
/// and the tests that go with this file).
public enum SongJudge {
    /// What a browser says about what it plays.
    public struct Heard: Equatable, Hashable, Sendable {
        public var title: String
        /// The artist on a music site, the channel on YouTube.
        public var artist: String
        public var album: String
        /// In seconds. Nil for a live stream, which has none.
        public var duration: Double?
        /// It came from YouTube Music, as far as can be told
        /// (`NowPlayingItem.isMusicSite`).
        public var fromMusicSite: Bool

        public init(title: String, artist: String, album: String = "", duration: Double? = nil, fromMusicSite: Bool = false) {
            self.title = title
            self.artist = artist
            self.album = album
            self.duration = duration
            self.fromMusicSite = fromMusicSite
        }
    }

    /// A song Apple's search answered with.
    public struct Answer: Equatable, Sendable {
        public var name: String
        public var artist: String
        public var album: String
        public var seconds: Double
        public var artwork: String

        public init(name: String, artist: String, album: String, seconds: Double, artwork: String = "") {
            self.name = name
            self.artist = artist
            self.album = album
            self.seconds = seconds
            self.artwork = artwork
        }
    }

    /// A song, under the name Muro shows it by.
    public struct Song: Equatable, Sendable {
        public var name: String
        public var artist: String
        public var album: String
        /// Its cover at 600 by 600, when Apple's search knew the song.
        public var artworkURL: String?
    }

    public enum Verdict: Equatable, Sendable {
        case song(Song)
        case notASong
        /// Apple's search did not answer. Asked again later, never taken for
        /// a no.
        case unknown
    }

    // MARK: - Before the search

    /// Shorter than any song, or longer: not worth a search.
    static let shortest = 30.0
    static let longest = 15 * 60.0
    /// A site that gives an album and a length past this may be playing an
    /// episode of a series. Then the search has to know it.
    static let longestByAlbum = 12 * 60.0

    /// What can be said without asking anybody: nil when the search decides.
    public static func beforeSearching(_ heard: Heard) -> Verdict? {
        let title = plain(heard.title)
        guard !title.isEmpty, !plain(heard.artist).isEmpty else { return .notASong }
        if let seconds = heard.duration, seconds < shortest || seconds > longest { return .notASong }
        return nil
    }

    /// What it is, with Apple's answers: nil when the search did not answer.
    public static func decide(_ heard: Heard, answers: [Answer]?) -> Verdict {
        if let known = beforeSearching(heard) { return known }
        let best = answers.flatMap { match(heard, $0) }
        if let best, !saysOtherwise(heard.title, except: best.name) {
            return .song(Song(name: best.name, artist: best.artist, album: best.album, artworkURL: best.artwork.isEmpty ? nil : best.artwork))
        }
        if best == nil, !heard.album.isEmpty, heard.duration ?? 0 <= longestByAlbum {
            return .song(Song(name: heard.title, artist: heard.artist, album: heard.album))
        }
        guard !saysOtherwise(heard.title) else { return .notASong }
        if saysSong(heard) || (heard.fromMusicSite && (heard.duration ?? 0) >= 60) {
            let own = tidy(heard)
            return .song(Song(name: own.name, artist: own.artist, album: heard.album))
        }
        return answers == nil ? .unknown : .notASong
    }

    // MARK: - What a title says

    /// "Official Music Video", "Official Audio", "Lyrics", "M/V", "Cover by",
    /// "Acoustic Version", in the languages songs are titled in; a VEVO
    /// channel; or the artist's own channel naming itself: "Rema - Oh No".
    static func saysSong(_ heard: Heard) -> Bool {
        songWords.contains { matches($0, heard.title) } || matches(songChannels, heard.artist) || isByItsChannel(heard)
    }

    /// "Artist - Song" and "Artist「Song」" where the artist is the channel,
    /// and as long as a song.
    static func isByItsChannel(_ heard: Heard) -> Bool {
        guard let seconds = heard.duration, seconds >= 90, seconds <= 480 else { return false }
        let owner = plain(channel(heard.artist))
        let title = withoutBrackets(heard.title).components(separatedBy: CharacterSet(charactersIn: "|｜")).first ?? heard.title
        let sides = title.components(separatedBy: " - ").map(calm)
        if owner.count > 1, let mark = title.rangeOfCharacter(from: CharacterSet(charactersIn: "「『\"“‘'")), calm(String(title[..<mark.lowerBound])) == owner {
            return true
        }
        guard owner.count > 1, sides.count == 2, !sides[0].isEmpty, !sides[1].isEmpty else { return false }
        return sides.contains { people(in: $0).contains(owner) || $0 == owner }
    }

    /// A reaction, a lesson, a trailer: about a song perhaps, and not one.
    /// `name` is a song whose own name may hold such a word.
    static func saysOtherwise(_ title: String, except name: String = "") -> Bool {
        var text = " " + plain(title) + " "
        let own = plain(name)
        if !own.isEmpty { text = text.replacingOccurrences(of: " \(own) ", with: " ") }
        return matches(otherWords, text)
    }

    /// What titles call a song, in the languages Muro speaks and the ones
    /// music is made in most.
    private static let songWords: [NSRegularExpression] = [
        #"\bofficial\s+(?:(?:music|lyrics?|lyrical|hd|4k|full|live|dance|performance|animated|tour|video|audio)\s+){0,2}(?:video|audio|visuali[sz]er|m/?v|song|cover|remix|clip)\b"#,
        #"\blyrics\b|\blyrical\b|\blyric\s+video\b|\blyric\s*(?:$|[)\]|])|\bmusic\s+video\b|\bvisuali[sz]er\b|\b(?:video|audio|full|title|hd|4k|8k)\s+songs?\b|\bnew\s+(?:\w+\s+){0,2}song\b|\b(?:gospel|worship|christmas|folk)\s+song\b|\bnursery\s+rhymes?\b|\bsong\s+for\s+kids\b|\bfancam\b"#,
        // Not the motorbikes, and not a ship's name: "MV Dali".
        #"\bm/v\b|[(\[]\s*mv\b|\bmv\s*(?:$|[)\]|\-–—(])|\bo\.\s?m\.\s?v\b|(?-i:\bOST\b)"#,
        #"\bcover\s+(?:song|version|by)\b|\b(?:acoustic|piano|guitar|drum|bass|violin|cello|sax|flute|reggae|rock|metal|jazz|vocal|band)\s+cover\b|[(\[|\-–—]\s*cover\s*(?:$|[)\]|\-–—])|\bcover\s*\|"#,
        #"\bslowed\b.*\breverb\b|\bsped\s+up\b|\bnightcore\b|\b(?:opening|ending|theme)\s+(?:theme|song)\b|\b(?:opening|ending)\b.*["“][^"”]+["”]\s*by\b|\bsoundtrack\b"#,
        #"\bacoustic\s+(?:version|session|video)\b|[(\[|\-–—]\s*(?:acoustic|unplugged|live)\s*(?:$|[)\]|])|[(\[]\s*live\s+(?:at|from|in|on|session|version|performance|video)\b|\blive\s+(?:performance|session|studio\s+session)\b"#,
        // Spanish, Portuguese, Italian, French, German, Polish, Turkish,
        // Indonesian, Vietnamese.
        #"\b(?:v[ií]deo|[áa]udio|clip|clipe|videoclip)\s+(?:oficial|ufficiale|officiel)\b|\bletra\b|\bparoles\b|\bcon\s+testo\b|\bmusikvideo\b|\bsongtext\b|\bteledysk\b|\bşarkı\s+sözleri\b|\blirik\b|\blời\s+bài\s+hát\b"#,
        #"премьера\s+(?:клипа|песни|трека)|официальн\S*\s+(?:клип|видео|аудио)|текст\s+песни"#,
        "歌ってみた|ミュージックビデオ|主題歌|主题曲|主題曲|歌詞|歌词|翻唱|官方完整版|뮤직비디오|가사|주제가",
        "गाना|गीत|பாடல்|పాట|ගීතය|සින්දුව|أغنية|اغنية|كلمات|เนื้อเพลง",
    ].map(expression)
    private static let songChannels = expression(#"vevo$|\s-\stopic$"#)
    private static let otherWords = expression(
        #" (?:reaction|reactions|reacts?|reacting|behind the scenes?|making of|teaser|trailers?|tutorials?|lessons?|how to|interview|explained|meaning|review|reviews|unboxing|podcast|episode|highlights?|announcement|documentary|top \d+|ranking|ranked|compilation|vlog|gameplay|walkthrough|play along|guitar chords|news|nonstop|non stop|jukebox|full album|type beat|quiz|lyrics? test|guess the|finish the lyrics) "#
    )

    // MARK: - The search

    /// What Apple's search is asked for: the song and its artist, as far as
    /// the title tells them apart.
    public static func words(for heard: Heard) -> String {
        let title = Title(heard.title)
        let artist = plain(channel(heard.artist))
        func short(_ part: String) -> String { part.split(separator: " ").prefix(8).joined(separator: " ") }
        // "Artist - Song", wherever in the title it stands.
        let pair = title.sections.first { $0.count > 1 }
        let parts = (heard.fromMusicSite || !heard.album.isEmpty ? title.sections.first : pair) ?? title.sections.map { $0[0] }
        guard let first = parts.first else { return plain(heard.title) }
        if heard.fromMusicSite || !heard.album.isEmpty || parts.count == 1 {
            // The artist is not in the title: from YouTube Music, and from a
            // person's own channel.
            let whole = " " + parts.joined(separator: " ") + " "
            return whole.contains(" \(artist) ") ? short(first) : short(first) + " " + short(artist)
        }
        return short(first) + " " + short(parts[1])
    }

    /// The stores to ask, in order, until one knows the song: the American
    /// one, which has the most, then one of the stores with songs of their
    /// own, when the title's writing or the person's own country points to
    /// it. Another country's store adds nothing: one was asked for 55 songs the
    /// American one did not know, and it knew none of them.
    public static func stores(for heard: Heard, country: String) -> [String] {
        let letters = (heard.title + heard.artist).unicodeScalars
        func has(_ range: ClosedRange<UInt32>) -> Bool { letters.contains { range.contains($0.value) } }
        let second: String?
        if has(0x3040...0x30FF) { second = "jp" }
        else if has(0xAC00...0xD7AF) || has(0x1100...0x11FF) { second = "kr" }
        else if has(0x0900...0x0D7F) { second = "in" }
        else if has(0x4E00...0x9FFF) { second = ["tw", "hk", "jp", "cn"].contains(country) ? country : "tw" }
        else { second = ["jp", "kr", "in", "tw", "hk", "cn"].contains(country) ? country : nil }
        return ["us"] + (second.map { [$0] } ?? [])
    }

    /// The iTunes search for a song, in one country's store.
    public static func searchURL(_ term: String, country: String) -> URL? {
        guard !term.isEmpty else { return nil }
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "15"),
            URLQueryItem(name: "country", value: country),
        ]
        return parts.url
    }

    public static func answers(from data: Data) -> [Answer]? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = json["results"] as? [[String: Any]]
        else { return nil }
        return results.compactMap { result in
            guard let name = result["trackName"] as? String, let artist = result["artistName"] as? String else { return nil }
            let art = (result["artworkUrl100"] as? String).flatMap(SongCovers.bigger)?.absoluteString ?? ""
            return Answer(
                name: name, artist: artist, album: result["collectionName"] as? String ?? "",
                seconds: ((result["trackTimeMillis"] as? NSNumber)?.doubleValue ?? 0) / 1000, artwork: art
            )
        }
    }

    /// The answer that is the song heard, or nil: its name has to be what
    /// the title says and its artist has to be named too, in the title or as
    /// the channel. The plain song wins over a live, remixed or karaoke one
    /// nothing heard speaks of, then the one on the album heard, then the one
    /// nearest in length.
    static func match(_ heard: Heard, _ answers: [Answer]) -> Answer? {
        let title = Title(heard.title), main = title.parts, inside = title.inside
        let whole = " " + plain(heard.title) + " "
        let owner = plain(channel(heard.artist)), tight = owner.replacingOccurrences(of: " ", with: "")
        let owners = " " + plain(heard.artist) + " "
        let album = plain(heard.album)
        let strong = saysSong(heard) || heard.fromMusicSite
        var best: (rank: (Int, Int, Double), answer: Answer)?
        for answer in answers {
            let bare = calm(withoutBrackets(answer.name.components(separatedBy: " - ").first ?? answer.name))
            let name = bare.isEmpty ? plain(answer.name) : bare
            let people = people(in: answer.artist)
            guard !name.isEmpty, !people.isEmpty else { continue }
            var named = false, sung = false
            for part in main {
                guard let left = part == name ? part : without(people + [owner], in: part) else { continue }
                let padded = " \(left) "
                guard padded.contains(" \(name) "), length(name) >= 0.6 * length(left) else { continue }
                named = true
                // The artist in the same part as the name: "Straight Up
                // Karan Aujla".
                if left != part, people.contains(where: { " \(part) ".contains(" \($0) ") }) { sung = true }
            }
            guard named else { continue }
            // A film song is titled with its actors and not its singers.
            // Where the title says it is a song, the whole name and the
            // length together are enough.
            if strong, main.contains(name), name.contains(" "), length(name) >= 10,
               let seconds = heard.duration, abs(answer.seconds - seconds) <= 5 { sung = true }
            if !sung {
                sung = people.contains { person in
                    (person.count > 3 && tight.contains(person.replacingOccurrences(of: " ", with: ""))) || person == owner
                        || owners.contains(" \(person) ")
                        || main.contains { $0 != name && " \($0) ".contains(" \(person) ") }
                        || inside.contains { " \($0) ".contains(" \(person) ") }
                        || (strong && whole.contains(" \(person) ") && person != name)
                }
            }
            guard sung else { continue }
            let extra = Set(plain(answer.name + " " + answer.album).split(separator: " ").map(String.init))
                .intersection(versions).subtracting((whole + " " + album).split(separator: " ").map(String.init)).count
            let sameAlbum = !album.isEmpty && (plain(answer.album).hasPrefix(album) || album.hasPrefix(plain(answer.album)))
            let rank = (extra, sameAlbum ? 0 : 1, abs(answer.seconds - (heard.duration ?? answer.seconds)))
            if best == nil || rank < best!.rank { best = (rank, answer) }
        }
        return best?.answer
    }

    private static let versions: Set<String> = [
        "live", "remix", "instrumental", "karaoke", "acoustic", "sped", "slowed", "reverb", "edit", "mix", "cover",
        "demo", "tribute", "session", "sessions", "unplugged", "lofi", "nightcore", "reprise", "acapella", "originally",
    ]

    // MARK: - Reading a title

    /// Words that say what a video is and never which song.
    private static let noise: Set<String> = [
        "official", "music", "video", "audio", "lyric", "lyrics", "lyrical", "visualizer", "visualiser", "remaster",
        "remastered", "hd", "hq", "uhd", "4k", "8k", "mv", "clip", "full", "song", "songs", "version", "ver", "oficial",
        "videoclip", "original", "new", "with", "latest",
    ]

    /// Letters and numbers of any script, small, without accents, with one
    /// space between words: what names are compared by.
    static func plain(_ text: String) -> String {
        let apart = text.replacingOccurrences(of: #"(?i)\bm/v\b"#, with: "mv", options: .regularExpression)
            .precomposedStringWithCompatibilityMapping.decomposedStringWithCanonicalMapping
        var scalars = String.UnicodeScalarView()
        // Only the accents of the Latin, Greek and Cyrillic letters: the
        // vowel signs of other scripts are part of the word.
        scalars.append(contentsOf: apart.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) })
        var out = String.UnicodeScalarView()
        for scalar in String(scalars).precomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            switch scalar {
            case "&": out.append(contentsOf: " and ".unicodeScalars)
            case "'", "’", "‘": continue
            default:
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                     .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
                    out.append(scalar)
                default: out.append(" ")
                }
            }
        }
        return String(out).split(separator: " ").joined(separator: " ")
    }

    /// `plain` without the words that only say what a video is, without a
    /// year, and without who else is on it ("ft. …").
    static func calm(_ text: String) -> String {
        plain(text).replacingOccurrences(of: #"\b(?:ft|feat|featuring|prod)\b.*$"#, with: "", options: .regularExpression)
            .split(separator: " ")
            .filter { !noise.contains(String($0)) && $0.range(of: #"^(?:19|20)\d\d$"#, options: .regularExpression) == nil }
            .joined(separator: " ")
    }

    /// A title in its parts: "The Weeknd", "Blinding Lights".
    struct Title {
        /// Between its bars, and in each between its dashes and quotes.
        /// Never an empty one in either.
        var sections: [[String]] = []
        /// What its brackets hold.
        var inside: [String] = []
        /// Every part, and every half of one written in two scripts.
        var parts: [String] = []

        init(_ title: String) {
            let text = title as NSString
            inside = brackets.matches(in: title, range: NSRange(location: 0, length: text.length))
                .map { plain(text.substring(with: $0.range(at: 1))) }.filter { !$0.isEmpty }
            let bare = quoted.stringByReplacingMatches(
                in: withoutBrackets(title), range: NSRange(location: 0, length: (withoutBrackets(title) as NSString).length),
                withTemplate: " - $1 - "
            )
            let all = split(bare, at: bars).map { split($0, at: dashes).map(calm).filter { !$0.isEmpty && !isOnlyCover($0) } }
            for part in all.joined() {
                let halves = Self.halves(of: part)
                parts += halves.count > 1 ? [part] + halves : [part]
            }
            // To ask with: a name written a second time in the letters of
            // India, Sri Lanka, Thailand or Arabia goes, and so does a part
            // that only says again what came before.
            var asking = all.filter { !$0.isEmpty }
            if let first = asking.first?.first, !Self.isLatin(first),
               let same = inside.first(where: { Self.isLatin($0) && !calm($0).isEmpty && !isOnlyCover($0) }) {
                asking[0][0] = calm(same)
            }
            let isTwice = asking.first?.first.map(Self.isLatin) ?? false
            var said = Set<String>()
            sections = asking.map { section in
                section.compactMap { part in
                    let left = isTwice ? part.split(separator: " ").filter { !Self.isSecondScript($0) }.joined(separator: " ") : part
                    let words = Set(left.split(separator: " ").map(String.init)).subtracting(["and", "x"])
                    guard !words.isSubset(of: said) else { return nil }
                    said.formUnion(words)
                    return left
                }
            }.filter { !$0.isEmpty }
        }

        private static func isLatin(_ text: some StringProtocol) -> Bool {
            text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value < 0x250 }
        }
        private static func isSecondScript(_ word: Substring) -> Bool {
            word.unicodeScalars.contains { (0x0600...0x0EFF).contains($0.value) }
        }
        /// "manike mage hithe මැණිකේ මගේ හිතේ" in two.
        private static func halves(of part: String) -> [String] {
            var halves: [[Substring]] = [], latin: Bool?
            for word in part.split(separator: " ") {
                let isLatin = isLatin(word) || !word.unicodeScalars.contains { $0.properties.isAlphabetic }
                if latin == isLatin { halves[halves.count - 1].append(word) } else { halves.append([word]) }
                latin = isLatin
            }
            return halves.map { $0.joined(separator: " ") }
        }
    }

    private static func isOnlyCover(_ part: String) -> Bool {
        let words = part.split(separator: " ")
        return words.last == "cover" && words.count <= 3
    }

    private static func split(_ text: String, at marks: NSRegularExpression) -> [String] {
        let whole = text as NSString
        var parts: [String] = [], from = 0
        for found in marks.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            parts.append(whole.substring(with: NSRange(location: from, length: found.range.location - from)))
            from = found.range.location + found.range.length
        }
        parts.append(whole.substring(from: from))
        return parts
    }

    static func withoutBrackets(_ text: String) -> String {
        brackets.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ")
    }

    private static let brackets = expression(
        #"[(\[【（]((?:[^()\[\]【】（）]|[(\[【（][^()\[\]【】（）]*[)\]】）])*)[)\]】）]"#
    )
    private static let bars = expression(#"\s*[|｜•]\s*|\s+/{1,2}\s+"#)
    private static let dashes = expression(#"\s+[-–—·~_]+\s+|\s*[「」『』“”"]\s*|:\s+|\s+by\s+|[-–—]{1,2}\s+"#)
    /// A name in single quotes: "TXT 'Angel Bite' Official MV". Not the
    /// ones of "Singin' in the Rain" and "Rock 'n' Roll".
    private static let quoted = expression(#"(?<![^\s(\[])['‘](\S[^'’‘]+|\S[^‘]+?\S)['’](?=$|[\s)\],])"#)

    /// A channel's name as the artist's: without "- Topic", "VEVO",
    /// "Official".
    static func channel(_ name: String) -> String {
        name.replacingOccurrences(of: #"(?i)(?: - topic|vevo| offi[czs]ial.*| offiziell.*| music| tv| channel| records| and \d+ more)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The artists of an answer, one by one: "Ed Sheeran & Beyoncé".
    static func people(in artist: String) -> [String] {
        let marked = artist.replacingOccurrences(
            of: #"(?i),|&|\bfeat\b\.?|\bft\b\.?|\band\b|\bwith\b|\bx\b"#, with: "\n", options: .regularExpression
        )
        var people = marked.components(separatedBy: "\n").map(plain).filter { $0.count > 1 }
        let whole = plain(artist)
        if people.count > 1, !whole.isEmpty { people.append(whole) }
        return people
    }

    /// `part` with these names taken out, or nil when nothing is left.
    private static func without(_ names: [String], in part: String) -> String? {
        var text = " \(part) "
        for name in names.sorted(by: { $0.count > $1.count }) where name.count > 1 {
            text = text.replacingOccurrences(of: " \(name) ", with: " ")
        }
        let left = text.split(separator: " ").joined(separator: " ")
        return left.isEmpty ? nil : left
    }

    private static func length(_ text: String) -> Double {
        Double(text.unicodeScalars.lazy.filter { $0 != " " }.count)
    }

    /// The name and artist to show for a song only its title told: "Artist -
    /// Song (Official Video)" as YouTube's titles are written, without the
    /// words that say what the video is.
    static func tidy(_ heard: Heard) -> (name: String, artist: String) {
        let owner = channel(heard.artist)
        guard !heard.fromMusicSite else { return (heard.title, owner) }
        // Brackets that only say what the video is go. What the others hold
        // stays whole: their dashes and bars are not the title's.
        var kept: [String] = [], title = heard.title
        for found in brackets.matches(in: title, range: NSRange(location: 0, length: (title as NSString).length)).reversed() {
            let words = (title as NSString).substring(with: found.range(at: 1))
            var instead = " "
            if !calm(words).isEmpty, !isSaying(words) {
                kept.append((title as NSString).substring(with: found.range))
                instead = "\u{1}\(kept.count - 1)\u{2}"
            }
            title = (title as NSString).replacingCharacters(in: found.range, with: instead)
        }
        func clean(_ part: String) -> String {
            var text = part.replacingOccurrences(of: endWords, with: "", options: .regularExpression)
            for (index, words) in kept.enumerated() { text = text.replacingOccurrences(of: "\u{1}\(index)\u{2}", with: words) }
            return text.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–—:/\"“”"))
        }
        func bare(_ part: String) -> String {
            calm(part.replacingOccurrences(of: "\u{1}\\d+\u{2}", with: " ", options: .regularExpression))
        }
        func isNamed(_ part: String) -> Bool {
            let bare = bare(part)
            return !bare.isEmpty && !isOnlyCover(bare) && !matches(anySong, bare) && !clean(part).isEmpty
        }
        // "ENHYPEN 'Bloody Paradise' Official MV", and "Opening | "Unravel"
        // by TK".
        let text = title as NSString, whole = NSRange(location: 0, length: text.length)
        if let found = quoted.firstMatch(in: title, range: whole) ?? doubleQuoted.firstMatch(in: title, range: whole) {
            let name = clean(text.substring(with: found.range(at: 1)))
            let before = split(text.substring(to: found.range.location), at: bars).last { isNamed($0) }.map(clean) ?? ""
            let after = split(text.substring(from: found.range.location + found.range.length), at: bars)[0].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, after.lowercased().hasPrefix("by "), isNamed(String(after.dropFirst(3))) {
                return (name, clean(String(after.dropFirst(3))))
            }
            if !name.isEmpty, !before.isEmpty, !before.contains(" - ") { return (name, before) }
        }
        let section = split(title, at: bars).first(where: isNamed) ?? title
        var said = Set<String>()
        let sides = split(section, at: hyphens).filter { side in
            let words = Set(bare(side).split(separator: " ").map(String.init)).subtracting(["and", "x"])
            guard isNamed(side), !words.isSubset(of: said) else { return false }
            said.formUnion(words)
            return true
        }
        let whose = " " + plain(owner) + " "
        guard sides.count > 1 else { return (sides.first.map(clean) ?? heard.title, owner) }
        // "Song - Artist" where the channel is the artist, or where it is
        // the first side that says "Official Video".
        func isOwner(_ side: String) -> Bool { " \(plain(clean(side))) ".contains(whose) }
        func says(_ side: String) -> Bool { side.range(of: endWords, options: .regularExpression) != nil }
        let songFirst = isOwner(sides[0]) || isOwner(sides[1])
            ? isOwner(sides[1]) && !isOwner(sides[0]) : says(sides[0]) && !says(sides[1])
        return songFirst ? (clean(sides[0]), clean(sides[1])) : (clean(sides[1]), clean(sides[0]))
    }

    /// The words at the end of a title that say what the video is.
    private static let endWords = #"(?i)[\s\-–—:]*\b(?:with\s+)?(?:official\s+)?(?:(?:music|lyrics?|full|hd|4k|8k)[\s/]+)*(?:official\s+cover|video(?:\s+songs?)?|audio|(?:4k|8k|hd|full)\s+songs?|visuali[sz]er|lyrics?|lyrical|m/?v|o\.m\.v)\b[\s\-–—:.]*$"#
    private static func isSaying(_ words: String) -> Bool { songWords.contains { matches($0, words) && !words.contains(" from ") } }
    private static let hyphens = expression(#"\s+[-–—_]\s+"#)
    private static let doubleQuoted = expression(#"["“「『]([^"”」』]{2,})["”」』]"#)
    /// "New Hindi Song 2026" is no name.
    private static let anySong = expression(
        #"^(?:(?:hit|hits|best|love|sad|romantic|hindi|sinhala|tamil|telugu|punjabi|bhojpuri|malayalam|kannada|bengali|english|korean|japanese|arabic|spanish|christmas)\s*)+$"#
    )

    private static func expression(_ pattern: String) -> NSRegularExpression {
        // The patterns are Muro's own, so they always compile.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}
