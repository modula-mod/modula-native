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
// Sequencing with PR #758 (post screen overhaul) -- NOT a simple
// rebase, and not "a smaller bottom clearance" (independent review
// 6339124461): #758's `detailSheetOverlap` calls the `stageRatio`
// this PR deletes, and its detail hero has no in-card header,
// caption or comment strip, so the immersive clearance below does
// not describe it at all. Whichever lands second needs a real detail
// clearance path for that hero -- #758's detail top clearance,
// counter/dots room and the story-sheet overlap accounted for --
// its `PostDetailLayoutPolicy.mediaAspectRatio` clamp superseded
// for media this plan sizes, and a fresh exact-head compile and
// review. Merge-tree conflicts are only in ImmersivePostCard; the
// semantic work above is the real cost.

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

/// What the immersive card's overlaid chrome actually renders for
/// one post, so clearance is derived from it instead of guessed.
/// Built in one place (`ImmersivePostCard.mediaClearance`) and shared
/// by the card and Home prefetch, so the two plan the same card.
struct PostMediaImmersiveChrome: Equatable {
    var authorName = "Modula"
    var hasLocationSubtitle = false
    /// Verification + profile badge: one stacked row each at
    /// accessibility sizes, inline otherwise.
    var stackedBadgeCount = 0
    var showsMoreButton = true
    var hasText = false
    var hasReactionSummary = false
    /// The audio / location / module chip row.
    var hasChipRow = false
    var isCarousel = false
    var showsCommentStrip = true
    /// Any page is video: the caption and strip paddings grow.
    var hasVideo = false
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

    /// Clearance for the immersive card, derived row by row from what
    /// `mediaHeader`, `captionBlock`, the comment strip and the rail
    /// actually render (independent review 6339124461: the first
    /// version counted none of the chip row, the caption's fixed
    /// bottom padding or the accessibility header, so a detail tall
    /// carousel's caption sat on the picture). Text rows use the real
    /// Dynamic Type line heights for the size in effect, so every
    /// size from xSmall to accessibility5 reserves its own room; an
    /// expanded caption (the person's own tap) may still overlay.
    static func immersiveClearance(
        _ chrome: PostMediaImmersiveChrome,
        typeSize: DynamicTypeSize
    ) -> PostMediaChromeClearance {
        let subheadline = lineHeight(.subheadline, typeSize)
        let caption = lineHeight(.caption1, typeSize)
        let caption2 = lineHeight(.caption2, typeSize)

        // Header: 12 pt top padding, then the tallest of avatar (38),
        // the "..." target (44, feed only) and the author meta.
        var meta: CGFloat
        if typeSize.isAccessibilitySize {
            // Stacked: name (up to 3 lines, measured -- a short name
            // does not reserve three), each badge on its own row,
            // then the time. 2 pt between stacked rows.
            var rows = [authorNameLines(chrome.authorName, typeSize: typeSize) * subheadline]
            rows += Array(repeating: 16, count: max(0, chrome.stackedBadgeCount))
            rows.append(caption)
            meta = rows.reduce(0, +) + 2 * CGFloat(rows.count - 1)
        } else {
            meta = subheadline
        }
        if chrome.hasLocationSubtitle { meta += 2 + caption2 }
        let top = 12 + max(38, chrome.showsMoreButton ? 44 : 0, meta) + 8

        // Caption block: a VStack (8 pt spacing) of the rows that are
        // present, over a FIXED bottom padding -- 48 pt, 64 when the
        // current page is video -- whether or not the comment strip
        // shows. `hasVideo` reserves the video padding for the whole
        // set, so the stage never jumps as the carousel scrolls.
        var rows: [CGFloat] = []
        if chrome.hasReactionSummary { rows.append(max(28, caption)) }
        if chrome.hasText { rows.append(2 * subheadline) }
        if chrome.hasChipRow { rows.append(caption2 + 14) } // 12 padding + icon
        if chrome.isCarousel { rows.append(18) }
        let captionBlock: CGFloat = rows.isEmpty
            ? 0
            : rows.reduce(0, +) + 8 * CGFloat(rows.count - 1) + (chrome.hasVideo ? 64 : 48)
        // Comment strip: 30 pt capsule, 10 pt off the bottom (28 for
        // video). It sits inside the caption padding when both show,
        // and is the only bottom chrome when the caption is empty.
        let strip: CGFloat = chrome.showsCommentStrip ? 30 + (chrome.hasVideo ? 28 : 10) : 0
        let bottom = max(captionBlock, strip) + 8

        // Rail: heart 46, each further button 44 (comment when shown,
        // save, share, expand when the set has video), 12 pt capsule
        // padding, 36 pt off the bottom. A banner stage holds the
        // header AND the rail, so the rail never reaches into it.
        let railButtons = (chrome.showsCommentStrip ? 1 : 0) + 2 + (chrome.hasVideo ? 1 : 0)
        let rail = 46 + 44 * CGFloat(railButtons) + 12 + 36
        return PostMediaChromeClearance(
            top: top,
            bottom: bottom,
            trailing: 68,
            minimumStageHeight: top + rail)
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

    /// Lines the accessibility header's name really takes (its limit
    /// is 3), measured at a conservative 170 pt -- the meta column
    /// left between avatar, counter and "..." on a phone card, so the
    /// estimate can only over-reserve on wider cards.
    private static func authorNameLines(_ name: String, typeSize: DynamicTypeSize) -> CGFloat {
        let font = UIFont.preferredFont(
            forTextStyle: .subheadline,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.contentSizeCategory))
        let height = (name as NSString).boundingRect(
            with: CGSize(width: 170, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font], context: nil).height
        return min(3, max(1, (height / font.lineHeight).rounded(.up)))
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
