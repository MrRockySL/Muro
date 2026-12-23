import Foundation

/// What was typed in the search field, one word at a time.
///
/// The whole phrase used to have to be in the title or in the category, so
/// "rain japan" did not find "Rain in Japan". Each word is now looked for on
/// its own, in any order, and each may be in a different place. Text with no
/// space in it, as Chinese and Japanese are written, stays in one piece.
///
/// Made once for a search, then asked about each wallpaper.
public struct SearchWords {
    private let words: [String]

    public init(_ typed: String) {
        words = typed.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Whether every word is somewhere in these texts, whatever its case and
    /// accents. Always true when nothing was typed, without reading the texts.
    public func matches(_ texts: @autoclosure () -> [String?]) -> Bool {
        if words.isEmpty { return true }
        let texts = texts().compactMap { $0 }
        return words.allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
    }
}
