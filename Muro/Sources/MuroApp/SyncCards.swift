import SwiftUI
import MuroKit

/// The cards Settings shows on the way to turning cloud sync on, in Muro's
/// own sheet style, the same as the Delete card. Designed in the Muro Figma
/// file, row CLOUD SYNC (2026-11-24).

/// What sync is, before the folder is picked. macOS asks about the folder
/// only after this, when Choose Folder is clicked.
///
/// The middle is a picture, not a list (owner, 2026-11-24): an icon list with
/// a rule through it read as made by a machine. He picked idea B of three in
/// the Muro Figma file, "Turn-on card, take 2".
struct SyncTurnOnCard: View {
    @ObservedObject private var sync = SyncController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SyncCardHeader(
                title: L("Sync with Your Cloud"),
                subtitle: L("Pick a folder in iCloud Drive, Google Drive, OneDrive, Dropbox or any cloud you use. Every Mac that picks the same folder gets the same Muro.")
            )
            VStack(spacing: 12) {
                SyncPicture()
                Text(L("Same likes, playlists, Library and settings on both. Each Mac still plays its own live wallpaper."))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.muroSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
            SyncCardNote(text: L("If macOS asks if Muro can use the folder, click Allow."))
                .padding(.top, 16)
            SyncCardButtons(primary: L("Choose Folder"), cancel: { sync.sheet = nil }) {
                sync.chooseFolder()
            }
            .padding(.top, 24)
        }
        .padding(26)
        .frame(width: 440)
        .sheetSurface()
    }
}

/// The folder already has Muro Sync from another Mac. Joining combines both
/// sides and deletes nothing.
struct SyncJoinCard: View {
    let info: SyncController.JoinInfo
    @ObservedObject private var sync = SyncController.shared
    @State private var onlyWhenPlayed: Bool

    init(info: SyncController.JoinInfo) {
        self.info = info
        // Change, with sync on: the choice this Mac has already made.
        let sync = SyncController.shared
        _onlyWhenPlayed = State(initialValue: sync.isOn && sync.libraryMode == .played)
    }

    private var found: String {
        // Muro's own language, which is not always the Mac's.
        let list = ListFormatter()
        list.locale = Localization.shared.locale
        let names = list.string(from: info.macNames) ?? info.macNames.joined(separator: ", ")
        guard let last = info.lastWritten else { return L("Found %@.", names) }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Localization.shared.locale
        return L("Found %@, last synced %@.", names, formatter.localizedString(for: last, relativeTo: Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SyncCardHeader(
                title: L("Muro Sync is already here"),
                subtitle: joinSentences([found, L("This Mac joins it, and nothing is deleted.")])
            )
            if info.downloads > 0 {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("From your other Macs"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.muroInk)
                        Text(L("%@, %@", wallpaperKinds(
                            live: info.downloads - info.stills - info.interactive,
                            still: info.stills, interactive: info.interactive
                        ), formatSize(info.bytes)))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.muroSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    Rectangle().fill(Color.muroInk.opacity(0.08)).frame(height: 1)
                        .padding(.horizontal, 16)
                    SyncChoiceRow(title: L("Download all to this Mac"), detail: L("Ready to play, even offline"),
                                  picked: !onlyWhenPlayed) { onlyWhenPlayed = false }
                        .padding(.top, 6)
                    SyncChoiceRow(title: L("Only when this Mac plays them"), detail: L("Saves space on this Mac"),
                                  picked: onlyWhenPlayed) { onlyWhenPlayed = true }
                        .padding(.bottom, 8)
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.sysGroupFill))
                .padding(.top, 20)
            }
            SyncCardNote(text: L("Your settings come from your other Macs."))
                .padding(.top, info.downloads > 0 ? 14 : 18)
            SyncCardButtons(primary: L("Combine and Sync"), cancel: { sync.sheet = nil }) {
                sync.confirmJoin(onlyWhenPlayed: info.downloads > 0 ? onlyWhenPlayed : nil)
            }
            .padding(.top, 24)
        }
        .padding(26)
        .frame(width: 440)
        .sheetSurface()
    }
}

/// One of the join card's two choices: a round button, its line and a
/// smaller line under it. The whole row picks it.
private struct SyncChoiceRow: View {
    let title: String
    let detail: String
    let picked: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    if picked {
                        Circle().fill(Color.muroAccent)
                        Circle().fill(Color.white).frame(width: 6, height: 6)
                    } else {
                        Circle().strokeBorder(Color.muroInk.opacity(0.35), lineWidth: 1.5)
                    }
                }
                .frame(width: 16, height: 16)
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.muroInk)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.muroSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// Two Macs sharing one cloud: a MacBook and an iMac, each showing a
/// different live wallpaper, joined through the sync cloud. This Mac's own
/// live wallpaper is on the MacBook, and another one from the Library or
/// Explore on the iMac.
private struct SyncPicture: View {
    private static let sky = Color(hex: 0x5AB4FF)

    var body: some View {
        let (here, there) = Self.wallpapers()
        let light = Appearance.shared.look == .light
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.sysGroupFill)
            SyncLinks()
                .stroke(Self.sky.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
                .frame(width: 120, height: 40)
                .position(x: 194, y: 54)
            MacBookPicture(item: here).position(x: 88, y: 80)
            IMacPicture(item: there).position(x: 306, y: 76)
            ZStack {
                Circle().fill(Self.sky.opacity(0.16))
                SyncGlyph(color: light ? Color(hex: 0x3D7AAD) : Color(hex: 0xADDAFF))
                    .frame(width: 26, height: 26)
            }
            .frame(width: 44, height: 44)
            .position(x: 194, y: 42)
        }
        .frame(width: 388, height: 150)
        .environmentObject(AppStore.shared)
        .accessibilityHidden(true)
    }

    /// What plays on this Mac now, and a different one for the other Mac.
    private static func wallpapers() -> (WallpaperItem?, WallpaperItem?) {
        let store = AppStore.shared
        let pool = store.items.filter { !$0.isInteractive && (store.thumbnailPath(for: $0) != nil || $0.remote != nil) }
        let current = store.currentAppliedID.flatMap { store.item(id: $0) }.flatMap { $0.isInteractive ? nil : $0 }
        let here = current ?? pool.first(where: \.isDownloaded) ?? pool.first
        let there = pool.first { $0.id != here?.id && $0.isDownloaded } ?? pool.first { $0.id != here?.id }
        return (here, there)
    }
}

/// A wallpaper's picture in a small screen, or the dark of a screen when
/// there is none to show.
private struct ScreenPicture: View {
    let item: WallpaperItem?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack {
            Color(hex: 0x16181C)
            if let item { ThumbImage(item: item, maxPixels: 400) }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
    }
}

private struct MacBookPicture: View {
    let item: WallpaperItem?

    var body: some View {
        VStack(spacing: 1) {
            ScreenPicture(item: item, width: 106, height: 66)
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0x0B0B0C)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.muroInk.opacity(0.35), lineWidth: 1.2))
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.muroInk.opacity(0.28))
                .frame(width: 132, height: 6)
        }
        .frame(width: 132, height: 92, alignment: .top)
    }
}

private struct IMacPicture: View {
    let item: WallpaperItem?

    var body: some View {
        VStack(spacing: 0) {
            ScreenPicture(item: item, width: 114, height: 64)
                .padding(.horizontal, 5)
                .padding(.top, 5)
                .padding(.bottom, 13)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0x0B0B0C)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.muroInk.opacity(0.35), lineWidth: 1.2))
            Rectangle().fill(Color.muroInk.opacity(0.22)).frame(width: 26, height: 13)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.muroInk.opacity(0.28))
                .frame(width: 46, height: 4)
        }
        .frame(width: 124, height: 100, alignment: .top)
    }
}

/// The two dashed curves from the Macs up to the cloud.
private struct SyncLinks: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.width / 120, y = rect.height / 40
        var path = Path()
        path.move(to: CGPoint(x: 4 * x, y: 34 * y))
        path.addCurve(to: CGPoint(x: 52 * x, y: 14 * y), control1: CGPoint(x: 22 * x, y: 6 * y), control2: CGPoint(x: 44 * x, y: 6 * y))
        path.move(to: CGPoint(x: 116 * x, y: 34 * y))
        path.addCurve(to: CGPoint(x: 68 * x, y: 14 * y), control1: CGPoint(x: 98 * x, y: 6 * y), control2: CGPoint(x: 76 * x, y: 6 * y))
        return path
    }
}

/// The Sync tile's glyph on its own: the cloud with two round arrows, drawn
/// on the same 18 point grid as `SettingsIcon.sync`.
private struct SyncGlyph: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 18, y: size.height / 18)
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            let cloud = Path { p in
                p.move(to: pt(5.4, 14.5))
                p.addCurve(to: pt(2.276, 11.753), control1: pt(3.816, 14.5), control2: pt(2.478, 13.324))
                p.addCurve(to: pt(4.601, 8.303), control1: pt(2.073, 10.182), control2: pt(3.069, 8.705))
                p.addCurve(to: pt(6.965, 4.499), control1: pt(4.636, 6.699), control2: pt(5.542, 5.241))
                p.addCurve(to: pt(11.437, 4.737), control1: pt(8.388, 3.757), control2: pt(10.101, 3.848))
                p.addCurve(to: pt(13.384, 8.77), control1: pt(12.773, 5.626), control2: pt(13.519, 7.171))
                p.addCurve(to: pt(15.632, 11.919), control1: pt(14.826, 9.093), control2: pt(15.795, 10.45))
                p.addCurve(to: pt(12.75, 14.5), control1: pt(15.47, 13.388), control2: pt(14.228, 14.5))
                p.closeSubpath()
            }
            let arrows = Path { p in
                p.move(to: pt(6.748, 9.712))
                p.addCurve(to: pt(8.943, 8.102), control1: pt(7.087, 8.781), control2: pt(7.953, 8.146))
                p.addCurve(to: pt(11.27, 9.515), control1: pt(9.933, 8.059), control2: pt(10.852, 8.616))
                p.move(to: pt(11.665, 8.224))
                p.addLine(to: pt(11.27, 9.515))
                p.addLine(to: pt(10.028, 8.987))
                p.move(to: pt(11.352, 11.388))
                p.addCurve(to: pt(9.157, 12.998), control1: pt(11.013, 12.319), control2: pt(10.147, 12.954))
                p.addCurve(to: pt(6.83, 11.585), control1: pt(8.167, 13.041), control2: pt(7.248, 12.484))
                p.move(to: pt(6.435, 12.876))
                p.addLine(to: pt(6.83, 11.585))
                p.addLine(to: pt(8.072, 12.113))
            }
            context.fill(cloud, with: .color(color.opacity(0.28)))
            context.stroke(cloud, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            context.stroke(arrows, with: .color(color), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The card's top: a cloud in a soft circle, a title and what it is about.
/// The same shape as the Delete card's.
private struct SyncCardHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack {
                Circle().fill(Color(hex: 0x5AB4FF).opacity(0.16))
                Image(systemName: "icloud")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color(hex: 0x5AB4FF))
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.muroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)
            Spacer(minLength: 0)
        }
    }
}

private struct SyncCardLine: View {
    let symbol: String
    let text: String
    var detail: String?
    var muted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(muted ? Color.muroSecondary : Color.muroInk)
                .frame(width: 16)
            Text(text)
                .font(.system(size: 13, weight: muted ? .regular : .medium))
                .foregroundStyle(muted ? Color.muroSecondary : Color.muroInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.muroSecondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }
}

private struct SyncCardNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.muroWarn)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Color.muroInk.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SyncCardButtons: View {
    let primary: String
    let cancel: () -> Void
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Spacer()
            Button(action: cancel) {
                Text(L("Cancel"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .glassCapsule(fill: 0.09, stroke: 0.15)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Button(action: action) {
                Text(primary)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.muroOnAccent)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.muroAccent))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
    }
}
