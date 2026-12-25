import AppKit
import MuroKit
import SwiftUI

/// The settings of a page made for Wallpaper Engine (issue #83), in a card
/// over its button on the wallpaper's page. A change shows at once, on the
/// page behind the card and on every display the wallpaper is on.
struct WallpaperEnginePanel: View {
    static let width: CGFloat = 330
    /// The list scrolls past this, so two settings and sixty both fit over the
    /// bar in the smallest window Muro has.
    private static let tallest: CGFloat = 400

    let settings: [WallpaperEngineSettings.Setting]
    @StateObject private var model: Model
    /// The list of choices that is open, one at a time.
    @State private var opened: String?
    @State private var height: CGFloat

    init(settings: [WallpaperEngineSettings.Setting], folder: URL) {
        self.settings = settings
        _model = StateObject(wrappedValue: Model(settings: settings, folder: folder))
        // About right until the list has been measured.
        _height = State(initialValue: CGFloat(settings.count) * 40)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Wallpaper Settings"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    // Smaller where these are long words, never cut.
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 12)
                Button {
                    model.reset()
                } label: {
                    Text(L("Reset All"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .fixedSize()
                        .foregroundStyle(Color.muroInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.muroInk.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.muroRim.opacity(0.2), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(model.changes.isEmpty)
                .opacity(model.changes.isEmpty ? 0.4 : 1)
            }
            .padding(.horizontal, 16)
            GlassScrollView(fadeTop: 8, fadeBottom: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(settings) { row($0) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 14)
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { height = geo.size.height }
                        .onChange(of: geo.size.height) { _, now in height = now }
                })
            }
            .frame(height: min(height, Self.tallest))
        }
        .padding(.top, 15)
        // The color window goes with the card, which it was opened from.
        .onDisappear {
            if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        }
    }

    @ViewBuilder private func row(_ setting: WallpaperEngineSettings.Setting) -> some View {
        switch setting.kind {
        case .toggle:
            HStack(spacing: 12) {
                title(setting)
                Toggle("", isOn: Binding(
                    get: { model.value(of: setting) == .flag(true) },
                    set: { model.set(.flag($0), for: setting) }
                ))
                .toggleStyle(MuroSwitchStyle())
                .labelsHidden()
                .accessibilityLabel(setting.title)
            }
        case .color:
            HStack(spacing: 12) {
                title(setting)
                ColorPicker(setting.title, selection: color(setting), supportsOpacity: false)
                    .labelsHidden()
            }
        case .slider(let range, let step):
            let value = number(setting)
            let words = decimalText(value, places: Self.places(step))
            VStack(spacing: 4) {
                HStack(spacing: 12) {
                    title(setting)
                    Text(words)
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.muroSecondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                PanelSlider(value: value, range: range, step: step) { model.set(.number($0), for: setting) }
                    .accessibilityLabel(setting.title)
                    .accessibilityValue(words)
            }
        case .choice(let choices):
            choiceRow(setting, choices)
        case .text:
            GlassTextField(label: setting.title, placeholder: "", text: Binding(
                get: { model.value(of: setting).words },
                set: { model.set(.text($0), for: setting) }
            ))
        }
    }

    private func title(_ setting: WallpaperEngineSettings.Setting) -> some View {
        Text(setting.title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color.muroInk.opacity(0.92))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Each control says it itself.
            .accessibilityHidden(true)
    }

    /// The choices open under their own row and scroll with the rest. A menu
    /// would take this card's place: a window shows one of them at a time.
    private func choiceRow(
        _ setting: WallpaperEngineSettings.Setting, _ choices: [WallpaperEngineSettings.Choice]
    ) -> some View {
        let now = model.value(of: setting).words
        let picked = choices.first { $0.value.words == now }?.title ?? now
        let isOpen = opened == setting.id
        return VStack(spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { opened = isOpen ? nil : setting.id }
            } label: {
                HStack(spacing: 12) {
                    title(setting)
                    HStack(spacing: 5) {
                        Text(picked)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .foregroundStyle(Color.muroInk.opacity(0.9))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .glassCapsule()
                    .frame(maxWidth: 150, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(setting.title)
            .accessibilityValue(picked)
            if isOpen {
                VStack(spacing: 1) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                        GlassMenuRow(option: MenuOption(title: choice.title, checked: choice.value.words == now) {
                            model.set(choice.value, for: setting)
                        }) {
                            withAnimation(.easeOut(duration: 0.16)) { opened = nil }
                        }
                        .accessibilityAddTraits(choice.value.words == now ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func number(_ setting: WallpaperEngineSettings.Setting) -> Double {
        if case .number(let number) = model.value(of: setting) { return number }
        return 0
    }

    private func color(_ setting: WallpaperEngineSettings.Setting) -> Binding<Color> {
        Binding {
            let rgb = WallpaperEngineSettings.rgb(model.value(of: setting).words) ?? [0, 0, 0]
            return Color(.sRGB, red: rgb[0], green: rgb[1], blue: rgb[2])
        } set: { picked in
            guard let rgb = NSColor(picked).usingColorSpace(.sRGB) else { return }
            model.set(WallpaperEngineSettings.color(
                red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent
            ), for: setting)
        }
    }

    /// How many decimals a slider that moves by `step` needs: 0 for 5, 1 for
    /// 0.5, 2 for 0.25.
    private static func places(_ step: Double) -> Int {
        (0..<4).first { places in
            let moved = step * pow(10, Double(places))
            return abs(moved - moved.rounded()) < 0.001
        } ?? 4
    }

    @MainActor
    private final class Model: ObservableObject {
        @Published private(set) var changes: [String: WallpaperEngineSettings.Value]
        private let settings: [WallpaperEngineSettings.Setting]
        private let folder: URL
        private var saving = false

        init(settings: [WallpaperEngineSettings.Setting], folder: URL) {
            self.settings = settings
            self.folder = folder
            changes = WallpaperEngineSettings.changes(in: folder)
        }

        func value(of setting: WallpaperEngineSettings.Setting) -> WallpaperEngineSettings.Value {
            changes[setting.id] ?? setting.original
        }

        func set(_ value: WallpaperEngineSettings.Value, for setting: WallpaperEngineSettings.Setting) {
            changes[setting.id] = value == setting.original ? nil : value
            save()
        }

        func reset() {
            changes = [:]
            save()
        }

        /// At most thirty times a second, always ending with the last change:
        /// a slider being dragged moves far more often than a page can redraw.
        private func save() {
            guard !saving else { return }
            saving = true
            Task {
                try? await Task.sleep(for: .milliseconds(33))
                saving = false
                WallpaperEngineSettings.save(changes, for: settings, in: folder)
            }
        }
    }
}

/// A slider drawn by hand, like `MuroSwitchStyle` and for the same reason:
/// macOS draws its own grey in a window that is not the active one.
private struct PanelSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let set: (Double) -> Void

    private static let knob: CGFloat = 18
    private var length: Double { range.upperBound - range.lowerBound }

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - Self.knob, 1)
            let place = travel * (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / length
            ZStack(alignment: .leading) {
                Capsule().fill(Color.sysFill).frame(height: 5)
                Capsule().fill(Color.muroSwitch).frame(width: place + Self.knob / 2, height: 5)
                Circle()
                    .fill(Color.white)
                    .frame(width: Self.knob, height: Self.knob)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .offset(x: place)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                move(to: range.lowerBound + (drag.location.x - Self.knob / 2) / travel * length)
            })
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            let by = max(step, length / 20)
            move(to: direction == .increment ? value + by : value - by)
        }
    }

    private func move(to place: Double) {
        set(WallpaperEngineSettings.snapped(place, in: range, step: step))
    }
}
