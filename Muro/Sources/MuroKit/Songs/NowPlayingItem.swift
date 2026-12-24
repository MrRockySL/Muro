import Foundation

/// What macOS says is playing: the Mac's one Now Playing item, the one
/// Control Center shows, as `NowPlayingHelper` tells it.
public struct NowPlayingItem: Equatable, Sendable {
    /// The app's bundle id. For Safari, and any app made with its engine, the
    /// engine's own process is named here and the app in `parent`.
    public var app: String
    public var parent: String
    public var playing: Bool
    public var title: String
    /// The artist on a music site, the channel on YouTube.
    public var artist: String
    public var album: String
    /// In seconds. Nil for a live stream.
    public var duration: Double?
    /// How far into it was at `at`, in seconds, and how fast it plays.
    public var elapsed: Double?
    public var at: Date?
    public var rate: Double?
    /// The same for the same picture.
    public var picture: String
    public var pictureWidth: Int?
    public var pictureHeight: Int?
    /// The page has a next and a previous button of its own. Nil when macOS
    /// does not say.
    public var skips: Bool?

    public init(
        app: String, parent: String = "", playing: Bool = true, title: String, artist: String = "", album: String = "",
        duration: Double? = nil, elapsed: Double? = nil, at: Date? = nil, rate: Double? = nil,
        picture: String = "", pictureWidth: Int? = nil, pictureHeight: Int? = nil, skips: Bool? = nil
    ) {
        self.app = app
        self.parent = parent
        self.playing = playing
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.elapsed = elapsed
        self.at = at
        self.rate = rate
        self.picture = picture
        self.pictureWidth = pictureWidth
        self.pictureHeight = pictureHeight
        self.skips = skips
    }

    /// The app the person sees: Safari for a page in Safari.
    public var owner: String { parent.isEmpty ? app : parent }

    /// The same for the same thing playing.
    public var identity: String { [title, artist, album].joined(separator: "|") }

    /// It plays on YouTube Music, or another music site.
    ///
    /// macOS does not say which site a browser plays, so this goes by what
    /// only music sites give, measured in Chrome, Brave and Safari's engine
    /// (2026-12-23). A song of YouTube Music comes with its album, which a
    /// YouTube video never has. A music video there has no album, but it has
    /// next and previous buttons, which a video on YouTube has only in a
    /// playlist, and a picture of exactly 16 to 9, where YouTube's own is a
    /// little wider (336 by 188).
    public var isMusicSite: Bool {
        if !album.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        guard skips == true, let width = pictureWidth, let height = pictureHeight, width > 0 else { return false }
        return width * 9 / 16 == height
    }

    /// How far into it it is at `now`, in seconds.
    public func position(at now: Date) -> Double? {
        guard let elapsed else { return nil }
        var position = elapsed
        if playing, let at { position += max(0, now.timeIntervalSince(at)) * (rate.flatMap { $0 > 0 ? $0 : nil } ?? 1) }
        if let duration, duration > 0 { position = min(position, duration) }
        return max(0, position)
    }
}

/// One line from the helper.
public enum NowPlayingLine: Equatable, Sendable {
    case item(NowPlayingItem)
    /// The cover of what plays, as its file's bytes: empty when it has none.
    case picture(title: String, artist: String, data: Data)
    /// This macOS no longer has what the helper asks.
    case unavailable

    public init?(json: Data) {
        guard let fields = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let type = fields["type"] as? String
        else { return nil }
        func text(_ key: String) -> String { fields[key] as? String ?? "" }
        func number(_ key: String) -> Double? { (fields[key] as? NSNumber)?.doubleValue }
        switch type {
        case "item":
            self = .item(NowPlayingItem(
                app: text("app"), parent: text("parent"), playing: number("playing") == 1,
                title: text("title"), artist: text("artist"), album: text("album"),
                duration: number("duration").flatMap { $0 > 0 ? $0 : nil }, elapsed: number("elapsed"),
                at: number("at").map(Date.init(timeIntervalSince1970:)), rate: number("rate"),
                picture: text("picture"), pictureWidth: number("width").map { Int($0) },
                pictureHeight: number("height").map { Int($0) }, skips: number("skips").map { $0 == 1 }
            ))
        case "picture":
            self = .picture(title: text("title"), artist: text("artist"), data: Data(base64Encoded: text("data")) ?? Data())
        case "unavailable":
            self = .unavailable
        default:
            return nil
        }
    }
}

/// Which app a Now Playing item comes from, of the kinds Match the Song
/// tells apart.
public enum NowPlayingSource: Equatable, Sendable {
    /// YouTube Music as an app of its own: installed from Chrome or Safari,
    /// or one of the apps people made for it.
    case youTubeMusic
    case browser
    /// Any other app that calls itself a music app, like BitChord
    /// (`isMusicApp(at:)`; asked for on Discord, 2026-12-24).
    case musicApp
    /// Apple Music and Spotify, which Muro hears another way, and every app
    /// that is neither a music app nor a browser.
    case other

    /// `name` is the app's name as the Mac shows it, `browsers` the ids of
    /// the apps that open web links on this Mac, and `isMusicApp` what the
    /// app says of itself (`isMusicApp(at:)`).
    public init(owner: String, name: String?, browsers: Set<String> = [], isMusicApp: Bool = false) {
        let id = owner.lowercased()
        let name = (name ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        if id.hasSuffix(Self.youTubeMusicWebApp) || id.contains("youtube-music") || id.contains("youtubemusic")
            || id.contains("yt-music") || id.contains("ytmusic") || name.contains("youtubemusic") || name.contains("ytmusic") {
            self = .youTubeMusic
        } else if MusicPlayer.apps.contains(where: { $0.bundleID == owner }) {
            self = .other
        } else if isMusicApp {
            self = .musicApp
        } else if Self.isBrowser(owner, browsers) {
            self = .browser
        } else {
            self = .other
        }
    }

    /// An app made for music: on the Music Apps switch, and everything it
    /// plays comes from a music site.
    public var isForMusic: Bool { self == .youTubeMusic || self == .musicApp }

    /// Whether the app at `place` calls itself a music app. Every app gives
    /// macOS one category, the one the App Store and Launchpad sort by.
    /// Video players give the video one, so they stay out.
    public static func isMusicApp(at place: URL) -> Bool {
        let info = CFBundleCopyInfoDictionaryForURL(place as CFURL) as? [String: Any]
        return info?["LSApplicationCategoryType"] as? String == "public.app-category.music"
    }

    /// The id Chrome, Edge and Brave give music.youtube.com when it is
    /// installed as an app.
    private static let youTubeMusicWebApp = ".app.cinhimbnkkaeohfgghhklpknlkffjgod"

    private static func isBrowser(_ owner: String, _ browsers: Set<String>) -> Bool {
        if known.contains(owner) || browsers.contains(owner) { return true }
        // A site installed as an app: "com.google.Chrome.app.<id>" and
        // "com.apple.Safari.WebApp.<id>".
        for mark in [".app.", ".WebApp."] {
            guard let range = owner.range(of: mark) else { continue }
            let maker = String(owner[..<range.lowerBound])
            if known.contains(maker) || browsers.contains(maker) { return true }
        }
        return false
    }

    /// The browsers people use on a Mac. Any other app that opens web links
    /// counts too (`browsers`), so a new one works without being here.
    static let known: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "company.thebrowser.Browser", "company.thebrowser.dia",
        "com.operasoftware.Opera", "com.operasoftware.OperaGX", "com.vivaldi.Vivaldi", "com.kagi.kagimacOS",
        "com.duckduckgo.macos.browser", "app.zen-browser.zen", "org.mozilla.librewolf", "net.waterfox.waterfox",
        "com.openai.atlas", "ai.perplexity.comet", "com.sigmaos.sigmaos.macos",
    ]
}
