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

/// Find 305A: the system-picker door follows the grid's own video rules,
/// and a Live Photo (image and movie types together) stays a photo.
enum ModulaPhotoPickerRules {
    static func includesVideos(modelIncludesVideos: Bool, allowsVideo: Bool, hasVideoHandler: Bool) -> Bool {
        modelIncludesVideos && allowsVideo && hasVideoHandler
    }

    static func isVideo(_ types: [UTType]) -> Bool {
        types.contains { $0.conforms(to: .movie) } && !types.contains { $0.conforms(to: .image) }
    }
}

@MainActor
final class ModulaPhotoLibraryModel: ObservableObject {
    @Published private(set) var status: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: PHFetchResult<PHAsset> = PHFetchResult()
    @Published private(set) var albums: [ModulaPhotoAlbum] = []
    @Published var album: ModulaPhotoAlbum?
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

    private var options: PHFetchOptions { Self.fetchOptions(includeVideos: includeVideos) }

    nonisolated static func fetchOptions(includeVideos: Bool) -> PHFetchOptions {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.predicate = includeVideos
            ? NSPredicate(format: "mediaType == %d || mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
            : NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        return o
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
        Task { [weak self] in
            let box = await Task.detached(priority: .userInitiated) { Self.buildAlbums(includeVideos: includeVideos) }.value
            guard let self, generation == self.albumGeneration else { return }
            self.albums = box.list
            if self.album?.id == "recents", let fresh = box.list.first { self.album = fresh }
        }
    }

    /// PhotoKit fetches are thread-safe; the box only carries the result back to the main actor.
    private struct AlbumList: @unchecked Sendable { let list: [ModulaPhotoAlbum] }

    nonisolated private static func buildAlbums(includeVideos: Bool) -> AlbumList {
        let options = fetchOptions(includeVideos: includeVideos)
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
    var columns: Int = 4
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

    @State private var showsSystemPicker = false
    @State private var systemPickerItems: [PhotosPickerItem] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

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
            switch ModulaPhotoLibrarySurface.resolve(model.status) {
            case .grid:
                toolbar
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
        .task { await model.prepare() }
        .onChange(of: scenePhase) { _, phase in
            // A grant or revocation made in Settings is real when the
            // person comes back; re-reading the status never prompts.
            if phase == .active { Task { await model.prepare() } }
        }
        // No photo library is configured, so this needs no authorisation
        // and hands back data, not identifiers. Same limit as the grid.
        .photosPicker(
            isPresented: $showsSystemPicker,
            selection: $systemPickerItems,
            maxSelectionCount: maxSelection,
            matching: systemPickerIncludesVideos ? .any(of: [.images, .videos]) : .images
        )
        .onChange(of: systemPickerItems) { _, items in
            guard !items.isEmpty else { return }
            systemPickerItems = []
            onSystemPickerItems?(items)
        }
    }

    /// Not asked yet: two real doors, picker first. Nothing has prompted.
    private var choiceCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(accent)
            if onSystemPickerItems != nil {
                pickerButton
                Text("Modula only sees what you choose. No library access needed.")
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
            showsSystemPicker = true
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
            Menu {
                ForEach(model.albums) { album in
                    Button {
                        model.album = album
                        model.reload(refreshAlbums: false)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Label("\(album.title) (\(album.count))", systemImage: album.id == model.album?.id ? "checkmark" : "photo.on.rectangle")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(model.album?.title ?? "Recents").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12).frame(height: 34)
                .modulaGlass(in: Capsule(), interactive: true)
            }
            .accessibilityLabel("Album")
            Spacer(minLength: 0)
            if onSystemPickerItems != nil {
                Button {
                    showsSystemPicker = true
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
                .accessibilityHint("Opens the system picker. Modula only sees what you choose")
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
                    .foregroundStyle(selection.isEmpty ? Color.primary.opacity(0.75) : Color.modulaOnPrimary)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 14).frame(height: 34)
                    .background { if !selection.isEmpty { Capsule().fill(Color.modulaPrimaryFill) } }
                    .modulaGlass(in: Capsule(), interactive: !selection.isEmpty, prominent: !selection.isEmpty)
            }
            .buttonStyle(.plain)
            .disabled(selection.isEmpty)
            .accessibilityIdentifier("photogrid.add")
        }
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
                Text("Modula only sees what you choose. No library access needed.")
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
            let spacing: CGFloat = 2
            let side = (geo.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: spacing), count: columns), spacing: spacing) {
                    if showsCameraTile, let onCamera {
                        Button(action: onCamera) {
                            ZStack {
                                Rectangle().fill(Color.primary.opacity(0.08))
                                Image(systemName: "camera.fill").font(.title2).foregroundStyle(accent)
                            }
                            .frame(width: side, height: side)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Take photo")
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
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func toggle(_ asset: PHAsset) {
        let id = asset.localIdentifier
        if asset.mediaType == .video, !allowsVideo {
            HapticEngine.shared.play(.warning)
            onVideoBlocked?()
            return
        }
        if let i = selection.firstIndex(of: id) {
            selection.remove(at: i)
        } else if selection.count < maxSelection {
            if maxSelection == 1 { selection = [id] } else { selection.append(id) }
        } else {
            HapticEngine.shared.play(.warning)
            return
        }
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
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(Color.primary.opacity(0.06))
                    }
                }
                .frame(width: side, height: side)
                .clipped()
                .overlay { if order != nil { Color.white.opacity(0.22) } }

                ZStack {
                    Circle().fill(order != nil ? accent : Color.black.opacity(0.25))
                    Circle().strokeBorder(.white, lineWidth: 1.5)
                    if let order {
                        Text("\(order)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 22, height: 22)
                .padding(5)
                .scaleEffect(order != nil && !reduceMotion ? 1.08 : 1)
                .animation(.snappy(duration: 0.18), value: order)

                if asset.mediaType == .video {
                    Text(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(5)
                        .frame(width: side, height: side, alignment: .bottomTrailing)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(asset.mediaType == .video ? "Video" : "Photo")
        .accessibilityValue(order.map { "Selected, \($0)" } ?? "")
        .accessibilityAddTraits(order != nil ? .isSelected : [])
        .task(id: asset.localIdentifier) {
            let px = side * displayScale
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            options.resizeMode = .fast
            let stream = AsyncStream<UIImage> { continuation in
                let id = manager.requestImage(for: asset, targetSize: CGSize(width: px, height: px), contentMode: .aspectFill, options: options) { image, info in
                    if let image { continuation.yield(image) }
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    if !degraded { continuation.finish() }
                }
                continuation.onTermination = { _ in manager.cancelImageRequest(id) }
            }
            for await next in stream { image = next }
        }
    }
}
