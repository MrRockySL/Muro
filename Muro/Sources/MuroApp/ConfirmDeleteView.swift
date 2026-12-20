import SwiftUI
import MuroKit

/// One delete, waiting for an answer. Every place that can delete a wallpaper
/// raises one of these rather than deleting on the spot, so the wording, the
/// keyboard handling and the look are the same wherever it came from.
struct DeleteRequest: Identifiable, Equatable {
    let id = UUID()
    var items: [WallpaperItem]
    /// Raised by "Remove Download", so the sheet uses the same words as the
    /// menu item that opened it rather than "Delete".
    var removingDownload = false

    static func == (lhs: DeleteRequest, rhs: DeleteRequest) -> Bool { lhs.id == rhs.id }
}

/// One question that needs a yes before something is undone: Clear the
/// library, Stop Syncing, delete a playlist.
///
/// These were macOS alerts. On macOS 26 and later the alert paints a
/// destructive button red on its own red wash, so the word on it is barely
/// readable, and the sheet looks nothing like the rest of Muro. This is the
/// same card `ConfirmDeleteView` uses, with the words handed in.
struct ConfirmRequest: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    /// The word on the red button, like "Clear" or "Stop Syncing".
    var confirm: String
    var icon: String = "exclamationmark.triangle"
    /// False for a question that takes nothing away, like a download: white
    /// icon, blue button.
    var destructive = true
    var action: () -> Void
}

struct ConfirmView: View {
    @Environment(\.dismiss) private var dismiss
    let request: ConfirmRequest

    private static let danger = Color(hex: 0xFF6B6B)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 13) {
                ZStack {
                    Circle().fill(request.destructive ? Self.danger.opacity(0.14) : Color.muroInk.opacity(0.09))
                    Image(systemName: request.icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(request.destructive ? Self.danger : Color.muroInk)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(Color.muroInk)
                    Text(request.message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.muroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Spacer()
                Button { dismiss() } label: {
                    Text(L("Cancel"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.muroInk)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .glassCapsule(fill: 0.09, stroke: 0.15)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Button {
                    request.action()
                    dismiss()
                } label: {
                    Text(request.confirm)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(request.destructive ? Color.muroInk : .white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(request.destructive ? Self.danger.opacity(0.9) : Color.muroAccent))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 24)
        }
        .padding(26)
        .frame(width: 440)
        .sheetSurface()
        .muroColorScheme()
    }
}

/// Muro's own confirmation, in the app's dark glass rather than a system
/// alert. macOS alerts are light, square and centred on the screen, which is
/// the one place in the app the user would meet a control that looks nothing
/// like the rest of it.
struct ConfirmDeleteView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let request: DeleteRequest

    private static let danger = Color(hex: 0xFF6B6B)

    private var items: [WallpaperItem] { request.items }
    /// The person's own videos and pages. Muro's own interactive wallpapers
    /// have no catalog entry either, but Download puts them back any time.
    private var personal: [WallpaperItem] {
        items.filter { $0.remote == nil && !$0.isBuiltInInteractive }
    }
    /// Of `personal`, the pictures the person added, so a line about them
    /// never calls them videos.
    private var personalPictures: Int { personal.filter(\.isOwnPicture).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            thumbStrip
                .padding(.top, 20)
            if !notices.isEmpty {
                HStack(spacing: 8) {
                    ForEach(notices, id: \.self) { noticeChip($0) }
                }
                .padding(.top, 16)
            }
            if let scheduleLine {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.muroWarn)
                    Text(scheduleLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.muroInk.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, notices.isEmpty ? 16 : 12)
            }
            buttons
                .padding(.top, 24)
        }
        .padding(26)
        .frame(width: 440)
        // Every other sheet in Muro is built on this, and this one was the
        // only place painting itself flat `muroBG`. That single line is most
        // of why it looked like it came from a different app.
        .sheetSurface()
        .muroColorScheme()
    }

    /// Icon, question, and one line of consequence. The line used to be three
    /// stacked sentences below the thumbnails, which read as a list to skim
    /// past rather than a warning to weigh, and pushed the buttons so far down
    /// that the thing being deleted had scrolled out of mind by the time you
    /// reached them.
    private var header: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack {
                Circle().fill(Self.danger.opacity(0.14))
                Image(systemName: "trash")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Self.danger)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(permanent ? Self.danger.opacity(0.95) : Color.muroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)
            Spacer(minLength: 0)
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Spacer()
            Button { dismiss() } label: {
                Text(L("Cancel"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .glassCapsule(fill: 0.09, stroke: 0.15)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)

            Button {
                // Remove takes it off this Mac only, with or without sync.
                store.deleteWallpapers(items, onlyThisMac: request.removingDownload)
                dismiss()
            } label: {
                Text(request.removingDownload ? LN("Remove %@", items.count) : LN("Delete %@", items.count))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.muroInk)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Self.danger.opacity(0.9)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
    }

    /// Amber, not red. Red is the delete button, and a warning that shouts as
    /// loudly as the action makes neither of them mean anything. These say
    /// "this one is in use", which is a reason to look again, not a danger.
    ///
    /// Shaped like `AppliedChip`, which is the app's existing way of marking a
    /// wallpaper's state, so it is a vocabulary the user has already met on
    /// the Home hero rather than a new one invented for this sheet.
    private func noticeChip(_ text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color.muroWarn).frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(Color.muroInk.opacity(0.92))
        }
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.muroWarn.opacity(0.12)))
        .overlay(Capsule().strokeBorder(Color.muroWarn.opacity(0.26), lineWidth: 1))
    }

    // MARK: - Thumbnails

    /// Seeing the thing you are about to destroy is the whole reason this is
    /// a sheet and not a line of text.
    /// Sized to the 388pt of content this sheet actually has, which the old
    /// numbers were not: four 96pt thumbnails with an overflow count beside
    /// them came to 440pt inside a 392pt space, so a five wallpaper delete ran
    /// off both edges. Three plus the counter fits with room to spare.
    ///
    /// A single wallpaper gets a real 16:9 frame rather than the old 3.6:1
    /// letterbox, which cut the top and bottom off the one picture the sheet
    /// exists to show you.
    @ViewBuilder private var thumbStrip: some View {
        let overflow = items.count > 4
        let visible = Array(items.prefix(overflow ? 3 : 4))
        let single = items.count == 1
        let radius: CGFloat = single ? 14 : 9
        HStack(spacing: 8) {
            ForEach(visible) { item in
                Color.black
                    .frame(width: single ? 388 : 91, height: single ? 218 : 51)
                    .overlay(ThumbImage(item: item))
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.muroRim.opacity(0.08), lineWidth: 1)
                    )
            }
            if overflow {
                Text("+\(items.count - 3)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.muroSecondary)
                    .frame(width: 44, height: 51)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(.glassSheen(0.08, 0.03))
                    )
            }
        }
    }

    // MARK: - Words

    private var title: String {
        if request.removingDownload {
            return LN("Remove %@ downloads?", items.count)
        }
        if onlySavers {
            return LN("Delete %@ screen savers?", items.count)
        }
        return LN("Delete %@ wallpapers?", items.count)
    }

    /// The person's own screen savers. They go to the Trash rather than for
    /// good, and are never downloaded again, so they get words of their own.
    private var savers: [WallpaperItem] {
        items.filter { $0.id.hasPrefix(AppleScreenSavers.installedIDPrefix) }
    }

    private var onlySavers: Bool { !savers.isEmpty && savers.count == items.count }

    /// Said instead of the download line when screen savers are in it.
    private var saverLine: String? {
        if onlySavers { return items.count == 1 ? L("It goes to the Trash.") : L("They go to the Trash.") }
        if !savers.isEmpty, personal.isEmpty {
            return L("Screen savers go to the Trash. The others you can download again.")
        }
        return nil
    }

    /// At least one of these cannot be got back.
    private var permanent: Bool { !personal.isEmpty }

    /// One line, and only ever about the single thing a person actually needs
    /// to decide with: can I get this back?
    ///
    /// The wallpaper titles came out of it. They were being read aloud in a
    /// sentence directly under a picture of the same wallpaper, which is the
    /// thumbnail's job and it does it better.
    private var subtitle: String {
        if let saverLine { return saverLine }
        // With cloud sync on, a Delete of what is in the synced Library list
        // goes from every Mac (Muro Figma file, CLOUD SYNC row, frame 8).
        if personal.isEmpty, SyncController.shared.deletesEverywhere, !request.removingDownload,
           !SyncController.libraryIDs(items).isEmpty {
            return items.count == 1
                ? L("It is deleted on all your Macs. You can download it again any time.")
                : L("They are deleted on all your Macs. You can download them again any time.")
        }
        // With cloud sync on, Remove takes it off this Mac alone: it stays in
        // the Library on every Mac, and here under "On your other Macs".
        if personal.isEmpty, SyncController.shared.isOn, request.removingDownload,
           !SyncController.libraryIDs(items).isEmpty {
            return items.count == 1
                ? L("It is removed from this Mac only. You can download it again any time.")
                : L("They are removed from this Mac only. You can download them again any time.")
        }
        if personal.isEmpty {
            return items.count == 1
                ? L("You can download it again any time.")
                : L("You can download them again any time.")
        }
        if personal.count == items.count, personalPictures > 0 {
            let everywhere = SyncController.shared.deletesEverywhere && !request.removingDownload
                && !SyncController.libraryIDs(items).isEmpty
            if personalPictures < personal.count {
                return everywhere
                    ? L("These are your own videos and pictures. They are deleted on all your Macs, and that is permanent.")
                    : L("These are your own videos and pictures. Deleting them is permanent.")
            }
            if everywhere {
                return items.count == 1
                    ? L("This is your own picture. It is deleted on all your Macs, and that is permanent.")
                    : L("These are your own pictures. They are deleted on all your Macs, and that is permanent.")
            }
            return items.count == 1
                ? L("This is your own picture. Deleting it is permanent.")
                : L("These are your own pictures. Deleting them is permanent.")
        }
        if personal.count == items.count {
            // With cloud sync on, an own video is in every Mac's Library too,
            // and goes from all of them, and from the cloud folder.
            if SyncController.shared.deletesEverywhere, !request.removingDownload,
               !SyncController.libraryIDs(items).isEmpty {
                return items.count == 1
                    ? L("This is your own video. It is deleted on all your Macs, and that is permanent.")
                    : L("These are your own videos. They are deleted on all your Macs, and that is permanent.")
            }
            return items.count == 1
                ? L("This is your own video. Deleting it is permanent.")
                : L("These are your own videos. Deleting them is permanent.")
        }
        if personalPictures == personal.count {
            return LN("%@ are your own pictures, and those are permanent.", personal.count)
        }
        if personalPictures > 0 {
            return LN("%@ are your own videos and pictures, and those are permanent.", personal.count)
        }
        return LN("%@ are your own videos, and those are permanent.", personal.count)
    }

    /// What is currently in use, as chips rather than sentences. Two lines of
    /// prose became two short labels, which is the whole point: state is
    /// something you glance at, not something you read.
    private var notices: [String] {
        var out: [String] = []
        if let playing = playingNotice { out.append(playing) }
        if lockScreenAffected { out.append(L("LOCK SCREEN")) }
        if screenSaverAffected { out.append(L("SCREEN SAVER")) }
        return out
    }

    /// Naming the display only when there is exactly one wallpaper on exactly
    /// one screen. It also sidesteps a real bug in the sentence this replaced:
    /// deleting three wallpapers with one of them playing produced "1 of them
    /// are playing", because the count and the verb were chosen separately.
    /// A label with no verb in it cannot disagree with itself.
    private var playingNotice: String? {
        let applied = items.filter { !store.appliedDisplays(for: $0.id).isEmpty }
        guard let first = applied.first else {
            // Apple's pictures are shown by macOS rather than played by Muro.
            let shown = items.contains {
                AppleAerials.isMacOSOnly($0.id) && !store.appliedPlaces(for: $0.id).isEmpty
            }
            return shown ? L("SHOWING NOW") : nil
        }
        let displays = store.appliedDisplays(for: first.id)
        if applied.count == 1, displays.count == 1, let display = displays.first {
            return L("PLAYING ON %@", friendly(display).uppercased())
        }
        return L("PLAYING NOW")
    }

    /// The playlists and automations a delete takes these out of. The sheet
    /// said where a wallpaper was playing and not that a playlist would come
    /// out of it smaller (full check, 2026-10-01); the delete already prunes
    /// them, so this only says so out loud.
    private var scheduleLine: String? {
        let ids = Set(items.map(\.id))
        let names = store.playlists.filter { !ids.isDisjoint(with: $0.wallpaperIDs) }.map(\.name)
            + store.automations.filter { $0.steps.contains { ids.contains($0.wallpaperID) } }.map(\.name)
        guard let last = names.last else { return nil }
        let list: String
        switch names.count {
        case 1: list = last
        case 2, 3: list = listText(names)
        default: list = LN("%@ playlists and automations", names.count)
        }
        return items.count == 1
            ? L("It also comes out of %@.", list)
            : L("They also come out of %@.", list)
    }

    private var lockScreenAffected: Bool {
        guard let lockID = store.lockScreenWallpaperID else { return false }
        return items.contains { $0.id == lockID }
    }

    private var screenSaverAffected: Bool {
        guard let saverID = store.screenSaverWallpaperID else { return false }
        return items.contains { $0.id == saverID }
    }

    private func friendly(_ display: DisplayInfo) -> String {
        display.displayName
    }
}
