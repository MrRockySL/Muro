import SwiftUI
import MuroKit

/// Fetches the p720 preview loop for the detail view (cache-first). Tiny
/// files, so a full download-then-play beats progressive streaming: simpler,
/// loops seamlessly, and lands in the LRU cache for next time.
@MainActor
final class PreviewLoader: ObservableObject {
    enum State: Equatable { case idle, loading, ready(URL), failed }
    @Published var state: State = .idle
    private var currentID: String?

    func load(id: String, from remote: URL?) {
        guard currentID != id else { return }
        currentID = id
        guard let remote else { state = .idle; return }
        if let hit = PreviewCache.cachedURL(id: id) {
            state = .ready(hit)
            return
        }
        state = .loading
        Task { [weak self] in
            do {
                let url = try await PreviewCache.fetch(id: id, from: remote)
                guard let self, self.currentID == id else { return }
                self.state = .ready(url)
            } catch {
                guard let self, self.currentID == id else { return }
                self.state = .failed
            }
        }
    }
}

/// Full-window wallpaper preview with the floating glass pill bar and the
/// choose-display popover. Covers everything including the top bar.
struct PreviewView: View {
    @EnvironmentObject var store: AppStore
    let itemID: String

    @State private var showDisplayPopover = false
    /// The video under the wallpaper's own name, for Share. See `ShareFile`.
    @State private var shareFile: URL?
    /// The Set Wallpaper button's natural width, and the width it is held at
    /// while its panel is open. See `pillBar`.
    @State private var setButtonWidth: CGFloat = 0
    @State private var heldSetButtonWidth: CGFloat?
    @State private var customPauseAfter = false
    /// Hands a click on a running interactive wallpaper to its page.
    @State private var pageLink = InteractivePreviewLink()
    /// What a page made for Wallpaper Engine lets the person change.
    @State private var engineSettings: [WallpaperEngineSettings.Setting] = []
    @State private var showEngineSettings = false
    @StateObject private var loader = PreviewLoader()
    /// Apple's aerials learn their real size and their sharp picture while
    /// this is open, and this has to redraw when they do.
    @ObservedObject private var aerialFetcher = AppleAerialFetcher.shared

    /// Live item — refreshes as downloads/likes/manifest change.
    private var item: WallpaperItem? { store.item(id: itemID) }

    /// One of Apple's rather than a Muro wallpaper. Those have no 30 fps copy,
    /// no per-wallpaper pause and nothing to share, so the bar leaves those
    /// controls out for them. The heart stays: they go to Liked like any
    /// other (owner, 2026-09-30).
    private var isAerial: Bool { AppleAerials.isAppleID(itemID) }

    var body: some View {
        if let item {
            ZStack(alignment: .bottom) {
                media(item)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.45)],
                    startPoint: .center, endPoint: .bottom
                )
                .allowsHitTesting(false)
                VStack(spacing: 12) {
                    // A live wallpaper with colours: its dots, above the bar
                    // (design, 2026-11-27). While Set Wallpaper is open they
                    // are in its panel instead.
                    if store.colorFamily(of: item.id) != nil {
                        ColorDotsBar(item: item)
                            .opacity(showDisplayPopover ? 0 : 1)
                            .allowsHitTesting(!showDisplayPopover)
                            .animation(.easeOut(duration: 0.18), value: showDisplayPopover)
                    }
                    // A day and night live wallpaper: Day and Night, above the
                    // bar in the same glass (owner, 2026-12-16), to see the
                    // other one at once. Out of the way while Set Wallpaper is
                    // open, like the colour dots: it sets both.
                    if item.isDayNight, store.dayNightPair(of: item.id) != nil {
                        DayNightBar(item: item)
                            .opacity(showDisplayPopover ? 0 : 1)
                            .allowsHitTesting(!showDisplayPopover)
                            .animation(.easeOut(duration: 0.18), value: showDisplayPopover)
                    }
                    pillBar(item)
                }
                .padding(.bottom, 26)
            }
            .overlay(alignment: .topTrailing) { creditBadge(item) }
            .ignoresSafeArea()
            // Black behind a video, as in any player, on Light too.
            .background(Color.black)
            .onAppear {
                prepareAerial()
                store.prefetchColorPreviews(for: itemID)
                store.prefetchDayNightPreviews(for: itemID)
            }
            .onChange(of: itemID) { _, _ in
                prepareAerial()
                store.prefetchColorPreviews(for: itemID)
                store.prefetchDayNightPreviews(for: itemID)
            }
            .task(id: store.pageURL(for: item)) {
                engineSettings = []
                guard let folder = store.pageURL(for: item)?.deletingLastPathComponent() else { return }
                engineSettings = await Task.detached { WallpaperEngineSettings.settings(in: folder) }.value
            }
        }
    }

    /// Who made an interactive wallpaper, on its page only (owner,
    /// 2026-11-19). Muro's own say who made them too. A live wallpaper someone
    /// shared with Muro says who shared it, in the same place (owner,
    /// 2026-12-08).
    @ViewBuilder private func creditBadge(_ item: WallpaperItem) -> some View {
        if item.isInteractive, let author = store.interactiveAuthor(of: item.id) {
            CreditBadge(label: L("By %@", author))
                .padding(.top, 22)
                .padding(.trailing, 24)
                .allowsHitTesting(false)
        } else if !item.isInteractive, let name = item.sharedBy {
            CreditBadge(label: L("Shared by %@", name))
                .padding(.top, 22)
                .padding(.trailing, 24)
                .allowsHitTesting(false)
        }
    }

    /// Asks for the aerial's real size and its sharp picture at once, so the
    /// bar never shows a guess for longer than one small request takes.
    private func prepareAerial() {
        // An interactive wallpaper goes on the desktop and nowhere else.
        if item?.isInteractive == true {
            store.applySurface = .desktop
            return
        }
        // A screen saver opens on the Screen saver place, the one it is for.
        // Desktop and Lock screen are still one click away in the panel.
        if itemID.hasPrefix(AppleScreenSavers.idPrefix), store.lockScreenAvailable {
            store.applySurface = .screensaver
            return
        }
        // Apple's screen savers as Muro's recordings open there too, and are
        // still read like any aerial below.
        if itemID.hasPrefix(AppleScreenSaverVideos.idPrefix), store.lockScreenAvailable {
            store.applySurface = .screensaver
        }
        guard isAerial,
              let aerial = AppleAerials.cachedAerials(libraryRoot: store.root)?
                .first(where: { $0.id == itemID })
        else { return }
        aerialFetcher.ensureSize(for: aerial)
        aerialFetcher.requestFrame(for: aerial)
    }

    @ViewBuilder private func media(_ item: WallpaperItem) -> some View {
        GeometryReader { proxy in
            Group {
                if item.isInteractive {
                    interactiveMedia(item, size: proxy.size)
                } else if let url = store.videoURL(for: item, mode: store.previewMode) ??
                             store.videoURL(for: item, mode: "smooth") {
                    // Downloaded → the real master, full quality. One player
                    // per file, so a colour dot crossfades from one colour to
                    // the next instead of cutting to black between them.
                    LoopingPlayerView(url: url)
                        .id(url)
                        .transition(.opacity)
                } else if item.id == BundledWallpaper.id,
                          let url = BundledWallpaper.videoURL {
                    // The bundled 4K is already on disk — never show it soft.
                    LoopingPlayerView(url: url)
                } else {
                    // Not downloaded → thumbnail immediately, p720 loop once
                    // fetched. Deliberately soft: it shows the motion while
                    // leaving a reason to pull the 4K master.
                    remotePreview(item)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    /// An interactive wallpaper runs here as it will on the desktop: it
    /// follows the pointer, answers a click, and moves with the Mac's sound.
    @ViewBuilder private func interactiveMedia(_ item: WallpaperItem, size: CGSize) -> some View {
        if let page = store.pageURL(for: item) {
            ZStack {
                ThumbImage(item: item, maxPixels: ImageCache.fullPixels)
                InteractivePreview(page: page, link: pageLink)
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard size.width > 0, size.height > 0 else { return }
                pageLink.click?(tap.location.x / size.width, tap.location.y / size.height)
            })
        } else {
            // Not downloaded: its picture. Preview downloads it, and then it
            // runs here (owner, 2026-11-19).
            HostedStill(item: item)
        }
    }

    @ViewBuilder private func remotePreview(_ item: WallpaperItem) -> some View {
        if item.isStatic {
            // The card picture at once, the full picture once downloaded.
            StaticPicture(item: item)
        } else if AppleAerials.isMacOSOnly(item.id) {
            // The full-screen picture Muro keeps for each of these, which is
            // sharp; Apple's own are 214 to 356 pixels across.
            ApplePreviewPicture(item: item)
        } else {
            fullRemotePreview(item)
        }
    }

    @ViewBuilder private func fullRemotePreview(_ item: WallpaperItem) -> some View {
        ZStack {
            // Fills the whole window behind the loading p720, so it needs the
            // full-size decode rather than the grid-card one.
            if item.id.hasPrefix(AppleScreenSaverVideos.idPrefix) {
                // Muro's recordings of Apple's screen savers have a sharp
                // full-screen picture of their own on Muro's server.
                ApplePreviewPicture(item: item)
            } else {
                ThumbImage(item: item, maxPixels: ImageCache.fullPixels)
            }
            if case .ready(let url) = loader.state {
                LoopingPlayerView(url: url)
                    .id(url)
                    .transition(.opacity)
            } else if loader.state == .loading {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .padding(10)
                    .background(Circle().fill(Color.black.opacity(0.35)))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: loader.state)
        .onAppear { loader.load(id: item.id, from: item.remote?.preview720) }
        .onChange(of: item.id) { _, _ in
            loader.load(id: item.id, from: item.remote?.preview720)
        }
    }

    // MARK: - Pill bar

    // The bar sits on the playing video, so it is drawn in Dark's colours
    // whatever the look, the way video controls stay dark in Apple's own
    // players. Written out because macOS picks a system colour by the
    // window's look, not by the part of the window drawing it.
    private var barInk: Color { Color.white.opacity(0.85) }
    private var barOnInk: Color { Color.black }
    private var barSecondary: Color { Color.white.opacity(0.55) }
    private var barGreen: Color { Color(hex: 0x30D158) }
    private var barWarn: Color { Color(hex: 0xFF9F0A) }

    private func pillBar(_ item: WallpaperItem) -> some View {
        HStack(spacing: 14) {
            backButton
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(barInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if item.isInteractive {
                    // Said here, small, on the wallpaper's own page: what it
                    // is, what it costs and where it works (owner, 2026-11-12).
                    Text(L("Interactive wallpaper. Uses more CPU and RAM than a live wallpaper. Works only on the desktop."))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(barSecondary)
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 240, alignment: .leading)
                } else {
                    Text(metaLine(item))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(barSecondary)
                }
                if !item.isInteractive, let fitWarning = fitWarning(item) {
                    Text(fitWarning)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(barWarn)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 240, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)

            if !isAerial, let url = store.videoURL(for: item, mode: "smooth") {
                ShareLink(item: shareFile ?? url) {
                    // The forward arrow, not the box with an arrow out of it.
                    // The box is the system default and reads as generic
                    // chrome; this is the share glyph messaging apps settled
                    // on, and it is what the owner asked for (2026-08-30).
                    //
                    // Measured by the offscreen ink-bounds render used for the
                    // other bar icons: this glyph sits 0.4pt high in a 40pt
                    // circle, so it is pushed back down by that much.
                    barIcon("arrowshape.turn.up.right.fill", opticalYOffset: 0.4)
                }
                .buttonStyle(.plain)
                // Shared under the wallpaper's own name rather than the id the
                // library keeps it under ("a9193ba6-....mov").
                .task(id: url) { shareFile = ShareFile.prepare(url, title: item.title) }
            }

            if item.fps > 40, !isAerial {
                fpsToggle(item)
            }

            if item.isDownloaded, !isAerial, !item.isInteractive, !item.isStatic { pauseAfterPill(item) }

            if !engineSettings.isEmpty, let page = store.pageURL(for: item) {
                engineSettingsButton(folder: page.deletingLastPathComponent())
            }

            HeartButton(item: item, size: 40)

            setButton(item)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: SetButtonWidthKey.self, value: geo.size.width)
                })
                .onPreferenceChange(SetButtonWidthKey.self) { setButtonWidth = $0 }
                // Held at its width while the panel is open. Each apply from
                // the panel changes these words ("Set Wallpaper", "Applied on
                // all displays"), the bar is centred, so it grew or shrank
                // from both ends and slid out from under the panel hanging off
                // it, and the next click in the same place could land on a
                // different card or its Remove (full check, 2026-10-01). Its
                // words are short now (Set Wallpaper, Setting..., Applied) and
                // all in the same box, so nothing is ever cut.
                .frame(width: heldSetButtonWidth)
                .onChange(of: showDisplayPopover) { _, open in
                    heldSetButtonWidth = open && setButtonWidth > 0 ? setButtonWidth : nil
                }
                // Drawn in the window like every other menu, not in a popover.
                // A popover paints its own square grey sheet behind whatever
                // it is given, which is what made this the one panel in the
                // app that was a flat dark box (owner, 2026-08-24).
                .anchoredCard(isPresented: $showDisplayPopover, width: 340, align: .trailing) {
                    ChooseDisplayPopover(item: item)
                        .environmentObject(store)
                }
                // It opens over the playing wallpaper, so on Light it takes
                // the whitish glass: on the clear one its buttons could barely
                // be seen (owner, 2026-11-21).
                .environment(\.muroRegularGlass, true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .modifier(BarSurface())
        .modifier(OnTheVideo())
    }

    /// Size, dimensions and length, or for Apple's pictures and the ones
    /// macOS draws, what they are, since those have no length to give.
    private func metaLine(_ item: WallpaperItem) -> String {
        // macOS animates these when they appear and when the Mac is
        // unlocked, then holds them still, as it does in System Settings.
        if item.isStatic {
            let size = store.isStaticDownloaded(item)
                ? formatSize(item.sizeBytes)
                : L("%@ download", formatSize(item.sizeBytes))
            return L("Still picture · %@×%@ · %@", item.width, item.height, size)
        }
        if item.id.hasPrefix(AppleAerials.drawnPrefix) { return L("Drawn by macOS · moves when you unlock") }
        if item.id.hasPrefix(AppleScreenSavers.idPrefix) { return L("Screen saver · drawn live by macOS") }
        if item.id.hasPrefix(AppleAerials.picturePrefix) {
            // The size is unknown until Apple's catalogue is read (issue
            // #53), and saying none is better than a wrong "0 MB".
            guard item.sizeBytes > 0 else { return L("Still picture · %@×%@", item.width, item.height) }
            // Apple sends every picture of the day in one download, and Muro
            // keeps only the one this card stands for, so the two sizes are
            // far apart. Each is said for what it is.
            let size = store.isApplePictureDownloaded(item)
                ? formatSize(item.sizeBytes)
                : L("%@ download", formatSize(item.sizeBytes))
            return L("Still picture · %@×%@ · %@", item.width, item.height, size)
        }
        // A day and night live wallpaper downloads both of its videos, so
        // the size is both together, the same the download counts up to.
        let size = item.isDayNight ? store.dayNightSize(of: item) : item.sizeBytes
        let line = "\(item.width)×\(item.height) · \(formatSize(size)) · \(formatDuration(item.duration))"
        // Its picture still shows, so say why nothing moves.
        return store.missingVideo(item) != nil ? L("Video file missing · %@", line) : line
    }

    /// A video that will not fill a screen well, said before it is set.
    ///
    /// A wallpaper always fills the whole screen, so a vertical video is
    /// zoomed until its width fits, which crops most of it, and a small one is
    /// stretched and looks soft. Nothing said so (full check, 2026-10-01).
    /// Muro's own wallpapers are all wide and at least 1080p, so in practice
    /// this speaks about the person's own videos and pictures.
    private func fitWarning(_ item: WallpaperItem) -> String? {
        guard item.width > 0, item.height > 0 else { return nil }
        if item.height > item.width {
            // A tall picture of the person's own is cut the same way.
            return item.isStatic
                ? L("Vertical picture · zoomed in to fill the screen")
                : L("Vertical video · zoomed in to fill the screen")
        }
        if item.width < 1920 { return L("Low resolution · may look soft on the screen") }
        return nil
    }

    private var backButton: some View {
        Button {
            store.previewItem = nil
        } label: {
            barIcon("chevron.left")
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
    }

    /// `opticalYOffset` nudges glyphs whose visual weight sits off the
    /// font-metric center (e.g. share's arrow) so they look centered.
    private func barIcon(_ systemName: String, opticalYOffset: CGFloat = 0) -> some View {
        ZStack {
            Circle().fill(barInk.opacity(0.08))
            Circle().strokeBorder(Color.muroRim.opacity(0.14), lineWidth: 1)
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(barInk)
                .offset(y: opticalYOffset)
        }
        .frame(width: 40, height: 40)
    }

    private func engineSettingsButton(folder: URL) -> some View {
        Button { showEngineSettings.toggle() } label: { barIcon("slider.horizontal.3") }
            .buttonStyle(.plain)
            .help(L("Wallpaper Settings"))
            .accessibilityLabel(L("Wallpaper Settings"))
            .anchoredCard(isPresented: $showEngineSettings, width: WallpaperEnginePanel.width, align: .center) {
                WallpaperEnginePanel(settings: engineSettings, folder: folder)
            }
            // It opens over the wallpaper, like Set Wallpaper's.
            .environment(\.muroRegularGlass, true)
    }

    // MARK: - Smooth / Efficient toggle

    private func fpsToggle(_ item: WallpaperItem) -> some View {
        HStack(spacing: 2) {
            fpsSegment("\(standardFrameRate(item.fps))", mode: "smooth", hint: L("Higher CPU"), item: item)
            fpsSegment("30", mode: "efficient", hint: L("Lower CPU"), item: item)
        }
        .padding(3)
        .background(Capsule().fill(barInk.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.14), lineWidth: 1))
    }

    private func fpsSegment(_ label: String, mode: String, hint: String, item: WallpaperItem) -> some View {
        let selected = store.previewMode == mode
        return Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(selected ? barOnInk : barInk.opacity(0.7))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background { if selected { Capsule().fill(barInk) } }
            .contentShape(Capsule())
            .onTapGesture { store.setPreviewMode(mode, for: item) }
            .help(L("%@ fps · %@", label, hint))
    }

    // MARK: - Pause after (per wallpaper)

    /// The per wallpaper half of issue #3: one wallpaper can settle after ten
    /// seconds while everything else keeps playing. It shows the value in
    /// force either way, and says when that value is coming from Settings.
    private func pauseAfterPill(_ item: WallpaperItem) -> some View {
        let value = store.effectivePauseAfter(for: item)
        let overridden = store.hasPauseAfterOverride(item)
        // Shorter than the list in Settings on purpose: this menu opens over
        // the wallpaper itself, and any other time is one step away under
        // Custom. 0 is Never pause.
        let choices = [0, 10, 30, 60, 300, 3600]
        // Centred on the pill: it sits in the middle of the bottom bar, so a
        // menu hanging off either edge of it looks like a mistake.
        return GlassDropdown(width: 190, arrowEdge: .top, align: .center, options: {
            [MenuOption(title: L("Use setting (%@)", SettingsView.pauseAfterLabel(store.pauseAfterSeconds)),
                        checked: !overridden) {
                store.setPauseAfter(nil, for: item)
            }, .divider]
            + choices.map { seconds in
                MenuOption(
                    title: seconds == 0 ? L("Never pause") : durationLabel(seconds),
                    checked: overridden && value == seconds
                ) { store.setPauseAfter(seconds == 0 ? -1 : seconds, for: item) }
            }
            // The list stops at an hour. Anything else this wallpaper wants
            // is set here, the same way Settings does it. Custom carries the
            // tick whenever the time is not one of the list's, which includes
            // a 2 or 15 minute time picked before the list was shortened.
            + [.divider, MenuOption(
                title: L("Custom"),
                checked: overridden && value > 0 && !choices.contains(value)
            ) { customPauseAfter = true }]
        }) {
            HStack(spacing: 6) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(overridden ? Color.muroAccent : barInk.opacity(0.75))
                Text(value == 0 ? L("Off") : durationLabel(value))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(overridden ? Color.muroAccent : barInk)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(barInk.opacity(0.08)))
            .overlay(Capsule().strokeBorder(
                overridden ? Color.muroAccent.opacity(0.4) : barInk.opacity(0.14),
                lineWidth: 1
            ))
        }
        .anchoredCard(isPresented: $customPauseAfter, width: 300, align: .center) {
            CustomDurationPicker(seconds: Binding(
                get: { max(10, store.effectivePauseAfter(for: item)) },
                set: { store.setPauseAfter($0, for: item) }
            )) { customPauseAfter = false }
        }
        // The menu and the card open over the playing wallpaper too.
        .environment(\.muroRegularGlass, true)
        .help(L("Pause after: how long this wallpaper moves before holding on a frame"))
    }

    // MARK: - Download / Set Wallpaper

    @ViewBuilder private func setButton(_ item: WallpaperItem) -> some View {
        if AppleAerials.isMacOSOnly(item.id) {
            macOSSetButton(item)
        } else if showDisplayPopover, store.colorFamily(of: item.id) != nil, !item.isDownloaded {
            // The panel is open and a colour dot moved the page to a colour
            // not downloaded yet. The button is held at its width while the
            // panel is open, and Download with Preview, or a download's
            // progress, do not fit it: squeezed in, their words broke onto a
            // line per letter and the whole bar grew tall (owner, 2026-11-27).
            // It keeps Set Wallpaper's box instead; the card that was clicked
            // shows the download in full.
            if let progress = store.downloads[item.id] {
                downloadingFace(progress)
            } else {
                capsuleButton(L("Set Wallpaper"), systemName: nil) {
                    showDisplayPopover.toggle()
                }
            }
        } else if showDisplayPopover, item.isDayNight, let progress = store.downloads[item.id] {
            // The other one of a pair coming down while the panel is open:
            // in Set Wallpaper's own box, as for a colour.
            downloadingFace(progress)
        } else if let progress = store.downloads[item.id] {
            HStack(spacing: 10) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(barInk)
                    .frame(width: 70)
                Text(L("%@% of %@", Int(progress * 100), formatSize(downloadSize(item))))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(barInk.opacity(0.8))
                    .monospacedDigit()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Capsule().fill(barInk.opacity(0.14)))
        } else if !item.isDownloaded {
            // Preview and Download are ONE action wearing two words — both
            // pull the master. "Preview" is the smaller ask, and once someone
            // has seen the 4K they apply it; the deliberately soft p720
            // behind these buttons is what creates that appetite. Labels stay
            // plain (owner, 2026-07-19): the size already sits in the
            // subtitle, and the progress capsule shows "% of NN MB".
            HStack(spacing: 10) {
                glassButton(L("Download"), systemName: "arrow.down") {
                    store.download(item)
                }
                capsuleButton(L("Preview"), systemName: "play.fill") {
                    store.download(item)
                }
            }
        } else if store.generating.contains(item.id) {
            Text(L("Preparing 30 fps…"))
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                // Smaller, never cut short, when the open panel holds the
                // button at Set Wallpaper's width.
                .minimumScaleFactor(0.6)
                .foregroundStyle(barInk.opacity(0.75))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Capsule().fill(barInk.opacity(0.14)))
        } else if store.applyingLockScreen {
            settingFace
        } else if store.appliedFullLabel(for: item.id) != nil {
            // Applied anywhere at all, the same rule as the pictures macOS
            // shows below. This asked whether it was applied on every display
            // of the tab the panel was last left on, so after a lock screen
            // or All apply on one display it went on saying Set Wallpaper
            // while the Home chip said Applied (full check, 2026-10-01). Both
            // buttons open the same panel; only the words differ.
            Button {
                showDisplayPopover.toggle()   // re-target / change display
            } label: {
                appliedFace
            }
            .buttonStyle(.plain)
        } else {
            capsuleButton(L("Set Wallpaper"), systemName: nil) {
                showDisplayPopover.toggle()
            }
        }
    }

    /// What Download fetches: both videos of a day and night live wallpaper.
    private func downloadSize(_ item: WallpaperItem) -> Int64 {
        item.isDayNight ? store.dayNightSize(of: item) : item.sizeBytes
    }

    /// Apple's pictures and the ones macOS draws. There is no download step
    /// of their own: Set Wallpaper fetches a picture from Apple when it is
    /// needed and hands it to macOS, and the same panel as every other
    /// wallpaper chooses where.
    @ViewBuilder private func macOSSetButton(_ item: WallpaperItem) -> some View {
        if let progress = store.downloads[item.id] {
            HStack(spacing: 10) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(barInk)
                    .frame(width: 70)
                Text(L("%@% of %@", Int(progress * 100), formatSize(item.sizeBytes)))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(barInk.opacity(0.8))
                    .monospacedDigit()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Capsule().fill(barInk.opacity(0.14)))
        } else if store.applyingLockScreen {
            settingFace
        } else if store.appliedFullLabel(for: item.id) != nil {
            Button {
                showDisplayPopover.toggle()
            } label: {
                appliedFace
            }
            .buttonStyle(.plain)
        } else if item.id.hasPrefix(AppleAerials.picturePrefix), !store.isApplePictureDownloaded(item) {
            // Download fetches the full picture from Apple. Set Wallpaper does
            // the same by itself when it has to (owner, 2026-09-30).
            HStack(spacing: 10) {
                glassButton(L("Download"), systemName: "arrow.down") {
                    store.downloadApplePictureNow(item)
                }
                capsuleButton(L("Set Wallpaper"), systemName: nil) {
                    showDisplayPopover.toggle()
                }
            }
        } else if item.isStatic, !store.isStaticDownloaded(item) {
            // A static wallpaper the same way: Download fetches the picture,
            // Set Wallpaper fetches it by itself when it has to.
            HStack(spacing: 10) {
                glassButton(L("Download"), systemName: "arrow.down") {
                    store.downloadStaticNow(item)
                }
                capsuleButton(L("Set Wallpaper"), systemName: nil) {
                    showDisplayPopover.toggle()
                }
            }
        } else {
            capsuleButton(L("Set Wallpaper"), systemName: nil) {
                showDisplayPopover.toggle()
            }
        }
    }

    /// While Apple's side is being set. One short word for every place: it
    /// said "Setting lock screen..." while the screen saver was being set, and
    /// a longer name for each place did not fit the box (owner, 2026-10-05).
    /// The hidden "Set Wallpaper" keeps it exactly that button's size.
    private var settingFace: some View {
        ZStack {
            Text(L("Set Wallpaper"))
                .font(.system(size: 13, weight: .semibold))
                .hidden()
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(barInk)
                Text(L("Setting…"))
                    .font(.system(size: 13, weight: .semibold))
            }
        }
        .fixedSize()
        .foregroundStyle(barInk.opacity(0.82))
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Capsule().fill(barInk.opacity(0.12)))
    }

    /// A colour downloading while the panel is open: a ring and how far it
    /// is, in Set Wallpaper's own box, so the held button never changes size
    /// (see `setButton`).
    private func downloadingFace(_ progress: Double) -> some View {
        ZStack {
            Text(L("Set Wallpaper"))
                .font(.system(size: 13, weight: .semibold))
                .hidden()
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(barInk.opacity(0.25), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: min(max(progress, 0), 1))
                        .stroke(barInk, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 13, height: 13)
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
        }
        .fixedSize()
        .foregroundStyle(barInk.opacity(0.82))
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Capsule().fill(barInk.opacity(0.12)))
    }

    /// Applied anywhere at all. Just "Applied", in the same box as Set
    /// Wallpaper (owner, 2026-10-05: keep the old size, it does not need to
    /// say where); the panel this opens shows where it is, with a green dot.
    private var appliedFace: some View {
        ZStack {
            Text(L("Set Wallpaper"))
                .font(.system(size: 13, weight: .semibold))
                .hidden()
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                Text(L("Applied"))
                    .font(.system(size: 13, weight: .semibold))
            }
        }
        .fixedSize()
        .foregroundStyle(barGreen)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Capsule().fill(barInk.opacity(0.12)))
        .overlay(Capsule().strokeBorder(barGreen.opacity(0.4), lineWidth: 1))
    }

    private func capsuleButton(_ title: String, systemName: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 11, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(barOnInk)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(Capsule().fill(barInk))
        }
        .buttonStyle(.plain)
    }

    /// Secondary capsule, same shape as the primary but glass instead of
    /// solid white — for the quieter twin of a two-button pair.
    private func glassButton(_ title: String, systemName: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 11, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(barInk)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(Capsule().fill(barInk.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.2), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct SetButtonWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Choose display popover

/// Anchored above the Set Wallpaper button. Clicking "All" or a display
/// card is what actually applies the wallpaper; displays already showing
/// it get a green dot. Works with any number of connected displays.
struct ChooseDisplayPopover: View {
    /// Every button in this popover is exactly this size: the cards in the
    /// grid, a lone display's card, and the screen saver's All Screens card.
    /// They used to be three different widths, and an applied card grew taller
    /// than an unapplied one because a Remove pill is bigger than a line of
    /// grey text, so the whole popover moved when you applied a wallpaper
    /// (owner, 2026-09-10: "all the display buttons have to be the same size,
    /// 100% the same size").
    static let cardWidth: CGFloat = 148
    static let cardHeight: CGFloat = 88
    static let cardGap: CGFloat = 10
    /// Two cards across is what sets the card's width, and the tab row has to
    /// fit inside the same space. Measured with the real font at 11.5
    /// semibold: the four labels are 288pt of text and padding at 11, plus
    /// three gaps, against the 310pt these cards leave. See the tab row.
    static let pillPadding: CGFloat = 11
    static let pillGap: CGFloat = 3

    /// The size the four place names are set in: the largest of three at which
    /// all four fit the card on one line each. Some languages have long words
    /// for these ("Рабочий стол", "スクリーンセーバ"), and a long word gets a
    /// smaller font, never cut short and never wrapped (owner's rule).
    static var pillFontSize: CGFloat {
        let room: CGFloat = 340 - 15 * 2 - pillGap * 3
        for size: CGFloat in [11.5, 10.5, 9.5] {
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let width = ApplySurface.allCases.reduce(CGFloat(0)) { total, surface in
                total + (surface.title as NSString).size(withAttributes: [.font: font]).width
                    + pillPadding * 2
            }
            if width <= room { return size }
        }
        return 9.5
    }
    /// One animation for the whole popover, so the tab pill, the crossfade and
    /// a card turning green all move together instead of at three speeds.
    static let ease = Animation.spring(response: 0.34, dampingFraction: 0.86)

    @EnvironmentObject var store: AppStore
    /// The wallpaper the panel opened for.
    private let opened: WallpaperItem
    @Namespace private var surfaceNS
    /// The last card a live wallpaper with colours was set from. A colour not
    /// downloaded yet is downloaded first, which takes a while, and then a
    /// lock screen or screen saver takes a few seconds more; that card says
    /// so where the click was (owner, 2026-11-27: "I don't know whether it's
    /// applying or not").
    @State private var working: Working?

    private struct Working: Equatable {
        let id: String
        let target: ApplyTarget
        let surface: ApplySurface
    }

    /// What a card is busy with, said in place of its second line.
    private enum CardBusy {
        case downloading(Double)
        case setting
    }

    init(item: WallpaperItem) {
        opened = item
    }

    /// The wallpaper the panel is for now, read fresh each time. The window
    /// keeps the panel it was first given, so a colour dot (in the panel or on
    /// the page) changing the page's wallpaper would otherwise leave the panel
    /// on the colour it opened with (design, 2026-11-27).
    private var item: WallpaperItem {
        if let id = store.previewItem?.id, id != opened.id,
           HostedColors.familyID(of: id) == HostedColors.familyID(of: opened.id),
           let now = store.item(id: id) {
            return now
        }
        return opened
    }
    /// Shown when someone on macOS 14 or 15 picks Lockscreen or Both. The
    /// pills used to be simply disabled with a small "26+" badge, which says
    /// there is a rule without ever saying what it is.
    @State private var showLockRequirement = false
    /// Shown when someone picks anywhere but the desktop for an interactive
    /// wallpaper, which can only react where there is a pointer.
    @State private var showDesktopOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A live wallpaper with colours: its dots, so the next place can
            // get another colour without closing this (design, 2026-11-27).
            if store.colorFamily(of: item.id) != nil {
                ColorPanelRow(item: item)
            }
            // A day and night live wallpaper: both go up, and which shows
            // now (owner, 2026-12-16).
            if item.isDayNight, store.dayNightPair(of: item.id) != nil {
                DayNightPanelRow()
            }
            // No Spacers. A `Spacer` carries a default minimum length of its
            // own, and two of them plus the extra gaps added 22pt to a row
            // that had 13pt of room, which is what wrapped "Lockscreen" onto
            // two lines. The row centres itself against the card's width
            // instead, and every label is pinned to one line so this can never
            // be a silent wrap again.
            HStack(spacing: Self.pillGap) {
                ForEach(ApplySurface.allCases, id: \.self) { surface in
                    surfacePill(surface)
                }
            }
            .frame(maxWidth: .infinity)
            // The chooser stays laid out underneath so it keeps defining the
            // width and height. The popover must never resize: it is anchored
            // at the bottom, so a change of height moves the top edge and the
            // whole card appears to jump (owner, 2026-07-20).
            ZStack {
                chooser
                    .opacity(showLockRequirement || showDesktopOnly ? 0 : 1)
                    .allowsHitTesting(!showLockRequirement && !showDesktopOnly)
                if showDesktopOnly {
                    desktopOnlyCard.transition(.opacity)
                } else if showLockRequirement {
                    lockRequirementCard.transition(.opacity)
                }
            }
        }
        .padding(15)
        // No background of its own: `anchoredCard` draws it on the same glass
        // as every dropdown, with the same corner radius.
        .frame(maxWidth: .infinity, alignment: .leading)
        // Done once the place is set, so a later lock screen change from
        // anywhere else never shows on this card.
        .onChange(of: store.applyingLockScreen) { _, applying in
            if !applying, let working, store.downloads[working.id] == nil { self.working = nil }
        }
    }

    /// What the lock screen actually needs, said plainly, in the app's own
    /// voice rather than as an error.
    private var lockRequirementCard: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle().fill(Color.muroAccent.opacity(0.14))
                Image(systemName: "lock.display")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.muroAccent)
            }
            .frame(width: 40, height: 40)

            Text(L("This needs macOS 26"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.muroInk)

            Text(L("The lock screen and the screen saver use a part of macOS that arrived in macOS 26. This Mac runs %@, so Muro can set your desktop but not those.", Self.osLabel))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                withAnimation(Self.ease) { showLockRequirement = false }
            } label: {
                Text(L("Set my desktop instead"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.muroInk.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.2), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    /// Why an interactive wallpaper has only the desktop, in the same voice.
    private var desktopOnlyCard: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle().fill(Color.muroInk.opacity(0.10))
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.muroInk)
            }
            .frame(width: 40, height: 40)

            Text(L("Desktop only"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.muroInk)

            Text(L("An interactive wallpaper moves with your pointer and your Mac's sound. The lock screen and the screen saver have neither, so it plays on the desktop."))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                withAnimation(Self.ease) { showDesktopOnly = false }
            } label: {
                Text(L("Set my desktop instead"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.muroInk.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.2), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    /// "macOS 15.6", from the running system rather than a guess.
    private static var osLabel: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.patchVersion > 0
            ? "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
            : "macOS \(v.majorVersion).\(v.minorVersion)"
    }

    private var chooser: some View {
        let isScreenSaver = store.applySurface == .screensaver
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                // The screen saver is one setting for the whole Mac, so there
                // is no display to choose. Saying so is better than a picker
                // whose choice does not matter, and better than hiding the
                // card people are used to clicking.
                Text(isScreenSaver ? L("Every display") : L("Choose display"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
                Spacer()
                if store.displays.count > 1, !isScreenSaver { allPill }
            }
            // The per-display chooser stays laid out underneath on the screen
            // saver tab as well, so it goes on defining the height. The popover
            // is anchored at its bottom edge, so a tab shorter than the others
            // would move the top edge and the whole card would jump on every
            // switch (owner, 2026-07-20).
            ZStack {
                displayChooser
                    .opacity(isScreenSaver ? 0 : 1)
                    .allowsHitTesting(!isScreenSaver)
                if isScreenSaver { screenSaverCard.transition(.opacity) }
            }
            .animation(Self.ease, value: isScreenSaver)
            .animation(Self.ease, value: store.currentAppliedID)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One card per connected display, for the surfaces that can really be set
    /// per display.
    ///
    /// Rows of two, each row centred on the card, rather than a two column
    /// grid. A grid stretches its columns to whatever width it is given, which
    /// is what made a lone display's card a different size from a pair of
    /// them, and it leaves an odd last card hard against the left edge. Rows
    /// of fixed cards look the same at one display, at two, and at three,
    /// where the popover simply grows a row taller.
    private var displayRows: [[DisplayInfo]] {
        stride(from: 0, to: store.displays.count, by: 2).map { start in
            Array(store.displays[start..<min(start + 2, store.displays.count)])
        }
    }

    private var displayChooser: some View {
        VStack(spacing: Self.cardGap) {
            ForEach(Array(displayRows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: Self.cardGap) {
                    ForEach(row) { display in
                        displayCard(display)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// One card, never one per screen.
    ///
    /// A screen saver is a single setting for the whole Mac. macOS keeps it in
    /// `AllSpacesAndDisplays`, a node that carries no display name at all, and
    /// Apple's own settings have no per-display screen saver picker either.
    /// `LockScreenService.storeTargetKey` already forces every screen saver
    /// apply to "all", so a card per display was offering a choice that does
    /// not exist: one click lit every card green and gave each its own Remove
    /// button, for a single setting (owner, 2026-09-10).
    @ViewBuilder private var screenSaverCard: some View {
        if item.id.hasPrefix(AppleAerials.picturePrefix) {
            // macOS refuses a still picture as the screen saver (it asks for
            // files a picture record does not have), so there is nothing to
            // apply. Said here rather than offering a card that fails.
            Text(L("macOS can't use a still picture as the screen saver."))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.muroSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.cardWidth * 2 + Self.cardGap, height: Self.cardHeight)
                .frame(maxWidth: .infinity)
        } else {
            screenSaverApplyCard
        }
    }

    private var screenSaverApplyCard: some View {
        let applied = store.isApplied(item, surface: .screensaver, target: .all)
        return Group {
            Button {
                if applied {
                    store.removeWallpaper(item, target: .all, surface: .screensaver)
                } else {
                    apply(.all)
                }
            } label: {
                cardLabel(
                    symbol: "display.2",
                    name: L("All Screens"),
                    sublabel: L("Every display"),
                    applied: applied,
                    otherColor: applied ? nil
                        : store.appliedOtherColor(of: item, surface: .screensaver, target: .all),
                    busy: busy(for: .all)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                applied
                    ? L("Remove %@ from the screen saver", item.title)
                    : L("Apply %@ to the screen saver", item.title)
            )
        }
        .frame(maxWidth: .infinity)
    }

    /// The card chrome both choosers draw.
    ///
    /// The shape belongs to the button's label, not to the button. Hung
    /// outside it, the frame, padding and background drew a card while the
    /// button itself stayed the size of the icon and the name, so most of the
    /// card looked clickable and was not. A `contentShape` outside a button
    /// cannot fix that either: it shapes the view it is attached to, not the
    /// button's own hit region.
    private func cardLabel(
        symbol: String,
        name: String,
        sublabel: String,
        applied: Bool,
        otherColor: ColorMember? = nil,
        busy: CardBusy? = nil
    ) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 21))
                .foregroundStyle(Color.muroInk.opacity(0.9))
            HStack(spacing: 5) {
                if applied {
                    Circle().fill(Color.muroGreen).frame(width: 5, height: 5)
                }
                Text(name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 8)
            if let busy {
                busyLine(busy)
            } else if applied {
                Text(L("Remove"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xFF6B6B))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(hex: 0xFF6B6B).opacity(0.13)))
                    .overlay(Capsule().strokeBorder(Color(hex: 0xFF6B6B).opacity(0.4), lineWidth: 1))
            } else if let otherColor {
                // Another colour of this live wallpaper is here now, and a
                // click puts this one in its place (design, 2026-11-27).
                HStack(spacing: 4) {
                    Circle()
                        .fill(otherColor.color)
                        .overlay(Circle().strokeBorder(Color.muroInk.opacity(0.25), lineWidth: 0.5))
                        .frame(width: 6, height: 6)
                    Text(L("%@ now", otherColor.name))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.muroSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 8)
            } else {
                Text(sublabel)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.muroSecondary)
            }
        }
        // Fixed, not `maxWidth: .infinity` with padding. That is the whole of
        // "the same size": the frame is the card, and what is inside it can
        // change without the card changing.
        .frame(width: Self.cardWidth, height: Self.cardHeight)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(.glassSheen(0.12, 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(
                applied ? Color.muroGreen.opacity(0.55) : Color.muroRim.opacity(0.14),
                lineWidth: applied ? 1.5 : 1
            ))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// A card's download, drawn rather than macOS's own bar (which turns grey
    /// in Muro's never-active windows), or the place being set.
    @ViewBuilder private func busyLine(_ busy: CardBusy) -> some View {
        switch busy {
        case .downloading(let progress):
            HStack(spacing: 5) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.muroInk.opacity(0.15))
                    Capsule()
                        .fill(Color.muroAccent)
                        .frame(width: 40 * min(max(progress, 0), 1))
                }
                .frame(width: 40, height: 4)
                Text(L("%@% of %@", Int(progress * 100),
                       formatSize(item.isDayNight ? store.dayNightSize(of: item) : item.sizeBytes)))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.muroSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
        case .setting:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(L("Setting…"))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.muroSecondary)
                    .lineLimit(1)
            }
        }
    }

    /// Applies without dismissing — people with several displays apply to
    /// them one after another; clicking outside the popover closes it.
    private func apply(_ target: ApplyTarget) {
        // A colour, or a day and night pair, may download first, and the
        // card says so where the click was.
        if store.colorFamily(of: item.id) != nil || item.isDayNight {
            working = Working(id: item.id, target: target, surface: store.applySurface)
        }
        store.setWallpaper(
            item,
            mode: store.previewMode,
            target: target,
            surface: store.applySurface
        )
    }

    /// Whether the card for `target` is the one a colour is being set from,
    /// and what it is waiting for: its download, then a lock screen or screen
    /// saver being set.
    private func busy(for target: ApplyTarget) -> CardBusy? {
        guard let working, working.id == item.id, working.surface == store.applySurface,
              working.target == target || working.target == .all
        else { return nil }
        if let progress = store.downloads[item.id] { return .downloading(progress) }
        if store.applyingLockScreen, working.surface != .desktop { return .setting }
        return nil
    }

    private func surfacePill(_ surface: ApplySurface) -> some View {
        let selected = store.applySurface == surface
        // An interactive wallpaper has the desktop and nothing else.
        let desktopOnly = item.isInteractive && surface != .desktop
        let enabled = (!surface.needsAppleExtension || store.lockScreenAvailable) && !desktopOnly
        // Constant font weight: weight changes used to resize the labels and
        // make "Lockscreen" jump sideways when switching Both → Desktop.
        return Button {
            guard !desktopOnly else {
                withAnimation(Self.ease) {
                    showLockRequirement = false
                    showDesktopOnly = true
                }
                return
            }
            guard enabled else {
                // Not disabled any more. A dead button tells someone their
                // click failed; this tells them what the rule is.
                withAnimation(Self.ease) { showLockRequirement = true }
                return
            }
            withAnimation(Self.ease) {
                showLockRequirement = false
                showDesktopOnly = false
                store.applySurface = surface
            }
        } label: {
            Text(surface.title)
                .font(.system(size: Self.pillFontSize, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(selected ? Color.muroOnPicked : Color.muroInk.opacity(enabled ? 0.8 : 0.3))
                .padding(.horizontal, Self.pillPadding)
                .padding(.vertical, 6)
                .background {
                    if selected {
                        Capsule().fill(Color.muroPicked)
                            .matchedGeometryEffect(id: "surface", in: surfaceNS)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !enabled, !desktopOnly {
                        Text("26+")
                            .font(.system(size: 6.5, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(Color.muroAccent)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.muroAccent.opacity(0.16)))
                            .offset(x: 8, y: -6)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Apply to %@", surface.title))
        .accessibilityValue(selected ? L("Selected") : L("Not selected"))
        .help(enabled || desktopOnly ? "" : L("The lock screen and screen saver require macOS 26 or later"))
    }

    private var allPill: some View {
        let appliedEverywhere = store.isApplied(item, surface: store.applySurface, target: .all)
        return Button {
            if appliedEverywhere {
                store.removeWallpaper(item, target: .all, surface: store.applySurface)
            } else {
                apply(.all)
            }
        } label: {
            Text(appliedEverywhere ? L("Remove all") : L("All displays"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(appliedEverywhere ? Color(hex: 0xFF6B6B) : Color.muroInk)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(Capsule().fill(
                    appliedEverywhere
                        ? Color(hex: 0xFF6B6B).opacity(0.13)
                        : Color.muroInk.opacity(0.12)
                ))
                .overlay(Capsule().strokeBorder(
                    appliedEverywhere
                        ? Color(hex: 0xFF6B6B).opacity(0.4)
                        : Color.muroRim.opacity(0.18),
                    lineWidth: 1
                ))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(appliedEverywhere ? L("Remove from all displays") : L("Apply to all displays"))
    }

    private func displayCard(_ display: DisplayInfo) -> some View {
        let appliedHere = store.isApplied(
            item,
            surface: store.applySurface,
            target: .display(display.id)
        )
        return Button {
            if appliedHere {
                store.removeWallpaper(
                    item,
                    target: .display(display.id),
                    surface: store.applySurface
                )
            } else {
                apply(.display(display.id))
            }
        } label: {
            cardLabel(
                symbol: display.symbolName,
                name: display.displayName,
                sublabel: display.kindLabel,
                applied: appliedHere,
                otherColor: appliedHere ? nil
                    : store.appliedOtherColor(of: item, surface: store.applySurface, target: .display(display.id)),
                busy: busy(for: .display(display.id))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            appliedHere
                ? L("Remove %@ from %@", item.title, display.displayName)
                : L("Apply %@ to %@", item.title, display.displayName)
        )
    }
}

/// The full-screen picture of one of Apple's wallpapers that only macOS
/// shows. Muro keeps one for each on its own server, made once from Apple's
/// original, because Apple ships only small ones (owner, 2026-09-30: previews
/// of a few megabytes, the full picture only on Download). The card's picture
/// shows at once and this one takes over when it has loaded.
struct ApplePreviewPicture: View {
    let item: WallpaperItem
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            ThumbImage(item: item, maxPixels: ImageCache.fullPixels)
            if let picture {
                Image(nsImage: picture)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: picture != nil)
        .task(id: item.id) {
            picture = nil
            guard let assetID = AppleAerials.assetID(fromMuroID: item.id) else { return }
            picture = await ApplePreviews.fullPicture(assetID: assetID)
        }
    }
}


/// What Share sends: the video under the wallpaper's own name.
///
/// The library keeps every video under its id, so Share sent files named like
/// "a9193ba6-eb4b-4937-9de6-62de88071850.mov" (full check, 2026-10-01). This
/// makes a hard link called "<Title>.mov" in Muro's cache folder: the same
/// file on disk, so it costs no space and is made at once. Only the one most
/// recently shown is kept, and the folder is emptied on launch and whenever
/// wallpapers are deleted, because a link would otherwise keep a deleted
/// video's data on disk. Where a link cannot be made, such as a video kept on
/// another drive, Share sends the original file as before.
enum ShareFile {
    static var directory: URL {
        PreviewCache.directory.deletingLastPathComponent().appendingPathComponent("Share", isDirectory: true)
    }

    static func prepare(_ video: URL, title: String) -> URL? {
        clear()
        let manager = FileManager.default
        let name = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              (try? manager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil
        else { return nil }
        let link = directory.appendingPathComponent(name).appendingPathExtension(video.pathExtension)
        guard (try? manager.linkItem(at: video.resolvingSymlinksInPath(), to: link)) != nil else { return nil }
        return link
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// The wallpaper page's bar: Liquid Glass over the video, the way Apple's
/// players float their controls, with a dark wash inside it so the white
/// words read on a bright picture too.
private struct BarSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return content
            .background(shape.fill(Color.black.opacity(0.28)))
            .appleGlass(shape)
    }
}

/// The wallpaper page's bar sits on the playing video, so on Light it takes
/// Dark's colours, the way video controls stay dark in Apple's own players.
/// Every Light and Dark colour is macOS's own and follows this.
private struct OnTheVideo: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, .dark)
    }
}
