import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Modula

/// Find 167: on-device redaction, post-composer stills only.
///
/// The load-bearing claims are the fail-closed ones: the cover is painted
/// into the bitmap, metadata is gone even from a keep-original file, the
/// unredacted draft copy is deleted, an item whose bytes may already have
/// reached the server is refused, and a failure never falls back to the
/// original. Vision itself is not exercised here beyond a corrupt-input
/// refusal — detection quality is Andrei's on-phone check, and no
/// simulator result is claimed for it.
final class Find167RedactionTests: XCTestCase {

    // MARK: - Eligibility

    func testOnlyLocalPostStillsMayBeRedacted() {
        let still = media()
        XCTAssertNil(ImageRedaction.refusal(media: still, draftKind: .post))
        XCTAssertNil(ImageRedaction.refusal(media: still, draftKind: .photo))
        XCTAssertNil(ImageRedaction.refusal(media: still, draftKind: .carousel))
        for kind in [CreationKind.story, .reel, .video, .movie, .audio, .link, .poll] {
            XCTAssertEqual(ImageRedaction.refusal(media: still, draftKind: kind), .unsupportedSurface, "\(kind)")
        }
        var gif = media(); gif.mimeType = "image/gif"
        XCTAssertEqual(ImageRedaction.refusal(media: gif, draftKind: .post), .notStillImage)
        var video = media(); video.kind = .video; video.mimeType = "video/mp4"
        XCTAssertEqual(ImageRedaction.refusal(media: video, draftKind: .post), .notStillImage)
        var document = media(); document.kind = .pdf; document.mimeType = "application/pdf"
        XCTAssertEqual(ImageRedaction.refusal(media: document, draftKind: .post), .notStillImage)
    }

    func testAnythingThatMayHaveReachedTheServerIsRefused() {
        var remote = media(); remote.remoteAttachmentID = "attachment-1"
        var session = media(); session.uploadSessionID = "session-1"
        var pending = media(); pending.pendingAttachmentID = "pending-1"
        for item in [remote, session, pending] {
            XCTAssertEqual(ImageRedaction.refusal(media: item, draftKind: .photo), .alreadyUploaded)
        }
        // Failed and cancelled included: both started uploading, and the
        // client cannot prove no bytes arrived.
        for state in [DraftAttachmentState.uploading, .processing, .ready, .failed, .cancelled] {
            var item = media(); item.uploadState = state
            XCTAssertEqual(ImageRedaction.refusal(media: item, draftKind: .photo), .alreadyUploaded, "\(state)")
        }
    }

    // MARK: - Geometry

    func testBoxesAreClampedPaddedAndVisionRectsFlipped() {
        XCTAssertNil(ImageRedaction.clamped(CGRect(x: 0.5, y: 0.5, width: 0.001, height: 0.4)))
        XCTAssertNil(ImageRedaction.clamped(CGRect(x: 2, y: 2, width: 0.5, height: 0.5)))
        let clipped = ImageRedaction.clamped(CGRect(x: -0.2, y: 0.1, width: 0.5, height: 0.5))
        XCTAssertEqual(clipped?.minX ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(clipped?.width ?? -1, 0.3, accuracy: 0.0001)
        let detected = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let padded = ImageRedaction.padded(detected)
        XCTAssertNotNil(padded)
        XCTAssertTrue(padded!.contains(detected))
        XCTAssertGreaterThan(padded!.width, detected.width)
        // Vision bottom-left: a face near the top of the photo has a high y.
        let flipped = ImageRedaction.topLeft(CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.15))
        XCTAssertEqual(flipped.minY, 0.05, accuracy: 0.0001)
        XCTAssertEqual(flipped.minX, 0.1, accuracy: 0.0001)
    }

    func testEditorGeometryMapsDragsOntoThePhoto() {
        let fitted = ImageRedactionEditor.fittedRect(
            imageSize: CGSize(width: 400, height: 200), in: CGSize(width: 300, height: 300)
        )
        XCTAssertEqual(fitted, CGRect(x: 0, y: 75, width: 300, height: 150))
        let drag = ImageRedactionEditor.normalised(
            from: CGPoint(x: 150, y: 150), to: CGPoint(x: 300, y: 300), in: fitted
        )
        // Clipped to the photo, not the letterbox around it.
        XCTAssertEqual(drag, CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertNil(ImageRedactionEditor.normalised(
            from: CGPoint(x: 10, y: 0), to: CGPoint(x: 100, y: 50), in: fitted
        ))
    }

    // MARK: - Flatten

    func testCoverIsOpaqueInTheExportedBitmap() throws {
        let source = try jpeg(width: 400, height: 400)
        let box = RedactionBox(rect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), source: .manual)
        let prepared = try ImageRedaction.flatten(source, boxes: [box])
        XCTAssertEqual(prepared.width, 400)
        XCTAssertEqual(prepared.height, 400)
        XCTAssertEqual(prepared.mimeType, "image/jpeg")
        // Centre and well inside each edge of the cover: black, not a blur
        // of the white underneath. JPEG ringing is allowed only a few
        // levels, and only the interior is sampled.
        for point in [CGPoint(x: 200, y: 200), CGPoint(x: 120, y: 120), CGPoint(x: 280, y: 280),
                      CGPoint(x: 120, y: 280), CGPoint(x: 280, y: 120)] {
            let pixel = try sample(prepared.data, at: point)
            XCTAssertLessThan(max(pixel.r, pixel.g, pixel.b), 24, "cover at \(point)")
        }
        let outside = try sample(prepared.data, at: CGPoint(x: 30, y: 30))
        XCTAssertGreaterThan(min(outside.r, outside.g, outside.b), 200, "the rest of the photo survives")
    }

    func testFlattenRefusesNoBoxesDegenerateBoxesAndCorruptBytes() throws {
        let source = try jpeg(width: 100, height: 100)
        XCTAssertThrowsError(try ImageRedaction.flatten(source, boxes: []))
        XCTAssertThrowsError(try ImageRedaction.flatten(
            source,
            boxes: [RedactionBox(rect: CGRect(x: 0.5, y: 0.5, width: 0, height: 0.5), source: .manual)]
        ))
        // One good box does not excuse one that cannot be painted.
        XCTAssertThrowsError(try ImageRedaction.flatten(
            source,
            boxes: [
                RedactionBox(rect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3), source: .manual),
                RedactionBox(rect: CGRect(x: 3, y: 3, width: 0.3, height: 0.3), source: .manual)
            ]
        ))
        XCTAssertThrowsError(try ImageRedaction.flatten(
            Data("not an image".utf8),
            boxes: [RedactionBox(rect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3), source: .manual)]
        ))
        XCTAssertThrowsError(try ImageRedaction.suggestions(in: Data("not an image".utf8)))
    }

    func testMetadataIsStrippedFromAKeepOriginalFile() throws {
        // flatten takes no keep-original input at all: a draft file that
        // skipped preparation because that setting was on still comes out
        // re-encoded from the bitmap alone.
        let source = try jpeg(width: 200, height: 200, withMetadata: true)
        let before = try properties(source)
        XCTAssertNotNil(before[kCGImagePropertyGPSDictionary], "fixture really carries GPS")
        let prepared = try ImageRedaction.flatten(
            source,
            boxes: [RedactionBox(rect: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4), source: .manual)]
        )
        let after = try properties(prepared.data)
        XCTAssertNil(after[kCGImagePropertyGPSDictionary])
        let tiff = after[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertNil(tiff?[kCGImagePropertyTIFFMake])
        let exif = after[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
    }

    func testOrientationIsAppliedBeforeBoxesArePainted() throws {
        // Stored 400x200 with EXIF orientation 6: upright it is 200x400,
        // and a box over the upright top must land at the top of the export.
        let source = try jpeg(width: 400, height: 200, orientation: 6)
        let prepared = try ImageRedaction.flatten(
            source,
            boxes: [RedactionBox(rect: CGRect(x: 0, y: 0, width: 1, height: 0.25), source: .manual)]
        )
        XCTAssertEqual(prepared.width, 200)
        XCTAssertEqual(prepared.height, 400)
        let covered = try sample(prepared.data, at: CGPoint(x: 100, y: 50))
        XCTAssertLessThan(max(covered.r, covered.g, covered.b), 24)
        let clear = try sample(prepared.data, at: CGPoint(x: 100, y: 350))
        XCTAssertGreaterThan(min(clear.r, clear.g, clear.b), 200)
    }

    // MARK: - Apply

    func testCommitWritesANewIdDeletesTheOriginalAndCarriesNoUploadState() throws {
        let store = temporaryStore()
        var item = try store.importData(
            try jpeg(width: 200, height: 200, withMetadata: true),
            accountID: "account-a", kind: .image, mimeType: "image/jpeg",
            originalFilename: "Photo.jpg", width: 200, height: 200
        )
        item.altText = "A street"
        item.sensitive = true
        item.checksum = "old-checksum"
        let originalURL = store.fileURL(item)
        let prepared = try ImageRedaction.prepare(
            media: item, draftKind: .photo,
            boxes: [RedactionBox(rect: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4), source: .faceSuggestion)],
            mediaStore: store
        )
        let redacted = try ImageRedaction.commit(replacing: item, prepared: prepared, accountID: "account-a", mediaStore: store)
        XCTAssertNotEqual(redacted.id, item.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalURL.path), "unredacted draft copy deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(redacted).path))
        XCTAssertNil(redacted.remoteAttachmentID)
        XCTAssertNil(redacted.uploadSessionID)
        XCTAssertNil(redacted.pendingAttachmentID)
        XCTAssertNil(redacted.checksum)
        XCTAssertEqual(redacted.uploadState, .readyToUpload)
        // The user's words carry over; detection adds none of its own.
        XCTAssertEqual(redacted.altText, "A street")
        XCTAssertTrue(redacted.sensitive)
    }

    func testFailureLeavesTheDraftExactlyAsItWas() throws {
        let store = temporaryStore()
        let item = try store.importData(
            Data("corrupt".utf8), accountID: "account-a", kind: .image,
            mimeType: "image/jpeg", originalFilename: "Photo.jpg"
        )
        let folder = store.fileURL(item).deletingLastPathComponent()
        XCTAssertThrowsError(try ImageRedaction.prepare(
            media: item, draftKind: .photo,
            boxes: [RedactionBox(rect: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4), source: .manual)],
            mediaStore: store
        ))
        // No fallback file, no deletion: the editor stays open on the same
        // draft and nothing has been prepared for upload.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
        XCTAssertEqual(try store.read(item), Data("corrupt".utf8))
    }

    func testUploadedItemIsRefusedAtApplyTimeToo() throws {
        let store = temporaryStore()
        var item = try store.importData(
            try jpeg(width: 100, height: 100), accountID: "account-a", kind: .image,
            mimeType: "image/jpeg", originalFilename: "Photo.jpg"
        )
        // A session persisted while the editor was open.
        item.uploadSessionID = "session-1"
        XCTAssertThrowsError(try ImageRedaction.prepare(
            media: item, draftKind: .photo,
            boxes: [RedactionBox(rect: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4), source: .manual)],
            mediaStore: store
        )) { error in
            XCTAssertEqual(error as? ImageRedactionError, .refused(.alreadyUploaded))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(item).path))
    }

    func testAccountSwitchMidEditRefusesTheApply() {
        XCTAssertNoThrow(try ImageRedaction.ensureCurrent(expected: "account-a", current: "account-a"))
        XCTAssertThrowsError(try ImageRedaction.ensureCurrent(expected: "account-a", current: "account-b")) {
            XCTAssertEqual($0 as? ImageRedactionError, .accountChanged)
        }
        XCTAssertThrowsError(try ImageRedaction.ensureCurrent(expected: "account-a", current: nil))
        XCTAssertThrowsError(try ImageRedaction.ensureCurrent(expected: "", current: ""))
    }

    // MARK: - Fixtures

    private func media() -> CreationMedia {
        CreationMedia(
            id: "media-1", kind: .image, filename: "account-a/media-1.jpg", altText: "",
            pixelWidth: 400, pixelHeight: 400, byteCount: 1000, duration: nil, sensitive: false,
            mimeType: "image/jpeg", originalFilename: "Photo.jpg", uploadState: .readyToUpload
        )
    }

    private func temporaryStore() -> DraftMediaStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("find167-\(UUID().uuidString)", isDirectory: true)
        return DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
    }

    private func jpeg(width: Int, height: Int, orientation: Int? = nil, withMetadata: Bool = false) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        )
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        if withMetadata {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 52.75, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 0.4, kCGImagePropertyGPSLongitudeRef: "E"
            ] as [CFString: Any]
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "TestCamera"] as [CFString: Any]
            properties[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:12 07:00:00"
            ] as [CFString: Any]
        }
        CGImageDestinationAddImage(destination, cg, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private func sample(_ data: Data, at point: CGPoint) throws -> (r: Int, g: Int, b: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let crop = try XCTUnwrap(image.cropping(to: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }
}
