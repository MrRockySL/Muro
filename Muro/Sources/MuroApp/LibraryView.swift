import SwiftUI
import UniformTypeIdentifiers
import MuroKit

struct LibraryView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var sync = SyncController.shared

    /// `all` is named for the tab it has always been rather than what it holds,
    /// and what it holds is the downloads. It reads "Downloaded" since likes
    /// stopped needing one: Liked now lists the catalog too, so the tab beside
    /// it was the narrower of the two while calling itself All.
    enum LibTab: String, CaseIterable {
        case all = "Downloaded", liked = "Liked"
        /// Playlists and automations share one tab, under the one Now Playing
        /// bar that plays them. A switch inside it picks which of the two the
        /// grid shows.
        case schedules = "Playlists & Automations"
    }

    /// Which of the two the Playlists & Automations tab is showing.
    enum ScheduleKind: String {
        case playlists, automations
    }

    @State private var tab: LibTab = .all
    /// Which way the last tab change went, so All to Liked leaves leftwards
    /// and Liked back to All leaves the other way. The three main tabs do not
    /// do this: they crossfade, because moving a whole window moves its
    /// background with it. These are panels inside one, clipped by the tray.
    @State private var tabShift: CGFloat = 1
    @State private var dropTargeted = false
    /// A few words after screen savers are added, in the import bar itself.
    @State private var addedNote: String?
    @State private var hoveringDrop = false
    @State private var pressingDrop = false
    @State private var editorTarget: PlaylistEditorTarget?
    @State private var automationTarget: AutomationEditorTarget?
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @AppStorage("libraryScheduleKind") private var scheduleKind: ScheduleKind = .playlists
    /// Which kind of wallpaper Downloaded and Liked show, and in what order
    /// (owner, 2026-12-16): live wallpapers, colours, statics, interactive
    /// wallpapers, imports, Apple's and screen savers had become one mixed
    /// grid. Two dropdowns on a line under the tabs, like Explore's.
    @State private var kind: LibKind = .all
    @State private var sort: LibSort = .newest
    /// Which way the last Type change went, read off the order of the menu,
    /// like Explore's categories. A Sort change reuses it.
    @State private var filterShift: CGFloat = 1

    enum LibKind: String, CaseIterable {
        case all, live, colors, dayNight, statics, interactive, imported, apple, screenSavers
    }

    enum LibSort: String {
        case newest, name, size
    }

    /// What a tab lists, in three parts: Muro's, the screen savers the person
    /// added, and Apple's.
    private struct Lists {
        var muro: [WallpaperItem]
        var savers: [WallpaperItem]
        var apple: [WallpaperItem]
        var all: [WallpaperItem] { muro + savers + apple }
        var count: Int { muro.count + savers.count + apple.count }
    }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 24),
        GridItem(.flexible(), spacing: 24),
        GridItem(.flexible(), spacing: 24)
    ]

    /// Playlists and automations are wide cards, two to a row.
    private let cardColumns = [
        GridItem(.flexible(), spacing: 24),
        GridItem(.flexible(), spacing: 24)
    ]

    /// The search is read once for a whole list, not for each wallpaper.
    private var matchesSearch: (WallpaperItem) -> Bool {
        let search = SearchWords(store.searchText)
        return { $0.matches(search) }
    }

    /// A day and night pair is one card, its day one (owner, 2026-12-16).
    private var searched: [WallpaperItem] {
        store.dayNightCollapsed(store.localItems).filter(matchesSearch)
    }

    /// What was downloaded in the Apple section. Listed like the rest, under
    /// a label of its own below Muro's wallpapers, so it is always clear
    /// which ones are Apple's (owner, 2026-09-30).
    private var appleSearched: [WallpaperItem] {
        store.appleLibraryItems.filter(matchesSearch)
    }

    /// Liked is the one tab that is not about what is on this Mac. A heart can
    /// be put on any wallpaper in the catalog, so it lists downloads and
    /// catalog entries together, or a wallpaper liked in Explore would
    /// disappear the moment it was liked.
    ///
    /// Select mode is the exception. The only thing it does is delete, and
    /// there is nothing to delete on a wallpaper that was never downloaded, so
    /// while it is on the tab shows what it can act on.
    private var likedGridItems: [WallpaperItem] {
        selecting ? searched.filter(\.liked) : store.dayNightCollapsed(store.likedItems).filter(matchesSearch)
    }

    private var likedAppleGridItems: [WallpaperItem] {
        selecting ? appleSearched.filter(\.liked) : store.likedAppleItems.filter(matchesSearch)
    }

    /// The screen savers the person imported. They show here with their own
    /// imports and nowhere else, not in Explore or the Apple section (owner,
    /// 2026-09-30).
    private var saverItems: [WallpaperItem] {
        store.importedScreenSavers.map(store.appleWallpaperItem)
    }

    private var saversSearched: [WallpaperItem] {
        saverItems.filter(matchesSearch)
    }

    /// The top of a tab's content, for scrolling back to it.
    private static let scrollTop = "library-scroll-top"

    var body: some View {
        ZStack {
            MuroPageBackground()
            GlassTray {
                VStack(alignment: .leading, spacing: 0) {
                    tabsRow
                        .padding(.horizontal, 40)
                        .padding(.top, 34)
                    // Each tab is its own scroll view, so SwiftUI replaces it
                    // instead of swapping the contents of one, and every tab
                    // starts at its top (owner, 2026-09-30). Overlaid in a
                    // ZStack, so the two pass through each other in place.
                    ZStack {
                        Group {
                            if tab == .schedules {
                                schedulesPage
                            } else {
                                wallpapersPage
                            }
                        }
                        .id(tab)
                        .transition(.muroPage(shift: tabShift))
                    }
                    .animation(.muroPage, value: tab)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 20)
            .padding(.top, 88)
            .padding(.bottom, 20)
        }
        .overlay(alignment: .bottom) {
            if selecting && !selectedItems.isEmpty { batchBar.padding(.bottom, 40) }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: selectedItems.isEmpty)
        .animation(.easeOut(duration: 0.18), value: selecting)
        // Esc is the way out of every other mode in the app, so it is the way
        // out of this one.
        .onExitCommand { endSelecting() }
        // A screen saver may have been added in System Settings since.
        .onAppear { store.refreshImportedScreenSavers() }
        .onChange(of: tab) { _, new in
            if new != .all && new != .liked { endSelecting() }
        }
        // A kind this tab no longer has (the last import deleted, or none in
        // Liked) would leave the page filtered to nothing, with nothing in
        // Type to say why. Explore and the Apple section guard the same way.
        .onChange(of: availableKinds) { _, list in
            if kind != .all, !list.contains(kind) { kind = .all }
        }
        // Select works on what the grid shows. A Type that hides some
        // selected ones lets go of them, so the bar never counts one that
        // Delete would leave alone.
        .onChange(of: kind) { _, _ in
            guard selecting else { return }
            selected.formIntersection(Set(visibleItems.map(\.id)))
        }
        // After a batch delete the ids are gone but the set is not, which
        // would leave the bar counting wallpapers that no longer exist.
        .onChange(of: store.localItems.count + store.appleDownloadedIDs.count
                  + store.importedScreenSavers.count) { _, _ in
            guard selecting else { return }
            let alive = Set(store.localItems.map(\.id)).union(store.appleDownloadedIDs)
                .union(store.importedScreenSavers.map(\.id))
            selected.formIntersection(alive)
        }
        .sheet(item: $editorTarget) { target in
            PlaylistEditorView(target: target)
                .environmentObject(store)
        }
        .sheet(item: $automationTarget) { target in
            AutomationEditorView(target: target)
                .environmentObject(store)
        }
    }

    // MARK: - Tabs

    /// The four tabs are one glass capsule, centred in the tray. They used to
    /// be four separate pills jammed into the left corner, which made the
    /// library look like a toolbar rather than a place.
    private var tabsRow: some View {
        ZStack {
            PillSegments(
                options: [
                    PillOption(
                        LibTab.all.rawValue, L("Downloaded"),
                        count: store.dayNightCollapsed(store.localItems).count
                            + store.appleLibraryItems.count + saverItems.count
                    ),
                    PillOption(
                        LibTab.liked.rawValue, L("Liked"),
                        count: store.dayNightCollapsed(store.likedItems).count + store.likedAppleItems.count
                            + saverItems.filter(\.liked).count
                    ),
                    PillOption(
                        LibTab.schedules.rawValue, L("Playlists & Automations"),
                        count: store.playlists.count + store.automations.count
                    )
                ],
                selection: Binding(
                    get: { tab.rawValue },
                    set: { raw in
                        guard let new = LibTab(rawValue: raw), new != tab else { return }
                        // Direction first, and outside the animation: the
                        // transition is built as the view re-renders, so it
                        // has to already know which way this one is going.
                        let order = LibTab.allCases
                        if let from = order.firstIndex(of: tab),
                           let to = order.firstIndex(of: new) {
                            tabShift = to >= from ? 1 : -1
                        }
                        tab = new
                    }
                ),
                height: 38,
                labelSize: 13
            )
            // Downloaded and Liked keep their search and Select on the line
            // under the tabs, with Sort and Type, like Explore.
            HStack(spacing: 8) {
                if store.searchActive && tab == .schedules { SearchField() }
                Spacer(minLength: 12)
            }
        }
        .frame(height: 48)
    }

    // MARK: - Downloaded and Liked

    /// The filter line, then the grid under it. The line stays put while the
    /// grid scrolls, like Explore's.
    private var wallpapersPage: some View {
        let lists = shown
        return VStack(alignment: .leading, spacing: 0) {
            filterRow(lists)
                .padding(.horizontal, 40)
                .padding(.top, 14)
            // A new scroll view for each Type and Sort, so every one starts
            // at its top, as in Explore.
            ZStack {
                GlassScrollView(fadeTop: 22, fadeBottom: 46) {
                    VStack(alignment: .leading, spacing: 22) {
                        wallpapersContent(lists)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 22)
                    .padding(.bottom, 40)
                }
                .id(filterKey)
                .transition(.muroPage(shift: filterShift))
            }
            .animation(.muroPage, value: filterKey)
        }
    }

    @ViewBuilder private func wallpapersContent(_ lists: Lists) -> some View {
        // The way in stays above what is imported through it.
        if tab == .all, !selecting, kind == .all || kind == .imported || kind == .screenSavers {
            dropZone
        }
        if kind == .all {
            grid(items: lists.muro)
            saverGroup(lists.savers)
            appleGroup(lists.apple)
            if tab == .all, !selecting { otherMacsGroup }
        } else {
            // One kind is one grid, without the labels All puts over the
            // screen savers and Apple's.
            grid(items: lists.all)
        }
        // All stays as it was. A Type is only offered when there is one, so
        // finding none means the search found none.
        if kind != .all, lists.count == 0 {
            noMatches
        }
    }

    /// Under the tabs on Downloaded and Liked, the line Explore has: how many
    /// on the left (or the search), Sort and Type on the right, then Select.
    private func filterRow(_ lists: Lists) -> some View {
        HStack(spacing: 10) {
            if store.searchActive {
                SearchField()
            } else {
                Text(countLine(lists))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            FilterDropdown(
                title: L("Sort"),
                value: label(sort),
                isSet: sort != .newest,
                width: 200,
                options: { sortOptions }
            )
            FilterDropdown(
                title: L("Type", ctx: "filter"),
                value: label(kind),
                isSet: kind != .all,
                // Room for the longest kind in every language without a
                // second line ("Imagens de fundo animadas").
                width: 220,
                options: { kindOptions }
            )
            if selecting { selectAllButton }
            selectPill
        }
        .frame(height: 44)
    }

    private func countLine(_ lists: Lists) -> String {
        let count = lists.count
        switch kind {
        case .all: return tab == .liked ? LN("%@ liked", count) : LN("%@ downloaded", count)
        case .live: return LN("%@ live wallpapers", count)
        case .colors: return LN("%@ live wallpapers with colors", count)
        case .dayNight: return LN("%@ day and night live wallpapers", count)
        case .statics: return LN("%@ static wallpapers", count)
        case .interactive: return LN("%@ interactive wallpapers", count)
        case .imported: return LN("%@ imported", count)
        case .apple: return LN("%@ from Apple", count)
        case .screenSavers: return LN("%@ screen savers", count)
        }
    }

    /// The words on the cards' tags, so the menu reads like the grid.
    private func label(_ kind: LibKind) -> String {
        switch kind {
        case .all: return L("All", ctx: "filter")
        case .live: return L("Live Wallpapers", ctx: "filter")
        case .colors: return categoryTitle(HostedColors.section)
        case .dayNight: return categoryTitle(HostedDayNight.section)
        case .statics: return categoryTitle(HostedStatics.category)
        case .interactive: return categoryTitle(InteractiveWallpapers.category)
        case .imported: return L("Imported", ctx: "filter")
        case .apple: return L("From Apple", ctx: "filter")
        case .screenSavers: return L("Screen Savers")
        }
    }

    private func label(_ sort: LibSort) -> String {
        switch sort {
        case .newest: return L("Newest")
        case .name: return L("Name", ctx: "sort")
        case .size: return L("Size", ctx: "sort")
        }
    }

    private var sortOptions: [MenuOption] {
        [LibSort.newest, .name, .size].map { option in
            MenuOption(title: label(option), checked: sort == option) { sort = option }
        }
    }

    /// All, then only the kinds this tab has, in words like Explore's Sort,
    /// Resolution and FPS menus (owner, 2026-12-16: a list with counts beside
    /// the tick "looks super cheap"). Muro's kinds, then the person's own and
    /// Apple's, a thin line between the groups. How many shows on the left
    /// of the line once a kind is picked.
    private var kindOptions: [MenuOption] {
        let kinds = availableKinds
        let groups: [[LibKind]] = [
            [.all],
            kinds.filter { [.live, .colors, .dayNight, .statics, .interactive].contains($0) },
            kinds.filter { [.imported, .apple, .screenSavers].contains($0) },
        ].filter { !$0.isEmpty }
        let order = groups.flatMap { $0 }
        var out: [MenuOption] = []
        for (index, group) in groups.enumerated() {
            if index > 0 { out.append(MenuOption.divider) }
            for option in group {
                out.append(MenuOption(title: label(option), checked: kind == option) {
                    guard option != kind else { return }
                    if let from = order.firstIndex(of: kind), let to = order.firstIndex(of: option) {
                        filterShift = to >= from ? 1 : -1
                    }
                    kind = option
                })
            }
        }
        return out
    }

    private var filterKey: String { "\(kind.rawValue)|\(sort.rawValue)" }

    private func isKind(_ item: WallpaperItem, _ kind: LibKind) -> Bool {
        switch kind {
        case .all: return true
        // Muro's own videos, colours included. Apple's have their own.
        case .live: return !item.isStatic && !item.isInteractive && !item.isPersonalImport
        case .colors: return item.isColorVariant || store.colorFamily(of: item.id) != nil
        // Both of each pair, though the Library shows one card for the two.
        case .dayNight: return item.isDayNight
        // Muro's, like Interactive: a picture of the person's own carries the
        // Imported tag and is found under Imported.
        case .statics: return item.isStatic && !item.isPersonalImport
        // Muro's. The person's own carry the Imported tag and are found
        // under Imported, so Type finds each card where its tag says.
        case .interactive: return item.isInteractive && !item.isPersonalImport
        case .imported: return item.isPersonalImport
        case .apple, .screenSavers: return false
        }
    }

    /// The tab's three lists, searched, before Type and Sort.
    private var tabLists: Lists {
        tab == .liked
            ? Lists(muro: likedGridItems, savers: saversSearched.filter(\.liked), apple: likedAppleGridItems)
            : Lists(muro: searched, savers: saversSearched, apple: appleSearched)
    }

    /// What the grid shows, after Type and Sort.
    private var shown: Lists {
        let lists = tabLists
        return Lists(
            muro: sorted(lists.muro.filter { isKind($0, kind) }),
            savers: kind == .all || kind == .screenSavers ? sorted(lists.savers) : [],
            apple: kind == .all || kind == .apple ? sorted(lists.apple) : []
        )
    }

    /// The kinds this tab has, whatever the search says, so Type offers only
    /// what is there, like Explore's Resolution and FPS.
    private var availableKinds: [LibKind] {
        let base = tab == .liked
            ? Lists(
                muro: selecting ? store.localItems.filter(\.liked) : store.likedItems,
                savers: saverItems.filter(\.liked),
                apple: selecting ? store.appleLibraryItems.filter(\.liked) : store.likedAppleItems
            )
            : Lists(muro: store.localItems, savers: saverItems, apple: store.appleLibraryItems)
        var out = [LibKind.live, .colors, .dayNight, .statics, .interactive, .imported].filter { kind in
            base.muro.contains { isKind($0, kind) }
        }
        if !base.apple.isEmpty { out.append(.apple) }
        if !base.savers.isEmpty { out.append(.screenSavers) }
        return out
    }

    /// Newest is when each one came to this Mac, the latest first; Name is
    /// A to Z; Size is the biggest first, for making room. Ties keep the
    /// order the list already had.
    private func sorted(_ items: [WallpaperItem]) -> [WallpaperItem] {
        switch sort {
        case .newest:
            let dates = items.map(addedDate)
            return items.indices.sorted { a, b in
                dates[a] != dates[b] ? dates[a] > dates[b] : a < b
            }.map { items[$0] }
        case .name:
            return items.indices.sorted { a, b in
                switch items[a].title.localizedStandardCompare(items[b].title) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return a < b
                }
            }.map { items[$0] }
        case .size:
            return items.indices.sorted { a, b in
                items[a].sizeBytes != items[b].sizeBytes ? items[a].sizeBytes > items[b].sizeBytes : a < b
            }.map { items[$0] }
        }
    }

    /// When a wallpaper came to this Mac. A download or an import keeps that
    /// day in the library. A static is made from its files each time, with
    /// the day it was published, so its picture says when it came. Muro's
    /// own interactive wallpapers keep the day they came out. Apple's, and
    /// liked ones not downloaded, keep the order they were in, after the rest.
    private func addedDate(_ item: WallpaperItem) -> Date {
        guard let local = item.local else { return .distantPast }
        // A picture of the person's own keeps the day it was added, not the
        // day the photo was taken.
        if item.isStatic, !item.isOwnPicture {
            let file = resolveLibraryFile(local.file, root: store.root)
            if let made = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate {
                return made
            }
        }
        return local.dateAdded
    }

    /// A search, or a Type, that finds nothing.
    private var noMatches: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.muroAccent)
                .frame(width: 54, height: 54)
                .background(Circle().fill(.glassSheen(0.14, 0.05)))
                .overlay(Circle().strokeBorder(Color.muroRim.opacity(0.16), lineWidth: 1))
            Text(L("Nothing matches that"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.muroInk)
            if !store.searchText.isEmpty {
                Text(L("No wallpaper called %@. Try another word.", store.searchText))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.muroSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }

    // MARK: - Playlists & Automations page

    private var schedulesPage: some View {
        ScrollViewReader { proxy in
            GlassScrollView(fadeTop: 22, fadeBottom: 46) {
                VStack(alignment: .leading, spacing: 22) {
                    schedulesTab
                }
                .padding(.horizontal, 40)
                .padding(.top, 22)
                .padding(.bottom, 40)
                .id(Self.scrollTop)
            }
            // The small Playlists / Automations switch is a tab too, and
            // starts at the top the same way.
            .onChange(of: scheduleKind) { _, _ in
                proxy.scrollTo(Self.scrollTop, anchor: .top)
            }
        }
    }

    // MARK: - Select mode

    /// What Select All picks: what the grid shows, after Type.
    private var visibleItems: [WallpaperItem] { shown.all }

    /// What the bar counts and Delete takes: the selected ones the grid shows.
    /// One hidden by the search or the other tab is in neither, and is still
    /// selected when it shows again.
    private var selectedItems: [WallpaperItem] {
        guard !selected.isEmpty else { return [] }
        return visibleItems.filter { selected.contains($0.id) }
    }

    private func endSelecting() {
        selecting = false
        selected = []
    }

    private var selectPill: some View {
        Button {
            if selecting { endSelecting() } else { selecting = true }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: selecting ? "xmark" : "checkmark.circle")
                    .font(.system(size: 11, weight: .semibold))
                Text(selecting ? L("Done") : L("Select"))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(selecting ? Color.muroOnPrimary : Color.muroInk.opacity(0.88))
            .padding(.horizontal, 16)
            // As tall as Sort and Type beside it.
            .frame(height: 42)
            .modifier(SelectSurface(selecting: selecting))
        }
        .buttonStyle(.plain)
    }

    private var selectAllButton: some View {
        let all = Set(visibleItems.map(\.id))
        let everything = !all.isEmpty && selected.isSuperset(of: all)
        return Button(everything ? L("Select None") : L("Select All")) {
            selected = everything ? [] : all
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Color.muroAccent)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(Color.muroAccent.opacity(0.13)))
    }

    /// Floating bar, deliberately not a row in the layout: it appears over the
    /// grid without pushing anything, the way the pill bar does in the preview.
    private var batchBar: some View {
        HStack(spacing: 14) {
            Text(L("%@ selected", selectedItems.count))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.muroInk)
                .lineLimit(1)
                .fixedSize()
            Rectangle().fill(Color.muroInk.opacity(0.14)).frame(width: 1, height: 18)
            Button(L("Clear")) { selected = [] }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
                .lineLimit(1)
                .fixedSize()
            Button {
                store.requestDelete(selectedItems)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L("Delete"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(Color.muroDanger)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.muroDanger.opacity(0.15)))
                .overlay(Capsule().strokeBorder(Color.muroDanger.opacity(0.42), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        // The bar sizes itself and nothing else gets a say. It floats over
        // the grid, so there is no reason for it to negotiate a width, and
        // when it did it settled on one too small to spell "Delete".
        .fixedSize()
        .liquidGlass(cornerRadius: 99, tint: 0.3, stroke: 0.16)
        .transition(.muroMoving(.move(edge: .bottom).combined(with: .opacity)))
    }

    // MARK: - Import drop zone

    /// The dashed rectangle is gone. A glass bubble with accent light behind
    /// the "+" says "put something here" without drawing a border that looks
    /// like a placeholder someone forgot to style.
    ///
    /// The one way to add anything: videos, pictures, interactive wallpapers,
    /// and `.saver` screen savers like XScreenSaver, which go to the Apple
    /// section (owner, 2026-09-30).
    private var dropZone: some View {
        // Lit when a file is over it OR when the pointer is on it, because
        // the two mean the same thing to the person doing it.
        let lit = dropTargeted || hoveringDrop
        return HStack(spacing: 20) {
            PlusBubble(size: 56, hovering: lit, pressed: pressingDrop)
            VStack(alignment: .leading, spacing: 4) {
                Text(store.importStatus ?? addedNote ?? store.importNote
                     ?? L("Drop videos, pictures, screen savers or interactive wallpapers here, or click to import"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                Text(L("MP4, MOV and M4V videos, JPEG, PNG and HEIC pictures, .saver screen savers, and interactive wallpapers (HTML)"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.muroSecondary)
            }
            Spacer(minLength: 12)
            if store.importStatus != nil {
                ProgressView().controlSize(.small).tint(Color.muroInk)
            } else if addedNote != nil || store.importNote != nil {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.muroGreen)
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 100)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.glassSheen(lit ? 0.12 : 0.075, lit ? 0.05 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    dropTargeted ? Color.muroAccent.opacity(0.65)
                        : Color.muroRim.opacity(lit ? 0.2 : 0.12),
                    lineWidth: dropTargeted ? 1.5 : 1
                )
        )
        .shadow(color: dropTargeted ? Color.muroAccent.opacity(0.22) : .clear, radius: 16, y: 4)
        .scaleEffect(pressingDrop ? 0.994 : 1)
        .animation(.easeOut(duration: 0.18), value: lit)
        .animation(.spring(response: 0.2, dampingFraction: 0.75), value: pressingDrop)
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .onHover { hoveringDrop = $0 }
        // A plain tap gesture gives no press state at all, and the file panel
        // takes a beat to appear, so the click read as a dead click.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressingDrop = true }
                .onEnded { value in
                    pressingDrop = false
                    let travel = abs(value.translation.width) + abs(value.translation.height)
                    if travel < 6 { pickFiles() }
                }
        )
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        // A `.saver` is a bundle macOS 27 types as
        // `com.apple.systempreference.screen-saver`; `.bundle` still lets one
        // be picked on a Mac where that type is missing.
        let saver = UTType("com.apple.systempreference.screen-saver") ?? .bundle
        // An interactive wallpaper is a page, or the folder it lives in. A
        // picture becomes a static wallpaper of the person's own.
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, saver, .html] + OwnStaticTypes.all
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            take(panel.urls)
        }
    }

    /// Screen savers go where macOS keeps them; everything else is imported
    /// as before.
    private func take(_ urls: [URL]) {
        let savers = urls.filter { $0.pathExtension.lowercased() == "saver" }
        let rest = urls.filter { $0.pathExtension.lowercased() != "saver" }
        if !savers.isEmpty { note(store.addScreenSavers(savers)) }
        if !rest.isEmpty { store.importFiles(rest) }
    }

    private func note(_ result: (added: [String], already: [String])) {
        let text: String
        if result.added.count == 1 {
            text = L("%@ added.", result.added[0])
        } else if result.added.count > 1 {
            text = L("%@ screen savers added.", result.added.count)
        } else if result.already.count == 1 {
            text = L("%@ is already added.", result.already[0])
        } else if !result.already.isEmpty {
            text = L("Those screen savers are already added.")
        } else {
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { addedNote = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if addedNote == text {
                withAnimation(.easeOut(duration: 0.2)) { addedNote = nil }
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var found = false
        let group = DispatchGroup()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            found = true
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    urls.append(url)
                } else if let url = item as? URL {
                    urls.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            Task { @MainActor in take(urls) }
        }
        return found
    }

    // MARK: - Wallpaper grid

    private func grid(items: [WallpaperItem]) -> some View {
        LazyVGrid(columns: gridColumns, spacing: 24) {
            ForEach(items) { item in
                WallpaperCard(
                    item: item,
                    persistentTitle: true,
                    showsDelete: !selecting,
                    selection: selecting ? $selected : nil,
                    showsColorName: true
                )
            }
        }
    }

    /// The screen savers the person imported, under their own label, since
    /// macOS draws them rather than Muro playing them like the videos above.
    /// Nothing at all when there are none.
    @ViewBuilder private func saverGroup(_ items: [WallpaperItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(L("YOUR SCREEN SAVERS"), trailing: "\(items.count)")
                grid(items: items)
            }
            .padding(.top, 6)
        }
    }

    /// Apple's, under their own label. Nothing at all when there are none,
    /// so the Library looks exactly as it did for anyone who never opened
    /// the Apple section.
    @ViewBuilder private func appleGroup(_ items: [WallpaperItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(L("FROM APPLE"), trailing: "\(items.count)")
                grid(items: items)
            }
            .padding(.top, 6)
        }
    }

    /// Cloud sync: the live wallpapers in the Library that are not on this
    /// Mac, at the end, under their own label. Nothing at all while sync is
    /// off or every one is here.
    @ViewBuilder private var otherMacsGroup: some View {
        let search = SearchWords(store.searchText)
        // A day and night pair is one card here too, its day one: its
        // Download brings both.
        let ids = Set(sync.otherMacsLibrary.map(\.id))
        let entries = sync.otherMacsLibrary.filter { entry in
            if HostedDayNight.parse(entry.id)?.part == .night,
               let partner = HostedDayNight.partner(of: entry.id), ids.contains(partner) {
                return false
            }
            if entry.own == nil, let item = store.item(id: entry.id) { return item.matches(search) }
            return search.matches([entry.own?.title])
        }
        if sync.isOn, !entries.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(L("ON YOUR OTHER MACS"), trailing: "\(entries.count)")
                LazyVGrid(columns: gridColumns, spacing: 24) {
                    ForEach(entries) { entry in OtherMacCard(entry: entry) }
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: - Playlists & Automations

    /// The Now Playing bar is the only place they are played from in Library,
    /// so it sits above both. The switch under it is the tabs row again at a
    /// smaller size: one tab showing both kinds at once read as a mix.
    private var schedulesTab: some View {
        VStack(alignment: .leading, spacing: 26) {
            NowPlayingBar()
            VStack(alignment: .leading, spacing: 18) {
                PillSegments(
                    options: [
                        PillOption(ScheduleKind.playlists.rawValue, L("Playlists"), count: store.playlists.count),
                        PillOption(ScheduleKind.automations.rawValue, L("Automations"), count: store.automations.count)
                    ],
                    selection: Binding(
                        get: { scheduleKind.rawValue },
                        set: { raw in
                            guard let kind = ScheduleKind(rawValue: raw) else { return }
                            withAnimation(.easeOut(duration: 0.18)) { scheduleKind = kind }
                        }
                    ),
                    height: 30,
                    labelSize: 12,
                    horizontalPadding: 14
                )
                .fixedSize()
                Group {
                    switch scheduleKind {
                    case .playlists: playlistsGrid
                    case .automations: automationsGrid
                    }
                }
                .id(scheduleKind)
                .transition(.opacity)
            }
        }
    }

    // MARK: - Playlists

    private var playlistsGrid: some View {
        LazyVGrid(columns: cardColumns, spacing: 24) {
            ForEach(store.playlists) { playlist in
                PlaylistCard(playlist: playlist) {
                    editorTarget = .edit(playlist)
                }
            }
            NewThingCard(
                title: L("New Playlist"),
                subtitle: L("Pick wallpapers and cycle them on a schedule"),
                height: 200
            ) { editorTarget = .new }
        }
    }

    // MARK: - Automations

    private var automationsGrid: some View {
        LazyVGrid(columns: cardColumns, spacing: 24) {
            ForEach(store.automations) { automation in
                AutomationCard(automation: automation) {
                    automationTarget = .edit(automation)
                }
            }
            NewThingCard(
                title: L("New Automation"),
                subtitle: L("Give each wallpaper its own time of day, or its own length"),
                height: 200
            ) { automationTarget = .new }
        }
    }
}

/// The "add one" card in the playlist and automation grids. It is the drop
/// zone's bubble at card size, so the three ways of creating something in the
/// Library look like the same gesture.
struct NewThingCard: View {
    var title: String
    var subtitle: String
    var height: CGFloat
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(spacing: 12) {
            PlusBubble(size: 60, hovering: hovering)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.muroInk)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.muroSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.glassSheen(hovering ? 0.08 : 0.05, hovering ? 0.035 : 0.02))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.muroRim.opacity(hovering ? 0.16 : 0.1), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.18), value: hovering)
        .onTapGesture(perform: action)
    }
}

// MARK: - Playlist card

struct PlaylistCard: View {
    @EnvironmentObject var store: AppStore
    let playlist: Playlist
    var onEdit: () -> Void = {}

    @State private var hovering = false
    @State private var confirmingDelete = false
    @State private var confirmingDownload = false

    /// Where it is playing, if anywhere. A card has no play button of its
    /// own: playlists are played from Now Playing and the menu bar.
    private var playingLabel: String? { store.playingLabel(for: .playlist(playlist.id)) }
    private var isActive: Bool { playingLabel != nil }

    private var thumbs: [WallpaperItem] {
        playlist.wallpaperIDs.compactMap { store.item(id: $0) }
    }

    private var intervalText: String {
        switch playlist.intervalMinutes {
        case ..<60: return L("Every %@ min", playlist.intervalMinutes)
        case 60: return L("Every hour")
        default: return L("Every %@ hr", playlist.intervalMinutes / 60)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(playlist.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .lineLimit(1)
                if let playingLabel { PlayingChip(text: playingLabel) }
                Spacer(minLength: 8)
            }
            .frame(minHeight: 30)
            // Three facts, three chips. The old single sentence ran them
            // together and none of them could be read at a glance.
            HStack(spacing: 8) {
                countChip
                MetaChip(systemImage: "clock", text: intervalText)
                MetaChip(systemImage: "shuffle", text: playlist.shuffle ? L("Shuffle on") : L("Shuffle off"))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 11)
            Spacer(minLength: 8)
            ThumbStrip(items: thumbs)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 200)
        .glassPanel(active: isActive, top: hovering ? 0.085 : 0.065)
        .scaleEffect(hovering ? 1.006 : 1)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .onHover { hovering = $0 }
        .onTapGesture { onEdit() }
        // Custom right-click menu in the app's glass style instead of the
        // stock macOS context menu.
        .glassContextMenu(width: 190) { menuOptions }
        .confirmScheduleDelete($confirmingDelete, kind: "playlist", name: playlist.name) {
            store.deletePlaylist(playlist)
        }
        .sheet(isPresented: $confirmingDownload) { downloadQuestion }
    }

    // MARK: Not on this Mac

    /// How many wallpapers it has. When some are not on this Mac, which the
    /// playlist plays without, how many of them, and pressing it asks to
    /// download them. One that cannot be downloaded, a video of the person's
    /// own, opens the editor instead.
    @ViewBuilder private var countChip: some View {
        let missing = store.notHere(in: playlist)
        if missing.isEmpty {
            MetaChip(
                systemImage: "rectangle.stack",
                text: LN("%@ wallpapers", playlist.wallpaperIDs.count)
            )
        } else {
            let coming = missing.compactMap { store.downloads[$0] }
            Button {
                guard coming.isEmpty else { return }
                if missing.contains(where: store.canDownloadAgain) {
                    for id in missing where AppleAerials.isAppleID(id) { store.askAerialSize(id) }
                    confirmingDownload = true
                } else {
                    onEdit()
                }
            } label: {
                MetaChip(
                    systemImage: "arrow.down.circle",
                    text: coming.isEmpty
                        ? L("%@ of %@ not on this Mac", missing.count, playlist.wallpaperIDs.count)
                        : L("Downloading %@", "\(Int((coming.reduce(0, +) / Double(coming.count) * 100).rounded()))%"),
                    tint: .sysWarn
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var downloadQuestion: some View {
        let ids = store.notHere(in: playlist).filter(store.canDownloadAgain)
        // Only a size that is known for every one of them is a size.
        let sizes = ids.map { store.item(id: $0)?.sizeBytes ?? 0 }
        let total = sizes.contains(0) ? 0 : sizes.reduce(0, +)
        return ConfirmView(request: ConfirmRequest(
            title: LN("Download %@ wallpapers?", ids.count),
            message: L("“%@” plays without what is not on this Mac.", playlist.name),
            confirm: total > 0 ? L("Download %@", formatSize(total)) : L("Download"),
            icon: "arrow.down.circle", destructive: false
        ) { store.downloadAgain(ids) })
    }

    private var menuOptions: [MenuOption] {
        [
            MenuOption(title: L("Edit Playlist")) { onEdit() },
            MenuOption(title: playlist.shuffle ? L("Shuffle Off") : L("Shuffle On")) {
                var updated = playlist
                updated.shuffle.toggle()
                store.updatePlaylist(updated)
            },
            .divider,
            MenuOption(title: L("Delete Playlist"), destructive: true) {
                confirmingDelete = true
            }
        ]
    }
}

/// The row of covers along the bottom of a card.
struct ThumbStrip: View {
    let items: [WallpaperItem]
    var height: CGFloat = 81

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { _, item in
                cover(item, overflow: nil)
            }
            if items.count > 3 {
                cover(items[3], overflow: items.count - 3)
            }
            if items.count < 4 {
                ForEach(items.count..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.muroInk.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.muroRim.opacity(0.06), lineWidth: 1)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                }
            }
        }
    }

    private func cover(_ item: WallpaperItem, overflow: Int?) -> some View {
        Color.black
            .overlay(ThumbImage(item: item, maxPixels: 360))
            .overlay {
                if let overflow {
                    ZStack {
                        Color.black.opacity(0.55)
                        Text("+\(overflow)")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.muroRim.opacity(0.09), lineWidth: 1)
            )
    }
}

// MARK: - Automation card

/// The same card as `PlaylistCard`, because an automation is the same idea
/// with a richer schedule. What it adds is the schedule made visible: a clock
/// automation draws the day, a timer automation stamps each step's length on
/// its own cover.
struct AutomationCard: View {
    @EnvironmentObject var store: AppStore
    let automation: Automation
    var onEdit: () -> Void = {}

    @State private var hovering = false
    @State private var confirmingDelete = false

    /// Where it is playing, if anywhere. Played from Now Playing, like a
    /// playlist.
    private var playingLabel: String? { store.playingLabel(for: .automation(automation.id)) }
    private var isActive: Bool { playingLabel != nil }

    private var thumbs: [WallpaperItem] {
        automation.steps.compactMap { store.item(id: $0.wallpaperID) }
    }

    private var chips: [MetaChip] {
        let count = automation.steps.count
        let wallpapers = MetaChip(
            systemImage: "rectangle.stack",
            text: LN("%@ wallpapers", count)
        )
        // With every wallpaper deleted out of it, an automation still said
        // "Covers the whole day" over an empty timeline (full check,
        // 2026-10-01). An empty schedule covers nothing and plays nothing.
        guard count > 0 else {
            return [wallpapers, MetaChip(systemImage: "exclamationmark.triangle",
                                         text: L("Nothing to play"), tint: Color.muroWarn)]
        }
        switch automation.mode {
        case .timer:
            return [wallpapers, MetaChip(systemImage: "arrow.triangle.2.circlepath",
                                         text: L("%@ cycle", durationLabel(automation.cycleSeconds)))]
        case .clock:
            let gaps = automation.uncoveredWindows
            return [
                wallpapers,
                gaps.isEmpty
                    ? MetaChip(systemImage: "checkmark.circle", text: L("Covers the whole day"))
                    : MetaChip(systemImage: "exclamationmark.triangle",
                               text: LN("%@ gaps", gaps.count),
                               tint: Color.muroWarn)
            ]
        }
    }

    /// While a clock automation runs, what it is showing now is more useful
    /// than what it will show later.
    private var nowLine: String? {
        guard isActive, automation.mode == .clock,
              let step = automation.clockStep(at: AutomationScheduler.minuteOfDay()),
              let item = store.item(id: step.wallpaperID)
        else { return nil }
        return L("Now: %@ until %@", item.title, clockLabel(step.end))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(automation.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .lineLimit(1)
                MetaChip(
                    systemImage: automation.mode == .clock ? "clock" : "timer",
                    text: automation.mode == .clock ? L("CLOCK") : L("TIMER"),
                    tint: Color.muroAccent
                )
                if let playingLabel { PlayingChip(text: playingLabel) }
                Spacer(minLength: 8)
            }
            .frame(minHeight: 30)
            HStack(spacing: 8) { ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in chip } }
                .padding(.top, 11)
            Spacer(minLength: 8)
            schedule
            if let nowLine {
                Text(nowLine)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.muroAccent.opacity(0.95))
                    .lineLimit(1)
                    .padding(.top, 8)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The same height as a playlist card. The two share one tab now, and
        // cards of two heights in one grid read as two kinds of thing.
        .frame(height: 200)
        .glassPanel(active: isActive, top: hovering ? 0.085 : 0.065)
        .scaleEffect(hovering ? 1.006 : 1)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .onHover { hovering = $0 }
        .onTapGesture { onEdit() }
        .glassContextMenu(width: 200) { menuOptions }
        .confirmScheduleDelete($confirmingDelete, kind: "automation", name: automation.name) {
            store.deleteAutomation(automation)
        }
    }

    @ViewBuilder private var schedule: some View {
        switch automation.mode {
        case .clock:
            DayTimelineStrip(automation: automation, height: 40)
        case .timer:
            HStack(spacing: 10) {
                ForEach(Array(automation.steps.prefix(4).enumerated()), id: \.offset) { index, step in
                    timerStep(step, index: index)
                }
                if automation.steps.isEmpty {
                    Text(L("No wallpapers in this automation yet"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.muroSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 81)
                }
            }
        }
    }

    private func timerStep(_ step: Automation.Step, index: Int) -> some View {
        Color.black
            .overlay {
                if let item = store.item(id: step.wallpaperID) {
                    ThumbImage(item: item, maxPixels: 360)
                }
            }
            .overlay(alignment: .topLeading) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(Color.black.opacity(0.55)))
                    .padding(8)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(durationLabel(step.duration))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 8)
                    .frame(height: 19)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    .padding(8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 81)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.muroRim.opacity(0.09), lineWidth: 1)
            )
    }

    private var menuOptions: [MenuOption] {
        [
            MenuOption(title: L("Edit Automation")) { onEdit() },
            .divider,
            MenuOption(title: L("Delete Automation"), destructive: true) {
                confirmingDelete = true
            }
        ]
    }
}

// MARK: - Playlist editor

enum PlaylistEditorTarget: Identifiable {
    case new
    case edit(Playlist)

    var id: String {
        if case .edit(let playlist) = self { return playlist.id }
        return "new"
    }
}

/// Create/edit sheet: name, which wallpapers, how often, shuffle. The schedule
/// used to live as one dropdown in the footer; it is a section of its own now,
/// because how often a playlist changes is the whole point of having one.
struct PlaylistEditorView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let target: PlaylistEditorTarget

    @State private var name = ""
    @State private var selected: Set<String> = []
    @State private var intervalMinutes = 30
    @State private var shuffle = false
    @State private var loaded = false
    @State private var showCustomInterval = false
    /// Whether the bar is sitting on "Custom". Kept separately from the value
    /// because pressing Custom has to move the white pill straight away, and
    /// at that moment the interval is still whatever preset it was.
    @State private var customSelected = false
    @State private var segmentFrames: [String: CGRect] = [:]
    @State private var confirmingDelete = false

    /// The intervals with their own segment. Anything else is "Custom".
    private static let presets = [15, 30, 60, 180]

    /// Short enough to stay on one line. "Every 15 min" wrapped and made that
    /// one segment taller than the bar around it.
    private static func shortLabel(_ minutes: Int) -> String {
        minutes < 60 ? L("%@ min", minutes) : L("%@ hr", minutes / 60)
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool { !trimmedName.isEmpty && !selected.isEmpty && nameProblem == nil }

    /// Two playlists called "New Playlist" are impossible to tell apart in the
    /// menu bar, in the apply panel and in the Library itself, so the name has
    /// to be its own. Compared without case or surrounding spaces, because
    /// "new playlist " reads as the same name to a person.
    private var nameProblem: String? {
        let name = trimmedName
        guard !name.isEmpty else { return nil }
        let existing = store.playlists.map { (id: $0.id, name: $0.name) }
        return nameIsTaken(name, in: existing, excluding: editingID)
            ? L("Name already in use") : nil
    }

    private var editingID: String? {
        if case .edit(let playlist) = target { return playlist.id }
        return nil
    }

    private var intervalIsCustom: Bool {
        customSelected || !Self.presets.contains(intervalMinutes)
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: isNew ? L("New Playlist") : L("Edit Playlist")) { dismiss() }
                .padding(.horizontal, 26)
                .padding(.top, 26)
            GlassTextField(
                label: L("NAME"), placeholder: L("Playlist name"),
                text: $name, problem: nameProblem
            )
            .padding(.horizontal, 26)
            .padding(.top, 20)

            SectionLabel(L("CHANGE WALLPAPER EVERY"))
                .padding(.horizontal, 26)
                .padding(.top, 22)
            HStack(spacing: 14) {
                PillSegments(
                    options: Self.presets.map { PillOption("\($0)", Self.shortLabel($0)) }
                        + [PillOption("custom", L("Custom"))],
                    picker: true,
                    selection: Binding(
                        get: { intervalIsCustom ? "custom" : "\(intervalMinutes)" },
                        set: { raw in
                            if let minutes = Int(raw) {
                                intervalMinutes = minutes
                                customSelected = false
                            } else {
                                // The pill moves the moment Custom is pressed,
                                // not when a value comes back from the card.
                                // Otherwise the bar reads "3 hr" while the
                                // custom picker is open in front of it.
                                customSelected = true
                                showCustomInterval = true
                            }
                        }
                    ),
                    height: 34,
                    labelSize: 12,
                    horizontalPadding: 15,
                    onSegmentFrames: { segmentFrames = $0 }
                )
                // The card hangs off the Custom segment, not off the whole
                // bar. Anchored to the bar it opened under "15 min", a long
                // way from the thing that was pressed.
                .overlay(alignment: .topLeading) {
                    let slot = segmentFrames["custom"] ?? .zero
                    Color.clear
                        .frame(width: max(slot.width, 1), height: max(slot.height, 1))
                        .anchoredCard(isPresented: $showCustomInterval, width: 272, align: .center) {
                            CustomIntervalPicker(minutes: $intervalMinutes) {
                                showCustomInterval = false
                            }
                        }
                        .padding(.leading, slot.minX)
                        .padding(.top, slot.minY)
                        // Measuring only. Without this the clear box sits on
                        // top of the segment it is measuring and swallows the
                        // press that is supposed to open the card.
                        .allowsHitTesting(false)
                }
                Spacer(minLength: 0)
                shuffleToggle
            }
            .padding(.horizontal, 26)
            .padding(.top, 10)

            HStack(spacing: 10) {
                SectionLabel(L("CHOOSE WALLPAPERS"))
                Spacer()
                Text(L("%@ selected", selected.intersection(pickable.map(\.id)).count))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
                selectAllButton
            }
            .padding(.horizontal, 26)
            .padding(.top, 22)

            // A library that runs past the bottom of the grid has to say so,
            // and Apple's scroll bar flashes when the grid appears. See
            // `GlassScrollView`.
            GlassScrollView(fadeTop: 14, fadeBottom: 24) {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(pickable) { item in
                        PickerTile(
                            item: item,
                            selected: selected.contains(item.id),
                            titleSize: 11,
                            notHere: !store.isHere(item.id)
                        ) {
                            if selected.contains(item.id) { selected.remove(item.id) }
                            else { selected.insert(item.id) }
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }

            SheetFooter {
                Text(summaryLine)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
            } actions: {
                if !isNew {
                    DangerPill(title: L("Delete")) { confirmingDelete = true }
                }
                GhostPill(title: L("Cancel")) { dismiss() }
                PrimaryPill(
                    title: isNew ? L("Create Playlist") : L("Save"),
                    enabled: canSave,
                    returnKeyEnabled: !showCustomInterval
                ) { save() }
            }
        }
        .frame(width: 700, height: 600)
        .sheetSurface()
        .menuHost()
        .onAppear(perform: load)
        .confirmScheduleDelete($confirmingDelete, kind: "playlist", name: trimmedName) {
            if case .edit(let playlist) = target { store.deletePlaylist(playlist) }
            dismiss()
        }
    }

    /// What can be picked, and what this playlist already has that is not on
    /// this Mac, so it is not a secret and can be taken out.
    private var pickable: [WallpaperItem] {
        let here = store.scheduleItems
        guard case .edit(let playlist) = target else { return here }
        let ids = Set(here.map(\.id))
        return here + playlist.wallpaperIDs.filter { !ids.contains($0) }.compactMap { store.item(id: $0) }
    }

    private var summaryLine: String {
        let count = selected.intersection(pickable.map(\.id)).count
        let shuffled = shuffle ? L("Shuffle on") : L("Shuffle off")
        return "\(LN("%@ wallpapers", count))  ·  \(intervalLabel(intervalMinutes).lowercased())  ·  \(shuffled.lowercased())"
    }

    private var shuffleToggle: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { shuffle.toggle() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(shuffle ? Color.muroAccent : Color.muroInk.opacity(0.6))
                Text(L("Shuffle"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk.opacity(shuffle ? 0.95 : 0.75))
                MiniSwitch(on: shuffle)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Capsule().fill(shuffle ? Color.muroAccent.opacity(0.14) : Color.muroInk.opacity(0.06)))
            .overlay(
                Capsule().strokeBorder(
                    shuffle ? Color.muroAccent.opacity(0.34) : Color.muroRim.opacity(0.12),
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
    }

    private var selectAllButton: some View {
        let all = Set(pickable.map(\.id))
        let allSelected = !all.isEmpty && selected.isSuperset(of: all)
        return Button(allSelected ? L("Select None") : L("Select All")) {
            if allSelected { selected.subtract(all) } else { selected.formUnion(all) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Color.muroAccent)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Capsule().fill(Color.muroAccent.opacity(0.13)))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch target {
        case .new:
            // "New Playlist 2", not a second "New Playlist". The warning below
            // is there for names typed by hand; a default that walks straight
            // into it would be the app's own fault.
            name = uniqueName(base: L("New Playlist"), taken: store.playlists.map(\.name))
        case .edit(let playlist):
            name = playlist.name
            selected = Set(playlist.wallpaperIDs)
            intervalMinutes = playlist.intervalMinutes
            shuffle = playlist.shuffle
        }
    }

    private func intervalLabel(_ minutes: Int) -> String {
        minutes < 60
            ? L("Every %@ min", minutes)
            : (minutes % 60 == 0 ? L("Every %@ hr", minutes / 60) : L("Every %@ hr %@ min", minutes / 60, minutes % 60))
    }

    private func save() {
        // Keep library order so the cycle order is predictable. What is not
        // on this Mac stays in the playlist, after the rest: saving used to
        // take it out without a word, on every Mac with cloud sync on. The
        // ids with nothing to show a tile for, like a video still on its way
        // from another Mac, stay the same way.
        let shown = pickable.map(\.id)
        var ordered = shown.filter(selected.contains)
        if case .edit(let original) = target {
            ordered += original.wallpaperIDs.filter { !shown.contains($0) && selected.contains($0) }
        }
        switch target {
        case .new:
            store.addPlaylist(Playlist(
                name: trimmedName,
                wallpaperIDs: ordered,
                intervalMinutes: intervalMinutes,
                shuffle: shuffle
            ))
        case .edit(let original):
            var updated = original
            updated.name = trimmedName
            updated.wallpaperIDs = ordered
            updated.intervalMinutes = intervalMinutes
            updated.shuffle = shuffle
            store.updatePlaylist(updated)
        }
        dismiss()
    }
}

/// Any interval the five segments do not cover.
struct CustomIntervalPicker: View {
    @Binding var minutes: Int
    var done: () -> Void

    @State private var amount = 45
    @State private var unit = "1"     // 1 = minutes, 60 = hours

    /// Clamped before the multiply, for the same reason as
    /// `CustomDurationPicker.resolved`: a long number times 60 overflowed.
    private var resolved: Int {
        min(max(min(max(amount, 0), 24 * 60) * (Int(unit) ?? 1), 1), 24 * 60)
    }

    var body: some View {
        CustomValueCard(
            title: L("Custom interval"),
            amount: $amount,
            applyLabel: resolved < 60 ? L("Every %@ min", resolved) : L("Every %@ hr", resolved / 60)
        ) {
            PillSegments(
                options: [PillOption("1", L("min")), PillOption("60", L("hr"))],
                picker: true,
                selection: $unit,
                height: 32,
                labelSize: 12,
                horizontalPadding: 16
            )
        } apply: {
            minutes = resolved
            done()
        }
        .onAppear {
            if minutes % 60 == 0 && minutes >= 60 { amount = minutes / 60; unit = "60" }
            else { amount = minutes; unit = "1" }
        }
    }
}


/// "Are you sure?" before a playlist or an automation is deleted.
///
/// An automation went at one click, from its card's menu or the editor's
/// Delete, while deleting a wallpaper always asks (full check, 2026-10-01).
/// A playlist did the same. Only the schedule goes: its wallpapers stay in the
/// Library, and the message says so.
extension View {
    func confirmScheduleDelete(
        _ isPresented: Binding<Bool>,
        kind: String,
        name: String,
        delete: @escaping () -> Void
    ) -> some View {
        sheet(isPresented: isPresented) {
            ConfirmView(request: ConfirmRequest(
                title: L("Delete “%@”?", name),
                message: kind == "playlist"
                    ? L("This playlist is deleted for good. Its wallpapers stay in your Library.")
                    : L("This automation is deleted for good. Its wallpapers stay in your Library."),
                confirm: L("Delete"), icon: "trash", action: delete
            ))
        }
    }
}

/// The Select button's surface: Apple's Liquid Glass button, and the accent
/// glass of a prominent one while it says Done.
private struct SelectSurface: ViewModifier {
    var selecting: Bool

    func body(content: Content) -> some View {
        content.appleGlass(Capsule(), interactive: true, tint: selecting ? Color.sysAccent : nil)
    }
}
