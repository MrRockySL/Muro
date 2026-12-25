import SwiftUI
import MuroKit

/// Explore, rebuilt in the 3.0 language (2026-08-24).
///
/// It used to sit straight on the window's flat black with its controls
/// scattered along one line: category chips crowded into the left corner and
/// two small dropdowns pushed to the right. Next to the redesigned Library it
/// read as a different app. It is now the same page the Library is: the
/// coloured background, the inset glass tray, one centred glass control for
/// the categories, and a second line for the filters that narrow them.
struct ExploreView: View {
    @EnvironmentObject var store: AppStore
    @State private var category = "All"
    /// Which way the last category change went, read off the order of the
    /// pills themselves, so the grid leaves towards the pill you came from.
    /// A resolution or FPS change leaves it alone: those are not a direction,
    /// so they reuse whichever way the row last moved.
    @State private var categoryShift: CGFloat = 1
    @State private var resolution = "All"
    @State private var fps = "All"
    /// Leaves out the wallpapers marked AI-generated (issue #80).
    @State private var unmarkedOnly = false
    /// Newest first, or the most hearts first (owner, 2026-12-09), inside
    /// whichever section is open.
    @State private var sort = Sort.newest

    enum Sort {
        case newest, mostLoved
    }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 24),
        GridItem(.flexible(), spacing: 24),
        GridItem(.flexible(), spacing: 24)
    ]

    /// Real values present in the catalog/library — the dropdowns only
    /// offer resolutions and frame rates that actually exist.
    private var resolutionOptions: [String] {
        let present = Set(store.exploreItems.filter { !$0.isInteractive && !$0.isStatic }.map(\.resolutionLabel))
        return ["4K", "1440p", "1080p"].filter(present.contains)
    }

    private var fpsOptions: [String] {
        Set(store.exploreItems.filter { !$0.isInteractive && !$0.isStatic }.map { "\(standardFrameRate($0.fps))" })
            .sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }
    }

    /// Newest publish first, so a drop lands at the top of the grid instead of
    /// behind however many wallpapers this user happens to have downloaded.
    /// The category tabs and the filters narrow this order rather than
    /// replacing it, so a fresh batch is at the top of Cars as well as of All.
    private var filtered: [WallpaperItem] { matching(unmarkedOnly: unmarkedOnly) }

    private func matching(unmarkedOnly: Bool) -> [WallpaperItem] {
        let search = SearchWords(store.searchText)
        let found = store.exploreItems.filter { item in
            if category == HostedColors.section {
                // Not a category: the live wallpapers that have colours,
                // whatever their own category is (owner, 2026-11-27).
                if store.colorFamily(of: item.id) == nil { return false }
            } else if category == HostedDayNight.section {
                // Nor this: the day and night live wallpapers, each as its
                // day one, whatever their own category is (owner, 2026-12-16).
                if !item.isDayNight { return false }
            } else if category == "All" {
                // Still pictures and interactive wallpapers have sections of
                // their own, and All is for live wallpapers, which is what
                // people come to Explore for (owner, 2026-12-01, after a
                // tester asked how to hide the still ones).
                if item.isStatic || item.isInteractive { return false }
            } else if item.category != category {
                return false
            }
            // An interactive wallpaper has no resolution or frame rate: it is
            // drawn at the screen's own. A filter on either leaves it out.
            if narrowed, item.isInteractive { return false }
            // Nor has a still picture a frame rate: the filters are about
            // live wallpapers.
            if narrowed, item.isStatic { return false }
            if resolution != "All", item.resolutionLabel != resolution { return false }
            if fps != "All", "\(standardFrameRate(item.fps))" != fps { return false }
            if unmarkedOnly, item.isMarkedAI { return false }
            return item.matches(search)
        }
        // Most Loved: the most hearts first, in every section. The order
        // changes only when the counts are read again, never under the
        // pointer.
        if sort == .mostLoved { return store.mostLovedOrder(found) }
        // The Static section keeps its own order: the pinned first (AJ's
        // picture), then newest first (owner, 2026-11-27).
        if category == HostedStatics.category { return store.staticOrder(found) }
        // The Colors section keeps the list's order too.
        if category == HostedColors.section { return store.colorOrder(found) }
        if category == HostedDayNight.section { return store.dayNightOrder(found) }
        return found
    }

    private var narrowed: Bool { resolution != "All" || fps != "All" }

    /// Changing any of these re-makes the grid, which is what gives the
    /// crossfade something to fade between. Search is left out on purpose: it
    /// filters on every keystroke and should not restart an animation each
    /// time.
    private var filterKey: String { "\(category)|\(resolution)|\(fps)|\(unmarkedOnly)|\(sort)" }

    var body: some View {
        ZStack {
            MuroPageBackground()
            GlassTray {
                VStack(alignment: .leading, spacing: 0) {
                    categoryRow
                        .padding(.horizontal, 40)
                        .padding(.top, 30)
                    filterRow
                        .padding(.horizontal, 40)
                        .padding(.top, 14)
                    // A new scroll view for each category and filter, so a
                    // new one always starts at its top instead of at the
                    // depth the last one was scrolled to (owner, 2026-09-30).
                    // Overlaid in a ZStack, so the two pass through each other
                    // in place while the transition runs.
                    ZStack {
                        GlassScrollView(fadeTop: 22, fadeBottom: 46) {
                            Group {
                                if filtered.isEmpty {
                                    emptyState
                                } else {
                                    VStack(spacing: 22) {
                                        catalogNotice
                                        grid
                                    }
                                }
                            }
                            .padding(.horizontal, 40)
                            .padding(.top, 22)
                            .padding(.bottom, 40)
                        }
                        .id(filterKey)
                        .transition(.muroPage(shift: categoryShift))
                    }
                    .animation(.muroPage, value: filterKey)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 20)
            .padding(.top, 88)
            .padding(.bottom, 20)
        }
        // A category the catalog no longer has would leave the page filtered
        // to nothing, with no lit segment to say why.
        .onChange(of: store.categories) { _, list in
            if category != "All", category != HostedColors.section, category != HostedDayNight.section,
               !list.contains(category) { category = "All" }
        }
        .onChange(of: store.hasColorOptions) { _, has in
            if !has, category == HostedColors.section { category = "All" }
        }
        .onChange(of: store.hasDayNight) { _, has in
            if !has, category == HostedDayNight.section { category = "All" }
        }
        .onChange(of: store.hasMarkedAI) { _, has in
            if !has { unmarkedOnly = false }
        }
    }

    // MARK: - Categories

    /// The categories, then Colors after Static, while any live wallpaper
    /// has colours (owner, 2026-11-27), then Day and Night last, while any
    /// pair is listed (owner, 2026-12-16).
    private var categoryOptions: [PillOption] {
        [PillOption("All", L("All", ctx: "filter"))]
            + store.categories.map { PillOption($0, categoryTitle($0)) }
            + (store.hasColorOptions ? [PillOption(HostedColors.section, categoryTitle(HostedColors.section))] : [])
            + (store.hasDayNight ? [PillOption(HostedDayNight.section, categoryTitle(HostedDayNight.section))] : [])
    }

    private var categorySelection: Binding<String> {
        Binding(
            get: { category },
            set: { new in
                guard new != category else { return }
                // Direction first, and outside the animation: the
                // transition is built as the view re-renders, so it has to
                // already know which way this one is going.
                let order = categoryOptions.map(\.id)
                if let from = order.firstIndex(of: category),
                   let to = order.firstIndex(of: new) {
                    categoryShift = to >= from ? 1 : -1
                }
                category = new
            }
        )
    }

    private func categorySegments(padding: CGFloat) -> some View {
        PillSegments(
            options: categoryOptions,
            selection: categorySelection,
            height: 42,
            labelSize: 13.5,
            horizontalPadding: padding,
            minSegmentWidth: Self.categoryMinWidth
        )
    }

    /// The width of "All" at the full padding, so a tighter bar never makes
    /// it a pill taller than it is wide, and the full one is unchanged.
    private static let categoryMinWidth: CGFloat = 50

    /// Centred like the Library's tabs. A library has four tabs and always
    /// fits; a catalog can grow a category at any time.
    ///
    /// A bar too wide for the row first tightens the room inside each
    /// segment, a step at a time from 16 points down to 10, before it gives
    /// up and scrolls (owner, 2026-12-09). Since Christmas and Colors joined,
    /// English needs 14 at the gallery's opening width, and German, French
    /// and Portuguese 10. A bar still too wide after that, Spanish and Russian
    /// today, scrolls sideways with an arrow at each end. Before, it scrolled
    /// with nothing to say so, and Colors was simply cut off.
    private var categoryRow: some View {
        ViewThatFits(in: .horizontal) {
            centred(categorySegments(padding: 16))
            centred(categorySegments(padding: 14))
            centred(categorySegments(padding: 12))
            centred(categorySegments(padding: 10))
            if #available(macOS 15.0, *) {
                ScrollingPillSegments(
                    options: categoryOptions,
                    selection: categorySelection,
                    height: 42,
                    labelSize: 13.5,
                    horizontalPadding: 10,
                    minSegmentWidth: Self.categoryMinWidth
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    categorySegments(padding: 10).padding(.horizontal, 2).padding(.vertical, 3)
                }
            }
        }
        .frame(height: 58)
    }

    private func centred(_ bar: some View) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            bar
            Spacer(minLength: 0)
        }
    }

    // MARK: - Filters

    private var filterRow: some View {
        HStack(spacing: 10) {
            if store.searchActive {
                // Before the spacer, so it is narrower only when the filters
                // leave it less room.
                SearchField(minWidth: 90)
                    .layoutPriority(1)
            } else {
                Text(countLine)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
                    // With every filter set, Russian and Portuguese need the
                    // room at the opening width.
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 12)
            if narrowed || unmarkedOnly { clearFilters }
            FilterDropdown(
                title: L("Sort"),
                value: sort == .newest ? L("Newest") : L("Most Loved", ctx: "sort"),
                isSet: sort == .mostLoved,
                width: 200,
                options: {
                    [
                        MenuOption(title: L("Newest"), checked: sort == .newest) { sort = .newest },
                        MenuOption(title: L("Most Loved", ctx: "sort"), checked: sort == .mostLoved) { sort = .mostLoved },
                    ]
                }
            )
            FilterDropdown(
                title: L("Resolution"),
                value: resolution,
                width: 190,
                options: { pickOptions(all: resolutionOptions, selection: resolution) { resolution = $0 } }
            )
            FilterDropdown(
                title: L("FPS"),
                value: fps,
                width: 160,
                options: { pickOptions(all: fpsOptions, selection: fps) { fps = $0 } }
            )
            // Only once something is marked. "Not marked" and never "not AI":
            // some are hard to tell.
            if store.hasMarkedAI {
                FilterDropdown(
                    title: L("AI"),
                    value: unmarkedOnly ? L("Not marked") : "All",
                    width: 210,
                    options: {
                        [
                            MenuOption(title: L("All", ctx: "filter"), checked: !unmarkedOnly) { unmarkedOnly = false },
                            MenuOption(title: L("Not marked as AI"), checked: unmarkedOnly) { unmarkedOnly = true },
                        ]
                    }
                )
            }
        }
        .frame(height: 44)
        .animation(.easeOut(duration: 0.18), value: narrowed || unmarkedOnly)
    }

    private var countLine: String {
        let count = filtered.count
        if category == "All" { return LN("%@ live wallpapers", count) }
        if category == InteractiveWallpapers.category { return LN("%@ interactive wallpapers", count) }
        if category == HostedStatics.category { return LN("%@ static wallpapers", count) }
        if category == HostedColors.section { return LN("%@ live wallpapers with colors", count) }
        if category == HostedDayNight.section { return LN("%@ day and night live wallpapers", count) }
        return LN("%@ wallpapers in %@", count, categoryTitle(category))
    }

    private var clearFilters: some View {
        Button {
            resolution = "All"
            fps = "All"
            unmarkedOnly = false
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(L("Clear filters"))
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
            }
            .foregroundStyle(Color.muroAccent)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .modifier(TintedChipSurface(interactive: true))
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
    }

    private func pickOptions(
        all: [String], selection: String, choose: @escaping (String) -> Void
    ) -> [MenuOption] {
        (["All"] + all).map { value in
            MenuOption(title: value == "All" ? L("All", ctx: "filter") : value,
                       checked: selection == value) { choose(value) }
        }
    }

    // MARK: - Grid

    /// Cards carry the Library's trash button rather than a right-click menu.
    /// A wallpaper you downloaded can be sent away from here the same way it
    /// can from the Library, through the same confirmation, and the menu that
    /// used to be the only route to it is gone (owner, 2026-08-24).
    private var grid: some View {
        LazyVGrid(columns: gridColumns, spacing: 24) {
            ForEach(filtered) { item in
                WallpaperCard(
                    item: item, persistentTitle: true, showsDelete: true,
                    alwaysShowsHearts: sort == .mostLoved
                )
            }
        }
    }

    // MARK: - Empty states

    /// The network got in the way rather than the filters, and there is
    /// genuinely nothing to show. Someone with downloads still has a grid, and
    /// gets `catalogNotice` above it instead of this.
    private var connectionProblem: CatalogError? {
        store.catalog.isEmpty ? store.catalogError : nil
    }

    /// Three different reasons a page can be empty, and each one deserves its
    /// own answer. Saying "Nothing matches that" to someone whose connection
    /// is blocked sends them to fiddle with filters that were never the
    /// problem, which is what a user reported.
    @ViewBuilder private var emptyState: some View {
        if !store.catalogLoaded, store.catalog.isEmpty {
            loadingState
        } else if let problem = connectionProblem {
            connectionState(problem)
        } else {
            noMatchesState
        }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.muroAccent)
            Text(L("Loading wallpapers…"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 84)
    }

    private func connectionState(_ problem: CatalogError) -> some View {
        VStack(spacing: 12) {
            emptyIcon(symbol(for: problem))
            Text(problem.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.muroInk)
            Text(problem.detail)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.muroSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
            retryButton
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }

    private var noMatchesState: some View {
        VStack(spacing: 12) {
            emptyIcon("sparkle.magnifyingglass")
            Text(L("Nothing matches that"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.muroInk)
            Text(noMatchesHint)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.muroSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }

    private var noMatchesHint: String {
        if unmarkedOnly, !matching(unmarkedOnly: false).isEmpty {
            return L("What matches is marked AI-generated. Clear the filters to see it.")
        }
        return store.searchText.isEmpty
            ? L("Try another category, or widen the resolution and frame rate.")
            : L("No wallpaper called %@. Try another word.", store.searchText)
    }

    /// The catalog is missing but the user's own downloads still fill the
    /// grid. Without this the page looks complete and nothing says that most
    /// of Explore is absent.
    @ViewBuilder private var catalogNotice: some View {
        if let problem = connectionProblem {
            HStack(spacing: 13) {
                Image(systemName: symbol(for: problem))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.muroAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.muroInk)
                    Text(L("Only the wallpapers you have already downloaded are showing."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.muroSecondary)
                }
                Spacer(minLength: 12)
                retryButton
            }
            .padding(.leading, 18)
            .padding(.trailing, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.glassSheen(0.11, 0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.muroRim.opacity(0.13), lineWidth: 1)
            )
        }
    }

    private var retryButton: some View {
        Button {
            store.retryCatalog()
        } label: {
            HStack(spacing: 7) {
                if store.catalogRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.muroAccent)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(store.catalogRefreshing ? L("Checking…") : L("Try Again"))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Color.muroAccent)
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background(Capsule().fill(Color.muroAccent.opacity(0.13)))
        }
        .buttonStyle(.plain)
        .disabled(store.catalogRefreshing)
    }

    private func emptyIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(Color.muroAccent)
            .frame(width: 54, height: 54)
            .background(Circle().fill(.glassSheen(0.14, 0.05)))
            .overlay(Circle().strokeBorder(Color.muroRim.opacity(0.16), lineWidth: 1))
    }

    private func symbol(for problem: CatalogError) -> String {
        switch problem {
        case .unreachable: return "wifi.slash"
        case .server: return "exclamationmark.icloud"
        case .unreadable: return "exclamationmark.shield"
        }
    }
}

/// A filter button's surface: Apple's Liquid Glass button. The value in the
/// accent says a filter is set.
private struct FilterSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.appleGlass(Capsule(), interactive: true)
    }
}

/// A filter that opens a glass menu. Bigger than the pair Explore used to
/// carry (the owner asked for both the bubbles and the segments above them to
/// grow), and split into a grey name and a white value so the current setting
/// is the part you read.
struct FilterDropdown: View {
    var title: String
    var value: String
    /// Whether the value is not the default, which colours it. A filter's
    /// default is All; Sort's is Newest.
    var isSet: Bool?
    var width: CGFloat = 190
    var options: () -> [MenuOption]

    @State private var hovering = false

    private var set: Bool { isSet ?? (value != "All") }

    var body: some View {
        // Both of these sit at the right edge of the page, so the menu hangs
        // from their right edge. Anchored on the left it opened wider than the
        // pill and crossed the tray's edge.
        GlassDropdown(width: width, align: .trailing, options: options) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
                Text(value == "All" ? L("All", ctx: "filter") : value)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(set ? Color.muroAccent : Color.muroInk)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.muroInk.opacity(0.55))
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 18)
            .frame(height: 42)
            .modifier(FilterSurface())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.16), value: hovering)
        }
    }
}
