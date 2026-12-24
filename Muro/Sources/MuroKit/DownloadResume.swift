import Foundation

/// What is left of a download that was cut: enough to ask for the rest only.
public struct PartialDownload: Sendable {
    /// The system's own note, which knows the temporary file holding the part
    /// already here.
    public let resumeData: Data
    /// Which version of the file that part is from.
    public let version: String?

    public init(resumeData: Data, version: String?) {
        self.resumeData = resumeData
        self.version = version
    }
}

/// When a wallpaper download that was cut is carried on with, and when it has
/// to start again.
public enum DownloadResume {
    /// The wait before each new try, long enough together for a Mac to change
    /// networks or get its Wi-Fi back after sleep.
    static let pauses: [Duration] = [.seconds(2), .seconds(5), .seconds(10)]

    /// How long to wait before trying again, or nil to give up. Only a
    /// download that was cut part way is worth it (`left`), or one the server
    /// would not carry on with (`resumed`), which starts over.
    public static func pause(
        afterRetries retries: Int, error: Error, resumed: Bool, left: PartialDownload?
    ) -> Duration? {
        let refused = resumed && (error as? URLError)?.code == .badServerResponse
        guard left != nil || refused, pauses.indices.contains(retries) else { return nil }
        return pauses[retries]
    }

    /// What tells one version of a file from the next at the same address.
    public static func version(of response: URLResponse?) -> String? {
        let http = response as? HTTPURLResponse
        return http?.value(forHTTPHeaderField: "ETag") ?? http?.value(forHTTPHeaderField: "Last-Modified")
    }

    /// Which version of the file the part now here is from. More added to an
    /// earlier part does not make it newer: a file that changed in between
    /// would pass for one whole file at the next try.
    public static func version(after response: URLResponse?, continuing part: PartialDownload?) -> String? {
        guard let part, (response as? HTTPURLResponse)?.statusCode != 200 else { return version(of: response) }
        return part.version
    }

    /// Whether the `size` bytes received are one file from end to end. The
    /// system asks for the rest only if the file has not changed, but Muro's
    /// server sends the rest of the new one anyway, and the system joins the
    /// two. It also hands over the rest alone, as if it were the whole file,
    /// when the part already here is gone: macOS clears temporary files after
    /// three days, and cleaning apps do it sooner.
    public static func fits(_ response: HTTPURLResponse, size: Int64?, after part: PartialDownload?) -> Bool {
        guard response.statusCode == 206 else { return true }
        return version(of: response) == part?.version && size != nil && size == wholeSize(of: response)
    }

    /// The size of the whole file, the last number in
    /// `Content-Range: bytes 500-999/1000`.
    static func wholeSize(of response: HTTPURLResponse) -> Int64? {
        response.value(forHTTPHeaderField: "Content-Range")?
            .split(separator: "/").last.flatMap { Int64($0) }
    }
}
