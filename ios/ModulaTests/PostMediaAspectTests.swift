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
        let clearance = PostMediaAspectPolicy.immersiveClearance(
            hasText: true, hasReactionSummary: false, isCarousel: true,
            showsCommentStrip: true, isAccessibilitySize: false)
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
        // Chrome never sits on the picture, and one post is not a screen.
        XCTAssertGreaterThan(plan.topClearance, 0)
        XCTAssertGreaterThan(plan.bottomClearance, 100)
        XCTAssertLessThanOrEqual(plan.stageHeight, 700)
        XCTAssertGreaterThan(plan.trailingClearance, 0)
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
        XCTAssertNil(PostMediaAspectItem(dimensions: CGSize(width: .infinity, height: 100)).ratio)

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

    func testAccessibilityTextGetsMoreChromeClearance() {
        let standard = PostMediaAspectPolicy.immersiveClearance(
            hasText: true, hasReactionSummary: true, isCarousel: true,
            showsCommentStrip: true, isAccessibilitySize: false)
        let large = PostMediaAspectPolicy.immersiveClearance(
            hasText: true, hasReactionSummary: true, isCarousel: true,
            showsCommentStrip: true, isAccessibilitySize: true)
        XCTAssertGreaterThan(large.top, standard.top)
        XCTAssertGreaterThan(large.bottom, standard.bottom)
        // Detail may be taller than feed for the same tall set.
        let items = Array(repeating: item(630, 3_000), count: 4)
        XCTAssertGreaterThan(
            PostMediaAspectPolicy.plan(items: items, containerWidth: 390, context: .detail).mediaHeight,
            PostMediaAspectPolicy.plan(items: items, containerWidth: 390, context: .feed).mediaHeight)
    }

    // MARK: Sharp sources

    private func attachment(
        dimensions: CGSize? = CGSize(width: 630, height: 3_000),
        preview: Bool = true, original: Bool = true
    ) -> ModulaAttachment {
        ModulaAttachment(
            id: "a1", kind: .image,
            remoteURL: original ? URL(string: "https://api.example.test/v1/attachments/a1/content") : nil,
            previewURL: preview ? URL(string: "https://api.example.test/v1/attachments/a1/preview") : nil,
            thumbnailURL: URL(string: "https://api.example.test/v1/attachments/a1/thumbnail"),
            dimensions: dimensions)
    }

    func testTallCardNeverLoadsThe480Thumbnail() {
        // The blur root cause: 480 px long edge is about 100 px wide
        // for this image. A ~470 pt card at 3x needs the original.
        let request = PostMediaAspectPolicy.imageRequest(
            for: attachment(), displaySize: CGSize(width: 99, height: 470), scale: 3)
        XCTAssertEqual(request.tier, .original)
        XCTAssertTrue(request.cacheKey.contains("post-image-v2:original"))
        XCTAssertFalse(request.cacheKey.hasSuffix("feed-image"))
        XCTAssertGreaterThanOrEqual(request.maximumPixelSize, 470 * 3)
        XCTAssertLessThanOrEqual(request.maximumPixelSize, 2_048)
    }

    func testSmallestSharpDerivativeWins() {
        // A gathered tile is sharp from the thumbnail.
        XCTAssertEqual(PostMediaAspectPolicy.imageRequest(
            for: attachment(), displaySize: CGSize(width: 80, height: 120), scale: 3).tier, .thumbnail)
        // A conventional card is sharp from the 1,280 px preview --
        // no original download for the last few percent.
        XCTAssertEqual(PostMediaAspectPolicy.imageRequest(
            for: attachment(dimensions: CGSize(width: 1_080, height: 1_350)),
            displaySize: CGSize(width: 370, height: 462), scale: 3).tier, .preview)
        // Without an original, the largest derivative there is.
        XCTAssertEqual(PostMediaAspectPolicy.imageRequest(
            for: attachment(original: false), displaySize: CGSize(width: 99, height: 470), scale: 3).tier, .preview)
        // Without a preview, a card-size image goes to the original.
        XCTAssertEqual(PostMediaAspectPolicy.imageRequest(
            for: attachment(preview: false), displaySize: CGSize(width: 370, height: 370), scale: 3).tier, .original)
    }

    func testPrefetchAgreesWithTheCard() {
        let prefetch = PostMediaAspectPolicy.prefetchImageRequest(
            for: attachment(), containerWidth: 370, scale: 3)
        XCTAssertEqual(prefetch.tier, .original)
        XCTAssertTrue(prefetch.cacheKey.contains("post-image-v2"))
    }
}
