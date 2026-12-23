import AppIntents
import MuroKit

/// Muro's actions in the Shortcuts app: Set Wallpaper, with the Library to
/// pick from, Pause Live Wallpapers and Resume Live Wallpapers.
///
/// Each one is carried out as the `muro://` link that asks for the same thing
/// (`RemoteLinks.run`), so it does what the link does, in its turn and under
/// the same rules. Unlike a link, it tells its shortcut when it failed.
///
/// macOS learns about them from the list `build-app.sh` puts in the app, not
/// from the code, and a saved shortcut knows an action by the name of its type
/// and its parameters. Renaming one breaks the shortcuts people made with it.
///
/// Their words are `LocalizedStringResource`, not `L`: Shortcuts shows them
/// while Muro may not be running, so macOS looks them up itself, in the same
/// files, and in the language it has for Muro.
struct SetWallpaperAction: AppIntent {
    static var title = LocalizedStringResource("Set Wallpaper")

    @Parameter(title: LocalizedStringResource("Live Wallpaper"))
    var wallpaper: WallpaperChoice

    /// Left empty, it goes where picking it in the menu bar would put it.
    @Parameter(title: LocalizedStringResource("Where"))
    var place: WallpaperPlace?

    func perform() async throws -> some IntentResult {
        let surface = place.flatMap { MuroLink.Surface(rawValue: $0.rawValue) }
        try await carryOut(.set(id: wallpaper.id, display: nil, surface: surface))
        return .result()
    }
}

struct PauseAction: AppIntent {
    static var title = LocalizedStringResource("Pause Live Wallpapers")

    func perform() async throws -> some IntentResult {
        try await carryOut(.pause)
        return .result()
    }
}

struct ResumeAction: AppIntent {
    static var title = LocalizedStringResource("Resume Live Wallpapers")

    func perform() async throws -> some IntentResult {
        try await carryOut(.resume)
        return .result()
    }
}

/// The reason is in the log, where a link's is (`RemoteLinks`).
private struct CouldNotChange: Error, CustomLocalizedStringResourceConvertible {
    let localizedStringResource = LocalizedStringResource("The live wallpaper could not be changed.")
}

private func carryOut(_ link: MuroLink) async throws {
    guard await RemoteLinks.run(link) else { throw CouldNotChange() }
}

/// The same places as `MuroLink.Surface`, by the same names.
enum WallpaperPlace: String, AppEnum {
    case all, desktop, lockscreen, screensaver

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Where"))
    static var caseDisplayRepresentations: [WallpaperPlace: DisplayRepresentation] = [
        .all: DisplayRepresentation(title: LocalizedStringResource("Everywhere")),
        .desktop: DisplayRepresentation(title: LocalizedStringResource("Desktop")),
        .lockscreen: DisplayRepresentation(title: LocalizedStringResource("Lock screen")),
        .screensaver: DisplayRepresentation(title: LocalizedStringResource("Screen saver")),
    ]
}

/// A live wallpaper in the Library, as Shortcuts lists it.
struct WallpaperChoice: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Live Wallpaper"))
    static var defaultQuery = WallpaperChoices()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct WallpaperChoices: EntityStringQuery {
    func entities(for identifiers: [String]) async -> [WallpaperChoice] {
        await library().filter { identifiers.contains($0.id) }
    }

    func entities(matching text: String) async -> [WallpaperChoice] {
        await library().filter { $0.title.localizedCaseInsensitiveContains(text) }
    }

    func suggestedEntities() async -> [WallpaperChoice] {
        await library()
    }

    @MainActor
    private func library() -> [WallpaperChoice] {
        AppStore.shared.localItems.map { WallpaperChoice(id: $0.id, title: $0.title) }
    }
}
