/// Wallpapers the person hid from Explore and Home, with Hide on a card.
///
/// Only those two pages ask. The Library keeps what is downloaded, and the
/// desktop, playlists and automations go on with a hidden one as before.
///
/// An id is never cleaned out of the list: one that left the catalog has no
/// card, and is still hidden if the catalog brings it back.
public enum HiddenWallpapers {
    /// Explore's section for them, which is the way back. There only while it
    /// has something to show.
    public static let section = "Hidden"

    /// What a card is hidden under. A day and night pair is one card, its day
    /// one, and a live wallpaper with colours is one card, its original.
    public static func id(for id: String) -> String {
        HostedColors.familyID(of: HostedDayNight.heartID(for: id))
    }

    public static func isHidden(_ id: String, in hidden: Set<String>) -> Bool {
        !hidden.isEmpty && hidden.contains(Self.id(for: id))
    }
}
