import SwiftUI
import XCTest
@testable import Modula

/// Adaptive post media (2026-12-14): Andrei's nine very tall images
/// must be narrow side-by-side cards, whole and sharp -- not a
/// full-width cropped thumbnail.
final class PostMediaAspectTests: XCTestCase {
    private func item(_ width: CGFloat, _ height: CGFloat, video: Bool = false) -> PostMediaAspectItem {
        PostMediaAspectItem(dimensions: CGSize(width: width, height: height), isVideo: video)
    }

    func testNineVeryTallImagesAreSideBySideCardsWithPeek() {
        // The X evidence: about 0.21:1 cards, three whole plus a peek.
        // The frameless feed overlays no chrome: zero clearance.
        let clearance = PostMediaChromeClearance.zero
        let plan = PostMediaAspectPolicy.plan(
            items: Array(repeating: item(630, 3_000), count: 9),
            containerWidth: 370, context: .feed, clearance: clearance)
        XCTAssertEqual(plan.mode, .carousel)
        XCTAssertFalse(plan.fillsFrame)
        XCTAssertEqual(plan.itemSizes.count, 9)
        let card = plan.itemSizes[0]
        // Whole picture: the box is the picture's own aspect.
        XCTAssertEqual(card.width / card.height, 0.21, accuracy: 0.001)
        XCTAssertEqual(card.height, plan.mediaHeight, accuracy: 0.001)
        XCTAssertLessThan(card.width, 120)
        // Three whole cards fit, and the fourth peeks in.
        let inset = PostMediaAspectPolicy.horizontalInset
        let spacing = PostMediaAspectPolicy.spacing
        let threeWhole = inset + 3 * card.width + 2 * spacing
        XCTAssertLessThan(threeWhole, 370)
        XCTAssertGreaterThan(370 - (threeWhole + spacing), 4)
        // No header/caption/rail room in the frameless feed, and one
        // post is not a screen.
        XCTAssertEqual(plan.topClearance, 0)
        XCTAssertEqual(plan.bottomClearance, 0)
        XCTAssertEqual(plan.trailingClearance, 0)
        XCTAssertEqual(plan.stageHeight, plan.mediaHeight)
        XCTAssertLessThanOrEqual(plan.stageHeight, 700)
    }

    func testSingleTallImageIsWholeAndCapped() {
        let plan = PostMediaAspectPolicy.plan(
            items: [item(630, 3_000)], containerWidth: 370, context: .feed)
        XCTAssertEqual(plan.mode, .singlePreserved)
        XCTAssertEqual(plan.itemSizes[0].width / plan.itemSizes[0].height, 0.21, accuracy: 0.001)
        XCTAssertLessThanOrEqual(plan.mediaHeight, 500)
        XCTAssertLessThan(plan.itemSizes[0].width, 370)
    }

    func testConventionalSingleMediaFillsAtExactAspect() {
        for (width, height) in [(CGFloat(1_080), CGFloat(1_350)), (1_000, 1_000), (1_200, 1_000)] {
            let plan = PostMediaAspectPolicy.plan(
                items: [item(width, height)], containerWidth: 370, context: .feed,
                clearance: PostMediaChromeClearance(top: 62, bottom: 130, trailing: 68))
            XCTAssertEqual(plan.mode, .singleFill)
            XCTAssertTrue(plan.fillsFrame)
            XCTAssertEqual(plan.itemSizes[0].width, 370, accuracy: 0.001)
            XCTAssertEqual(plan.itemSizes[0].width / plan.itemSizes[0].height,
                           width / height, accuracy: 0.001)
            // Fill keeps the designed overlaid chrome: no clearance.
            XCTAssertEqual(plan.stageHeight, plan.mediaHeight, accuracy: 0.001)
        }
    }

    func testWideSquareMixedAndVideoKeepTheirAspect() {
        let wide = PostMediaAspectPolicy.plan(
            items: [item(1_920, 1_080)], containerWidth: 370, context: .feed)
        XCTAssertEqual(wide.mode, .singlePreserved)
        XCTAssertEqual(wide.itemSizes[0].width, 370, accuracy: 0.001)
        XCTAssertEqual(wide.itemSizes[0].height, 370 * 9 / 16, accuracy: 0.01)

        let mixed = PostMediaAspectPolicy.plan(
            items: [item(630, 3_000), item(1_000, 1_000), item(1_920, 1_080), item(1_080, 1_920, video: true)],
            containerWidth: 370, context: .feed)
        XCTAssertEqual(mixed.mode, .carousel)
        let ratios: [CGFloat] = [0.21, 1, 16.0 / 9.0, 9.0 / 16.0]
        for (size, ratio) in zip(mixed.itemSizes, ratios) {
            XCTAssertEqual(size.width / size.height, ratio, accuracy: 0.002)
            XCTAssertLessThanOrEqual(size.width, 370 * PostMediaAspectPolicy.maximumCardWidthFraction + 0.01)
            XCTAssertLessThanOrEqual(size.height, mixed.mediaHeight + 0.01)
        }
        // Even the widest card leaves a peek of the next.
        XCTAssertLessThan(PostMediaAspectPolicy.horizontalInset + mixed.itemSizes[2].width, 370)

        let tallVideo = PostMediaAspectPolicy.plan(
            items: [item(1_080, 1_920, video: true)], containerWidth: 370, context: .detail)
        XCTAssertEqual(tallVideo.mode, .singlePreserved)
        XCTAssertEqual(tallVideo.itemSizes[0].width / tallVideo.itemSizes[0].height, 9.0 / 16.0, accuracy: 0.001)
    }

    func testUnknownDimensionsGetAnHonestFitBox() {
        let single = PostMediaAspectPolicy.plan(
            items: [PostMediaAspectItem(dimensions: nil)], containerWidth: 370, context: .feed)
        XCTAssertEqual(single.mode, .singlePreserved)
        XCTAssertFalse(single.fillsFrame)
        XCTAssertEqual(single.itemSizes[0].width / single.itemSizes[0].height,
                       PostMediaAspectPolicy.unknownRatio, accuracy: 0.001)

        // Invalid dimensions are unknown, not a crash or a fake aspect.
        XCTAssertNil(PostMediaAspectItem(dimensions: CGSize(width: 0, height: 100)).ratio)
        XCTAssertNil(PostMediaAspectItem(dimensions: CGSize(width: CGFloat.infinity, height: 100)).ratio)

        let mixed = PostMediaAspectPolicy.plan(
            items: [item(630, 3_000), PostMediaAspectItem(dimensions: nil)],
            containerWidth: 370, context: .feed)
        XCTAssertEqual(mixed.mode, .carousel)
        XCTAssertLessThanOrEqual(mixed.itemSizes[1].height, mixed.mediaHeight)
    }

    func testExtremeAspectsKeepATargetAndCaps() {
        let sliver = PostMediaAspectPolicy.plan(
            items: [item(100, 4_000), item(100, 4_000)], containerWidth: 370, context: .feed)
        XCTAssertGreaterThanOrEqual(sliver.itemSizes[0].width, 44)
        let banner = PostMediaAspectPolicy.plan(
            items: [item(4_000, 200)], containerWidth: 370, context: .feed)
        XCTAssertGreaterThanOrEqual(banner.itemSizes[0].height, 44)
        XCTAssertTrue(PostMediaAspectPolicy.plan(items: [], containerWidth: 370, context: .feed).itemSizes.isEmpty)
    }

    /// Combined #758 x #759 x #760: detail has its own clearance,
    /// the frameless feed has none, and no rail exists anywhere.
    func testDetailClearanceCoversBarCounterDotsAndSheetLap() {
        let single = PostMediaAspectPolicy.detailClearance(
            topClearance: 110, isCarousel: false, sheetOverlap: 28, typeSize: .large)
        XCTAssertEqual(single.top, 118)
        XCTAssertEqual(single.bottom, 36) // sheet lap + air: sheet covers clearance
        XCTAssertEqual(single.trailing, 0)
        XCTAssertEqual(single.minimumStageHeight, 0)
        let carousel = PostMediaAspectPolicy.detailClearance(
            topClearance: 110, isCarousel: true, sheetOverlap: 28, typeSize: .large)
        XCTAssertGreaterThanOrEqual(carousel.top, 110 + 10 + 28 + 8) // bar + counter
        XCTAssertEqual(carousel.bottom, 28 + 2 + 44 + 8) // lap + dot targets
        // Video: the sheet never laps a player, so no lap room.
        let video = PostMediaAspectPolicy.detailClearance(
            topClearance: 110, isCarousel: false, sheetOverlap: 0, typeSize: .large)
        XCTAssertEqual(video.bottom, 8)
        // Accessibility counter text gets real room.
        let largest = PostMediaAspectPolicy.detailClearance(
            topClearance: 110, isCarousel: true, sheetOverlap: 28, typeSize: .accessibility5)
        XCTAssertGreaterThan(largest.top, carousel.top)
        // Inline gather control is 44 in 8 pt padding, not 52 total.
        XCTAssertGreaterThanOrEqual(PostMediaAspectPolicy.inlineGalleryClearance.top, 60)
        XCTAssertGreaterThanOrEqual(PostMediaAspectPolicy.inlineGalleryClearance.bottom, 26)
        // Detail may be taller than feed for the same tall set.
        let items = Array(repeating: item(630, 3_000), count: 4)
        XCTAssertGreaterThan(
            PostMediaAspectPolicy.plan(items: items, containerWidth: 390, context: .detail).mediaHeight,
            PostMediaAspectPolicy.plan(items: items, containerWidth: 390, context: .feed).mediaHeight)
        // A preserved detail carousel's stage is clearance + media,
        // with every picture whole; a banner grows no rail stage.
        let detail = PostMediaAspectPolicy.plan(
            items: items, containerWidth: 390, context: .detail, clearance: carousel)
        XCTAssertEqual(detail.stageHeight, carousel.top + detail.mediaHeight + carousel.bottom, accuracy: 0.001)
        XCTAssertEqual(detail.itemSizes[0].width / detail.itemSizes[0].height, 0.21, accuracy: 0.001)
        let banner = PostMediaAspectPolicy.plan(
            items: [item(4_000, 200)], containerWidth: 370, context: .feed)
        XCTAssertEqual(banner.stageHeight, 44) // picture target only, no black rail band
        let mixed = PostMediaAspectPolicy.plan(
            items: [item(630, 3_000), item(1_920, 1_080), item(1_080, 1_920, video: true),
                    PostMediaAspectItem(dimensions: nil)],
            containerWidth: 390, context: .detail, clearance: carousel)
        XCTAssertEqual(mixed.mode, .carousel)
        XCTAssertEqual(mixed.trailingClearance, 0)
    }

    // MARK: Sharp sources

    private func attachment(
        id: String = "a1",
        dimensions: CGSize? = CGSize(width: 630, height: 3_000),
        thumbnail: Bool = true, preview: Bool = true, original: Bool = true,
        byteSize: Int64? = 2_000_000
    ) -> ModulaAttachment {
        ModulaAttachment(
            id: id, kind: .image,
            remoteURL: original ? URL(string: "https://api.example.test/v1/attachments/\(id)/content") : nil,
            previewURL: preview ? URL(string: "https://api.example.test/v1/attachments/\(id)/preview") : nil,
            thumbnailURL: thumbnail ? URL(string: "https://api.example.test/v1/attachments/\(id)/thumbnail") : nil,
            byteSize: byteSize,
            dimensions: dimensions)
    }

    private func request(
        _ attachment: ModulaAttachment, _ size: CGSize, dataSaver: Bool = false
    ) -> PostMediaImageRequest {
        PostMediaAspectPolicy.imageRequest(
            for: attachment, displaySize: size, scale: 3, dataSaver: dataSaver)
    }

    func testTallCardNeverLoadsThe480Thumbnail() {
        // The blur root cause: 480 px long edge is about 100 px wide
        // for this image. A 470 pt card at 3x needs 1,410 px and the
        // 1,280 px preview is the smallest sharp source -- the old
        // test expected the original here and failed by arithmetic
        // (review 6339124461 blocker 1); never-the-thumbnail is the
        // point, and the boundary is tested below.
        let request = request(attachment(), CGSize(width: 99, height: 470))
        XCTAssertEqual(request.tier, .preview)
        XCTAssertTrue(request.cacheKey.contains("post-image-v2:preview"))
        XCTAssertFalse(request.cacheKey.hasSuffix("feed-image"))
        XCTAssertGreaterThanOrEqual(request.maximumPixelSize, 470 * 3)
        XCTAssertLessThanOrEqual(request.maximumPixelSize, 2_048)
    }

    /// Both sides of the preview/original threshold, and the feed
    /// cap stays on the preview instead of a 3 percent cliff.
    func testPreviewOriginalBoundary() {
        // 533 x 3 x 0.80 = 1,279.2 <= 1,280; 534 x 3 x 0.80 = 1,281.6.
        XCTAssertEqual(request(attachment(), CGSize(width: 112, height: 533)).tier, .preview)
        XCTAssertEqual(request(attachment(), CGSize(width: 112, height: 534)).tier, .original)
        // Tallest feed card: 500 pt at 3x is the preview, not an
        // original download on every visible card.
        XCTAssertEqual(request(attachment(), CGSize(width: 105, height: 500)).tier, .preview)
    }

    func testOriginalDownloadsAreGuarded() {
        let detail = CGSize(width: 126, height: 600)
        XCTAssertEqual(request(attachment(), detail).tier, .original)
        // Data Saver, an oversize original and an unknown size all
        // stay on the preview; the viewer can still ask for it.
        XCTAssertEqual(request(attachment(), detail, dataSaver: true).tier, .preview)
        XCTAssertEqual(request(attachment(byteSize: 20_000_000), detail).tier, .preview)
        XCTAssertEqual(request(attachment(byteSize: nil), detail).tier, .preview)
        // Derivatives are never enlarged: a 1,000 px original's
        // preview is its full size, so the original adds nothing.
        XCTAssertEqual(request(
            attachment(dimensions: CGSize(width: 500, height: 1_000)), detail).tier, .preview)
        // No derivative at all: the original is the only source.
        XCTAssertEqual(request(
            attachment(thumbnail: false, preview: false, byteSize: nil),
            CGSize(width: 370, height: 370), dataSaver: true).tier, .original)
    }

    func testSmallestSharpDerivativeWins() {
        // A gathered tile is sharp from the thumbnail.
        XCTAssertEqual(request(attachment(), CGSize(width: 80, height: 120)).tier, .thumbnail)
        // A conventional card is sharp from the 1,280 px preview.
        XCTAssertEqual(request(
            attachment(dimensions: CGSize(width: 1_080, height: 1_350)),
            CGSize(width: 370, height: 462)).tier, .preview)
        // Without an original, the largest derivative there is.
        XCTAssertEqual(request(
            attachment(original: false), CGSize(width: 126, height: 600)).tier, .preview)
        // Without a preview, a card-size image goes to the original.
        XCTAssertEqual(request(
            attachment(preview: false), CGSize(width: 370, height: 370)).tier, .original)
    }

    /// Review blocker 3: prefetch plans the post's actual set with
    /// the card's clearance, so it is the card's own request -- and
    /// an original-tier card is never prefetched.
    func testPrefetchAgreesWithTheCard() {
        let pages = (0..<9).map { attachment(id: "a\($0)") }
        let clearance = PostMediaChromeClearance.zero
        let plan = PostMediaAspectPolicy.plan(
            items: pages.map(PostMediaAspectItem.init),
            containerWidth: FramelessFeedPostPolicy.mediaWidth(rowWidth: 402), context: .feed, clearance: clearance)
        for index in [0, 1, 8] {
            let prefetch = PostMediaAspectPolicy.prefetchImageRequest(
                attachments: pages, index: index, containerWidth: FramelessFeedPostPolicy.mediaWidth(rowWidth: 402),
                clearance: clearance, scale: 3, dataSaver: false)
            XCTAssertEqual(prefetch, request(pages[index], plan.itemSizes[index]))
            XCTAssertEqual(prefetch?.tier, .preview)
        }
        // A detail-size fill that really needs the original on screen
        // is not warmed ahead of the scroll.
        let big = attachment(dimensions: CGSize(width: 1_600, height: 2_000))
        XCTAssertNil(PostMediaAspectPolicy.prefetchImageRequest(
            attachments: [big], index: 0, containerWidth: 800,
            clearance: clearance, scale: 3, dataSaver: false))
        XCTAssertNil(PostMediaAspectPolicy.prefetchImageRequest(
            attachments: pages, index: 9, containerWidth: FramelessFeedPostPolicy.mediaWidth(rowWidth: 402),
            clearance: clearance, scale: 3, dataSaver: false))
    }
}
