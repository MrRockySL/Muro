import SwiftUI
import MuroKit

// Muro 3.0 building blocks. Every surface in the redesigned Library is one of
// these, so the tabs, the import bubble, the cards and the two editor sheets
// cannot drift apart the way the 2.0 versions did.

// MARK: - The plus glyph

/// A plus that is centred because of how it is built, not because of a fudge
/// factor.
///
/// `Image(systemName: "plus")` looks wrong at this size, and the reason is not
/// the drawing: an SF Symbol is laid out as text, so its box carries the font's
/// ascender and descender, and centring that box leaves the ink sitting high.
/// The old code papered over it with a hand-tuned `offset(y: 0.5)` that was
/// still visibly off. Two capsules in a `ZStack` share one centre by
/// definition, keep proper round caps at any weight, and let the stroke scale
/// with the button instead of with a font size.
struct PlusGlyph: View {
    /// Length of each arm.
    var span: CGFloat
    var thickness: CGFloat
    var colour: Color = Color.muroInk

    var body: some View {
        ZStack {
            Capsule(style: .continuous).frame(width: span, height: thickness)
            Capsule(style: .continuous).frame(width: thickness, height: span)
        }
        .foregroundStyle(colour)
        .frame(width: span, height: span)
    }
}

// MARK: - The glass bubble

/// The surface every round glass control in the app is made of: the Library's
/// import "+", the New Playlist and New Automation cards, and the four
/// controls in the top bar.
///
/// It lives in one place so every round glass control in the app is the same
/// one, and the callers only supply what goes in the middle.
struct BubbleSurface: ViewModifier {
    var size: CGFloat
    var hovering = false
    var pressed = false
    /// A control that is currently on (search, while the field is open). It
    /// reads like a permanent hover with an accent rim, rather than a
    /// different kind of button.
    var active = false
    var tint: Color = .muroAccent

    @Environment(\.muroOnMedia) private var onMedia

    /// A toolbar button the way macOS 26 draws one in Calendar or Finder, a
    /// disc of liquid glass with no light or rim of its own. On (search open)
    /// it holds the soft grey of a selected toolbar item; under the pointer it
    /// lightens a little.
    func body(content: Content) -> some View {
        let wash = onMedia ? Color.white.opacity(active ? 0.24 : (hovering ? 0.1 : 0))
            : (active ? Color.sysFill : Color.sysLabel.opacity(hovering ? 0.05 : 0))
        return content
            .frame(width: size, height: size)
            .background { Circle().fill(wash) }
            .appleGlass(Circle(), interactive: true)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .animation(.easeOut(duration: 0.2), value: active)
    }
}

extension View {
    func bubbleSurface(
        size: CGFloat,
        hovering: Bool = false,
        pressed: Bool = false,
        active: Bool = false,
        tint: Color = .muroAccent
    ) -> some View {
        modifier(BubbleSurface(size: size, hovering: hovering, pressed: pressed, active: active, tint: tint))
    }
}

/// The liquid-glass "+" shared by the import drop zone, New Playlist, New
/// Automation and the top bar. It replaces the flat accent-tinted circle and,
/// with it, the dashed borders those surfaces used to advertise themselves
/// with.
struct PlusBubble: View {
    var size: CGFloat = 56
    var hovering = false
    var pressed = false

    var body: some View {
        PlusGlyph(span: size * 0.36, thickness: size * 0.054, colour: .muroAccent)
            .shadow(color: Color.muroGlow.opacity(0.55), radius: hovering ? 5 : 3)
            .bubbleSurface(size: size, hovering: hovering, pressed: pressed)
    }
}

/// The press half of a bubble. A `ButtonStyle` is what reads the real press
/// state: tracking it with a gesture of our own would fight the button for the
/// same clicks, and a `@State` written from a gesture cannot know about a
/// press that ends outside the control.
struct BubbleButtonStyle: ButtonStyle {
    var size: CGFloat
    var hovering: Bool
    var active: Bool
    var tint: Color = .muroAccent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .bubbleSurface(
                size: size,
                hovering: hovering,
                pressed: configuration.isPressed,
                active: active,
                tint: tint
            )
            .contentShape(Circle())
    }
}

/// A top-bar control: the import bubble's glass and springs with a symbol in
/// the middle instead of the plus.
///
/// White, not accent. The Library's "+" is accent because it is the one thing
/// on that page asking to be pressed; a row of four accent bubbles in the top
/// bar just turns the corner of the window blue, and it fought the white nav
/// pill next to it (owner, 2026-08-24).
struct GlassBubbleButton: View {
    var systemName: String
    var size: CGFloat = 42
    /// Glyph size as a share of the bubble. Symbols carry their own optical
    /// weight, so a magnifier and a gear do not want the same number.
    var glyphScale: CGFloat = 0.40
    var weight: Font.Weight = .semibold
    var tint: Color = .white
    /// On, as opposed to merely hovered.
    var active = false
    /// The gear turns a little under the pointer. Nothing else does.
    var turns = false
    /// An accent dot on the shoulder of the bubble. One thing in the app uses
    /// it: What's New, when there is a newer Muro to install.
    var badged = false
    var help: String?
    var action: () -> Void

    @State private var hovering = false

    @Environment(\.muroOnMedia) private var onMedia

    /// White is "the app's own glyph colour", which since 6.0 is the look's
    /// ink: dark on the light look, unless the bubble sits over a playing
    /// wallpaper. Any other tint is a real colour and stays.
    private var glyph: Color {
        if onMedia { return .white }
        return tint == .white ? Color.muroInk : tint
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * glyphScale, weight: weight))
                .foregroundStyle(glyph)
                .rotationEffect(.degrees(turns && hovering ? 40 : 0))
                .animation(.spring(response: 0.34, dampingFraction: 0.7), value: hovering)
        }
        .buttonStyle(BubbleButtonStyle(size: size, hovering: hovering, active: active, tint: tint))
        .overlay(alignment: .topTrailing) {
            // Drawn over the bubble rather than inside the label, so the dot
            // is not dimmed and scaled by the press state with the glyph.
            //
            // Built only while it is wanted. It used to be built always and
            // hidden with `opacity(0)`, and a hidden view still animates: the
            // dot's breath ran forever on all four top-bar bubbles, on every
            // display refresh, for as long as Muro was running. An invisible
            // animation is still a full SwiftUI render pass, and with the
            // gallery closed it was the only thing keeping the main thread
            // awake at all. The `if` is what stops it.
            ZStack {
                if badged {
                    NotificationDot(size: size * 0.235)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .offset(x: size * 0.04, y: -size * 0.04)
            .animation(.spring(response: 0.4, dampingFraction: 0.62), value: badged)
            .allowsHitTesting(false)
        }
        .onHover { hovering = $0 }
        // `.help("")` still arms a tooltip, and an empty one flashing under
        // the pointer is worse than none.
        .modifier(OptionalHelp(text: help))
    }
}

/// The unread dot. Accent fill, dark ring so it reads against both the glass
/// bubble and whatever wallpaper is playing behind it, and a slow breath so it
/// catches the eye once without ever becoming the loudest thing on screen.
struct NotificationDot: View {
    var size: CGFloat = 10

    @State private var breathing = false

    var body: some View {
        Circle()
            .fill(Color.muroAccent)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: size * 0.16))
            .background { glow }
            .scaleEffect(breathing ? 1.06 : 1)
            .animation(breathing ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true) : .linear(duration: 0), value: breathing)
            // Only while the gallery can be seen. The dot waits there until the
            // update is installed, and its breath draws the whole window again
            // on every display refresh, closed or covered too. It is stopped
            // with an animation of no length, because one that repeats forever
            // keeps going when it is only replaced by none.
            //
            // Asked when the dot appears as well: an update found while the
            // gallery is already hidden adds it with no change to hear about.
            .onAppear { breathing = isSeen(mainWindow) }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
                guard let window = note.object as? NSWindow, window.title == MuroWindow.gallery else { return }
                breathing = isSeen(window)
            }
            .onChange(of: Appearance.shared.reducesMotion) { breathing = isSeen(mainWindow) }
    }

    private func isSeen(_ window: NSWindow?) -> Bool {
        // With Reduce Motion the dot is there and does not breathe.
        guard let window, !Appearance.shared.reducesMotion else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    /// The same glow the dot always had, as its own layer instead of a
    /// `shadow(radius:)` whose radius moved.
    ///
    /// A shadow is drawn by blurring the shape into an image, so a radius that
    /// animates throws that image away and blurs it again on every frame. Here
    /// the blur is fixed and only opacity and scale move, which are handed to
    /// the compositor and cost nothing to redraw. Same picture, and it no
    /// longer re-rasterises sixty times a second.
    private var glow: some View {
        Circle()
            .fill(Color.muroAccent.opacity(0.85))
            .frame(width: size, height: size)
            .blur(radius: size * 0.45)
            .scaleEffect(breathing ? 1.75 : 1.25)
            .opacity(breathing ? 1 : 0.6)
    }
}

private struct OptionalHelp: ViewModifier {
    var text: String?

    @ViewBuilder func body(content: Content) -> some View {
        if let text, !text.isEmpty { content.help(text) } else { content }
    }
}

// MARK: - Chips

/// A small glass chip. The playlist and automation cards use these instead of
/// one run-on meta sentence, so the three facts can be read separately.
struct MetaChip: View {
    var systemImage: String?
    var text: String
    var tint: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle((tint ?? Color.muroInk).opacity(tint == nil ? 0.75 : 1))
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint ?? Color.muroInk.opacity(0.82))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill((tint ?? Color.muroInk).opacity(tint == nil ? 0.07 : 0.15)))
        .overlay(Capsule().strokeBorder((tint ?? Color.muroInk).opacity(tint == nil ? 0.11 : 0.3), lineWidth: 1))
    }
}

/// The green "PLAYING" marker on a running playlist or automation. A card
/// says where it is playing too: "PLAYING ON DESKTOP".
struct PlayingChip: View {
    var text = L("PLAYING")

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color.muroGreen).frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
        }
        .padding(.leading, 9)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.42)))
        .overlay(Capsule().strokeBorder(Color.muroGreen.opacity(0.5), lineWidth: 1))
        // Where it plays is the point of the chip, so a long name beside it
        // is what gets shortened, never this.
        .fixedSize()
    }
}

// MARK: - Play control

/// The round play/pause on a card: a glass bubble that fills solid white while
/// its schedule is the one running.
struct GlassPlayButton: View {
    var playing: Bool
    var enabled: Bool = true
    var diameter: CGFloat = 46
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: diameter * 0.28, weight: .semibold))
                .foregroundStyle(playing ? Color.muroOnPicked : Color.muroInk)
                // The play triangle's ink sits left of its box; nudging it
                // back is what makes it look centred in a circle.
                .offset(x: playing ? 0 : 1)
                .frame(width: diameter, height: diameter)
                .background(
                    Circle().fill(playing ? AnyShapeStyle(Color.muroPicked) : AnyShapeStyle(LinearGradient.glassSheen(0.16, 0.06)))
                )
                .overlay {
                    if !playing { Circle().strokeBorder(Color.muroRim.opacity(0.2), lineWidth: 1) }
                }
                .shadow(color: Color.muroControlShadow.opacity(0.32), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: - Segmented glass bar

/// One option in a `PillSegments` bar.
struct PillOption: Identifiable, Equatable {
    var id: String
    var label: String
    var systemImage: String?
    /// Shown as a small pill after the label, for the library tab counts.
    var count: Int?

    init(_ id: String, _ label: String, systemImage: String? = nil, count: Int? = nil) {
        self.id = id
        self.label = label
        self.systemImage = systemImage
        self.count = count
    }
}

/// Where each segment sits, so the travelling pill can be drawn once at the
/// right place instead of being handed between segments.
private struct SegmentFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The big glass segmented control: library tabs, the playlist interval, the
/// Timer/Clock switch.
///
/// The white pill is ONE view positioned from the measured frame of the
/// selected segment, not a `matchedGeometryEffect` handed from one segment to
/// the next. That effect re-derives its geometry from whichever segment is
/// currently the source, so any relayout mid-flight (a tab count changing from
/// 8 to 9, a label re-rendering at a new weight) restarts the interpolation
/// and the pill visibly shakes. Measuring once and moving one shape cannot do
/// that.
struct PillSegments: View {
    var options: [PillOption]
    /// A choice of value (an interval, Timer or Clock, a unit) rather than a
    /// way between pages. On Light and Dark it is then drawn as macOS draws a
    /// form's segmented picker: a flat track with the chosen one in the
    /// accent. A bar between pages is Liquid Glass with a soft grey pill.
    var picker: Bool = false
    @Binding var selection: String
    var height: CGFloat = 38
    var labelSize: CGFloat = 13
    var horizontalPadding: CGFloat = 18
    /// The narrowest a segment may get. Explore's categories tighten their
    /// padding when the row is crowded, and a short word ("All") would then
    /// get a pill taller than it is wide. Zero, the default, leaves every
    /// segment exactly as wide as its words and padding make it.
    var minSegmentWidth: CGFloat = 0
    /// Where each segment sits inside this bar, for anyone who needs to hang
    /// something off one of them. The playlist editor anchors its custom
    /// interval card under the "Custom" segment with it, so the card opens
    /// where the thing that opened it is rather than at the left edge of the
    /// whole control.
    var onSegmentFrames: (([String: CGRect]) -> Void)? = nil

    @State private var frames: [String: CGRect] = [:]

    /// None with Reduce Motion: the pill is then simply on the new segment.
    private static var travel: Animation? {
        Appearance.shared.reducesMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .padding(5)
        .background(alignment: .topLeading) { pill }
        .modifier(SegmentsTrack(picker: picker))
        .coordinateSpace(name: "segments")
        .onPreferenceChange(SegmentFrames.self) { value in
            frames = value
            onSegmentFrames?(value)
        }
    }

    @ViewBuilder private var pill: some View {
        if let rect = frames[selection], rect.width > 0 {
            Capsule()
                .fill(picker ? Color.muroPicked : Color.muroNavSelected)
                .shadow(color: Color.muroControlShadow.opacity(0.35), radius: 4, x: 0, y: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .animation(Self.travel, value: selection)
                .animation(nil, value: rect.width)
        }
    }

    /// Words on the selected pill.
    private var onPill: Color { picker ? Color.muroOnPicked : Color.muroOnNavSelected }

    @ViewBuilder private func segment(_ option: PillOption) -> some View {
        let on = selection == option.id
        HStack(spacing: option.count == nil ? 7 : 8) {
            if let symbol = option.systemImage {
                Image(systemName: symbol)
                    .font(.system(size: labelSize * 0.85, weight: .medium))
                    .foregroundStyle(on ? onPill : Color.muroInk.opacity(0.7))
            }
            Text(option.label)
                // Without this "Every 15 min" wrapped onto two lines and the
                // segment grew taller than the bar it sits in.
                .font(.system(size: labelSize, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(on ? onPill : Color.muroInk.opacity(0.78))
            if let count = option.count {
                Text("\(count)")
                    .font(.system(size: labelSize * 0.81, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(on ? onPill.opacity(0.55) : Color.muroCaption)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    // A fixed width, so a count going from 9 to 10 cannot
                    // resize the segment the pill is sitting on.
                    .frame(minWidth: 22)
                    .background(
                        Capsule().fill(on ? onPill.opacity(0.10) : Color.muroCaption.opacity(0.16))
                    )
            }
        }
        .padding(.horizontal, horizontalPadding)
        .modifier(SegmentFloor(width: minSegmentWidth))
        .frame(height: height)
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: SegmentFrames.self,
                    value: [option.id: geo.frame(in: .named("segments"))]
                )
            }
        }
        .contentShape(Capsule())
        // No "already selected, do nothing" guard. A segment can stand for
        // something that opens rather than something that is set, and the
        // playlist editor's "Custom" is exactly that: tapping it again has to
        // bring the picker back.
        .onTapGesture { selection = option.id }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selection = option.id }
    }
}


/// `PillSegments.minSegmentWidth`. Left off entirely at zero: a `minWidth`
/// frame is not nothing even at zero, it lets a squeezed segment shrink to
/// what it is offered, and every other bar is built on that never happening.
private struct SegmentFloor: ViewModifier {
    let width: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        if width > 0 {
            content.frame(minWidth: width)
        } else {
            content
        }
    }
}

/// A `PillSegments` bar still wider than its row after it has tightened as far
/// as it goes: Explore's categories in Spanish and Russian (owner, 2026-12-09).
/// It scrolls sideways as the old bar did, and now it shows that it does: an
/// end with segments past it fades out, and an arrow at each end, the round
/// glass ones Home's rows page with, brings the next ones in.
///
/// macOS 15 and later, which say how far a scroll view is scrolled. On macOS
/// 14 the row keeps the plain sideways scroll it always had.
@available(macOS 15.0, *)
struct ScrollingPillSegments: View {
    var options: [PillOption]
    @Binding var selection: String
    var height: CGFloat = 38
    var labelSize: CGFloat = 13
    var horizontalPadding: CGFloat = 18
    var minSegmentWidth: CGFloat = 0

    /// Which ends have segments past them: the only part of the scroll that
    /// is drawn, set only when it changes, so scrolling does not redraw the
    /// bar on every frame. It starts at the leading end, and this bar is only
    /// ever built because the segments did not fit, so there is more after.
    @State private var hidden = HiddenSides(before: false, after: true)
    /// Where everything is right now, read when an arrow is pressed. A class,
    /// so the scroll keeps it current without redrawing anything.
    @State private var place = Place()

    /// How far in from an end the bar fades out while there is more past it.
    private static let fade: CGFloat = 28
    /// The room around the bar for the glass's own edge light.
    private static let inset: CGFloat = 2

    var body: some View {
        ScrollViewReader { proxy in
            HStack(spacing: 10) {
                arrow("chevron.left", enabled: hidden.before) { page(forward: false, proxy) }
                ScrollView(.horizontal, showsIndicators: false) {
                    PillSegments(
                        options: options,
                        selection: $selection,
                        height: height,
                        labelSize: labelSize,
                        horizontalPadding: horizontalPadding,
                        minSegmentWidth: minSegmentWidth,
                        onSegmentFrames: { place.segments = $0 }
                    )
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 3)
                }
                .onScrollGeometryChange(for: Span.self) { geometry in
                    let span = Span(
                        start: geometry.visibleRect.minX,
                        width: geometry.visibleRect.width,
                        length: geometry.contentSize.width
                    )
                    // Kept here as well as below: the action runs only on a
                    // change, and an arrow pressed before the first scroll
                    // still has to know how wide everything is.
                    place.span = span
                    return span
                } action: { _, span in
                    place.span = span
                    let now = HiddenSides(
                        before: span.start > 0.5,
                        after: span.start + span.width < span.length - 0.5
                    )
                    if now != hidden { hidden = now }
                }
                .mask { fadeMask }
                .onChange(of: selection) { _, id in reveal(id, proxy) }
                arrow("chevron.right", enabled: hidden.after) { page(forward: true, proxy) }
            }
        }
    }

    /// Fades the bar out at an end with more of it past the edge, and only
    /// there, so the bar's own round ends stay whole when they show.
    private var fadeMask: some View {
        HStack(spacing: 0) {
            edge(fading: hidden.before, leading: true)
            Rectangle()
            edge(fading: hidden.after, leading: false)
        }
    }

    private func edge(fading: Bool, leading: Bool) -> some View {
        ZStack {
            LinearGradient(
                colors: [.clear, .black],
                startPoint: leading ? .leading : .trailing,
                endPoint: leading ? .trailing : .leading
            )
            Rectangle().opacity(fading ? 0 : 1)
        }
        .frame(width: Self.fade)
        .animation(.easeOut(duration: 0.2), value: fading)
    }

    /// The same round glass arrow as Home's rows, dimmed at the end it points to.
    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        GlassBubbleButton(systemName: symbol, size: 34, glyphScale: 0.33, action: action)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .animation(.easeOut(duration: 0.2), value: enabled)
    }

    /// One page along: the first segment cut off at that end comes in whole,
    /// just clear of the fade, and the ones before it move out.
    private func page(forward: Bool, _ proxy: ScrollViewProxy) {
        let span = place.span
        let ids = options.map(\.id)
        let target = forward
            ? ids.first { id in place.segments[id].map { Self.inset + $0.maxX > span.start + span.width + 0.5 } ?? false }
            : ids.last { id in place.segments[id].map { Self.inset + $0.minX < span.start - 0.5 } ?? false }
        guard let target else { return }
        scroll(to: target, leading: forward, proxy)
    }

    /// A segment picked while partly out of sight, or under a fade, comes in whole.
    private func reveal(_ id: String, _ proxy: ScrollViewProxy) {
        guard let frame = place.segments[id] else { return }
        let span = place.span
        let minX = Self.inset + frame.minX
        let maxX = Self.inset + frame.maxX
        if maxX > span.start + span.width - (hidden.after ? Self.fade : 0) + 0.5 {
            scroll(to: id, leading: false, proxy)
        } else if minX < span.start + (hidden.before ? Self.fade : 0) - 0.5 {
            scroll(to: id, leading: true, proxy)
        }
    }

    /// Brings a segment to just inside the fade at the leading or the trailing
    /// end. `scrollTo` lines up the same unit point of the segment and of the
    /// scroll view, so with a point x of both, the segment's leading edge ends
    /// up x * (visible width - segment width) in from the scroll view's.
    private func scroll(to id: String, leading: Bool, _ proxy: ScrollViewProxy) {
        guard let frame = place.segments[id] else { return }
        let room = place.span.width - frame.width
        let edge = leading ? Self.fade : place.span.width - Self.fade - frame.width
        let x = room > 0 ? min(max(edge / room, 0), 1) : (leading ? 0 : 1)
        withAnimation(Appearance.shared.reducesMotion ? nil : .muroPage) { proxy.scrollTo(id, anchor: UnitPoint(x: x, y: 0.5)) }
    }

    private struct HiddenSides: Equatable {
        var before: Bool
        var after: Bool
    }

    /// The scroll, in the bar's own points: how far along the visible part
    /// starts, how wide it is, and how long the whole bar is.
    private struct Span: Equatable {
        var start: CGFloat = 0
        var width: CGFloat = 0
        var length: CGFloat = 0
    }

    private final class Place {
        var segments: [String: CGRect] = [:]
        var span = Span()
    }
}

/// The track under a `PillSegments` bar: Liquid Glass for a bar between
/// pages, the flat 8% track of a macOS form picker for a value.
private struct SegmentsTrack: ViewModifier {
    var picker: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if picker {
            content.background(Capsule().fill(Color.sysControlFill))
        } else {
            content.appleGlass(Capsule())
        }
    }
}

// MARK: - Window chrome

/// Takes away the sheet AppKit paints behind a sheet or a popover.
///
/// `presentationBackground(.clear)` is supposed to do this and does not, at
/// least not here: a lighter rounded panel kept showing through wherever our
/// own card curved away from it, which is why every menu and both editors had
/// a halo around their corners. The reason is that the chrome is not part of
/// the presented content at all. It is drawn by the window's frame view, a
/// level above anything SwiftUI hands us, so no modifier on the content can
/// reach it.
///
/// This reaches it: clear the window itself, then hide everything in the frame
/// view that is not our content view. For a popover that is the material sheet
/// and the little arrow; for a sheet it is the background panel. Our own views
/// live inside the content view and are never touched, which matters because
/// some of them are `NSVisualEffectView`s of their own.
struct ClearWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? Probe)?.strip()
    }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            strip()
            // A popover finishes assembling its frame view after the content
            // is installed, so a second pass on the next turn of the run loop
            // catches what the first one could not see.
            DispatchQueue.main.async { [weak self] in self?.strip() }
        }

        func strip() {
            guard let window else { return }
            window.backgroundColor = .clear
            window.isOpaque = false
            guard let content = window.contentView, let frame = content.superview else { return }
            frame.wantsLayer = true
            frame.layer?.backgroundColor = NSColor.clear.cgColor
            for sibling in frame.subviews where sibling !== content {
                sibling.isHidden = true
            }
        }
    }
}

// MARK: - Sheet surface

/// The background of the two editor sheets: the same coloured glass as a page,
/// with the rounded corner the old flat `Color.muroBG` sheets never had.
struct SheetSurface: ViewModifier {
    var cornerRadius: CGFloat = 28

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape
                    .fill(
                        LinearGradient(
                            colors: [Color.muroSheetTop, Color.muroSheetBottom],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .overlay(
                        RadialGradient(
                            gradient: Gradient(colors: [
                                Color.muroGlow.opacity(0.16 * Appearance.shared.palette.wash), Color.muroGlow.opacity(0)
                            ]),
                            center: UnitPoint(x: 0.12, y: -0.06), startRadius: 0, endRadius: 480
                        )
                        .clipShape(shape)
                    )
                    .overlay(shape.strokeBorder(Color.muroInk.opacity(0.12), lineWidth: 1))
            }
            // Sheets are their own window on macOS, so the rounded corners
            // only show once the window's own background is out of the way.
            .background(ClearWindowChrome())
            .presentationBackground(.clear)
            .muroColorScheme()
    }
}

extension View {
    func sheetSurface(cornerRadius: CGFloat = 28) -> some View {
        modifier(SheetSurface(cornerRadius: cornerRadius))
    }

    /// The close button every sheet carries in its top right corner.
    func glassCircleChrome(diameter: CGFloat = 32) -> some View {
        self
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(.glassSheen(0.13, 0.05)))
            .overlay(Circle().strokeBorder(Color.muroRim.opacity(0.16), lineWidth: 1))
    }
}

// MARK: - Sheet chrome

/// Title and close button. Both editor sheets open with this, so they are
/// recognisably the same kind of surface.
struct SheetHeader: View {
    var title: String
    var onClose: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.muroInk)
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.muroInk.opacity(0.85))
                    .glassCircleChrome()
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }
}

/// The small accent caps that head a section inside a sheet.
struct SectionLabel: View {
    var text: String
    var trailing: String?

    init(_ text: String, trailing: String? = nil) {
        self.text = text
        self.trailing = trailing
    }

    var body: some View {
        HStack {
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(1.3)
                .foregroundStyle(Color.muroCaption)
            if let trailing {
                Spacer()
                Text(trailing)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
            }
        }
    }
}

/// A named field. The label lives inside the box, so renaming reads as one
/// object rather than a caption floating above a control.
struct GlassTextField: View {
    var label: String
    var placeholder: String
    @Binding var text: String
    /// Said inside the field rather than under it, so nothing below moves when
    /// it appears and nothing has to be left empty for it while it is absent.
    var problem: String?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 8.5, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(problem == nil ? Color.muroCaption : Color.muroWarn)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
            }
            if let problem {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text(problem)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.muroWarn)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.muroWarn.opacity(0.14)))
                .overlay(Capsule().strokeBorder(Color.muroWarn.opacity(0.32), lineWidth: 1))
                .transition(.muroMoving(.opacity.combined(with: .scale(scale: 0.94))))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(height: 50)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(.glassSheen(0.085, 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    problem == nil ? Color.muroRim.opacity(0.13) : Color.muroWarn.opacity(0.5),
                    lineWidth: 1
                )
        )
        .animation(.easeOut(duration: 0.16), value: problem)
    }
}

/// One wallpaper in a picker grid, shared by both editors.
struct PickerTile: View {
    @EnvironmentObject var store: AppStore
    let item: WallpaperItem
    var selected: Bool
    var titleSize: CGFloat = 11
    /// In the playlist, but its files are not on this Mac: dimmed, and said.
    var notHere = false
    var action: () -> Void

    var body: some View {
        // A Button, not an onTapGesture. These tiles sit inside a scroller
        // that is itself inside a sheet full of drag gestures, and a bare tap
        // recogniser is the first thing to lose that argument.
        Button(action: action) { tile }
            .buttonStyle(.plain)
    }

    private var tile: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(ThumbImage(item: item, maxPixels: 480).saturation(notHere ? 0.75 : 1).opacity(notHere ? 0.5 : 1))
            .overlay(
                LinearGradient(
                    colors: [.clear, .black.opacity(0.72)],
                    startPoint: .center, endPoint: .bottom
                )
            )
            .overlay { if selected { Color.muroAccent.opacity(0.14) } }
            .overlay(alignment: .bottomLeading) {
                // Every colour of a live wallpaper has the same title, so its
                // colour is named under it, as on the Library's cards (owner,
                // 2026-11-27).
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let colour = store.colorMember(for: item.id) {
                        ColorNameLine(member: colour, size: titleSize - 1.5)
                            .foregroundStyle(.white.opacity(0.8))
                    } else if item.isDayNight {
                        // The pair as one: a step plays the one for the hour.
                        DayNightPairLine(size: titleSize - 1.5)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    if notHere {
                        Text(L("Not on this Mac"))
                            .font(.system(size: titleSize - 1.5, weight: .medium))
                            .foregroundStyle(Color(nsColor: .systemOrange))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .padding(9)
            }
            .overlay(alignment: .topTrailing) {
                SelectionTick(isSelected: selected, size: 21).padding(7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        selected ? Color.muroAccent.opacity(0.85) : Color.muroRim.opacity(0.09),
                        lineWidth: selected ? 1.6 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 13))
    }
}

/// The fixed bar at the bottom of a sheet: what you are about to make on the
/// left, what to press on the right.
struct SheetFooter<Info: View, Actions: View>: View {
    @ViewBuilder var info: Info
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) { info }
            Spacer(minLength: 12)
            actions
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.muroInk.opacity(0.035))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.muroInk.opacity(0.09)).frame(height: 1)
        }
    }
}

struct PrimaryPill: View {
    var title: String
    var enabled: Bool = true
    /// False while something in front of the sheet owns Return, such as a
    /// Custom number card: Return there used to save and close the whole
    /// editor and throw the typed number away (full check, 2026-10-01).
    var returnKeyEnabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.muroOnPrimary)
                .padding(.horizontal, 22)
                .frame(height: 38)
                .background(Capsule().fill(Color.muroPrimary))
                .shadow(color: Color.muroControlShadow.opacity(0.4), radius: 6, y: 3)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .keyboardShortcut(returnKeyEnabled ? .defaultAction : nil)
    }
}

struct GhostPill: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.muroInk.opacity(0.9))
                .padding(.horizontal, 20)
                .frame(height: 38)
                .background(Capsule().fill(.glassSheen(0.11, 0.05)))
                .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct DangerPill: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.muroDanger)
                .padding(.horizontal, 18)
                .frame(height: 38)
                .background(Capsule().fill(Color.muroDanger.opacity(0.13)))
                .overlay(Capsule().strokeBorder(Color.muroDanger.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// The switch in Settings, drawn by hand.
///
/// macOS 26 draws its own switch grey in a window that is not the active one,
/// and Muro's windows never are: with no Dock icon Muro is never the active
/// app, so every switch read as off (2026-11-20). So it is drawn here, to the
/// measure of macOS 26's own: a 54 by 24 track, a 31 by 20 pill knob, the
/// accent when on, the 10% fill when off.
struct MuroSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        MuroSwitch(isOn: configuration.isOn) { configuration.isOn.toggle() }
    }
}

private struct MuroSwitch: View {
    var isOn: Bool
    var toggle: () -> Void

    var body: some View {
        Capsule()
            .fill(isOn ? Color.muroSwitch : Color.sysFill)
            .frame(width: 54, height: 24)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(Color.white)
                    .frame(width: 31, height: 20)
                    .shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5)
                    .padding(.horizontal, 2)
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: isOn)
            .contentShape(Capsule())
            .onTapGesture(perform: toggle)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isOn ? L("On") : L("Off"))
            .accessibilityAction { toggle() }
    }
}

/// A switch drawn by hand. The stock `Toggle` drags AppKit's own blue and its
/// light-mode chrome into a dark sheet.
struct MiniSwitch: View {
    var on: Bool

    var body: some View {
        Capsule()
            .fill(on ? Color.muroAccent : Color.sysFill)
            .frame(width: 34, height: 20)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 15, height: 15)
                    .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
                    .padding(.horizontal, 2.5)
            }
    }
}

extension View {
    /// Soft fades at both ends of a scroll area, so content dissolves instead
    /// of being sliced off at the clip edge.
    ///
    /// `sparingTrailing` leaves a strip that wide on the right out of the
    /// fades, for a scroll bar running down that edge.
    @ViewBuilder
    func scrollFade(top: CGFloat = 22, bottom: CGFloat = 0, sparingTrailing: CGFloat = 0) -> some View {
        if top <= 0 && bottom <= 0 {
            // No mask at all rather than a mask that happens to be opaque: a
            // mask costs an offscreen pass and dims anything drawn inside it.
            self
        } else if sparingTrailing > 0 {
            mask(
                HStack(spacing: 0) {
                    scrollFadeColumn(top: top, bottom: bottom)
                    Color.black.frame(width: sparingTrailing)
                }
            )
        } else {
            mask(scrollFadeColumn(top: top, bottom: bottom))
        }
    }
}

/// The mask of `scrollFade`: the two fades, opaque between them.
@ViewBuilder
private func scrollFadeColumn(top: CGFloat, bottom: CGFloat) -> some View {
    VStack(spacing: 0) {
        if top > 0 {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: top)
        }
        Color.black
        if bottom > 0 {
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: bottom)
        }
    }
}

// MARK: - Scrolling

private struct TrayCornerKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The corner radius of the `GlassTray` a view sits in, 0 outside one.
    var muroTrayCorner: CGFloat {
        get { self[TrayCornerKey.self] }
        set { self[TrayCornerKey.self] = newValue }
    }
}

/// A vertical scroll view with soft fades at its ends and Apple's own scroll
/// bar, the one Music and the App Store have (owner, 2026-11-23; Muro drew a
/// thin bar of its own here before).
///
/// The bar follows System Settings > Appearance > Show scroll bars, as it does
/// everywhere else on the Mac: with a trackpad it shows while scrolling and can
/// be grabbed and dragged, and with a mouse plugged in, or the setting on
/// Always, it is the wider bar that stays. It flashes once when the view
/// appears, which is how a Mac says there is more below.
///
/// Two things keep it looking like the system's own. The fades are a mask,
/// and a mask over the whole view would fade the bar with the content just as
/// it reached the end of its travel, so the bar's strip is left out of them.
/// And in a tray the bar stops above the tray's rounded corner, which would
/// otherwise slice its end off at the bottom of the scroll.
///
/// The content is always as wide as the whole view, whether the bar shows or
/// not. The wide bar takes 17 points of the page, and cards keep their shape,
/// so a page made narrower by it is also a little lower. One that fitted with
/// the bar and not without it made the bar come and go for ever inside a
/// single frame, and macOS closed Muro (6.3 and 6.4, with a mouse plugged in:
/// Select in a Library of four, whose height slides past that spot). The bar
/// lies in the page's right margin instead, so whatever is put in here keeps
/// more than those 17 points free at its sides. Every page does, and its cards
/// end where the row above them ends, with either bar.
struct GlassScrollView<Content: View>: View {
    var fadeTop: CGFloat = 0
    var fadeBottom: CGFloat = 0
    @ViewBuilder var content: Content

    @Environment(\.muroTrayCorner) private var trayCorner

    var body: some View {
        GeometryReader { page in
            ScrollView(.vertical) {
                content
                    .frame(width: page.size.width)
                    // As wide as the bar leaves it, so the page never scrolls
                    // sideways: only the margin runs on under the bar.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            // A continuous corner of radius r is 0.63 r tall 2 pt in from the
            // edge, where the bar's knob runs. nil leaves the system's margin.
            .contentMargins(.bottom, trayCorner > 0 ? trayCorner * 0.64 : nil, for: .scrollIndicators)
            .scrollIndicatorsFlash(onAppear: true)
            // Wide enough for either bar: the thin one that comes and goes and
            // the wider one that stays.
            .scrollFade(
                top: fadeTop,
                bottom: fadeBottom,
                sparingTrailing: NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            )
        }
    }
}

// MARK: - Popover surface

/// The surface under every dropdown, right-click menu and custom-value picker.
///
/// A macOS popover draws its own background: square-ish corners, a grey sheet
/// and a little arrow pointing at whatever opened it. None of that belongs in
/// this app, and no amount of styling the content hides it, because it sits
/// behind the content. Menus are drawn inside the window instead (see
/// `menuHost`), and this is what they are drawn on.
///
/// Real glass, not a dark card. It used to be a 97% opaque panel with an
/// accent bloom across it, which read as a purple box floating over the page
/// rather than as a pane of the same material as the bar it opened from. Now
/// it is the preview bar's recipe: a blur of whatever is behind it, a black
/// wash heavy enough to keep white text readable over a bright 4K wallpaper,
/// a hairline rim, the top catch-light, and a trace of accent that is a tint
/// rather than a colour wash (owner, 2026-08-24).
struct GlassCard: ViewModifier {
    var cornerRadius: CGFloat = 20
    /// How dark the glass is tinted. Menus open over 4K video, so this and
    /// the base fill below decide whether their text can be read.
    var tint: Double = 0.32
    /// Whether the card casts a shadow.
    ///
    /// It earns its place over the gallery, where a menu opens on top of bright
    /// thumbnails and needs lifting off them. The menu bar panel is the one
    /// place with nothing bright to lift off: the card opens on the panel's own
    /// dark glass, where black on near-black reads as a smear of tint sitting
    /// behind the card rather than as depth (owner, 2026-09-11).
    var shadow: Bool = true

    /// The classic card in the menu bar panel on Dark (see `muroClassicGlass`).
    @Environment(\.muroClassicGlass) private var classic
    private var native: Bool { !classic }

    /// Apple's menus cast a soft shadow, lighter on Light where a dark one
    /// reads as dirt on the white.
    private static var shadowStrength: Double {
        switch Appearance.shared.look {
        case .light: return 0.16
        case .dark: return 0.4
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            // A trace of accent, under the text and over the glass. The old
            // card had this at 10% across a nearly opaque panel, which is
            // what made every menu read as a purple box.
            .background {
                RadialGradient(
                    gradient: Gradient(colors: [
                        Color.muroGlow.opacity(0.07 * Appearance.shared.palette.wash), Color.muroGlow.opacity(0)
                    ]),
                    center: UnitPoint(x: 0.15, y: -0.15), startRadius: 0, endRadius: 240
                )
                .clipShape(shape)
            }
            .modifier(GlassMaterial(shape: shape, tint: native ? 0 : tint))
            // A dark base behind the glass. Two reasons: white text over a
            // bright 4K wallpaper needs it, and the menu bar's menus live in a
            // transparent window of their own, where a material with nothing
            // behind it has nothing to blur. Light and Dark are macOS 26's
            // menus instead: the glass alone, which keeps its words readable
            // by itself.
            // On Light and Dark the glass is Apple's own, which inside a
            // window blurs the page right behind it: menus read as
            // see-through and the page showed through the words. The
            // window's colour under the glass stops that, the way the Apple
            // card does it (owner, 2026-11-21), and a menu that opens over a
            // playing wallpaper needs more of it than a card does.
            .background(shape.fill(
                native ? Color.sysWindow.opacity(0.88) : Color.muroMenuBase.opacity(0.38)
            ))
            .overlay(shape.strokeBorder(
                native ? Color.sysSeparator : Color.muroInk.opacity(0.18), lineWidth: 1
            ))
            // The top edge catch-light, the detail that makes glass read as
            // glass rather than as a lighter rectangle.
            .overlay(alignment: .top) {
                if !native {
                    LinearGradient(
                        colors: [.white.opacity(0), .white.opacity(0.34), .white.opacity(0)],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(height: 1)
                    .padding(.horizontal, cornerRadius * 1.8)
                }
            }
            .shadow(
                color: .black.opacity(shadow ? Self.shadowStrength : 0),
                radius: shadow ? (native ? 16 : 20) : 0, x: 0,
                y: shadow ? (native ? 6 : 10) : 0
            )
            .muroColorScheme()
    }
}

/// Real liquid glass where the system has it, a blurred material where it does
/// not. Written once so every menu, card and picker is made of the same thing.
///
/// The regular glass on Light too, never the clear one: a menu is words over
/// whatever is behind it, and on the clear glass the page behind showed
/// through so plainly that the words were hard to read (owner, 2026-11-21:
/// "the drop-down shows the reflection fully"). Dark's menus were already
/// the regular glass, and he called them perfect.
private struct GlassMaterial: ViewModifier {
    let shape: RoundedRectangle
    let tint: Double

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                tint > 0 ? .regular.tint(Color.muroShade.opacity(tint)) : .regular,
                in: shape
            )
        } else {
            content
                .background(shape.fill(Color.muroShade.opacity(tint)))
                .background(.ultraThinMaterial, in: shape)
        }
    }
}

extension View {
    /// The visual surface only, for a menu drawn inside the window.
    func glassCard(cornerRadius: CGFloat = 16, shadow: Bool = true) -> some View {
        modifier(GlassCard(cornerRadius: cornerRadius, shadow: shadow))
    }
}

/// The body of a custom-value picker: an amount, a unit, and one button that
/// says exactly what it is about to set.
struct CustomValueCard<Unit: View>: View {
    var title: String
    var amount: Binding<Int>
    var applyLabel: String
    /// Must match the width the caller anchors the card at, or the card
    /// floats inside a frame of a different size.
    var width: CGFloat = 272
    @ViewBuilder var unit: Unit
    var apply: () -> Void

    /// What is in the box. Digits only, and no more than five of them, which
    /// covers every unit's ceiling (a day is 86 400 seconds).
    ///
    /// The box used to take any text and keep showing letters, 0 and -5 while
    /// its button quietly said "Set 10 s" (full check, 2026-10-01). Now a
    /// letter or a minus sign never lands, and 0 or an empty box greys the
    /// button out and says what it wants.
    @State private var text = ""
    private static var maxDigits: Int { 5 }

    private var canApply: Bool { amount.wrappedValue > 0 }

    var body: some View {
        // Centred, not left-aligned. The card is a small floating panel with
        // one job, and a title and a field pushed into its left corner left a
        // ragged margin down the right of it (owner, 2026-08-24).
        VStack(alignment: .center, spacing: 14) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.muroInk)
                .frame(maxWidth: .infinity, alignment: .center)
            HStack(spacing: 12) {
                TextField("", text: $text)
                    .onChange(of: text) { _, typed in
                        let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(Self.maxDigits))
                        guard digits == typed else { text = digits; return }
                        let value = Int(digits) ?? 0
                        if amount.wrappedValue != value { amount.wrappedValue = value }
                    }
                    // A value set from outside, such as the picker opening on
                    // the time already chosen.
                    .onChange(of: amount.wrappedValue) { _, value in
                        if (Int(text) ?? 0) != value { text = value > 0 ? String(value) : "" }
                    }
                    .onAppear { text = amount.wrappedValue > 0 ? String(amount.wrappedValue) : "" }
                    // Return sets the number, the same as the button.
                    .onSubmit { if canApply { apply() } }
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .multilineTextAlignment(.center)
                    .frame(width: 56)
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(.glassSheen(0.16, 0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(Color.muroRim.opacity(0.22), lineWidth: 1)
                    )
                unit
            }
            .frame(maxWidth: .infinity, alignment: .center)
            Button(action: apply) {
                Text(canApply ? applyLabel : L("Enter a number"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.muroOnPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(Capsule().fill(Color.muroPrimary))
                    .shadow(color: Color.muroControlShadow.opacity(0.35), radius: 5, y: 3)
            }
            .buttonStyle(.plain)
            .disabled(!canApply)
            .opacity(canApply ? 1 : 0.45)
        }
        .padding(18)
        .frame(width: width)
    }
}

// MARK: - Menus drawn inside the window

/// Menus stopped being popovers.
///
/// A macOS popover paints its own background, and unlike a sheet it does not
/// paint it in a subview that can be hidden: it draws it in the window frame's
/// own draw pass, above anything SwiftUI hands us and out of reach of both
/// `presentationBackground(.clear)` and any AppKit view surgery. Whatever the
/// content looked like, a lighter rounded panel sat behind it, larger than the
/// card and with its own corner radius. The only way to not have it is to not
/// have a popover.
///
/// So a menu is now an overlay inside the window that opened it. Nothing else
/// paints, there is no arrow, the corner radius is ours, and it can be animated
/// like anything else. Each window that can raise a menu installs one host:
/// the main window, the two editor sheets and Settings.
/// Which edge of a menu lines up with the control that opened it.
///
/// A menu is nearly always wider than the control, so this decides which way
/// the extra width goes. Left for a control at the left of its row, right for
/// one at the right (otherwise the menu reaches past the edge of the page),
/// centred for a control in a bar, where either side would look like a
/// mistake.
enum MenuAlign {
    case leading, center, trailing
}

@MainActor
final class MenuPresenter: ObservableObject {
    static let space = "muro.menuHost"

    struct Presentation: Identifiable {
        let id = UUID()
        var anchor: CGRect
        var width: CGFloat
        var align: MenuAlign
        var content: AnyView
    }

    @Published var current: Presentation?

    func show<C: View>(
        anchor: CGRect,
        width: CGFloat,
        align: MenuAlign = .leading,
        @ViewBuilder content: (@escaping () -> Void) -> C
    ) {
        let dismiss: () -> Void = { [weak self] in self?.dismiss() }
        current = Presentation(
            anchor: anchor, width: width, align: align,
            content: AnyView(content(dismiss))
        )
    }

    func dismiss() { current = nil }
}

private struct MenuPresenterKey: EnvironmentKey {
    static let defaultValue: MenuPresenter? = nil
}

extension EnvironmentValues {
    var menuPresenter: MenuPresenter? {
        get { self[MenuPresenterKey.self] }
        set { self[MenuPresenterKey.self] = newValue }
    }
}

/// Reports where its host view sits, so a menu can be anchored to it.
struct AnchorReader: View {
    var onChange: (CGRect) -> Void

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named(MenuPresenter.space))
            Color.clear
                .onAppear { onChange(frame) }
                .onChange(of: frame) { _, new in onChange(new) }
        }
    }
}

private struct MenuSizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct MenuOverlay: View {
    let presentation: MenuPresenter.Presentation
    let container: CGSize
    let dismiss: () -> Void

    @State private var size: CGSize = .zero
    /// Whether the card has been let in. False for the frames before it knows
    /// its own size, which is what keeps the reveal off the screen until
    /// there is somewhere real to reveal it.
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Catches the click that closes the menu without dimming the page.
            //
            // Only once the menu has measured itself. This sheet covers the
            // whole window, so a menu that somehow opened without ever
            // producing a size would leave an invisible pane over everything
            // and the window would look dead to every click.
            Color.black.opacity(0.0001)
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
                .allowsHitTesting(size != .zero)
            presentation.content
                .frame(width: presentation.width)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: MenuSizeKey.self, value: geo.size)
                    }
                )
                .scaleEffect(shown || Appearance.shared.reducesMotion ? 1 : 0.94, anchor: scaleAnchor)
                .opacity(shown ? 1 : 0)
                .offset(x: x, y: y)
                // No insertion transition. The card is inserted at the top
                // left corner, because a view that has not been measured has
                // no size to place it by, and only then does it learn where it
                // belongs. Letting a transition run over those frames is
                // exactly what made it appear to leap into place: the fade and
                // the move were happening at once, and the manual hide that
                // was meant to cover it only made the card snap on partway
                // through. The reveal is driven below instead, one turn after
                // the position is right. Removal still needs a transition,
                // since by then the view is leaving and has no state left.
                .transition(.asymmetric(
                    insertion: .identity,
                    removal: .muroMoving(.opacity.combined(with: .scale(scale: 0.97, anchor: scaleAnchor)))
                ))
        }
        .onPreferenceChange(MenuSizeKey.self) { size = $0 }
        .onChange(of: size) { _, measured in
            guard measured != .zero, !shown else { return }
            // Deliberately here and not in the line above. Setting `size` is
            // what moves the card from the corner to the anchor, and that move
            // must not be animated. `onChange` runs after that update has been
            // committed, so this spring only ever carries the scale and the
            // fade.
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { shown = true }
        }
    }

    /// Below the control by default, above it when there is no room below,
    /// and never off either side.
    /// Below the control, and far enough from it to read as a separate
    /// surface rather than an extension of the control.
    private static let gapBelow: CGFloat = 10
    /// More, when it has to flip above. A control that has no room below it
    /// is nearly always sitting in a bar at the bottom of the window, and the
    /// bar's own padding eats most of the gap: at 6 the menu's bottom corners
    /// ended up behind the bar (owner, 2026-08-24).
    private static let gapAbove: CGFloat = 18

    private var x: CGFloat {
        let ideal: CGFloat
        switch presentation.align {
        case .leading:  ideal = presentation.anchor.minX
        case .center:   ideal = presentation.anchor.midX - size.width / 2
        case .trailing: ideal = presentation.anchor.maxX - size.width
        }
        let limit = max(container.width - size.width - 10, 10)
        return min(max(ideal, 10), limit)
    }

    /// Whether there is no room under the control and the card has to sit
    /// above it instead.
    private var flipsAbove: Bool {
        let below = presentation.anchor.maxY + Self.gapBelow
        let above = presentation.anchor.minY - size.height - Self.gapAbove
        return below + size.height > container.height - 10 && above > 10
    }

    private var y: CGFloat {
        if flipsAbove { return presentation.anchor.minY - size.height - Self.gapAbove }
        let below = presentation.anchor.maxY + Self.gapBelow
        return min(below, max(container.height - size.height - 10, 10))
    }

    /// Grow from the edge nearest the control that opened it, so the card
    /// reads as coming out of that control. Anchored to the top always, a card
    /// that had flipped above grew downward, away from its own control.
    private var scaleAnchor: UnitPoint { flipsAbove ? .bottom : .top }
}

private struct MenuHost: ViewModifier {
    @StateObject private var presenter = MenuPresenter()

    func body(content: Content) -> some View {
        // The geometry reader lives in an overlay, never around the content.
        // A GeometryReader is greedy: it takes all the space offered and pins
        // its child top-leading, so wrapping a fixed-size sheet in one leaves
        // the sheet with no size of its own to give the window.
        content
            .environment(\.menuPresenter, presenter)
            .coordinateSpace(name: MenuPresenter.space)
            .overlay {
                GeometryReader { geo in
                    if let current = presenter.current {
                        MenuOverlay(
                            presentation: current,
                            container: geo.size
                        ) { presenter.dismiss() }
                            // One identity per presentation, and this is load
                            // bearing. Choosing "Custom" inside an open menu
                            // runs `dismiss()` and then the action that opens
                            // the card in the same handler, so `current` goes
                            // menu to card in a single update and never passes
                            // through nil. Without an id of its own the
                            // overlay is then the same view: it keeps the
                            // menu's measured size and its already-revealed
                            // state, so the card appeared at once, laid out
                            // against the menu's geometry, and snapped into
                            // place a frame later. That snap is the jump.
                            .id(current.id)
                    }
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.86), value: presenter.current?.id)
                // With no menu up this layer must be as good as absent. It
                // covers the whole window, and a host that ever took a click
                // while empty would look like the window below it had died.
                .allowsHitTesting(presenter.current != nil)
            }
            .onExitCommand { presenter.dismiss() }
    }
}

extension View {
    /// Install once per window that can raise a menu.
    func menuHost() -> some View { modifier(MenuHost()) }
}

/// A control that opens a list of options anchored to itself.
struct MenuButton<Label: View>: View {
    var width: CGFloat = 180
    var align: MenuAlign = .leading
    var options: () -> [MenuOption]
    @ViewBuilder var label: () -> Label

    @Environment(\.menuPresenter) private var presenter
    @Environment(\.muroRegularGlass) private var regularGlass
    @State private var anchor: CGRect = .zero
    @State private var screenAnchor = ScreenAnchor()

    var body: some View {
        Button {
            let items = options()
            guard let presenter else {
                // The menu bar panel: no host to draw in, so the menu opens in
                // a window of its own. Never a popover, which would bring its
                // own glass sheet with it.
                MenuBarMenuPanel.shared.show(
                    options: items,
                    width: width,
                    anchor: screenAnchor.frame ?? .zero,
                    parent: screenAnchor.window,
                    // So pressing this control again closes the menu it opened
                    // rather than reopening it. See `MenuBarMenuPanel.openedBy`.
                    owner: ObjectIdentifier(screenAnchor)
                )
                return
            }
            presenter.show(anchor: anchor, width: width, align: align) { dismiss in
                GlassMenuList(width: width, options: items, dismiss: dismiss)
                    .environment(\.muroRegularGlass, regularGlass)
            }
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(AnchorReader { anchor = $0 })
        .background(ScreenAnchorReader(anchor: screenAnchor))
    }
}

/// Where a control sits on screen, for a menu that opens in its own window.
@MainActor
final class ScreenAnchor {
    weak var view: NSView?

    var window: NSWindow? { view?.window }

    var frame: NSRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

/// Hands a `ScreenAnchor` an AppKit view to measure. It reports nothing and
/// takes no clicks; it exists to be somewhere in the window.
struct ScreenAnchorReader: NSViewRepresentable {
    let anchor: ScreenAnchor

    func makeNSView(context: Context) -> NSView {
        let view = Probe()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }

    final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// A right-click menu in the app's own glass, drawn inside the window.
    func glassContextMenu(width: CGFloat, options: @escaping () -> [MenuOption]) -> some View {
        modifier(GlassContextMenu(width: width, options: options))
    }

    /// Arbitrary content anchored to this view, for the custom-value pickers.
    func anchoredCard<C: View>(
        isPresented: Binding<Bool>,
        width: CGFloat,
        align: MenuAlign = .leading,
        @ViewBuilder content: @escaping () -> C
    ) -> some View {
        modifier(AnchoredCard(isPresented: isPresented, width: width, align: align, card: content))
    }
}

private struct GlassContextMenu: ViewModifier {
    var width: CGFloat
    var options: () -> [MenuOption]

    @Environment(\.menuPresenter) private var presenter
    @Environment(\.muroRegularGlass) private var regularGlass
    @State private var anchor: CGRect = .zero
    @State private var screenAnchor = ScreenAnchor()

    func body(content: Content) -> some View {
        content
            .background(AnchorReader { anchor = $0 })
            .background(ScreenAnchorReader(anchor: screenAnchor))
            .overlay(RightClickCatcher {
                let items = options()
                guard !items.isEmpty else { return }
                guard let presenter else {
                    MenuBarMenuPanel.shared.show(
                        options: items, width: width,
                        anchor: screenAnchor.frame ?? .zero, parent: screenAnchor.window
                    )
                    return
                }
                presenter.show(anchor: anchor, width: width) { dismiss in
                    GlassMenuList(width: width, options: items, dismiss: dismiss)
                        .environment(\.muroRegularGlass, regularGlass)
                }
            })
    }
}

private struct AnchoredCard<C: View>: ViewModifier {
    @Binding var isPresented: Bool
    var width: CGFloat
    var align: MenuAlign = .leading
    var card: () -> C

    @Environment(\.menuPresenter) private var presenter
    @Environment(\.muroRegularGlass) private var regularGlass
    @State private var anchor: CGRect = .zero
    @State private var screenAnchor = ScreenAnchor()

    func body(content: Content) -> some View {
        content
            .background(AnchorReader { anchor = $0 })
            .background(ScreenAnchorReader(anchor: screenAnchor))
            .onChange(of: isPresented) { _, now in
                guard let presenter else {
                    // The menu bar panel, which has nowhere inside itself to
                    // draw. Never a popover: it would bring its own sheet.
                    if now {
                        MenuBarMenuPanel.shared.show(
                            width: width,
                            anchor: screenAnchor.frame ?? .zero,
                            parent: screenAnchor.window
                        ) {
                            card().glassCard(cornerRadius: 22)
                        }
                    } else {
                        MenuBarMenuPanel.shared.close()
                    }
                    return
                }
                if now {
                    presenter.show(anchor: anchor, width: width, align: align) { _ in
                        card()
                            .glassCard(cornerRadius: 22)
                            .environment(\.muroRegularGlass, regularGlass)
                            // Fires whether the card closed itself or the user
                            // clicked away, so the flag never gets stuck on.
                            .onDisappear { isPresented = false }
                    }
                } else {
                    presenter.dismiss()
                }
            }
            // The view the card hangs from has gone: a wallpaper's page left
            // with Back or Esc. The card is drawn by the window, not by that
            // view, so it used to stay over the Library, still working, and a
            // click on it set the wallpaper of a page nobody was looking at.
            .onDisappear {
                guard isPresented else { return }
                isPresented = false
                if let presenter {
                    presenter.dismiss()
                } else {
                    MenuBarMenuPanel.shared.close()
                }
            }
    }
}
