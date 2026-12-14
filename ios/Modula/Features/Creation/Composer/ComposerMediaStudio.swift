import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
///   must re-read as an image whose properties carry no GPS, camera or
///   capture-time data before it replaces anything; unreadable is its
///   own state, never "clean". This is the fix the privacy preflight
///   points at: most photos arrive already re-encoded, but a kept
///   original or a file added from Files can still carry it.
/// - Video is re-exported with no source metadata passed to the
///   exporter, then the asset and every track metadata AVFoundation
///   can read are checked for known location identifiers (the
///   QuickTime ©xyz atom included), unidentified items and metadata
///   tracks; any hit throws the export away and the draft is
///   unchanged. That is the whole claim: a new container can still
///   carry its own timestamps and encoder details. A video carrying
///   subtitle or caption tracks is refused outright rather than
///   silently losing them.
/// - GIFs and animated images are not byte-edited, because re-encoding
///   would flatten the animation. The label is not trusted alone: a
///   known still type is required and the bytes themselves are sniffed
///   (GIF, APNG and animated WebP containers, ImageIO type and frame
///   count) before any decode. Subtitles are not offered: on-device
///   transcription exists (Stories), but a post attachment has no
///   subtitle track contract on the server, so there is nowhere honest
///   to put one.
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
    case animatedImage
    case unreadablePhoto
    case missingFile
    case accountChanged
    case metadataSurvived
    case subtitleTracksPresent
    case tooLarge
    case oldFileNotDeleted
    case exportFailed
}

/// What a photo's image properties actually say. Unreadable is a state
/// of its own: a file whose properties cannot be read has not been
/// shown to be clean, in the sheet or in the post-encode proof.
enum ComposerPhotoMetadataState: Equatable, Sendable {
    case present
    case absent
    case unreadable
}

/// What a photo's bytes actually are, whatever the draft calls them.
enum ComposerPhotoByteState: Equatable, Sendable {
    case still
    case animatedOrGIF
    case unreadableOrUnsupported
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

    /// The still types the studio can re-encode, by label and by the
    /// type ImageIO reads from the bytes.
    nonisolated static let editableStillMIMETypes: Set<String> = [
        "image/jpeg", "image/png", "image/heic", "image/heif", "image/webp"
    ]

    nonisolated static func normalisedMIMEType(_ raw: String?) -> String? {
        guard let raw,
              let first = raw.split(separator: ";", maxSplits: 1).first else { return nil }
        let mime = first.trimmingCharacters(in: .whitespaces).lowercased()
        return mime.isEmpty ? nil : mime
    }

    /// A still the studio can re-encode. A known still type is
    /// required: no type, an unknown type and GIF are all out, because
    /// a legacy draft with no label could be holding a GIF and the
    /// re-encode would flatten it. The bytes are checked again in
    /// `requireSingleFrameStill`, so a wrong label cannot smuggle an
    /// animation through either.
    static func isEditableStill(_ media: CreationMedia) -> Bool {
        guard media.kind == .image,
              let mime = normalisedMIMEType(media.mimeType) else { return false }
        return editableStillMIMETypes.contains(mime)
    }

    static func isGIF(_ media: CreationMedia) -> Bool {
        media.kind == .image && normalisedMIMEType(media.mimeType) == "image/gif"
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

    /// Properties that were really read: an image ImageIO recognises,
    /// with real dimensions. Anything less is unreadable, not empty.
    nonisolated private static func readablePhotoProperties(_ source: CGImageSource) -> [CFString: Any]? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            return nil
        }
        return properties
    }

    /// The same presence checks the privacy preflight makes, read from
    /// the actual bytes: GPS, camera make or model, capture time.
    /// Bytes that cannot be read as an image come back unreadable, so
    /// neither the sheet nor the post-encode proof can call them clean.
    nonisolated static func photoMetadataState(_ data: Data) -> ComposerPhotoMetadataState {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = readablePhotoProperties(source) else {
            return .unreadable
        }
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty {
            return .present
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFModel] != nil {
            return .present
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           exif[kCGImagePropertyExifDateTimeOriginal] != nil {
            return .present
        }
        return .absent
    }

    // MARK: Photo bytes, not labels

    nonisolated static func photoByteState(_ data: Data) -> ComposerPhotoByteState {
        do {
            try requireSingleFrameStill(data)
            return .still
        } catch ComposerMediaStudioError.animatedImage {
            return .animatedOrGIF
        } catch {
            return .unreadableOrUnsupported
        }
    }

    /// The byte gate every photo edit passes before a decode, whatever
    /// the draft labelled the file. GIF, APNG and animated WebP are
    /// recognised from their containers (ImageIO does not promise a
    /// frame count for all of them), then ImageIO must read exactly
    /// one frame of a known still type with real dimensions. A second
    /// frame in any format — an animated HEIC sequence included — is
    /// an animation here, and anything unreadable or of another type
    /// is refused rather than flattened on a guess.
    nonisolated static func requireSingleFrameStill(_ data: Data) throws {
        if try containerDeclaresAnimation(data) {
            throw ComposerMediaStudioError.animatedImage
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else {
            throw ComposerMediaStudioError.unreadablePhoto
        }
        guard CGImageSourceGetCount(source) == 1 else {
            throw ComposerMediaStudioError.animatedImage
        }
        guard let cfType = CGImageSourceGetType(source),
              let type = UTType(cfType as String) else {
            throw ComposerMediaStudioError.unreadablePhoto
        }
        if type == .gif {
            throw ComposerMediaStudioError.animatedImage
        }
        guard let mime = normalisedMIMEType(type.preferredMIMEType),
              editableStillMIMETypes.contains(mime) else {
            throw ComposerMediaStudioError.notEditable
        }
        guard readablePhotoProperties(source) != nil else {
            throw ComposerMediaStudioError.unreadablePhoto
        }
    }

    /// GIF outright, and the animation chunks a PNG or WebP container
    /// declares. The chunks are walked properly — a substring search
    /// would fire on compressed data that happens to contain the
    /// letters — and a container that cannot be walked is unreadable,
    /// not still.
    nonisolated private static func containerDeclaresAnimation(_ data: Data) throws -> Bool {
        let bytes = [UInt8](data)
        if hasPrefix(bytes, Array("GIF87a".utf8)) || hasPrefix(bytes, Array("GIF89a".utf8)) {
            return true
        }
        if hasPrefix(bytes, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return try pngDeclaresAnimation(bytes)
        }
        if bytes.count >= 12, fourCC(bytes, at: 0) == "RIFF", fourCC(bytes, at: 8) == "WEBP" {
            return try webPDeclaresAnimation(bytes)
        }
        return false
    }

    /// An APNG is a PNG with an acTL chunk. Chunk: big-endian length,
    /// type, data, CRC.
    nonisolated private static func pngDeclaresAnimation(_ bytes: [UInt8]) throws -> Bool {
        var offset = 8
        while true {
            guard offset + 8 <= bytes.count else { throw ComposerMediaStudioError.unreadablePhoto }
            let length = Int(bigEndianUInt32(bytes, at: offset))
            let type = fourCC(bytes, at: offset + 4)
            guard offset + 12 + length <= bytes.count else {
                throw ComposerMediaStudioError.unreadablePhoto
            }
            if type == "acTL" { return true }
            if type == "IEND" { return false }
            offset += 12 + length
        }
    }

    /// Animated WebP declares itself three ways: the VP8X animation
    /// flag, an ANIM chunk, and ANMF frame chunks. Chunk: type,
    /// little-endian length, data padded to an even size, all inside
    /// the RIFF size the file itself declares.
    nonisolated private static func webPDeclaresAnimation(_ bytes: [UInt8]) throws -> Bool {
        let riffEnd = 8 + Int(littleEndianUInt32(bytes, at: 4))
        guard riffEnd >= 12, riffEnd <= bytes.count else {
            throw ComposerMediaStudioError.unreadablePhoto
        }
        var offset = 12
        while offset < riffEnd {
            guard offset + 8 <= riffEnd else { throw ComposerMediaStudioError.unreadablePhoto }
            let type = fourCC(bytes, at: offset)
            let length = Int(littleEndianUInt32(bytes, at: offset + 4))
            let dataStart = offset + 8
            guard dataStart + length <= riffEnd else {
                throw ComposerMediaStudioError.unreadablePhoto
            }
            if type == "ANIM" || type == "ANMF" { return true }
            if type == "VP8X", length >= 1, bytes[dataStart] & 0x02 != 0 { return true }
            offset = dataStart + length + (length % 2)
        }
        return false
    }

    nonisolated private static func hasPrefix(_ bytes: [UInt8], _ prefix: [UInt8]) -> Bool {
        bytes.count >= prefix.count && Array(bytes.prefix(prefix.count)) == prefix
    }

    nonisolated private static func fourCC(_ bytes: [UInt8], at offset: Int) -> String {
        String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self)
    }

    nonisolated private static func bigEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    nonisolated private static func littleEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    /// Crop, size and re-encode one still from the bitmap alone.
    /// Synchronous and heavy: call it off the main actor. The bytes
    /// must first prove they are a single still frame, and the encoded
    /// result must re-read with the sensitive keys absent before it is
    /// returned — metadata surviving, or a result that cannot be
    /// re-read at all, is a failure, never something the caller is
    /// left to discover.
    nonisolated static func processPhoto(
        _ data: Data,
        aspect: ComposerMediaCropAspect,
        focal: CGPoint,
        quality: ComposerPhotoQuality
    ) throws -> PreparedImage {
        try requireSingleFrameStill(data)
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
        // Absent, exactly: present and unreadable both refuse the swap.
        guard photoMetadataState(prepared.data) == .absent else {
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

    /// Location in the spellings QuickTime and MP4 actually use. The
    /// user-data atom is ©xyz — AVFoundation can spell its identifier
    /// with the copyright sign percent-encoded, "udta/%A9xyz" — and
    /// neither form contains "location" or "gps", so both are named.
    /// The mdta ISO 6709 key, the ISO loci box and plain latitude or
    /// longitude keys are named too, rather than hoped for.
    static func isLocationIdentifier(_ identifier: String) -> Bool {
        let lowered = identifier.lowercased()
        return ["location", "gps", "©xyz", "%a9xyz", "iso6709",
                "latitude", "longitude", "coordinate", "/loci"]
            .contains { lowered.contains($0) }
            || lowered == "loci"
    }

    static func containsLocationMetadata(identifiers: [String]) -> Bool {
        identifiers.contains(where: isLocationIdentifier)
    }

    /// The export gate over every metadata item that was read. An item
    /// with no identifier fails it: what cannot be named cannot be
    /// shown not to be location, so it is refused, not dropped.
    static func videoMetadataGatePasses(identifiers: [String?]) -> Bool {
        for identifier in identifiers {
            guard let identifier,
                  !identifier.trimmingCharacters(in: .whitespaces).isEmpty,
                  !isLocationIdentifier(identifier) else {
                return false
            }
        }
        return true
    }

    /// Re-export at the chosen quality with no source metadata passed
    /// to the exporter, then check the result: a video track, a size
    /// the server accepts, no metadata track, and no known location
    /// identifier or unidentified item in the asset or track metadata
    /// AVFoundation can read. The new container's own timestamps and
    /// encoder details are not read and not claimed away. Subtitle,
    /// text or caption tracks refuse the export rather than being
    /// dropped by it. The caller owns the returned temporary file.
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
        // No source metadata is passed to the exporter. The new
        // container still gets its own timestamps and encoder details,
        // which is why the check below claims only what it reads.
        session.metadata = []
        session.shouldOptimizeForNetworkUse = true
        let output = FileManager.default.temporaryDirectory
            .appending(path: "composer-studio-\(UUID().uuidString).mp4")
        do {
            try await session.export(to: output, as: .mp4)
            let exported = AVURLAsset(url: output)
            // Every surface AVFoundation reads, not just the asset:
            // location can sit on a track, and a timed metadata track
            // can carry a whole trail of it, so a metadata track in
            // the result refuses the export on its own. Identifiers
            // are mapped, never compact-mapped — an unidentified item
            // reaches the gate and fails it.
            let tracks = try await exported.load(.tracks)
            guard !tracks.contains(where: { $0.mediaType == .metadata }) else {
                throw ComposerMediaStudioError.metadataSurvived
            }
            var items = try await exported.load(.metadata)
            items += try await exported.load(.commonMetadata)
            for track in tracks {
                items += try await track.load(.metadata)
                items += try await track.load(.commonMetadata)
            }
            guard videoMetadataGatePasses(identifiers: items.map { $0.identifier?.rawValue }) else {
                throw ComposerMediaStudioError.metadataSurvived
            }
            guard let track = tracks.first(where: { $0.mediaType == .video }) else {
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
    @State private var photoMetadata: ComposerPhotoMetadataState?
    @State private var photoBytes: ComposerPhotoByteState?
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
        photoMetadata = nil
        photoBytes = nil
        guard let item = selected, item.kind == .image else { return }
        let url = mediaStore.fileURL(item)
        let loaded = await Task.detached(priority: .userInitiated) {
            () -> (UIImage?, ComposerPhotoMetadataState, ComposerPhotoByteState)? in
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            return (
                ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: 900),
                ComposerMediaStudio.photoMetadataState(data),
                ComposerMediaStudio.photoByteState(data)
            )
        }.value
        guard selected?.filename == item.filename else { return }
        preview = loaded?.0
        photoMetadata = loaded?.1
        photoBytes = loaded?.2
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
        } else if ComposerMediaStudio.isEditableStill(item), photoBytes == .animatedOrGIF {
            Section("Editing the file") {
                Text("The file itself is a GIF or an animated image, whatever the draft calls it, so it is left as it is here: cropping or re-encoding it would flatten the animation. Order and description still apply.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else if ComposerMediaStudio.isEditableStill(item), photoBytes == .unreadableOrUnsupported {
            Section("Editing the file") {
                Text("This file could not be read as a still photo, so nothing here can crop it or say what metadata it carries. It is not treated as clean. Order and description still apply; remove it and add the photo again to edit it.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else if ComposerMediaStudio.isEditableStill(item) {
            photoSection(item)
        } else if item.kind == .image {
            Section("Editing the file") {
                Text("This image has no known still-photo type, so it is not re-encoded here — it could be an animation, and flattening it on a guess would lose it. Order and description still apply; remove it and add it again to edit it.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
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
            if photoMetadata == .present {
                Button("Remove location and camera metadata", systemImage: "location.slash") {
                    Task { await applyPhoto(item, stripOnly: true) }
                }
                .disabled(working)
                Text("This file still carries location, camera or capture-time data. Removing it re-encodes the photo as a JPEG from the picture alone (long edge at most 4096) and re-reads the result before it replaces the draft copy. Your original in Photos or Files is untouched.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if photoMetadata == .absent {
                Label("No location, camera or capture-time metadata in this file's image properties.", systemImage: "checkmark.shield")
                    .font(.subheadline)
            } else if photoMetadata == .unreadable {
                Label("This file's metadata could not be read, so it is not treated as clean.", systemImage: "questionmark.circle")
                    .font(.subheadline)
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
            Text("Videos are otherwise uploaded as they are, so metadata inside the file may travel with it. Re-exporting writes a new MP4 at the chosen quality without passing the original's metadata to the exporter, then checks the new file's asset and track metadata for known location tags before it replaces the draft copy; if one is found, or a metadata item cannot be identified, the export is thrown away. The new file can still carry its own creation time and encoder details. It can take a while and the file size may change. A video with subtitle or caption tracks is refused rather than losing them.")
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
                : "Photo updated. \(prepared.width) by \(prepared.height) pixels, \(size(prepared.data.count)), no location, camera or capture-time metadata in its image properties."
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
            message = "Video re-exported. \(exported.width) by \(exported.height) pixels, \(size(exported.byteCount)), no known location tags in its asset or track metadata."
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
            "The new file still carried metadata, or could not be checked, so it was thrown away and your draft is unchanged."
        case .subtitleTracksPresent:
            "This video carries subtitle or caption tracks, and re-exporting would drop them, so it was left as it is."
        case .tooLarge:
            "The new file would be too large to post, so your draft is unchanged. A smaller quality may fit."
        case .animatedImage:
            "That file is a GIF or an animated image, and re-encoding it would flatten the animation, so it was left as it is."
        case .unreadablePhoto, .notEditable:
            "That file could not be read as a still photo, so your draft is unchanged and nothing was uploaded."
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
