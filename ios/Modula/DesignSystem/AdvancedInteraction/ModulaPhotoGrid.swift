import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - In-app photo library grid (PhotoKit) — Instagram / X style

struct ModulaPhotoAlbum: Identifiable, Hashable {
    let id: String
    let title: String
    let count: Int
    let collection: PHAssetCollection?
}

/// Find 305A: which library surface an authorisation status earns. Pure, so
/// the privacy contract is tested without PhotoKit: never a prompt on
/// appear, never a dead end after a no, never a fake empty grid.
enum ModulaPhotoLibrarySurface: Equatable, Sendable {
    /// Not asked yet: the permission-free system picker and the in-app
    /// library, side by side. Only the library door may prompt.
    case choice
    /// Limited or full access: the in-app grid, exactly as granted.
    case grid
    /// Denied or restricted: the system picker first, Settings second.
    case pickerAndSettings

    static func resolve(_ status: PHAuthorizationStatus) -> Self {
        switch status {
        case .notDetermined: .choice
        case .authorized, .limited: .grid
        case .denied, .restricted: .pickerAndSettings
        @unknown default: .pickerAndSettings
        }
    }
}

/// Composer + Library overhaul (2026-12-14): the library's own media
/// filter. PhotoKit has no honest free-text search to offer here, so the
/// grid offers exactly what it can really fetch — everything, photos
/// only, or videos only — beside the real albums, never a search field
/// that would only pretend.
enum ModulaPhotoMediaFilter: String, CaseIterable, Identifiable, Sendable {
    case all, photos, videos
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .photos: "Photos"
        case .videos: "Videos"
        }
    }
    var symbol: String {
        switch self {
        case .all: "photo.on.rectangle.angled"
        case .photos: "photo"
        case .videos: "play.rectangle"
        }
    }
    /// A destination that cannot take videos never gets a Videos door.
    static func available(includeVideos: Bool) -> [ModulaPhotoMediaFilter] {
        includeVideos ? allCases : [.all]
    }
}

/// Pure library geometry, so the grid's size is measured and tested
/// rather than a fixed four-across slab: readable tiles on a phone,
/// more of them only when the width really carries them.
enum ModulaPhotoGridLayout {
    static let spacing: CGFloat = 6
    static let cornerRadius: CGFloat = 14

    static func columns(width: CGFloat, explicit: Int? = nil) -> Int {
        if let explicit { return min(max(explicit, 1), 8) }
        guard width > 0 else { return 3 }
        return min(max(Int(width / 112), 3), 6)
    }

    static func tileSide(width: CGFloat, columns: Int) -> CGFloat {
        let count = max(columns, 1)
        return max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
    }

    /// The docked library replaces the keyboard, so it takes a measured
    /// share of the composer that is really there — never a short slab
    /// floating mid-screen with a dead void under it, and never so tall
    /// that the words being written disappear.
    static func dockedHeight(available: CGFloat) -> CGFloat {
        guard available > 0 else { return 380 }
        return min(max(available * 0.54, 320), 560)
    }
}

/// Find 305A: the system-picker door follows the grid's own video rules,
/// and a Live Photo (image and movie types together) stays a photo.
enum ModulaPhotoPickerRules {
    static func includesVideos(modelIncludesVideos: Bool, allowsVideo: Bool, hasVideoHandler: Bool) -> Bool {
        modelIncludesVideos && allowsVideo && hasVideoHandler
    }

    /// One tap on a tile. A single-select library replaces its
    /// pick when another tile is tapped (the old guard made the
    /// first pick unchangeable); a full multi-select returns nil
    /// so the caller can say no instead of silently dropping one.
    static func toggled(selection: [String], id: String, maxSelection: Int) -> [String]? {
        if let index = selection.firstIndex(of: id) {
            var next = selection
            next.remove(at: index)
            return next
        }
        if maxSelection <= 1 { return [id] }
        guard selection.count < maxSelection else { return nil }
        return selection + [id]
    }

    static func isVideo(_ types: [UTType]) -> Bool {
        types.contains { $0.conforms(to: .movie) } && !types.contains { $0.conforms(to: .image) }
    }
}


/// Find 590: the system picker, embedded in the composer panel instead
/// of presented over it. Compact is one out-of-process row; Expand
/// switches the same picker to the full inline browser in place, with
/// continuous ordered selection feeding Modula's own tray below -- no
/// second custom library browser is built for this, and the authorised
/// in-app grid Andrei asked for on 2026-12-14 stays exactly as it was
/// beside it. No photo library is configured, so this needs no
/// authorisation, yields no asset identifiers, and the system keeps
/// its own onboarding. Selection actions and the staging area are the
/// system's bars we turn off, because the tray and Add below are the
/// composer's; search and album navigation stay the system's.
enum ModulaEmbeddedPickerPolicy {
    static let compactHeight: CGFloat = 128
    static let expandedMinimumHeight: CGFloat = 160

    static func clampedMaxSelection(_ count: Int) -> Int { max(1, count) }

    static func canAdd(count: Int, maxSelection: Int) -> Bool {
        count > 0 && count <= clampedMaxSelection(maxSelection)
    }

    /// The person's own metadata choice, honoured at the picker where
    /// iOS 27 offers it: "Keep original file data" on means the picker
    /// is told to remove nothing; off (the default) asks it to remove
    /// location before Modula ever sees the bytes. Captions are the
    /// person's words, not location, and are never stripped here.
    /// Older systems keep the existing doors: stills are re-encoded by
    /// the destinations (GIFs and videos named in Settings as they
    /// are), so no stripping is claimed there that does not happen.
    static func stripsLocation(keepOriginalPhotoData: Bool) -> Bool {
        !keepOriginalPhotoData
    }
}

private struct ModulaEmbeddedPickerMetadata: ViewModifier {
    var stripsLocation: Bool
    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.photosPickerMetadataOptions(stripsLocation ? [.removeLocation] : [])
        } else {
            content
        }
    }
}

/// One embedded system picker with its live tray. The limit is the
/// caller's remaining-slots limit, never invented here; Add hands the
/// items to the same destination handlers the modal picker used, which
/// own real upload, load failures and server limits. A tray preview
/// that cannot be decoded says so and blocks nothing: the destination
/// is the one that fails closed on bytes it cannot read. Encoding is
/// left automatic, so HDR transcoding stays whatever the system and
/// the existing upload doors already did -- not silently changed here.
struct ModulaEmbeddedSystemPicker: View {
    var maxSelection: Int
    var filter: PHPickerFilter
    var title: String
    var accent: Color
    var idPrefix: String = "photogrid.embedded"
    var onAdd: ([PhotosPickerItem]) -> Void
    var onClose: (() -> Void)? = nil

    @State private var items: [PhotosPickerItem] = []
    @State private var expanded = false
    @State private var previews: [PhotosPickerItem: UIImage] = [:]
    @State private var previewFailed: Set<PhotosPickerItem> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation? {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.38, dampingFraction: 0.85)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    withAnimation(motion) { expanded.toggle() }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.bold))
                        .frame(width: 34, height: 34)
                        .modulaGlass(in: Circle(), interactive: true)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Show one row of photos" : "Expand photo picker")
                .accessibilityIdentifier("\(idPrefix).expand")
                if let onClose {
                    Button { onClose() } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.bold))
                            .frame(width: 34, height: 34)
                            .modulaGlass(in: Circle(), interactive: true)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close system picker")
                    .accessibilityIdentifier("\(idPrefix).close")
                }
            }
            PhotosPicker(
                selection: $items,
                maxSelectionCount: ModulaEmbeddedPickerPolicy.clampedMaxSelection(maxSelection),
                selectionBehavior: .continuousAndOrdered,
                matching: filter
            ) {
                Text(title)
            }
            .photosPickerStyle(expanded ? .inline : .compact)
            .photosPickerDisabledCapabilities([.selectionActions, .stagingArea])
            .photosPickerAccessoryVisibility(.hidden, edges: .bottom)
            .modifier(ModulaEmbeddedPickerMetadata(
                stripsLocation: ModulaEmbeddedPickerPolicy.stripsLocation(
                    keepOriginalPhotoData: ModulaPreferences.keepOriginalPhotoData)))
            .frame(minHeight: expanded ? ModulaEmbeddedPickerPolicy.expandedMinimumHeight
                   : ModulaEmbeddedPickerPolicy.compactHeight,
                   maxHeight: expanded ? .infinity : ModulaEmbeddedPickerPolicy.compactHeight)
            .accessibilityIdentifier("\(idPrefix).picker")
            bottomRow
        }
        .task(id: items) { await loadPreviews() }
    }

    @ViewBuilder
    private var bottomRow: some View {
        HStack(spacing: 8) {
            if items.isEmpty {
                Text("modula only sees what you choose. No library access needed.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element) { index, item in
                            trayTile(item, index: index)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("\(idPrefix).tray")
            }
            Spacer(minLength: 0)
            Button {
                let chosen = items
                items = []
                onAdd(chosen)
            } label: {
                Text(items.isEmpty ? "Add" : "Add \(items.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(items.isEmpty ? Color.primary.opacity(0.75) : Color.modulaOnPrimary)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background { if !items.isEmpty { Capsule().fill(Color.modulaPrimaryFill) } }
                    .modulaGlass(in: Capsule(), interactive: !items.isEmpty, prominent: !items.isEmpty)
            }
            .buttonStyle(.plain)
            .disabled(!ModulaEmbeddedPickerPolicy.canAdd(count: items.count, maxSelection: maxSelection))
            .accessibilityValue("\(items.count) of \(ModulaEmbeddedPickerPolicy.clampedMaxSelection(maxSelection)) selected")
            .accessibilityIdentifier("\(idPrefix).add")
        }
    }

    private func trayTile(_ item: PhotosPickerItem, index: Int) -> some View {
        let isVideo = ModulaPhotoPickerRules.isVideo(item.supportedContentTypes)
        return ZStack(alignment: .topTrailing) {
            Group {
                if let preview = previews[item] {
                    Image(uiImage: preview).resizable().scaledToFill()
                } else if isVideo {
                    Image(systemName: "play.rectangle.fill").font(.title3).foregroundStyle(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.06))
                } else if previewFailed.contains(item) {
                    Image(systemName: "photo.badge.exclamationmark").font(.body).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.06))
                } else {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.06))
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("\(index + 1)").font(.caption2.weight(.bold)).monospacedDigit()
                .padding(.horizontal, 5).frame(minHeight: 18)
                .background(Color.modulaPrimaryFill, in: Capsule())
                .foregroundStyle(Color.modulaOnPrimary)
                .offset(x: 4, y: -4)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(motion) { items.removeAll { $0 == item } }
            HapticEngine.shared.play(.selection)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isVideo ? "Video \(index + 1)" : "Photo \(index + 1)")
        .accessibilityValue(previewFailed.contains(item) ? "Preview unavailable" : "Selected")
        .accessibilityHint("Removes it from the selection")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("\(idPrefix).tray.\(index)")
    }

    /// Tray previews only, downsampled off the main thread. Videos are
    /// never copied just to draw a tile.
    private func loadPreviews() async {
        previews = previews.filter { items.contains($0.key) }
        previewFailed.formIntersection(Set(items))
        for item in items where previews[item] == nil && !previewFailed.contains(item) {
            guard !ModulaPhotoPickerRules.isVideo(item.supportedContentTypes) else { continue }
            let data = try? await item.loadTransferable(type: Data.self)
            guard items.contains(item) else { continue }
            guard let data else { previewFailed.insert(item); continue }
            let image = await Task.detached(priority: .userInitiated) {
                ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: 176)
            }.value
            guard items.contains(item) else { continue }
            if let image { previews[item] = image } else { previewFailed.insert(item) }
        }
    }
}

@MainActor
final class ModulaPhotoLibraryModel: ObservableObject {
    @Published private(set) var status: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: PHFetchResult<PHAsset> = PHFetchResult()
    @Published private(set) var albums: [ModulaPhotoAlbum] = []
    @Published var album: ModulaPhotoAlbum?
    @Published private(set) var filter: ModulaPhotoMediaFilter = .all
    /// False until the first real fetch, so an unloaded grid can never be
    /// presented as an empty library.
    @Published private(set) var hasLoaded = false
    @Published private(set) var isRequestingAccess = false
    let imageManager = PHCachingImageManager()
    var includeVideos: Bool
    private var registered = false
    private lazy var observer = ModulaPhotoChangeObserver { [weak self] in
        Task { @MainActor in
            guard let self else { return }
            self.status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if self.hasAccess { self.reload() }
        }
    }

    init(includeVideos: Bool) {
        self.includeVideos = includeVideos
    }

    var hasAccess: Bool { status == .authorized || status == .limited }

    /// Find 305A: appearing never prompts. This only re-reads the status
    /// iOS already holds (so a grant made in Settings is picked up) and
    /// loads when access exists.
    func prepare() async {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        activateIfAuthorised()
    }

    /// The one place the full-library prompt may fire: the person's own tap
    /// on "Show my library in Modula", never on appear.
    func requestAccess() async {
        guard !isRequestingAccess else { return }
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .notDetermined else { activateIfAuthorised(); return }
        isRequestingAccess = true
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        isRequestingAccess = false
        activateIfAuthorised()
    }

    private func activateIfAuthorised() {
        guard hasAccess else { return }
        if !registered {
            PHPhotoLibrary.shared().register(observer)
            registered = true
        }
        reload()
    }

    func unregister() {
        if registered { PHPhotoLibrary.shared().unregisterChangeObserver(observer); registered = false }
    }

    private var options: PHFetchOptions { Self.fetchOptions(includeVideos: includeVideos, filter: filter) }

    /// Switching the filter refetches for real; the selection (asset
    /// identifiers) is the caller's and survives, so a photo picked
    /// under All is still picked after a look at Videos.
    func setFilter(_ next: ModulaPhotoMediaFilter) {
        let next = includeVideos ? next : .all
        guard next != filter else { return }
        filter = next
        if hasAccess { reload() }
    }

    nonisolated static func fetchOptions(includeVideos: Bool, filter: ModulaPhotoMediaFilter = .all) -> PHFetchOptions {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.predicate = predicate(includeVideos: includeVideos, filter: filter)
        return o
    }

    nonisolated static func predicate(includeVideos: Bool, filter: ModulaPhotoMediaFilter) -> NSPredicate {
        switch (includeVideos, filter) {
        case (true, .videos):
            NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        case (true, .all):
            NSPredicate(format: "mediaType == %d || mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        default:
            NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
    }

    /// Warm the caching manager for the tiles about to be seen, at the
    /// size they will really be drawn. Bounded, and the previous album's
    /// cache is dropped first, so a big library never means a big cache.
    func prefetchThumbnails(side: CGFloat, scale: CGFloat, limit: Int = 72) {
        guard hasAccess, side > 0, assets.count > 0 else { return }
        imageManager.stopCachingImagesForAllAssets()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        let px = side * max(scale, 1)
        var batch: [PHAsset] = []
        batch.reserveCapacity(min(limit, assets.count))
        for index in 0..<min(limit, assets.count) { batch.append(assets.object(at: index)) }
        imageManager.startCachingImages(
            for: batch,
            targetSize: CGSize(width: px, height: px),
            contentMode: .aspectFill,
            options: options
        )
    }

    private var albumGeneration = 0

    /// `refreshAlbums: false` when only the selected album changed (the album list itself didn't).
    func reload(refreshAlbums: Bool = true) {
        // The grid's fetch result is lazy and cheap: show it straight away.
        if let collection = album?.collection {
            assets = PHAsset.fetchAssets(in: collection, options: options)
        } else {
            assets = PHAsset.fetchAssets(with: options)
        }
        if album == nil {
            album = ModulaPhotoAlbum(id: "recents", title: "Recents", count: assets.count, collection: nil)
        }
        hasLoaded = true
        // Speed: counting every smart album and user album (one fetch each) used to run on the main thread on
        // open and on every library change, stalling the attachment tray. It now runs in the background.
        guard refreshAlbums || albums.isEmpty else { return }
        albumGeneration += 1
        let generation = albumGeneration
        let includeVideos = includeVideos
        let filter = filter
        Task { [weak self] in
            let box = await Task.detached(priority: .userInitiated) { Self.buildAlbums(includeVideos: includeVideos, filter: filter) }.value
            guard let self, generation == self.albumGeneration else { return }
            self.albums = box.list
            if self.album?.id == "recents", let fresh = box.list.first { self.album = fresh }
        }
    }

    /// PhotoKit fetches are thread-safe; the box only carries the result back to the main actor.
    private struct AlbumList: @unchecked Sendable { let list: [ModulaPhotoAlbum] }

    nonisolated private static func buildAlbums(includeVideos: Bool, filter: ModulaPhotoMediaFilter = .all) -> AlbumList {
        let options = fetchOptions(includeVideos: includeVideos, filter: filter)
        var list: [ModulaPhotoAlbum] = [ModulaPhotoAlbum(id: "recents", title: "Recents", count: PHAsset.fetchAssets(with: options).count, collection: nil)]
        var smart: [PHAssetCollectionSubtype] = [.smartAlbumFavorites, .smartAlbumSelfPortraits, .smartAlbumScreenshots, .smartAlbumPanoramas, .smartAlbumLivePhotos]
        if includeVideos { smart.insert(.smartAlbumVideos, at: 1) }
        for subtype in smart {
            PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil).enumerateObjects { c, _, _ in
                let n = PHAsset.fetchAssets(in: c, options: options).count
                if n > 0 { list.append(ModulaPhotoAlbum(id: c.localIdentifier, title: c.localizedTitle ?? "Album", count: n, collection: c)) }
            }
        }
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { c, _, _ in
            let n = PHAsset.fetchAssets(in: c, options: options).count
            if n > 0 { list.append(ModulaPhotoAlbum(id: c.localIdentifier, title: c.localizedTitle ?? "Album", count: n, collection: c)) }
        }
        return AlbumList(list: list)
    }


    /// Loads a display-sized, upright UIImage for attaching (re-encoded later, which strips metadata).
    func fullImage(_ asset: PHAsset, maxPixel: CGFloat = 2560) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .exact
        let scale = min(1, maxPixel / CGFloat(max(asset.pixelWidth, asset.pixelHeight, 1)))
        let size = CGSize(width: CGFloat(asset.pixelWidth) * scale, height: CGFloat(asset.pixelHeight) * scale)
        return await withCheckedContinuation { cont in
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded { cont.resume(returning: image.map(Self.upright)) }
            }
        }
    }

    /// Bakes EXIF orientation into the pixels so re-encoding (which strips metadata) keeps the photo upright.
    nonisolated static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    /// Exports a video asset to a temporary file.
    func videoFile(_ asset: PHAsset) async -> URL? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        let avAsset: AVAsset? = await withCheckedContinuation { cont in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { a, _, _ in
                nonisolated(unsafe) let a = a
                cont.resume(returning: a)
            }
        }
        guard let url = (avAsset as? AVURLAsset)?.url else { return nil }
        let out = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)")
        do { try FileManager.default.copyItem(at: url, to: out); return out } catch { return nil }
    }
}

private final class ModulaPhotoChangeObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    let onChange: @Sendable () -> Void
    init(_ onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
    func photoLibraryDidChange(_ changeInstance: PHChange) { onChange() }
}

/// Grid of the user's photos: camera tile first, recents, album switcher, numbered multi-select.
struct ModulaPhotoGrid: View {
    @ObservedObject var model: ModulaPhotoLibraryModel
    @Binding var selection: [String]
    var maxSelection: Int
    var accent: Color
    var columns: Int? = nil
    var showsCameraTile = true
    var onCamera: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    /// Videos are listed (with durations) but only selectable when the destination supports them.
    var allowsVideo = true
    var onVideoBlocked: (() -> Void)? = nil
    /// Find 305A: when set, the permission-free system picker is offered
    /// beside the grid. The picker is presented with no photo library, so
    /// it yields item data only, never asset identifiers. A caller that
    /// cannot consume picked items (Stories today) leaves this nil and is
    /// shown no picker door it could not honour.
    var onSystemPickerItems: (([PhotosPickerItem]) -> Void)? = nil
    /// True only when the caller can really attach a picked video file.
    var systemPickerCanHandleVideos = false
    var onAdd: () -> Void

    @State private var showsEmbeddedPicker = false
    @State private var showsAlbums = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    private var systemPickerIncludesVideos: Bool {
        ModulaPhotoPickerRules.includesVideos(
            modelIncludesVideos: model.includeVideos,
            allowsVideo: allowsVideo,
            hasVideoHandler: systemPickerCanHandleVideos
        )
    }

    private var chooseTitle: String {
        systemPickerIncludesVideos ? "Choose photos or videos" : "Choose photos"
    }

    var body: some View {
        VStack(spacing: 8) {
            if showsEmbeddedPicker, let onSystemPickerItems {
                // Find 590: in the panel, never a sheet over it. Closing
                // returns to whichever surface opened it, selection in
                // the authorised grid untouched.
                ModulaEmbeddedSystemPicker(
                    maxSelection: maxSelection,
                    filter: systemPickerIncludesVideos ? .any(of: [.images, .videos]) : .images,
                    title: chooseTitle,
                    accent: accent,
                    onAdd: { items in
                        showsEmbeddedPicker = false
                        onSystemPickerItems(items)
                    },
                    onClose: { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsEmbeddedPicker = false } }
                )
            } else {
            switch ModulaPhotoLibrarySurface.resolve(model.status) {
            case .grid:
                toolbar
                if model.includeVideos { filterBar }
                if model.status == .limited { limitedBanner }
                if !model.hasLoaded {
                    ProgressView().accessibilityLabel("Loading photos").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.assets.count == 0 {
                    ScrollView { emptyCard }
                } else {
                    grid
                }
            case .choice:
                ScrollView { choiceCard }
            case .pickerAndSettings:
                ScrollView { deniedCard }
            }
            }
        }
        .task { await model.prepare() }
        .onChange(of: scenePhase) { _, phase in
            // A grant or revocation made in Settings is real when the
            // person comes back; re-reading the status never prompts.
            if phase == .active { Task { await model.prepare() } }
        }
    }

    /// Not asked yet: two real doors, picker first. Nothing has prompted.
    private var choiceCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(accent)
            if onSystemPickerItems != nil {
                pickerButton
                Text("modula only sees what you choose. No library access needed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                Task { await model.requestAccess() }
            } label: {
                Text("Show my library in Modula")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .modulaGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .disabled(model.isRequestingAccess)
            .accessibilityIdentifier("photogrid.show-library")
            Text("Browse albums and pick without leaving Modula. iOS will ask first.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var pickerButton: some View {
        Button {
            showsEmbeddedPicker = true
            HapticEngine.shared.play(.selection)
        } label: {
            Text(chooseTitle)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true, tint: accent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("photogrid.system-picker")
    }

    /// A real fetch came back with nothing in it, said as what it is:
    /// a limited subset with nothing shared is not an empty library.
    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(accent)
            Text(emptyMessage)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if onSystemPickerItems != nil { pickerButton }
            if showsCameraTile, let onCamera {
                Button("Take photo", action: onCamera)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .modulaGlass(in: Capsule(), interactive: true)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var emptyMessage: String {
        if model.filter == .videos {
            return model.album?.collection != nil
                ? "No videos in \(model.album?.title ?? "this album") right now."
                : "No videos in your library yet."
        }
        if model.filter == .photos, model.album?.collection != nil {
            return "No photos in \(model.album?.title ?? "this album") right now."
        }
        if let album = model.album, album.collection != nil {
            return "Nothing in \(album.title) right now."
        }
        if model.status == .limited {
            return "None of the photos shared with Modula are here right now."
        }
        return model.includeVideos
            ? "No photos or videos in your library yet."
            : "No photos in your library yet."
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                showsAlbums = true
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 4) {
                    Text(model.album?.title ?? "Recents").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Album, \(model.album?.title ?? "Recents")")
            .accessibilityIdentifier("photogrid.album")
            .popover(isPresented: $showsAlbums, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                // Our own opaque list: the system menu rested as a
                // translucent oval with the grid bleeding through
                // the album names. Bounded height, real scroll,
                // counts aligned, the current album ticked.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.albums) { album in
                            Button {
                                model.album = album
                                model.reload(refreshAlbums: false)
                                showsAlbums = false
                                HapticEngine.shared.play(.selection)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: album.id == model.album?.id ? "checkmark.circle.fill" : "photo.on.rectangle")
                                        .foregroundStyle(album.id == model.album?.id ? accent : Color.secondary)
                                        .frame(width: 22)
                                    Text(album.title)
                                        .font(.subheadline.weight(album.id == model.album?.id ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer(minLength: 12)
                                    Text("\(album.count)")
                                        .font(.footnote.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(album.id == model.album?.id ? .isSelected : [])
                            if album.id != model.albums.last?.id { Divider().padding(.leading, 48) }
                        }
                    }
                }
                .frame(width: 300)
                .frame(maxHeight: 384)
                .background(Color(uiColor: .systemBackground))
                .presentationCompactAdaptation(.popover)
            }
            Spacer(minLength: 0)
            if onSystemPickerItems != nil {
                Button {
                    showsEmbeddedPicker = true
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "photo.stack")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .modulaGlass(in: Circle(), interactive: true)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(chooseTitle)
                .accessibilityHint("Shows the system picker in this panel. modula only sees what you choose")
                .accessibilityIdentifier("photogrid.system-picker.toolbar")
            }
            if let onExpand {
                Button { onExpand() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Expand library")
            }
            // Round 39: n/max counter + Clear while picking several; Add is black/white, never the accent.
            if let counter = ComposeSelectionCounter.text(count: selection.count, max: maxSelection) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { selection = [] }
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: counter).monospacedDigit()
                        Image(systemName: "xmark").font(.caption2.weight(.bold))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10).frame(height: 34)
                    .modulaGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
                .accessibilityLabel("Clear selection")
                .accessibilityValue("\(selection.count) of \(maxSelection) selected")
                .accessibilityIdentifier("photogrid.clear")
            }
            Button {
                onAdd()
            } label: {
                Text(selection.isEmpty ? "Add" : "Add \(selection.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selection.isEmpty ? Color.primary.opacity(0.35) : Color.modulaOnPrimary)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background { if !selection.isEmpty { Capsule().fill(Color.modulaPrimaryFill) } }
                    .modulaGlass(in: Capsule(), interactive: !selection.isEmpty, prominent: !selection.isEmpty)
            }
            .buttonStyle(.plain)
            .disabled(selection.isEmpty)
            .accessibilityIdentifier("photogrid.add")
        }
    }

    /// All / Photos / Videos: one quiet segmented capsule. The chosen
    /// segment is the theme's own primary fill, never a slab of accent,
    /// so it stays true in every one of the eight themes.
    private var filterBar: some View {
        HStack(spacing: 2) {
            ForEach(ModulaPhotoMediaFilter.available(includeVideos: model.includeVideos)) { filter in
                let selected = model.filter == filter
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { model.setFilter(filter) }
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: filter.symbol).font(.caption.weight(.semibold))
                        Text(filter.title).font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(selected ? Color.modulaOnPrimary : Color.primary.opacity(0.75))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background { if selected { Capsule().fill(Color.modulaPrimaryFill) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("photogrid.filter.\(filter.rawValue)")
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private var limitedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.badge.exclamationmark").foregroundStyle(accent)
            Text("Modula can see only some of your photos.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Menu("Manage") {
                Button("Select more photos") { Self.presentLimitedPicker() }
                Button("Allow all photos in Settings") { Self.openSettings() }
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(10)
        .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// A no is not a dead end: the system picker needs no access, so it
    /// comes first and Settings second. Restricted is named as restricted,
    /// not dressed up as a choice the person made.
    private var deniedCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(accent)
            Text(model.status == .restricted
                ? "Showing your library in Modula is restricted on this device."
                : "Library access is off, so Modula cannot show your library here.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if onSystemPickerItems != nil {
                pickerButton
                Text("modula only sees what you choose. No library access needed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Open Settings") { Self.openSettings() }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true)
                .buttonStyle(.plain)
                .accessibilityIdentifier("photogrid.open-settings")
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var grid: some View {
        GeometryReader { geo in
            let count = ModulaPhotoGridLayout.columns(width: geo.size.width, explicit: columns)
            let side = ModulaPhotoGridLayout.tileSide(width: geo.size.width, columns: count)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: ModulaPhotoGridLayout.spacing), count: count), spacing: ModulaPhotoGridLayout.spacing) {
                    if showsCameraTile, let onCamera {
                        Button(action: onCamera) {
                            VStack(spacing: 6) {
                                Image(systemName: "camera.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Camera")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: side, height: side)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: ModulaPhotoGridLayout.cornerRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: ModulaPhotoGridLayout.cornerRadius, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Take photo")
                        .accessibilityIdentifier("photogrid.camera")
                    }
                    ForEach(0..<model.assets.count, id: \.self) { index in
                        let asset = model.assets.object(at: index)
                        ModulaPhotoGridCell(
                            asset: asset,
                            manager: model.imageManager,
                            side: side,
                            order: selection.firstIndex(of: asset.localIdentifier).map { $0 + 1 },
                            accent: accent,
                            reduceMotion: reduceMotion
                        ) { toggle(asset) }
                        // Identity is the asset, not the row: switching album
                        // or filter can never leave the previous photo
                        // standing in a tile while the new one loads.
                        .id(asset.localIdentifier)
                    }
                }
                .padding(.bottom, 2)
            }
            .scrollIndicators(.hidden)
            .task(id: "\(model.album?.id ?? "recents")-\(model.filter.rawValue)-\(model.assets.count)-\(Int(side))") {
                model.prefetchThumbnails(side: side, scale: displayScale)
            }
        }
    }

    private func toggle(_ asset: PHAsset) {
        let id = asset.localIdentifier
        if asset.mediaType == .video, !allowsVideo {
            HapticEngine.shared.play(.warning)
            onVideoBlocked?()
            return
        }
        guard let next = ModulaPhotoPickerRules.toggled(selection: selection, id: id, maxSelection: maxSelection) else {
            HapticEngine.shared.play(.warning)
            return
        }
        selection = next
        HapticEngine.shared.play(.selection)
    }

    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    static func presentLimitedPicker() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
    }
}

private struct ModulaPhotoGridCell: View {
    let asset: PHAsset
    let manager: PHCachingImageManager
    let side: CGFloat
    var order: Int?
    var accent: Color
    var reduceMotion: Bool
    var onTap: () -> Void
    @State private var image: UIImage?
    /// True only while PhotoKit says the full tile is still in iCloud:
    /// the badge is a real state, never decoration.
    @State private var inCloud = false
    @Environment(\.displayScale) private var displayScale

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ModulaPhotoGridLayout.cornerRadius, style: .continuous)
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.primary.opacity(0.06)
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay { if order != nil { shape.fill(Color.white.opacity(0.18)) } }
                .overlay {
                    shape.strokeBorder(
                        order != nil ? Color.modulaPrimaryFill : Color.primary.opacity(0.08),
                        lineWidth: order != nil ? 2.5 : 0.8
                    )
                }

                // Numbered selection, in the theme's own primary fill so
                // the order reads in all eight themes.
                ZStack {
                    Circle().fill(order != nil ? Color.modulaPrimaryFill : Color.black.opacity(0.48))
                    Circle().strokeBorder(.white, lineWidth: 1.5)
                    if let order {
                        Text("\(order)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.modulaOnPrimary)
                    }
                }
                .frame(width: 24, height: 24)
                .padding(6)
                .frame(width: side, height: side, alignment: .topTrailing)
                .scaleEffect(order != nil && !reduceMotion ? 1.08 : 1)
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: order)

                if asset.mediaType == .video {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 8, weight: .bold))
                        Text(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(6)
                    .frame(width: side, height: side, alignment: .bottomLeading)
                } else if asset.mediaSubtypes.contains(.photoLive) {
                    Image(systemName: "livephoto")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .padding(6)
                        .frame(width: side, height: side, alignment: .bottomLeading)
                        .accessibilityHidden(true)
                }

                if inCloud {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .padding(6)
                        .frame(width: side, height: side, alignment: .bottomTrailing)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: side, height: side)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(order.map { "Selected, \($0)" } ?? (inCloud ? "In iCloud, downloading" : ""))
        .accessibilityHint("Long press to preview")
        .accessibilityAddTraits(order != nil ? .isSelected : [])
        .contextMenu {
            Button(order != nil ? "Deselect" : "Select", systemImage: order != nil ? "checkmark.circle.fill" : "circle") {
                onTap()
            }
        } preview: {
            ModulaPhotoPreview(asset: asset)
        }
        .task(id: asset.localIdentifier) {
            image = nil
            inCloud = false
            let px = side * displayScale
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            options.resizeMode = .fast
            let stream = AsyncStream<(UIImage?, Bool, Bool)> { continuation in
                let id = manager.requestImage(for: asset, targetSize: CGSize(width: px, height: px), contentMode: .aspectFill, options: options) { image, info in
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    let cloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                    continuation.yield((image, degraded, cloud))
                    if !degraded { continuation.finish() }
                }
                continuation.onTermination = { _ in manager.cancelImageRequest(id) }
            }
            for await (next, degraded, cloud) in stream {
                if let next { image = next }
                inCloud = cloud && degraded
            }
            inCloud = false
        }
    }

    private var accessibilityName: String {
        let kind = asset.mediaType == .video
            ? "Video, \(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))"
            : (asset.mediaSubtypes.contains(.photoLive) ? "Live photo" : "Photo")
        guard let date = asset.creationDate else { return kind }
        return "\(kind), \(date.formatted(date: .abbreviated, time: .omitted))"
    }
}

/// Long-press preview: the real asset at a readable size, loaded with
/// network access so an iCloud photo previews too. A video previews as
/// its poster with its duration said plainly — playback belongs to the
/// composer once it is added, and this never pretends otherwise.
private struct ModulaPhotoPreview: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "icloud.slash").font(.title2).foregroundStyle(.secondary)
                    Text("This one could not be downloaded right now.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(width: 260, height: 200)
            } else {
                ProgressView()
                    .frame(width: 260, height: 200)
                    .accessibilityLabel("Loading preview")
            }
            if asset.mediaType == .video, image != nil {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.caption2.weight(.bold))
                    Text(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(10)
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.resizeMode = .exact
            let loaded: UIImage? = await withCheckedContinuation { cont in
                PHImageManager.default().requestImage(
                    for: asset,
                    targetSize: CGSize(width: 900, height: 900),
                    contentMode: .aspectFit,
                    options: options
                ) { image, info in
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    if !degraded { cont.resume(returning: image) }
                }
            }
            image = loaded
            failed = loaded == nil
        }
    }
}
