import SwiftUI

// MARK: - Adaptive post media (2026-12-14)
//
// Andrei's evidence: the same nine very tall images that X shows as
// narrow side-by-side cards (whole image, bottom caption readable, the
// next card peeking in) were forced by Modula into a full-width
// 4:5-clamped stage, aspect-fill cropped and blurry.
//
// Two separate faults, both fixed here and shared by the immersive
// feed/detail card and the canonical inline renderer:
//
// 1. Geometry. The immersive stage clamped every first attachment to
//    0.8...1.2 and aspect-fill cropped the rest; the inline gallery
//    paged full-width at a fixed 330 pt. The plan below keeps the
//    real aspect of every known attachment: a conventional single
//    image/video (4:5...1.2:1) still fills the card at its *exact*
//    aspect, anything taller or wider is preserved whole inside
//    sensible caps, and several attachments become a side-by-side
//    carousel at one common height, each card as wide as its own
//    aspect makes it, so tall cards sit next to each other with the
//    next one peeking in. Unknown dimensions get an honest 1.2:1
//    fit box -- never an invented aspect, never a crop.
//
// 2. Blur. `ModulaAttachment.bestPreviewURL` prefers the thumbnail,
//    and the server's thumbnail derivative is 480 px on its LONG
//    edge (preview is 1,280 px; see Greenfield attachments
//    derivatives). A 0.21:1 image therefore arrived about 100 px
//    wide and was stretched across a ~1,100 px card. The 1,600 px
//    decode cap was never the limit; the source was. Post media now
//    picks the smallest derivative that is actually sharp at the
//    size on screen (original when neither derivative is), decodes
//    at the pixels that size needs, and uses a v2 cache key -- the
//    old key's disk entry holds the 480 px thumbnail bytes and the
//    pipeline serves disk before network, so reusing it would keep
//    the blur forever.
//
// Sequencing with PR #758 (post screen overhaul): the policy lives
// in this file alone. #758 also edits the immersive media stage
// (detail aspect, scrims, pager identity), so whichever lands second
// keeps #758's detail chrome/scrims and this plan's geometry -- in
// particular #758's detail caption sheet can simply pass a smaller
// bottom clearance to `immersiveClearance`'s call site, and its
// `PostDetailLayoutPolicy.mediaAspectRatio` clamp is superseded for
// media this plan sizes.

/// One attachment reduced to what layout may know about it. Real
/// server dimensions only; `nil` stays `nil`.
struct PostMediaAspectItem: Equatable, Sendable {
    var dimensions: CGSize?
    var isVideo = false

    init(dimensions: CGSize?, isVideo: Bool = false) {
        self.dimensions = dimensions.flatMap {
            $0.width > 0 && $0.height > 0 && $0.width.isFinite && $0.height.isFinite ? $0 : nil
        }
        self.isVideo = isVideo
    }

    init(_ attachment: ModulaAttachment) {
        self.init(dimensions: attachment.dimensions, isVideo: attachment.kind == .video)
    }

    var ratio: CGFloat? { dimensions.map { $0.width / $0.height } }
}

enum PostMediaAspectContext: Equatable, Sendable {
    /// Immersive Home/feed card.
    case feed
    /// Post detail: the person came for this post, so media may be taller.
    case detail
    /// Canonical inline renderer (standard card, quotes, catalogue).
    case inline
}

/// Space the host's overlaid chrome needs so it never sits on the
/// picture -- the bottom caption of a tall card stays readable.
struct PostMediaChromeClearance: Equatable, Sendable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    /// Extra scroll room after the last carousel card, so it can be
    /// scrolled clear of a trailing action rail.
    var trailing: CGFloat = 0

    static let zero = PostMediaChromeClearance()
}

struct PostMediaAspectPlan: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        /// Conventional single item filling the card at its exact aspect.
        case singleFill
        /// Single tall / wide / unknown item, whole, inside the caps.
        case singlePreserved
        /// Side-by-side cards at one common height.
        case carousel
    }

    let mode: Mode
    let containerWidth: CGFloat
    /// Clearance + media. What the stage occupies in the feed.
    let stageHeight: CGFloat
    let mediaHeight: CGFloat
    let topClearance: CGFloat
    let bottomClearance: CGFloat
    let trailingClearance: CGFloat
    /// The box each item is drawn in, in order. Known items keep their
    /// aspect inside it (the box only grows past the picture to keep a
    /// 44 pt target on extreme aspects); unknown items fit inside it.
    let itemSizes: [CGSize]

    var isCarousel: Bool { mode == .carousel }
    /// Only the exact-aspect fill may draw aspect-fill; everything
    /// else fits, so nothing is ever destructively cropped.
    var fillsFrame: Bool { mode == .singleFill }
}

enum PostMediaAspectPolicy {
    static let spacing: CGFloat = 8
    static let horizontalInset: CGFloat = 12
    /// Conventional single media that still fills the card. These are
    /// the old stage clamps, now used as a classification, not a crop.
    static let fillRatios: ClosedRange<CGFloat> = 0.8...1.2
    /// Sizing box for an attachment whose real dimensions are unknown.
    static let unknownRatio: CGFloat = 1.2
    /// A carousel card never takes the whole width: the next card peeks.
    static let maximumCardWidthFraction: CGFloat = 0.88
    static let minimumTarget: CGFloat = 44

    static func plan(
        items: [PostMediaAspectItem],
        containerWidth: CGFloat,
        context: PostMediaAspectContext,
        clearance: PostMediaChromeClearance = .zero
    ) -> PostMediaAspectPlan {
        let width = containerWidth > 0 && containerWidth.isFinite ? containerWidth : 390
        guard let first = items.first else {
            return PostMediaAspectPlan(
                mode: .singlePreserved, containerWidth: width, stageHeight: 0,
                mediaHeight: 0, topClearance: 0, bottomClearance: 0,
                trailingClearance: 0, itemSizes: [])
        }

        if items.count == 1, let ratio = first.ratio, fillRatios.contains(ratio) {
            // Exact aspect, full width, chrome overlaid as designed.
            let height = width / ratio
            return PostMediaAspectPlan(
                mode: .singleFill, containerWidth: width, stageHeight: height,
                mediaHeight: height, topClearance: 0, bottomClearance: 0,
                trailingClearance: 0, itemSizes: [CGSize(width: width, height: height)])
        }

        let cap = mediaHeightCap(width: width, context: context, clearance: clearance)

        if items.count == 1 {
            let ratio = first.ratio ?? unknownRatio
            let fitted = fit(ratio: ratio, maxWidth: width, maxHeight: cap)
            let mediaHeight = max(fitted.height, minimumTarget)
            let box = CGSize(width: max(fitted.width, minimumTarget), height: mediaHeight)
            return PostMediaAspectPlan(
                mode: .singlePreserved, containerWidth: width,
                stageHeight: clearance.top + mediaHeight + clearance.bottom,
                mediaHeight: mediaHeight, topClearance: clearance.top,
                bottomClearance: clearance.bottom, trailingClearance: 0,
                itemSizes: [box])
        }

        // Carousel: one common height, chosen so the tallest card is
        // as large as the cap allows while a wide set stays short
        // instead of floating in a tall black stage. Every card is
        // then its own aspect at that height, width-capped so the
        // next card always peeks in; a width-capped (wide) card is
        // shorter and centres, never cropped.
        let maximumCardWidth = width * maximumCardWidthFraction
        let idealHeights = items.map { maximumCardWidth / ($0.ratio ?? unknownRatio) }
        let mediaHeight = min(cap, max(idealHeights.max() ?? cap, 72))
        let sizes = items.map { item -> CGSize in
            let fitted = fit(ratio: item.ratio ?? unknownRatio,
                             maxWidth: maximumCardWidth, maxHeight: mediaHeight)
            return CGSize(width: max(fitted.width, minimumTarget),
                          height: max(fitted.height, minimumTarget))
        }
        return PostMediaAspectPlan(
            mode: .carousel, containerWidth: width,
            stageHeight: clearance.top + mediaHeight + clearance.bottom,
            mediaHeight: mediaHeight, topClearance: clearance.top,
            bottomClearance: clearance.bottom, trailingClearance: clearance.trailing,
            itemSizes: sizes)
    }

    private static func fit(ratio: CGFloat, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        let ratio = min(max(ratio, 0.02), 50)
        let width = min(maxWidth, maxHeight * ratio)
        return CGSize(width: width, height: width / ratio)
    }

    /// Tall media may be tall, but one post never takes the whole
    /// screen: the media cap and the whole-stage cap (chrome
    /// included) both apply, whichever is tighter.
    private static func mediaHeightCap(
        width: CGFloat,
        context: PostMediaAspectContext,
        clearance: PostMediaChromeClearance
    ) -> CGFloat {
        let media: CGFloat
        let stage: CGFloat
        switch context {
        case .feed:
            media = min(500, max(340, width * 1.32))
            stage = 700
        case .detail:
            media = min(600, max(400, width * 1.55))
            stage = 820
        case .inline:
            media = min(470, max(320, width * 1.28))
            stage = 560
        }
        return max(180, min(media, stage - clearance.top - clearance.bottom))
    }

    /// Clearance for the immersive card's overlaid header, caption,
    /// dots and comment strip. Accessibility text sizes get real room
    /// instead of the caption growing over the picture; an expanded
    /// caption (the person's own tap) may still overlay.
    static func immersiveClearance(
        hasText: Bool,
        hasReactionSummary: Bool,
        isCarousel: Bool,
        showsCommentStrip: Bool,
        isAccessibilitySize: Bool
    ) -> PostMediaChromeClearance {
        var bottom: CGFloat = showsCommentStrip ? 54 : 18
        if isCarousel { bottom += 28 }
        if hasText { bottom += isAccessibilitySize ? 104 : 54 }
        if hasReactionSummary { bottom += isAccessibilitySize ? 40 : 30 }
        return PostMediaChromeClearance(
            top: isAccessibilitySize ? 92 : 62,
            bottom: bottom,
            trailing: 68)
    }
}

// MARK: - Sharp source selection

/// The image bytes a post-media box should actually load.
struct PostMediaImageRequest: Equatable {
    enum Tier: String, Equatable { case thumbnail, preview, original }

    let url: URL?
    let cacheKey: String
    let maximumPixelSize: CGFloat
    let tier: Tier
}

extension PostMediaAspectPolicy {
    /// Greenfield derivative contract: long edge, never enlarged.
    static let thumbnailLongEdge: CGFloat = 480
    static let previewLongEdge: CGFloat = 1_280
    /// A derivative within this much of the needed pixels is sharp;
    /// downloading the original for the last few percent is not.
    static let sharpTolerance: CGFloat = 0.88

    static func imageRequest(
        for attachment: ModulaAttachment,
        displaySize: CGSize,
        scale: CGFloat
    ) -> PostMediaImageRequest {
        let scale = scale > 0 && scale.isFinite ? scale : 3
        let needed = max(displaySize.width, displaySize.height) * scale
        // Decode at the pixels on screen, bucketed so neighbouring
        // card widths share one decode, never at a flat feed size.
        let decode = min(2_048, max(320, (needed / 64).rounded(.up) * 64))

        var candidates: [(PostMediaImageRequest.Tier, URL, CGFloat)] = []
        if attachment.localFileURL != nil {
            // A local file is the original; derivatives do not exist.
            if let url = attachment.playableURL { candidates.append((.original, url, .infinity)) }
        } else {
            if let url = attachment.thumbnailURL { candidates.append((.thumbnail, url, thumbnailLongEdge)) }
            if let url = attachment.previewURL { candidates.append((.preview, url, previewLongEdge)) }
            if let url = attachment.playableURL { candidates.append((.original, url, .infinity)) }
        }
        // Smallest sharp source; if none is sharp (no original on the
        // payload), the largest there is -- never the thumbnail first.
        let chosen = candidates.first { $0.2 >= needed * sharpTolerance } ?? candidates.last
        let tier = chosen?.0 ?? .original
        return PostMediaImageRequest(
            url: chosen?.1,
            // v2 + tier: the v1 disk entry holds 480 px thumbnail
            // bytes under a key the pipeline serves before network.
            cacheKey: "attachment:\(attachment.id):post-image-v2:\(tier.rawValue)",
            maximumPixelSize: decode,
            tier: tier)
    }

    /// Prefetch estimate before a card is measured: the same plan the
    /// card will use, at the feed's width, so prefetch and the card
    /// agree on source and cache key.
    static func prefetchImageRequest(
        for attachment: ModulaAttachment,
        containerWidth: CGFloat,
        scale: CGFloat
    ) -> PostMediaImageRequest {
        let plan = plan(items: [PostMediaAspectItem(attachment)],
                        containerWidth: containerWidth, context: .feed)
        return imageRequest(for: attachment,
                            displaySize: plan.itemSizes.first ?? CGSize(width: containerWidth, height: containerWidth),
                            scale: scale)
    }
}

// MARK: - Stage container

/// Sizes itself from the plan for the width it is actually proposed
/// (a custom layout, so no measured-width state and no feed jump),
/// then hands the content that exact plan.
struct PostMediaAspectContainer<Content: View>: View {
    let items: [PostMediaAspectItem]
    var context: PostMediaAspectContext = .feed
    var clearance: PostMediaChromeClearance = .zero
    @ViewBuilder var content: (PostMediaAspectPlan) -> Content

    var body: some View {
        PostMediaAspectStageLayout(items: items, context: context, clearance: clearance) {
            GeometryReader { proxy in
                content(PostMediaAspectPolicy.plan(
                    items: items, containerWidth: proxy.size.width,
                    context: context, clearance: clearance))
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }
}

private struct PostMediaAspectStageLayout: Layout {
    let items: [PostMediaAspectItem]
    let context: PostMediaAspectContext
    let clearance: PostMediaChromeClearance

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 390
        let plan = PostMediaAspectPolicy.plan(
            items: items, containerWidth: width, context: context, clearance: clearance)
        return CGSize(width: width, height: plan.stageHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

// MARK: - One preserved picture

/// A post image at its planned size: sharp source, exact decode,
/// fit unless the plan says the frame is the picture's own aspect.
struct PostMediaAspectImage: View {
    let attachment: ModulaAttachment
    let displaySize: CGSize
    var fillsFrame = false
    var cornerRadius: CGFloat = 16
    @Environment(\.displayScale) private var displayScale
    @State private var retryID = 0

    var body: some View {
        let request = PostMediaAspectPolicy.imageRequest(
            for: attachment, displaySize: displaySize, scale: displayScale)
        ModulaRemoteImage(
            url: request.url,
            cacheKey: request.cacheKey,
            maximumPixelSize: request.maximumPixelSize,
            retryID: retryID
        ) { phase in
            switch phase {
            case .success(let image):
                if fillsFrame {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            case .failure:
                Color.primary.opacity(0.08).overlay {
                    VStack(spacing: 8) {
                        Label("Couldn’t load photo", systemImage: "photo.badge.exclamationmark")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .lineLimit(2).multilineTextAlignment(.center)
                        Button("Retry", systemImage: "arrow.clockwise") { retryID += 1 }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.modulaSecondary)
                    }
                    .padding(8)
                }
            case .loading:
                Color.primary.opacity(0.08).modulaShimmer()
            }
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .clipped()
        .accessibilityIdentifier("post.attachment.\(attachment.id)")
    }
}
