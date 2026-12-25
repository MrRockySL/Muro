import SwiftUI
import MuroKit

/// A live wallpaper in the Library that is not on this Mac, in the Library's
/// "On your other Macs" part (cloud sync): dimmed, a small white cloud, and
/// Download with its size once the pointer is on it. The same pattern as the
/// Figma frames 212:743 and 212:797.
struct OtherMacCard: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var sync = SyncController.shared
    let entry: SyncController.OtherMacsEntry

    @State private var hovering = false
    /// One of the person's own: its picture, read from the sync folder.
    @State private var folderPicture: NSImage?

    /// One each Mac downloads from Muro's server. Nil for the person's own.
    private var item: WallpaperItem? { entry.own == nil ? store.item(id: entry.id) : nil }

    private var title: String { entry.own?.title ?? item?.title ?? "" }

    private var size: Int64 { entry.own?.totalBytes ?? item?.sizeBytes ?? 0 }

    /// How far it has come, while it comes here.
    private var progress: Double? {
        entry.own == nil ? store.downloads[entry.id] : sync.arrivingFraction(entry.id)
    }

    var body: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { picture.saturation(0.75).opacity(0.5) }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.leading, 18)
                    .padding(.trailing, hovering || progress != nil ? 150 : 18)
                    .padding(.bottom, 16)
            }
            .overlay(alignment: .topLeading) {
                Image(systemName: "cloud")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 22)
                    .background(Capsule().fill(Color.black.opacity(0.45)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    .padding(12)
                    .accessibilityLabel(L("On your other Macs"))
            }
            .overlay(alignment: .bottomTrailing) {
                if let progress {
                    capsule(L("Downloading %@", "\(Int((progress * 100).rounded()))%"))
                        .padding(12)
                } else if hovering {
                    Button { sync.bringHere(entry.id) } label: {
                        capsule(size > 0 ? L("Download %@", formatSize(size)) : L("Download"))
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .transition(.muroMoving(.scale(scale: 0.82).combined(with: .opacity)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.muroRim.opacity(0.07), lineWidth: 1)
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: hovering)
            .onHover { hovering = $0 }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            // One from Muro's server opens like any other, with its preview
            // and its own Download.
            .onTapGesture { if let item { store.openPreview(item) } }
            .task(id: entry.own?.thumbnail) { await loadFolderPicture() }
    }

    @ViewBuilder private var picture: some View {
        if let item {
            ThumbImage(item: item)
        } else if let folderPicture {
            Color.clear.overlay { Image(nsImage: folderPicture).resizable().scaledToFill() }.clipped()
        } else {
            Color.muroInk.opacity(0.04)
        }
    }

    private func capsule(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 13)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(Color.black.opacity(0.5)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }

    /// The person's own come with their picture in the sync folder. The cloud
    /// app may still have to bring it down, so it is read off the main thread.
    private func loadFolderPicture() async {
        guard let own = entry.own, let url = sync.folderPicture(of: own) else { return }
        let path = url.path
        let image = await Task.detached(priority: .utility) {
            ImageCache.load(path: path, maxPixels: ImageCache.gridPixels)
        }.value
        folderPicture = image
    }
}
