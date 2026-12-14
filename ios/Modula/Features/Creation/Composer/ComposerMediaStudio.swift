import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UIKit

/// Composer slice E: the media studio.
///
/// Every control here changes the actual draft or the actual bytes that
/// would upload, on this device, or it is not offered:
///
/// - Order and cover edit `draft.media`, which is sent in order and
///   stored by the server with that position; the first item leads the
///   post, so "Make cover" is a real move to the front, not a flag
///   nothing reads.
/// - A description is the attachment's `caption` on the wire (the one
///   text field the server has for an attachment), read by VoiceOver.
///   There is no separate visible-caption field, so none is invented.
/// - Focal crop and quality re-encode the photo through
///   `MediaPreparation` and swap the draft file. Quality changes the
///   encoded long edge and compression; it never upscales, and a larger
///   choice after a smaller one cannot restore detail already gone.
/// - Removing metadata re-encodes from the bitmap alone and the result
///   is re-read and proven free of GPS, camera and capture-time data
///   before it replaces anything. This is the fix the privacy
///   preflight points at: most photos arrive already re-encoded, but
///   a kept original or a file added from Files can still carry it.
/// - Video is re-exported with no metadata written, then re-read: if
///   location metadata is still there the export is thrown away and
///   the draft is unchanged. A video carrying subtitle or caption
///   tracks is refused outright rather than silently losing them.
/// - GIFs are not byte-edited, because re-encoding would flatten the
///   animation. Subtitles are not offered: on-device transcription
///   exists (Stories), but a post attachment has no subtitle track
///   contract on the server, so there is nowhere honest to put one.
///
/// Byte edits follow the redaction rules (Find 167): an item whose
/// bytes may already have reached the server is refused, the account
/// and acting identity are re-checked after the work, the replacement
/// is a fresh media id with no upload state, and the old draft file is
/// deleted and proven gone. Any failure leaves the draft unchanged.

// MARK: - Choices

enum ComposerMediaCropAspect: String, CaseIterable, Identifiable, Sendable {
    case original, square, portrait, wide, tall

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: "Original"
        case .square: "Square 1:1"
        case .portrait: "Portrait 4:5"
        case .wide: "Wide 16:9"
        case .tall: "Tall 9:16"
        }
    }

    /// Width divided by height; nil keeps the photo's own shape.
    var ratio: CGFloat? {
        switch self {
        case .original: nil
        case .square: 1
        case .portrait: 4.0 / 5.0
        case .wide: 16.0 / 9.0
        case .tall: 9.0 / 16.0
        }
    }
}

enum ComposerPhotoQuality: String, CaseIterable, Identifiable, Sendable {
    case keepSize, high, balanced, dataSaver

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepSize: "Keep current size"
        case .high: "High"
        case .balanced: "Balanced"
        case .dataSaver: "Data saver"
        }
    }

    var maxPixel: CGFloat? {
        switch self {
        case .keepSize: nil
        case .high: 4_096
        case .balanced: 2_048
        case .dataSaver: 1_280
        }
    }

    var compression: CGFloat {
        switch self {
        case .keepSize, .high: 0.90
        case .balanced: 0.84
        case .dataSaver: 0.72
        }
    }

    var detail: String {
        switch self {
        case .keepSize: "Same pixels, re-encoded as JPEG (long edge at most 4096)."
        case .high: "Long edge up to 4096 pixels."
        case .balanced: "Long edge up to 2048 pixels."
        case .dataSaver: "Long edge up to 1280 pixels, smaller file."
        }
    }
}

enum ComposerVideoQuality: String, CaseIterable, Identifiable, Sendable {
    case highest, hd1080, hd720

    var id: String { rawValue }

    var title: String {
        switch self {
        case .highest: "Highest"
        case .hd1080: "1080p"
        case .hd720: "720p"
        }
    }

    var presetName: String {
        switch self {
        case .highest: AVAssetExportPresetHighestQuality
        case .hd1080: AVAssetExportPreset1920x1080
        case .hd720: AVAssetExportPreset1280x720
        }
    }
}

enum ComposerMediaStudioError: Error, Equatable {
    case alreadyUploaded
    case notEditable
    case missingFile
    case accountChanged
    case metadataSurvived
    case subtitleTracksPresent
    case tooLarge
    case oldFileNotDeleted
    case exportFailed
}

// MARK: - Logic and processing

enum ComposerMediaStudio {
    /// Studio photo work never decodes past this long edge, matching the
    /// high-resolution upload cap the composer already uses.
    nonisolated static let photoDecodeCap: CGFloat = 4_096

    // MARK: Eligibility

    /// The Find 167 rule, for any kind: a remote id, an upload session,
    /// or an upload that started (failed and cancelled included) means
    /// bytes may already have reached the server, so editing the local
    /// copy could not truthfully claim the original never left.
    static func hasStartedUpload(_ media: CreationMedia) -> Bool {
        if media.remoteAttachmentID != nil || media.uploadSessionID != nil || media.pendingAttachmentID != nil {
            return true
        }
        switch media.uploadState {
        case .uploading, .processing, .ready, .failed, .cancelled: return true
        case .local, .preparing, .readyToUpload, nil: return false
        }
    }

    /// A still the studio can re-encode. GIF is out on purpose: the
    /// re-encode would flatten the animation.
    static func isEditableStill(_ media: CreationMedia) -> Bool {
        guard media.kind == .image else { return false }
        guard let mime = media.mimeType?.lowercased() else { return true }
        return ["image/jpeg", "image/png", "image/heic", "image/heif", "image/webp"].contains(mime)
    }

    static func isGIF(_ media: CreationMedia) -> Bool {
        media.kind == .image && media.mimeType?.lowercased() == "image/gif"
    }

    // MARK: Order and cover

    /// The first item leads the post, so the cover is a move to the
    /// front with every other item keeping its relative order.
    static func makingCover(_ media: [CreationMedia], id: String) -> [CreationMedia] {
        guard let index = media.firstIndex(where: { $0.id == id }), index != 0 else { return media }
        var result = media
        let item = result.remove(at: index)
        result.insert(item, at: 0)
        return result
    }

    static func moving(_ media: [CreationMedia], id: String, earlier: Bool) -> [CreationMedia] {
        guard let index = media.firstIndex(where: { $0.id == id }) else { return media }
        let target = earlier ? index - 1 : index + 1
        guard media.indices.contains(target) else { return media }
        var result = media
        result.swapAt(index, target)
        return result
    }

    // MARK: Focal crop geometry

    /// The largest rectangle of `aspect` that fits the photo, centred
    /// on the focal point and clamped inside the photo. Normalised,
    /// origin top-left. Original (or a photo already at the aspect)
    /// is the whole photo, and the focal point then changes nothing.
    static func focalCropRect(
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        aspect: ComposerMediaCropAspect,
        focal: CGPoint
    ) -> CGRect {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard imageWidth > 0, imageHeight > 0, let ratio = aspect.ratio else { return whole }
        let photoRatio = imageWidth / imageHeight
        let width: CGFloat
        let height: CGFloat
        if photoRatio > ratio {
            // Photo is wider than the crop: full height, narrower width.
            height = 1
            width = ratio / photoRatio
        } else {
            width = 1
            height = photoRatio / ratio
        }
        let focalX = min(max(focal.x, 0), 1)
        let focalY = min(max(focal.y, 0), 1)
        let x = min(max(focalX - width / 2, 0), 1 - width)
        let y = min(max(focalY - height / 2, 0), 1 - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    // MARK: Photo metadata

    /// The same presence checks the privacy preflight makes, read from
    /// the actual bytes: GPS, camera make or model, capture time.
    nonisolated static func photoHasSensitiveMetadata(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return false
        }
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty {
            return true
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFModel] != nil {
            return true
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           exif[kCGImagePropertyExifDateTimeOriginal] != nil {
            return true
        }
        return false
    }

    /// Crop, size and re-encode one still from the bitmap alone.
    /// Synchronous and heavy: call it off the main actor. The encoded
    /// result is re-read before it is returned — metadata surviving is
    /// a failure, never something the caller is left to discover.
    nonisolated static func processPhoto(
        _ data: Data,
        aspect: ComposerMediaCropAspect,
        focal: CGPoint,
        quality: ComposerPhotoQuality
    ) throws -> PreparedImage {
        let bitmap = try MediaPreparation.uprightBitmap(data, maxPixel: photoDecodeCap)
        let normalised = focalCropRect(
            imageWidth: CGFloat(bitmap.width),
            imageHeight: CGFloat(bitmap.height),
            aspect: aspect,
            focal: focal
        )
        let imageRect = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        let crop = CGRect(
            x: normalised.minX * imageRect.width,
            y: normalised.minY * imageRect.height,
            width: normalised.width * imageRect.width,
            height: normalised.height * imageRect.height
        ).integral.intersection(imageRect)
        guard crop.width >= 8, crop.height >= 8, let cropped = bitmap.cropping(to: crop) else {
            throw MediaPreparationError.unsupported
        }
        let rendered = try render(cropped, maxPixel: quality.maxPixel)
        let prepared = try MediaPreparation.preparedJPEG(rendered, quality: quality.compression)
        guard !photoHasSensitiveMetadata(prepared.data) else {
            throw ComposerMediaStudioError.metadataSurvived
        }
        guard CreationAttachmentPolicy.accepts(mimeType: prepared.mimeType, byteCount: prepared.data.count) else {
            throw ComposerMediaStudioError.tooLarge
        }
        return prepared
    }

    /// Draw the bitmap at its own size or smaller, never larger, on
    /// white so a transparent PNG does not turn black as a JPEG.
    nonisolated private static func render(_ image: CGImage, maxPixel: CGFloat?) throws -> CGImage {
        let longest = max(CGFloat(image.width), CGFloat(image.height))
        let scale: CGFloat
        if let maxPixel, longest > maxPixel {
            scale = maxPixel / longest
        } else {
            scale = 1
        }
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MediaPreparationError.unsupported
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let rendered = context.makeImage() else { throw MediaPreparationError.unsupported }
        return rendered
    }

    // MARK: Video

    struct ExportedVideo: Sendable {
        var url: URL
        var width: Int
        var height: Int
        var duration: TimeInterval
        var byteCount: Int
    }

    /// Location in any of the spellings QuickTime and MP4 use.
    static func containsLocationMetadata(identifiers: [String]) -> Bool {
        identifiers.contains { identifier in
            let lowered = identifier.lowercased()
            return lowered.contains("location") || lowered.contains("gps")
        }
    }

    /// Re-export at the chosen quality with no metadata written, then
    /// prove the result: a video track, a size the server accepts, and
    /// no location metadata. Subtitle, text or caption tracks refuse
    /// the export rather than being dropped by it. The caller owns
    /// the returned temporary file.
    static func exportVideo(at url: URL, quality: ComposerVideoQuality) async throws -> ExportedVideo {
        let asset = AVURLAsset(url: url)
        for mediaType in [AVMediaType.subtitle, .text, .closedCaption] {
            let tracks = try await asset.loadTracks(withMediaType: mediaType)
            if !tracks.isEmpty {
                throw ComposerMediaStudioError.subtitleTracksPresent
            }
        }
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else {
            throw ComposerMediaStudioError.exportFailed
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: quality.presetName) else {
            throw ComposerMediaStudioError.exportFailed
        }
        // Nothing is written: not the source metadata, not a copy of it.
        session.metadata = []
        session.shouldOptimizeForNetworkUse = true
        let output = FileManager.default.temporaryDirectory
            .appending(path: "composer-studio-\(UUID().uuidString).mp4")
        do {
            try await session.export(to: output, as: .mp4)
            let exported = AVURLAsset(url: output)
            let identifiers = try await (exported.load(.metadata) + exported.load(.commonMetadata))
                .compactMap { $0.identifier?.rawValue }
            guard !containsLocationMetadata(identifiers: identifiers) else {
                throw ComposerMediaStudioError.metadataSurvived
            }
            guard let track = try await exported.loadTracks(withMediaType: .video).first else {
                throw ComposerMediaStudioError.exportFailed
            }
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let size = natural.applying(transform)
            let duration = try await exported.load(.duration).seconds
            let bytes = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard duration.isFinite, duration > 0, bytes > 0 else {
                throw ComposerMediaStudioError.exportFailed
            }
            guard CreationAttachmentPolicy.accepts(mimeType: "video/mp4", byteCount: bytes) else {
                throw ComposerMediaStudioError.tooLarge
            }
            return ExportedVideo(
                url: output,
                width: Int(abs(size.width).rounded()),
                height: Int(abs(size.height).rounded()),
                duration: duration,
                byteCount: bytes
            )
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}

// MARK: - Sheet

struct ComposerMediaStudioSheet: View {
    var store: CreationStudioStore
    var mediaStore: DraftMediaStore
    var currentAccountID: @MainActor () -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var description = ""
    @State private var aspect: ComposerMediaCropAspect = .original
    @State private var focalX: Double = 0.5
    @State private var focalY: Double = 0.5
    @State private var photoQuality: ComposerPhotoQuality = .keepSize
    @State private var videoQuality: ComposerVideoQuality = .highest
    @State private var preview: UIImage?
    @State private var photoCarriesMetadata: Bool?
    @State private var working = false
    @State private var message: String?
    @State private var errorMessage: String?

    private var selected: CreationMedia? {
        store.draft.media.first { $0.id == selectedID } ?? store.draft.media.first
    }

    var body: some View {
        Form {
            if store.draft.media.isEmpty {
                Text("Add a photo or video first, then shape it here.")
                    .foregroundStyle(.secondary)
            } else {
                orderSection
                if let item = selected {
                    descriptionSection(item)
                    byteSection(item)
                }
                if working {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Working on this device…").foregroundStyle(.secondary)
                        }
                    }
                } else if let message {
                    Section {
                        Label(message, systemImage: "checkmark.circle")
                            .font(.subheadline)
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .interactiveDismissDisabled(working)
        .navigationTitle("Media studio")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.disabled(working)
            }
        }
        .alert("Nothing was changed", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            if selectedID == nil, let first = store.draft.media.first {
                select(first.id)
            }
        }
        .task(id: selected?.filename ?? "") { await loadSelected() }
        .accessibilityIdentifier("compose.mediaStudio")
    }

    private func select(_ id: String, keepMessage: Bool = false) {
        selectedID = id
        description = store.draft.media.first { $0.id == id }?.altText ?? ""
        aspect = .original
        focalX = 0.5
        focalY = 0.5
        photoQuality = .keepSize
        videoQuality = .highest
        if !keepMessage { message = nil }
    }

    private func loadSelected() async {
        preview = nil
        photoCarriesMetadata = nil
        guard let item = selected, item.kind == .image else { return }
        let url = mediaStore.fileURL(item)
        let loaded = await Task.detached(priority: .userInitiated) { () -> (UIImage?, Bool)? in
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            return (
                ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: 900),
                ComposerMediaStudio.photoHasSensitiveMetadata(data)
            )
        }.value
        guard selected?.filename == item.filename else { return }
        preview = loaded?.0
        photoCarriesMetadata = loaded?.1
    }

    // MARK: Order and cover

    private var orderSection: some View {
        Section {
            ForEach(Array(store.draft.media.enumerated()), id: \.element.id) { index, item in
                Button {
                    select(item.id)
                } label: {
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kindTitle(item) + (index == 0 ? " · Cover" : ""))
                                .font(.subheadline.weight(index == 0 ? .semibold : .regular))
                            Text(facts(item)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if item.id == selected?.id {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(kindTitle(item)) \(index + 1) of \(store.draft.media.count)\(index == 0 ? ", cover" : "")")
                .accessibilityAddTraits(item.id == selected?.id ? .isSelected : [])
            }
            if let item = selected, store.draft.media.count > 1 {
                let index = store.draft.media.firstIndex { $0.id == item.id } ?? 0
                Button("Make cover", systemImage: "photo.on.rectangle") {
                    store.draft.media = ComposerMediaStudio.makingCover(store.draft.media, id: item.id)
                    store.persist()
                    message = "This item now leads the post."
                }
                .disabled(index == 0 || working)
                Button("Move earlier", systemImage: "arrow.up") {
                    store.draft.media = ComposerMediaStudio.moving(store.draft.media, id: item.id, earlier: true)
                    store.persist()
                }
                .disabled(index == 0 || working)
                Button("Move later", systemImage: "arrow.down") {
                    store.draft.media = ComposerMediaStudio.moving(store.draft.media, id: item.id, earlier: false)
                    store.persist()
                }
                .disabled(index >= store.draft.media.count - 1 || working)
            }
        } header: {
            Text("Order and cover")
        } footer: {
            Text("Items are sent in this order. The first item is the cover and is shown first.")
        }
    }

    // MARK: Description

    private func descriptionSection(_ item: CreationMedia) -> some View {
        Section {
            TextField("Describe this item", text: $description, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("compose.mediaStudio.description")
            Text("\(description.trimmingCharacters(in: .whitespacesAndNewlines).count) of \(CreationMedia.descriptionLimit)")
                .font(.caption)
                .foregroundStyle(CreationMedia.descriptionWithinLimit(description) ? Color.secondary : Color.red)
            Button("Save description") {
                store.setAltText(item.id, text: description)
                message = "Description saved."
            }
            .disabled(!CreationMedia.descriptionWithinLimit(description) || description == item.altText || working)
        } header: {
            Text("Description")
        } footer: {
            Text("Sent with the post as this attachment's caption and read by VoiceOver. There is no separate caption shown under the media, so this is the one text an attachment carries.")
        }
    }

    // MARK: Bytes

    @ViewBuilder
    private func byteSection(_ item: CreationMedia) -> some View {
        if ComposerMediaStudio.hasStartedUpload(item) {
            Section("Editing the file") {
                Text("This item has already started uploading, so the original may have reached the server. Order and description still apply; remove it and add it again to crop it or strip its metadata first.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else if ComposerMediaStudio.isGIF(item) {
            Section("Editing the file") {
                Text("A GIF is left as it is here: cropping or re-encoding it would flatten the animation. Order and description still apply.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else if ComposerMediaStudio.isEditableStill(item) {
            photoSection(item)
        } else if item.kind == .video {
            videoSection(item)
        } else {
            Section("Editing the file") {
                Text("Order and description apply to this item. Crop and quality are for photos and video.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func photoSection(_ item: CreationMedia) -> some View {
        Section {
            if let preview {
                cropPreview(preview)
            }
            Picker("Crop", selection: $aspect) {
                ForEach(ComposerMediaCropAspect.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            if aspect != .original {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Focal point, across").font(.subheadline)
                    Slider(value: $focalX, in: 0...1)
                        .accessibilityLabel("Focal point across")
                        .accessibilityValue("\(Int((focalX * 100).rounded())) percent")
                    Text("Focal point, down").font(.subheadline)
                    Slider(value: $focalY, in: 0...1)
                        .accessibilityLabel("Focal point down")
                        .accessibilityValue("\(Int((focalY * 100).rounded())) percent")
                    Text("Tap the photo or use the sliders. The outlined part is what is kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("Quality", selection: $photoQuality) {
                ForEach(ComposerPhotoQuality.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            Text(photoQuality.detail + " A photo is never enlarged, and a larger choice after a smaller one cannot bring detail back.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Apply crop and quality", systemImage: "crop") {
                Task { await applyPhoto(item, stripOnly: false) }
            }
            .disabled(working || (aspect == .original && photoQuality == .keepSize))
            if aspect == .original && photoQuality == .keepSize {
                Text("Choose a crop or a quality first — or use the metadata button below when the file carries any.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let photoCarriesMetadata {
                if photoCarriesMetadata {
                    Button("Remove location and camera metadata", systemImage: "location.slash") {
                        Task { await applyPhoto(item, stripOnly: true) }
                    }
                    .disabled(working)
                    Text("This file still carries location, camera or capture-time data. Removing it re-encodes the photo as a JPEG from the picture alone (long edge at most 4096) and checks the result before it replaces the draft copy. Your original in Photos or Files is untouched.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("No location or camera metadata in this file.", systemImage: "checkmark.shield")
                        .font(.subheadline)
                }
            }
        } header: {
            Text("Photo")
        } footer: {
            Text("Any edit here also leaves location and camera metadata behind, because only the picture is re-encoded.")
        }
    }

    private func cropPreview(_ image: UIImage) -> some View {
        GeometryReader { proxy in
            let fitted = ImageRedactionEditor.fittedRect(imageSize: image.size, in: proxy.size)
            let crop = ComposerMediaStudio.focalCropRect(
                imageWidth: image.size.width,
                imageHeight: image.size.height,
                aspect: aspect,
                focal: CGPoint(x: focalX, y: focalY)
            )
            ZStack(alignment: .topLeading) {
                Color.clear
                Image(uiImage: image)
                    .resizable()
                    .frame(width: fitted.width, height: fitted.height)
                    .offset(x: fitted.minX, y: fitted.minY)
                if aspect != .original {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .frame(width: crop.width * fitted.width, height: crop.height * fitted.height)
                        .offset(x: fitted.minX + crop.minX * fitted.width,
                                y: fitted.minY + crop.minY * fitted.height)
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 10, height: 10)
                        .offset(x: fitted.minX + CGFloat(focalX) * fitted.width - 5,
                                y: fitted.minY + CGFloat(focalY) * fitted.height - 5)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard aspect != .original, fitted.width > 0, fitted.height > 0 else { return }
                        focalX = min(max(Double((value.location.x - fitted.minX) / fitted.width), 0), 1)
                        focalY = min(max(Double((value.location.y - fitted.minY) / fitted.height), 0), 1)
                    }
            )
        }
        .frame(height: 240)
        .accessibilityLabel(aspect == .original
            ? "Photo preview"
            : "Photo preview with the \(aspect.title) crop outlined. Use the focal point sliders to move it.")
    }

    private func videoSection(_ item: CreationMedia) -> some View {
        Section {
            Picker("Quality", selection: $videoQuality) {
                ForEach(ComposerVideoQuality.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            Button("Re-export and remove location metadata", systemImage: "location.slash") {
                Task { await applyVideo(item) }
            }
            .disabled(working)
            Text("Videos are otherwise uploaded as they are, so metadata inside the file may travel with it. Re-exporting writes a new MP4 at the chosen quality with no metadata, then checks that no location data survived before it replaces the draft copy. It can take a while and the file size may change. A video with subtitle or caption tracks is refused rather than losing them.")
                .font(.caption).foregroundStyle(.secondary)
        } header: {
            Text("Video")
        } footer: {
            Text("Subtitles are not added here: a post attachment has no subtitle track on the server yet, so there is nowhere honest to put one.")
        }
    }

    // MARK: Applying, fail-closed

    private struct Snapshot {
        var accountID: String
        var actingActorID: String?
    }

    private func snapshot() throws -> Snapshot {
        guard !store.draft.accountID.isEmpty, currentAccountID() == store.draft.accountID else {
            throw ComposerMediaStudioError.accountChanged
        }
        return Snapshot(accountID: store.draft.accountID, actingActorID: store.draft.actingActorId)
    }

    /// Re-checked after the heavy work, with no suspension between this
    /// and the swap: same account in front of the user, same acting
    /// identity on the draft, item still present and still un-uploaded.
    private func liveIndex(of id: String, snapshot: Snapshot) throws -> Int {
        guard currentAccountID() == snapshot.accountID,
              store.draft.accountID == snapshot.accountID,
              store.draft.actingActorId == snapshot.actingActorID else {
            throw ComposerMediaStudioError.accountChanged
        }
        guard let index = store.draft.media.firstIndex(where: { $0.id == id }) else {
            throw ComposerMediaStudioError.missingFile
        }
        guard !ComposerMediaStudio.hasStartedUpload(store.draft.media[index]) else {
            throw ComposerMediaStudioError.alreadyUploaded
        }
        return index
    }

    private func swap(at index: Int, with replacement: CreationMedia) throws {
        let old = store.draft.media[index]
        mediaStore.remove(old)
        if FileManager.default.fileExists(atPath: mediaStore.fileURL(old).path) {
            mediaStore.remove(replacement)
            throw ComposerMediaStudioError.oldFileNotDeleted
        }
        store.draft.media[index] = replacement
        store.draft.accessibility.altTextByMediaID[old.id] = nil
        if !replacement.altText.isEmpty {
            store.draft.accessibility.altTextByMediaID[replacement.id] = replacement.altText
        }
        store.persist(debounce: false)
    }

    private func applyPhoto(_ item: CreationMedia, stripOnly: Bool) async {
        guard !working else { return }
        working = true
        defer { working = false }
        let chosenAspect = stripOnly ? ComposerMediaCropAspect.original : aspect
        let chosenQuality = stripOnly ? ComposerPhotoQuality.keepSize : photoQuality
        let focal = CGPoint(x: focalX, y: focalY)
        do {
            let taken = try snapshot()
            guard ComposerMediaStudio.isEditableStill(item) else { throw ComposerMediaStudioError.notEditable }
            guard !ComposerMediaStudio.hasStartedUpload(item) else { throw ComposerMediaStudioError.alreadyUploaded }
            let prepared = try await Task.detached(priority: .userInitiated) { [mediaStore] in
                guard let data = try mediaStore.read(item), !data.isEmpty else {
                    throw ComposerMediaStudioError.missingFile
                }
                return try ComposerMediaStudio.processPhoto(
                    data, aspect: chosenAspect, focal: focal, quality: chosenQuality
                )
            }.value
            let index = try liveIndex(of: item.id, snapshot: taken)
            let live = store.draft.media[index]
            var replacement = try mediaStore.importJPEG(
                prepared.data, accountID: taken.accountID,
                width: prepared.width, height: prepared.height
            )
            replacement.altText = live.altText
            replacement.sensitive = live.sensitive
            replacement.originalFilename = "Photo.jpg"
            try swap(at: index, with: replacement)
            select(replacement.id, keepMessage: true)
            message = stripOnly
                ? "Metadata removed. \(prepared.width) by \(prepared.height) pixels, \(size(prepared.data.count))."
                : "Photo updated. \(prepared.width) by \(prepared.height) pixels, \(size(prepared.data.count)), no location or camera metadata."
        } catch {
            errorMessage = describe(error)
        }
    }

    private func applyVideo(_ item: CreationMedia) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let taken = try snapshot()
            guard item.kind == .video else { throw ComposerMediaStudioError.notEditable }
            guard !ComposerMediaStudio.hasStartedUpload(item) else { throw ComposerMediaStudioError.alreadyUploaded }
            let exported = try await ComposerMediaStudio.exportVideo(
                at: mediaStore.fileURL(item), quality: videoQuality
            )
            defer { try? FileManager.default.removeItem(at: exported.url) }
            let index = try liveIndex(of: item.id, snapshot: taken)
            let live = store.draft.media[index]
            var replacement = try mediaStore.importFile(
                at: exported.url, accountID: taken.accountID, kind: .video,
                mimeType: "video/mp4", originalFilename: "Video.mp4",
                width: exported.width, height: exported.height, duration: exported.duration
            )
            replacement.altText = live.altText
            replacement.sensitive = live.sensitive
            try swap(at: index, with: replacement)
            select(replacement.id, keepMessage: true)
            message = "Video re-exported. \(exported.width) by \(exported.height) pixels, \(size(exported.byteCount)), no location metadata."
        } catch {
            errorMessage = describe(error)
        }
    }

    private func describe(_ error: Error) -> String {
        switch error as? ComposerMediaStudioError {
        case .alreadyUploaded:
            "This item has already started uploading, so the original may have reached the server. Remove it and add it again to edit it first."
        case .accountChanged:
            "The account or acting identity changed while you were editing, so nothing was applied."
        case .metadataSurvived:
            "The new file still carried metadata, so it was thrown away and your draft is unchanged."
        case .subtitleTracksPresent:
            "This video carries subtitle or caption tracks, and re-exporting would drop them, so it was left as it is."
        case .tooLarge:
            "The new file would be too large to post, so your draft is unchanged. A smaller quality may fit."
        case .missingFile:
            "That item is no longer in this draft."
        default:
            "That file could not be re-encoded, so your draft is unchanged and nothing was uploaded."
        }
    }

    // MARK: Facts

    private func kindTitle(_ item: CreationMedia) -> String {
        switch item.kind {
        case .image: ComposerMediaStudio.isGIF(item) ? "GIF" : "Photo"
        case .video: "Video"
        case .audio: "Audio"
        case .pdf: "PDF"
        case .document, .unknown: "File"
        }
    }

    private func facts(_ item: CreationMedia) -> String {
        var parts: [String] = []
        if let width = item.pixelWidth, let height = item.pixelHeight, width > 0, height > 0 {
            parts.append("\(width) by \(height)")
        }
        if let duration = item.duration, duration > 0 {
            parts.append(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
        }
        if let bytes = item.byteCount, bytes > 0 {
            parts.append(size(bytes))
        }
        if !item.hasAltText, item.kind == .image || item.kind == .video {
            parts.append("no description")
        }
        return parts.isEmpty ? (item.originalFilename ?? "Attachment") : parts.joined(separator: " · ")
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
