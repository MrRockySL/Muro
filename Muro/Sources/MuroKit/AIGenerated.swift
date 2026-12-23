import Foundation

/// The wallpapers marked AI-generated in the catalog (issue #80).
///
/// A wallpaper without the mark may still be one: some are hard to tell. So
/// nothing a person reads says "not AI", only "not marked".
public enum AIGenerated {
    /// Whether a wallpaper is marked. The catalog's word wins while it is
    /// there, so a mark taken back goes from a download too; without it, what
    /// the download kept.
    public static func isMarked(catalog: CatalogEntry?, kept: WallpaperEntry?) -> Bool {
        if let catalog { return catalog.aiGenerated == true }
        return kept?.aiGenerated == true
    }

    /// Whether Explore shows its AI filter: only once something it lists is
    /// marked, since until then the filter would do nothing.
    public static func offersFilter(marks: [Bool]) -> Bool {
        marks.contains(true)
    }
}
