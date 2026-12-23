import Foundation

/// Asks Apple's music search which song a browser plays (`SongJudge`), with
/// no account and no key. What leaves the Mac is the title and the artist, or
/// the channel, of what plays, and only of what Match the Song listens to
/// (`SECURITY.md`).
public actor SongSearch {
    /// Apple answers about 20 questions a minute from one place and then none
    /// for a while. Muro stays under it.
    static let mostAMinute = 16

    private var asked: [Date] = []
    private let session: URLSession
    private let country: String

    public init(country: String? = Locale.current.region?.identifier) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        configuration.httpAdditionalHeaders = ["Accept": "application/json"]
        session = URLSession(configuration: configuration)
        self.country = (country ?? "US").lowercased()
    }

    /// The one song that is the one heard, an empty list when Apple knows no
    /// such song, or nil when it did not answer.
    public func match(_ heard: SongJudge.Heard) async -> [SongJudge.Answer]? {
        let words = SongJudge.words(for: heard)
        for store in SongJudge.stores(for: heard, country: country) {
            guard let url = SongJudge.searchURL(words, country: store),
                  let data = await data(at: url), let answers = SongJudge.answers(from: data)
            else { return nil }
            if let best = SongJudge.match(heard, answers) { return [best] }
        }
        return []
    }

    private func data(at url: URL) async -> Data? {
        while true {
            let now = Date()
            asked.removeAll { now.timeIntervalSince($0) > 60 }
            guard asked.count >= Self.mostAMinute, let oldest = asked.first else { break }
            try? await Task.sleep(for: .seconds(max(0.2, 60.5 - now.timeIntervalSince(oldest))))
            if Task.isCancelled { return nil }
        }
        if Task.isCancelled { return nil }
        asked.append(Date())
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }
}
