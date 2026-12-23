import AVFoundation
import Observation
import PDFKit
import SwiftUI

enum PostPresentation: Sendable {
    case feed
    case detail
}

enum PostRendererKind: Equatable, Sendable {
    case image, gallery, video, pdf, document, audio, link

    static func resolve(_ block: PostContentBlock) -> Self {
        switch block {
        case .image: .image
        case .imageGallery: .gallery
        case .video: .video
        case .pdf: .pdf
        case .document: .document
        case .audio: .audio
        case .link: .link
        }
    }
}

@MainActor @Observable
final class FeedVideoCoordinator {
    private(set) var activeVideoID: AttachmentID?
    // Written on every scroll frame by each visible video; not observed so cards don't re-render.
    @ObservationIgnored private var visibility: [AttachmentID: Double] = [:]
    let activationThreshold: Double

    init(activationThreshold: Double = 0.55) {
        self.activationThreshold = activationThreshold
    }

    func updateVisibility(id: AttachmentID, fraction: Double) {
        // Quantise to 5 % steps: per-frame jitter no longer recomputes anything.
        let clamped = (min(max(fraction, 0), 1) * 20).rounded() / 20
        guard visibility[id] != clamped else { return }
        visibility[id] = clamped
        // Round 12: hysteresis, so the playing video isn't swapped for one that's only marginally
        // more visible (two half-visible videos used to flip-flop while scrolling).
        let next = FeedVideoHandoff.pick(visibility: visibility, current: activeVideoID, threshold: activationThreshold)
        if next != activeVideoID { activeVideoID = next }
    }

    func remove(id: AttachmentID) {
        visibility[id] = nil
        if activeVideoID == id {
            let next = visibility.filter { $0.value >= activationThreshold }.max { $0.value < $1.value }?.key
            if next != activeVideoID { activeVideoID = next }
        }
    }
}

struct PostCarouselState: Equatable, Sendable {
    private(set) var page = 0
    let count: Int

    init(count: Int, page: Int = 0) {
        self.count = max(0, count)
        self.page = min(max(page, 0), max(0, count - 1))
    }

    mutating func select(_ proposed: Int) {
        page = min(max(proposed, 0), max(0, count - 1))
    }
}

// MARK: - Find 377: one gallery surface, browse / gathered / focused
//
// A post gallery used to be a carousel and nothing else: seeing what a
// set of photos holds meant swiping through every page. The same
// surface now gathers its real attachments into a bento -- the page
// the person was on becomes the hero tile, so the item they were
// looking at keeps its identity -- and a tile focuses in place before
// any full-screen viewer is involved. No new screen, no invented
// media: the attachments, their order and their cache keys are the
// carousel's own.

enum PostGalleryMode: Equatable, Sendable {
    case browse
    case gathered
    case focused(AttachmentID)

    /// The state VoiceOver names, so the mode is never a silent visual.
    var spokenState: String {
        switch self {
        case .browse: "browsing"
        case .gathered: "gathered"
        case .focused: "focused"
        }
    }
}

/// The gallery's mode transitions, pure so they are pinned without a
/// device. Focus is only reachable from the gathered set (a carousel
/// tap still opens the full-screen viewer, as it always has), and
/// leaving focus returns to the gathered set, never to a lost place.
struct PostGallerySurfaceState: Equatable, Sendable {
    private(set) var mode: PostGalleryMode = .browse

    mutating func gather() { mode = .gathered }
    mutating func browse() { mode = .browse }

    mutating func focus(_ id: AttachmentID) {
        guard mode == .gathered else { return }
        mode = .focused(id)
    }

    mutating func leaveFocus() {
        if case .focused = mode { mode = .gathered }
    }
}

/// Bento plans in unit space, one per tile count the gallery can hold
/// (galleries are capped at ten attachments upstream). Slot 0 is the
/// hero -- the largest tile, given to the page the person was on --
/// and every plan tiles the unit square exactly: no gaps, no overlap,
/// and no tile narrower than a fifth of the surface, so a tile stays
/// a 44-point target on any feed card at least 240 points wide.
enum PostGalleryBento {
    static let maximumTiles = 10
    static let spacing: CGFloat = 4

    static func slots(count: Int) -> [CGRect] {
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: x, y: y, width: w, height: h)
        }
        switch min(max(count, 0), maximumTiles) {
        case 0: return []
        case 1: return [r(0, 0, 1, 1)]
        case 2: return [r(0, 0, 0.5, 1), r(0.5, 0, 0.5, 1)]
        case 3: return [r(0, 0, 0.62, 1), r(0.62, 0, 0.38, 0.5), r(0.62, 0.5, 0.38, 0.5)]
        case 4: return [r(0, 0, 0.58, 0.66), r(0.58, 0, 0.42, 0.66),
                        r(0, 0.66, 0.42, 0.34), r(0.42, 0.66, 0.58, 0.34)]
        case 5: return [r(0, 0, 0.56, 0.68), r(0.56, 0, 0.44, 0.34), r(0.56, 0.34, 0.44, 0.34),
                        r(0, 0.68, 0.5, 0.32), r(0.5, 0.68, 0.5, 0.32)]
        case 6: return [r(0, 0, 0.5, 0.66), r(0.5, 0, 0.25, 0.33), r(0.75, 0, 0.25, 0.33),
                        r(0.5, 0.33, 0.5, 0.33), r(0, 0.66, 0.5, 0.34), r(0.5, 0.66, 0.5, 0.34)]
        case 7: return [r(0, 0, 0.5, 0.66), r(0.5, 0, 0.25, 0.33), r(0.75, 0, 0.25, 0.33),
                        r(0.5, 0.33, 0.25, 0.33), r(0.75, 0.33, 0.25, 0.33),
                        r(0, 0.66, 0.5, 0.34), r(0.5, 0.66, 0.5, 0.34)]
        case 8: return [r(0, 0, 0.5, 0.66), r(0.5, 0, 0.25, 0.33), r(0.75, 0, 0.25, 0.33),
                        r(0.5, 0.33, 0.25, 0.33), r(0.75, 0.33, 0.25, 0.33),
                        r(0, 0.66, 0.34, 0.34), r(0.34, 0.66, 0.33, 0.34), r(0.67, 0.66, 0.33, 0.34)]
        case 9: return [r(0, 0, 0.44, 0.62), r(0.44, 0, 0.28, 0.31), r(0.72, 0, 0.28, 0.31),
                        r(0.44, 0.31, 0.28, 0.31), r(0.72, 0.31, 0.28, 0.31),
                        r(0, 0.62, 0.25, 0.38), r(0.25, 0.62, 0.25, 0.38),
                        r(0.5, 0.62, 0.25, 0.38), r(0.75, 0.62, 0.25, 0.38)]
        default: return [r(0, 0, 0.4, 0.6), r(0.4, 0, 0.2, 0.3), r(0.6, 0, 0.2, 0.3),
                         r(0.8, 0, 0.2, 0.3), r(0.4, 0.3, 0.2, 0.3), r(0.6, 0.3, 0.2, 0.3),
                         r(0.8, 0.3, 0.2, 0.3), r(0, 0.6, 0.34, 0.4),
                         r(0.34, 0.6, 0.33, 0.4), r(0.67, 0.6, 0.33, 0.4)]
        }
    }

    /// Which attachment index takes each slot: the hero first, then the
    /// rest in their original order, so gathering never shuffles a set.
    static func orderedIndices(count: Int, hero: Int) -> [Int] {
        let count = min(max(count, 0), maximumTiles)
        guard count > 0 else { return [] }
        let hero = min(max(hero, 0), count - 1)
        return [hero] + (0..<count).filter { $0 != hero }
    }

    /// A slot in points, inset by half the spacing on every side so
    /// neighbouring tiles sit exactly `spacing` apart.
    static func frame(slot: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: slot.minX * size.width, y: slot.minY * size.height,
               width: slot.width * size.width, height: slot.height * size.height)
            .insetBy(dx: spacing / 2, dy: spacing / 2)
    }
}

struct ModulaPostContentRenderer: View {
    let post: ModulaPost
    var presentation: PostPresentation = .feed
    var videoCoordinator: FeedVideoCoordinator?
    var onOpenAttachment: (ModulaAttachment) -> Void
    var onOpenLink: (URL) -> Void
    var onOpenModule: (SocialPostModule) -> Void
    /// Flush attachments into the parent card (no nested card chrome).
    var embeddedAttachments = false

    private var aspectContext: PostMediaAspectContext { presentation == .detail ? .detail : .inline }

    private var visibleBlocks: [PostContentBlock] {
        presentation == .detail
            ? post.content
            : Array(post.content.prefix(ModulaPostLayoutPolicy.resolve(post).feedAttachmentLimit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ForEach(visibleBlocks) { block in
                blockView(block)
            }
            if presentation == .feed, post.content.count > visibleBlocks.count {
                Label("+\(post.content.count - visibleBlocks.count) attachments", systemImage: "paperclip")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(post.content.count - visibleBlocks.count) more attachments")
            }
            if let module = post.context.module {
                PostModuleChip(module: module) { onOpenModule(module) }
            }
            metadata
        }
    }

    @ViewBuilder
    private func blockView(_ block: PostContentBlock) -> some View {
        if let attachment = block.attachment, attachment.resolvedRemoteState != .ready {
            AttachmentRemoteStateSurface(attachment: attachment)
        } else {
            switch block {
            case .image(let value):
                ModulaPostImage(attachment: value.attachment, immersive: true, context: aspectContext) { onOpenAttachment(value.attachment) }
            case .imageGallery(let value):
                ModulaPostImageGallery(attachments: value.attachments, context: aspectContext, onOpen: onOpenAttachment)
            case .video(let value):
                // Same plan as a single image: a tall video is a tall
                // narrow surface, a wide one is not letterboxed into a
                // fixed 280 pt slab, and the player keeps its aspect.
                PostMediaAspectContainer(items: [PostMediaAspectItem(value.attachment)], context: aspectContext) { plan in
                    ModulaVideoSurface(attachment: value.attachment, coordinator: videoCoordinator,
                                       onExpand: { onOpenAttachment(value.attachment) },
                                       height: nil, preservesAspect: true,
                                       disclosures: post.disclosures)
                        .environment(\.adaptiveVideoPost, AdaptiveVideoPostContext(
                            postID: post.id, body: post.body,
                            authorName: post.author?.displayName, authorHandle: post.author?.handle))
                        .frame(width: plan.itemSizes.first?.width ?? plan.containerWidth,
                               height: plan.itemSizes.first?.height ?? plan.mediaHeight)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .pdf(let value):
                ModulaPDFSurface(attachment: value.attachment, onOpen: { onOpenAttachment(value.attachment) }, embedded: embeddedAttachments, shareGate: .post(post.id))
            case .document(let value):
                ModulaDocumentCard(attachment: value.attachment, onOpen: { onOpenAttachment(value.attachment) }, embedded: embeddedAttachments)
            case .audio(let value):
                ModulaAudioSurface(attachment: value.attachment, onExpand: { onOpenAttachment(value.attachment) }, embedded: embeddedAttachments, shareGate: .post(post.id))
            case .link(let value):
                ModulaLinkPreview(content: value, onOpen: onOpenLink, embedded: embeddedAttachments)
            }
        }
    }

    @ViewBuilder
    private var metadata: some View {
        // Find 418: declarations are chips in words under every post that
        // carries them, not only over its video.
        let chips = (post.disclosures?.labels ?? []).map { ("info.circle", $0) } + [
            post.context.audioTitle.map { ("music.note", $0) },
            post.context.location.map { ("location", $0) },
            post.context.collection.map { ("square.stack.3d.up", $0) },
            post.context.topic.map { ("number", $0) }
        ].compactMap { $0 }
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.xs) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                        ModulaPostMetadataChip(systemImage: chip.0, title: chip.1)
                    }
                }
            }
            .modulaHorizontalRail()
        }
    }
}

private struct AttachmentRemoteStateSurface: View {
    let attachment: ModulaAttachment
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(attachment.resolvedRemoteState.isTerminalFailure ? Color.secondary : app.appearance.liveAccent)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: ModulaRadius.small))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(attachment.displayName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !attachment.resolvedRemoteState.isTerminalFailure { ProgressView().controlSize(.small) }
        }
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: ModulaRadius.medium))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(attachment.displayName)")
    }

    private var title: String {
        switch attachment.resolvedRemoteState {
        case .created, .uploading, .uploaded: "Upload is finishing"
        case .processing: "Attachment is processing"
        case .failed: "Attachment failed"
        case .expired: "Attachment expired"
        case .rejected: "Attachment was rejected"
        case .ready: "Attachment ready"
        }
    }

    private var symbol: String {
        attachment.resolvedRemoteState.isTerminalFailure ? "exclamationmark.triangle" : "gearshape.2"
    }
}

struct ModulaPostImage: View {
    let attachment: ModulaAttachment
    var immersive = false
    var context: PostMediaAspectContext = .inline
    var onOpen: () -> Void

    var body: some View {
        // Shared adaptive plan (PostMediaAspect): conventional media
        // at its exact aspect, tall/wide/unknown whole inside the
        // caps, sharp source for the size on screen. No fixed height,
        // no thumbnail stretched across the card.
        PostMediaAspectContainer(items: [PostMediaAspectItem(attachment)], context: context) { plan in
            PostMediaAspectImage(
                attachment: attachment,
                displaySize: plan.itemSizes.first ?? CGSize(width: plan.containerWidth, height: plan.mediaHeight),
                fillsFrame: plan.fillsFrame,
                cornerRadius: ModulaRadius.postMedia)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
        }
        .accessibilityLabel(attachment.accessibilityLabel)
        .accessibilityHint("Opens full-screen media viewer")
        .accessibilityIdentifier("post.attachment.\(attachment.id)")
    }
}

struct ModulaPostImageGallery: View {
    let attachments: [ModulaAttachment]
    var context: PostMediaAspectContext = .inline
    var onOpen: (ModulaAttachment) -> Void
    @State private var page = 0
    @State private var scrollPage: Int? = 0
    @State private var counterVisible = true
    @State private var surface = PostGallerySurfaceState()
    @Namespace private var gallerySpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The carousel's own set: galleries are capped at ten upstream,
    /// and every mode shows exactly these attachments.
    private var visible: [ModulaAttachment] { Array(attachments.prefix(PostGalleryBento.maximumTiles)) }
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    private static let surfaceHeight: CGFloat = 330

    /// At most 7 dots; dots further from the current page shrink, so long galleries
    /// show position without a crowded row.
    private func dotScale(_ index: Int, count: Int) -> CGFloat {
        guard count > 5 else { return 1 }
        let d = abs(index - page)
        return d <= 1 ? 1 : (d == 2 ? 0.75 : (d == 3 ? 0.5 : 0))
    }

    var body: some View {
        ZStack {
            switch surface.mode {
            case .browse:
                carousel
            case .gathered:
                gathered
            case .focused(let id):
                if let attachment = visible.first(where: { $0.id == id }) {
                    focused(attachment)
                } else {
                    // The set changed under the surface (a refresh dropped
                    // the focused attachment): the gathered set is the
                    // honest place to land, never a blank card.
                    gathered
                }
            }
        }
        .overlay(alignment: .topLeading) { modeControl }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Image gallery, \(surface.mode.spokenState)")
        .accessibilityValue(spokenValue)
    }

    private var spokenValue: String {
        switch surface.mode {
        case .browse: "Image \(page + 1) of \(attachments.count)"
        case .gathered: "\(visible.count) images gathered"
        case .focused: "Image \(page + 1) of \(attachments.count) focused"
        }
    }

    /// Every mode change goes through the one motion policy: reduced
    /// motion lands the new layout still, with no slide or scale.
    private func move(_ change: () -> Void) {
        withAnimation(motionPolicy.animation(.spring(duration: 0.38, bounce: 0.12))) { change() }
    }

    // MARK: Browse

    private var carousel: some View {
        // Side-by-side cards at one common height (PostMediaAspect),
        // not full-width pages at a fixed 330 pt: tall images keep
        // their whole picture and the next card peeks in. Top and
        // bottom clearance hold the gather control (44 pt in 8 pt
        // padding), counter and dots off the pictures. Native
        // horizontal ScrollView only, so the feed keeps vertical
        // scrolling (#737). Counter and dots count the leading-most
        // card, as on the immersive card: at the end several narrow
        // cards show at once and the count is the first of them.
        PostMediaAspectContainer(
            items: visible.map(PostMediaAspectItem.init), context: context,
            clearance: PostMediaAspectPolicy.inlineGalleryClearance
        ) { plan in
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .center, spacing: PostMediaAspectPolicy.spacing) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { index, attachment in
                        PostMediaAspectImage(
                            attachment: attachment,
                            displaySize: plan.itemSizes.indices.contains(index) ? plan.itemSizes[index] : CGSize(width: plan.containerWidth, height: plan.mediaHeight),
                            cornerRadius: ModulaRadius.postMedia)
                            .frame(height: plan.mediaHeight)
                            .contentShape(Rectangle())
                            .onTapGesture { onOpen(attachment) }
                            .id(index)
                            .accessibilityLabel("\(attachment.accessibilityLabel), image \(index + 1) of \(attachments.count)")
                            .accessibilityHint("Opens full-screen media viewer")
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, PostMediaAspectPolicy.horizontalInset, for: .scrollContent)
            .modulaHorizontalRail()
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $scrollPage)
            .onChange(of: scrollPage) { _, value in if let value { page = value } }
            .onChange(of: page) { _, _ in HapticEngine.shared.play(.selection) }
            .padding(.top, plan.topClearance)
            .padding(.bottom, plan.bottomClearance)
            // Counter shows while you swipe, then fades after a moment so it doesn't sit on the photo.
            Text("\(page + 1) / \(attachments.count)")
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(page)))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(.black.opacity(0.56), in: Capsule())
                .padding(ModulaSpacing.xs)
                .opacity(counterVisible ? 1 : 0)
                .animation(.easeInOut(duration: 0.25), value: counterVisible)
                .animation(.snappy(duration: 0.2), value: page)
                .task(id: page) {
                    counterVisible = true
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { counterVisible = false }
                }
            // Carousel dots (t176u): up to 10 pages, current one wider; edge dots shrink on long galleries.
            HStack(spacing: 5) {
                ForEach(0..<visible.count, id: \.self) { index in
                    let scale = dotScale(index, count: visible.count)
                    if scale > 0 {
                        Capsule()
                            .fill(.white.opacity(index == page ? 1 : 0.5))
                            .frame(width: index == page ? 14 : 6 * scale, height: 6 * scale)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
            .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, 5)
            .background(.black.opacity(0.32), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 10)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: page)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        }
    }

    // MARK: Gathered

    private var gathered: some View {
        GeometryReader { proxy in
            let slots = PostGalleryBento.slots(count: visible.count)
            let ordered = PostGalleryBento.orderedIndices(count: visible.count, hero: page)
            ZStack(alignment: .topLeading) {
                ForEach(Array(ordered.enumerated()), id: \.element) { slotIndex, index in
                    let frame = PostGalleryBento.frame(slot: slots[slotIndex], in: proxy.size)
                    tile(visible[index], index: index, size: frame.size)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .frame(height: Self.surfaceHeight)
        .transition(.opacity)
    }

    private func tile(_ attachment: ModulaAttachment, index: Int, size: CGSize) -> some View {
        Button {
            move {
                page = index
                surface.focus(attachment.id)
            }
        } label: {
            // Gathered is an overview, not a licence to crop: the
            // whole picture fits its tile, from the smallest source
            // that is sharp at tile size.
            PostMediaAspectImage(attachment: attachment, displaySize: size,
                                 cornerRadius: ModulaRadius.postMedia)
            .overlay {
                if index == page {
                    // The page the person gathered from, still marked.
                    RoundedRectangle(cornerRadius: ModulaRadius.postMedia, style: .continuous)
                        .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .matchedGeometryEffect(id: attachment.id, in: gallerySpace)
        .accessibilityLabel("\(attachment.accessibilityLabel), image \(index + 1) of \(attachments.count)")
        .accessibilityValue(index == page ? "Current image" : "")
        .accessibilityHint("Focuses this image")
        .accessibilityIdentifier("post.gallery.tile.\(attachment.id)")
    }

    // MARK: Focused

    private func focused(_ attachment: ModulaAttachment) -> some View {
        ModulaPostImage(attachment: attachment, immersive: true, context: context) { onOpen(attachment) }
            .matchedGeometryEffect(id: attachment.id, in: gallerySpace)
            .overlay(alignment: .bottomTrailing) {
                Text("\(page + 1) / \(attachments.count)")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.56), in: Capsule())
                    .padding(ModulaSpacing.xs)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel("\(attachment.accessibilityLabel), image \(page + 1) of \(attachments.count), focused")
            .accessibilityHint("Opens full-screen media viewer")
    }

    // MARK: The one visible control

    /// Gathering is a button, never a gesture someone has to guess:
    /// 44 points, named for VoiceOver, and absent when there is
    /// nothing to gather.
    @ViewBuilder
    private var modeControl: some View {
        if visible.count > 1 {
            switch surface.mode {
            case .browse:
                control("square.grid.2x2.fill", label: "Gather images",
                        identifier: "post.gallery.gather") { move { surface.gather() } }
            case .gathered:
                control("rectangle.stack.fill", label: "Browse images one at a time",
                        identifier: "post.gallery.browse") { move { surface.browse(); scrollPage = page } }
            case .focused:
                HStack(spacing: ModulaSpacing.xs) {
                    control("square.grid.2x2.fill", label: "Back to gathered images",
                            identifier: "post.gallery.unfocus") { move { surface.leaveFocus() } }
                    if let attachment = visible.first(where: { $0.id == focusedID }) {
                        control("arrow.up.left.and.arrow.down.right", label: "Open full-screen media viewer",
                                identifier: "post.gallery.expand") { onOpen(attachment) }
                    }
                }
            }
        }
    }

    private var focusedID: AttachmentID? {
        if case .focused(let id) = surface.mode { return id }
        return nil
    }

    private func control(_ symbol: String, label: String, identifier: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.56), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(ModulaSpacing.xs)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

struct ModulaVideoSurface: View {
    let attachment: ModulaAttachment
    var coordinator: FeedVideoCoordinator?
    var onExpand: () -> Void
    var height: CGFloat? = 280
    var cornerRadius: CGFloat = ModulaRadius.small
    var allowsPlayback = true
    /// Extra top inset for the expand control when the surface sits under
    /// overlaid chrome (e.g. the Reels top bar).
    var controlsTopInset: CGFloat = 0
    /// Immersive feed card: no expand button (the rail has one), thin progress bar + time.
    var immersive = false
    /// Optional host-owned controller (Reels drives pause/speed/mute from its own gestures).
    var externalController: ModulaVideoPlaybackController? = nil
    /// The host is the single owner of activation, chrome, poster and
    /// gestures (Reels paging). Default false keeps every feed and
    /// immersive card exactly as it was: coordinator-gated, with the
    /// surface's own progress and tap. True means `allowsPlayback` alone
    /// decides, no coordinator visibility is reported, no immersive
    /// progress or play glyph is drawn here, the player neither taps nor
    /// posters, and going inactive suspends instead of releasing the
    /// controller into a black page.
    var hostManagedPlayback = false
    /// Layer fit, for a host that knows the video's real ratio.
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    /// Post media sized by PostMediaAspect: the poster fits the same
    /// aspect the player keeps, from the 1,280 px preview rather than
    /// the 480 px thumbnail. Stories/Reels keep their fill.
    var preservesAspect = false
    /// Adaptive tab: Stories (and other full-screen viewers that are not
    /// the feed or a post) never hand their video to the mini strip.
    var allowsAdaptiveHandoff = true
    /// Find 418: the post's author declarations. Drawn over the video
    /// permanently -- not part of the chrome that fades, not gated on
    /// playback, captions or the data-saver tap -- so the AI label stays
    /// while the video plays, scrubs or waits. Nil (reels, stories and
    /// payloads that do not say) draws nothing: no label is invented.
    var disclosures: PostDisclosures? = nil
    @State private var ownController = ModulaVideoPlaybackController()
    /// Adaptive tab: a surface that comes back for a video the mini strip
    /// holds adopts that same controller, so it shows the same player.
    @State private var adoptedController: ModulaVideoPlaybackController?
    @Environment(\.adaptiveVideoPost) private var adaptivePost
    /// Last visible bucket, to tell leaving the screen from arriving.
    @State private var adaptiveLastBucket = 0
    private var controller: ModulaVideoPlaybackController { adoptedController ?? externalController ?? ownController }
    private var adaptiveEligibleSurface: Bool { allowsAdaptiveHandoff && externalController == nil && !hostManagedPlayback }

    private func adaptiveHandOff() {
        guard adaptiveEligibleSurface else { return }
        AdaptiveTabVideoStore.shared.handOffIfEligible(
            controller: controller, attachmentID: attachment.id, post: adaptivePost,
            aspect: 16.0 / 9.0)
    }
    @State private var download = AttachmentDownloadModel()
    @State private var decodedPoster: UIImage?
    /// Data-saver / expensive-network gate: when prefetch is off, nothing is fetched
    /// until the user taps. Read from the policy up front (not only in `.task`) so
    /// the player can never attach — and fetch — before the policy is known.
    @State private var waitingForTap = !ModulaPreferences.prefetchesVideo()
    @Environment(AppEnvironment.self) private var app

    private var loadLabel: String {
        if let bytes = attachment.byteSize, bytes > 0 {
            return "Play video · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        }
        return "Play video"
    }

    /// The single video the coordinator considers active — and, when prefetch is
    /// off, only after the user tapped to play it, so data saver still means
    /// "nothing fetched until asked" even though playback now streams.
    private var isVideoActive: Bool {
        allowsPlayback && !waitingForTap
            && (hostManagedPlayback || coordinator?.activeVideoID == attachment.id || coordinator == nil)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ModulaVideoPlayer(
                resource: MediaResource(
                    id: attachment.id,
                    kind: .video,
                    url: playableURL,
                    posterURL: preservesAspect ? (attachment.previewURL ?? attachment.thumbnailURL) : attachment.bestPreviewURL,
                    altText: attachment.accessibilityDescription,
                    dimensions: attachment.dimensions.map { MediaDimensions(width: Int($0.width), height: Int($0.height)) },
                    duration: attachment.duration
                ),
                isActive: isVideoActive,
                controller: controller,
                fallbackPoster: decodedPoster,
                showsChrome: !immersive && !hostManagedPlayback,
                releasesOffscreen: externalController == nil,
                gravity: videoGravity,
                handlesTap: !hostManagedPlayback,
                showsPoster: !hostManagedPlayback,
                preservesPosterAspect: preservesAspect,
                keepsLayerWhenInactive: hostManagedPlayback
            )
            .frame(maxWidth: .infinity).frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            // Speed (#3): playback streams, so there is no download to wait on. The
            // player itself shows the poster + preparing state while the stream
            // buffers. The only overlay left is the data-saver gate (nothing fetched
            // until tap) and the no-URL-at-all case.
            if waitingForTap {
                // Data saver / expensive network: nothing is fetched until asked.
                // Tapping attaches the stream (no full download); the player then
                // autoplays only if the autoplay policy allows it.
                Button {
                    waitingForTap = false
                    controller.adaptiveEngaged = true
                } label: {
                    Label(loadLabel, systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .modulaPostMediaControl(in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHint("Plays this video. Data saver is on.")
            } else if playableURL != nil, attachment.bestPreviewURL == nil, decodedPoster == nil, controller.player == nil {
                // No poster and no player yet: an honest typed card with
                // the file's name, never a blank black rectangle.
                VStack(spacing: 8) {
                    Image(systemName: "play.rectangle.fill").font(.title2)
                    Text(attachment.displayName).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.06))
                .allowsHitTesting(false)
            } else if playableURL == nil {
                Label("Video unavailable", systemImage: "video.badge.exclamationmark")
                    .font(.caption.weight(.semibold))
                    .padding(12)
                    .modulaPostMediaControl(in: RoundedRectangle(cornerRadius: ModulaRadius.small, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if !immersive {
                Button(action: onExpand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.48), in: Circle())
                }
                .accessibilityLabel("Open full-screen video")
                .padding(ModulaSpacing.xs)
                .padding(.top, controlsTopInset)
            }
        }
        .overlay {
            if immersive, !hostManagedPlayback, controller.player != nil, controller.state == .paused || controller.state == .ready {
                Image(systemName: "play.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .modulaPostMediaControl(in: Circle())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            if immersive, !hostManagedPlayback, controller.player != nil {
                ImmersiveVideoProgress(controller: controller)
            }
        }
        .overlay(alignment: .topLeading) {
            if let disclosures, !disclosures.labels.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(disclosures.labels, id: \.self) { label in
                        Text(label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.black.opacity(0.62), in: Capsule())
                    }
                }
                .padding(8)
                .padding(.top, controlsTopInset)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(disclosures.spoken ?? "")
            }
        }
        // Speed: visible fraction quantised to 5% steps, so the coordinator is told only when the
        // bucket changes instead of on every scroll frame for every video cell.
        .onGeometryChange(for: Int.self) { [viewportHeight] proxy in
            // @Sendable transform: the viewport height is captured as a value (UIScreen is main-actor).
            ModulaVideoSurface.visibleBucket(proxy.frame(in: .global), viewportHeight: viewportHeight)
        } action: { bucket in
            if !hostManagedPlayback {
                coordinator?.updateVisibility(id: attachment.id, fraction: Double(bucket) / 20)
            }
            if adaptiveEligibleSurface {
                let store = AdaptiveTabVideoStore.shared
                if bucket == 0, adaptiveLastBucket > 0 {
                    // Scrolled off screen.
                    adaptiveHandOff()
                } else if bucket > 0, store.session?.attachmentID == attachment.id {
                    // Back on screen: take the player back and dismiss the strip.
                    if let held = store.heldController(for: attachment.id), held !== ownController {
                        adoptedController = held
                    }
                    store.sourceReturned(attachment.id)
                }
                adaptiveLastBucket = bucket
            }
        }
        .onAppear {
            if adaptiveEligibleSurface {
                controller.adaptiveAttachmentID = attachment.id
                controller.adaptivePost = adaptivePost
                AdaptiveTabVideoStore.shared.surfaceMounted(attachment.id)
                if let held = AdaptiveTabVideoStore.shared.heldController(for: attachment.id), held !== ownController {
                    adoptedController = held
                }
            }
        }
        .onDisappear {
            coordinator?.remove(id: attachment.id)
            // Left the post (or the cell was recycled) — hand an engaged video over first.
            adaptiveHandOff()
            controller.release()
            if adaptiveEligibleSurface { AdaptiveTabVideoStore.shared.surfaceUnmounted(attachment.id) }
        }
        .onChange(of: isVideoActive) { _, active in
            // Speed (#3): a cell/page that stops being the active video gives its
            // player back to the pool instead of holding a paused player (and its
            // buffers) for every mounted cell. Re-attaching on return is cheap:
            // the stream starts from the pool's pre-rolled item. PiP is safe —
            // `release()` recycles a PiP player only once PiP stops. A
            // host-managed page (Reels) keeps its suspended player: paging
            // back must land on the poster and position it left, never on
            // a released black page.
            if !active, !hostManagedPlayback {
                if adaptiveLastBucket == 0 { adaptiveHandOff() }
                controller.release()
            }
        }
        .task(id: attachment.id) {
            // Settings → Media → Video quality / Battery & Data → Data saver.
            waitingForTap = !ModulaPreferences.prefetchesVideo()
            // Speed (#3): playback streams the remote URL, so never start a full
            // download here. Only pick up a file that is already on disk (saved for
            // offline / previously downloaded) — the player prefers it over the stream.
            download.prepare(attachment, downloadsRemote: false, manager: app.attachmentDownloads)
        }
        .onChange(of: download.state) { _, state in
            guard case .downloaded(let url) = state, attachment.bestPreviewURL == nil else { return }
            generatePoster(from: url)
        }
    }

    // Speed (#3): stream the remote URL directly instead of waiting for a full
    // download. `ModulaVideoPlayer.attach` already handles remote URLs (2.5 s
    // forward buffer, pool pre-roll); a downloaded/cached file still wins when
    // present, so offline playback is unchanged. Full download remains only for
    // offline/save (AttachmentDownloadManager.download, used by the viewers and
    // Settings → Data & Storage → Downloads).
    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return attachment.playableURL
    }

    /// Speed: the generated poster used to be re-decoded at 1400 px on every
    /// appearance of the cell and never cached. Now it is generated once at
    /// 800 px (the card is ~390 pt wide) and cached on disk per attachment.
    private func generatePoster(from url: URL) {
        guard decodedPoster == nil else { return }
        Task {
            let key = "poster:\(attachment.id)"
            if let disk = await Task.detached(priority: .utility) { ModulaImageDiskCache.read(key) }.value,
               let cached = await Task.detached(priority: .utility) { ModulaRemoteImageDecoder.downsample(data: disk, maximumPixelSize: 800) }.value {
                decodedPoster = cached
                return
            }
            let image = await Task.detached(priority: .utility) { () -> UIImage? in
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 800, height: 800)
                guard let cgImage = try? generator.copyCGImage(at: CMTime(seconds: 0.1, preferredTimescale: 600), actualTime: nil) else { return nil }
                return UIImage(cgImage: cgImage)
            }.value
            if let image {
                if let jpeg = image.jpegData(compressionQuality: 0.85) {
                    Task.detached(priority: .utility) { ModulaImageDiskCache.write(jpeg, key: key) }
                }
                decodedPoster = image
            }
        }
    }

    /// Read once per body on the main actor; the geometry transform only does arithmetic.
    private var viewportHeight: CGFloat { UIScreen.main.bounds.height }

    nonisolated static func visibleBucket(_ frame: CGRect, viewportHeight: CGFloat) -> Int {
        guard frame.height > 0 else { return 0 }
        let top = max(frame.minY, 0)
        let bottom = min(frame.maxY, viewportHeight)
        let visible = max(0, bottom - top)
        return Int((visible / frame.height * 20).rounded())
    }
}

struct ModulaPDFSurface: View {
    let attachment: ModulaAttachment
    var onOpen: () -> Void
    /// When true, sits flush inside a parent card (no second-card chrome).
    var embedded = false
    var shareGate: ShareGate = .blocked
    @Environment(AppEnvironment.self) private var app
    @State private var download = AttachmentDownloadModel()
    @State private var reader: PDFReaderLaunch?
    @State private var readingVersion = 0
    @Namespace private var zoomNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var corner: CGFloat { embedded ? 14 : ModulaRadius.medium }

    private var fileURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return nil
    }

    private var failed: Bool {
        if case .failed = download.state { return true }
        return false
    }

    var body: some View {
        ModulaPDFInlineCarousel(
            attachment: attachment,
            fileURL: fileURL,
            failed: failed,
            // Bounded in a feed card: at 400 pt plus its footer a PDF
            // after a media carousel took most of the screen and ran
            // under the bottom bars. The reader is one tap away.
            height: embedded ? 320 : 420,
            onRetry: {
                Task {
                    try? await app.attachmentDownloads.remove(attachment)
                    download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads)
                }
            },
            readingVersion: readingVersion,
            shareGate: shareGate,
            onOpen: { page in
                // Open our own immersive reader (zoom morph from the card); fall back to the host viewer.
                if let fileURL { reader = PDFReaderLaunch(url: fileURL, page: page) }
                else { PDFReaderStartPage.set(page, for: attachment.id); onOpen() }
            }
        )
        .background(Color.primary.opacity(embedded ? 0.03 : 0.05))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            if !embedded {
                RoundedRectangle(cornerRadius: corner, style: .continuous).stroke(Color.primary.opacity(0.08))
            }
        }
        .matchedTransitionSource(id: attachment.id, in: zoomNamespace)
        .task(id: attachment.id) {
            download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .onDisappear { if reader == nil { download.cancel(attachment.id) } }
        .fullScreenCover(item: $reader, onDismiss: { readingVersion &+= 1 }) { launch in
            let content = ModulaPDFImmersiveReader(url: launch.url, key: attachment.id, title: attachment.displayName, startPage: launch.page, shareGate: shareGate) { reader = nil }
            if reduceMotion {
                content
            } else {
                content.navigationTransition(.zoom(sourceID: attachment.id, in: zoomNamespace))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(attachment.accessibilityLabel)
    }
}

struct PDFReaderLaunch: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let page: Int
}

/// Hands the tapped carousel page to the full-screen reader (consumed once).
@MainActor
enum PDFReaderStartPage {
    private static var pages: [AttachmentID: Int] = [:]
    static func set(_ page: Int, for id: AttachmentID) { pages[id] = max(0, page) }
    static func take(for id: AttachmentID) -> Int { pages.removeValue(forKey: id) ?? 0 }
}

struct ModulaDocumentCard: View {
    let attachment: ModulaAttachment
    var onOpen: () -> Void
    var embedded = false
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: ModulaSpacing.sm) {
                documentIcon
                VStack(alignment: .leading, spacing: 3) {
                    Text(attachment.displayName).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(documentDetail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
            }
            .padding(embedded ? 10 : ModulaSpacing.sm)
            .background(
                Color.primary.opacity(embedded ? 0.04 : 0.045),
                in: RoundedRectangle(cornerRadius: embedded ? 12 : ModulaRadius.medium, style: .continuous)
            )
            .modulaFramelessHairline(in: RoundedRectangle(cornerRadius: embedded ? 12 : ModulaRadius.medium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.accessibilityLabel)
        .accessibilityHint("Downloads and opens a Quick Look preview")
    }

    private var documentDetail: String {
        [attachment.uniformType?.localizedDescription, attachment.byteSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }]
            .compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "Document"
    }

    @ViewBuilder private var documentIcon: some View {
        if let previewURL = attachment.bestPreviewURL {
            ModulaRemoteImage(url: previewURL, cacheKey: "attachment:\(attachment.id):document-preview", maximumPixelSize: 320) { phase in
                if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: attachment.kind.defaultSystemImage).font(.title2).foregroundStyle(.primary) }
            }
            .frame(width: 48, height: 52).clipped()
            .background(app.appearance.liveAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: ModulaRadius.small))
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.small))
        } else {
            Image(systemName: attachment.kind.defaultSystemImage)
                .font(.title2).foregroundStyle(.primary)
                .frame(width: 48, height: 52)
                .background(app.appearance.liveAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: ModulaRadius.small))
        }
    }
}

struct ModulaAudioSurface: View {
    let attachment: ModulaAttachment
    var onExpand: () -> Void
    var embedded = false
    /// Where the audio came from, recorded with its download.
    var shareGate: ShareGate = .blocked
    @State private var audio = ModulaAudioPlayerState()
    @State private var download = AttachmentDownloadModel()
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaFramelessFeedPost) private var frameless

    var body: some View {
        ZStack {
            HStack(spacing: ModulaSpacing.sm) {
                Button {
                    if let url = playableURL { audio.attach(url: url); audio.toggle() }
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3.bold()).foregroundStyle(.white).frame(width: 48, height: 48)
                        .background(app.appearance.liveAccent, in: Circle())
                }
                .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
                .disabled(playableURL == nil)
                VStack(alignment: .leading, spacing: 5) {
                    Text(attachment.metadata.title ?? attachment.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(attachment.metadata.creator ?? "Audio").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        ForEach(0..<22, id: \.self) { index in
                            Capsule().fill(index < Int(audio.progress * 22) ? app.appearance.liveAccent : Color.secondary.opacity(0.3))
                                .frame(width: 3, height: CGFloat(7 + ((index * 7) % 13)))
                        }
                    }
                    .accessibilityHidden(true)
                }
                Spacer()
                Button(action: onExpand) { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                    .accessibilityLabel("Open audio player")
            }
            if case .downloading = download.state {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 54)
            } else if case .failed = download.state {
                HStack {
                    Label("Audio unavailable", systemImage: "waveform.badge.exclamationmark")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Retry", systemImage: "arrow.clockwise") {
                        download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads)
                    }
                    .labelStyle(.iconOnly)
                }
                .padding(.horizontal, ModulaSpacing.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(frameless ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(.regularMaterial))
            }
        }
        .padding(embedded ? 10 : ModulaSpacing.sm)
        .background(
            Color.primary.opacity(embedded ? 0.04 : 0.045),
            in: RoundedRectangle(cornerRadius: embedded ? 12 : ModulaRadius.medium, style: .continuous)
        )
        .modulaFramelessHairline(in: RoundedRectangle(cornerRadius: embedded ? 12 : ModulaRadius.medium, style: .continuous))
        .onDisappear { audio.release() }
        .task(id: attachment.id) {
            download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(attachment.accessibilityLabel)
    }

    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return attachment.localFileURL
    }
}

struct ModulaLinkPreview: View {
    let content: LinkContent
    var onOpen: (URL) -> Void
    var embedded = false
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            guard let url = content.destination, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            onOpen(url)
        } label: {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                if let imageURL = content.imageURL {
                    ModulaRemoteImage(url: imageURL, cacheKey: "link:\(imageURL.absoluteString)", maximumPixelSize: 320) { phase in
                        if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFill() } else { Color.primary.opacity(0.06) }
                    }
                    .frame(width: 76, height: 76).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.small))
                }
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text(content.domain ?? content.destination?.host ?? "Link").font(.caption2.weight(.bold)).foregroundStyle(app.appearance.liveAccent)
                    if let title = content.title { Text(title).font(.subheadline.weight(.semibold)).lineLimit(2) }
                    if let description = content.description { Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(embedded ? 10 : ModulaSpacing.sm)
            .background(
                Color.primary.opacity(embedded ? 0.04 : 0.045),
                in: RoundedRectangle(cornerRadius: embedded ? 12 : ModulaRadius.medium, style: .continuous)
            )
            .modulaFramelessHairline(in: RoundedRectangle(cornerRadius: embedded ? 12 : ModulaRadius.medium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(content.title ?? content.domain ?? "Link")
        .accessibilityHint("Opens in browser")
        .task(id: content.destination) {
            // Speed (preconnect): structured-link posts render this preview,
            // not a card, so no preload ever fires for them — the preconnect
            // (DNS + TLS, no fetch) is the cheap fallback. Skipped when a
            // preload is already live for the host; see ModulaBrowserPreconnect.
            guard let url = content.destination, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            ModulaBrowserPreconnect.request(url)
        }
        .onDisappear {
            if let url = content.destination { ModulaBrowserPreconnect.cancel(for: url) }
        }
    }
}

struct ModulaPostMetadataChip: View {
    let systemImage: String
    let title: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .modulaPostInnerSurface(in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

@MainActor
private final class ModulaThumbnailCache {
    static let shared = ModulaThumbnailCache()
    private let storage = NSCache<NSString, UIImage>()

    private init() { storage.countLimit = 80 }
    func image(for id: AttachmentID) -> UIImage? { storage.object(forKey: id as NSString) }
    func insert(_ image: UIImage, for id: AttachmentID) { storage.setObject(image, forKey: id as NSString) }
}

struct PostCanonicalContent: View {
    let source: SocialPost
    var presentation: PostPresentation = .feed
    var videoCoordinator: FeedVideoCoordinator?
    var onOpenAttachment: (@MainActor (ModulaAttachment) -> Void)?
    var onOpenModule: (@MainActor (SocialPostModule) -> Void)?
    var embeddedAttachments = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ModulaPostContentRenderer(
            post: ModulaPostMapper.map(source),
            presentation: presentation,
            videoCoordinator: videoCoordinator,
            onOpenAttachment: { onOpenAttachment?($0) },
            onOpenLink: { openURL($0) },
            onOpenModule: { onOpenModule?($0) },
            embeddedAttachments: embeddedAttachments
        )
    }
}
