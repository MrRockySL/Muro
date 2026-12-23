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

    /// Whether what was received is one file from end to end. The system asks
    /// for the rest only if the file has not changed, but Muro's server sends
    /// the rest of the new one anyway, and the system joins the two.
    public static func fits(_ response: HTTPURLResponse, after part: PartialDownload?) -> Bool {
        response.statusCode != 206 || version(of: response) == part?.version
    }
}
