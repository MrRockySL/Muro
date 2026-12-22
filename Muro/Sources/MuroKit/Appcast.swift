import Foundation

/// The list of Muro versions that Sparkle reads (6.4, the app's Updater.swift):
/// an RSS feed with one item, the newest release. `muro-publish appcast`
/// writes it and puts it beside the catalog on Muro's server.
///
/// Sparkle compares `build` (CFBundleVersion) to decide what is newer, shows
/// `version`, downloads `downloadURL`, and installs it only when
/// `edSignature`, made with the private key on the owner's Mac, matches the
/// public key inside the Muro that is running.
public enum Appcast {
    public struct Release: Equatable {
        /// "6.4", the version people read.
        public var version: String
        /// CFBundleVersion, the number Sparkle compares.
        public var build: String
        public var minimumSystemVersion: String
        /// The DMG.
        public var downloadURL: URL
        /// The DMG's size in bytes, exactly.
        public var length: Int64
        /// The DMG's EdDSA signature, base64.
        public var edSignature: String
        /// The release page, for Download where Muro cannot update itself.
        public var releaseNotesURL: URL
        public var published: Date

        public init(version: String, build: String, minimumSystemVersion: String, downloadURL: URL,
                    length: Int64, edSignature: String, releaseNotesURL: URL, published: Date) {
            self.version = version
            self.build = build
            self.minimumSystemVersion = minimumSystemVersion
            self.downloadURL = downloadURL
            self.length = length
            self.edSignature = edSignature
            self.releaseNotesURL = releaseNotesURL
            self.published = published
        }
    }

    public static func xml(for release: Release) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <title>Muro</title>
            <link>https://murowallpaper.com</link>
            <description>New versions of Muro</description>
            <language>en</language>
            <item>
              <title>\(escape("Muro \(release.version)"))</title>
              <pubDate>\(rfc822(release.published))</pubDate>
              <sparkle:version>\(escape(release.build))</sparkle:version>
              <sparkle:shortVersionString>\(escape(release.version))</sparkle:shortVersionString>
              <sparkle:minimumSystemVersion>\(escape(release.minimumSystemVersion))</sparkle:minimumSystemVersion>
              <link>\(escape(release.releaseNotesURL.absoluteString))</link>
              <enclosure url="\(escape(release.downloadURL.absoluteString))" length="\(release.length)" type="application/octet-stream" sparkle:edSignature="\(escape(release.edSignature))"/>
            </item>
          </channel>
        </rss>

        """
    }

    /// Muro's releases on GitHub, where Download goes when nothing better is
    /// safe to open.
    public static let releasesPage = URL(string: "https://github.com/MrRockySL/Muro/releases/latest")!

    /// Where Download goes for a version the list names: its DMG, when that is
    /// on Muro's own GitHub releases, and the releases page otherwise. The
    /// list is not signed, only the updates are, so a list someone else
    /// changed can make Muro say a version exists, but cannot send anyone to
    /// a download of theirs.
    public static func trustedDownload(_ url: URL?) -> URL {
        guard let url = url?.standardized,
              url.scheme == "https", url.host == "github.com",
              url.user == nil, url.password == nil, url.port == nil,
              url.path.hasPrefix("/MrRockySL/Muro/releases/download/"),
              !url.path.contains("..")
        else { return releasesPage }
        return url
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(character)
            }
        }
        return out
    }

    /// RFC 822, as RSS wants it, in English whatever the Mac's language.
    static func rfc822(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }
}
