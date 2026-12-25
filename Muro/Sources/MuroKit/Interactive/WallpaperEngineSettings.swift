import Foundation

/// The settings a page made for Wallpaper Engine waits for (issue #83).
///
/// Such a page has its colors, speeds and switches in `project.json`, and gets
/// them from Wallpaper Engine when it opens. Without them it keeps whatever it
/// was written with, which can be nothing at all.
///
/// The person can change them on the wallpaper's page. What they changed, and
/// nothing else, is kept in UserDefaults under the wallpaper's id, like the
/// likes. Never in the wallpaper's folder: cloud sync carries that folder file
/// by file, and it would no longer be the one that was imported.
///
/// `project.json` comes from the internet, so nothing in it is taken as read:
/// what makes no sense is left out.
public enum WallpaperEngineSettings {
    /// What to run in the page in `folder` to give it its settings, with what
    /// the person changed, or nil when it was not made for Wallpaper Engine.
    static func script(folder: URL, language: MuroLanguage) -> String? {
        guard let general = general(in: folder) else { return nil }
        var settings = properties(of: general)
        for (name, setting) in settings where setting["type"] as? String == "file" {
            settings[name]?["value"] = path(of: setting["value"] as? String ?? "", in: folder)
        }
        for (name, value) in changes(in: folder) where settings[name] != nil {
            settings[name]?["value"] = value.object
        }
        let common: [String: Any] = ["fps": 60, "language": code(for: language)]
        guard let settings = json(settings), let common = json(common) else { return nil }
        return "window.muro&&muro.__settings(\(settings),\(common))"
    }

    /// Far more than a list of settings needs. The file is read whole.
    private static let largestFile = 4_000_000

    /// `general` in the folder's `project.json`, or nil when it was not made
    /// for Wallpaper Engine.
    private static func general(in folder: URL) -> [String: Any]? {
        let file = folder.appendingPathComponent("project.json")
        // Some of these files end a list with a comma, which JSON does not
        // allow and Wallpaper Engine does.
        guard let about = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              about.isRegularFile == true, about.fileSize ?? 0 <= largestFile,
              let data = try? Data(contentsOf: file),
              let project = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any],
              (project["type"] as? String)?.lowercased() == "web"
        else { return nil }
        return project["general"] as? [String: Any] ?? [:]
    }

    /// The same way of reading that allows the comma allows NaN and Infinity,
    /// which stop the app when they are written back.
    private static func properties(of general: [String: Any]) -> [String: [String: Any]] {
        (general["properties"] as? [String: Any] ?? [:])
            .compactMapValues { $0 as? [String: Any] }
            .filter { JSONSerialization.isValidJSONObject($0.value) }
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

    // MARK: - What the person can change

    public enum Value: Equatable {
        case flag(Bool)
        case number(Double)
        case text(String)

        /// nil for anything a setting cannot be.
        init?(_ object: Any?) {
            if let text = object as? String {
                self = .text(text)
            } else if let number = object as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    self = .flag(number.boolValue)
                } else if number.doubleValue.isFinite {
                    self = .number(number.doubleValue)
                } else {
                    return nil
                }
            } else {
                return nil
            }
        }

        var object: Any {
            switch self {
            case .flag(let on): return on
            case .number(let number): return number
            case .text(let text): return text
            }
        }

        /// As words, and to compare: a list can hold "2" and its value be 2.
        public var words: String {
            switch self {
            case .flag(let on): return String(on)
            case .number(let number): return String(format: "%.10g", number)
            case .text(let text): return text
            }
        }
    }

    public struct Choice {
        public let title: String
        public let value: Value
    }

    /// One setting, as the wallpaper's page shows it.
    public struct Setting: Identifiable {
        public enum Kind {
            case color
            case slider(ClosedRange<Double>, step: Double)
            case toggle
            case choice([Choice])
            case text
        }

        /// Its name in `project.json`.
        public let id: String
        public let title: String
        public let kind: Kind
        /// What the wallpaper's maker chose.
        public let original: Value
        /// All of it, as the page is given it.
        let definition: [String: Any]
    }

    /// More than anybody would go through, so a file with a million of them
    /// is not a million rows.
    static let mostShown = 300

    /// The settings of the page in `folder` that Muro can show, in their
    /// maker's order. Empty when it has none.
    public static func settings(
        in folder: URL, language: MuroLanguage = Localization.shared.language
    ) -> [Setting] {
        guard let general = general(in: folder) else { return [] }
        let all = general["localization"] as? [String: Any] ?? [:]
        let translations = [code(for: language), "en-us"].compactMap { all[$0] as? [String: Any] }
        let sorted = properties(of: general)
            .map { (order: number($0.value["order"]) ?? .infinity,
                    index: number($0.value["index"]) ?? .infinity, name: $0.key, setting: $0.value) }
            .sorted { ($0.order, $0.index, $0.name) < ($1.order, $1.index, $1.name) }
        return Array(sorted.lazy.compactMap { _, _, name, setting -> Setting? in
            guard let original = Value(setting["value"]),
                  let kind = kind(of: setting, original: original, translations: translations)
            else { return nil }
            return Setting(
                id: name, title: words(setting["text"], translations) ?? tidy(name),
                kind: kind, original: original, definition: setting
            )
        }.prefix(mostShown))
    }

    /// nil for a kind Muro does not show, and for one whose value is not of
    /// its kind. The page is still given those as they are.
    private static func kind(
        of setting: [String: Any], original: Value, translations: [[String: Any]]
    ) -> Setting.Kind? {
        switch (setting["type"] as? String, original) {
        case ("color", .text(let text)):
            return rgb(text) == nil ? nil : .color
        case ("bool", .flag):
            return .toggle
        case ("textinput", .text):
            return .text
        case ("slider", .number(let value)):
            let ends = [number(setting["min"]) ?? 0, number(setting["max"]) ?? 100].sorted()
            let length = ends[1] - ends[0]
            guard length > 0, length.isFinite else { return nil }
            // Wallpaper Engine's sliders go by whole numbers unless told not to.
            let whole = (ends + [value]).allSatisfy { $0 == $0.rounded() }
            let places = min(max(number(setting["precision"]) ?? 2, 0), 6)
            let usual = setting["fraction"] as? Bool ?? !whole ? pow(10, -places) : 1
            var step = number(setting["step"]) ?? usual
            if step <= 0 || step > length { step = min(usual, length) }
            return .slider(ends[0]...ends[1], step: max(step, length / 10_000))
        case ("combo", .text), ("combo", .number):
            let choices = (setting["options"] as? [Any] ?? []).prefix(mostShown).compactMap { option -> Choice? in
                let option = option as? [String: Any]
                guard let value = Value(option?["value"]) else { return nil }
                return Choice(title: words(option?["label"], translations) ?? tidy(value.words), value: value)
            }
            return choices.isEmpty ? nil : .choice(choices)
        default:
            return nil
        }
    }

    private static func number(_ object: Any?) -> Double? {
        guard case .number(let number)? = Value(object) else { return nil }
        return number
    }

    /// The nearest place on a slider to `value`, never off its ends.
    public static func snapped(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        let steps = ((value - range.lowerBound) / step).rounded()
        // 0.1 three times is 0.30000000000000004, which is no number to show.
        let place = Double(String(format: "%.10g", range.lowerBound + steps * step)) ?? value
        return min(max(place, range.lowerBound), range.upperBound)
    }

    /// "1 0.5 0", the way these files write a color: red, green and blue, 0 to
    /// 1. nil for anything else.
    public static func rgb(_ text: String) -> [Double]? {
        let parts = text.split(separator: " ").map { Double($0) ?? .nan }
        guard parts.count == 3, parts.allSatisfy(\.isFinite) else { return nil }
        return parts.map { min(max($0, 0), 1) }
    }

    public static func color(red: Double, green: Double, blue: Double) -> Value {
        .text([red, green, blue]
            .map { String(format: "%g", (min(max($0, 0), 1) * 10_000).rounded() / 10_000) }
            .joined(separator: " "))
    }

    // MARK: - Their names

    /// What a setting or an option is called, or nil when it does not say or
    /// it is a key nobody translated.
    private static func words(_ object: Any?, _ translations: [[String: Any]]) -> String? {
        guard var text = object as? String else { return nil }
        // Wallpaper Engine's own, in nearly every wallpaper. Its name is in
        // Wallpaper Engine, not in the file.
        if text == "ui_browse_properties_scheme_color" { return L("Theme Color") }
        if text.hasPrefix("ui_") || text.hasPrefix("user_") {
            guard let found = translations.lazy.compactMap({ $0[text] as? String }).first else { return nil }
            text = found
        }
        text = text.prefix(1000)
            .replacingOccurrences(of: "<br[^>]*>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</?[a-zA-Z][^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(longestName))
    }

    private static let longestName = 120

    /// "star_speed" as "Star speed".
    private static func tidy(_ name: String) -> String {
        let words = name.prefix(longestName).split { $0 == "_" || $0 == "-" || $0.isWhitespace }.joined(separator: " ")
        return words.isEmpty ? String(name.prefix(longestName)) : words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: - What the person changed

    /// Something was changed. Every page showing this wallpaper, in the
    /// gallery and on each display, runs `script` if it is in `folder`.
    static let didChange = Notification.Name("MuroWallpaperEngineSettingsDidChange")

    /// An imported wallpaper's folder is named after its id.
    private static func key(_ id: String) -> String { "wallpaperEngineSettings.\(id)" }

    /// What the person changed, by name. The rest is as its maker chose.
    public static func changes(in folder: URL) -> [String: Value] {
        (UserDefaults.standard.dictionary(forKey: key(folder.lastPathComponent)) ?? [:]).compactMapValues { Value($0) }
    }

    /// Keeps `changes` in place of the ones before, and gives every page
    /// showing this wallpaper the settings that are different now, those put
    /// back to the original included. Call on the main thread.
    public static func save(_ changes: [String: Value], for settings: [Setting], in folder: URL) {
        let before = self.changes(in: folder)
        guard changes != before else { return }
        if changes.isEmpty {
            forget(folder.lastPathComponent)
        } else {
            UserDefaults.standard.set(changes.mapValues(\.object), forKey: key(folder.lastPathComponent))
        }
        var told: [String: Any] = [:]
        for setting in settings where changes[setting.id] != before[setting.id] {
            var definition = setting.definition
            definition["value"] = (changes[setting.id] ?? setting.original).object
            told[setting.id] = definition
        }
        guard let told = json(told) else { return }
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [
            "folder": folder.lastPathComponent, "script": "window.muro&&muro.__settings(\(told))",
        ])
    }

    /// The wallpaper is deleted, or all of it is back to the original.
    static func forget(_ id: String) {
        UserDefaults.standard.removeObject(forKey: key(id))
    }
}
