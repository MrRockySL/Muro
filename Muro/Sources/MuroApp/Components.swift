import SwiftUI
import MuroKit
import AppKit
import UniformTypeIdentifiers

// MARK: - Image loading

/// Bounded, downsampled thumbnail cache.
///
/// Thumbnails are 1280 px JPEGs. Loading them whole, as `NSImage(contentsOfFile:)`
/// does, keeps a 3.7 MB bitmap alive per wallpaper, and the cache had no size
/// limit at all, so scrolling the full catalog could hold hundreds of
/// megabytes in an app that promises to stay under 150.
enum ImageCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// A grid card is roughly 420 points wide, so 900 pixels covers it on a
    /// Retina display and nothing beyond that is ever drawn.
    static let gridPixels = 900
    /// For the two places a thumbnail is shown huge: the Home hero when it has
    /// no video to play, and the full window preview behind a loading p720.
    static let fullPixels = 2400

    private static func key(path: String, maxPixels: Int) -> NSString {
        "\(path)#\(maxPixels)" as NSString
    }

    /// Synchronous hit only. Lets a view paint in the very same frame when the
    /// picture is already in memory, with no blank flash.
    static func cached(path: String, maxPixels: Int) -> NSImage? {
        cache.object(forKey: key(path: path, maxPixels: maxPixels))
    }

    /// Empties the decoded pictures. A view still showing one keeps it; every
    /// other picture is decoded from disk again the next time it is needed.
    static func removeAll() {
        cache.removeAllObjects()
    }

    /// Empties one decoded picture, for a load that finished after nobody
    /// wanted it any more.
    static func forget(path: String, maxPixels: Int) {
        cache.removeObject(forKey: key(path: path, maxPixels: maxPixels))
    }

    /// Decodes at reduced size through ImageIO, so only the pixels that will
    /// actually be drawn are ever allocated. Call this off the main thread.
    static func load(path: String, maxPixels: Int) -> NSImage? {
        if let hit = cached(path: path, maxPixels: maxPixels) { return hit }
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, nil
        ), let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary) else { return nil }

        let image = NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
        cache.setObject(
            image,
            forKey: key(path: path, maxPixels: maxPixels),
            cost: cgImage.bytesPerRow * cgImage.height
        )
        return image
    }
}

/// Local thumbnail from disk, or the catalog thumbnail for a wallpaper that is
/// not downloaded, saved to disk the first time it arrives.
///
/// The decode happens off the main thread. Doing it inside `body`, as this
/// used to, meant every card opened and decoded a JPEG while the grid was
/// being scrolled.
struct ThumbImage: View {
    @EnvironmentObject var store: AppStore
    let item: WallpaperItem
    var maxPixels: Int = ImageCache.gridPixels

    @State private var image: NSImage?
    /// True while the gallery window this card sits in is hidden. Always false
    /// in the menu bar panel and Settings. See `GalleryVisibility`.
    @Environment(\.galleryHidden) private var galleryHidden
    @Environment(\.inGallery) private var inGallery

    var body: some View {
        let path = store.thumbnailPath(for: item)
        // Not downloaded: the catalog thumbnail, read from the copy
        // ThumbnailCache saved, so a card scrolled back into view paints from
        // memory or disk instead of waiting on the network again.
        let remote = path == nil ? item.remote?.thumbnail : nil
        let source = path ?? remote.map { _ in ThumbnailCache.path(id: item.id) }
        let shown = image ?? source.flatMap { ImageCache.cached(path: $0, maxPixels: maxPixels) }
        // A hidden gallery draws nothing, so its cards hold no picture.
        let ready = galleryHidden ? nil : shown
        // The size comes from `Color.clear`, not from the picture.
        //
        // `scaledToFill` reports whatever size is needed to COVER what it was
        // offered, and that can be far larger than the offer. A timeline window
        // is about sixteen to one and a thumbnail is sixteen to nine, so a
        // full-width window 44 points tall asked for a picture 396 points tall.
        // Clipping the drawing hid it, but nothing clipped the layout, so the
        // picture's hit region reached a couple of hundred points above the
        // timeline and quietly swallowed every click in the wallpaper grid
        // overhead. Taking the size from a flexible view and clipping the
        // picture inside it keeps the whole thing the size it was offered.
        Color.clear
            .overlay {
                if let ready, AppleAerials.isAppleID(item.id) {
                    // Apple's own small pictures are enlarged a long way on a
                    // card; the best filter keeps their edges smooth instead
                    // of blocky. Muro's own thumbnails are only ever made
                    // smaller, so they are drawn exactly as before.
                    Image(nsImage: ready).resizable().interpolation(.high).scaledToFill()
                } else if let ready {
                    Image(nsImage: ready).resizable().scaledToFill()
                } else {
                    Color.muroInk.opacity(0.04)
                }
            }
            .clipped()
            // Decoration only. Whatever it sits in owns the click.
            .allowsHitTesting(false)
            .task(id: galleryHidden ? nil : source) {
                // Hidden: let go of the picture. It comes back from memory or
                // disk when the gallery is shown again, never the network.
                guard !galleryHidden else {
                    image = nil
                    return
                }
                // The flag can be behind the window: see `isHiddenNow`.
                if inGallery, GalleryVisibility.shared.isHiddenNow() { return }
                if let remote {
                    await loadRemote(from: remote)
                } else {
                    await load(path: path)
                }
            }
    }

    private func load(path: String?) async {
        guard let path else {
            image = nil
            return
        }
        if let hit = ImageCache.cached(path: path, maxPixels: maxPixels) {
            image = hit
            return
        }
        let pixels = maxPixels
        let loaded = await Task.detached(priority: .userInitiated) {
            ImageCache.load(path: path, maxPixels: pixels)
        }.value
        // A scrolled-away card may have been reused for another wallpaper
        // while this was decoding, and a gallery hidden meanwhile wants none.
        guard !Task.isCancelled, path == store.thumbnailPath(for: item) else { return }
        guard !(inGallery && GalleryVisibility.shared.isHiddenNow()) else {
            ImageCache.forget(path: path, maxPixels: pixels)
            return
        }
        image = loaded
    }

    /// The catalog thumbnail of a wallpaper that is not downloaded: the saved
    /// copy when there is one, otherwise fetched once and saved.
    private func loadRemote(from url: URL) async {
        let id = item.id
        if let hit = ImageCache.cached(path: ThumbnailCache.path(id: id), maxPixels: maxPixels) {
            image = hit
            return
        }
        guard let saved = await ThumbnailCache.fetch(id: id, from: url) else { return }
        let pixels = maxPixels
        let loaded = await Task.detached(priority: .userInitiated) {
            ImageCache.load(path: saved, maxPixels: pixels)
        }.value
        // A saved copy that will not decode is damaged. Dropping it means the
        // card fetches a fresh one next time instead of staying blank.
        guard let loaded else {
            ThumbnailCache.discard(id: id)
            return
        }
        // Downloaded meanwhile: its own thumbnail takes over. Hidden meanwhile:
        // nothing is wanted.
        guard !Task.isCancelled, store.thumbnailPath(for: item) == nil else { return }
        guard !(inGallery && GalleryVisibility.shared.isHiddenNow()) else {
            ImageCache.forget(path: saved, maxPixels: pixels)
            return
        }
        image = loaded
    }
}

// MARK: - Top bar

struct TopBar: View {
    @EnvironmentObject var store: AppStore
    @Namespace private var navNS

    /// Over Home's playing banner on the light look. The bar keeps the dark
    /// looks' white there, because the light look's dark text would sit on a
    /// dark video, and turns dark once the page scrolls under it (owner,
    /// 2026-10-02). On the dark looks the ink is white anyway.
    private var onMedia: Bool {
        Appearance.shared.isLight && store.tab == .home
            && store.heroItem != nil && store.heroUnderTopBar
    }

    private var ink: Color { onMedia ? .white : Color.muroInk }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                logo
                Spacer()
                actions
            }
            navPill
        }
        .padding(.leading, 92)   // clear of the traffic lights
        .padding(.trailing, 40)
        .padding(.top, 22)
        .environment(\.muroOnMedia, onMedia)
        .animation(.easeOut(duration: 0.2), value: onMedia)
    }

    private var logo: some View {
        HStack(spacing: 10) {
            MuroAppIcon()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text("Muro")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(ink)
                CreditLink(text: L("made by %@", Credits.name))
            }
        }
    }

    private var navPill: some View {
        HStack(spacing: 2) {
            ForEach(AppStore.Tab.allCases) { tab in
                let selected = store.tab == tab
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected
                        ? (onMedia ? Color.white : Color.muroOnNavSelected)
                        : ink.opacity(0.85))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background {
                        if selected {
                            // The soft grey of a selected toolbar segment
                            // (Calendar's Day/Week/Month), and a white wash of
                            // the same weight over the video.
                            Capsule().fill(onMedia ? Color.white.opacity(0.22) : Color.muroNavSelected)
                                .matchedGeometryEffect(id: "navTab", in: navNS)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture {
                        store.switchTab(tab)
                        store.previewItem = nil
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        store.switchTab(tab)
                        store.previewItem = nil
                    }
            }
        }
        .padding(5)
        .modifier(NavTrack())
        .animation(.easeOut(duration: 0.22), value: store.tab)
    }

    /// Search, What's New, import and settings.
    ///
    /// All four are the Library's import bubble: same glass, same accent
    /// light, same lift under the pointer and dip on the press. They used to
    /// be flat 8% circles with a grey SF Symbol in them, which is the one
    /// piece of 2.0 chrome the 3.0 pages had left standing.
    private var actions: some View {
        HStack(spacing: 12) {
            GlassBubbleButton(
                systemName: "magnifyingglass",
                glyphScale: 0.42,
                active: store.searchActive,
                help: L("Search wallpapers")
            ) {
                if store.searchActive {
                    store.searchActive = false
                    store.searchText = ""
                } else {
                    // Tab first: changing tab closes any search.
                    if store.tab == .home { store.switchTab(.explore) }
                    store.searchActive = true
                }
            }
            whatsNew
            ImportButton()
            GlassBubbleButton(
                systemName: "gearshape",
                glyphScale: 0.44,
                turns: true,
                help: L("Settings")
            ) {
                openSettingsWindow()
            }
        }
    }
}

extension TopBar {
    /// What's New, and the two ways an update announces itself: a dot on the
    /// button that stays until the sheet is opened, and a bubble under it that
    /// says so in words, once per version.
    ///
    /// The bubble is an overlay with a fixed height reservation rather than a
    /// popover: a popover would steal the click, dim the window behind it, and
    /// bring back the grey system chrome this release spent a day removing.
    fileprivate var whatsNew: some View {
        let update = store.updateAvailable != nil
        return GlassBubbleButton(
            systemName: "sparkles",
            glyphScale: 0.44,
            active: store.whatsNewOpen,
            badged: update,
            help: update ? L("A new version of Muro is available") : L("What's New in Muro")
        ) {
            store.whatsNewOpen = true
            store.markUpdateSeen()
        }
        .overlay(alignment: .top) {
            UpdateCallout(visible: store.updateCalloutVisible) {
                store.whatsNewOpen = true
                store.markUpdateSeen()
            } dismiss: {
                store.markUpdateSeen()
            }
            // Hangs below the bubble, over the page. Zero-height frame so it
            // cannot widen the top bar and push the nav pill off centre.
            .offset(y: 46)
            .frame(width: 0, height: 0, alignment: .top)
        }
    }
}

/// "New update available", in a small glass bubble with a pointer, under the
/// What's New button.
struct UpdateCallout: View {
    var visible: Bool
    var open: () -> Void
    var dismiss: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Triangle()
                .fill(Color.muroAccent.opacity(0.9))
                .frame(width: 14, height: 7)
            HStack(spacing: 9) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(L("New update available"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .fixedSize()
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .opacity(0.75)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(Color.muroOnAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule().fill(Color.muroAccent.opacity(hovering ? 0.98 : 0.9))
            )
            .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.22), lineWidth: 1))
            .shadow(color: Color.muroGlow.opacity(0.45), radius: 14, y: 5)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible ? 1 : 0.86, anchor: .top)
        .offset(y: visible ? 0 : -6)
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: visible)
        .allowsHitTesting(visible)
    }
}

/// On Home: once the page has scrolled up under the top bar, what passes
/// beneath it blurs and fades into the window, the way content does under
/// the toolbar of Apple's own apps. Before, the wallpapers ran straight up
/// behind the logo and the tabs.
struct TopBarBackdrop: View {
    @EnvironmentObject var store: AppStore

    private var shown: Bool {
        store.tab == .home && !store.heroUnderTopBar
    }

    var body: some View {
        ZStack {
            if shown {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    Color.sysWindow.opacity(0.55)
                }
                .mask(LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.6),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
                .frame(height: 104)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: shown)
    }
}

/// The top bar's tab track: the liquid glass Apple's toolbars sit on
/// (Calendar, Activity Monitor), which also turns darker by itself over
/// Home's playing banner.
private struct NavTrack: ViewModifier {
    func body(content: Content) -> some View {
        content.appleGlass(Capsule())
    }
}

/// The callout's pointer.
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The + button: file importer for the user's own videos. The same bubble as
/// the Library's drop zone, so importing looks like one gesture wherever it
/// is offered.
struct ImportButton: View {
    @EnvironmentObject var store: AppStore
    var size: CGFloat = 42

    @State private var showImporter = false
    @State private var hovering = false
    @Environment(\.muroOnMedia) private var onMedia

    var body: some View {
        Button { showImporter = true } label: {
            // White here, accent in the Library. Same bubble, but the top bar
            // is chrome and the Library's is the page's own call to action.
            PlusGlyph(span: size * 0.36, thickness: size * 0.054, colour: onMedia ? .white : Color.muroInk)
        }
        .buttonStyle(BubbleButtonStyle(size: size, hovering: hovering, active: false, tint: .white))
        // An import shows on every tab, not only in the Library where its
        // words are: a ring round this button fills as the file goes in.
        .overlay {
            if let done = store.importProgress {
                ZStack {
                    Circle().strokeBorder(Color.muroInk.opacity(0.14), lineWidth: 2.5)
                    Circle()
                        .inset(by: 1.25)
                        .trim(from: 0, to: max(done, 0.02))
                        .stroke(Color.muroAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.25), value: done)
                }
                .frame(width: size + 6, height: size + 6)
                .allowsHitTesting(false)
            }
        }
        .onHover { hovering = $0 }
        .help(store.importStatus ?? L("Import your own video, picture or interactive wallpaper"))
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .html, .folder] + OwnStaticTypes.all,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { store.importFiles(urls) }
        }
    }
}

/// Muro's two `Window` scenes, by the titles SwiftUI gives them.
enum MuroWindow {
    static let gallery = "Muro"
    static let settings = "Muro Settings"
    /// Match the Song's Looks panel (6.4).
    static let looks = "Muro Looks"
}

/// Nil while the app object does not exist yet. On macOS 14 SwiftUI builds
/// the gallery's content, and `GalleryVisibility` with it, before `NSApp` is
/// set, and reading it then stopped Muro 6.0 at launch on every Mac running
/// 14 (issue #49). There is no window to find before then anyway.
@MainActor
func window(titled title: String) -> NSWindow? {
    NSApp?.windows.first { $0.title == title }
}

/// The two windows a person opens and closes: the gallery and Settings.
///
/// Named, rather than picked out by a property. The status item's own window
/// answers to most of those, and ordering that one out takes the menu bar icon
/// off the screen with it. The wallpaper is absent for its own reason: it says
/// it cannot be hidden at all.
@MainActor
var muroDocumentWindows: [NSWindow] {
    (NSApp?.orderedWindows ?? []).filter {
        $0.title == MuroWindow.gallery || $0.title == MuroWindow.settings
    }
}

/// The gallery window itself. `Window("Muro", id: "main")` is a SwiftUI scene,
/// and closing it only orders it out, so it can always be brought back.
@MainActor
var mainWindow: NSWindow? { window(titled: MuroWindow.gallery) }

/// Bring the gallery forward. Three places needed the same three lines, and
/// the app delegate now needs them too when the Dock icon or Spotlight asks
/// for a window that is only ordered out.
@MainActor
func showMainWindow() {
    // Every way a person can ask for the gallery arrives here, so this is the
    // one place that has to call off a login start's suppression. Without it
    // the window would be put away again in front of them.
    GalleryLaunchSuppressor.shared.stop()
    NSApp.activate(ignoringOtherApps: true)

    // The window does not always exist yet. SwiftUI builds a `Window` scene's
    // `NSWindow` the first time that window is actually shown, and a Mac
    // started with Muro set to launch at login never shows it, so on that
    // launch there was nothing here to bring forward and this did nothing at
    // all. Reported after a restart: the menu bar opened, Open Muro did
    // nothing, and opening Muro some other way fixed it for the rest of the
    // session. Asking SwiftUI for the window by its id is the only thing that
    // can create one.
    guard let window = mainWindow else {
        WindowOpener.shared.gallery?()
        // It arrives on a later pass of the event loop, so taking the
        // keyboard has to wait for it. `openWindow` has already put it in
        // front, this is only insurance.
        DispatchQueue.main.async {
            if let window = mainWindow, !AppStore.shared.welcomeActive { GallerySize.openAtOpeningSize(window) }
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return
    }
    // Only when it opens: a window already on screen keeps the size it has.
    // The first launch's welcome sets the window's size itself.
    if !window.isVisible, !AppStore.shared.welcomeActive { GallerySize.openAtOpeningSize(window) }
    window.makeKeyAndOrderFront(nil)
}

/// The gallery opens at its smallest size every time, on any Mac and any
/// display, centred on the screen the pointer is on (owner, 2026-09-30). It
/// can be made bigger while it is open; the next time it opens, it is this
/// size again, never the size it was left at and never full screen.
enum GallerySize {
    /// The content, under the title bar. The window around it is 1180 by 788.
    static let opening = CGSize(width: 1180, height: 760)

    @MainActor
    static func openAtOpeningSize(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        // The smallest AppKit lets a person drag it to, which is the size
        // asked for, and the opening size when that is not known yet.
        let minimum = window.contentMinSize
        let size = minimum.width >= opening.width * 0.5 && minimum.height >= opening.height * 0.5
            ? minimum : NSSize(width: opening.width, height: opening.height)
        window.setContentSize(size)
        window.layoutIfNeeded()
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
                ?? window.screen ?? NSScreen.main
        else { return }
        let visible = screen.visibleFrame
        let frame = window.frame
        window.setFrameOrigin(NSPoint(
            x: max(visible.minX, visible.midX - frame.width / 2),
            y: max(visible.minY, visible.midY - frame.height / 2)
        ))
    }
}

/// Make a window's yellow button put it away rather than minimise it.
///
/// A minimised window is a different thing from an app icon, and the Dock
/// treats it that way: `.accessory` hides the icon, it does not hide a
/// minimised window. So with "Show Dock icon" switched off, minimising left a
/// lone Muro thumbnail parked beside the Trash with no app icon to belong to,
/// and nothing obvious to do about it.
///
/// Muro lives in the menu bar. Putting a window away should put it away, and
/// the menu bar is how the gallery comes back, exactly like the red button.
/// The button is left enabled and yellow rather than removing
/// `.miniaturizable`, because a dead greyed-out button reads as broken.
///
/// **Every window scene has to ask for this.** Doing only the gallery left
/// Settings minimising into the Dock exactly as before, which is how the first
/// version of this shipped.
@MainActor
func makeMinimiseHideTheWindow(titled title: String) {
    guard let button = window(titled: title)?.standardWindowButton(.miniaturizeButton)
    else { return }
    button.target = WindowButtonTarget.shared
    button.action = #selector(WindowButtonTarget.hideWindow(_:))
}

/// Make the gallery's red button put it away rather than close it.
///
/// A window that is really closed is one SwiftUI stops updating, so the
/// gallery's cards never heard it had gone and kept every picture: 20 pictures
/// and their 20 copies were still held 90 seconds after a red button close on
/// 2026-09-23. Put away like the yellow button does, the window is still
/// updated, and in a test with the same card code every picture went within a
/// second. To a person the two look the same: the window goes, and Open Muro
/// brings it back. Command-W does the same (`MuroAppDelegate`).
///
/// The gallery only. Settings holds no card pictures and closes as before.
@MainActor
func makeCloseHideTheGallery() {
    guard let button = mainWindow?.standardWindowButton(.closeButton) else { return }
    button.target = WindowButtonTarget.shared
    button.action = #selector(WindowButtonTarget.putAwayGallery(_:))
}

/// Put the gallery away, for its red button and Command-W.
@MainActor
func putGalleryAway() {
    mainWindow?.orderOut(nil)
    // With the Dock icon off Muro has no menu bar, and an app left in front
    // with nothing on screen swallows the next thing typed. Hand the keyboard
    // back, as Command-H does, unless another Muro window is still up.
    if NSApp.activationPolicy() == .accessory,
       !muroDocumentWindows.contains(where: { $0.isVisible }) {
        NSApp.deactivate()
    }
}

/// Owns the retargeted button action. A plain function cannot be a `#selector`
/// target, and a button does not retain its target, so this has to outlive it.
@MainActor
final class WindowButtonTarget: NSObject {
    static let shared = WindowButtonTarget()

    /// The sender is the button, so it knows its own window. One target can
    /// serve every window rather than one per scene.
    @objc func hideWindow(_ sender: Any?) {
        (sender as? NSView)?.window?.orderOut(nil)
    }

    /// The gallery's red button. See `makeCloseHideTheGallery`.
    @objc func putAwayGallery(_ sender: Any?) {
        putGalleryAway()
    }
}

/// Keeps the gallery off screen while Muro is starting at login.
///
/// Ordering the window out once, at launch, does not work, and that is why the
/// gallery kept appearing at every restart even after 4.0 set out to stop it.
/// SwiftUI builds the `Window` scene's `NSWindow` and puts it on screen at a
/// moment of its own choosing, and on a cold boot, with every app on the Mac
/// competing for the disk, that moment lands well after the app delegate has
/// finished. The first attempt ordered the window out three times across 250ms
/// and still lost the race.
///
/// So this stops guessing at a moment. It puts the gallery away every time
/// SwiftUI shows it, until the person asks for it or the deadline passes.
///
/// `NSWindow.didUpdateNotification` is the hook because AppKit has no "did
/// become visible" notification to use instead. A window on screen is sent an
/// update once per pass of the event loop, so it announces itself as soon as
/// it is up, however late that is.
@MainActor
final class GalleryLaunchSuppressor {
    static let shared = GalleryLaunchSuppressor()

    private var observers: [NSObjectProtocol] = []

    /// Start putting the gallery away, and keep doing it until it is asked for.
    ///
    /// There used to be a twenty second deadline on this, and that deadline is
    /// what people were reporting. SwiftUI does not always have the window on
    /// screen inside those twenty seconds: on a launch busy with anything else,
    /// a cold boot or the lock-screen housekeeping, it can arrive afterwards,
    /// by which time nothing was left watching for it. The same build then
    /// opened the window on some starts and not others, which is why nobody
    /// could reproduce it to order.
    ///
    /// Holding it open ended is safe because every way a person can ask for the
    /// gallery calls `showMainWindow()`, and that is what stops this. The cost
    /// while it runs is one title comparison per window update.
    func start() {
        guard observers.isEmpty else { return }
        // Three notifications rather than one. A window can be put on screen
        // and take the keyboard without a `didUpdate` ever naming it, and the
        // point of this is that there is no gap left to fall through.
        for name in [
            NSWindow.didUpdateNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
        ] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? NSWindow,
                          window.title == MuroWindow.gallery,
                          window.isVisible
                    else { return }
                    window.orderOut(nil)
                }
            })
        }
    }

    /// Stop. Called the moment someone asks for the gallery.
    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }
}

/// Bring the gallery forward and open What's New on it. The menu bar and
/// Settings both point their "update available" line here, so there is one
/// place in the app where an update is read about and downloaded.
@MainActor
func openWhatsNew(_ store: AppStore) {
    StatusBarController.shared?.closePanel()
    showMainWindow()
    store.whatsNewOpen = true
    store.markUpdateSeen()
}

@MainActor
func openSettingsWindow() {
    // Environment openWindow is not reachable from plain helpers, so the app
    // registers it at launch. Activate first: called from the menu bar panel,
    // which never activates the app, the window would open behind everything
    // else.
    NSApp.activate(ignoringOtherApps: true)
    WindowOpener.shared.settings?()
    // Settings reopened wherever it was last used, so on a Mac with two
    // screens it could appear on the other screen from the gallery (full
    // check, 2026-10-01). Once the window exists, it goes to the gallery's
    // screen, or the pointer's when the gallery is not open. On the right
    // screen already, it stays where it was put.
    Task { @MainActor in placeSettingsOnCurrentScreen() }
}

@MainActor
private func placeSettingsOnCurrentScreen() {
    guard let settings = window(titled: MuroWindow.settings) else { return }
    let pointer = NSEvent.mouseLocation
    let gallery = window(titled: MuroWindow.gallery)
    let target = (gallery?.isVisible == true ? gallery?.screen : nil)
        ?? NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }
        ?? NSScreen.main
    guard let target, settings.screen?.frame != target.frame else { return }
    let visible = target.visibleFrame
    let frame = settings.frame
    settings.setFrameOrigin(NSPoint(
        x: max(visible.minX, visible.midX - frame.width / 2),
        y: max(visible.minY, visible.midY - frame.height / 2)
    ))
}

/// SwiftUI's `openWindow`, kept somewhere AppKit code can reach it.
///
/// Both closures are registered by the `App` itself while Muro starts, and
/// that is the whole point of this type. Settings used to be registered in the
/// gallery window's `onAppear`, which only runs once that window has been
/// shown. A Mac restarted with Muro launching at login never shows it, so both
/// menu bar rows were dead until Muro was opened some other way: Open Muro had
/// no window to bring forward, and Settings had no way to ask for one.
@MainActor
final class WindowOpener {
    static let shared = WindowOpener()

    var gallery: (() -> Void)?
    var settings: (() -> Void)?
    var looks: (() -> Void)?

    /// Called from the `App`'s body, which is evaluated while the app starts
    /// whether or not any window is ever put on screen. Re-registering is
    /// harmless, and the body is evaluated again whenever SwiftUI feels like
    /// it.
    func install(gallery: @escaping () -> Void, settings: @escaping () -> Void, looks: @escaping () -> Void) {
        self.gallery = gallery
        self.settings = settings
        self.looks = looks
    }
}

// MARK: - Styled dropdown menus
// Replaces default NSMenu/`Menu` everywhere so every dropdown matches the
// app's dark rounded-glass look (owner feedback round 3).

struct MenuOption: Identifiable {
    let id = UUID()
    var title: String
    var checked = false
    var destructive = false
    var isDivider = false
    /// Grey words at the end of the row, for something it is doing somewhere
    /// else: "On desktop".
    var detail: String? = nil
    /// A small title over a group of rows. Clicking it does nothing.
    var isHeader = false
    /// A template glyph before the title, tinted like the words: the menu bar
    /// icon choices (6.0). Every other menu has none and looks as before.
    var icon: NSImage? = nil
    var action: () -> Void = {}

    /// A new one each time it is asked for. As a stored `static let` every
    /// divider was the same value with the same id, so a menu with two of them
    /// (Pause After has one under "Use setting" and one above "Custom") made
    /// SwiftUI log "the ID occurs multiple times" and draw undefined rows
    /// (full check, 2026-10-01).
    static var divider: MenuOption { MenuOption(title: "", isDivider: true) }

    static func header(_ title: String) -> MenuOption {
        MenuOption(title: title, isHeader: true)
    }
}

/// The rows themselves — used by GlassDropdown and by ad-hoc popovers
/// (e.g. the playlist right-click menu).
struct GlassMenuList: View {
    var width: CGFloat = 180
    var options: [MenuOption]
    /// See `GlassCard.shadow`. Off for the menus of the menu bar panel.
    var shadow: Bool = true
    var dismiss: () -> Void

    var body: some View {
        VStack(spacing: 1) {
            ForEach(options) { option in
                if option.isDivider {
                    Rectangle()
                        .fill(Color.muroInk.opacity(0.09))
                        .frame(height: 1)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 4)
                } else if option.isHeader {
                    Text(option.title)
                        .font(.system(size: 8.5, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(Color.muroSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 3)
                } else {
                    GlassMenuRow(option: option, dismiss: dismiss)
                }
            }
        }
        .padding(7)
        .frame(width: width)
        .glassCard(shadow: shadow)
    }
}

private struct GlassMenuRow: View {
    let option: MenuOption
    var dismiss: () -> Void
    @State private var hovering = false

    /// The row under the pointer turns the accent with white words, the way
    /// every macOS menu highlights. A checked row is marked by its tick alone.
    private var highlighted: Bool { hovering }

    var body: some View {
        Button {
            dismiss()
            option.action()
        } label: {
            HStack(spacing: 8) {
                if let icon = option.icon {
                    Image(nsImage: icon)
                        .renderingMode(.template)
                        .foregroundStyle(highlighted ? Color.white : Color.muroInk.opacity(0.92))
                        .frame(width: 18, height: 18)
                        .padding(.trailing, 2)
                }
                Text(option.title)
                    .font(.system(size: 12.5, weight: option.checked ? .semibold : .medium))
                    .foregroundStyle(highlighted ? Color.white
                        : (option.destructive ? Color.muroDanger : Color.muroInk.opacity(0.92)))
                    // Beside grey words the name keeps its room and the words
                    // shorten first. A row without them is laid out as before.
                    .lineLimit(option.detail == nil ? nil : 1)
                    .layoutPriority(option.detail == nil ? 0 : 1)
                Spacer(minLength: 12)
                if let detail = option.detail {
                    Text(detail)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(highlighted ? Color.white.opacity(0.8) : Color.muroSecondary)
                        .lineLimit(1)
                }
                if option.checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(highlighted ? Color.white : Color.muroAccent)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var rowFill: Color {
        hovering ? (option.destructive ? Color.muroDanger : Color.sysAccent) : .clear
    }
}

/// A button that opens a GlassMenuList popover. Options are built lazily on
/// open so checkmarks always reflect current state.
struct GlassDropdown<Label: View>: View {
    var width: CGFloat = 170
    /// Kept for the menu bar panel, which opens its menus in a panel of their
    /// own. Inside a window the menu places itself.
    var arrowEdge: Edge = .bottom
    /// Which edge of the menu lines up with this control. See `MenuAlign`.
    var align: MenuAlign = .leading
    var options: () -> [MenuOption]
    @ViewBuilder var label: () -> Label

    var body: some View {
        MenuButton(width: width, align: align, options: options, label: label)
    }
}

/// White-pill capsule segmented control (same language as the preview's
/// fps toggle) — replaces the stock segmented picker in Settings.
struct CapsuleSegments: View {
    var options: [(label: String, tag: String)]
    @Binding var selection: String
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.tag) { option in
                let selected = selection == option.tag
                // One line at its own width: squeezed, French "Sombre" broke
                // into "Sombr" and "e" (2026-12-09).
                Text(option.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(selected ? Color.muroOnPicked : Color.muroInk.opacity(0.7))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5.5)
                    .background {
                        if selected {
                            Capsule().fill(Color.muroPicked)
                                .matchedGeometryEffect(id: "seg", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.16)) { selection = option.tag }
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        withAnimation(.easeOut(duration: 0.16)) { selection = option.tag }
                    }
            }
        }
        .padding(3)
        .glassCapsule(fill: 0.07, stroke: 0.12)
    }
}

// MARK: - Right-click catcher

/// Invisible overlay that intercepts only right-clicks; left clicks and
/// hovers pass straight through to the SwiftUI views underneath.
struct RightClickCatcher: NSViewRepresentable {
    var onRightClick: () -> Void

    func makeNSView(context: Context) -> RightClickView {
        let view = RightClickView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ view: RightClickView, context: Context) {
        view.onRightClick = onRightClick
    }

    final class RightClickView: NSView {
        var onRightClick: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let type = NSApp.currentEvent?.type,
                  type == .rightMouseDown || type == .rightMouseUp else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            onRightClick()
        }
    }
}

// MARK: - Chips

struct AppliedChip: View {
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color.muroGreen).frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(.white.opacity(0.95))
                // Monitors name themselves, and some of them are wordy. One
                // line whatever they are called.
                .lineLimit(1)
        }
        .padding(.leading, 9)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Color.muroGreen.opacity(0.5), lineWidth: 1))
    }
}

struct FPSChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
    }
}

struct NewBadge: View {
    /// The smaller one beside a name under a tile (Match the Song's looks).
    var small = false

    var body: some View {
        Text(L("NEW"))
            .font(.system(size: small ? 7.5 : 9, weight: .bold))
            .tracking(small ? 0.5 : 1)
            .foregroundStyle(Color.muroOnAccent)
            .padding(.horizontal, small ? 4.5 : 8)
            .padding(.vertical, small ? 1.5 : 4)
            .background(Capsule().fill(Color.muroAccent))
    }
}

/// Marks an interactive wallpaper on its card, wherever cards are shown, so
/// it can be told from a live wallpaper before it is opened (issue #59).
struct InteractiveBadge: View {
    var body: some View {
        HStack(spacing: 4.5) {
            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 8.5, weight: .bold))
            Text(L("INTERACTIVE"))
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.9)
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.leading, 8)
        .padding(.trailing, 9.5)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }
}

/// Marks a live or interactive wallpaper the person imported from their own
/// files, so the Library tells it apart from Muro's downloads at a glance
/// (Igor's idea, 2026-12-11). The same small dark tag as `InteractiveBadge`.
struct ImportedBadge: View {
    var body: some View {
        HStack(spacing: 4.5) {
            Image(systemName: "folder")
                .font(.system(size: 8.5, weight: .bold))
            Text(L("IMPORTED"))
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.9)
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.leading, 8)
        .padding(.trailing, 9.5)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }
}

/// Who made an interactive wallpaper ("By <name>"), or who shared a live
/// wallpaper with Muro ("Shared by <name>"), in the top corner of its page in
/// the gallery. The same small dark tag as `InteractiveBadge`, and only a
/// label: nothing happens when it is clicked, and it is never on a card or on
/// the desktop once the wallpaper is applied.
struct CreditBadge: View {
    /// The whole line, already in the chosen language.
    let label: String

    var body: some View {
        HStack(spacing: 4.5) {
            Image(systemName: "person.fill")
                .font(.system(size: 8, weight: .bold))
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.3)
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.leading, 8)
        .padding(.trailing, 9.5)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .fixedSize()
    }
}

struct HeartButton: View {
    @EnvironmentObject var store: AppStore
    let item: WallpaperItem
    var size: CGFloat = 30
    /// On Home's banner, beside View Wallpaper: on Light and Dark it is the
    /// same Liquid Glass as that button. On cards it keeps its dark circle.
    var glass = false
    /// Hearts from everyone (Most Loved), beside the heart. The circle
    /// becomes a pill to hold it. Nil shows the heart alone.
    var count: Int?

    var body: some View {
        Button {
            store.toggleLike(item)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: item.liked ? "heart.fill" : "heart")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(item.liked ? Color(hex: 0xFF6B6B) : .white)
                if let count {
                    Text(formatHeartCount(count))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .padding(.leading, count == nil ? 0 : 9)
            .padding(.trailing, count == nil ? 0 : 11)
            .frame(minWidth: size, minHeight: size, maxHeight: size)
            .modifier(HeartSurface(glass: glass))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A heart count the way a card shows it: 248, 1.2K, 12K, in the chosen
/// language's own form.
func formatHeartCount(_ count: Int) -> String {
    count < 1000
        ? count.formatted(.number.locale(Localization.shared.language.locale))
        : count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))
            .locale(Localization.shared.language.locale))
}

private struct HeartSurface: ViewModifier {
    var glass: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if glass {
            content.appleGlass(Circle(), interactive: true)
        } else {
            // A capsule as tall as it is wide is the old circle, and with a
            // number in it, the pill.
            content.background(Capsule().fill(Color.black.opacity(0.4)))
        }
    }
}

/// The 1st, 2nd and 3rd of Home's Most Loved row (owner, 2026-12-09, idea
/// B): a gold, silver or bronze coin the size of the heart button, in the
/// card's top-left corner.
struct RankCoin: View {
    let rank: Int
    var size: CGFloat = 30

    private var metal: (light: Color, middle: Color, dark: Color, ink: Color) {
        switch rank {
        case 1: return (Color(hex: 0xFFF3C4), Color(hex: 0xFFCE47), Color(hex: 0xD68F14), Color(hex: 0x6A4200))
        case 2: return (Color(hex: 0xFFFFFF), Color(hex: 0xD3D9E2), Color(hex: 0x939DAC), Color(hex: 0x3A4350))
        default: return (Color(hex: 0xFFDCBB), Color(hex: 0xDF985B), Color(hex: 0xA35B25), Color(hex: 0x532708))
        }
    }

    var body: some View {
        let metal = metal
        ZStack {
            Circle()
                .fill(LinearGradient(
                    stops: [
                        .init(color: metal.light, location: 0),
                        .init(color: metal.middle, location: 0.45),
                        .init(color: metal.dark, location: 1),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            Circle()
                .strokeBorder(metal.light.opacity(0.7), lineWidth: 1.1)
                .frame(width: size * 0.787, height: size * 0.787)
            Text("\(rank)")
                .font(.system(size: size * 0.517, weight: .heavy, design: .rounded))
                .foregroundStyle(metal.ink)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.45), radius: 2.5, y: 1.5)
    }
}

/// Bottom-right twin of `HeartButton`: same 30 pt circle, same black wash,
/// opposite corner. It shares that corner with the download icon, which is
/// only ever shown while a wallpaper is NOT downloaded, and delete only ever
/// applies once it is, so the two can never be on a card at the same time.
///
/// The black wash stays under the red on hover. A tint alone would leave the
/// glyph sitting on whatever the thumbnail happens to be, and half these
/// wallpapers are bright.
struct DeleteButton: View {
    var size: CGFloat = 30
    var action: () -> Void

    @State private var hovering = false

    private static let danger = Color(hex: 0xFF6B6B)

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: size * 0.44, weight: .medium))
                .foregroundStyle(hovering ? Self.danger : .white)
                .frame(width: size, height: size)
                .background(
                    ZStack {
                        Circle().fill(Color.black.opacity(0.4))
                        Circle().fill(Self.danger.opacity(hovering ? 0.22 : 0))
                    }
                )
                .overlay(
                    Circle().strokeBorder(
                        Self.danger.opacity(hovering ? 0.45 : 0), lineWidth: 1
                    )
                )
                .scaleEffect(hovering ? 1.08 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(L("Delete wallpaper"))
    }
}

/// The accent tick used wherever wallpapers are picked: the playlist editor,
/// the automation editor, and Library select mode.
struct SelectionTick: View {
    let isSelected: Bool
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Circle().fill(isSelected ? Color.muroAccent : Color.black.opacity(0.45))
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(Color.muroOnAccent)
            } else {
                Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
            }
        }
        .frame(width: size, height: size)
    }
}

/// A card's download progress. It used to be macOS's own circular
/// ProgressView, which is an AppKit control, and inside the card's clip and
/// hover scale it drew a faint square box around the ring. This one is drawn,
/// on the same dark circle as the download arrow it replaces, so the arrow
/// turns into the ring in place and stays readable on a bright wallpaper.
struct DownloadRing: View {
    let progress: Double
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.28), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size * 0.54, height: size * 0.54)
        .frame(width: size, height: size)
        .background(Circle().fill(Color.black.opacity(0.4)))
    }
}

// MARK: - Wallpaper card

struct WallpaperCard: View {
    @EnvironmentObject var store: AppStore
    let item: WallpaperItem
    var persistentTitle = false
    /// Library only. Explore and Home show wallpapers you may not own yet,
    /// where a trash can would be meaningless.
    var showsDelete = false
    /// Select mode: the card stops opening the preview and starts toggling a
    /// checkmark instead. `nil` means the grid is not in select mode at all.
    var selection: Binding<Set<String>>?
    /// Library only: which colour a live wallpaper with colours is, under its
    /// name, since several of its colours can be here at once (design,
    /// 2026-11-27).
    var showsColorName = false
    /// Home's Most Loved row: the card's place, which puts a coin on the
    /// first three.
    var rank: Int?
    /// The number of hearts always shows, not only under the pointer: Home's
    /// Most Loved row, and Explore sorted by Most Loved (owner, 2026-12-09).
    var alwaysShowsHearts = false

    @State private var hovering = false

    /// The two hover controls rise and spring into place rather than blinking
    /// on. Deliberately quicker than the card's own 1.015 hover scale, so the
    /// control lands before the card has finished settling under it.
    private static let controlPop = Animation.spring(response: 0.22, dampingFraction: 0.72)

    private static let popIn: AnyTransition = .scale(scale: 0.82)
        .combined(with: .opacity)
        .combined(with: .offset(y: 4))

    private var isSelected: Bool { selection?.wrappedValue.contains(item.id) ?? false }
    private var selecting: Bool { selection != nil }

    var body: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(ThumbImage(item: item))
            .overlay { if selecting && isSelected { Color.muroAccent.opacity(0.14) } }
            .overlay(alignment: .bottom) { titleOverlay }
            .overlay(alignment: .topLeading) { topLeadingChip }
            .overlay(alignment: .topTrailing) {
                topTrailingControls.animation(Self.controlPop, value: hovering)
            }
            .overlay(alignment: .bottomTrailing) {
                bottomTrailingControls.animation(Self.controlPop, value: hovering)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.muroAccent.opacity(0.85) : Color.muroRim.opacity(0.07),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .scaleEffect(hovering ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .onTapGesture {
                if let selection {
                    if isSelected { selection.wrappedValue.remove(item.id) }
                    else { selection.wrappedValue.insert(item.id) }
                } else {
                    store.openPreview(item)
                }
            }
            .glassContextMenu(width: 210) { selecting ? [] : menuOptions }
    }

    /// Outside the Library a wallpaper is usually only about reclaiming space
    /// on something that stays a download away, so the menu says Remove
    /// Download.
    ///
    /// The Library itself has no menu at all. Every card there already carries
    /// a trash button, and a right-click offering the same delete is a second
    /// way to do a thing that is already one click away (owner, 2026-08-24).
    ///
    /// The exception is a video the user imported themselves, or a download
    /// the catalog no longer lists. There is no copy of either anywhere to
    /// download again, so "Remove Download" would be a lie, and they get the
    /// Delete wording wherever they are shown outside the Library. (Imports
    /// themselves stay out of Explore since 2026-10-01.)
    private var menuOptions: [MenuOption] {
        // One side of Apple's still picture, downloaded but not showing. Its
        // size is that side's file, the same size the detail view shows.
        if item.id.hasPrefix(AppleAerials.picturePrefix) {
            guard store.canRemoveApplePicture(item), !showsDelete else { return [] }
            return [MenuOption(
                title: L("Remove Download (%@)", formatSize(item.sizeBytes)),
                destructive: true
            ) { store.removeDownload(item) }]
        }
        // Muro's own interactive wallpapers leave through the Library's trash,
        // which deletes their files too.
        guard item.isDownloaded, !showsDelete, !item.isBuiltInInteractive else { return [] }
        if item.remote == nil {
            return [MenuOption(
                title: L("Delete Wallpaper (%@)", formatSize(item.sizeBytes)),
                destructive: true
            ) { store.requestDelete([item]) }]
        }
        if removableDownload {
            // A day and night live wallpaper gives back both of its videos.
            let size = item.isDayNight ? store.dayNightSize(of: item) : item.sizeBytes
            return [MenuOption(
                title: L("Remove Download (%@)", formatSize(size)),
                destructive: true
            ) { store.removeDownload(item) }]
        }
        return []
    }

    /// From the Apple section only Muro's own downloads can be deleted. An
    /// aerial macOS keeps for itself is liked like any other, but a trash can
    /// on it would do nothing. A screen saver the person added can go too.
    private var deletable: Bool {
        // Muro's own interactive wallpapers: out of the Library and off the
        // Mac. Download brings one back.
        if item.isBuiltInInteractive { return item.isDownloaded }
        return !AppleAerials.isAppleID(item.id) || store.appleDownloadedIDs.contains(item.id)
            || store.canDeleteScreenSaver(item.id)
    }

    /// Manual space control (owner decision 2026-07-18): outside the Library
    /// only catalog wallpapers that aren't applied or in a playlist offer
    /// this, because it is framed as freeing space rather than losing
    /// anything. Imports are handled by the Delete branch above.
    private var removableDownload: Bool {
        guard item.remote != nil, !store.protectedWallpaperIDs.contains(item.id) else {
            return false
        }
        // An aerial macOS downloaded for itself is not Muro's to remove, and
        // offering a menu item that does nothing is worse than offering none.
        // Only a copy Muro fetched can be given back.
        if AppleAerials.isAppleID(item.id) { return store.hasMuroCopyOfAerial(id: item.id) }
        return true
    }

    @ViewBuilder private var titleOverlay: some View {
        if persistentTitle || hovering {
            VStack(alignment: .leading, spacing: 2) {
                if hovering && !persistentTitle {
                    Text(categoryTitle(item.category).uppercased())
                        .font(.system(size: 8.5, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(Color.muroAccentOnMedia)
                }
                Text(item.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                if showsColorName, let colour = store.colorMember(for: item.id) {
                    ColorNameLine(member: colour, size: 11)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            // Room kept for the trash button whether or not it is showing, so
            // a long title never reflows the moment the pointer arrives.
            .padding(.trailing, showsDelete ? 34 : 0)
            .padding(.top, 34)
            .padding(.bottom, 14)
            .background(
                LinearGradient(
                    colors: [.black.opacity(0), .black.opacity(0.7)],
                    startPoint: .top, endPoint: .bottom
                )
            )
        }
    }

    @ViewBuilder private var topLeadingChip: some View {
        // One chip a corner: in the Most Loved row the coin wins.
        if let rank, rank <= 3 {
            RankCoin(rank: rank).padding(12)
        } else if let label = store.appliedChipLabel(for: item.id) {
            AppliedChip(label: label)
                .padding(12)
        } else if item.isPersonalImport {
            // Before Interactive: an interactive wallpaper the person
            // imported is still theirs, not one of Muro's.
            ImportedBadge().padding(12)
        } else if item.isStatic {
            // Always said on a static, new or not (owner, 2026-11-27).
            StaticBadge().padding(12)
        } else if store.colorFamily(of: item.id) != nil {
            // Always said on a live wallpaper with colours, with its own
            // colours (owner, 2026-11-27).
            ColorsBadge(colors: store.colorMembers(of: item.id).map(\.color)).padding(12)
        } else if item.isDayNight {
            // Always said on a day and night live wallpaper, like the
            // colours (owner, 2026-12-16).
            DayNightBadge().padding(12)
        } else if store.isNew(item) {
            NewBadge().padding(12)
        } else if item.isInteractive {
            InteractiveBadge().padding(12)
        }
    }

    @ViewBuilder private var topTrailingControls: some View {
        if selecting {
            SelectionTick(isSelected: isSelected).padding(12)
        } else {
            // Hearts from everyone show beside the heart under the pointer,
            // or always where `alwaysShowsHearts` says. None for a wallpaper
            // nobody has hearted yet.
            let count = store.heartCount(for: item).flatMap { $0 > 0 ? $0 : nil }
            let shown = alwaysShowsHearts || hovering ? count : nil
            if item.liked || (alwaysShowsHearts && count != nil) {
                HeartButton(item: item, count: shown).padding(12)
            } else if hovering {
                HeartButton(item: item, count: shown).padding(12).transition(Self.popIn)
            }
        }
    }

    /// One corner, one control. The progress ring and the download arrow
    /// belong to a wallpaper that is not here yet; the trash belongs to one
    /// that is. Writing them as a single chain is what makes that exclusive.
    @ViewBuilder private var bottomTrailingControls: some View {
        if selecting {
            EmptyView()
        } else if let progress = store.downloads[item.id] {
            DownloadRing(progress: progress)
                .padding(12)
        } else if showsDelete && hovering && store.canDeleteScreenSaver(item.id) {
            // A screen saver the person added can go to the Trash, though
            // macOS draws it like Apple's below.
            DeleteButton { store.requestDelete([item]) }
                .padding(12)
                .transition(Self.popIn)
        } else if item.id.hasPrefix(AppleAerials.drawnPrefix)
                    || item.id.hasPrefix(AppleScreenSavers.idPrefix) {
            // Drawn live by macOS: nothing to download and no file of Muro's
            // to delete. Apple's still pictures do download, and get the
            // arrow like everything else.
            EmptyView()
        } else if !store.isOnThisMac(item) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.black.opacity(0.4)))
                .padding(12)
        } else if showsDelete && hovering && deletable {
            DeleteButton { store.requestDelete([item]) }
                .padding(12)
                .transition(Self.popIn)
        }
    }
}

// MARK: - Credit link

/// Tiny "made by …" credit chip; opens the GitHub profile. Monospaced on a
/// dark capsule so it stays readable over bright hero videos.
struct CreditLink: View {
    var text: String
    var size: CGFloat = 8
    @State private var hovering = false
    @Environment(\.muroOnMedia) private var onMedia

    var body: some View {
        let ink = onMedia ? Color.white : Color.muroInk
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .tracking(0.4)
            .foregroundStyle(hovering ? Color.muroAccent : ink.opacity(0.78))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .modifier(CreditChipSurface())
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .onTapGesture { NSWorkspace.shared.open(Credits.url) }
            .help("github.com/\(Credits.name)")
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// The credit chip's surface: a small piece of Liquid Glass, like the rest of
/// the top bar.
private struct CreditChipSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.appleGlass(Capsule())
    }
}

/// A floating control's surface: Apple's Liquid Glass. For the search field,
/// the Select button, the filters and the small chips beside them.
struct FloatingCapsule: ViewModifier {
    var interactive = false
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content.appleGlass(Capsule(), interactive: interactive, tint: tint)
    }
}

/// An accent chip ("Clear filters", "2 on this Mac"): Liquid Glass, with the
/// accent in the words.
struct TintedChipSurface: ViewModifier {
    var interactive = false

    func body(content: Content) -> some View {
        content.appleGlass(Capsule(), interactive: interactive)
    }
}

// MARK: - Search field

struct SearchField: View {
    @EnvironmentObject var store: AppStore
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(Color.muroSecondary)
            TextField(L("Search wallpapers…"), text: $store.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.muroInk)
                .focused($focused)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(width: 260)
        .modifier(FloatingCapsule())
        // The field only appears because the search button was pressed, so
        // the cursor goes straight into it. It used to wait for a click of
        // its own, and typing right after the button went nowhere (full
        // check, 2026-10-01). One turn later, once the field is in the window.
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}
