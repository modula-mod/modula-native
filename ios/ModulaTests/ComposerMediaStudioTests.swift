import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Modula

/// Composer slice E: media studio.
///
/// The load-bearing claims are the byte ones: a focal crop really
/// crops around the focal point, quality really changes the encoded
/// size and never upscales, and metadata is proven gone from a file
/// that carried GPS, camera and capture time. Order and cover are
/// plain draft edits, because the wire sends media in order and the
/// first item leads. Video export itself needs a real movie and a
/// phone; what is tested here is the location-identifier check that
/// gates the swap, and no simulator export result is claimed.
final class ComposerMediaStudioTests: XCTestCase {

    // MARK: - Order and cover

    func testMakeCoverMovesToFrontKeepingTheRestInOrder() {
        let media = ["a", "b", "c", "d"].map { item(id: $0) }
        XCTAssertEqual(ComposerMediaStudio.makingCover(media, id: "c").map(\.id), ["c", "a", "b", "d"])
        XCTAssertEqual(ComposerMediaStudio.makingCover(media, id: "a").map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(ComposerMediaStudio.makingCover(media, id: "missing").map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(ComposerMediaStudio.makingCover([], id: "a").map(\.id), [])
    }

    func testMoveEarlierAndLaterStopAtTheEnds() {
        let media = ["a", "b", "c"].map { item(id: $0) }
        XCTAssertEqual(ComposerMediaStudio.moving(media, id: "b", earlier: true).map(\.id), ["b", "a", "c"])
        XCTAssertEqual(ComposerMediaStudio.moving(media, id: "b", earlier: false).map(\.id), ["a", "c", "b"])
        XCTAssertEqual(ComposerMediaStudio.moving(media, id: "a", earlier: true).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(ComposerMediaStudio.moving(media, id: "c", earlier: false).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(ComposerMediaStudio.moving(media, id: "missing", earlier: true).map(\.id), ["a", "b", "c"])
    }

    // MARK: - Eligibility

    func testAnythingThatMayHaveReachedTheServerIsNotByteEdited() {
        XCTAssertFalse(ComposerMediaStudio.hasStartedUpload(item(id: "a")))
        var remote = item(id: "a"); remote.remoteAttachmentID = "attachment-1"
        var session = item(id: "a"); session.uploadSessionID = "session-1"
        var pending = item(id: "a"); pending.pendingAttachmentID = "pending-1"
        for candidate in [remote, session, pending] {
            XCTAssertTrue(ComposerMediaStudio.hasStartedUpload(candidate))
        }
        for state in [DraftAttachmentState.uploading, .processing, .ready, .failed, .cancelled] {
            var candidate = item(id: "a"); candidate.uploadState = state
            XCTAssertTrue(ComposerMediaStudio.hasStartedUpload(candidate), "\(state)")
        }
        for state in [DraftAttachmentState.local, .preparing, .readyToUpload] {
            var candidate = item(id: "a"); candidate.uploadState = state
            XCTAssertFalse(ComposerMediaStudio.hasStartedUpload(candidate), "\(state)")
        }
    }

    func testGIFsAndNonStillsAreNotReEncoded() {
        XCTAssertTrue(ComposerMediaStudio.isEditableStill(item(id: "a")))
        var gif = item(id: "a"); gif.mimeType = "image/gif"
        XCTAssertFalse(ComposerMediaStudio.isEditableStill(gif))
        XCTAssertTrue(ComposerMediaStudio.isGIF(gif))
        var video = item(id: "a"); video.kind = .video; video.mimeType = "video/mp4"
        XCTAssertFalse(ComposerMediaStudio.isEditableStill(video))
        var pdf = item(id: "a"); pdf.kind = .pdf; pdf.mimeType = "application/pdf"
        XCTAssertFalse(ComposerMediaStudio.isEditableStill(pdf))
        for mime in ["image/jpeg", "image/png", "image/heic", "image/webp"] {
            var still = item(id: "a"); still.mimeType = mime
            XCTAssertTrue(ComposerMediaStudio.isEditableStill(still), mime)
        }
    }

    // MARK: - Focal crop geometry

    func testFocalCropIsTheLargestFittingRectClampedInsideThePhoto() {
        // Original is the whole photo wherever the focal point sits.
        XCTAssertEqual(
            ComposerMediaStudio.focalCropRect(imageWidth: 400, imageHeight: 200, aspect: .original, focal: CGPoint(x: 0, y: 1)),
            CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        // Square from a 2:1 photo: full height, half the width.
        let centred = ComposerMediaStudio.focalCropRect(
            imageWidth: 400, imageHeight: 200, aspect: .square, focal: CGPoint(x: 0.5, y: 0.5)
        )
        XCTAssertEqual(centred.width, 0.5, accuracy: 0.0001)
        XCTAssertEqual(centred.height, 1, accuracy: 0.0001)
        XCTAssertEqual(centred.minX, 0.25, accuracy: 0.0001)
        // A focal point at an edge clamps instead of leaving the photo.
        let left = ComposerMediaStudio.focalCropRect(
            imageWidth: 400, imageHeight: 200, aspect: .square, focal: CGPoint(x: 0, y: 0.5)
        )
        XCTAssertEqual(left.minX, 0, accuracy: 0.0001)
        let right = ComposerMediaStudio.focalCropRect(
            imageWidth: 400, imageHeight: 200, aspect: .square, focal: CGPoint(x: 1, y: 0.5)
        )
        XCTAssertEqual(right.maxX, 1, accuracy: 0.0001)
        // Out-of-range focal points are clamped, never trusted.
        let wild = ComposerMediaStudio.focalCropRect(
            imageWidth: 400, imageHeight: 200, aspect: .square, focal: CGPoint(x: 9, y: -3)
        )
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(wild))
        // Wide from a tall photo: full width, a band of the height.
        let wide = ComposerMediaStudio.focalCropRect(
            imageWidth: 200, imageHeight: 400, aspect: .wide, focal: CGPoint(x: 0.5, y: 0)
        )
        XCTAssertEqual(wide.width, 1, accuracy: 0.0001)
        XCTAssertEqual(wide.minY, 0, accuracy: 0.0001)
        XCTAssertEqual(wide.height, 0.5 / (16.0 / 9.0), accuracy: 0.0001)
        // Degenerate input never invents a crop.
        XCTAssertEqual(
            ComposerMediaStudio.focalCropRect(imageWidth: 0, imageHeight: 200, aspect: .square, focal: .zero),
            CGRect(x: 0, y: 0, width: 1, height: 1)
        )
    }

    // MARK: - Photo bytes

    func testCropReallyKeepsTheFocalSideOfThePhoto() throws {
        // Left half red, right half blue. A square crop focussed left
        // must come out red, focussed right blue — the focal point is
        // in the bytes, not in a setting nothing reads.
        let source = try splitJPEG(width: 400, height: 200)
        let left = try ComposerMediaStudio.processPhoto(
            source, aspect: .square, focal: CGPoint(x: 0, y: 0.5), quality: .keepSize
        )
        XCTAssertEqual(left.width, 200)
        XCTAssertEqual(left.height, 200)
        let leftPixel = try sample(left.data, at: CGPoint(x: 100, y: 100))
        XCTAssertGreaterThan(leftPixel.r, 180)
        XCTAssertLessThan(leftPixel.b, 80)

        let right = try ComposerMediaStudio.processPhoto(
            source, aspect: .square, focal: CGPoint(x: 1, y: 0.5), quality: .keepSize
        )
        let rightPixel = try sample(right.data, at: CGPoint(x: 100, y: 100))
        XCTAssertGreaterThan(rightPixel.b, 180)
        XCTAssertLessThan(rightPixel.r, 80)
    }

    func testQualityChangesTheEncodedSizeAndNeverUpscales() throws {
        let source = try noisyJPEG(width: 3000, height: 2000)
        let high = try ComposerMediaStudio.processPhoto(
            source, aspect: .original, focal: CGPoint(x: 0.5, y: 0.5), quality: .high
        )
        let balanced = try ComposerMediaStudio.processPhoto(
            source, aspect: .original, focal: CGPoint(x: 0.5, y: 0.5), quality: .balanced
        )
        let saver = try ComposerMediaStudio.processPhoto(
            source, aspect: .original, focal: CGPoint(x: 0.5, y: 0.5), quality: .dataSaver
        )
        XCTAssertEqual(max(high.width, high.height), 3000, "under the cap, so untouched")
        XCTAssertEqual(max(balanced.width, balanced.height), 2048)
        XCTAssertEqual(max(saver.width, saver.height), 1280)
        XCTAssertLessThan(saver.data.count, balanced.data.count)
        XCTAssertLessThan(balanced.data.count, high.data.count)

        // A small photo stays small at every quality.
        let small = try noisyJPEG(width: 320, height: 240)
        for quality in ComposerPhotoQuality.allCases {
            let prepared = try ComposerMediaStudio.processPhoto(
                small, aspect: .original, focal: CGPoint(x: 0.5, y: 0.5), quality: quality
            )
            XCTAssertEqual(prepared.width, 320, "\(quality)")
            XCTAssertEqual(prepared.height, 240, "\(quality)")
        }
    }

    func testMetadataIsStrippedAndProvenGone() throws {
        let source = try splitJPEG(width: 400, height: 300, withMetadata: true)
        XCTAssertTrue(ComposerMediaStudio.photoHasSensitiveMetadata(source), "fixture really carries it")
        let before = try properties(source)
        XCTAssertNotNil(before[kCGImagePropertyGPSDictionary])

        // Strip only, and every other edit, leaves it behind.
        for (aspect, quality) in [
            (ComposerMediaCropAspect.original, ComposerPhotoQuality.keepSize),
            (.square, .balanced),
            (.wide, .dataSaver)
        ] {
            let prepared = try ComposerMediaStudio.processPhoto(
                source, aspect: aspect, focal: CGPoint(x: 0.5, y: 0.5), quality: quality
            )
            XCTAssertFalse(ComposerMediaStudio.photoHasSensitiveMetadata(prepared.data), "\(aspect) \(quality)")
            let after = try properties(prepared.data)
            XCTAssertNil(after[kCGImagePropertyGPSDictionary], "\(aspect) \(quality)")
            if let tiff = after[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                XCTAssertNil(tiff[kCGImagePropertyTIFFMake])
                XCTAssertNil(tiff[kCGImagePropertyTIFFModel])
            }
            if let exif = after[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                XCTAssertNil(exif[kCGImagePropertyExifDateTimeOriginal])
            }
        }
        // Strip only keeps the pixels it was given.
        let stripped = try ComposerMediaStudio.processPhoto(
            source, aspect: .original, focal: CGPoint(x: 0.5, y: 0.5), quality: .keepSize
        )
        XCTAssertEqual(stripped.width, 400)
        XCTAssertEqual(stripped.height, 300)
    }

    func testCorruptBytesThrowInsteadOfFallingBack() {
        XCTAssertThrowsError(try ComposerMediaStudio.processPhoto(
            Data("not an image".utf8), aspect: .square,
            focal: CGPoint(x: 0.5, y: 0.5), quality: .balanced
        ))
        XCTAssertThrowsError(try ComposerMediaStudio.processPhoto(
            Data(), aspect: .original, focal: .zero, quality: .keepSize
        ))
        XCTAssertFalse(ComposerMediaStudio.photoHasSensitiveMetadata(Data("not an image".utf8)))
    }

    // MARK: - Video gate

    func testLocationIdentifiersAreCaughtInEverySpelling() {
        XCTAssertTrue(ComposerMediaStudio.containsLocationMetadata(
            identifiers: ["com.apple.quicktime.location.ISO6709"]
        ))
        XCTAssertTrue(ComposerMediaStudio.containsLocationMetadata(identifiers: ["mdta/com.apple.quicktime.location.ISO6709"]))
        XCTAssertTrue(ComposerMediaStudio.containsLocationMetadata(identifiers: ["udta/GPS"]))
        XCTAssertTrue(ComposerMediaStudio.containsLocationMetadata(identifiers: ["common/location"]))
        XCTAssertFalse(ComposerMediaStudio.containsLocationMetadata(
            identifiers: ["common/creationDate", "com.apple.quicktime.software"]
        ))
        XCTAssertFalse(ComposerMediaStudio.containsLocationMetadata(identifiers: []))
    }

    func testVideoQualitiesAreRealExportPresets() {
        XCTAssertEqual(Set(ComposerVideoQuality.allCases.map(\.presetName)).count, 3)
        XCTAssertTrue(ComposerVideoQuality.hd720.presetName.contains("1280x720"))
        XCTAssertTrue(ComposerVideoQuality.hd1080.presetName.contains("1920x1080"))
    }

    // MARK: - Fixtures

    private func item(id: String) -> CreationMedia {
        CreationMedia(
            id: id, kind: .image, filename: "account-a/\(id).jpg", altText: "",
            pixelWidth: 400, pixelHeight: 300, byteCount: 1000, duration: nil, sensitive: false,
            mimeType: "image/jpeg", originalFilename: "Photo.jpg", uploadState: .readyToUpload
        )
    }

    private func splitJPEG(width: Int, height: Int, withMetadata: Bool = false) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            UIColor.blue.setFill()
            context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
        return try encode(try XCTUnwrap(image.cgImage), withMetadata: withMetadata)
    }

    /// Detail everywhere, so quality choices differ in bytes and not
    /// only in dimensions. Deterministic: no random fixture.
    private func noisyJPEG(width: Int, height: Int) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            var seed: UInt64 = 0x2545F4914F6CDD1D
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) % 256) / 255
            }
            let cell = 8
            for y in stride(from: 0, to: height, by: cell) {
                for x in stride(from: 0, to: width, by: cell) {
                    UIColor(red: next(), green: next(), blue: next(), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: cell, height: cell))
                }
            }
        }
        return try encode(try XCTUnwrap(image.cgImage), withMetadata: false)
    }

    private func encode(_ cg: CGImage, withMetadata: Bool) throws -> Data {
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        )
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
        if withMetadata {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 52.75, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 0.4, kCGImagePropertyGPSLongitudeRef: "E"
            ] as [CFString: Any]
            properties[kCGImagePropertyTIFFDictionary] = [
                kCGImagePropertyTIFFMake: "TestCamera", kCGImagePropertyTIFFModel: "Test 1"
            ] as [CFString: Any]
            properties[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:14 07:00:00"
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
