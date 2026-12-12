import CoreGraphics
import CoreImage
import Foundation
import Vision

/// Find 167: on-device redaction for post-composer still images.
///
/// Rectangles only. Face detection here is `VNDetectFaceRectanglesRequest`
/// — where a face-shaped region is, never who it is: no recognition, no
/// templates, no identity, and nothing about faces or text is logged, sent,
/// or written into alt text or draft sync. Boxes live in the editor's
/// memory and in the painted bitmap, nowhere else.
///
/// The only treatment is an opaque cover painted into the bitmap. Blur and
/// pixelation are deliberately absent: both can be partially reversed for
/// text and faces, and a "share safely" tool must not offer a treatment
/// that looks safe and is not.
struct RedactionBox: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case faceSuggestion
        case textSuggestion
        case manual
    }

    var id = UUID()
    /// Normalised to the upright image, origin top-left.
    var rect: CGRect
    var source: Source
}

enum ImageRedactionError: Error, Equatable {
    case refused(ImageRedaction.Refusal)
    case noBoxes
    case missingOriginal
    case accountChanged
    case originalNotDeleted
    case tooLarge
}

enum ImageRedaction {
    enum Refusal: Equatable, Sendable {
        /// Stories, reels, video and the rest are out of v1 scope.
        case unsupportedSurface
        /// Video, GIF, documents: still images only.
        case notStillImage
        /// Bytes may already have reached the server (a remote id, an
        /// upload session, or an upload that started). Redacting the local
        /// copy could not truthfully claim the original never left.
        case alreadyUploaded
    }

    static func supports(draftKind: CreationKind) -> Bool {
        draftKind == .post || draftKind == .photo || draftKind == .carousel
    }

    /// Nil when this item may be redacted. Checked when the editor is
    /// offered and again at apply time, because an upload can start (or a
    /// session can be persisted) while the editor is open.
    static func refusal(media: CreationMedia, draftKind: CreationKind) -> Refusal? {
        guard supports(draftKind: draftKind) else { return .unsupportedSurface }
        guard media.kind == .image else { return .notStillImage }
        if let mime = media.mimeType?.lowercased(),
           !["image/jpeg", "image/png", "image/heic", "image/heif", "image/webp"].contains(mime) {
            return .notStillImage
        }
        if media.remoteAttachmentID != nil || media.uploadSessionID != nil || media.pendingAttachmentID != nil {
            return .alreadyUploaded
        }
        switch media.uploadState {
        case .uploading, .processing, .ready, .failed, .cancelled:
            // Failed and cancelled included on purpose: both are uploads
            // that started (cancelled is only ever produced from an
            // uploading item), so bytes may already have been delivered,
            // and the client cannot prove otherwise.
            return .alreadyUploaded
        case .local, .preparing, .readyToUpload, nil:
            return nil
        }
    }

    // MARK: - Geometry

    /// The part of `rect` that is on the image, or nil when nothing usable
    /// is. Degenerate slivers are refused rather than painted as a line the
    /// user thinks is a cover.
    static func clamped(_ rect: CGRect) -> CGRect? {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clipped = rect.standardized.intersection(unit)
        guard !clipped.isNull, clipped.width >= 0.005, clipped.height >= 0.005 else { return nil }
        return clipped
    }

    /// Detection rectangles hug what was detected; a cover should not.
    /// Padded by a share of the box plus a floor, then clamped.
    static func padded(_ rect: CGRect) -> CGRect? {
        clamped(rect.insetBy(
            dx: -(rect.width * 0.18 + 0.01),
            dy: -(rect.height * 0.18 + 0.01)
        ))
    }

    /// Vision reports normalised rectangles with a bottom-left origin;
    /// the editor and the bitmap work top-left.
    static func topLeft(_ visionRect: CGRect) -> CGRect {
        CGRect(x: visionRect.minX, y: 1 - visionRect.maxY, width: visionRect.width, height: visionRect.height)
    }

    // MARK: - Suggestions (on device, user-confirmed)

    /// Face and text rectangles as suggestions only. The caller shows them
    /// unapplied; nothing is covered until the user says so, and manual
    /// boxes are always available because detection misses things.
    /// Synchronous and heavy: call it off the main actor.
    nonisolated static func suggestions(in data: Data) throws -> [RedactionBox] {
        let image = try MediaPreparation.uprightBitmap(data, maxPixel: 2048)
        let faces = VNDetectFaceRectanglesRequest()
        let text = VNDetectTextRectanglesRequest()
        text.reportCharacterBoxes = false
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try handler.perform([faces, text])
        var boxes: [RedactionBox] = []
        for observation in (faces.results ?? []).prefix(50) {
            if let rect = padded(topLeft(observation.boundingBox)) {
                boxes.append(RedactionBox(rect: rect, source: .faceSuggestion))
            }
        }
        for observation in (text.results ?? []).prefix(50) {
            if let rect = padded(topLeft(observation.boundingBox)) {
                boxes.append(RedactionBox(rect: rect, source: .textSuggestion))
            }
        }
        return boxes
    }

    // MARK: - Flatten (fail-closed)

    /// Decode upright, paint every box opaque black into the bitmap, and
    /// re-encode through `MediaPreparation`, so location and camera
    /// metadata are gone whatever the keep-original setting says. There is
    /// no fallback to the original bytes on any failure — the caller keeps
    /// the editor open and uploads nothing.
    nonisolated static func flatten(
        _ data: Data,
        boxes: [RedactionBox],
        maxPixel: CGFloat = 2048,
        maxBytes: Int = 14_000_000
    ) throws -> PreparedImage {
        let rects = boxes.compactMap { clamped($0.rect) }
        guard !rects.isEmpty, rects.count == boxes.count else { throw ImageRedactionError.noBoxes }
        let bitmap = try MediaPreparation.uprightBitmap(data, maxPixel: maxPixel)
        let width = CGFloat(bitmap.width)
        let height = CGFloat(bitmap.height)
        var output = CIImage(cgImage: bitmap)
        let extent = output.extent
        for rect in rects {
            // Round outward to whole pixels so the cover never ends a
            // fraction of a pixel short of what the editor showed, then
            // flip into Core Image's bottom-left coordinates.
            let minX = (rect.minX * width).rounded(.down)
            let maxX = (rect.maxX * width).rounded(.up)
            let minY = (rect.minY * height).rounded(.down)
            let maxY = (rect.maxY * height).rounded(.up)
            let pixelRect = CGRect(
                x: extent.minX + minX,
                y: extent.minY + (height - maxY),
                width: maxX - minX,
                height: maxY - minY
            )
            output = CIImage(color: .black).cropped(to: pixelRect).composited(over: output)
        }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let flattened = context.createCGImage(output, from: extent) else {
            throw MediaPreparationError.unsupported
        }
        for quality: CGFloat in [0.86, 0.78, 0.7, 0.62] {
            let prepared = try MediaPreparation.preparedJPEG(flattened, quality: quality)
            if prepared.data.count <= maxBytes { return prepared }
        }
        throw ImageRedactionError.tooLarge
    }

    // MARK: - Apply, in two phases

    /// Phase one, safe off the main actor: re-check eligibility, read the
    /// draft copy, flatten. Throws rather than ever returning the original.
    nonisolated static func prepare(
        media: CreationMedia,
        draftKind: CreationKind,
        boxes: [RedactionBox],
        mediaStore: DraftMediaStore,
        maxPixel: CGFloat = 2048
    ) throws -> PreparedImage {
        if let refusal = refusal(media: media, draftKind: draftKind) {
            throw ImageRedactionError.refused(refusal)
        }
        guard let data = try mediaStore.read(media), !data.isEmpty else {
            throw ImageRedactionError.missingOriginal
        }
        return try flatten(data, boxes: boxes, maxPixel: maxPixel)
    }

    /// The account the editor opened under must still be the account in
    /// front of the user. A switch mid-edit refuses the apply outright
    /// rather than writing into a draft nobody is looking at.
    static func ensureCurrent(expected: String, current: String?) throws {
        guard !expected.isEmpty, current == expected else { throw ImageRedactionError.accountChanged }
    }

    /// Phase two, with no suspension between the caller's re-validation
    /// and this write: the redacted photo is a **new** draft media id with
    /// no upload state, and the unredacted draft file is deleted and
    /// proven gone. If it cannot be deleted, the new file is removed and
    /// the apply fails — the draft is never left pointing at a redaction
    /// while the original quietly survives beside it.
    static func commit(
        replacing media: CreationMedia,
        prepared: PreparedImage,
        accountID: String,
        mediaStore: DraftMediaStore
    ) throws -> CreationMedia {
        guard CreationAttachmentPolicy.accepts(mimeType: prepared.mimeType, byteCount: prepared.data.count) else {
            throw ImageRedactionError.tooLarge
        }
        var redacted = try mediaStore.importJPEG(
            prepared.data,
            accountID: accountID,
            width: prepared.width,
            height: prepared.height
        )
        // The user's own description and sensitive flag carry over; nothing
        // detection found is added to either. Upload identity does not:
        // a fresh id, no remote attachment, no session, no checksum.
        redacted.altText = media.altText
        redacted.sensitive = media.sensitive
        mediaStore.remove(media)
        if FileManager.default.fileExists(atPath: mediaStore.fileURL(media).path) {
            mediaStore.remove(redacted)
            throw ImageRedactionError.originalNotDeleted
        }
        return redacted
    }
}
