import AppKit

/// The menu bar's light or dark look, and why Muro has to let macOS look at
/// the desktop picture again.
///
/// macOS picks each screen's menu bar look, white or dark text, from the
/// desktop picture underneath, and it only looks at that picture while it can
/// see it. Muro's window is opaque and covers it, so when the picture changed
/// under it the menu bar kept the look of the picture macOS saw last: a dark
/// live wallpaper with dark text on a white haze over it, or white text over a
/// bright one. Locking and unlocking put it right, because the lock screen
/// shows the picture, and so did quitting Muro. What is inside a window does
/// not count: a desktop-level window showing pure white for six seconds did
/// not change the look (2026-12-16).
///
/// The picture underneath is always a still of the same live wallpaper
/// (`DesktopStillService` in the app), so letting it through for a moment, at
/// an opacity nobody can see, is enough: macOS looks again and the menu bar
/// gets the look that matches what is on screen. Measured on the owner's Mac:
/// it switches within half a second.
public enum MenuBarLook {
    /// The wallpaper extension posts this (a Darwin notification) each time it
    /// draws the desktop picture: a new still, a surface macOS built again, a
    /// playlist step. Written out again in the extension, which does not link
    /// MuroKit.
    public static let extensionDrewPicture = "com.mrrockysl.muro.wallpaper.desktop-drawn"

    /// Posted in the app when it sets the desktop picture through macOS
    /// itself, where there is no extension to say when it is drawn.
    public static let pictureChanged = Notification.Name("com.mrrockysl.muro.desktop-picture-changed")

    /// After the extension says it drew the picture.
    static let afterExtensionDrew: [TimeInterval] = [0.3]
    /// After the app hands macOS a picture: macOS draws it in its own time,
    /// so it is looked at twice.
    static let afterMacOSWasHanded: [TimeInterval] = [1.5, 4]

    /// How long a window lets the picture through.
    static let seeThroughSeconds: TimeInterval = 1
}

/// One wallpaper window's way of letting macOS see the picture under it.
final class SeeThrough {
    private weak var window: NSWindow?
    private var scheduled: [DispatchWorkItem] = []
    private var restore: DispatchWorkItem?

    init(_ window: NSWindow) {
        self.window = window
    }

    /// Lets the picture through once after each delay, and drops any that
    /// were waiting.
    func run(after delays: [TimeInterval]) {
        scheduled.forEach { $0.cancel() }
        scheduled = delays.map { delay in
            let work = DispatchWorkItem { [weak self] in self?.open() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    private func open() {
        guard let window, window.isVisible else { return }
        if restore == nil {
            // Still fading in, and so already see-through.
            guard window.alphaValue == 1 else { return }
            // 99% covers the picture to the eye. It is no longer covering it
            // completely, and that is what makes macOS look.
            window.alphaValue = 0.99
        }
        restore?.cancel()
        let back = DispatchWorkItem { [weak self] in
            self?.restore = nil
            self?.window?.alphaValue = 1
        }
        restore = back
        DispatchQueue.main.asyncAfter(deadline: .now() + MenuBarLook.seeThroughSeconds, execute: back)
    }

    /// The window is going away. Nothing more is let through.
    func cancel() {
        scheduled.forEach { $0.cancel() }
        scheduled = []
        guard let restore else { return }
        restore.cancel()
        self.restore = nil
        window?.alphaValue = 1
    }
}
