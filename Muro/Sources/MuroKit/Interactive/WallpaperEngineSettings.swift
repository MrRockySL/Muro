import Foundation

/// The settings a page made for Wallpaper Engine waits for (issue #83).
///
/// Such a page has its colors, speeds and switches in `project.json`, and gets
/// them from Wallpaper Engine when it opens. Without them it keeps whatever it
/// was written with, which can be nothing at all.
enum WallpaperEngineSettings {
    /// What to run in the page in `folder` to give it the settings its maker
    /// chose, or nil when it was not made for Wallpaper Engine.
    static func script(folder: URL, language: MuroLanguage) -> String? {
        // Some of these files end a list with a comma, which JSON does not
        // allow and Wallpaper Engine does.
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")),
              let project = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any],
              (project["type"] as? String)?.lowercased() == "web"
        else { return nil }
        let general = project["general"] as? [String: Any]
        // NaN is allowed in the reading above and stops the app when written.
        var settings = (general?["properties"] as? [String: [String: Any]] ?? [:])
            .filter { JSONSerialization.isValidJSONObject($0.value) }
        for (name, setting) in settings where setting["type"] as? String == "file" {
            settings[name]?["value"] = path(of: setting["value"] as? String ?? "", in: folder)
        }
        let common: [String: Any] = ["fps": 60, "language": code(for: language)]
        guard let settings = json(settings), let common = json(common) else { return nil }
        return "window.muro&&muro.__settings(\(settings),\(common))"
    }

    private static func json(_ object: Any) -> String? {
        (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// A picture or video of the wallpaper's own, the way a page expects it: it
    /// puts `file:///` in front. Empty is what it gets when there is none.
    private static func path(of name: String, in folder: URL) -> String {
        let file = folder.appendingPathComponent(name).standardizedFileURL
        guard !name.isEmpty, file.path.hasPrefix(folder.standardizedFileURL.path + "/"),
              FileManager.default.fileExists(atPath: file.path)
        else { return "" }
        return String(file.absoluteString.dropFirst("file:///".count))
    }

    /// Wallpaper Engine's own names for the languages.
    private static func code(for language: MuroLanguage) -> String {
        switch language {
        case .english: return "en-us"
        case .simplifiedChinese: return "zh-chs"
        case .traditionalChinese: return "zh-cht"
        case .japanese: return "ja-jp"
        case .korean: return "ko-kr"
        case .spanish: return "es-es"
        case .french: return "fr-fr"
        case .german: return "de-de"
        case .italian: return "it-it"
        case .portuguese: return "pt-br"
        case .russian: return "ru-ru"
        }
    }
}
