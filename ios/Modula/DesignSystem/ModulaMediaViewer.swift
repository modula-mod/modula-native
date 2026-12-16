import AVKit
import ImageIO
import Photos
import SwiftUI
import VisionKit

enum ModulaMediaViewerSource: Hashable, Sendable {
    case remote(URL)
    case asset(String)
    case symbol(String)
    /// Round 11: a video page in a mixed photo/video gallery (plays in place, poster first).
    case video(URL, poster: URL?)
}

struct ModulaMediaViewerItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let source: ModulaMediaViewerSource?
    let accessibilityDescription: String
    var allowsShare: Bool = true
    /// No audience travelled with the media, no share door. A post
    /// attachment carries its post; public identity art and the person's
    /// own files are established.
    var shareGate: ShareGate = .blocked
    /// Established media with a canonical address (identity art) shares
    /// that address in the shared sheet, never a raw media URL.
    var sharePayload: SharePayload? = nil
    /// Round 11: caption under the media (post text or the photo's alt text). Never truncated:
    /// long captions scroll inside their panel.
    var caption: String? = nil

    var url: URL? {
        switch source {
        case .remote(let url): return url
        case .video(let url, _): return url
        default: return nil
        }
    }

    var isVideo: Bool {
        if case .video = source { return true }
        return false
    }

    init(
        id: String? = nil,
        title: String,
        source: ModulaMediaViewerSource?,
        accessibilityDescription: String,
        allowsShare: Bool = true,
        caption: String? = nil,
        shareGate: ShareGate = .blocked,
        sharePayload: SharePayload? = nil
    ) {
        self.id = id ?? "\(title)|\(String(describing: source))"
        self.title = title
        self.source = source
        self.accessibilityDescription = accessibilityDescription
        self.allowsShare = allowsShare
        self.shareGate = shareGate
        self.sharePayload = sharePayload
        let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.caption = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    init(title: String, url: URL?, accessibilityDescription: String, allowsShare: Bool = true,
         shareGate: ShareGate = .blocked, sharePayload: SharePayload? = nil) {
        self.init(
            title: title,
            source: url.map(ModulaMediaViewerSource.remote),
            accessibilityDescription: accessibilityDescription,
            allowsShare: allowsShare,
            shareGate: shareGate,
            sharePayload: sharePayload
        )
    }
}

enum ModulaMediaViewerTransition: Sendable {
    case fade
    case sourceZoom
    case reducedMotion
}

struct ModulaMediaViewerControls: View {
    let title: String
    var index: Int
    var count: Int
    var shareURL: URL?
    var allowsShare: Bool
    var shareGate: ShareGate = .blocked
    var sharePayload: SharePayload? = nil
    var isVideo: Bool = false
    var caption: String? = nil
    /// True only once on-device analysis actually found text on this page:
    /// no text, no door. Entering the mode is the person's explicit choice.
    var showsSelectText: Bool = false
    var onSelectText: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    @State private var captionExpanded = false
    @State private var shareItem: ShareSheetItem?

    private func gated(_ perform: @escaping @MainActor () -> Void) {
        PostSharing.run(shareGate, app: app, otherwise: { _ in
            shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
        }, perform: perform)
    }

    var body: some View {
        VStack {
            HStack(spacing: ModulaSpacing.sm) {
                // The close button itself lives in the viewer's persistent
                // top layer (never hidden with these controls); this keeps
                // the title centred under it.
                Color.clear.frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .accessibilityHidden(true)
                Spacer()
                VStack(spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                    if count > 1 {
                        Text("\(index + 1) of \(count)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if allowsShare, shareGate != .blocked, let shareURL {
                    // Share, plus Save to Photos / Copy image (same checked
                    // permission). Post media shares the post's canonical
                    // address in the shared sheet, never the raw media URL;
                    // only the person's own file, with no canonical address,
                    // goes to the iOS sheet as a file.
                    Menu {
                        if case .post(let id) = shareGate {
                            Button {
                                gated {
                                    shareItem = ShareSheetItem(.content(.init(
                                        kind: .media, title: title,
                                        url: ModulaShareLink.post(id),
                                        imageURL: isVideo ? nil : shareURL, access: .link)))
                                }
                            } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        } else if let sharePayload {
                            Button { shareItem = ShareSheetItem(sharePayload) } label: {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                        } else {
                            ShareLink(item: shareURL) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                        if !isVideo {
                            Button { gated { Task { await ModulaImageActions.saveToPhotos(shareURL) } } } label: {
                                Label("Save to Photos", systemImage: "square.and.arrow.down")
                            }
                            Button { gated { Task { await ModulaImageActions.copy(shareURL) } } } label: {
                                Label("Copy image", systemImage: "doc.on.doc")
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .tint(.primary)
                    .accessibilityLabel("Share \(title)")
                } else {
                    Color.clear.frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.top, ModulaSpacing.xs)
            Spacer()
            if showsSelectText {
                HStack {
                    Spacer()
                    Button(action: onSelectText) {
                        Label("Select text", systemImage: "text.viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, ModulaSpacing.md)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Select text in this photo")
                    .accessibilityHint("Turns on text selection. Done turns it off again.")
                    .accessibilityIdentifier("media.viewer.selectText")
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.bottom, count > 1 || caption != nil ? ModulaSpacing.xs : ModulaSpacing.md)
            }
            if count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<count, id: \.self) { page in
                        Capsule()
                            .fill(page == index ? Color.white : Color.white.opacity(0.35))
                            .frame(width: page == index ? 18 : 6, height: 6)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: index)
                .padding(.bottom, caption == nil ? ModulaSpacing.md : ModulaSpacing.xs)
                .accessibilityHidden(true)
            }
            if let caption {
                captionPanel(caption)
            }
        }
        .allowsHitTesting(true)
        .modulaShareSheet(item: $shareItem)
        .onChange(of: index) { _, _ in captionExpanded = false }
    }

    /// Caption in a glass panel: two lines' worth of height until tapped, then up to 40% of the
    /// screen; always scrollable, so nothing is ever cut off.
    private func captionPanel(_ caption: String) -> some View {
        ScrollView {
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: captionExpanded ? 280 : 64)
        .padding(ModulaSpacing.sm)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: true)
        .environment(\.colorScheme, .dark)
        .onTapGesture {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { captionExpanded.toggle() }
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.bottom, ModulaSpacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Caption: \(caption)")
        .accessibilityIdentifier("media.viewer.caption")
    }
}

/// Reusable full-screen image gallery. Paging stays disabled while a page is zoomed,
/// preventing horizontal page and image-pan gestures from competing.
struct ModulaMediaViewer: View {
    let items: [ModulaMediaViewerItem]
    var initialID: String?
    var transition: ModulaMediaViewerTransition = .sourceZoom
    var onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Optional: covers presented without the app environment (labs, previews) just skip prefetch.
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @State private var selection: String
    @State private var zoomedPageID: String?
    @State private var controlsVisible = true
    /// 0…1 while the current page is pulled down to close (finger-following dismiss).
    @State private var pullProgress: CGFloat = 0
    /// Find 304A: the selected page whose on-device analysis found text, and
    /// the page the person explicitly put into text-selection mode. The
    /// VisionKit view accepts no touch at all outside that mode, so the
    /// ordinary viewer gestures never compete with it on any photo.
    @State private var liveTextAvailablePageID: String?
    @State private var liveTextActivePageID: String?
    /// Find 483: light table over this gallery's photos.
    @State private var showsLightTable = false
    private var photoItems: [ModulaMediaViewerItem] {
        items.filter { if case .remote = $0.source { return true }; if case .asset = $0.source { return true }; return false }
    }

    init(
        items: [ModulaMediaViewerItem],
        initialID: String? = nil,
        transition: ModulaMediaViewerTransition = .sourceZoom,
        onDismiss: @escaping () -> Void
    ) {
        let safeItems = items.isEmpty
            ? [ModulaMediaViewerItem(title: "Media", source: nil, accessibilityDescription: "Unavailable media", allowsShare: false)]
            : items
        self.items = safeItems
        self.initialID = initialID
        self.transition = transition
        self.onDismiss = onDismiss
        self._selection = State(initialValue: initialID ?? safeItems[0].id)
    }

    init(
        title: String,
        url: URL?,
        accessibilityDescription: String,
        allowsShare: Bool = true,
        onDismiss: @escaping () -> Void
    ) {
        let item = ModulaMediaViewerItem(
            title: title,
            url: url,
            accessibilityDescription: accessibilityDescription,
            allowsShare: allowsShare
        )
        self.init(items: [item], initialID: item.id, onDismiss: onDismiss)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(1 - pullProgress * 0.75).ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(items) { item in
                    ModulaMediaViewerPage(
                        item: item,
                        isSelected: selection == item.id,
                        onZoomChanged: { zoomed in zoomedPageID = zoomed ? item.id : nil },
                        onDismiss: dismiss,
                        onToggleControls: { controlsVisible.toggle() },
                        onPullChanged: { pullProgress = $0 },
                        showsZoomControls: controlsVisible,
                        isLiveTextActive: liveTextActivePageID == item.id,
                        onLiveTextAvailabilityChanged: { available in
                            if available {
                                if selection == item.id { liveTextAvailablePageID = item.id }
                            } else {
                                if liveTextAvailablePageID == item.id { liveTextAvailablePageID = nil }
                                // Fail safe: a page that stops being eligible
                                // (zoom, re-decode, paging away) leaves the
                                // mode too, never a mode with nothing in it.
                                if liveTextActivePageID == item.id { liveTextActivePageID = nil }
                            }
                        }
                    )
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // Paging is off in text-selection mode by design, not by
            // gesture arbitration: Done (or Close) is the way out.
            .scrollDisabled(zoomedPageID != nil || liveTextActivePageID != nil)
            // While the light table covers the viewer, the covered pages
            // are out of the accessibility tree and take no touches:
            // VoiceOver meets the comparison only, never hidden photos.
            .accessibilityHidden(showsLightTable)
            .allowsHitTesting(!showsLightTable)

            if controlsVisible, liveTextActivePageID == nil, let currentItem {
                ModulaMediaViewerControls(
                    title: currentItem.title,
                    index: currentIndex,
                    count: items.count,
                    shareURL: currentItem.url,
                    allowsShare: currentItem.allowsShare,
                    shareGate: currentItem.shareGate,
                    sharePayload: currentItem.sharePayload,
                    isVideo: currentItem.isVideo,
                    caption: currentItem.caption,
                    showsSelectText: liveTextAvailablePageID == currentItem.id,
                    onSelectText: {
                        HapticEngine.shared.play(.selectionChanged)
                        liveTextActivePageID = currentItem.id
                        controlsVisible = false
                    }
                )
                .opacity(1 - min(pullProgress * 3, 1))
                .transition(.opacity)
                .accessibilityHidden(showsLightTable)
                .allowsHitTesting(!showsLightTable)
            }

            if showsLightTable {
                ModulaLightTableView(items: photoItems,
                                     startIndex: photoItems.firstIndex(where: { $0.id == selection }) ?? 0) {
                    showsLightTable = false
                }
                .zIndex(20)
            }

            // The safe exit, in the top layer of the ZStack: above the
            // paging TabView, above every page and above the VisionKit
            // view, and never hidden with the controls or faded by a pull.
            // Whatever any system interaction does with touches below it,
            // Close is always visible, tappable and in the accessibility
            // tree; in text-selection mode Done sits beside it.
            VStack {
                HStack(spacing: ModulaSpacing.sm) {
                    if !showsLightTable {
                        ModulaCloseButton(title: "Close media", size: ModulaLayout.minimumTouch, action: dismiss)
                    }
                    Spacer()
                    if controlsVisible, !showsLightTable, photoItems.count >= 2, liveTextActivePageID == nil {
                        Button {
                            HapticEngine.shared.play(.selection)
                            showsLightTable = true
                        } label: {
                            Label("Compare", systemImage: "rectangle.split.2x1")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, ModulaSpacing.md)
                                .frame(minHeight: ModulaLayout.minimumTouch)
                                .modulaGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Two photos side by side with one zoom and pan. Nothing is deleted there.")
                        .accessibilityIdentifier("media.viewer.compare")
                    }
                    if liveTextActivePageID != nil {
                        Button {
                            HapticEngine.shared.play(.selectionChanged)
                            liveTextActivePageID = nil
                            controlsVisible = true
                        } label: {
                            Text("Done")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, ModulaSpacing.md)
                                .frame(minHeight: ModulaLayout.minimumTouch)
                                .modulaGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Done selecting text")
                        .accessibilityIdentifier("media.viewer.liveTextDone")
                    }
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.top, ModulaSpacing.xs)
                Spacer()
            }
            .accessibilityHidden(showsLightTable)
            .allowsHitTesting(!showsLightTable)
        }
        .accessibilityAction(.escape) {
            if showsLightTable {
                // Escape closes the comparison first, back to the viewer
                // it covered; a second escape dismisses the viewer.
                showsLightTable = false
            } else if liveTextActivePageID != nil {
                liveTextActivePageID = nil
                controlsVisible = true
            } else {
                dismiss()
            }
        }
        .statusBarHidden(true)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: controlsVisible)
        .onChange(of: selection) { _, _ in
            zoomedPageID = nil
            liveTextActivePageID = nil
            liveTextAvailablePageID = nil
            HapticEngine.shared.play(.selectionChanged)
            prefetchNeighbours()
        }
        .onAppear { prefetchNeighbours() }
        .accessibilityIdentifier("media.viewer")
    }

    private var currentIndex: Int { items.firstIndex(where: { $0.id == selection }) ?? 0 }
    private var currentItem: ModulaMediaViewerItem? { items[safe: currentIndex] }

    private func dismiss() {
        HapticEngine.shared.play(.selectionChanged)
        onDismiss()
    }

    /// Speed: the previous/next photo is fetched and decoded before the swipe lands on it.
    /// Decoded at the viewer cap (screen × scale), not 4096 px: one 4096 px photo
    /// (~67 MB) used to evict the whole shared image cache.
    private func prefetchNeighbours() {
        guard let client = app?.client else { return }
        let index = currentIndex
        let cap = ceil(UIScreen.main.bounds.width * UIScreen.main.scale)
        for neighbour in [index + 1, index - 1] {
            guard let item = items[safe: neighbour] else { continue }
            switch item.source {
            case .remote(let url):
                ModulaImagePrefetcher.prefetch(url: url, cacheKey: "viewer:\(item.id)", maximumPixelSize: cap, client: client)
            case .video(_, let poster?):
                ModulaImagePrefetcher.prefetch(url: poster, cacheKey: "viewer-poster:\(item.id)", maximumPixelSize: 1_600, client: client)
            default:
                continue
            }
        }
    }
}

// MARK: - Find 608: the second pinch must not jump

/// One anchored zoom transform for the viewer and the light table.
///
/// Content is drawn with `scaleEffect` about the centre and then an
/// offset, so a content point `p` lands at
/// `centre + scale * (p - centre) + offset`. A pinch is always
/// worked out from the transform COMMITTED before the gesture began,
/// never from the live one: the scale is clamped first, and only
/// then is the translation solved so the content point that was
/// under the fingers at pinch start is still under them. That order
/// is the whole invariant. Clamping after solving the translation,
/// or scaling about the centre and keeping the old offset (what the
/// viewer did), moves the photo under the fingers -- and on a second
/// pinch, where the offset is no longer zero, it visibly jumps.
///
/// The offset is then kept inside the zoomed edges, so at an edge
/// the clamp can still win over the anchor: nothing pans off into
/// black. Pinch is direct manipulation and is never animated;
/// buttons and double tap go through this same maths and honour
/// Reduce Motion at the call site. Rotation, inertia and a pan
/// travelling with the pinch centroid are deliberately not claimed.
enum ModulaAnchoredZoom {
    struct Transform: Equatable, Sendable {
        var scale: CGFloat
        var offset: CGSize
        static let identity = Transform(scale: 1, offset: .zero)
    }

    static func clampedScale(_ scale: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        guard scale.isFinite else { return minimum }
        return min(max(scale, minimum), maximum)
    }

    /// Inside the zoomed edges; at 1x there is nowhere to be.
    static func clampedOffset(_ offset: CGSize, scale: CGFloat, size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return offset }
        guard scale > 1 else { return .zero }
        let x = size.width * (scale - 1) / 2
        let y = size.height * (scale - 1) / 2
        return CGSize(width: min(max(offset.width, -x), x),
                      height: min(max(offset.height, -y), y))
    }

    static func screenPoint(content: CGPoint, transform: Transform, size: CGSize) -> CGPoint {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        return CGPoint(
            x: centre.x + transform.scale * (content.x - centre.x) + transform.offset.width,
            y: centre.y + transform.scale * (content.y - centre.y) + transform.offset.height)
    }

    static func contentPoint(screen: CGPoint, transform: Transform, size: CGSize) -> CGPoint {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let scale = transform.scale == 0 ? 1 : transform.scale
        return CGPoint(
            x: centre.x + (screen.x - centre.x - transform.offset.width) / scale,
            y: centre.y + (screen.y - centre.y - transform.offset.height) / scale)
    }

    /// The transform for one pinch event. `base` is the committed
    /// pre-gesture transform, `anchor` the pinch start in the
    /// untransformed page or pane, `magnification` the gesture's own
    /// value. A magnification of 1 returns the base unchanged, which
    /// is what "the second pinch does not jump" means in code.
    static func pinch(base: Transform, magnification: CGFloat, anchor: CGPoint,
                      size: CGSize, minimum: CGFloat = 1, maximum: CGFloat) -> Transform {
        // Clamp before translation, always.
        let scale = clampedScale(base.scale * magnification, minimum: minimum, maximum: maximum)
        guard size.width > 0, size.height > 0 else {
            return Transform(scale: scale, offset: base.offset)
        }
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let content = contentPoint(screen: anchor, transform: base, size: size)
        let offset = CGSize(
            width: anchor.x - (centre.x + scale * (content.x - centre.x)),
            height: anchor.y - (centre.y + scale * (content.y - centre.y)))
        return Transform(scale: scale,
                         offset: clampedOffset(offset, scale: scale, size: size))
    }

    /// A button or double tap to an absolute scale, through the same
    /// maths: buttons anchor at the centre, so the middle of the
    /// photo stays the middle, and no control can reach a crop the
    /// gesture could not.
    static func zoom(base: Transform, to target: CGFloat, anchor: CGPoint? = nil,
                     size: CGSize, minimum: CGFloat = 1, maximum: CGFloat) -> Transform {
        let target = clampedScale(target, minimum: minimum, maximum: maximum)
        guard base.scale > 0 else { return .identity }
        return pinch(base: base, magnification: target / base.scale,
                     anchor: anchor ?? CGPoint(x: size.width / 2, y: size.height / 2),
                     size: size, minimum: minimum, maximum: maximum)
    }
}

struct ModulaMediaViewerPage: View {
    let item: ModulaMediaViewerItem
    var isSelected: Bool
    var onZoomChanged: (Bool) -> Void
    var onDismiss: () -> Void
    var onToggleControls: () -> Void
    /// Pull-down-to-close progress (0…1) so the viewer can fade its backdrop with the finger.
    var onPullChanged: (CGFloat) -> Void = { _ in }
    /// Find 608: zoom buttons travel with the other controls, so a
    /// tap that hides the chrome hides them too.
    var showsZoomControls: Bool = true
    /// Find 304A explicit text-selection mode for this page.
    var isLiveTextActive: Bool = false
    var onLiveTextAvailabilityChanged: (Bool) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var settledScale: CGFloat = 1
    @State private var settledOffset: CGSize = .zero
    /// Find 608: the transform committed before the current pinch,
    /// captured on its first event and dropped when it ends. Every
    /// event of the gesture is solved from this, never from the live
    /// scale, so events cannot compound.
    @State private var pinchBase: ModulaAnchoredZoom.Transform?
    private static let maximumScale: CGFloat = 4
    @State private var retryID = 0
    @State private var pageSize: CGSize = .zero
    /// Speed: full-screen decode cap — screen width × display scale. The largest
    /// iPhone needs ~1290 px; the old 4096 px decode cost ~67 MB per photo and
    /// evicted the whole 160 MB shared image cache on the way back to the feed.
    private var viewerMaxPixels: CGFloat {
        ceil(UIScreen.main.bounds.width * UIScreen.main.scale)
    }
    /// Snaps back without bounce when a pull is released short of closing.
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.26, bounce: 0)))
    private var gestureOffset: CGSize = .zero

    private var pullProgress: CGFloat {
        guard scale <= 1.05 else { return 0 }
        return min(max(gestureOffset.height / 320, 0), 1)
    }

    var body: some View {
        // Find 608: the gestures sit on the UNtransformed page, not on
        // the scaled photo. A pinch start, a double tap and a drag
        // therefore all report page points, which is the space
        // ModulaAnchoredZoom solves in; attached to the scaled view
        // they reported a space that moved with the zoom itself.
        ZStack {
            mediaContent
                .scaleEffect(scale * (1 - pullProgress * 0.22))
                .offset(x: settledOffset.width + gestureOffset.width, y: settledOffset.height + gestureOffset.height)
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                pageSize = size
                // Explicit resize policy: rotation or a window change
                // keeps the scale and re-clamps the offset into the
                // new edges, never a crop past the photo.
                settledOffset = ModulaAnchoredZoom.clampedOffset(settledOffset, scale: scale, size: size)
            }
            // In text-selection mode the viewer's own pinch and drag are
            // masked out (.subviews, as video pages already do, so the
            // interaction below keeps its gestures) and its taps do
            // nothing; Close/Done above are the exit.
            .gesture(magnifyGesture, including: isLiveTextActive || item.isVideo ? .subviews : .all)
            .simultaneousGesture(panGesture, including: isLiveTextActive ? .subviews : .all)
            // Enhancements-50: double-tap registered first so it isn't swallowed by the single tap.
            .onTapGesture(count: 2) { location in if !item.isVideo, !isLiveTextActive { toggleZoom(at: location) } }
            .onTapGesture { if !isLiveTextActive { onToggleControls() } }
            .onChange(of: isSelected) { _, selected in if !selected { reset() } }
            .onChange(of: pullProgress) { _, progress in onPullChanged(progress) }
            .accessibilityLabel(item.accessibilityDescription)
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: "Zoom in") { stepZoom(1.5) }
            .accessibilityAction(named: "Zoom out") { stepZoom(1 / 1.5) }
            .accessibilityAction(named: "Reset zoom") { reset() }
            .accessibilityAction(named: "Dismiss") { onDismiss() }
            .overlay(alignment: .trailing) {
                if showsZoomControls, isSelected, !item.isVideo, !isLiveTextActive,
                   item.source != nil {
                    zoomControls
                }
            }
    }

    /// Find 608: pinch is never the only way in. Visible buttons, at
    /// full touch size, through the same anchored maths; Reduce
    /// Motion lands them still.
    private var zoomControls: some View {
        VStack(spacing: 2) {
            zoomButton("plus.magnifyingglass", label: "Zoom in",
                       identifier: "media.viewer.zoomIn",
                       disabled: scale >= Self.maximumScale) { stepZoom(1.5) }
            zoomButton("minus.magnifyingglass", label: "Zoom out",
                       identifier: "media.viewer.zoomOut",
                       disabled: scale <= 1) { stepZoom(1 / 1.5) }
            if scale > 1.05 {
                zoomButton("arrow.counterclockwise", label: "Reset zoom",
                           identifier: "media.viewer.zoomReset",
                           disabled: false) { reset() }
            }
        }
        .padding(4)
        .modulaGlass(in: Capsule(), interactive: true)
        .environment(\.colorScheme, .dark)
        .padding(.trailing, ModulaSpacing.sm)
    }

    private func zoomButton(_ systemName: String, label: String, identifier: String,
                            disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Image(systemName: systemName)
                .foregroundStyle(.white)
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private var mediaContent: some View {
        switch item.source {
        case .remote(let url):
            // Decode cap: screen width × scale (~1290 px on the largest iPhones).
            // The old 4096 px decode cost ~67 MB per photo and evicted the feed cache.
            // Zoomed past ~2×, re-decode sharper (4096 px) from the disk cache — the
            // task id flips with the zoom tier, so the reload only happens on crossing.
            ModulaRemoteImage(url: url, cacheKey: "viewer:\(item.id)", maximumPixelSize: settledScale > 2 ? 4_096 : viewerMaxPixels, retryID: retryID + (settledScale > 2 ? 10_000 : 0)) { phase in
                switch phase {
                case .success(let image):
                    // Find 304A: Live Text, text selection only, on the decoded still already
                    // on screen. Unsupported devices (and any animated image) keep the plain
                    // SwiftUI image exactly as before — no button, no explanation row.
                    if ModulaLiveTextGate.isEligible(isSupported: ImageAnalyzer.isSupported, isStill: image.images == nil) {
                        ModulaLiveTextImageView(
                            image: image,
                            isPageEligible: ModulaLiveTextGate.shouldAnalyse(isSelected: isSelected, scale: scale, settledScale: settledScale),
                            isTextSelectionActive: isLiveTextActive,
                            supplementaryBottomInset: item.caption == nil ? 56 : 148,
                            onAvailabilityChanged: onLiveTextAvailabilityChanged
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                case .loading: ProgressView().tint(Color.modulaOnPrimary)
                case .failure: fallback.overlay(alignment: .bottom) {
                    Button {
                        HapticEngine.shared.play(.lightImpact)
                        retryID += 1
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, ModulaSpacing.lg).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .modulaPrimaryCTA()
                    .padding(.bottom, 44)
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .asset(let name):
            Image(name).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .video(let url, let poster):
            ModulaMediaViewerVideoPage(id: item.id, url: url, poster: poster, isSelected: isSelected)
        case .symbol(let name):
            Image(systemName: name)
                .resizable().scaledToFit()
                .foregroundStyle(.white.opacity(0.9))
                .padding(70)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case nil:
            fallback
        }
    }

    private var fallback: some View {
        VStack(spacing: ModulaSpacing.sm) {
            Image(systemName: "photo").font(.largeTitle)
            Text(item.title).font(.headline)
        }
        .foregroundStyle(.white.opacity(0.78))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                // Enhancements-50: pinch is direct manipulation, not motion — it now works with
                // Reduce Motion on. A tick marks the 4× limit (feedback at the boundary).
                // Find 608: anchored at the pinch start, solved from the
                // committed pre-gesture transform, scale clamped before
                // the translation. The old centre scale kept the old
                // offset, so a second pinch jumped.
                let base = pinchBase
                    ?? ModulaAnchoredZoom.Transform(scale: settledScale, offset: settledOffset)
                pinchBase = base
                let next = ModulaAnchoredZoom.pinch(
                    base: base, magnification: value.magnification,
                    anchor: value.startLocation, size: pageSize,
                    maximum: Self.maximumScale)
                if next.scale == Self.maximumScale, scale < Self.maximumScale {
                    HapticEngine.shared.play(.dragThreshold)
                }
                scale = next.scale
                settledOffset = next.offset
                onZoomChanged(scale > 1.05)
            }
            .onEnded { _ in
                settledScale = scale
                pinchBase = nil
                if scale < 1.05 { reset() }
            }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($gestureOffset) { value, state, _ in
                // Find 608: while a pinch owns the transform the drag
                // adds nothing. Two recognisers writing one offset is
                // how a pinch used to slide as well as scale.
                if pinchBase != nil {
                    state = .zero
                } else if scale > 1.05 {
                    state = value.translation
                } else if value.translation.height > 0, value.translation.height > abs(value.translation.width) {
                    // Unzoomed: only a downward pull follows the finger (sideways stays the pager's).
                    state = CGSize(width: value.translation.width * 0.35, height: value.translation.height)
                }
            }
            .onEnded { value in
                guard pinchBase == nil else { return }
                let vertical = abs(value.translation.width) < abs(value.translation.height)
                let flung = value.predictedEndTranslation.height > 420
                if scale <= 1.05, vertical, value.translation.height > 0, value.translation.height > 120 || flung {
                    onDismiss()
                } else if scale > 1.05 {
                    // Zoomed pan keeps its momentum a little and settles inside the image's edges
                    // (no panning off into black).
                    let target = CGSize(
                        width: settledOffset.width + value.translation.width + (value.predictedEndTranslation.width - value.translation.width) * 0.25,
                        height: settledOffset.height + value.translation.height + (value.predictedEndTranslation.height - value.translation.height) * 0.25
                    )
                    let clamped = clampedOffset(target, scale: scale)
                    if reduceMotion { settledOffset = clamped } else {
                        withAnimation(.spring(duration: 0.32, bounce: 0.12)) { settledOffset = clamped }
                    }
                }
            }
    }

    /// Double tap zooms *into the tapped point* (Photos-style), or back out.
    private func toggleZoom(at location: CGPoint? = nil) {
        if scale > 1.2 {
            setZoom(1)
        } else {
            // Find 608: the tapped point stays under the finger, by
            // the same maths as a pinch rather than a second formula.
            let next = ModulaAnchoredZoom.zoom(
                base: .init(scale: scale, offset: settledOffset), to: 2.2,
                anchor: location, size: pageSize, maximum: Self.maximumScale)
            withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.1)) {
                scale = next.scale
                settledScale = next.scale
                settledOffset = next.offset
            }
            onZoomChanged(true)
        }
        HapticEngine.shared.play(.lightImpact)
    }

    private func clampedOffset(_ offset: CGSize, scale: CGFloat) -> CGSize {
        ModulaAnchoredZoom.clampedOffset(offset, scale: scale, size: pageSize)
    }

    /// One button or accessibility step, anchored at the centre.
    private func stepZoom(_ factor: CGFloat) {
        setZoom(scale * factor)
    }

    private func setZoom(_ value: CGFloat) {
        let next = value <= 1
            ? ModulaAnchoredZoom.Transform.identity
            : ModulaAnchoredZoom.zoom(
                base: .init(scale: scale, offset: settledOffset), to: value,
                size: pageSize, maximum: Self.maximumScale)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            scale = next.scale
            settledScale = next.scale
            settledOffset = next.offset
        }
        onZoomChanged(next.scale > 1.05)
    }

    private func reset() { setZoom(1) }
}

private extension Collection {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Pull down to close (full-screen covers without their own pager/scroll)

extension View {
    /// Finger-following pull-down that closes a full-screen cover (video / audio viewers).
    /// Only downward, vertical-dominant drags take part, so taps and player scrubbing keep working.
    func modulaPullDownToDismiss(_ onDismiss: @escaping () -> Void) -> some View {
        modifier(ModulaPullDownToDismiss(onDismiss: onDismiss))
    }
}

private struct ModulaPullDownToDismiss: ViewModifier {
    let onDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.26, bounce: 0)))
    private var pull: CGFloat = 0

    func body(content: Content) -> some View {
        let progress = min(pull / 360, 1)
        content
            .offset(y: reduceMotion ? 0 : pull)
            .scaleEffect(reduceMotion ? 1 : 1 - progress * 0.12, anchor: .top)
            .opacity(reduceMotion ? 1 - progress * 0.5 : 1)
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .updating($pull) { value, state, _ in
                        guard value.translation.height > 0,
                              value.translation.height > abs(value.translation.width) * 1.3 else { return }
                        state = value.translation.height
                    }
                    .onEnded { value in
                        let vertical = value.translation.height > abs(value.translation.width) * 1.3
                        guard vertical, value.translation.height > 120 || value.predictedEndTranslation.height > 420 else { return }
                        HapticEngine.shared.play(.selectionChanged)
                        onDismiss()
                    }
            )
            .accessibilityAction(.escape) { onDismiss() }
    }
}


/// Save / copy a remote image the viewer is showing. Uses the image bytes (Sendable `Data`).
@MainActor
enum ModulaImageActions {
    private static func data(for url: URL) async -> Data? {
        if url.isFileURL { return try? Data(contentsOf: url) }
        return try? await URLSession.shared.data(from: url).0
    }

    static func saveToPhotos(_ url: URL) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            HapticEngine.shared.play(.warning)
            ModulaToastCenter.shared.show("Allow Photos access in Settings to save", symbol: "photo.badge.exclamationmark")
            return
        }
        // Round 46 speed: check the bytes are an image via ImageIO's header read instead of a full decode.
        guard let bytes = await data(for: url),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            HapticEngine.shared.play(.failure)
            ModulaToastCenter.shared.show("Couldn't load the image", symbol: "exclamationmark.triangle")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: bytes, options: nil)
            }
            HapticEngine.shared.play(.saveComplete)
            ModulaToastCenter.shared.show("Saved to Photos", symbol: "checkmark.circle")
        } catch {
            HapticEngine.shared.play(.failure)
            ModulaToastCenter.shared.show("Couldn't save image", symbol: "exclamationmark.triangle")
        }
    }

    static func copy(_ url: URL) async {
        guard let bytes = await data(for: url), let image = UIImage(data: bytes) else {
            HapticEngine.shared.play(.failure)
            return
        }
        UIPasteboard.general.image = image
        HapticEngine.shared.play(.success)
        ModulaToastCenter.shared.show("Image copied", symbol: "doc.on.doc")
    }
}


// MARK: - Find 304A: Live Text, text selection only

/// Pure gate for 304A, factored so the contract is testable without VisionKit.
/// Analysis runs only on a supported device, on a still, on the selected page,
/// and only while that page is unzoomed. Finding text only offers a "Select
/// text" door: the VisionKit view accepts touches solely inside the explicit
/// text-selection mode the person entered, so on every photo — text or not,
/// letterboxed or full-bleed — the ordinary pinch, pan, paging, tap and
/// pull-to-dismiss never compete with a system interaction at all.
enum ModulaLiveTextGate {
    /// The viewer's own zoomed threshold (paging disables past it too).
    static let unzoomedLimit: CGFloat = 1.05

    static func isEligible(isSupported: Bool, isStill: Bool) -> Bool {
        isSupported && isStill
    }

    static func shouldAnalyse(isSelected: Bool, scale: CGFloat, settledScale: CGFloat) -> Bool {
        isSelected && scale <= unzoomedLimit && settledScale <= unzoomedLimit
    }

    /// Has-results gate: an analysis that found no text is never
    /// applied, so a no-text photo keeps the viewer's own touches
    /// exactly as if Live Text did not exist. Only the Boolean is
    /// read — never the transcript.
    static func shouldApplyAnalysis(hasTextResults: Bool) -> Bool {
        hasTextResults
    }

    /// The touch gate, and the whole safety argument: touches belong to
    /// VisionKit only when text was actually found, the page is still the
    /// selected unzoomed one, AND the person explicitly entered
    /// text-selection mode. A text photo being merely viewed accepts
    /// nothing, exactly like a no-text one.
    static func shouldAcceptTouches(isTextSelectionActive: Bool, hasTextResults: Bool, isPageEligible: Bool) -> Bool {
        isTextSelectionActive && hasTextResults && isPageEligible
    }

    /// Where an aspect-fit image actually sits inside its bounds.
    /// Nil for any empty size, so hit-testing then accepts nothing.
    static func contentsRect(imageSize: CGSize, in bounds: CGRect) -> CGRect? {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: bounds.minX + (bounds.width - size.width) / 2,
                      y: bounds.minY + (bounds.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// Hit-testing gate: the letterbox around the photo never belongs
    /// to Live Text, only the photo itself does.
    static func acceptsTouch(at point: CGPoint, imageSize: CGSize, in bounds: CGRect) -> Bool {
        contentsRect(imageSize: imageSize, in: bounds)?.contains(point) ?? false
    }
}

/// The image view Live Text sits on. It only ever receives touches in
/// explicit text-selection mode (interaction is disabled otherwise, which
/// also blocks any subview the system adds); even then the view itself
/// refuses the letterbox. Views the system interaction adds (its Live Text
/// button, selection handles) keep their own hits — in that mode paging and
/// the viewer's gestures are deliberately off and Close/Done sit in a layer
/// above this view, so no subview shape can trap the person.
private final class ModulaLiveTextUIImageView: UIImageView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if hit !== self { return hit }
        guard let image, ModulaLiveTextGate.acceptsTouch(at: point, imageSize: image.size, in: bounds) else {
            return nil
        }
        return self
    }
}

/// One analyzer for the app, per Apple's guidance. Analysis stays on device:
/// Modula never stores, logs, syncs or sends recognised text anywhere, and never
/// reads it back — copy and translate are the system's own actions on the
/// person's tap.
@MainActor
private enum ModulaLiveTextAnalyzer {
    static let shared = ImageAnalyzer()
}

/// The loaded still in a `UIImageView`, so VisionKit calculates the contents rect
/// itself, with an `ImageAnalysisInteraction` limited to text selection.
///
/// Gesture contract: the image view does not accept touches while a photo
/// is merely being viewed. An analysis that actually found text
/// (`hasResults(for: .text)` — the Boolean only, never the transcript) for
/// the exact image on screen only reports availability, which offers the
/// "Select text" door; touches turn on solely in the explicit mode behind
/// that door, where the viewer disables paging and its own pinch/drag/taps
/// and keeps Close and Done in a layer above this view. Zooming, paging
/// away, a re-decode or dismissal clears the analysis and the mode with it.
/// Phone QA still checks how selection itself feels, but no gesture outcome
/// can trap the viewer or regress ordinary viewing.
///
/// No QR or machine-readable codes, no data detectors (long-press detectors are
/// disabled too), no Quick Actions and no subject lifting: the configuration is
/// `.text` only and the interaction is `.textSelection` only, never `.automatic`.
/// The decoded image already on screen is analysed — no larger original is
/// fetched for OCR, so the viewer's decode cap bounds recognition quality on
/// dense screenshots.
private struct ModulaLiveTextImageView: UIViewRepresentable {
    let image: UIImage
    var isPageEligible: Bool
    var isTextSelectionActive: Bool
    /// Keeps the system's Live Text button clear of the page dots and caption panel.
    var supplementaryBottomInset: CGFloat
    var onAvailabilityChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let view = ModulaLiveTextUIImageView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        // Touches belong to the viewer outside explicit text-selection mode.
        view.isUserInteractionEnabled = false
        view.addInteraction(context.coordinator.interaction)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        context.coordinator.update(view, image: image, isPageEligible: isPageEligible,
                                   isTextSelectionActive: isTextSelectionActive,
                                   bottomInset: supplementaryBottomInset,
                                   onAvailabilityChanged: onAvailabilityChanged)
    }

    static func dismantleUIView(_ view: UIImageView, coordinator: Coordinator) {
        coordinator.clear(view)
    }

    @MainActor
    final class Coordinator {
        let interaction = ImageAnalysisInteraction()
        private var task: Task<Void, Never>?
        private var generation = 0
        private var isPageEligible = false
        private var isTextSelectionActive = false
        private var attempted = false
        private var bottomInset: CGFloat?
        private var onAvailabilityChanged: ((Bool) -> Void)?
        private var reportedAvailable: Bool?

        init() {
            interaction.preferredInteractionTypes = []
            interaction.allowLongPressForDataDetectorsInTextMode = false
        }

        func update(_ view: UIImageView, image: UIImage, isPageEligible: Bool,
                    isTextSelectionActive: Bool, bottomInset: CGFloat,
                    onAvailabilityChanged: @escaping (Bool) -> Void) {
            self.onAvailabilityChanged = onAvailabilityChanged
            if self.bottomInset != bottomInset {
                self.bottomInset = bottomInset
                interaction.supplementaryInterfaceContentInsets = UIEdgeInsets(top: 72, left: 16, bottom: bottomInset, right: 16)
            }
            if view.image !== image {
                // A re-decode (zoom tier, retry) or a different photo: the old
                // analysis and any selection on it go first, never carried over.
                clear(view)
                view.image = image
                attempted = false
            }
            if self.isPageEligible != isPageEligible {
                self.isPageEligible = isPageEligible
                if !isPageEligible {
                    clear(view)
                    attempted = false
                }
            }
            self.isTextSelectionActive = isTextSelectionActive
            refreshInteraction(view)
            // State transitions only: no per-frame work while a gesture runs.
            guard isPageEligible, !attempted else { return }
            attempted = true
            analyse(view, image: image)
        }

        func clear(_ view: UIImageView) {
            task?.cancel()
            task = nil
            generation += 1
            interaction.preferredInteractionTypes = []
            interaction.analysis = nil
            view.isUserInteractionEnabled = false
            report(false)
        }

        /// One place decides whether VisionKit may touch anything, from the
        /// pure gate. The analysis is only ever stored when it found text.
        private func refreshInteraction(_ view: UIImageView) {
            let accepts = ModulaLiveTextGate.shouldAcceptTouches(
                isTextSelectionActive: isTextSelectionActive,
                hasTextResults: interaction.analysis != nil,
                isPageEligible: isPageEligible)
            // On change only, so a re-render never resets a live selection.
            guard view.isUserInteractionEnabled != accepts else { return }
            interaction.preferredInteractionTypes = accepts ? .textSelection : []
            view.isUserInteractionEnabled = accepts
        }

        /// Availability is reported out of the view update that caused it,
        /// in order, and only on change.
        private func report(_ available: Bool) {
            guard reportedAvailable != available else { return }
            reportedAvailable = available
            let callback = onAvailabilityChanged
            DispatchQueue.main.async { callback?(available) }
        }

        private func analyse(_ view: UIImageView, image: UIImage) {
            generation += 1
            let token = generation
            task = Task { @MainActor [weak self, weak view] in
                // Only once paging has settled: a page swiped past, zoomed or
                // dismissed inside this window cancels the task before any
                // analysis begins.
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, let view, !Task.isCancelled,
                      self.generation == token, self.isPageEligible, view.image === image else { return }
                guard let analysis = try? await ModulaLiveTextAnalyzer.shared.analyze(
                    image, configuration: ImageAnalyzer.Configuration([.text])
                ) else { return }
                // Analysis takes an indeterminate time: apply it only if the exact
                // image is still on screen, still selected and still unzoomed.
                guard !Task.isCancelled, self.generation == token,
                      self.isPageEligible, view.image === image else { return }
                // Has-results gate: no text found means nothing is stored,
                // no door is offered and the view never accepts a touch.
                guard ModulaLiveTextGate.shouldApplyAnalysis(
                    hasTextResults: analysis.hasResults(for: .text)) else {
                    self.report(false)
                    return
                }
                // Stored, not switched on: touches wait for the person's
                // explicit "Select text".
                self.interaction.analysis = analysis
                self.refreshInteraction(view)
                self.report(true)
            }
        }
    }
}

// MARK: - Round 11: video pages in the gallery

/// Poster first, then plays in place when selected; pauses when you swipe away or close.
private struct ModulaMediaViewerVideoPage: View {
    let id: String
    let url: URL
    let poster: URL?
    let isSelected: Bool
    @State private var player: AVPlayer?
    /// Round 53: set when playback resumed from a saved position (shows "Start over" briefly).
    @State private var resumedAt: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .overlay(alignment: .top) {
                        if let resumedAt {
                            ModulaChip(title: "Resumed at \(ReelTime.format(resumedAt)) · Start Over", selected: false,
                                       symbol: "backward.end.fill", size: .small) {
                                player.seek(to: .zero)
                                HapticEngine.shared.play(.selection)
                                withAnimation(reduceMotion ? nil : .snappy) { self.resumedAt = nil }
                            }
                            .padding(.top, 60)
                            .transition(.opacity)
                            .accessibilityIdentifier("viewer.video.startOver")
                        }
                    }
            } else {
                if let poster {
                    ModulaRemoteImage(url: poster, cacheKey: "viewer-poster:\(id)", maximumPixelSize: 1_600) { phase in
                        if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
                    }
                }
                Button(action: start) {
                    // Glass as the background, the glyph above it at an
                    // explicit size — the full-screen player's centre
                    // glyph, drawn inside the glass, reached a phone as a
                    // tiny speck (2026-12-16). Playback here is still
                    // AVKit's own VideoPlayer, not that player.
                    Image(systemName: "play.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: 2)
                        .frame(width: 72, height: 72)
                        .contentShape(Circle())
                }
                .background {
                    Color.clear.modulaGlass(in: Circle(), interactive: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play video")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if isSelected { start() } }
        .onChange(of: isSelected) { _, selected in
            if selected { start() } else { release() }
        }
        .onDisappear(perform: release)
        .task(id: resumedAt) {
            guard resumedAt != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy) { resumedAt = nil }
        }
    }

    private func start() {
        if player == nil {
            let created = AVPlayer(url: url)
            if let saved = ModulaViewerPositions.position(for: url) {
                created.seek(to: CMTime(seconds: saved, preferredTimescale: 600))
                resumedAt = saved
            }
            player = created
        }
        player?.play()
    }

    /// Round 53: swiping to another page used to only pause, keeping every visited video's player
    /// (and its decode buffers) alive until the viewer closed. Now the position is remembered and the
    /// player released; coming back resumes where you were.
    private func release() {
        guard let player else { return }
        player.pause()
        let seconds = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds
        ModulaViewerPositions.save(seconds, duration: duration, for: url)
        self.player = nil
        resumedAt = nil
    }
}
