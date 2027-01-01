import SwiftUI
import UIKit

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
// Combined with #758 (post screen) and #760 (frameless feed): the
// feed overlays no chrome, so its clearance is zero and preserved
// media sits on the canvas with no bands or fades; the detail hero
// has its own clearance below (floating bar, counter, dots and the
// story-sheet lap) for media the plan preserves, while a conventional
// fill keeps the full-bleed hero. #758's mediaAspectRatio clamp is
// gone: this plan is the only sizing rule.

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
    /// A very wide (banner) picture must not shrink the stage under
    /// the overlaid chrome that shares it: header plus the full
    /// action rail. The picture keeps its fitted size and centres
    /// in the room this adds.
    var minimumStageHeight: CGFloat = 0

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

extension DynamicTypeSize {
    fileprivate var contentSizeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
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
        clearance: PostMediaChromeClearance = .zero,
        heightScale: CGFloat = 1.0
    ) -> PostMediaAspectPlan {
        let width = containerWidth > 0 && containerWidth.isFinite ? containerWidth : 390
        guard let first = items.first else {
            return PostMediaAspectPlan(
                mode: .singlePreserved, containerWidth: width, stageHeight: 0,
                mediaHeight: 0, topClearance: 0, bottomClearance: 0,
                trailingClearance: 0, itemSizes: [])
        }

        let cap = mediaHeightCap(width: width, context: context, clearance: clearance, heightScale: heightScale)

        if items.count == 1, let ratio = first.ratio, fillRatios.contains(ratio) {
            let height = width / ratio
            if context != .feed || height <= cap {
                // Exact aspect, full width, chrome overlaid as designed.
                return PostMediaAspectPlan(
                    mode: .singleFill, containerWidth: width, stageHeight: height,
                    mediaHeight: height, topClearance: 0, bottomClearance: 0,
                    trailingClearance: 0, itemSizes: [CGSize(width: width, height: height)])
            }
        }

        if items.count == 1 {
            let ratio = first.ratio ?? unknownRatio
            let fitted = fit(ratio: ratio, maxWidth: width, maxHeight: cap)
            let pictureHeight = max(fitted.height, minimumTarget)
            // Banner stage: grow the media room (never the picture)
            // until header + rail fit inside the stage.
            let mediaHeight = max(pictureHeight,
                                  clearance.minimumStageHeight - clearance.top - clearance.bottom)
            let box = CGSize(width: max(fitted.width, minimumTarget), height: pictureHeight)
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
        let pictureHeight = min(cap, max(idealHeights.max() ?? cap, 72))
        // As for a single banner: room may grow past the pictures so
        // header + rail fit, the pictures themselves never do.
        let mediaHeight = max(pictureHeight,
                              clearance.minimumStageHeight - clearance.top - clearance.bottom)
        let sizes = items.map { item -> CGSize in
            let fitted = fit(ratio: item.ratio ?? unknownRatio,
                             maxWidth: maximumCardWidth, maxHeight: pictureHeight)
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
        clearance: PostMediaChromeClearance,
        heightScale: CGFloat = 1.0
    ) -> CGFloat {
        let clampedScale = max(0.65, min(1.2, heightScale))
        let media: CGFloat
        let stage: CGFloat
        switch context {
        case .feed:
            media = min(500, max(340, width * 1.32)) * clampedScale
            stage = 700 * clampedScale
        case .detail:
            media = min(600, max(400, width * 1.55))
            stage = 820
        case .inline:
            media = min(470, max(320, width * 1.28))
            stage = 560
        }
        return max(180, min(media, stage - clearance.top - clearance.bottom))
    }

    /// The detail hero's own chrome (#758), for media the plan
    /// preserves or carousels: the floating bar (`topClearance`), the
    /// counter capsule under it (10 pt gap, at least 28 pt, real
    /// Dynamic Type line height at accessibility sizes), the 44 pt
    /// page-dot targets 2 pt above the sheet lap, and the lap itself,
    /// so the story sheet covers clearance, never a readable picture
    /// or its dots. Video keeps its own progress inside the surface
    /// and the sheet never laps a player (overlap is 0 there); there
    /// is no action rail, so no trailing room and no minimum stage
    /// beyond the picture. A conventional single fill ignores this
    /// clearance in `plan` and keeps the full-bleed hero under the
    /// bar's top scrim, exactly as #758 designed it.
    static func detailClearance(
        topClearance: CGFloat,
        isCarousel: Bool,
        sheetOverlap: CGFloat,
        typeSize: DynamicTypeSize
    ) -> PostMediaChromeClearance {
        let counter = isCarousel ? 10 + max(28, lineHeight(.caption2, typeSize)) : 0
        return PostMediaChromeClearance(
            top: max(0, topClearance) + counter + 8,
            bottom: max(0, sheetOverlap) + (isCarousel ? 2 + 44 + 8 : 8),
            trailing: 0,
            minimumStageHeight: 0)
    }

    /// Inline gallery chrome: the gather control is a 44 pt circle in
    /// 8 pt padding (60, not 52), the dots capsule ends 26 pt off the
    /// bottom; 8 pt of air each side.
    static let inlineGalleryClearance = PostMediaChromeClearance(top: 68, bottom: 34)

    private static func lineHeight(_ style: UIFont.TextStyle, _ typeSize: DynamicTypeSize) -> CGFloat {
        UIFont.preferredFont(
            forTextStyle: style,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.contentSizeCategory)
        ).lineHeight.rounded(.up)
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
    /// Deliberate, not a cliff (independent review 6339124461): at
    /// 0.88 the 1,280 px preview missed a 500 pt feed card at 3x
    /// (1,500 px, 85 percent) by 3 percent, so EVERY tall feed card
    /// downloaded its full original. 0.80 keeps the whole feed and
    /// inline range (media caps 500/470 pt, exact fill under ~530 pt
    /// at 3x) on the preview -- a 1.25x upscale at the very worst,
    /// nothing like the 480 px thumbnail blur this fixes -- and
    /// reserves originals for detail-size media, under the guards
    /// below. Boundary cases are tested on both sides.
    static let sharpTolerance: CGFloat = 0.80
    /// An original is a card download only when its size is known and
    /// bounded; a bigger (or unknown-size) original waits for the
    /// full-screen viewer, where the person asked for it.
    static let originalByteCap: Int64 = 8 * 1_024 * 1_024

    static func imageRequest(
        for attachment: ModulaAttachment,
        displaySize: CGSize,
        scale: CGFloat,
        dataSaver: Bool = ModulaPreferences.dataSaver
    ) -> PostMediaImageRequest {
        let scale = scale > 0 && scale.isFinite ? scale : 3
        let needed = max(displaySize.width, displaySize.height) * scale
        // Decode at the pixels on screen, bucketed so neighbouring
        // card widths share one decode, never at a flat feed size.
        let decode = min(2_048, max(320, (needed / 64).rounded(.up) * 64))

        // Derivatives are never enlarged, so a small original's
        // preview IS its full size and the original adds no pixels.
        let originalLongEdge = attachment.dimensions.map { max($0.width, $0.height) }
        var derivatives: [(PostMediaImageRequest.Tier, URL, CGFloat)] = []
        if attachment.localFileURL == nil {
            if let url = attachment.thumbnailURL {
                derivatives.append((.thumbnail, url, min(thumbnailLongEdge, originalLongEdge ?? thumbnailLongEdge)))
            }
            if let url = attachment.previewURL {
                derivatives.append((.preview, url, min(previewLongEdge, originalLongEdge ?? previewLongEdge)))
            }
        }
        let original = attachment.playableURL.map { (PostMediaImageRequest.Tier.original, $0, originalLongEdge ?? .infinity) }
        let bestDerivative = derivatives.last
        // The original, on a card, only when: it is local, or there is
        // no derivative at all, or it really adds pixels AND Data
        // Saver is off AND its known size is under the cap.
        let originalAllowed = attachment.localFileURL != nil
            || derivatives.isEmpty
            || (!dataSaver
                && (attachment.byteSize ?? 0) > 0
                && (attachment.byteSize ?? 0) <= originalByteCap
                && (originalLongEdge ?? .infinity) > (bestDerivative?.2 ?? 0))
        // Smallest sharp derivative; then the guarded original; then
        // the largest derivative there is -- never the thumbnail first.
        let chosen = derivatives.first { $0.2 >= needed * sharpTolerance }
            ?? (originalAllowed ? original : nil)
            ?? bestDerivative
            ?? original
        let tier = chosen?.0 ?? .original
        return PostMediaImageRequest(
            url: chosen?.1,
            // v2 + tier: the v1 disk entry holds 480 px thumbnail
            // bytes under a key the pipeline serves before network.
            cacheKey: "attachment:\(attachment.id):post-image-v2:\(tier.rawValue)",
            maximumPixelSize: decode,
            tier: tier)
    }

    /// Prefetch is the card's own request or nothing (independent
    /// review 6339124461: planning each attachment as a lone,
    /// clearance-free feed item downloaded originals under a key the
    /// carousel card never asked for -- the most expensive bytes
    /// wasted and the card still cold). The caller passes the post's
    /// actual media set and the card's own clearance, so plan, box,
    /// tier, key and decode are the card's. An original-tier card is
    /// never prefetched: bounded originals load on screen only.
    static func prefetchImageRequest(
        attachments: [ModulaAttachment],
        index: Int,
        containerWidth: CGFloat,
        clearance: PostMediaChromeClearance,
        scale: CGFloat,
        dataSaver: Bool = ModulaPreferences.dataSaver
    ) -> PostMediaImageRequest? {
        guard attachments.indices.contains(index) else { return nil }
        let plan = plan(items: attachments.map(PostMediaAspectItem.init),
                        containerWidth: containerWidth, context: .feed, clearance: clearance)
        guard plan.itemSizes.indices.contains(index) else { return nil }
        let request = imageRequest(for: attachments[index], displaySize: plan.itemSizes[index],
                                   scale: scale, dataSaver: dataSaver)
        return request.tier == .original ? nil : request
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
    var heightScale: CGFloat = 1.0
    @ViewBuilder var content: (PostMediaAspectPlan) -> Content

    var body: some View {
        PostMediaAspectStageLayout(items: items, context: context, clearance: clearance, heightScale: heightScale) {
            GeometryReader { proxy in
                content(PostMediaAspectPolicy.plan(
                    items: items, containerWidth: proxy.size.width,
                    context: context, clearance: clearance, heightScale: heightScale))
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }
}

private struct PostMediaAspectStageLayout: Layout {
    let items: [PostMediaAspectItem]
    let context: PostMediaAspectContext
    let clearance: PostMediaChromeClearance
    let heightScale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 390
        let plan = PostMediaAspectPolicy.plan(
            items: items, containerWidth: width, context: context, clearance: clearance, heightScale: heightScale)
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
    var cornerRadius: CGFloat = ModulaRadius.postMedia
    @Environment(\.displayScale) private var displayScale
    @State private var localRetryID = 0
    /// Hoisted above the swipe's conditional where one stands
    /// there, keyed by this attachment, so remounting the card for
    /// the liquid metal does not forget a retry (see
    /// `PostCardSwipeState`).
    @Environment(\.modulaPostCardSwipeState) private var swipeState
    private var retryID: Int {
        get { swipeState?.photoRetryID(for: attachment.id) ?? localRetryID }
        nonmutating set {
            if let swipeState { swipeState.photoRetryIDs[attachment.id] = newValue }
            else { localRetryID = newValue }
        }
    }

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
                        Button("Retry", systemImage: "arrow.clockwise") { retryID = retryID + 1 }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.modulaSecondary)
                    }
                    .padding(8)
                }
            case .loading:
                Color.primary.opacity(0.08).modulaShimmer()
                    .overlay {
                        Label("Loading photo", systemImage: "photo")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: displaySize.width, height: displaySize.height)
        // No slab behind a fitted picture: when the real image is
        // shorter than its box the canvas shows, not grey bands
        // framing it as a blank rectangle. Loading and failure draw
        // their own labelled surfaces above.
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .clipped()
        .accessibilityIdentifier("post.attachment.\(attachment.id)")
    }
}
