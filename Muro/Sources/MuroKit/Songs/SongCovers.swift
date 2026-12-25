import CoreGraphics
import Foundation
import ImageIO

/// Finding a song's cover on the internet.
///
/// Spotify gives a song's id, and its public cover lookup (oEmbed) turns that
/// into the cover. Apple Music gives a store link for a song from its store,
/// which Apple's iTunes lookup turns into the cover; for anything else, the
/// iTunes search finds the album by its artist and name. Neither needs an
/// account or a key. What leaves the Mac is the Spotify id, or the artist,
/// album and song names (`SECURITY.md`).
public enum SongCovers {
    /// Spotify's public cover lookup for a song or podcast episode id.
    public static func spotifyLookupURL(for spotifyID: String) -> URL? {
        let parts = spotifyID.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == "spotify", parts[1] == "track" || parts[1] == "episode",
              !parts[2].isEmpty
        else { return nil }
        var components = URLComponents(string: "https://open.spotify.com/oembed")!
        components.queryItems = [URLQueryItem(name: "url", value: "https://open.spotify.com/\(parts[1])/\(parts[2])")]
        return components.url
    }

    /// The cover link in Spotify's answer.
    public static func artworkURL(spotifyAnswer data: Data) -> URL? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let thumb = json["thumbnail_url"] as? String
        else { return nil }
        return secure(thumb)
    }

    /// The iTunes lookup for a song's store link: the song's own id (`i=`)
    /// first, then the album's (`p=`), then an id at the end of the path
    /// ("…/album/name/id1440857781").
    public static func lookupURL(storeURL: String) -> URL? {
        guard let parts = URLComponents(string: storeURL) else { return nil }
        let items = parts.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? $0 : nil }
        }
        var id = value("i") ?? value("p")
        if id == nil, let last = parts.path.split(separator: "/").last {
            let digits = last.hasPrefix("id") ? last.dropFirst(2) : last[...]
            if !digits.isEmpty, digits.allSatisfy(\.isNumber) { id = String(digits) }
        }
        guard let id else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "id", value: id)]
        return components.url
    }

    /// The iTunes search for an album by its artist and name, as the demo
    /// searched, with a few answers to pick the right one from.
    public static func albumSearchURL(artist: String, album: String) -> URL? {
        let term = [artist, album].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        return components.url
    }

    /// The iTunes search for a song by its artist and name, for a song whose
    /// album finds nothing.
    public static func songSearchURL(artist: String, song: String) -> URL? {
        guard !song.isEmpty else { return nil }
        let term = [artist, song].filter { !$0.isEmpty }.joined(separator: " ")
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        return components.url
    }

    /// The cover in an iTunes answer, at 600 by 600. The answer whose artist
    /// and album match the names given wins; without one, the first answer,
    /// as the demo took it.
    public static func artworkURL(itunesAnswer data: Data, artist: String = "", album: String = "") -> URL? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = json["results"] as? [[String: Any]]
        else { return nil }
        let withArt = results.filter { $0["artworkUrl100"] is String }
        let wantArtist = plain(artist), wantAlbum = plain(album)
        let match = withArt.first { result in
            let gotArtist = plain(result["artistName"] as? String ?? "")
            let gotAlbum = plain(result["collectionName"] as? String ?? "")
            let artistFits = wantArtist.isEmpty || gotArtist.contains(wantArtist) || wantArtist.contains(gotArtist)
            let albumFits = wantAlbum.isEmpty || gotAlbum.hasPrefix(wantAlbum) || wantAlbum.hasPrefix(gotAlbum)
            return artistFits && albumFits && !gotArtist.isEmpty
        }
        guard let art = (match ?? withArt.first)?["artworkUrl100"] as? String else { return nil }
        return bigger(art)
    }

    /// Apple's covers come as 100 by 100; the same link asks for any size.
    public static func bigger(_ artwork: String) -> URL? {
        secure(artwork.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
    }

    /// Names compared without case, accents, "(Deluxe)" style notes and
    /// " - Single" endings.
    static func plain(_ text: String) -> String {
        var value = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
        for mark in [" (", " [", " - "] {
            if let range = value.range(of: mark) { value = String(value[..<range.lowerBound]) }
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Only https links are fetched.
    private static func secure(_ link: String) -> URL? {
        guard let url = URL(string: link), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    // MARK: - Over the network

    /// A session of its own: nothing kept on disk, and a short wait, since a
    /// cover that takes long is a song that has already changed.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.httpAdditionalHeaders = ["Accept": "application/json, image/*"]
        return URLSession(configuration: configuration)
    }()

    /// The cover of a song, or nil when none is found. A cover the app gave
    /// itself is used first.
    public static func cover(for track: SongTrack) async -> CGImage? {
        if let link = track.artworkURL.flatMap(secure), let image = await image(at: link) { return image }
        // A browser's song was looked up already, and only the same song's
        // cover counts (`SongJudge`). The looser searches below could bring
        // another's.
        if track.player == .browser { return nil }
        if let id = track.spotifyID, let lookup = spotifyLookupURL(for: id),
           let answer = await data(at: lookup), let link = artworkURL(spotifyAnswer: answer),
           let image = await image(at: link) {
            return image
        }
        if let store = track.storeURL, let lookup = lookupURL(storeURL: store),
           let answer = await data(at: lookup), let link = artworkURL(itunesAnswer: answer),
           let image = await image(at: link) {
            return image
        }
        if let search = albumSearchURL(artist: track.artist, album: track.album),
           let answer = await data(at: search),
           let link = artworkURL(itunesAnswer: answer, artist: track.artist, album: track.album),
           let image = await image(at: link) {
            return image
        }
        if let search = songSearchURL(artist: track.artist, song: track.name),
           let answer = await data(at: search),
           let link = artworkURL(itunesAnswer: answer, artist: track.artist),
           let image = await image(at: link) {
            return image
        }
        // A song of the person's own, which no store knows: the cover Apple
        // Music shows for it. Only where Muro may already ask Apple Music
        // (the person said yes when Match the Song was turned on), so this
        // never puts a question on screen by itself.
        if track.player == .appleMusic, SongScripts.isAllowed(.appleMusic) {
            return await appleMusicOwnCover()
        }
        return nil
    }

    /// The cover of the song Apple Music is playing, read from the app.
    private static func appleMusicOwnCover() async -> CGImage? {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("muro-cover-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        guard case .success(let printed) = await SongScripts.run(
            SongScripts.appleMusicArtworkScript, arguments: [file.path], timeout: 10
        ), printed.contains("ok"), let data = try? Data(contentsOf: file)
        else { return nil }
        return image(from: data)
    }

    /// Asked again beside the first time when there is no answer after each of
    /// these, in seconds. Most answers take a third of a second, but now and
    /// then one takes 1 to 4 (a packet lost on the way; 3 of 12 on
    /// 2026-12-25), and the screens keep the song before meanwhile.
    static let askAgainAfter: [TimeInterval] = [0.6, 1.8]

    static func data(at url: URL) async -> Data? {
        await firstAnswer(askAgainAfter: askAgainAfter) {
            do {
                let (data, response) = try await session.data(from: url)
                return .some((response as? HTTPURLResponse)?.statusCode == 200 ? data : nil)
            } catch let error as URLError where error.code == .notConnectedToInternet {
                return .some(nil)
            } catch {
                return nil
            }
        }
    }

    /// The first answer of `ask`, asked again after each of the pauses while
    /// there is none. `ask` gives nil when it got no answer, and an answer
    /// that is nil when there is nothing to find, which ends it: the next
    /// place is looked in at once.
    static func firstAnswer(
        askAgainAfter pauses: [TimeInterval], _ ask: @escaping @Sendable () async -> Data??
    ) async -> Data? {
        await withTaskGroup(of: Data??.self) { tries in
            for pause in [0] + pauses {
                tries.addTask {
                    if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
                    return Task.isCancelled ? nil : await ask()
                }
            }
            for await answer in tries {
                guard let answer else { continue }
                tries.cancelAll()
                return answer
            }
            return nil
        }
    }

    /// The small picture a browser has for what it plays, as a cover: its
    /// middle, square, since YouTube's pictures are wide and put a song's
    /// cover in the middle, and made bigger with clean edges.
    public static func cover(fromBrowser data: Data, side: Int = 600) async -> CGImage? {
        guard let picture = image(from: data) else { return nil }
        let short = min(picture.width, picture.height)
        guard short > 0, let middle = picture.cropping(to: CGRect(
            x: (picture.width - short) / 2, y: (picture.height - short) / 2, width: short, height: short
        )) else { return nil }
        guard short < side else { return middle }
        if #available(macOS 26, *), let sharp = await SongCoverEnlarger.enlarged(middle, side: side) { return sharp }
        return resized(middle, to: side) ?? middle
    }

    static func resized(_ image: CGImage, to side: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    public static func image(at url: URL) async -> CGImage? {
        guard let data = await data(at: url) else { return nil }
        return image(from: data)
    }

    /// A picture from its file's bytes, JPEG, PNG or anything else ImageIO
    /// reads.
    public static func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
