import SwiftUI
import AppKit
import Combine
import MuroKit

/// Custom menu bar item + dropdown panel. Replaces MenuBarExtra(.window):
/// on macOS 26+ its system window draws a large glass sheet of its own
/// around the content — the "double panel" look (owner feedback). Here the
/// panel window is fully transparent and the only visible surface is our
/// rounded dark-glass card.
@MainActor
final class StatusBarController: NSObject {
    static private(set) var shared: StatusBarController?

    private var statusItem: NSStatusItem?
    private let panel: NSPanel
    private let container = NSView()
    private let blur = NSVisualEffectView()
    /// macOS 26's own glass panel (an `NSGlassEffectView`), the surface of
    /// Apple's menu bar panels, for Light and Dark. Nil before macOS 26.
    private var glassView: NSView?
    private let hostingView: NSHostingView<MenuBarPanelRoot>
    private let store: AppStore
    private var eventMonitors: [Any] = []
    /// When the panel is open and the status item is clicked, a dismissal
    /// monitor sees that click first and closes the panel; the button's own
    /// action then runs against an already-closed panel and reopens it, so it
    /// never shuts. Anything reopening within this window of a close is that
    /// same click coming back around, and gets ignored.
    private var lastCloseAt: Date = .distantPast
    private let reopenSuppression: TimeInterval = 0.25

    /// The blue dot on the icon while a new version of Muro waits (6.4).
    private let updateDot = UpdateDotView()
    private var updateWatch: AnyCancellable?
    private var dotButtonWatch: NSObjectProtocol?
    private weak var dotButton: NSStatusBarButton?

    init(store: AppStore) {
        self.store = store
        hostingView = FirstMouseHostingView(rootView: MenuBarPanelRoot(store: store))

        panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        container.wantsLayer = true
        container.layer?.cornerRadius = 26
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 1

        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.autoresizingMask = [.width, .height]
        container.addSubview(blur)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 26
            glass.autoresizingMask = [.width, .height]
            glass.isHidden = true
            container.addSubview(glass)
            glassView = glass
        }

        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        panel.contentView = container

        super.init()
        StatusBarController.shared = self
        applyLook()
        NotificationCenter.default.addObserver(
            self, selector: #selector(lookChanged),
            name: .muroAppearanceChanged, object: nil
        )
        syncStatusItemVisibility()
        syncStatusItemIcon()
        NotificationCenter.default.addObserver(
            self, selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification, object: nil
        )
        // The dot comes and goes with an update, and the panel's card changes
        // height between its states, so an open panel is fitted again. Only
        // when the card turns into another one, not on every percent.
        updateWatch = UpdateCenter.shared.$status
            .map { status -> Int in
                switch status {
                case .none: return 0
                case .available: return 1
                case .downloading: return 2
                case .installing: return 3
                case .failed: return 4
                }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncStatusItemIcon()
                    self?.refitPanel()
                }
            }
    }

    // MARK: - The look

    @objc private func lookChanged() {
        Task { @MainActor in self.applyLook() }
    }

    /// The panel is dark on every look (owner, 2026-11-21). Dark's is Muro's
    /// classic panel: the dark heads-up glass with its wash and white edge,
    /// and Muro's own glass rows, in Dark's colours, so its buttons are macOS
    /// blue ("the same default, but the buttons go with blue"). Light's is
    /// macOS 26's Liquid Glass, dark, in Dark's colours. The menus it opens
    /// match. On System, whichever look the Mac is on.
    static var drawsClassicPanel: Bool { !Appearance.shared.isLight }

    /// The panel's AppKit half follows the look: the material behind the
    /// card, and the rim. Always the dark appearance, so macOS's own colours
    /// resolve to Dark's in it on Light too. The SwiftUI half redraws itself.
    private func applyLook() {
        panel.appearance = NSAppearance(named: .darkAqua)
        // Light uses the material macOS gives its own popovers and menu bar
        // panels. Dark keeps the classic, darker heads-up glass.
        blur.material = Self.drawsClassicPanel ? .hudWindow : .popover
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        // On macOS 26, Light sits on Liquid Glass itself, the panel Apple's
        // menu bar items open, with the controls inside it: its own edge
        // light replaces the rim. Dark keeps the blur and the rim.
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            let useGlass = !Self.drawsClassicPanel
            // Regular on Light as well as Dark. The clear glass let the
            // desktop show through and the panel could not be read (owner,
            // 2026-11-21: "go with the whitish liquid"). `muroRegularGlass`
            // below does the same for its controls and menus.
            glass.style = .regular
            blur.isHidden = useGlass
            glass.isHidden = !useGlass
            container.layer?.borderWidth = useGlass ? 0 : 1
            if useGlass {
                if glass.contentView !== hostingView {
                    hostingView.removeFromSuperview()
                    hostingView.frame = glass.bounds
                    glass.contentView = hostingView
                }
            } else if hostingView.superview !== container {
                glass.contentView = nil
                hostingView.frame = container.bounds
                container.addSubview(hostingView)
            }
        }
    }

    // MARK: - Status item

    @objc private func defaultsChanged() {
        Task { @MainActor in
            self.syncStatusItemVisibility()
            self.syncStatusItemIcon()
        }
    }

    /// The icon chosen in Settings, General (6.0). The item is still made with
    /// the default glyph above; this swaps in the chosen one, and again
    /// whenever the choice changes. Any defaults change lands here, so it only
    /// draws when the choice differs from what the item is showing, or the
    /// item is a new one (Show Menu Bar Icon off and on again).
    private var shownIconStyle: MenuBarIconStyle?
    private var shownIconImage: NSImage?
    private var shownDot = false

    private func syncStatusItemIcon() {
        guard let item = statusItem, let button = item.button else { return }
        let style = MenuBarIconStyle.current
        let dot = UpdateCenter.shared.status.wantsAttention
        if style == shownIconStyle, dot == shownDot, let shown = shownIconImage, button.image === shown { return }
        // With the dot, the item is wider by the icon's measured room and the
        // image is too, so the glyph stays exactly where it always is.
        let image = dot ? style.menuBarImage(room: style.updateDotRoom) : style.menuBarImage()
        button.image = image
        item.length = dot ? NSStatusBar.system.thickness + style.updateDotRoom : NSStatusItem.squareLength
        button.toolTip = dot ? L("New update available") : nil
        shownIconStyle = style
        shownIconImage = image
        shownDot = dot
        placeUpdateDot()
    }

    /// Puts the dot on the button, where the measured centre falls on the
    /// glyph the button draws. Again whenever the button changes size: a new
    /// length reaches the button a moment after it is set.
    private func placeUpdateDot() {
        guard shownDot, let style = shownIconStyle, let button = statusItem?.button else {
            updateDot.removeFromSuperview()
            return
        }
        if dotButton !== button {
            if let watch = dotButtonWatch { NotificationCenter.default.removeObserver(watch) }
            button.postsFrameChangedNotifications = true
            dotButtonWatch = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: button, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeUpdateDot() }
            }
            dotButton = button
        }
        if updateDot.superview !== button { button.addSubview(updateDot) }
        let bounds = button.bounds
        let room = style.updateDotRoom
        // The image is centred in the button, so the glyph's box starts the
        // same distance from the left as it does without the room.
        let image = NSRect(x: (bounds.width - (18 + room)) / 2, y: (bounds.height - 18) / 2,
                           width: 18 + room, height: 18)
        let centre = style.updateDotCentre
        let r = MenuBarIconStyle.updateDotRadius
        let y = button.isFlipped ? image.minY + centre.y : image.maxY - centre.y
        let frame = NSRect(x: image.minX + centre.x - r, y: y - r, width: r * 2, height: r * 2)
        updateDot.frame = button.backingAlignedRect(frame, options: .alignAllEdgesNearest)
    }

    private func syncStatusItemVisibility() {
        let show = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if show, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = MuroGlyph.menuBarImage()
            // The icon is only a picture, so VoiceOver needs the app's name.
            item.button?.setAccessibilityLabel("Muro")
            item.button?.target = self
            item.button?.action = #selector(togglePanel)
            statusItem = item
        } else if !show, let item = statusItem {
            closePanel()
            updateDot.removeFromSuperview()
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    // MARK: - Panel

    @objc func togglePanel() {
        if panel.isVisible {
            closePanel()
            return
        }
        guard Date().timeIntervalSince(lastCloseAt) > reopenSuppression else { return }
        openPanel()
    }

    private func openPanel() {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return }
        // Here, not in the SwiftUI view's `onAppear`. The panel's hosting view
        // is built once and this only orders it back on screen, so `onAppear`
        // fires on the very first open and never again: a check made on Monday
        // was still saying "Muro is up to date" on Friday.
        UpdateCenter.shared.clearCheckResult()
        // Same reason: the recents row is told here to start at the newest,
        // and the header which display the panel is opening on, so it shows
        // that display's page.
        NotificationCenter.default.post(
            name: .muroMenuBarPanelOpening,
            object: buttonWindow.screen.flatMap { displayUUID(for: $0) }
        )
        let size = hostingView.fittingSize
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        var x = anchor.midX - size.width / 2
        if let screen = buttonWindow.screen {
            x = min(max(x, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        }
        let y = anchor.minY - 6 - size.height
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        button.highlight(true)
        installEventMonitors()
    }

    /// The card under the live wallpaper changed height while the panel is
    /// open: the same top edge, the new height.
    private func refitPanel() {
        guard panel.isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            let size = self.hostingView.fittingSize
            var frame = self.panel.frame
            guard abs(frame.height - size.height) > 0.5 else { return }
            let top = frame.maxY
            frame.size.height = size.height
            frame.origin.y = top - size.height
            self.panel.setFrame(frame, display: true)
            self.panel.invalidateShadow()
        }
    }

    func closePanel() {
        MenuBarMenuPanel.shared.close()
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        lastCloseAt = Date()
        statusItem?.button?.highlight(false)
        removeEventMonitors()
    }

    // MARK: - Dismissal (click outside / Esc)

    private func installEventMonitors() {
        guard eventMonitors.isEmpty else { return }
        let global = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in self?.closePanel() }
        }
        if let global { eventMonitors.append(global) }

        let local = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.closePanel(); return nil }   // Esc
                return event
            }
            let window = event.window
            let inPanel = window === self.panel
                || (window.map { self.panel.childWindows?.contains($0) ?? false } ?? false)
                // GlassDropdown popovers present in their own popover windows.
                || (window.map { String(describing: type(of: $0)).contains("Popover") } ?? false)
            let onStatusButton = window === self.statusItem?.button?.window
            if window === self.panel { MenuBarMenuPanel.shared.close() }
            if !inPanel && !onStatusButton { self.closePanel() }
            return event
        }
        if let local { eventMonitors.append(local) }
    }

    private func removeEventMonitors() {
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors.removeAll()
    }
}

/// Borderless panels refuse key status by default; the panel and its menus
/// need it so buttons and hover react without activating the app.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

extension Notification.Name {
    /// Posted as the menu bar panel opens. Its view is built once and only
    /// ordered back on screen, so `onAppear` hears the first open and no
    /// other; this hears every one.
    static let muroMenuBarPanelOpening = Notification.Name("MuroMenuBarPanelOpening")
}

/// The panel never activates the app, so without this the first click on any
/// control is swallowed by click-through protection.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The SwiftUI content of the dropdown. The dark wash sits between the
/// behind-window blur below and the controls above (same recipe as the
/// Settings window's glass).
struct MenuBarPanelRoot: View {
    @ObservedObject var store: AppStore

    var body: some View {
        MenuBarView()
            .environmentObject(store)
            // Light: macOS's own glass alone, the way Apple's menu bar panels
            // look. Dark keeps the classic dark wash.
            .background(Color.muroShade.opacity(StatusBarController.drawsClassicPanel ? 0.25 : 0))
            .environment(\.muroRegularGlass, true)
            .environment(\.muroClassicGlass, StatusBarController.drawsClassicPanel)
            .muroColorScheme()
            // Dark on every look, Light included (see `drawsClassicPanel`).
            .environment(\.muroColorSchemeOverride, .dark)
    }
}


/// A menu opened from the menu bar panel, in a transparent window of its own.
///
/// These used to be `NSPopover`s, and a popover paints its own background in
/// the window frame's draw pass, above anything SwiftUI hands it and out of
/// reach of `presentationBackground(.clear)`. So every menu in the panel sat
/// on a second, larger, lighter glass sheet (owner, 2026-08-24). Inside the
/// main window that was solved by drawing menus as an overlay (`menuHost`),
/// but the panel is a small window clipped to its own corner radius, so a menu
/// has to leave it.
///
/// This is that overlay as a window: borderless, transparent, no chrome of its
/// own, and a child of the panel so a click inside it is not read as a click
/// outside the panel.
@MainActor
final class MenuBarMenuPanel {
    static let shared = MenuBarMenuPanel()

    /// Transparent margin around the card. It used to be 22, so the card's own
    /// shadow had room instead of being clipped flush against the window edge.
    /// The menus of this panel no longer cast one, and the margin cost more
    /// than it gave: this is a child window ordered above the panel, so the
    /// margin reached back up over the very control that opened the menu.
    ///
    /// Every line of placement below is written in terms of the card, not the
    /// window, so this can be changed without moving anything on screen.
    private static let pad: CGFloat = 0

    private var panel: NSPanel?

    /// Which control the open menu belongs to, and which one the last closed
    /// menu belonged to.
    ///
    /// `StatusBarController`'s local event monitor sees a click anywhere in the
    /// panel before the clicked control's own action runs, and closes any open
    /// menu. So pressing the control that opened a menu closed it and then
    /// reopened it within the one click, and a menu could never be shut the way
    /// it was opened (owner, 2026-09-11). A reopen by the same control this soon
    /// after its own close is that single click coming back around. A different
    /// control is somebody moving from one menu to the next, and still opens
    /// straight away.
    private var openedBy: AnyHashable?
    private var lastClosedBy: AnyHashable?
    private var lastCloseAt: Date = .distantPast
    private static let reopenSuppression: TimeInterval = 0.25

    func show(
        options: [MenuOption], width: CGFloat, anchor: NSRect,
        parent: NSWindow?, owner: AnyHashable? = nil
    ) {
        show(width: width, anchor: anchor, parent: parent, owner: owner) {
            GlassMenuList(width: width, options: options, shadow: false) {
                MenuBarMenuPanel.shared.close()
            }
        }
    }

    func show<Content: View>(
        width: CGFloat,
        anchor: NSRect,
        parent: NSWindow?,
        owner: AnyHashable? = nil,
        @ViewBuilder content: () -> Content
    ) {
        if let owner, let lastClosedBy, owner == lastClosedBy,
           Date().timeIntervalSince(lastCloseAt) < Self.reopenSuppression {
            // That close was this click. Let it stay closed, and let the next
            // press open it again.
            self.lastClosedBy = nil
            return
        }
        close()
        let body = content()
            .frame(width: width)
            .padding(Self.pad)
            // Like the panel: dark on every look, the classic card on Dark.
            .environment(\.muroRegularGlass, true)
            .environment(\.muroClassicGlass, StatusBarController.drawsClassicPanel)
            .muroColorScheme()
            .environment(\.muroColorSchemeOverride, .dark)

        let hosting = FirstMouseHostingView(rootView: body)
        let size = hosting.fittingSize
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The card draws its own shadow; a window shadow as well would trace
        // the transparent rectangle around it.
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        // Dark on every look, like the panel it opens from.
        panel.appearance = NSAppearance(named: .darkAqua)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        // Under the control with their right edges in line, since these
        // controls sit at the right of their row and the menu is wider than
        // they are.
        var x = anchor.maxX - size.width + Self.pad
        var y = anchor.minY - 6 + Self.pad - size.height
        if let screen = parent?.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            x = min(max(x, visible.minX + 8 - Self.pad), visible.maxX - size.width + Self.pad - 8)
            // No room below: flip it above the control rather than off screen.
            if y + Self.pad < visible.minY + 8 { y = anchor.maxY + 6 - Self.pad }
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        parent?.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        openedBy = owner
    }

    func close() {
        guard let panel else { return }
        lastClosedBy = openedBy
        lastCloseAt = Date()
        openedBy = nil
        let parent = panel.parent
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
        // Hand key status back, or Esc stops closing the panel behind it.
        if let parent, parent.isVisible { parent.makeKey() }
    }

    var isOpen: Bool { panel != nil }
}

/// The blue dot on the menu bar icon while a new version of Muro waits for
/// Update. The accent colour, as macOS gives it, so it follows the Mac's own
/// accent like every other blue in Muro. It never takes a click.
private final class UpdateDotView: NSView {
    private var accentWatch: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // A new accent colour chosen in System Settings.
        accentWatch = NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        layer?.cornerRadius = bounds.width / 2
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layer?.cornerRadius = newSize.width / 2
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
