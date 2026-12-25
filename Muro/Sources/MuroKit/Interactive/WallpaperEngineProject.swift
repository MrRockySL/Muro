import Foundation

/// What a Wallpaper Engine wallpaper says it is, in the `project.json` of its
/// folder (issue #83).
///
/// A video comes in as that video and a web page as an interactive wallpaper.
/// A scene is drawn by Wallpaper Engine itself and an application is a Windows
/// program, so neither can be imported.
public struct WallpaperEngineProject {
    public enum Kind: String {
        case video, web, scene, application
    }

    public let kind: Kind
    /// The name it gives itself, or nil.
    public let title: String?
    /// The file it opens with, when it lies in the folder.
    public let file: URL?

    /// Nil when the folder has no `project.json`, or one that is not Wallpaper
    /// Engine's: other tools use that name too.
    public init?(folder: URL) {
        // Some of these files end a list with a comma, which JSON does not
        // allow and Wallpaper Engine does.
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")),
              let object = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any],
              let kind = (object["type"] as? String).flatMap({ Kind(rawValue: $0.lowercased()) })
        else { return nil }
        self.kind = kind
        let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title?.isEmpty == false ? title : nil
        // Only a file right in the folder. A path that leads out of it could
        // name anything on the Mac.
        let name = object["file"] as? String ?? ""
        let inside = !name.isEmpty && name != ".." && !name.contains("/") && !name.contains("\\")
        let url = folder.appendingPathComponent(name)
        file = inside && FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The video this folder is a wallpaper of, or nil.
    public var video: URL? { kind == .video ? file : nil }
}
