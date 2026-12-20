import CoreGraphics
import Foundation
import SwiftUI
import UIKit

/// Bubbles reaction/emoji picker presentation up to `PostSwipeActions` so share/save pans disable.
struct PostReactionPickerPresentedKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension EnvironmentValues {
    /// True only inside a post card the swipe's liquid-metal layer
    /// effect is rasterising right now. A UIKit-backed control in a
    /// filtered layer draws as Apple's yellow cannot-draw placeholder
    /// (the native Menu did, on Andrei's phone, 2026-12-15), so the
    /// post menu reads this and draws its own SwiftUI label for the
    /// length of the finger and its spring. False everywhere else,
    /// resting cards included: the effect is absent at rest, so the
    /// live Menu is the only thing a resting card ever shows.
    @Entry var modulaPostSwipeRasterising: Bool = false
}

/// The durable state of one swipe-enabled post card, owned above the
/// card by `PostSwipeActions` instead of inside it.
///
/// Why this exists (review 6354604566, #814). The liquid-metal layer
/// effect must be structurally absent at rest -- a mounted but
/// disabled one drew Apple's yellow placeholder over the native
/// Menu on Andrei's phone -- so the swipe modifier mounts it only
/// for the finger and its spring. SwiftUI gives no identity-
/// preserving way to do that: `visualEffect` returns one concrete
/// `VisualEffect` type, so an identity effect at rest and a
/// `layerEffect` while swiping cannot be two answers from one
/// closure, and the one toggle Apple does offer,
/// `layerEffect(isEnabled:)`, is exactly the resting shape the
/// phone disproved. Mounting the effect is therefore a conditional
/// around the card, the two arms are distinct structural
/// identities, and every `@State` inside the card is torn down and
/// rebuilt twice per swipe.
///
/// So nothing a reader chose lives inside the card any more. This
/// box sits in the modifier's own `@State`, whose identity never
/// flips, and reaches the card through the environment in both
/// arms: an expanded long post stays expanded at the same height
/// mid-finger, a shown translation stays shown, a revealed spoiler
/// stays revealed, a community-note rating (optimistic copy and
/// in-flight flag together) survives, and a photo retry is not
/// forgotten. It is `@Observable` and read directly by the views
/// that draw it, rather than handed down as a `Binding` into the
/// modifier's state: a change there would re-run the modifier and
/// then meet Home's equatable feed row, whose key rightly knows
/// nothing about a reader expanding a post. Whether an observable
/// read under that row invalidates exactly as expected is a device
/// check, not something this comment can prove.
///
/// What is deliberately not here, because it cannot be standing
/// when a horizontal finger wins or is gone within the spring:
/// pinch (springs back to 1 on release), heart and reaction bursts,
/// the reaction picker (the swipe never mounts under it), the media
/// viewer and emoji grid (presented covers), frame boxes (re-read
/// from geometry on return), the peel drag itself, and a
/// translation session still in flight -- its `TranslationSession`
/// configuration belongs to the view Apple hands the session to, so
/// a swipe mid-translation drops that one request and the button is
/// simply offered again. A finished or failed translation is
/// durable and is here. A failed photo likewise re-runs its load on
/// remount at its fixed frame; the retry count is what is kept.
///
/// A card with no swipe modifier above it (the opened post, the
/// standard card) finds no box and keeps the same state locally, so
/// nothing outside a swipe changes.
@MainActor @Observable
final class PostCardSwipeState {
    /// One translation, keyed by the exact text and target it was
    /// made for (`PostTranslationPolicy.stateKey`): a post edited
    /// in place, or a target changed in Settings, reads as no
    /// translation rather than keeping the old words.
    struct Translation: Equatable {
        var key: String
        var translated: String?
        var sourceName: String?
        var failure: PostTranslationPolicy.Failure?
        var showsOriginal = false
        var checking = false
        /// A request has been made for this key. The menu block
        /// auto-starts, and a remount must never be what asks Apple
        /// again -- mid-translation, after a failure, or at all.
        /// Only the button asks again.
        var requested = false
    }

    /// Keyed by post, every one: most rows are identified by the
    /// post, but a pinned or searched card can be handed a
    /// different post in the same structural place, and one post's
    /// expanded text or revealed spoiler must never arrive on
    /// another. The translation is keyed by its words, the note by
    /// its id and a retry by its attachment, for the same reason.
    var showsTranslationByPost: [String: Bool] = [:]
    var bodyExpandedByPost: [String: Bool] = [:]
    var spoilerRevealedByPost: [String: Bool] = [:]
    /// By exact text-and-target key, not one record for the box: a
    /// structural row handed another post must not overwrite the
    /// first post's finished translation.
    var translationsByKey: [String: Translation] = [:]
    /// Copies of shown notes by note id, optimistic ratings
    /// included, and the notes whose rating request is still out.
    /// Keyed for the same reason: one note's in-flight rating must
    /// neither disable another note on a reused row nor let its
    /// completion replace that note's copy.
    var communityNotesByID: [String: CommunityNote] = [:]
    var communityNoteRatingsInFlight: Set<String> = []
    /// Per attachment, never one count for the card: a slide-only
    /// card can hold several pictures, and retrying one must not
    /// reload the others.
    var photoRetryIDs: [String: Int] = [:]

    func translation(for key: String) -> Translation {
        translationsByKey[key] ?? Translation(key: key)
    }

    func photoRetryID(for attachmentID: String) -> Int {
        photoRetryIDs[attachmentID] ?? 0
    }

    func showsTranslation(for postID: String) -> Bool { showsTranslationByPost[postID] ?? false }
    func bodyExpanded(for postID: String) -> Bool { bodyExpandedByPost[postID] ?? false }
    func spoilerRevealed(for postID: String) -> Bool { spoilerRevealedByPost[postID] ?? false }
}

private struct PostCardSwipeStateKey: EnvironmentKey {
    static let defaultValue: PostCardSwipeState? = nil
}

extension EnvironmentValues {
    /// The hoisted state of the swipe-enabled card below, or nil
    /// where no swipe modifier stands above the card.
    var modulaPostCardSwipeState: PostCardSwipeState? {
        get { self[PostCardSwipeStateKey.self] }
        set { self[PostCardSwipeStateKey.self] = newValue }
    }
}

extension View {
    /// Marks this subtree as presenting a reaction/emoji picker (or its long-press menu).
    func postReactionPickerPresented(_ presented: Bool) -> some View {
        preference(key: PostReactionPickerPresentedKey.self, value: presented)
    }
}

extension Notification.Name {
    /// Posted by `PostSwipeActions` when its pan takes over a touch while the
    /// reaction picker is open. Picker state lives in the card
    /// (`ImmersivePostCard.showsReactions`); the swipe modifier cannot close it
    /// directly, so this is the deterministic close signal: without it, a swipe
    /// that cancels the card's scrub gesture leaves the picker open and the
    /// feed scroll-locked until a tap on the scrim or the 10s watchdog (H-S1).
    static let modulaPostSwipeTookOver = Notification.Name("ModulaPostSwipeTookOver")
}

/// Centralized gesture ownership thresholds for the post interaction system.
enum PostGestureThresholds {
    /// Long-press duration for post body / card chrome (preview + options sheet).
    static let longPressDuration: TimeInterval = 0.42

    /// Like-control long-press. Opens the reaction picker — never the post preview.
    static let reactionLongPressDuration: TimeInterval = 0.28

    /// Minimum drag distance before a gesture claims ownership.
    static let dragActivationDistance: CGFloat = 12

    /// Horizontal translation must exceed vertical by this ratio for carousel ownership.
    static let horizontalDominanceRatio: CGFloat = 1.35

    /// Vertical translation must exceed horizontal by this ratio for rail morph.
    static let verticalDominanceRatio: CGFloat = 1.35

    /// Distance to morph action rail into context actions.
    static let railMorphThreshold: CGFloat = 56

    /// Distance inside the comment bar zone before expanding the comments sheet.
    static let commentSheetThreshold: CGFloat = 48

    /// Hit target for compact glyphs (•••, rail icons).
    static let minimumHitTarget: CGFloat = 44

    /// Reaction scrub must move this far before changing candidate (spam protection).
    static let reactionCandidateSpacing: CGFloat = 44

    /// Horizontal translation that commits swipe-to-share / swipe-to-save.
    static let swipeCommitDistance: CGFloat = 92

    /// Leave the leading edge to system back-swipe.
    static let swipeLeadingExclusion: CGFloat = 32

    /// Leave the trailing edge to the Edge Picker scrub.
    static let swipeTrailingExclusion: CGFloat = 48

    /// How far past the commit distance the card itself may
    /// travel. The finger may go anywhere; the post may not be
    /// dragged most of the way off the screen, clipped at the
    /// edge with its cue floating in empty page (Andrei's
    /// 2026-12-17 video). Past the threshold the card resists
    /// and then stops, cue fully revealed and the post still
    /// readable beside it.
    static let swipeMaximumOvershoot: CGFloat = 28

    /// The rendered card offset for a finger translation: whole
    /// travel to the threshold, a third of the rest, capped.
    /// The commit decision still reads the raw translation, so
    /// capping the picture changes no gesture outcome.
    static func swipeRenderedOffset(translationX: CGFloat,
                                    threshold: CGFloat = swipeCommitDistance) -> CGFloat {
        let magnitude = abs(translationX)
        guard magnitude > threshold else { return translationX }
        let resisted = threshold + (magnitude - threshold) * 0.3
        let capped = min(resisted, threshold + swipeMaximumOvershoot)
        return translationX > 0 ? capped : -capped
    }
}

/// The Save / Share cue revealed behind a swiped post, as pure
/// numbers the view and the tests share.
///
/// Andrei's 2026-12-17 19:02 screenshots: with a post held
/// swiped, the cue's circle was cut flat at the top, in both
/// directions. The cue layer was a bare HStack whose height was
/// its own tallest child -- the cue itself -- and the strip mask
/// took its height from a GeometryReader inside that same stack,
/// so the strip began at the stack's top edge; the armed circle
/// renders past its layout frame (scale 1.12, a 10 pt shadow
/// above it) and everything above the stack's edge was sliced
/// off. The layer now takes the card's full frame and the strip
/// the card's full height (`PostSwipeActions`), and these are
/// the numbers that layout is built from: the cue, centred in
/// the whole card, fits with its shadow inside every real post
/// card, and the strip can never be shorter than the card.
enum PostSwipeCueMetrics {
    /// The cue circle's layout diameter (its armed scale, 1.12,
    /// is render-only and changes no layout).
    static let circleDiameter: CGFloat = 48
    /// Gap between the circle and its label.
    static let labelSpacing: CGFloat = 4
    /// The label's line height (`.caption2` at the default size).
    static let labelHeight: CGFloat = 14
    /// The cue's distance from the edge of its strip.
    static let horizontalPadding: CGFloat = 22
    /// The armed circle's shadow radius: the cue renders this
    /// far past its layout frame above and below.
    static let armedShadowRadius: CGFloat = 10

    /// Circle, spacing and label: the cue's whole layout height.
    static var contentHeight: CGFloat { circleDiameter + labelSpacing + labelHeight }

    /// The shortest card the cue fits whole: its height plus
    /// the shadow's reach at both ends.
    static var requiredCardHeight: CGFloat { contentHeight + 2 * armedShadowRadius }

    /// Whether a card of this height holds the whole cue,
    /// shadow included, when the cue is centred in it.
    static func fits(cardHeight: CGFloat) -> Bool { cardHeight >= requiredCardHeight }

    /// The strip of the card the cue may show through: exactly
    /// the width the card has vacated, the card's FULL height,
    /// at the edge the card is leaving. At rest the strip is
    /// the whole card -- the cue's opacity is 0 there, so it
    /// stays invisible, exactly as the at-rest cue behaved
    /// before. The full height is the fix: a strip only as tall
    /// as the cue stack is what cut the circle's top off.
    static func stripRect(cardSize: CGSize, renderedOffset: CGFloat) -> CGRect {
        guard renderedOffset != 0 else {
            return CGRect(origin: .zero, size: cardSize)
        }
        let width = min(abs(renderedOffset), cardSize.width)
        return CGRect(x: renderedOffset > 0 ? 0 : cardSize.width - width,
                      y: 0, width: width, height: cardSize.height)
    }
}

// MARK: - Gesture arbitration (2026-12-13 P0: posts would neither scroll nor swipe)
//
// Root cause, in one place. Every post card carried a SwiftUI
// simultaneous DragGesture (the link tap-tracker, minimumDistance 8),
// the feed carried another simultaneous DragGesture for the pull
// chooser, the identity panel carried a third for its dismiss drag,
// and the comment strips carried exclusive DragGestures. On iOS 26 a
// SwiftUI DragGesture in a ScrollView's subtree starves the scroll
// view's own pan even when it is declared simultaneous, so a finger
// that started on a post could not scroll the feed -- while taps,
// which need no pan, kept working, and scrolling from the gaps
// between cards still moved a little. The same arena starved the
// post swipe: its UIKit pan also required failure of any scroll
// view whose content was wider than its bounds, which misclassifies
// a vertical feed with edge-to-edge rails as a horizontal gallery,
// so swipe-to-save/share waited forever for the feed pan to fail.
// The earlier fixes never removed either mechanism: the reaction
// scrim/watchdog (#466), the tap-tracker minimumDistance (#469) and
// simultaneous recognition on the swipe pan (#468) all left the
// SwiftUI drags on every card and the failure requirement in place.
//
// The rule now: no SwiftUI DragGesture spanning a whole post or
// the scroll views that carry posts (bounded scrub bars keep theirs). Tracking drags are UIKit
// recognizers that recognize simultaneously with everything and
// cancel no touches, and the swipe decides its axis once, from
// translation, with scrolling winning every diagonal.

/// Pure arbitration maths, so the decisions are testable without a finger.
enum PostGestureArbitration {
    enum Axis: Equatable {
        case undecided
        case horizontal
        case vertical
    }

    /// One decision per finger, taken once the finger has clearly moved.
    /// Horizontal needs a clear lead; every diagonal is scrolling's, so
    /// a scroll can never turn into a swipe halfway through and a swipe
    /// can never be stolen back by later vertical drift.
    static func axis(translation: CGSize, current: Axis) -> Axis {
        guard current == .undecided else { return current }
        guard max(abs(translation.width), abs(translation.height))
            >= PostGestureThresholds.dragActivationDistance else { return .undecided }
        return abs(translation.width) > abs(translation.height) * 1.5 ? .horizontal : .vertical
    }

    /// Both screen edges belong to the shell (sidebar / back on the
    /// leading edge, identity on the trailing edge), never to a post.
    static func startIsExcluded(x: CGFloat, windowWidth: CGFloat) -> Bool {
        x < PostGestureThresholds.swipeLeadingExclusion
            || x > windowWidth - PostGestureThresholds.swipeTrailingExclusion
    }

    /// A horizontal gallery scrolls sideways and not vertically. Width
    /// alone misclassifies the vertical feed, whose edge-to-edge rails
    /// make its content wider than its bounds -- that misclassification
    /// is what made the old swipe pan wait for the feed to fail.
    static func isHorizontalScroll(contentSize: CGSize, boundsSize: CGSize) -> Bool {
        contentSize.width > boundsSize.width + 1 && contentSize.height <= boundsSize.height + 1
    }

    /// Distance commits; a shorter flick commits only in the direction
    /// the card actually travelled, never against it.
    static func commits(translationX: CGFloat, velocityX: CGFloat, threshold: CGFloat) -> Bool {
        if abs(translationX) > threshold { return true }
        return abs(translationX) > 50 && abs(velocityX) > 1000
            && (translationX < 0) == (velocityX < 0)
    }

    /// A closed panel nobody is summoning always unmounts, whatever
    /// progress a cancelled drag left behind: its full-screen shield
    /// must never outlive the panel.
    static func panelShouldHide(isOpen: Bool, isSummonTracking: Bool) -> Bool {
        !isOpen && !isSummonTracking
    }
}

/// Holds every scroll view around a post still for the one finger
/// whose axis decision was horizontal.
///
/// Setting `isScrollEnabled = false` alone did not do this on
/// Andrei's phone (2026-12-15, cc4e9219): the feed's pan had
/// already recognised alongside the swipe tracker, and SwiftUI
/// owns that flag through `.scrollDisabled(pickerPresented)`, so
/// a re-render while the card slides can write it straight back.
/// The lock therefore cancels and disables each ancestor's own
/// pan recognizer, remembers the offset it found, and reasserts
/// the hold every frame until the finger ends -- which
/// also stops a cancelled scroll decelerating or bouncing away
/// underneath the card. Ancestors, not just the nearest scroll
/// view, so a feed pager around the vertical list cannot move
/// either. Nothing here runs until horizontal has won, so a
/// vertical or diagonal finger scrolls exactly as before.
@MainActor
final class PostSwipeScrollLock: NSObject {
    private struct Held {
        weak var scroll: UIScrollView?
        /// Only a list this lock switched off is switched back
        /// on. One already disabled when the finger won belongs
        /// to somebody else (the reaction picker): its flag is
        /// never written here, so if that owner re-enables it
        /// mid-finger -- the swipe takeover closing the picker
        /// does exactly that -- unlock cannot write a stale
        /// false back and latch the feed. The cancelled pan and
        /// pinned offset hold it still either way.
        let wasScrollEnabled: Bool
        let offset: CGPoint
    }

    /// `CADisplayLink` retains its target, so the target must
    /// not be the lock itself: lock -> link -> lock kept a
    /// removed card's lock alive, pinning the feed forever if
    /// no cancelled finger ever arrived. The link retains this
    /// proxy; the proxy only weakly knows the lock, so the lock
    /// can deinitialise -- and unlock -- while still locked.
    @MainActor
    private final class DisplayLinkTarget: NSObject {
        private weak var lock: PostSwipeScrollLock?
        init(_ lock: PostSwipeScrollLock) { self.lock = lock }
        @objc func tick() { lock?.reassert() }
    }

    /// Which engagement of this lock is current. Every lock and
    /// every unlock advances it, and it is readable off the main
    /// actor, so a teardown that has to hop to the main actor can
    /// name the engagement it was asked to end -- and do nothing
    /// if a later swipe has since taken the lock.
    private nonisolated final class Engagement: @unchecked Sendable {
        private let mutex = NSLock()
        private var generation = 0
        var current: Int { mutex.withLock { generation } }
        func advance() { mutex.withLock { generation += 1 } }
    }

    private let engagement = Engagement()
    private var held: [Held] = []
    private var displayLink: CADisplayLink?
    var isLocked: Bool { !held.isEmpty }

    func lock(_ scrollViews: [UIScrollView]) {
        guard held.isEmpty, !scrollViews.isEmpty else { return }
        engagement.advance()
        held = scrollViews.map {
            Held(scroll: $0, wasScrollEnabled: $0.isScrollEnabled, offset: $0.contentOffset)
        }
        reassert()
        let link = CADisplayLink(target: DisplayLinkTarget(self),
                                 selector: #selector(DisplayLinkTarget.tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// One frame of the hold. Internal so tests can simulate
    /// SwiftUI re-enabling the feed mid-swipe without a finger.
    func reassert() {
        for entry in held {
            guard let scroll = entry.scroll else { continue }
            // Disabling a recognizer that is already tracking
            // cancels it; that cancellation is the point.
            if scroll.panGestureRecognizer.isEnabled { scroll.panGestureRecognizer.isEnabled = false }
            if entry.wasScrollEnabled, scroll.isScrollEnabled { scroll.isScrollEnabled = false }
            if scroll.contentOffset != entry.offset { scroll.contentOffset = entry.offset }
        }
    }

    func unlock() {
        engagement.advance()
        displayLink?.invalidate()
        displayLink = nil
        for entry in held {
            guard let scroll = entry.scroll else { continue }
            if entry.wasScrollEnabled { scroll.isScrollEnabled = true }
            // Nothing else in Modula disables a scroll pan, so
            // this is always ours to hand back -- including when
            // two card swipes overlapped and the second found it
            // already cancelled by the first. A swipe still
            // holding re-cancels it on its next frame.
            scroll.panGestureRecognizer.isEnabled = true
        }
        held = []
    }

    private func unlock(ifGeneration generation: Int) {
        guard engagement.current == generation else { return }
        unlock()
    }

    /// Unlock from an owner's deinitializer, which is
    /// nonisolated even for a main-actor class and can run
    /// wherever the last reference happened to be released.
    /// The deterministic UI teardown is the anchor's
    /// `dismantleUIView` on the main actor, but that alone is
    /// not the guarantee: on the main thread this unlocks at
    /// once, and off it -- where UIKit must not be touched --
    /// it hops to the main actor instead of giving up, carrying
    /// the generation it was asked to end so the hop can never
    /// unlock a later swipe that took the lock in between.
    /// The task retains the lock, so it cannot die locked while
    /// its teardown is still on its way.
    nonisolated func unlockFromTeardown() {
        let generation = engagement.current
        if Thread.isMainThread {
            MainActor.assumeIsolated { unlock(ifGeneration: generation) }
        } else {
            Task { await self.unlock(ifGeneration: generation) }
        }
    }

    deinit {
        // Last fallback only: the owners above have already
        // unlocked, or scheduled a teardown that retains this
        // lock until it runs, so nothing is held by the time
        // this can run off the main thread. A deinitializer
        // must not resurrect itself into a task, so off the
        // main thread there is nothing safe left to do here.
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated { unlock() }
    }
}

/// Finds the scroll views a post swipe has to hold still, and tells
/// a gallery inside the card from a pager around it.
///
/// This is the half #805 got wrong. The swipe recognizer is a
/// `UIGestureRecognizerRepresentable`, and Apple is explicit that
/// the recognizer "may not be attached to a UIView in the
/// hierarchy, or it may return a view with different geometry" --
/// so walking `recognizer.view?.superview` never reached the
/// SwiftUI feed, `PostSwipeScrollLock` was handed an empty list,
/// and on Andrei's phone (2026-12-15, b2f86f37) the card slid
/// while the feed scrolled under the same finger, exactly as
/// before the lock existed. The swipe itself worked throughout,
/// because that view still has a window to measure the finger in.
///
/// Discovery therefore never starts from the recognizer. It
/// starts from a real, zero-size UIKit anchor placed inside the
/// card (the `ScrollTopHook` pattern), which is a true descendant
/// of whatever scrolls the card, and unions in the ancestors of
/// whatever the window hit-tests at the touch's start point, so
/// either route alone still finds the feed.
@MainActor
enum PostSwipeScrollDiscovery {
    /// Every scroll view at or above `view`, nearest first. The
    /// view itself counts: a hit test can land on the scroll view.
    static func scrollAncestors(of view: UIView?) -> [UIScrollView] {
        var scrolls: [UIScrollView] = []
        var node = view
        while let current = node {
            if let scroll = current as? UIScrollView { scrolls.append(scroll) }
            node = current.superview
        }
        return scrolls
    }

    /// The anchor's scroll views plus the hit view's, deduplicated,
    /// anchor's first. Ancestors, not just the nearest, so a pager
    /// around the vertical list is held too.
    static func scrollViews(anchor: UIView?, hit: UIView?) -> [UIScrollView] {
        var seen: Set<ObjectIdentifier> = []
        return (scrollAncestors(of: anchor) + scrollAncestors(of: hit)).filter {
            seen.insert(ObjectIdentifier($0)).inserted
        }
    }

    /// Whether this finger started inside a horizontal gallery
    /// (PDF pages, media carousels, in-card rails), which keeps
    /// its own horizontal fingers.
    ///
    /// The rule is structural, not a size guess. Modula's posts
    /// live in a vertical `ScrollView` (Home, Profile) inside a
    /// non-paging `TabView`, and every gallery is a horizontal
    /// scroll *inside* the card -- so a gallery is never an
    /// ancestor of the card's anchor, while anything paging
    /// around the feed always is. A horizontal scroll that is not
    /// an anchor ancestor is therefore the card's, and one that
    /// is belongs to the shell and gets held, not deferred to.
    /// Only when there is no anchor in a window does size decide,
    /// and then a full-window horizontal scroll is a pager and
    /// anything smaller is a gallery.
    ///
    /// Two routes, because a hit test alone is not the whole
    /// story: page dots or a tap layer drawn over a carousel are
    /// what the window hit-tests, and the gallery is then no
    /// ancestor of the hit view. So the enclosing list is also
    /// scanned geometrically for a gallery containing the start
    /// point -- the scan the old code ran under the recognizer's
    /// view, now run under a view that is really there. It runs
    /// once per finger, over the visible list only.
    static func startsInHorizontalGallery(_ location: CGPoint, anchor: UIView?,
                                          hit: UIView?, fallbackRoot: UIView?) -> Bool {
        let enclosing = Set(scrollAncestors(of: anchor).map(ObjectIdentifier.init))
        let anchored = anchor?.window != nil
        func isGallery(_ scroll: UIScrollView) -> Bool {
            guard PostGestureArbitration.isHorizontalScroll(contentSize: scroll.contentSize,
                                                            boundsSize: scroll.bounds.size)
            else { return false }
            if anchored { return !enclosing.contains(ObjectIdentifier(scroll)) }
            guard let window = scroll.window else { return true }
            return scroll.bounds.height < window.bounds.height - 1
                || scroll.bounds.width < window.bounds.width - 1
        }
        if scrollAncestors(of: hit).contains(where: isGallery) { return true }
        guard let root = scrollAncestors(of: anchor).first ?? fallbackRoot else { return false }
        return containsGallery(location, under: root, isGallery: isGallery)
    }

    private static func containsGallery(_ location: CGPoint, under view: UIView,
                                        isGallery: (UIScrollView) -> Bool) -> Bool {
        for subview in view.subviews where !subview.isHidden && subview.alpha > 0.01 {
            if let scroll = subview as? UIScrollView, isGallery(scroll),
               scroll.bounds.contains(scroll.convert(location, from: nil)) {
                return true
            }
            if containsGallery(location, under: subview, isGallery: isGallery) { return true }
        }
        return false
    }
}

/// A tracking drag that can never starve a scroll view: a zero-duration
/// UIKit long-press with unlimited movement, recognizing simultaneously
/// with every other recognizer and cancelling no touches. This replaces
/// SwiftUI DragGesture for the link tap-tracker, the pull chooser's
/// direction, the comment strips and the full-body panels' dismiss
/// drag -- same gestures, same thresholds, none of them able to block
/// the feed's pan on iOS 26. Cancellation is delivered as an end, so
/// no state can latch on a finger the system took away.
struct ModulaSimultaneousDrag: UIGestureRecognizerRepresentable {
    struct DragValue {
        var startLocation: CGPoint
        var location: CGPoint
        var translation: CGSize
        var velocity: CGSize
    }

    var minimumDistance: CGFloat = 0
    var onChanged: (DragValue) -> Void = { _ in }
    var onEnded: ((DragValue) -> Void)? = nil

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        let location = recognizer.location(in: recognizer.view?.window)
        switch recognizer.state {
        case .began:
            coordinator.begin(at: location)
            if minimumDistance <= 0 {
                coordinator.delivered = true
                onChanged(coordinator.value(at: location))
            }
        case .changed:
            coordinator.track(location)
            let value = coordinator.value(at: location)
            if coordinator.delivered || hypot(value.translation.width, value.translation.height) >= minimumDistance {
                coordinator.delivered = true
                onChanged(value)
            }
        case .ended, .cancelled, .failed:
            coordinator.track(location)
            let value = coordinator.value(at: location)
            let wasDelivered = coordinator.delivered
            coordinator.reset()
            if wasDelivered { onEnded?(value) }
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var start: CGPoint?
        private var lastLocation: CGPoint?
        private var lastTime: TimeInterval = 0
        private var velocity: CGSize = .zero
        var delivered = false

        func begin(at location: CGPoint) {
            start = location
            lastLocation = location
            lastTime = Date().timeIntervalSinceReferenceDate
            velocity = .zero
            delivered = false
        }

        func track(_ location: CGPoint) {
            let now = Date().timeIntervalSinceReferenceDate
            if let lastLocation, now - lastTime > 0.001 {
                velocity = CGSize(width: (location.x - lastLocation.x) / (now - lastTime),
                                  height: (location.y - lastLocation.y) / (now - lastTime))
            }
            lastLocation = location
            lastTime = now
        }

        func value(at location: CGPoint) -> DragValue {
            let start = start ?? location
            return DragValue(startLocation: start, location: location,
                         translation: CGSize(width: location.x - start.x, height: location.y - start.y),
                         velocity: velocity)
        }

        func reset() {
            start = nil
            lastLocation = nil
            velocity = .zero
            delivered = false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
