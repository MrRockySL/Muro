import SwiftUI
import MuroKit

/// The update cards, as designed in Figma (row UPDATES INSIDE MURO, owner's
/// calls of 2026-12-22): one at the top of Home, over the playing wallpaper,
/// and one in the menu bar panel under the live wallpaper.

// MARK: - Words

enum UpdateWords {
    /// "31 MB of 68 MB", or only what has arrived when the size is unknown.
    static func progress(_ received: Int64, _ total: Int64) -> String {
        total > 0 ? L("%@ of %@", formatSize(received), formatSize(total)) : formatSize(received)
    }

    /// "45%", written the way the chosen language writes it.
    static func percent(_ received: Int64, _ total: Int64) -> String {
        let fraction = self.fraction(received, total)
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        formatter.locale = Localization.shared.locale
        return formatter.string(from: NSNumber(value: fraction)) ?? "\(Int(fraction * 100))%"
    }

    static func fraction(_ received: Int64, _ total: Int64) -> Double {
        total > 0 ? min(1, max(0, Double(received) / Double(total))) : 0
    }

    static func title(_ offer: UpdateOffer) -> String { "Muro \(offer.version)" }
}

/// The download bar: a capsule track, filled in the accent.
struct UpdateProgressBar: View {
    var fraction: Double
    var height: CGFloat
    var track: Color = Color.white.opacity(0.14)

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if fraction > 0 {
                    Capsule()
                        .fill(Color.muroAccent)
                        .frame(width: max(height, geometry.size.width * fraction))
                }
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.3), value: fraction)
    }
}

/// The warm colour of "did not finish", on the dark glass of both cards.
private let updateWarning = Color(red: 1, green: 179 / 255, blue: 64 / 255)

// MARK: - Home

/// At the top of Home, 112 points from the top of the window and centred,
/// always over the playing wallpaper, so it is dark glass on every look. It
/// shows an update, and once, the ask about update notifications. The update
/// comes first.
struct HomeUpdateCard: View {
    @ObservedObject private var updates = UpdateCenter.shared
    @ObservedObject private var notes = UpdateNotifications.shared

    static let width: CGFloat = 540

    private enum Shown: Equatable {
        case available(UpdateOffer)
        case downloading(UpdateOffer, received: Int64, total: Int64)
        case installing(UpdateOffer)
        case failed(UpdateOffer)
        case ask

        /// Changes only when the card turns into another one, so the card
        /// animates then and not on every percent.
        var kind: Int {
            switch self {
            case .available: return 1
            case .downloading: return 2
            case .installing: return 3
            case .failed: return 4
            case .ask: return 5
            }
        }
    }

    private var shown: Shown? {
        if !updates.homeCardHidden {
            switch updates.status {
            case .none: break
            case .available(let offer): return .available(offer)
            case .downloading(let offer, let received, let total):
                return .downloading(offer, received: received, total: total)
            case .installing(let offer): return .installing(offer)
            case .failed(let offer): return .failed(offer)
            }
        }
        return notes.askShowing ? .ask : nil
    }

    var body: some View {
        let shown = self.shown
        ZStack {
            if let shown {
                card(shown)
                    .transition(.muroMoving(.opacity.combined(with: .offset(y: -10))))
            }
        }
        .animation(.easeOut(duration: 0.28), value: shown?.kind ?? 0)
        .onChange(of: shown?.kind ?? 0, initial: true) { _, kind in
            if kind == Shown.ask.kind { notes.askWasSeen() }
        }
    }

    private func card(_ shown: Shown) -> some View {
        HStack(spacing: 14) {
            tile(shown)
            VStack(alignment: .leading, spacing: 3) {
                Text(label(shown))
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.4)
                    .textCase(.uppercase)
                    .foregroundStyle(labelColor(shown))
                Text(title(shown))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.95))
                detail(shown)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons(shown)
        }
        .padding(16)
        .frame(width: Self.width)
        .background(CardGlass())
        .environment(\.colorScheme, .dark)
    }

    // MARK: Pieces

    @ViewBuilder private func tile(_ shown: Shown) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        switch shown {
        case .failed:
            shape.fill(updateWarning.opacity(0.16))
                .overlay(shape.strokeBorder(updateWarning.opacity(0.35), lineWidth: 1))
                .overlay(
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(updateWarning)
                )
                .frame(width: 48, height: 48)
        case .ask:
            shape.fill(Color.muroAccent.opacity(0.18))
                .overlay(shape.strokeBorder(Color.muroAccent.opacity(0.35), lineWidth: 1))
                .overlay(
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.muroAccent)
                )
                .frame(width: 48, height: 48)
        default:
            MuroAppIcon()
                .frame(width: 48, height: 48)
        }
    }

    private func label(_ shown: Shown) -> String {
        switch shown {
        case .available: return L("New update available")
        case .downloading: return L("Downloading")
        case .installing: return L("Installing")
        case .failed: return L("Update did not finish")
        case .ask: return L("Update Notifications")
        }
    }

    private func labelColor(_ shown: Shown) -> Color {
        if case .failed = shown { return updateWarning }
        return Color.muroAccent
    }

    private func title(_ shown: Shown) -> String {
        switch shown {
        case .available(let offer), .installing(let offer), .failed(let offer):
            return UpdateWords.title(offer)
        case .downloading(let offer, _, _):
            return UpdateWords.title(offer)
        case .ask:
            return L("Know when Muro updates")
        }
    }

    @ViewBuilder private func detail(_ shown: Shown) -> some View {
        switch shown {
        case .available(let offer):
            // Where Muro can only offer the DMG, the card has no detail line.
            if !offer.manualOnly, let size = offer.size {
                detailText(L("%@. Muro puts it in and opens again by itself.", formatSize(size)))
            }
        case .downloading(_, let received, let total):
            VStack(alignment: .leading, spacing: 6) {
                UpdateProgressBar(fraction: UpdateWords.fraction(received, total), height: 6)
                HStack {
                    Text(UpdateWords.progress(received, total))
                    Spacer(minLength: 8)
                    if total > 0 { Text(UpdateWords.percent(received, total)) }
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(.top, 5)
        case .installing:
            detailText(L("Muro closes for a moment and opens again by itself."))
        case .failed:
            detailText(L("Check your internet and try again."))
        case .ask:
            detailText(L("Turn on notifications and Muro lets you know when an update lands."))
        }
    }

    private func detailText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(Color.white.opacity(0.55))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func buttons(_ shown: Shown) -> some View {
        HStack(spacing: 8) {
            switch shown {
            case .available(let offer):
                if offer.manualOnly {
                    CardButton(title: L("Download ↗"), primary: true) { updates.openDownload() }
                } else {
                    CardButton(title: L("Update"), primary: true) { updates.install() }
                }
                CardCloseButton { updates.hideHomeCard() }
            case .downloading:
                CardButton(title: L("Cancel"), primary: false) { updates.cancel() }
            case .installing:
                EmptyView()
            case .failed:
                CardButton(title: L("Try Again"), primary: true) { updates.install() }
                CardButton(title: L("Download"), primary: false, outward: true) { updates.openDownload() }
                CardCloseButton { updates.hideHomeCard() }
            case .ask:
                CardButton(title: L("Turn On"), primary: true) { notes.turnOn() }
                CardButton(title: L("Not Now"), primary: false) { notes.notNow() }
            }
        }
        .fixedSize()
    }
}

/// The dark glass of the Home card: Figma's rgb(22, 22, 26) at 78% over a
/// blur of what plays behind it, a white edge and a soft shadow.
private struct CardGlass: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        ZStack {
            shape.fill(Color.black.opacity(0.001))
                .shadow(color: .black.opacity(0.35), radius: 36, y: 14)
            shape.fill(.ultraThinMaterial)
            shape.fill(Color(red: 22 / 255, green: 22 / 255, blue: 26 / 255).opacity(0.78))
            shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
    }
}

/// A capsule on the Home card: filled in the accent for the main action,
/// a light glass for the other.
private struct CardButton: View {
    let title: String
    let primary: Bool
    var outward = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if outward {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(primary ? Color.white : Color.white.opacity(0.85))
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(Capsule().fill(primary ? Color.muroAccent : Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct CardCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.6))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L("Close")))
    }
}

// MARK: - Menu bar

/// In the menu bar panel, under the live wallpaper, in place of the version
/// line, whenever there is an update.
struct MenuBarUpdateCard: View {
    @ObservedObject private var updates = UpdateCenter.shared

    var body: some View {
        switch updates.status {
        case .none:
            EmptyView()
        case .available(let offer):
            row(tint: Color.muroAccent, icon: "arrow.down.circle.fill") {
                titleText(L("New update available"))
                subtitleText(UpdateWords.title(offer))
            } trailing: {
                if offer.manualOnly {
                    pill(L("Download ↗")) {
                        StatusBarController.shared?.closePanel()
                        updates.openDownload()
                    }
                } else {
                    // The size under the button it belongs to, with no comma
                    // or dot after the version (owner, 2026-12-22).
                    VStack(spacing: 3) {
                        pill(L("Update")) { updates.install() }
                        if let size = offer.size {
                            Text(formatSize(size))
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(Color.muroSecondary)
                        }
                    }
                }
            }
        case .downloading(let offer, let received, let total):
            row(tint: Color.muroAccent, icon: "arrow.down.circle.fill") {
                titleText(L("Downloading Muro %@", offer.version))
                UpdateProgressBar(fraction: UpdateWords.fraction(received, total), height: 4)
                    .padding(.vertical, 3)
                HStack {
                    Text(UpdateWords.progress(received, total))
                    Spacer(minLength: 6)
                    if total > 0 { Text(UpdateWords.percent(received, total)) }
                }
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(Color.muroSecondary)
            } trailing: {
                Button { updates.cancel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.muroInk.opacity(0.8))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.muroInk.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("Cancel")))
            }
        case .installing(let offer):
            row(tint: Color.muroAccent, icon: "arrow.down.circle.fill") {
                titleText(L("Installing Muro %@", offer.version))
                UpdateProgressBar(fraction: 1, height: 4)
                    .padding(.vertical, 3)
                subtitleText(L("Muro opens again by itself"))
            } trailing: {
                EmptyView()
            }
        case .failed:
            row(tint: updateWarning, icon: "exclamationmark.triangle.fill") {
                titleText(L("Update did not finish"))
                subtitleText(L("Check your internet"))
            } trailing: {
                pill(L("Try Again")) { updates.install() }
            }
        }
    }

    private func row<Words: View, Trailing: View>(
        tint: Color, icon: String,
        @ViewBuilder words: () -> Words,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                words()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(shape.fill(tint.opacity(0.12)))
        .overlay(shape.strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }

    private func titleText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.muroInk.opacity(0.95))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func subtitleText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(Color.muroSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.muroAccent))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
