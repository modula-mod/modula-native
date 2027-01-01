import CoreImage
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct StoryRing: View {
    let state: StoryRingState
    var size: CGFloat = 58
    var accent: Color
    /// `.own` shows a "+" only when there is nothing posted yet; an own ring with live
    /// stories is drawn as an active (gradient) ring instead.
    var showsAddBadge = true
    /// P8: Close Friends stories wear a green ring (IG parity).
    var closeFriends = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let emphasised = state == .unseen || (state == .own && !showsAddBadge)
        // Unseen: thick gradient ring (Von Restorff). Seen: hairline grey so it recedes.
        let line: CGFloat = emphasised ? 2.6 : 1.2
        let outer = size + 8
        ZStack {
            if closeFriends {
                Circle().strokeBorder(Color(hex: "#30D158"), lineWidth: line)
            } else if emphasised {
                Circle().strokeBorder(Self.gradient(accent), lineWidth: line)
            } else if state == .own {
                Circle().strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
            } else {
                Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: line)
            }
            if state == .own && showsAddBadge { plusBadge }
        }
        .frame(width: outer, height: outer)
        .accessibilityHidden(true)
    }

    /// Shared story gradient: accent → magenta → amber. Used by rings, cards and the hero.
    static func gradient(_ accent: Color) -> AngularGradient {
        AngularGradient(
            colors: [accent, Color(hex: "#FF2D87"), Color(hex: "#FFB020"), accent],
            center: .center,
            angle: .degrees(-90)
        )
    }

    private var plusBadge: some View {
        Image(systemName: "plus")
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(Color.modulaOnPrimary)
            .frame(width: 20, height: 20)
            .background(Color.modulaPrimaryFill, in: Circle())
            .overlay(Circle().stroke(ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas, lineWidth: 2.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .accessibilityHidden(true)
    }
}

struct StoryAvatar: View {
    let group: StoryGroup
    var size: CGFloat = 58
    var accent: Color

    var body: some View {
        ZStack {
            StoryRing(state: group.ring, size: size, accent: accent, showsAddBadge: group.isComposerPlaceholder, closeFriends: group.isCloseFriends)
            if group.author.avatarURL == nil, group.isOwn {
                // No photo of your own: your Moliboo's face, not a monogram. The Moliboo is
                // yours (resolved from your stored kind, Premium-gated to Pip), so this is a
                // real face, never a fabricated photo. Other people without a photo get the
                // Teal-tinted monogram from ModulaAvatar — the server's rail payload carries
                // no per-author Moliboo, so there is nothing real to render for them.
                MolibooEmptyArt(mood: .happy, size: (size - 2) * 0.4, animated: false)
                    .frame(width: size - 2, height: size - 2)
                    .clipShape(Circle())
                    .background(Circle().fill(accent.opacity(0.10)))
            } else {
                ModulaAvatar(initials: group.author.initials, url: group.author.avatarURL, size: size - 2)
            }
        }
        .frame(width: size + 8, height: size + 8)
        .overlay(alignment: .topTrailing) {
            // "New" dot: something posted in the last hour that you haven't seen.
            if group.ring == .unseen, let latest = group.items.map(\.createdAt).max(), Date().timeIntervalSince(latest) < 3600 {
                Circle()
                    .fill(Color(hex: "#34C759"))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 2))
                    .offset(x: -3, y: 3)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityLabel: String {
        let availability: String
        switch group.ring {
        case .unseen: availability = "Unseen story"
        case .seen: availability = "Seen story"
        case .own: availability = group.isComposerPlaceholder ? "Add to your story" : "Your story"
        }
        return "\(group.author.displayName), \(availability)" + (group.isCloseFriends ? ", Close Friends" : "")
    }
}

// MARK: - Stories liquid morph (Andrei, 2026-12-16 21:03)
//
// "When we swipe down from them... it opens like cards? Like to
// expand. In a way but to morph like liquid." The compact circles
// stay the default, because vertical space matters; a deliberate
// vertical drag that starts on the row itself grows the same items
// into tall cards, and the same drag upwards melts them back. One
// progress value drives every measure -- body size and corner, the
// ring becoming the card edge, the avatar travelling to the top
// leading corner, the name travelling inside -- so there is no
// swap at any point, only the one cell changing shape under the
// finger. The pattern (tall card, avatar ring, name at the foot,
// a create card) is the familiar one; the drawing, colours and
// motion are modula's own.
//
// Data truth, checked in the code before building this: the rail
// (`GET /v1/stories/rail`, `StoryPayloadDecoder.railEntry`) carries
// summaries only -- group, author, ring state and item count, with
// `items` empty until a group is hydrated by opening it (or kept
// from a publish, `StoryStore.merge`). So a card usually has no
// authorised preview media to show, and this must not invent one:
// a hydrated image or poster is shown sharp, a hydrated text story
// shows its real words, and everything else makes the one avatar
// itself the subject on a clean gradient -- never a blurred copy
// or a giant monogram behind it (Andrei's 2026-12-17 video), and
// never dressed up as the story. Server PR #624 (PR-only, not yet
// merged or deployed) adds an optional real preview to the rail
// summary; when a rail carries one the card shows that still, and
// when it does not nothing here changes. The dashed
// circles in Andrei's screenshot are not stories at all -- they are
// identities from the feed shown while the row is short -- so their
// cards stay dashed, say "No story yet", and keep their exact tap.
//
// Gesture honesty: nothing here is phone-proven. The mechanism is
// deliberately the conservative one the post swipe ended up with
// after the axis lock was disproven on Andrei's phone: a
// zero-duration UIKit long-press that recognises alongside
// everything and cancels no touches, one decision per finger, and
// only a clearly vertical drag in the one direction that can mean
// the morph is ever claimed. Horizontal, diagonal and
// wrong-direction fingers are rejected for their whole life, so the
// rail scrolls sideways, the feed scrolls and the shell edges keep
// their fingers exactly as before. Only once the morph has won are
// the enclosing scroll views held still (`PostSwipeScrollLock`,
// found from a real anchor inside the row), which is also what
// keeps a claimed pull from reaching the pull-to-refresh arm
// distance; the few points the feed drifted while the finger was
// undecided are kept, not jumped back. Refresh is still there from
// anywhere else on Home, and a pull that starts on the stories row
// now means the cards, which is the feature Andrei asked for.

/// Pure maths for the morph, so the decisions are testable without
/// a finger and the view only draws what these numbers say.
enum StoriesLiquidMorph {
    /// Vertical travel before the morph may claim a finger. Larger
    /// than the post swipe's 12, because this row sits inside two
    /// scroll views and a scroll must never turn into a morph.
    static let activationDistance: CGFloat = 18
    /// Sideways travel that hands the finger to scrolling at once,
    /// even before the vertical activation is reached.
    static let sidewaysRejectionDistance: CGFloat = 12
    /// Vertical must lead sideways by this much: every diagonal is
    /// scrolling's.
    static let verticalDominance: CGFloat = 2
    /// Finger travel, past activation, that carries the whole morph.
    static let travelDistance: CGFloat = 132
    /// A flick this fast, in points per second, settles the morph
    /// in the direction it was thrown.
    static let flickVelocity: CGFloat = 650
    /// How far an expanding drag must get to stay expanded, and the
    /// mirror for collapsing. Hysteresis, so a drag left in the
    /// middle returns to where it started rather than guessing.
    static let commitProgress: CGFloat = 0.42

    enum Decision: Equatable {
        case undecided
        case claimed
        case rejected
    }

    /// One decision per finger. Collapsed, only a downward drag can
    /// mean the cards, so dragging up from the row scrolls the feed
    /// as it always has; expanded, only an upward drag can mean the
    /// circles, so pulling down from the cards is the feed's (and
    /// refresh's) again.
    static func decision(translation: CGSize, wasExpanded: Bool, current: Decision) -> Decision {
        guard current == .undecided else { return current }
        let vertical = abs(translation.height)
        let sideways = abs(translation.width)
        guard vertical >= activationDistance || sideways >= sidewaysRejectionDistance else {
            return .undecided
        }
        let towardsMorph = wasExpanded ? translation.height < 0 : translation.height > 0
        guard vertical >= activationDistance,
              vertical >= sideways * verticalDominance,
              towardsMorph else { return .rejected }
        return .claimed
    }

    /// Progress under the finger: 0 is circles, 1 is cards. The
    /// activation distance is not charged twice -- the morph starts
    /// where the finger was claimed and follows from there -- and
    /// reversing past the start simply rests at the end it came from.
    static func progress(translationY: CGFloat, wasExpanded: Bool) -> CGFloat {
        let towardsMorph = wasExpanded ? -translationY : translationY
        let travelled = min(max(towardsMorph - activationDistance, 0), travelDistance)
        let fraction = travelled / travelDistance
        return wasExpanded ? 1 - fraction : fraction
    }

    /// Where a released drag settles. A clear flick wins in its own
    /// direction; otherwise the drag must have committed, or it
    /// returns. A cancelled finger never changes anything.
    static func settlesExpanded(progress: CGFloat, velocityY: CGFloat,
                                wasExpanded: Bool, cancelled: Bool = false) -> Bool {
        if cancelled { return wasExpanded }
        if velocityY >= flickVelocity { return true }
        if velocityY <= -flickVelocity { return false }
        return wasExpanded ? progress > 1 - commitProgress : progress >= commitProgress
    }

    /// A fade that lives inside the morph: 0 until `start`, 1 from
    /// `end`, smooth between, so layers arrive as the shape earns
    /// them instead of popping at either end.
    static func fade(_ progress: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        guard end > start else { return progress >= end ? 1 : 0 }
        let t = min(max((progress - start) / (end - start), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func lerp(_ from: CGFloat, _ to: CGFloat, _ progress: CGFloat) -> CGFloat {
        from + (to - from) * min(max(progress, 0), 1)
    }

    /// The one cell's measures at a progress. `labelHeight` is the
    /// scaled name line, so accessibility text sizes get a taller
    /// row at both ends instead of a clipped name.
    struct Geometry: Equatable {
        var cellWidth: CGFloat
        var cellHeight: CGFloat
        var bodyWidth: CGFloat
        var bodyHeight: CGFloat
        var bodyCenter: CGPoint
        var cornerRadius: CGFloat
        var avatarSize: CGFloat
        var avatarCenter: CGPoint
        var nameCenterY: CGFloat
        var subtitleCenterY: CGFloat
        var plusSize: CGFloat
        var plusCenter: CGPoint
    }

    /// Where the one avatar ends up. A card with a real preview
    /// (or your own, whose centre belongs to the plus) wears it
    /// small in the corner; a card with no preview to show makes
    /// the avatar itself the subject, large and centred -- one
    /// identity mark, never a small face plus a blurred or giant
    /// copy of it behind (Andrei's 2026-12-17 video).
    enum AvatarPlacement: Equatable {
        case corner
        case hero
    }

    static let circleDiameter: CGFloat = 66
    /// 120, not the 108 the cards were first drawn at: the foot's
    /// subtitle pill has to hold the longest real subtitle --
    /// "Add to your story", 94.5 pt wide in the pill's caption2
    /// semibold -- at full size, with the pill's own padding and
    /// a margin inside the card on either side. At 108 the pill
    /// capped at 96 wide and left 80 pt for those 94.5 pt of
    /// words, so the label truncated to "Add to your st\u{2026}"
    /// (Andrei, 2026-12-18 video). The pill metrics below are
    /// the whole contract, and a test measures every subtitle
    /// the morph can produce against them.
    static let cardWidth: CGFloat = 120
    static let cardHeight: CGFloat = 176
    /// The subtitle pill's horizontal padding, each side.
    static let subtitlePillPadding: CGFloat = 7
    /// The pill never sits closer than this to the card's edges.
    static let subtitlePillSideMargin: CGFloat = 5
    /// The widest the subtitle pill may be on a settled card.
    static var subtitlePillMaxWidth: CGFloat { cardWidth - subtitlePillSideMargin * 2 }
    /// The room the subtitle's words themselves get inside the
    /// pill, before any scale factor is asked to help.
    static var subtitleTextRoom: CGFloat { subtitlePillMaxWidth - subtitlePillPadding * 2 }

    /// The windows the morph's words and outlines arrive in.
    /// A layer may cross the body's edge, or hand over to its
    /// card state, only inside its own window, and the windows
    /// are short: outside them every layer sits settled in
    /// exactly one state, so no frame carries two states at
    /// once. The name tucks from under the circle into the
    /// card's foot; the subtitle tucks later and is only ever
    /// visible once it is wholly inside; the avatar's card
    /// ring arrives with the foot instead of fading over the
    /// body's own edge for half the travel; the resting
    /// dashed outline hands over to the card's hairline in
    /// sequence, never both at once.
    static func nameTuck(_ progress: CGFloat) -> CGFloat {
        fade(progress, from: 0.24, to: 0.46)
    }

    static func subtitleTuck(_ progress: CGFloat) -> CGFloat {
        fade(progress, from: 0.55, to: 0.80)
    }

    /// The subtitle pill's opacity. The window opens only
    /// once the tuck has carried the pill wholly inside the
    /// body, so a visible pill never straddles the edge.
    static func subtitleOpacity(_ progress: CGFloat) -> CGFloat {
        fade(progress, from: 0.74, to: 0.92)
    }

    static func avatarRingOpacity(_ progress: CGFloat) -> CGFloat {
        fade(progress, from: 0.45, to: 0.62)
    }

    static func edgeDashOpacity(_ progress: CGFloat) -> CGFloat {
        1 - fade(progress, from: 0.02, to: 0.14)
    }

    static func edgeHairlineOpacity(_ progress: CGFloat) -> CGFloat {
        fade(progress, from: 0.14, to: 0.26)
    }

    static func geometry(progress: CGFloat, labelHeight: CGFloat,
                         avatar: AvatarPlacement = .corner) -> Geometry {
        let p = min(max(progress, 0), 1)
        let label = max(labelHeight, 12)
        let collapsedWidth: CGFloat = 68
        let collapsedHeight = circleDiameter + 5 + label
        // Only text larger than the standard line makes the card
        // taller, so the ordinary card is the same on every phone.
        let expandedHeight = cardHeight + max(0, label - 16)
        let cellWidth = lerp(collapsedWidth, cardWidth, p)
        let cellHeight = lerp(collapsedHeight, expandedHeight, p)
        let bodyWidth = lerp(circleDiameter, cardWidth, p)
        let bodyHeight = lerp(circleDiameter, expandedHeight, p)
        return Geometry(
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            bodyWidth: bodyWidth,
            bodyHeight: bodyHeight,
            // The body is centred in the cell at both ends and grows
            // downwards from the circle, never jumping to a new slot.
            bodyCenter: CGPoint(x: cellWidth / 2, y: bodyHeight / 2),
            // Half the circle at rest, a card corner at the end, and
            // never more than half the width on the way.
            cornerRadius: min(lerp(circleDiameter / 2, 20, p), bodyWidth / 2),
            avatarSize: avatar == .hero ? lerp(56, 74, p) : lerp(56, 38, p),
            avatarCenter: avatar == .hero
                ? CGPoint(x: lerp(collapsedWidth / 2, cardWidth / 2, p),
                          y: lerp(circleDiameter / 2, expandedHeight * 0.42, p))
                : CGPoint(x: lerp(collapsedWidth / 2, 31, p),
                          y: lerp(circleDiameter / 2, 31, p)),
            // The words are anchored to the body's bottom
            // edge, not lerped through the cell on independent
            // tracks. On independent tracks the name crossed
            // the growing edge for the first third of every
            // expand (and the last third of every minimise):
            // half its glyphs on the card, half on the canvas,
            // which is the dark-mode flash that survived the
            // opaque ground (Andrei, 2026-12-18, second
            // video). Anchored to the edge, each word rides at
            // a fixed distance from it while the body is
            // short, tucks across inside its short window, and
            // rides the foot for the rest of the travel -- at
            // every other progress it is wholly below the body
            // or wholly inside it. Both settled measures are
            // exactly what the lerps produced.
            nameCenterY: bodyHeight + lerp(5 + label / 2, -44, nameTuck(p)),
            subtitleCenterY: bodyHeight + lerp(5 + label, -19, subtitleTuck(p)),
            plusSize: lerp(20, 38, p),
            // Andrei, 2026-12-17: "The plus must go in the middle
            // when expanding." One badge, interpolated with the
            // same progress as everything else, from the circle's
            // bottom trailing corner to the exact centre of the
            // expanded card body -- and back on the way down.
            plusCenter: CGPoint(x: lerp(57, cardWidth / 2, p),
                                y: lerp(57, expandedHeight / 2, p))
        )
    }

    /// What a card is made of, decided by what is real. A photo
    /// only when the rail or a hydrated item gave one; an
    /// identity card in modula teal when a story is live (or
    /// yours to make) but no still was authorised; a quiet
    /// surface card when there is no story at all, so a person
    /// with nothing up never wears a story's colours. The dull
    /// slabs in the 2026-12-17 video were all three drawn as one
    /// dark gradient -- teal mixed into blacked magenta, which
    /// meets in mauve, and slate for no story.
    enum CardTreatment: Equatable {
        case photo
        case identity
        case quiet

        /// Words on a photo or on teal are white; words on the
        /// quiet surface are the theme's own ink.
        var wordsOnDark: Bool { self != .quiet }
    }

    static func treatment(kind: StoriesMorphKind, hasPreview: Bool) -> CardTreatment {
        if kind == .noStory { return .quiet }
        return hasPreview ? .photo : .identity
    }

    /// The only media a card may show as a preview: the server's
    /// rail preview when the rail carried one (#624 -- its chosen
    /// item wins, and a posterless video stays neutral rather than
    /// borrowing another item's still), otherwise a hydrated item's
    /// poster, or its own image. A video file is never handed to the
    /// image pipeline, a text story has no photo, and a summary from
    /// a server without previews has no preview at all.
    static func previewURL(for group: StoryGroup) -> URL? {
        if let railPreview = group.railPreview { return railPreview.cardImageURL }
        guard let item = group.representative, item.kind != .text else { return nil }
        if let poster = item.media?.posterURL { return poster }
        return item.kind == .image ? item.media?.url : nil
    }

    /// The real words of a hydrated text story, when there are any
    /// and no rail preview item owns the card.
    static func previewText(for group: StoryGroup) -> String? {
        guard group.railPreview == nil,
              let item = group.representative, item.kind == .text,
              let text = item.text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    /// The card's second line: only what the rail actually
    /// reported, and never the title again. Your own live story
    /// used to read "Your story" over "Your story" (2026-12-17
    /// video); now it says how long is really left when every
    /// hydrated item carries an expiry, its real count when the
    /// rail reported more than one, and otherwise the honest
    /// action the centred plus performs. A summary (no items)
    /// claims no time, because it was never told one.
    static func subtitle(for group: StoryGroup, now: Date = Date()) -> String {
        if group.isComposerPlaceholder { return "Create story" }
        let count = max(group.itemCount ?? 0, group.items.count)
        if group.isOwn {
            let expiries = group.items.compactMap(\.expiresAt)
            if !group.needsHydration, expiries.count == group.items.count,
               let latest = expiries.max(), latest > now {
                let seconds = latest.timeIntervalSince(now)
                if seconds >= 3600 { return "\(Int(seconds / 3600))h left" }
                return "\(max(1, Int(seconds / 60)))m left"
            }
            if count > 1 { return "\(count) stories" }
            return "Add to your story"
        }
        if count > 1 { return "\(count) stories" }
        return group.ring == .unseen ? "Unseen" : "Seen"
    }
}

/// Zero-size, non-interactive, and really inside the row, so scroll
/// discovery starts from a true descendant of the rail and the feed
/// around it (the `PostSwipeAnchor` pattern, for the same reason:
/// a gesture representable's view is promised no such thing). Its
/// dismantle is the deterministic teardown for a drag that never
/// gets a terminal finger.
private struct StoriesMorphAnchor: UIViewRepresentable {
    var box: PostSwipeAnchorBox

    func makeCoordinator() -> Coordinator { Coordinator(box: box) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        box.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { box.view = view }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.box.scrollLock.unlock()
        if coordinator.box.view === view { coordinator.box.view = nil }
    }

    @MainActor
    final class Coordinator {
        let box: PostSwipeAnchorBox
        init(box: PostSwipeAnchorBox) { self.box = box }
    }
}

/// The morph's finger. Not a pan and not a SwiftUI drag, for the
/// reasons `PostSwipePan` records: a pan in a scroll view's subtree
/// must either fight the scroll pan or wait for it to fail, and a
/// SwiftUI drag starves the scroll it is meant to observe. This
/// recognises alongside everything, cancels no touches, decides
/// once from translation, and holds the enclosing scroll views
/// still only for a finger it has actually claimed -- restoring
/// them on end, cancel, failure and teardown alike.
struct StoriesLiquidMorphGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool = true
    /// The settled state the next finger starts from, read when the
    /// finger begins and never changed under it.
    var expanded: Bool
    var anchorBox: PostSwipeAnchorBox
    var onChange: (CGFloat) -> Void
    var onEnd: (_ translationY: CGFloat, _ velocityY: CGFloat, _ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(scrollLock: anchorBox.scrollLock)
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if !isEnabled { context.coordinator.unlockScroll() }
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        let anchor = anchorBox.view
        let location = recognizer.location(in: anchor?.window ?? recognizer.view?.window)
        switch recognizer.state {
        case .began:
            coordinator.begin(at: location, anchor: anchor, recognizerView: recognizer.view,
                              wasExpanded: expanded)
        case .changed:
            if let translationY = coordinator.track(location, anchor: anchor) {
                onChange(translationY)
            }
        case .ended:
            if let result = coordinator.finish(at: location) {
                onEnd(result.translationY, result.velocityY, false)
            }
        case .cancelled, .failed:
            // A cancelled morph never commits, and the scroll views
            // it was holding are always handed back.
            if let result = coordinator.finish(at: location) {
                onEnd(result.translationY, 0, true)
            }
        default:
            break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var start: CGPoint?
        private var decision: StoriesLiquidMorph.Decision = .undecided
        private var wasExpanded = false
        private var lastLocation: CGPoint?
        private var lastTime: TimeInterval = 0
        private var velocityY: CGFloat = 0
        private let scrollLock: PostSwipeScrollLock
        private var capturedScrollViews: [UIScrollView] = []
        private var retriedDiscovery = false

        init(scrollLock: PostSwipeScrollLock) { self.scrollLock = scrollLock }

        deinit { scrollLock.unlockFromTeardown() }

        func begin(at location: CGPoint, anchor: UIView?, recognizerView: UIView?, wasExpanded: Bool) {
            unlockScroll()
            capturedScrollViews = []
            retriedDiscovery = false
            start = location
            decision = .undecided
            self.wasExpanded = wasExpanded
            velocityY = 0
            lastLocation = location
            lastTime = Date().timeIntervalSinceReferenceDate
            let window = anchor?.window ?? recognizerView?.window
            let hit = window?.hitTest(location, with: nil)
            capturedScrollViews = PostSwipeScrollDiscovery.scrollViews(anchor: anchor, hit: hit)
            // Both shell edges belong to the shell (sidebar and back
            // on the leading edge, identity on the trailing one),
            // never to the stories row.
            let width = window?.bounds.width ?? 0
            if width <= 0 || PostGestureArbitration.startIsExcluded(x: location.x, windowWidth: width) {
                decision = .rejected
            }
        }

        /// The finger's vertical translation while the morph owns it,
        /// nil while undecided or scrolling's.
        func track(_ location: CGPoint, anchor: UIView?) -> CGFloat? {
            guard let start else { return nil }
            let now = Date().timeIntervalSinceReferenceDate
            if let lastLocation, now - lastTime > 0.001 {
                velocityY = (location.y - lastLocation.y) / (now - lastTime)
            }
            lastLocation = location
            lastTime = now
            let translation = CGSize(width: location.x - start.x, height: location.y - start.y)
            decision = StoriesLiquidMorph.decision(translation: translation,
                                                   wasExpanded: wasExpanded, current: decision)
            guard decision == .claimed else { return nil }
            if !scrollLock.isLocked {
                if capturedScrollViews.isEmpty, !retriedDiscovery {
                    // Nothing at the touch's start -- the anchor may
                    // only have reached the hierarchy since. One more
                    // look, from the same start point, never a
                    // discovery per frame.
                    retriedDiscovery = true
                    capturedScrollViews = PostSwipeScrollDiscovery.scrollViews(
                        anchor: anchor, hit: anchor?.window?.hitTest(start, with: nil))
                }
                scrollLock.lock(capturedScrollViews)
            } else {
                scrollLock.reassert()
            }
            return translation.height
        }

        func finish(at location: CGPoint) -> (translationY: CGFloat, velocityY: CGFloat)? {
            defer {
                unlockScroll()
                capturedScrollViews = []
                retriedDiscovery = false
                start = nil
                decision = .undecided
                velocityY = 0
            }
            guard decision == .claimed, let start else { return nil }
            return (location.y - start.y, velocityY)
        }

        func unlockScroll() { scrollLock.unlock() }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// What a morphing cell is, which is also what it may claim: a story
/// only when the rail says one is live, the create tile only for
/// your own empty story, and a dashed identity that has no story.
enum StoriesMorphKind {
    case create
    case story
    case noStory
}

/// One item of the row, drawn at any progress between its circle and
/// its card. Every layer is present throughout and only its measure
/// and opacity change, so the images are fetched once through the
/// shared pipeline -- never again because the shape moved.
struct StoriesLiquidCell: View {
    let kind: StoriesMorphKind
    let title: String
    let subtitle: String
    let initials: String
    let avatarURL: URL?
    /// Nil only for an identity with no story, who is not a group.
    let group: StoryGroup?
    let accent: Color
    let progress: CGFloat
    let labelHeight: CGFloat
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .caption2) private var nameSize: CGFloat = 11

    /// Portrait-first visual interpolation for intermediate drag frames:
    /// settles to the exact same circle (p=0) and tall portrait card (p=1)
    /// as StoriesLiquidMorph.geometry, while growing height ahead of width
    /// during the pull so cells stretch gracefully into portrait cards and
    /// never squash into awkward squares mid-drag.
    private var geometry: StoriesLiquidMorph.Geometry {
        let hero = kind != .create && group?.isOwn != true
            && previewURL == nil && previewText == nil
        let p = min(max(progress, 0), 1)
        var g = StoriesLiquidMorph.geometry(progress: p, labelHeight: labelHeight,
                                            avatar: hero ? .hero : .corner)
        guard p > 0 && p < 1 else { return g }
        let label = max(labelHeight, 12)
        let collapsedHeight = StoriesLiquidMorph.circleDiameter + 5 + label
        let expandedHeight = StoriesLiquidMorph.cardHeight + max(0, label - 16)
        let heightT = 1 - pow(1 - p, 1.55)
        let widthT = pow(p, 0.85)
        let bodyW = StoriesLiquidMorph.lerp(StoriesLiquidMorph.circleDiameter, StoriesLiquidMorph.cardWidth, widthT)
        let bodyH = StoriesLiquidMorph.lerp(StoriesLiquidMorph.circleDiameter, expandedHeight, heightT)
        let cellW = StoriesLiquidMorph.lerp(68, StoriesLiquidMorph.cardWidth, widthT)
        let cellH = StoriesLiquidMorph.lerp(collapsedHeight, expandedHeight, heightT)
        g.cellWidth = cellW
        g.cellHeight = cellH
        g.bodyWidth = bodyW
        g.bodyHeight = bodyH
        g.bodyCenter = CGPoint(x: cellW / 2, y: bodyH / 2)
        g.cornerRadius = min(StoriesLiquidMorph.lerp(StoriesLiquidMorph.circleDiameter / 2, 20, heightT), bodyW / 2)
        g.nameCenterY = bodyH + StoriesLiquidMorph.lerp(5 + label / 2, -44, StoriesLiquidMorph.nameTuck(p))
        g.subtitleCenterY = bodyH + StoriesLiquidMorph.lerp(5 + label, -19, StoriesLiquidMorph.subtitleTuck(p))
        g.plusSize = StoriesLiquidMorph.lerp(20, 38, StoriesLiquidMorph.fade(p, from: 0.25, to: 0.92))
        g.plusCenter = CGPoint(
            x: StoriesLiquidMorph.lerp(57, bodyW / 2, widthT),
            y: StoriesLiquidMorph.lerp(57, bodyH / 2, heightT)
        )
        return g
    }
    private var opaque: Bool {
        reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: geometry.cornerRadius, style: .continuous)
    }
    private var treatment: StoriesLiquidMorph.CardTreatment {
        StoriesLiquidMorph.treatment(kind: kind, hasPreview: previewURL != nil)
    }
    private var palette: ModulaPalette {
        ModulaPalette.resolve(app.appearance, scheme: colorScheme)
    }
    private var previewURL: URL? { group.flatMap(StoriesLiquidMorph.previewURL) }
    private var previewText: String? { group.flatMap(StoriesLiquidMorph.previewText) }

    var body: some View {
        let g = geometry
        ZStack(alignment: .topLeading) {
            cardBody(g)
                .frame(width: g.bodyWidth, height: g.bodyHeight)
                .position(g.bodyCenter)
            avatar(g)
                .position(g.avatarCenter)
            if kind == .create {
                plusBadge(size: g.plusSize)
                    .position(g.plusCenter)
            }
            name(g)
            subtitleText(g)
        }
        .frame(width: g.cellWidth, height: g.cellHeight)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }

    // MARK: The morphing body

    private func cardBody(_ g: StoriesLiquidMorph.Geometry) -> some View {
        // The ground is opaque from the first movement; only the
        // decoration fades in, over the solid ground. Until
        // 2026-12-18 the ground shared the decoration's slower
        // fade (0.02 to 0.22), so for the first fifth of every
        // expand -- and the last fifth of every minimise -- the
        // card was a translucent sheet over a feed the morph
        // itself was re-placing: the resting state and the card
        // state composited at once, white words doubled over
        // white words, names over names. On the dark canvas
        // that composite is unmissable; on the light canvas the
        // bright page washed it out, which is why the flash was
        // dark-mode only (Andrei, 2026-12-18 video). A ground
        // opaque by 5% of the morph leaves exactly one state on
        // screen at every frame: nothing behind the card can
        // show through it, at either end of the travel.
        let groundReveal = StoriesLiquidMorph.fade(progress, from: 0, to: 0.05)
        let reveal = StoriesLiquidMorph.fade(progress, from: 0.02, to: 0.22)
        return ZStack {
            // The card's own ground, under everything: opaque at
            // every setting, so Reduce Transparency never has to
            // rescue a name from the feed behind it.
            shape.fill(ground)
                .opacity(Double(groundReveal))
            // One soft light from the top leading corner, so a
            // previewless card reads as a made surface rather
            // than a flat slab. Decoration only, no fake media.
            RadialGradient(colors: [.white.opacity(0.18), .clear],
                           center: .topLeading, startRadius: 2, endRadius: 150)
                .opacity(Double(reveal))
            backdrop
                .frame(width: g.bodyWidth, height: g.bodyHeight)
                .opacity(Double(reveal))
            if let previewText {
                Text(previewText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(Double(StoriesLiquidMorph.fade(progress, from: 0.35, to: 0.8)))
            }
            // A scrim only where a real photo needs one; over a
            // plain gradient it just muddied the foot.
            if previewURL != nil {
                foot.opacity(Double(reveal))
            }
        }
        .frame(width: g.bodyWidth, height: g.bodyHeight)
        .clipShape(shape)
        .overlay { edge }
        .shadow(color: .black.opacity(0.12 * Double(reveal)),
                radius: 8 * reveal, y: 4 * reveal)
    }

    /// modula teal, deepening -- never teal mixed towards
    /// blacked magenta, which is the mauve slab Andrei saw. The
    /// story gradient stays where it belongs, in the ring at the
    /// card's edge. No story is the theme's elevated surface, in
    /// every canvas, so it reads as a person and not a poster.
    private var ground: LinearGradient {
        let colours: [Color] = switch treatment {
        case .photo, .identity:
            kind == .create
                ? [accent.mix(with: .white, by: 0.10),
                   accent.mix(with: .black, by: 0.24),
                   accent.mix(with: .black, by: 0.46)]
                : [accent.mix(with: .black, by: 0.08),
                   accent.mix(with: .black, by: 0.30),
                   accent.mix(with: .black, by: 0.52)]
        case .quiet:
            [palette.elevated, palette.surface]
        }
        return LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// A real preview sharp, or nothing. The blurred avatar and
    /// the giant monogram are gone (2026-12-17 video): both drew
    /// the identity a second time behind its own avatar, and the
    /// blur turned the whole card muddy. Without a preview the
    /// avatar itself is the subject (see `AvatarPlacement`).
    /// Bounded pixels through the shared cache, under the same
    /// key the cover card already uses.
    @ViewBuilder
    private var backdrop: some View {
        if let previewURL, let group {
            ModulaRemoteImage(url: previewURL,
                              cacheKey: "story-cover:\(group.railPreview?.itemID ?? group.representative?.id ?? group.id)",
                              maximumPixelSize: 432) { phase in
                switch phase {
                case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                default: Color.clear
                }
            }
        }
    }

    /// The foot the name stands on: a material wash where materials
    /// are welcome, a plain dark scrim where they are not.
    private var foot: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack {
                if opaque {
                    Color.black.opacity(0.55)
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(Color.black.opacity(0.28))
                }
            }
            .frame(height: 72)
            .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
        }
    }

    /// The ring, becoming the card's edge. Unseen keeps its
    /// gradient, seen recedes, and no story is dashed at rest and
    /// a quiet hairline as a card, so a card can never promise a
    /// story a circle did not.
    @ViewBuilder
    private var edge: some View {
        let p = min(max(progress, 0), 1)
        if kind == .noStory || kind == .create {
            // Dashed is the resting circle's honesty (no story
            // here); a dashed card just looked unfinished, and
            // its subtitle already says "No story yet". The dash
            // hands over to a clean hairline as the card forms --
            // in sequence, not in a crossfade: the dash is gone
            // before the hairline arrives, so the outline is
            // never two outlines at once.
            ZStack {
                shape.strokeBorder(Color.primary.opacity(0.2),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .opacity(Double(StoriesLiquidMorph.edgeDashOpacity(p)))
                shape.strokeBorder(treatment == .quiet ? palette.separator : .white.opacity(0.30),
                                   lineWidth: 1)
                    .opacity(Double(StoriesLiquidMorph.edgeHairlineOpacity(p)))
            }
        } else if group?.isCloseFriends == true {
            shape.strokeBorder(Color(hex: "#30D158"), lineWidth: StoriesLiquidMorph.lerp(2.6, 2, p))
        } else if group?.ring == .seen {
            shape.strokeBorder(Color.primary.opacity(0.22).mix(with: .white.opacity(0.25), by: Double(p)),
                               lineWidth: 1.2)
        } else {
            shape.strokeBorder(StoryRing.gradient(accent), lineWidth: StoriesLiquidMorph.lerp(2.6, 2, p))
        }
    }

    // MARK: Avatar, plus and words

    private func avatar(_ g: StoriesLiquidMorph.Geometry) -> some View {
        ZStack {
            // The small ring the avatar wears on the card. It
            // arrives late and quickly, with the foot: faded
            // in over half the travel it hung around the face
            // at half strength while the body's own edge was
            // still drawn -- two rings, one of them a ghost
            // (2026-12-18 video).
            Circle()
                .strokeBorder(treatment == .quiet ? palette.separator : .white.opacity(0.92),
                              lineWidth: 2.5)
                .frame(width: g.avatarSize + 6, height: g.avatarSize + 6)
                .opacity(Double(StoriesLiquidMorph.avatarRingOpacity(progress)))
            if avatarURL == nil, group?.isOwn == true {
                // No photo of your own: your Moliboo's face, as the
                // circle already draws it.
                MolibooEmptyArt(mood: .happy, size: g.avatarSize * 0.4, animated: false)
                    .frame(width: g.avatarSize, height: g.avatarSize)
                    .clipShape(Circle())
                    .background(Circle().fill(Color(hex: "#369CAA").opacity(0.10)))
            } else {
                ModulaAvatar(initials: initials, url: avatarURL, size: g.avatarSize)
            }
            if let group, group.ring == .unseen,
               let latest = group.items.map(\.createdAt).max(),
               Date().timeIntervalSince(latest) < 3600 {
                Circle()
                    .fill(Color(hex: "#34C759"))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 2))
                    .offset(x: g.avatarSize / 2 - 4, y: -g.avatarSize / 2 + 4)
            }
        }
        .frame(width: g.avatarSize + 6, height: g.avatarSize + 6)
    }

    private func plusBadge(size: CGFloat) -> some View {
        Image(systemName: "plus")
            .font(.system(size: size * 0.48, weight: .heavy))
            // A white disc with a teal plus on the card, the
            // shell's own fill at rest: a black disc in the
            // middle of a dark card read as a hole.
            .foregroundStyle(Color.modulaOnPrimary.mix(
                with: accent.mix(with: .black, by: 0.35), by: Double(min(max(progress, 0), 1))))
            .frame(width: size, height: size)
            .background(Color.modulaPrimaryFill.mix(
                with: .white, by: Double(min(max(progress, 0), 1))), in: Circle())
            .overlay(Circle().stroke(
                palette.canvas.mix(with: .white, by: Double(min(max(progress, 0), 1))),
                lineWidth: 2.5))
            .shadow(color: .black.opacity(0.18 * Double(min(max(progress, 0), 1))),
                    radius: 6, y: 3)
    }

    private func name(_ g: StoriesLiquidMorph.Geometry) -> some View {
        let p = min(max(progress, 0), 1)
        let resting = kind == .noStory ? Color.secondary : Color.primary
        return Text(title)
            .font(.system(size: nameSize * StoriesLiquidMorph.lerp(1, 1.27, p), weight: .semibold))
            // White as the name tucks into the card, on the
            // tuck's own window: the colour crosses with the
            // words, not before them or after them.
            .foregroundStyle(treatment.wordsOnDark
                ? resting.mix(with: .white, by: Double(StoriesLiquidMorph.nameTuck(p)))
                : palette.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .truncationMode(.tail)
            .frame(width: max(g.cellWidth - 10, 74))
            .position(x: g.cellWidth / 2, y: g.nameCenterY)
    }

    private func subtitleText(_ g: StoriesLiquidMorph.Geometry) -> some View {
        // The state as one small pill, not a loose line on the
        // corner curve: real words only, at a size that reads.
        // The pill's width is the morph's contract (see
        // `subtitleTextRoom`): at the standard text size every
        // real subtitle fits whole, and the scale factor below
        // is only the degradation path at accessibility sizes,
        // the same bargain the name above makes.
        Text(subtitle)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(treatment.wordsOnDark ? .white : palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .truncationMode(.tail)
            .padding(.horizontal, StoriesLiquidMorph.subtitlePillPadding)
            .frame(minHeight: 20)
            .background(treatment.wordsOnDark ? Color.white.opacity(0.18)
                                              : palette.primary.opacity(0.06),
                        in: Capsule())
            .frame(maxWidth: StoriesLiquidMorph.subtitlePillMaxWidth)
            .position(x: g.cellWidth / 2, y: g.subtitleCenterY)
            .opacity(Double(StoriesLiquidMorph.subtitleOpacity(progress)))
    }
}


struct StoryTray: View {
    let groups: [StoryGroup]
    var compact = false
    var onSelect: (StoryGroup) -> Void
    var onCreate: (() -> Void)? = nil
    /// Home alone passes this: the settled cards-or-circles state,
    /// owned above the row so the Stories heading can carry the
    /// non-gesture control. Nil -- Community, and every compact
    /// row -- is the tray exactly as it was, with no recognizer
    /// installed at all.
    var cardsExpanded: Binding<Bool>? = nil
    /// Optional live morph progress (0...1) mirrored to the host header
    /// so the chevron rotates smoothly in real time during a pull.
    var morphLiveProgress: Binding<CGFloat>? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var morphLabelHeight: CGFloat = 16
    /// 0 is circles, 1 is cards. The finger writes it directly; a
    /// settle or the heading's control springs it.
    @State private var morphProgress: CGFloat = 0
    @State private var morphDragging = false
    @State private var morphAnchorBox = PostSwipeAnchorBox()
    /// A claimed morph is not a tap. The recognizer cancels no
    /// touches, so the button under the finger could still fire on
    /// release; taps are held from the claim until just after it.
    @State private var tapsSuppressedUntil: Date = .distantPast

    /// Home uses a larger, image-led disc so "Your story" never truncates to "Your st…".
    /// ~58pt discs so ~6 fit across a phone (Fitts: still well above 44pt; Hick: more choices at a glance).
    private var avatarSize: CGFloat { compact ? 54 : 58 }
    private var labelWidth: CGFloat { compact ? 60 : 64 }
    private var morphs: Bool { cardsExpanded != nil && !compact }
    private var expanded: Bool { cardsExpanded?.wrappedValue ?? false }
    private var morphGeometry: StoriesLiquidMorph.Geometry {
        let p = min(max(morphProgress, 0), 1)
        var g = StoriesLiquidMorph.geometry(progress: p, labelHeight: morphLabelHeight)
        if p > 0 && p < 1 {
            let label = max(morphLabelHeight, 12)
            let collapsedHeight = StoriesLiquidMorph.circleDiameter + 5 + label
            let expandedHeight = StoriesLiquidMorph.cardHeight + max(0, label - 16)
            let heightT = 1 - pow(1 - p, 1.55)
            g.cellHeight = StoriesLiquidMorph.lerp(collapsedHeight, expandedHeight, heightT)
        }
        return g
    }

    private var ownHandle: String? { app.auth.account?.primaryHandle.lowercased() }

    private func isSelf(_ handle: String, id: String) -> Bool {
        if let own = ownHandle, !own.isEmpty, handle.lowercased() == own { return true }
        if let account = app.auth.account?.accountId, account == id { return true }
        return false
    }

    /// One entry per person: a single "you" group (first wins), no duplicate authors
    /// (the rail can repeat someone by id and by handle).
    private var displayGroups: [StoryGroup] {
        var seenIDs = Set<String>()
        var seenHandles = Set<String>()
        var hasOwn = false
        var result: [StoryGroup] = []
        for var group in groups {
            if !group.isOwn, isSelf(group.author.handle, id: group.author.id) { group.isOwn = true }
            if group.isOwn {
                guard !hasOwn else { continue }
                hasOwn = true
                result.insert(group, at: 0)
                continue
            }
            let handle = group.author.handle.lowercased()
            guard seenIDs.insert(group.author.id).inserted else { continue }
            if !handle.isEmpty, !seenHandles.insert(handle).inserted { continue }
            result.append(group)
        }
        return result
    }

    @ViewBuilder
    var body: some View {
        if morphs {
            tray
                .gesture(StoriesLiquidMorphGesture(
                    // Reduce Motion gets no liquid travel at all: the
                    // heading's control changes the row at once.
                    isEnabled: !reduceMotion,
                    expanded: expanded,
                    anchorBox: morphAnchorBox,
                    onChange: { translationY in
                        morphDragging = true
                        tapsSuppressedUntil = .distantFuture
                        let towardsMorph = expanded ? -translationY : translationY
                        let travelled = min(max(towardsMorph - StoriesLiquidMorph.activationDistance, 0), 76)
                        let fraction = travelled / 76
                        let next = expanded ? 1 - fraction : fraction
                        morphProgress = next
                        morphLiveProgress?.wrappedValue = next
                    },
                    onEnd: { translationY, velocityY, cancelled in
                        let wasExpanded = expanded
                        let towardsMorph = wasExpanded ? -translationY : translationY
                        let travelled = min(max(towardsMorph - StoriesLiquidMorph.activationDistance, 0), 76)
                        let fraction = travelled / 76
                        let progress = wasExpanded ? 1 - fraction : fraction
                        let settled: Bool
                        if cancelled {
                            settled = wasExpanded
                        } else if velocityY >= 360 {
                            settled = true
                        } else if velocityY <= -360 {
                            settled = false
                        } else {
                            settled = wasExpanded ? progress > 0.68 : progress >= 0.30
                        }
                        morphDragging = false
                        tapsSuppressedUntil = Date().addingTimeInterval(0.4)
                        if settled == wasExpanded {
                            settleMorph(expanded: settled)
                        } else {
                            cardsExpanded?.wrappedValue = settled
                        }
                        if settled != wasExpanded { HapticEngine.shared.play(.selection) }
                    }))
                .onAppear {
                    let initial: CGFloat = expanded ? 1 : 0
                    morphProgress = initial
                    morphLiveProgress?.wrappedValue = initial
                }
                .onChange(of: expanded) { _, now in
                    // The heading's control, or a settle that has
                    // already sprung to the same place. Never under
                    // a finger: the finger owns the progress.
                    guard !morphDragging else { return }
                    settleMorph(expanded: now)
                }
                .onChange(of: reduceMotion) { _, now in
                    if now { morphProgress = expanded ? 1 : 0 }
                }
        } else {
            tray
        }
    }

    private func settleMorph(expanded: Bool) {
        let target: CGFloat = expanded ? 1 : 0
        guard !reduceMotion else {
            morphProgress = target
            morphLiveProgress?.wrappedValue = target
            return
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 1.0)) {
            morphProgress = target
            morphLiveProgress?.wrappedValue = target
        }
    }

    /// Every tap in a morphing row goes through here, so a drag that
    /// ends over a story can never also open it. A plain row's taps
    /// are never suppressed: nothing there claims a finger.
    private func perform(_ action: () -> Void) {
        guard !morphs || Date() >= tapsSuppressedUntil else { return }
        action()
    }

    private var tray: some View {
        // Speed: the de-duplicated row is built once per render. It used to be rebuilt three
        // times (ForEach, composer check, suggestions), and the suggestions walked every Home feed.
        let displayGroups = self.displayGroups
        let suggestions: [SocialAuthor] = compact ? [] : self.suggestedAuthors(excluding: displayGroups)
        let titles = trayTitles(groups: displayGroups, suggestions: suggestions)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top,
                       spacing: morphs ? StoriesLiquidMorph.lerp(10, 12, morphProgress) : (compact ? 8 : 10)) {
                if showsComposer(displayGroups) {
                    composerCell
                }
                ForEach(displayGroups) { group in
                    groupCell(group, title: titles["group:\(group.id)"] ?? trayTitle(group))
                }
                // Nobody you follow has a story up: show people from your feed as dashed
                // "suggested" rings (tap to their identity) so the row isn't just "Your story".
                if !compact {
                    ForEach(suggestions) { author in
                        suggestionCell(author, title: titles["author:\(author.id)"] ?? author.displayName)
                    }
                }
            }
            .padding(.vertical, 4)
            .padding(.trailing, compact ? 0 : 24)
            .background {
                if morphs {
                    StoriesMorphAnchor(box: morphAnchorBox)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
            }
        }
        .modulaHorizontalRail()
        // Soft trailing fade: the row reads as scrollable instead of a ring cut in half.
        .mask {
            if compact {
                Rectangle()
            } else {
                LinearGradient(
                    stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
        // No ceiling: 104 pt clipped the names at accessibility text
        // sizes, which is exactly when the name matters most. A
        // morphing row instead takes its height from the one cell
        // geometry, label included, so the feed below moves with
        // the finger and nothing is clipped at either end.
        .frame(height: morphs ? morphGeometry.cellHeight + 8 : nil)
        .frame(minHeight: morphs ? nil : (compact ? 88 : 94))
        .accessibilityIdentifier("home.story.tray")
    }

    private var composerGroup: StoryGroup {
        StoryGroup(
            id: "own-create",
            author: ConversationParticipant(
                id: "me",
                handle: "",
                displayName: "You",
                avatarURL: app.profile.ownProfile?.avatarURL
            ),
            items: [],
            isOwn: true,
            reportedRing: .own
        )
    }

    private var composerCell: some View {
        Button {
            perform { onCreate?() }
        } label: {
            if morphs {
                StoriesLiquidCell(kind: .create, title: "Your story", subtitle: "Create story",
                                  initials: composerGroup.author.initials,
                                  avatarURL: composerGroup.author.avatarURL, group: composerGroup,
                                  accent: app.appearance.liveAccent, progress: morphProgress,
                                  labelHeight: morphLabelHeight)
            } else {
                trayCell(
                    avatar: StoryAvatar(group: composerGroup, size: avatarSize, accent: app.appearance.liveAccent),
                    title: "Your story"
                )
            }
        }
        .buttonStyle(.modulaPress)
        .modulaCarouselReveal()
        .accessibilityLabel("Your story")
        .accessibilityHint("Creates a new story")
        .accessibilityValue("empty")
        .accessibilityIdentifier("home.story.own")
    }

    private func groupCell(_ group: StoryGroup, title: String) -> some View {
        Button {
            perform {
                onSelect(group)
                HapticEngine.shared.play(.selection)
            }
        } label: {
            if morphs {
                StoriesLiquidCell(kind: group.isComposerPlaceholder ? .create : .story,
                                  title: title, subtitle: morphSubtitle(group),
                                  initials: group.author.initials, avatarURL: group.author.avatarURL,
                                  group: group, accent: app.appearance.liveAccent,
                                  progress: morphProgress, labelHeight: morphLabelHeight)
                    .modulaHeroSource("story", key: group.id)
            } else {
                trayCell(
                    avatar: StoryAvatar(group: group, size: avatarSize, accent: app.appearance.liveAccent)
                        .modulaHeroSource("story", key: group.id),
                    title: title
                )
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.93, haptic: nil))
        // The plus inside the scroll transition, not after it:
        // a cell scaled at the rail's edge used to leave its
        // plus behind at full size.
        .overlay {
            if group.isOwn, !morphs || !group.isComposerPlaceholder, let onCreate {
                addButton(onCreate)
            }
        }
        .modulaCarouselReveal()
        .accessibilityLabel(morphAccessibilityLabel(group))
        .accessibilityValue(group.isOwn ? (group.isComposerPlaceholder ? "empty" : "active") : "")
        .accessibilityIdentifier(group.isOwn ? "home.story.own" : "home.story.\(group.id)")
    }

    /// Your own live story keeps its separate add control, travelling
    /// with the cell it belongs to and never under 44 points.
    @ViewBuilder
    private func addButton(_ onCreate: @escaping () -> Void) -> some View {
        let button = Button {
            perform {
                onCreate()
                HapticEngine.shared.play(.navigation)
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: morphs ? morphGeometry.plusSize * 0.48 : 12, weight: .bold))
                .foregroundStyle(morphs ? app.appearance.liveAccent.mix(with: .black, by: 0.35) : Color.modulaOnPrimary)
                .frame(width: morphs ? morphGeometry.plusSize : 20,
                       height: morphs ? morphGeometry.plusSize : 20)
                // White on the morphing card, as the create card's
                // own plus: one plus, one look, never a black hole
                // in a dark card.
                .background(morphs ? Color.white : Color.modulaPrimaryFill, in: Circle())
                .shadow(color: .black.opacity(morphs ? 0.18 : 0), radius: 6, y: 3)
                .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 2.5))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add to your story")
        .accessibilityIdentifier("home.story.add")
        if morphs {
            button.position(morphGeometry.plusCenter)
        } else {
            button
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: 12, y: -14)
        }
    }

    private func suggestionCell(_ author: SocialAuthor, title: String) -> some View {
        Button {
            perform {
                app.navigation.push(.profile(author.routeID, .overview))
                HapticEngine.shared.play(.navigation)
            }
        } label: {
            if morphs {
                StoriesLiquidCell(kind: .noStory,
                                  title: title,
                                  subtitle: "No story yet", initials: author.initials,
                                  avatarURL: author.avatarURL, group: nil,
                                  accent: app.appearance.liveAccent, progress: morphProgress,
                                  labelHeight: morphLabelHeight)
            } else {
                trayCell(
                    avatar: ModulaAvatar(initials: author.initials, url: author.avatarURL, size: avatarSize - 2, name: author.displayName)
                        .padding(4)
                        // Dashed and badgeless: this person has
                        // no story up. A solid ring with a plus
                        // promised one, and the tap opened an
                        // identity instead.
                        .overlay(
                            Circle().strokeBorder(
                                Color.primary.opacity(0.2),
                                style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])
                            )
                        ),
                    title: title,
                    secondary: true
                )
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.93, haptic: nil))
        .modulaCarouselReveal()
        .accessibilityLabel("Suggested: \(author.displayName)")
        .accessibilityHint("No story yet. Opens their identity.")
        .accessibilityIdentifier("home.story.suggested.\(author.id)")
    }

    private func morphSubtitle(_ group: StoryGroup) -> String {
        StoriesLiquidMorph.subtitle(for: group)
    }

    /// The circle's own words (`StoryAvatar`), kept when the cell
    /// draws itself: the morph changes the shape, never the truth.
    private func morphAccessibilityLabel(_ group: StoryGroup) -> String {
        let availability: String
        switch group.ring {
        case .unseen: availability = "Unseen story"
        case .seen: availability = "Seen story"
        case .own: availability = group.isComposerPlaceholder ? "Add to your story" : "Your story"
        }
        return "\(group.author.displayName), \(availability)" + (group.isCloseFriends ? ", Close Friends" : "")
    }

    private func trayCell<Avatar: View>(avatar: Avatar, title: String, secondary: Bool = false) -> some View {
        VStack(spacing: 5) {
            avatar
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(secondary ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: labelWidth)
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }

    private func trayTitle(_ group: StoryGroup) -> String {
        if group.isOwn { return "Your story" }
        let name = group.author.displayName.trimmingCharacters(in: .whitespaces)
        return name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name
    }

    /// Tray titles, disambiguated (audit B10): two different identities
    /// can share a first name — the row showed two tiles both reading
    /// "Andrei" with nothing to tell them apart, because titles are
    /// first names while the de-duplication compares full names. A
    /// first name that is unique in the row stays; one that collides
    /// falls back to the full name, and if that collides too, the
    /// handle decides. Nobody is renamed when their short title
    /// already reads clearly on its own.
    private func trayTitles(groups: [StoryGroup], suggestions: [SocialAuthor]) -> [String: String] {
        struct Entry {
            let key: String
            let short: String
            let full: String
            let handle: String
        }
        func shortName(_ displayName: String) -> String {
            let name = displayName.trimmingCharacters(in: .whitespaces)
            return name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name
        }
        var entries: [Entry] = []
        for group in groups where !group.isOwn {
            entries.append(Entry(
                key: "group:\(group.id)",
                short: trayTitle(group),
                full: group.author.displayName.trimmingCharacters(in: .whitespaces),
                handle: group.author.handle
            ))
        }
        for author in suggestions {
            entries.append(Entry(
                key: "author:\(author.id)",
                short: shortName(author.displayName),
                full: author.displayName.trimmingCharacters(in: .whitespaces),
                handle: author.handle
            ))
        }
        var titles: [String: String] = [:]
        for entry in entries {
            let sameShort = entries.filter { $0.short.lowercased() == entry.short.lowercased() }
            if sameShort.count <= 1 {
                titles[entry.key] = entry.short
            } else if sameShort.filter({ $0.full.lowercased() == entry.full.lowercased() }).count <= 1 {
                titles[entry.key] = entry.full
            } else {
                titles[entry.key] = entry.handle.isEmpty ? entry.full : "\(entry.full) (@\(entry.handle))"
            }
        }
        return titles
    }

    /// People from your feeds shown after real stories while the row is short. Never you,
    /// never someone already in the row, never a test fixture, one entry per person.
    private func suggestedAuthors(excluding displayGroups: [StoryGroup]) -> [SocialAuthor] {
        let shown = displayGroups.filter { !$0.isOwn }
        let room = max(0, 6 - shown.count)
        guard room > 0 else { return [] }
        var seen = Set(shown.map(\.author.id))
        var seenKeys = Set(shown.map { $0.author.handle.lowercased() })
        var seenNames = Set(shown.map { $0.author.displayName.lowercased() })
        if let own = app.profile.ownProfile {
            seenNames.insert(own.displayName.lowercased())
            seenKeys.insert(own.handle.lowercased())
        }
        // Stop at the room the row actually has. `filter` walked every
        // retained post in all three feeds (up to 450) on every tray
        // render, then threw all but six people away.
        var result: [SocialAuthor] = []
        for mode in HomeMode.allCases {
            for post in app.home.visiblePosts(for: mode) {
                if result.count >= room { return result }
                guard let author = post.author,
                      !isSelf(author.handle, id: author.id),
                      !ModulaFixtureFilter.isFixture(name: author.displayName, handle: author.handle),
                      seen.insert(author.id).inserted,
                      seenKeys.insert(author.handle.lowercased()).inserted,
                      seenNames.insert(author.displayName.lowercased()).inserted else { continue }
                result.append(author)
            }
        }
        return result
    }

    private func showsComposer(_ displayGroups: [StoryGroup]) -> Bool {
        onCreate != nil && !displayGroups.contains(where: \.isOwn)
    }
}

struct StoriesRouteView: View {
    let route: StoriesRoute

    var body: some View {
        switch route {
        case .root:
            StoryRootPlaceholder()
        case .create:
            StoryCreateView()
        case .story(let id):
            StoryViewerHost(storyID: id)
        }
    }
}

struct StoryRootPlaceholder: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { app.appearance.liveAccent }
    private var others: [StoryGroup] { app.stories.trayGroups.filter { !$0.isOwn && $0.hasStories } }
    private var unseen: [StoryGroup] { others.filter { $0.ring == .unseen } }
    private var ownGroup: StoryGroup? { app.stories.trayGroups.first { $0.isOwn && $0.hasStories } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                StoryCenteredCarousel(groups: app.stories.trayGroups, onSelect: open, onCreate: { create(.camera) })
                    .padding(.top, 4)
                quickActions
                if !unseen.isEmpty {
                    section("New for you", count: unseen.count) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(unseen) { group in
                                    StoryCoverCard(group: group, accent: accent, width: 132) { open(group) }
                                }
                            }
                            .padding(.horizontal, ModulaLayout.contentInset)
                        }
                        .modulaHorizontalRail()
                        .padding(.horizontal, -ModulaLayout.contentInset)
                    }
                }
                if !others.isEmpty {
                    section("Following", count: others.count) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            ForEach(others) { group in
                                StoryCoverCard(group: group, accent: accent, width: nil) { open(group) }
                            }
                        }
                    }
                } else {
                    emptyFollowing
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 40)
        }
        .modulaRefreshable { await app.stories.refresh() }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Stories")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.stories.loadIfNeeded() }
    }

    private func open(_ group: StoryGroup) {
        HapticEngine.shared.play(.selection)
        if group.isComposerPlaceholder { create(.camera); return }
        Task {
            if let route = await app.stories.destination(for: group) {
                app.navigation.push(route)
            }
        }
    }

    private func create(_ mode: StoryCreateMode) {
        HapticEngine.shared.play(.navigation)
        app.stories.pendingCreateMode = mode
        app.navigation.push(.stories(.create))
    }

    /// Three big, equal targets (Fitts + Hick). Each tile starts the composer
    /// in its own mode (A-D1): Camera on the capture stage, Text as a text
    /// story, Photo with the library picker open.
    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create").font(.headline)
            HStack(spacing: 10) {
                quickTile("Camera", symbol: "camera.fill", tint: accent, mode: .camera)
                quickTile("Text", symbol: "textformat", tint: Color(hex: "#FF2D87"), mode: .text)
                quickTile("Photo", symbol: "photo.on.rectangle.angled", tint: Color(hex: "#FFB020"), mode: .photo)
            }
        }
    }

    private func quickTile(_ title: String, symbol: String, tint: Color, mode: StoryCreateMode) -> some View {
        Button { create(mode) } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(tint.gradient, in: Circle())
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 88)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
        .buttonStyle(.modulaPress)
        .accessibilityLabel("Create \(title.lowercased()) story")
    }

    private func section<Content: View>(_ title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.headline)
                Text("\(count)").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
            }
            content()
        }
    }

    private var emptyFollowing: some View {
        VStack(spacing: 10) {
            Image(systemName: "circle.dashed").font(.title2).foregroundStyle(accent)
            Text("No stories from people you follow yet").font(.subheadline.weight(.semibold))
            Text("Stories disappear after 24 hours. Share one to get things going.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(action: { create(.camera) }) {
                Label("Create story", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.modulaPress)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
    }
}

/// Centred story carousel: your bubble enlarged in the middle with an "Add story" pill,
/// friends shrinking away on either side (reference: centred bubbles).
struct StoryCenteredCarousel: View {
    let groups: [StoryGroup]
    var onSelect: (StoryGroup) -> Void
    var onCreate: () -> Void
    @Environment(AppEnvironment.self) private var app

    private var others: [StoryGroup] { groups.filter { !$0.isOwn && $0.hasStories } }
    private var own: StoryGroup? { groups.first { $0.isOwn } }

    var body: some View {
        let left = Array(others.prefix(2))
        let right = Array(others.dropFirst(2).prefix(2))
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                ForEach(Array(left.reversed().enumerated()), id: \.element.id) { idx, g in side(g, size: idx == 0 && left.count == 2 ? 44 : 56) }
                centre
                ForEach(Array(right.enumerated()), id: \.element.id) { idx, g in side(g, size: idx == 0 ? 56 : 44) }
            }
            .frame(maxWidth: .infinity)
            Button(action: onCreate) {
                HStack(spacing: 10) {
                    Text(own?.hasStories == true ? "Add to story" : "Add story")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    // Action buttons are black/white, never the accent.
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.modulaOnPrimary)
                        .frame(width: 32, height: 32)
                        .background(Color.modulaPrimaryFill, in: Circle())
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.modulaPress)
            .offset(y: -18)
            .accessibilityIdentifier("stories.add")
        }
        .padding(.top, 8)
    }

    private var centre: some View {
        let profile = app.profile.ownProfile
        return Button {
            if let own, own.hasStories { onSelect(own) } else { onCreate() }
        } label: {
            ZStack {
                if own?.hasStories == true {
                    Circle().strokeBorder(StoryRing.gradient(app.appearance.liveAccent), lineWidth: 3)
                } else {
                    Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1.5)
                }
                ModulaAvatar(initials: String((profile?.displayName ?? "You").prefix(2)).uppercased(), url: profile?.avatarURL, size: 104)
            }
            .frame(width: 114, height: 114)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel(own?.hasStories == true ? "Your story" : "Create your story")
    }

    private func side(_ g: StoryGroup, size: CGFloat) -> some View {
        Button { onSelect(g) } label: {
            VStack(spacing: 4) {
                StoryAvatar(group: g, size: size, accent: app.appearance.liveAccent)
                Text(g.author.displayName.split(separator: " ").first.map(String.init) ?? g.author.displayName)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: size + 10)
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.93, haptic: nil))
        .opacity(size < 50 ? 0.7 : 1)
    }
}

/// Tall 3:4 cover card for a story group: cover media when hydrated, else a gradient
/// with the author's avatar, plus a ring-state stripe and the author's name.
struct StoryCoverCard: View {
    let group: StoryGroup
    let accent: Color
    var width: CGFloat?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                cover
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.author.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    if let date = group.items.map(\.createdAt).max() {
                        Text(ActivityRelativeTime.string(from: date)).font(.caption2).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(10)
            }
            .overlay(alignment: .topLeading) {
                StoryAvatar(group: group, size: 34, accent: accent)
                    .padding(6)
            }
            .frame(width: width)
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(group.ring == .unseen ? AnyShapeStyle(StoryRing.gradient(accent)) : AnyShapeStyle(Color.primary.opacity(0.08)), lineWidth: group.ring == .unseen ? 2 : 1)
            )
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel("\(group.author.displayName)’s story, \(group.ring == .unseen ? "unseen" : "seen")")
    }

    @ViewBuilder
    private var cover: some View {
        if let item = group.representative, let url = item.media?.posterURL ?? item.media?.url, item.kind != .text {
            ModulaRemoteImage(url: url, cacheKey: "story-cover:\(item.id)", maximumPixelSize: 720) { phase in
                switch phase {
                case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                default: fallback
                }
            }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        ZStack {
            LinearGradient(colors: [accent.opacity(0.85), Color(hex: "#FF2D87").opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
            ModulaAvatar(initials: group.author.initials, url: group.author.avatarURL, size: 56)
        }
    }
}

struct StoryInsightsView: View {
    let item: StoryItem
    let position: Int
    let count: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 14) {
                        insightThumb
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Published")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color(hex: "#369CAA"))
                            Text(headline)
                                .font(.title3.bold())
                                .lineLimit(3)
                            Text(ConversationRow.relative(item.createdAt))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("Story \(position) of \(count)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if let remaining = StoryInsightFacts.remaining(until: item.expiresAt) {
                                Label(remaining, systemImage: "clock")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.green)
                            } else {
                                Text("Expiry isn’t included on this story.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    Text("Your story at a glance")
                        .font(.title3.bold())
                    // Only metrics the API actually returns; unsupported ones are hidden, not faked.
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        if let viewers = item.viewerCount {
                            insightCard("Views", value: viewers.formatted(), detail: "People who opened it")
                        }
                        insightCard("Position", value: "\(position) of \(count)", detail: "In your current story")
                        if let remaining = StoryInsightFacts.remaining(until: item.expiresAt) {
                            insightCard("Time left", value: remaining.replacingOccurrences(of: " remaining", with: ""), detail: "Before it expires")
                        }
                        insightCard("Type", value: item.kind == .video ? "Video" : item.kind == .text ? "Text" : "Photo", detail: ConversationRow.relative(item.createdAt))
                    }
                    HStack(spacing: 12) {
                        ShareLink(item: insightReport) {
                            Label("Share report", systemImage: "paperplane")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                                .modulaGlass(in: Capsule(), interactive: true)
                        }
                        .accessibilityIdentifier("story.insights.share")
                        Button { dismiss() } label: {
                            HStack(spacing: 6) {
                                Text("View your story")
                                Image(systemName: "chevron.right").font(.caption.weight(.bold))
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA()
                        .accessibilityIdentifier("story.insights.view")
                    }
                    .padding(.top, 6)
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Story Insights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("story.insights")
    }

    private var headline: String {
        let text = item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Story" : text
    }

    private var insightReport: String {
        var lines = ["Story insights — \(headline)", "Story \(position) of \(count)"]
        if let v = item.viewerCount { lines.append("Views: \(v)") }
        if let r = StoryInsightFacts.remaining(until: item.expiresAt) { lines.append(r) }
        return lines.joined(separator: "\n")
    }

    private func insightCard(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.title.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var insightThumb: some View {
        if let url = item.media?.url {
            ModulaRemoteImage(url: url, cacheKey: "story-insight:\(item.id)", maximumPixelSize: 360) { phase in
                switch phase {
                case .success(let image):
                    Image(uiImage: image).resizable().scaledToFill()
                default:
                    Color(hex: "#369CAA")
                }
            }
            .frame(width: 84, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(hex: "#369CAA"))
                .frame(width: 84, height: 112)
                .overlay { Image(systemName: "text.alignleft").foregroundStyle(.white) }
        }
    }

    private func insightStat(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title.bold())
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct StoryViewerHost: View {
    let storyID: StoryID
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if let group = app.stories.group(containing: storyID), !group.items.isEmpty {
            StoryViewer(group: group, initialID: storyID)
        } else {
            ModulaEmptyState(title: "Story isn’t available.", message: "This story may have expired or isn’t shared with you.", symbol: "circle.dashed")
                .modulaCanvas()
                .modulaSoftScrollEdge()
                .navigationTitle("Story")
                .task {
                    _ = await app.stories.hydrate(groupID: storyID)
                }
        }
    }
}

struct StoryViewer: View {
    let group: StoryGroup
    let initialID: StoryID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("settings.personalisation.storyAutoAdvance") private var storyAutoAdvance = true
    @AppStorage(StoryQuickReactionOrder.storageKey) private var recentReactionsRaw = ""
    /// Fixed for the life of the viewer so buttons never jump under your finger.
    @State private var reactionRowOrder: [String]?
    /// Round 14: paused on purpose (space bar / VoiceOver), so a Paused chip says why nothing moves.
    @State private var manuallyPaused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var replyFocused: Bool
    @State private var engine: StoryProgressEngine
    @State private var holding = false
    @State private var loadedItemID: StoryID?
    @State private var failedItemID: StoryID?
    @State private var retryID = 0
    @State private var videoCoordinator = FeedVideoCoordinator()
    @State private var expandedVideo: ModulaAttachment?
    @State private var replyDraft = ""
    @State private var reactedLocally = false
    /// Bumped for every quick reaction on a story, so only the latest
    /// one may roll local state back or show its receipt. A first
    /// reaction that fails after a second was tapped must not take
    /// the second one back with it; the server writes themselves are
    /// never held back or cancelled by this.
    @State private var quickReactionGenerations: [StoryID: Int] = [:]
    @State private var burstEmoji: String?
    /// Brief "Sent" chip above the reply bar after a reply or reaction is delivered.
    @State private var sentReceipt: String?
    @State private var confirmMute = false
    @State private var confirmReport = false
    @State private var confirmDelete = false
    @State private var showsInsights = false
    @State private var showsViewers = false
    @State private var showsEditSheet = false
    /// Downward drag while dismissing: the story shrinks into a rounded card that follows the finger.
    @State private var dismissDrag: CGFloat = 0

    private let teal = Color(hex: "#369CAA")

    init(group: StoryGroup, initialID: StoryID) {
        self.group = group
        self.initialID = initialID
        let start = group.items.firstIndex(where: { $0.id == initialID }) ?? 0
        let engine = StoryProgressEngine(count: max(group.items.count, 1))
        engine.reset(to: start)
        _engine = State(initialValue: engine)
    }

    var body: some View {
        let item = group.items.indices.contains(engine.index) ? group.items[engine.index] : group.items.first
        ZStack {
            Color.black.ignoresSafeArea()
            // Liquid-glass dissolve between stories: the next one condenses out of a blur.
            ZStack {
                content(item)
                    .id(item?.id)
                    .transition(reduceMotion ? .opacity : .storyGlass)
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.3), value: engine.index)
            // Edge taps / hold — primary navigation. Bottom Previous/Next text removed.
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { goPrevious() }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { goNext() }
            }
            // Hold-to-pause lives on the media tap zones only. On the whole viewer it also
            // claimed presses on the close/more/reaction buttons, which then needed a long or
            // hard press before they fired.
            .onLongPressGesture(minimumDuration: 0.2, pressing: { pressing in
                guard !replyFocused else { return }
                holding = pressing
                if pressing { engine.pause() } else { engine.resume() }
            }, perform: {})
            .padding(.bottom, 96)
            .allowsHitTesting(
                !replyFocused
                    && StoryViewerGate.allowsTapNavigation(item: item, loadedID: loadedItemID, failedID: failedItemID)
            )
            // P8: live stickers sit above the tap zones so they stay tappable.
            if let item, !item.stickers.isEmpty {
                StoryStickerOverlay(
                    item: item,
                    onPause: { engine.pause() },
                    onResume: { if !holding, !replyFocused, scenePhase == .active { engine.resume() } },
                    onAddYours: { sticker in addYours(sticker) }
                )
            }
            if let item, failedItemID == item.id {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).accessibilityHidden(true)
                    Text("Couldn’t load this story")
                    Button("Retry") { failedItemID = nil; retryID += 1 }.buttonStyle(.modulaSecondary)
                        .environment(\.colorScheme, .dark)  // story canvas is always dark
                }
                .foregroundStyle(.white)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("story.failed")
            }
            chrome(item)
            if manuallyPaused && engine.isPaused && !holding {
                pausedChip
            }
        }
        .scaleEffect(1 - min(dismissDrag, 500) / 500 * 0.2)
        .offset(y: dismissDrag * 0.5)
        .clipShape(RoundedRectangle(cornerRadius: min(dismissDrag / 3, 40), style: .continuous))
        .statusBarHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .fullScreenCover(item: $expandedVideo) { attachment in
            AttachmentViewerRouter(attachment: attachment, shareGate: item?.audience == .everyone ? .established : .blocked, onDismiss: { expandedVideo = nil })
        }
        .confirmationDialog("Mute \(item?.author.displayName ?? "this person")?", isPresented: $confirmMute, titleVisibility: .visible) {
            Button("Mute", role: .destructive) {
                guard let item else { return }
                Task {
                    if await app.profile.mute(profileID: item.author.id) {
                        app.navigation.flash("Muted \(item.author.displayName)", symbol: "speaker.slash")
                    } else {
                        app.navigation.flash("Couldn’t mute right now", symbol: "exclamationmark.triangle")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this story?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let item = currentItem else { return }
                Task {
                    if await app.stories.delete(itemID: item.id) {
                        HapticEngine.shared.play(.actionConfirmed)
                        app.navigation.flash("Story deleted", symbol: "trash")
                        app.navigation.close()
                    } else {
                        app.navigation.flash("Couldn’t delete story", symbol: "exclamationmark.triangle")
                        engine.resume()
                    }
                }
            }
            Button("Cancel", role: .cancel) { engine.resume() }
        } message: {
            Text("It’s removed for everyone right away.")
        }
        .confirmationDialog("Report this story?", isPresented: $confirmReport, titleVisibility: .visible) {
            Button("Spam", role: .destructive) { reportCurrent(category: "spam") }
            Button("Harassment", role: .destructive) { reportCurrent(category: "harassment") }
            Button("Something else", role: .destructive) { reportCurrent(category: "other") }
            Button("Cancel", role: .cancel) {}
        }
        // Finger-following pull-down closes the viewer (scales + fades with the pull; the
        // horizontal pager and swipe-up reply keep their own drags).
        .modulaPullDownToDismiss { app.navigation.close() }
        .simultaneousGesture(
            DragGesture(minimumDistance: 40).onEnded { value in
                if value.translation.height < -60, abs(value.translation.width) < 80 {
                    // Swipe up → reply (and quick reactions).
                    if let item = currentItem, !item.isOwn {
                        replyFocused = true
                        HapticEngine.shared.play(.selection)
                    }
                }
            }
        )
        .background {
            // Display-linked progress instead of a free-running 20 Hz Timer:
            // the timeline is paused (no wakeups) while held, backgrounded,
            // loading, or showing video.
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !progressActive)) { context in
                Color.clear
                    .onChange(of: context.date) { previous, now in
                        advanceProgress(by: now.timeIntervalSince(previous))
                    }
            }
            .accessibilityHidden(true)
        }
        .onChange(of: group.items.map(\.id)) { _, ids in
            // Hydration can grow the group after the viewer opened; keep the bar in sync
            // and stay on the item being watched.
            let current = currentItem?.id ?? initialID
            engine.resize(count: ids.count, keepingIndex: ids.firstIndex(of: current))
        }
        .onChange(of: engine.index) { _, index in
            replyDraft = ""
            reactedLocally = currentItem?.viewerReaction != nil
            replyFocused = false
            prefetchUpcoming(from: index)
        }
        .onChange(of: replyFocused) { _, focused in
            if focused {
                engine.pause()
            } else if !holding, scenePhase == .active {
                engine.resume()
            }
        }
        .onAppear {
            engine.autoAdvance = storyAutoAdvance
            prefetchUpcoming(from: engine.index)
        }
        .onChange(of: scenePhase) { _, phase in
            engine.isAppActive = phase == .active
            if phase != .active { engine.pause() } else if !holding, !replyFocused { engine.resume() }
        }
        .sheet(isPresented: $showsViewers, onDismiss: {
            if !holding, !replyFocused, scenePhase == .active { engine.resume() }
        }) {
            Group {
                if let item = currentItem, item.isOwn {
                    // Shared-sheet step 4b: viewers list, so .form.
                    ModulaSheet(sizing: .form) {
                        StoryViewersSheet(itemID: item.id)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsInsights) {
            Group {
                if let item = currentItem, item.isOwn {
                    StoryInsightsView(item: item, position: engine.index + 1, count: max(group.items.count, 1))
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsEditSheet, onDismiss: {
            if !holding, !replyFocused, scenePhase == .active { engine.resume() }
        }) {
            Group {
                if let item = currentItem {
                    ModulaSheet(sizing: .form) {
                        StoryEditSheet(item: item)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story.viewer")
        // Hardware keyboard: ←/→ previous/next, space pause, Esc close (not while typing a reply).
        .focusable(!replyFocused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { guard !replyFocused else { return .ignored }; goPrevious(); return .handled }
        .onKeyPress(.rightArrow) { guard !replyFocused else { return .ignored }; goNext(); return .handled }
        .onKeyPress(.space) {
            guard !replyFocused else { return .ignored }
            togglePause()
            return .handled
        }
        .onChange(of: engine.isPaused) { _, paused in
            if !paused { manuallyPaused = false }
        }
        .onKeyPress(.escape) { guard !replyFocused else { return .ignored }; app.navigation.close(); return .handled }
        .accessibilityActions {
            Button("Previous") { goPrevious() }
            Button("Next") { goNext() }
            Button(engine.isPaused ? "Resume" : "Pause") { togglePause() }
            Button("Close") { app.navigation.close() }
            if canReply, let item {
                Button("Reply") { reply(item) }
            }
            if let item {
                Button("Share") { share(item) }
            }
        }
    }

    /// Never consume a story while its protected media is still loading.
    /// Videos keep edge-tap navigation until playback finishes.
    private var progressActive: Bool {
        !engine.isPaused && engine.isAppActive && !engine.isHoldingAtEnd
            && !replyFocused
            && loadedItemID == currentItem?.id && currentItem?.kind != .video
    }

    private var canReply: Bool {
        app.stories.capabilities.reply && app.messaging.capabilities.send
    }

    /// Speed: the next photo stories are fetched and decoded while the current one plays,
    /// so a tap forward shows the image straight away instead of "Loading story…".
    /// Same cache key and pixel size as `content(_:)`, so the viewer reuses the decode.
    private func prefetchUpcoming(from index: Int) {
        guard !ModulaPreferences.dataSaver, ModulaPreferences.preloadMedia else { return }
        for item in StoryPrefetchPlan.upcomingImages(in: group.items, after: index) {
            ModulaImagePrefetcher.prefetch(
                url: item.media?.url,
                cacheKey: "story:\(item.id)",
                maximumPixelSize: ModulaFeedImage.maxPixels,
                client: app.client
            )
        }
    }

    private func advanceProgress(by delta: TimeInterval) {
        guard progressActive else { return }
        // Clamp so a long frame gap (e.g. after unpausing) never skips a story.
        let event = engine.tick(min(max(delta, 0), 0.1))
        if event == .advanced { HapticEngine.shared.play(.selection) }
        if event == .finished { app.navigation.close() }
    }

    private var currentItem: StoryItem? {
        group.items.indices.contains(engine.index) ? group.items[engine.index] : nil
    }

    private func togglePause() {
        if engine.isPaused {
            engine.resume()
            manuallyPaused = false
        } else {
            engine.pause()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { manuallyPaused = true }
        }
        HapticEngine.shared.play(.selection)
    }

    /// Round 14: shown only for a deliberate pause; tap to play again.
    private var pausedChip: some View {
        Button { togglePause() } label: {
            Label("Paused", systemImage: "pause.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .transition(.opacity)
        .accessibilityLabel("Paused")
        .accessibilityHint("Plays the story again")
        .accessibilityIdentifier("story.paused")
    }

    private func goPrevious() {
        _ = engine.previous()
        if !reduceMotion { HapticEngine.shared.play(.selection) }
    }

    private func goNext() {
        handle(engine.next())
    }

    @ViewBuilder
    private func content(_ item: StoryItem?) -> some View {
        if let item {
            switch item.kind {
            case .image:
                if let url = item.media?.url {
                    ModulaRemoteImage(url: url, cacheKey: "story:\(item.id)", maximumPixelSize: ModulaFeedImage.maxPixels, retryID: retryID) { phase in
                        switch phase {
                        case .success(let image):
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                                .onAppear { didDisplay(item) }
                        case .loading:
                            ProgressView("Loading story…").tint(.white).foregroundStyle(.white)
                        case .failure:
                            // The message + Retry are drawn above the tap zones (see body).
                            Color.clear.onAppear { failedItemID = item.id }
                        }
                    }
                } else {
                    textCard(item)
                }
            case .video:
                if let media = item.media, media.canPlayVideo {
                    let attachment = ModulaAttachment(id: media.id, kind: .video, remoteURL: media.url, thumbnailURL: media.posterURL, duration: media.duration)
                    if expandedVideo == nil {
                        ModulaVideoSurface(attachment: attachment, coordinator: videoCoordinator, onExpand: { expandedVideo = attachment }, allowsAdaptiveHandoff: false)
                            .onAppear { didDisplay(item) }
                    }
                } else {
                    textCard(item)
                }
            case .text, .unknown:
                textCard(item)
            }
        }
    }

    private func textCard(_ item: StoryItem) -> some View {
        ZStack {
            Color(hex: item.background ?? "#111111")
            Text(item.text ?? item.author.displayName)
                .font(.title.weight(.semibold))
                .foregroundStyle(StoryTextContrast.prefersDarkText(hex: item.background ?? "#111111") ? Color.black : Color.white)
                .multilineTextAlignment(.center)
                .padding(28)
        }
        .ignoresSafeArea()
        .onAppear { didDisplay(item) }
    }

    private func didDisplay(_ item: StoryItem) {
        loadedItemID = item.id
        app.stories.markSeen(storyID: item.id)
    }

    private func chrome(_ item: StoryItem?) -> some View {
        VStack(spacing: 0) {
            topChrome(item)
            Spacer(minLength: 0)
            bottomChrome(item)
        }
        // Hold to pause also clears the chrome so the story can be seen unobstructed.
        .opacity(holding && !replyFocused ? 0 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: holding)
        .animation(reduceMotion ? nil : .snappy, value: replyFocused)
        .overlay {
            if let burstEmoji {
                Text(burstEmoji)
                    .font(.system(size: 120))
                    .shadow(radius: 12)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 160)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .frame(height: 180)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private func topChrome(_ item: StoryItem?) -> some View {
        VStack(spacing: 10) {
            StoryProgressBar(count: engine.segmentCount, index: engine.index, progress: engine.progress)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            HStack(spacing: 10) {
                if let item {
                    ZStack {
                        Circle().strokeBorder(StoryRing.gradient(teal), lineWidth: 2)
                        ModulaAvatar(initials: item.author.initials, url: item.author.avatarURL, size: 34)
                    }
                    .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.author.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        HStack(spacing: 6) {
                            if group.items.count > 1 {
                                Text("\(engine.index + 1) of \(group.items.count)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.9))
                                Text("·").foregroundStyle(.white.opacity(0.45))
                            }
                            Text(ConversationRow.relative(item.createdAt))
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                            if item.isEdited {
                                Text("·").foregroundStyle(.white.opacity(0.45))
                                Text("Edited")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.8))
                                    .accessibilityIdentifier("story.edited")
                            }
                            if item.audience == .closeFriends {
                                Text("·").foregroundStyle(.white.opacity(0.45))
                                Label("Close Friends", systemImage: "star.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(hex: "#30D158"))
                                    .accessibilityIdentifier("story.closefriends")
                            }
                            if item.isOwn, let viewers = item.viewerCount {
                                Text("·")
                                    .foregroundStyle(.white.opacity(0.45))
                                Text(viewers == 1 ? "1 view" : "\(viewers) views")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(teal.opacity(0.95))
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                ModulaGlassGroup(spacing: 8) {
                    ModulaGlassIconButton(
                        title: "Close",
                        systemImage: "xmark",
                        size: 40,
                        tint: .white.opacity(0.18),
                        foreground: .white
                    ) {
                        app.navigation.close()
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func bottomChrome(_ item: StoryItem?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let music = item?.music {
                StoryMusicChipView(music: music)
                    .padding(.horizontal, 14)
            }
            if let caption = item?.text, item?.kind != .text, !caption.isEmpty {
                Text(caption)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background {
                        Capsule(style: .continuous)
                            .fill(.black.opacity(0.28))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
                            }
                    }
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("story.caption")
            }

            if replyFocused, let item, !item.isOwn {
                quickReactions(item)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }

            if let sentReceipt {
                Label(sentReceipt, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .modulaGlass(in: Capsule(), tint: .white.opacity(0.14))
                    .transition(.opacity)
                    .accessibilityIdentifier("story.sent")
            }

            ModulaGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    replyField(item)
                    reactButton(item)
                    shareButton(item)
                    overflowMenu(item)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func replyField(_ item: StoryItem?) -> some View {
        let own = item?.isOwn == true
        let enabled = canReply && !own
        HStack(spacing: 8) {
            TextField(
                own ? "Your story" : (enabled ? "Send a reply…" : "Replies unavailable"),
                text: $replyDraft
            )
            .textFieldStyle(.plain)
            .focused($replyFocused)
            .submitLabel(.send)
            .onSubmit { if let item { sendReply(item) } }
            .disabled(!enabled)
            .foregroundStyle(.white)
            if enabled, !replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    if let item { sendReply(item) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .foregroundStyle(teal)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send reply")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .frame(maxWidth: .infinity)
        .modulaGlass(in: Capsule(), tint: teal.opacity(enabled ? 0.35 : 0.12), specular: true)
        .opacity(enabled || own ? 1 : 0.55)
        .accessibilityIdentifier("story.reply")
    }

    private static let quickEmoji = ["😂", "😮", "😍", "😢", "👏", "🔥", "🎉", "💯"]

    /// Quick reactions: shown on the story locally and sent to the author as a reply when replies are available.
    private func quickReactions(_ item: StoryItem) -> some View {
        HStack(spacing: 4) {
            // Round 14: your recent quick reactions lead the row.
            ForEach(reactionRowOrder ?? Self.quickEmoji, id: \.self) { emoji in
                Button {
                    let previousEmoji = LocalEmojiReactionStore.shared.emoji(for: "story:\(item.id)")
                    let previousReacted = reactedLocally
                    let generation = (quickReactionGenerations[item.id] ?? 0) + 1
                    quickReactionGenerations[item.id] = generation
                    LocalEmojiReactionStore.shared.set(emoji, for: "story:\(item.id)")
                    recentReactionsRaw = StoryQuickReactionOrder.recording(emoji, into: recentReactionsRaw)
                    reactedLocally = true
                    replyFocused = false
                    // Instagram-style: a quick reaction is also delivered to
                    // the author as a story reply. The burst is optimistic,
                    // but if neither write lands it is taken back and said
                    // out loud — the viewer never shows the store's
                    // actionError, so a silent failure looked like success.
                    Task {
                        var delivered = false
                        if app.stories.capabilities.react, !item.isOwn,
                           await app.stories.setReaction(itemID: item.id, emoji: emoji) {
                            delivered = true
                        }
                        if canReply, !item.isOwn, await app.stories.reply(to: item.id, text: emoji) {
                            delivered = true
                            if quickReactionGenerations[item.id] == generation {
                                showSentReceipt("Sent \(emoji)")
                            }
                        }
                        if !delivered, quickReactionGenerations[item.id] == generation {
                            LocalEmojiReactionStore.shared.set(previousEmoji, for: "story:\(item.id)")
                            if currentItem?.id == item.id {
                                reactedLocally = previousReacted
                                if burstEmoji == emoji { burstEmoji = nil }
                            }
                            app.navigation.flash("Couldn’t send that reaction", symbol: "exclamationmark.triangle")
                        }
                    }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6)) { burstEmoji = emoji }
                    HapticEngine.shared.play(.selection)
                    Task {
                        try? await Task.sleep(for: .seconds(1.1))
                        // Bug fix: a second quick reaction inside 1.1 s was cut short by the first one's timer.
                        guard burstEmoji == emoji else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { burstEmoji = nil }
                    }
                } label: {
                    Text(emoji).font(.system(size: 30)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(ModulaPressStyle(scale: 0.85, haptic: nil))
                .accessibilityLabel("React \(emoji)")
            }
        }
        .padding(.horizontal, 12)
        .onAppear {
            if reactionRowOrder == nil {
                reactionRowOrder = StoryQuickReactionOrder.ordered(Self.quickEmoji, recentRaw: recentReactionsRaw)
            }
        }
    }

    private func reactButton(_ item: StoryItem?) -> some View {
        ModulaGlassIconButton(
            title: reactedLocally ? "Liked" : "React",
            systemImage: reactedLocally ? "heart.fill" : "heart",
            size: 44,
            tint: reactedLocally ? teal : .white.opacity(0.16),
            foreground: .white,
            enabled: item != nil
        ) {
            guard let item, item.isOwn == false else {
                app.navigation.flash("That’s your story", symbol: "heart")
                return
            }
            guard app.stories.capabilities.react else {
                app.navigation.flash("Reactions aren’t available yet", symbol: "heart")
                return
            }
            reactedLocally.toggle()
            if !reduceMotion { HapticEngine.shared.play(.selection) }
            // `PUT/DELETE /v1/stories/items/:id/reaction`; roll back if the server refuses.
            let reacted = reactedLocally
            Task {
                if !(await app.stories.setReaction(itemID: item.id, emoji: reacted ? "❤️" : nil)) {
                    if currentItem?.id == item.id { reactedLocally = !reacted }
                    app.navigation.flash("Couldn’t react to this story", symbol: "exclamationmark.triangle")
                }
            }
        }
        .accessibilityIdentifier("story.react")
    }

    private func shareButton(_ item: StoryItem?) -> some View {
        ModulaGlassIconButton(
            title: "Share",
            systemImage: "square.and.arrow.up",
            size: 44,
            tint: .white.opacity(0.16),
            foreground: .white,
            enabled: item != nil
        ) {
            if let item { share(item) }
        }
        .accessibilityIdentifier("story.share")
    }

    @ViewBuilder
    private func overflowMenu(_ item: StoryItem?) -> some View {
        Menu {
            if let item {
                if item.isOwn {
                    if let viewers = item.viewerCount {
                        Text(viewers == 1 ? "1 view" : "\(viewers) views")
                    } else if app.stories.capabilities.viewers {
                        Text("Views aren’t loaded yet")
                    }
                    if app.stories.capabilities.viewers {
                        Button("Viewers", systemImage: "eye") {
                            engine.pause()
                            showsViewers = true
                        }
                    }
                    Button("Story insights", systemImage: "chart.bar") { showsInsights = true }
                    if app.stories.canEditStory(item) {
                        Button("Edit story", systemImage: "pencil") {
                            engine.pause()
                            showsEditSheet = true
                        }
                    }
                    Button("Copy link", systemImage: "link") { copyLink(item) }
                    if let media = item.media, media.url != nil, media.kind == .image || media.kind == .video {
                        Button("Save to Photos", systemImage: "arrow.down.to.line") { saveOwnStory(item) }
                    }
                    Button("Delete story", systemImage: "trash", role: .destructive) {
                        engine.pause()
                        confirmDelete = true
                    }
                } else {
                    if canReply {
                        Button("Reply in Messages", systemImage: "bubble.left") { reply(item) }
                    }
                    Button("Copy link", systemImage: "link") { copyLink(item) }
                    Button("Mute", systemImage: "speaker.slash") { confirmMute = true }
                    Button("Report", systemImage: "flag", role: .destructive) { confirmReport = true }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .modulaGlass(in: Circle(), tint: .white.opacity(0.16), specular: true)
        }
        .accessibilityLabel("More options")
        .accessibilityIdentifier("story.more")
    }

    @MainActor private func handle(_ event: StoryProgressEvent) {
        if event == .finished { app.navigation.close() }
        if event == .advanced { HapticEngine.shared.play(.selection) }
    }

    private func reply(_ item: StoryItem) {
        guard canReply else {
            app.navigation.flash("Replies aren’t available yet", symbol: "bubble.left")
            return
        }
        app.navigation.open(.messages(.new))
        app.navigation.flash("Reply in Messages", symbol: "bubble.left")
    }

    /// P8: an Add Yours sticker opens the composer with the prompt pre-filled.
    private func addYours(_ sticker: StorySticker) {
        app.stories.pendingAddYoursPrompt = sticker.question
        HapticEngine.shared.play(.selection)
        app.navigation.push(.stories(.create))
    }

    private func sendReply(_ item: StoryItem) {
        let text = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard canReply else {
            app.navigation.flash("Replies aren’t available yet", symbol: "bubble.left")
            return
        }
        replyDraft = ""
        replyFocused = false
        HapticEngine.shared.play(.selection)
        Task {
            if await app.stories.reply(to: item.id, text: text) {
                showSentReceipt("Sent to \(item.author.displayName)")
            } else {
                replyDraft = text
                app.navigation.flash("Couldn’t send reply", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func showSentReceipt(_ text: String) {
        HapticEngine.shared.play(.success)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { sentReceipt = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if sentReceipt == text { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { sentReceipt = nil } }
        }
    }

    /// Downloads your own story's original media and adds it to Photos (add-only access).
    private func saveOwnStory(_ item: StoryItem) {
        guard let media = item.media, let url = media.url else { return }
        let client = app.client
        let navigation = app.navigation
        navigation.flash("Saving…", symbol: "arrow.down.circle")
        Task { @MainActor in
            var saved = false
            if media.kind == .video {
                if let temp = try? await client.downloadMedia(from: url) {
                    let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
                    let destination = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                    try? FileManager.default.copyItem(at: temp, to: destination)
                    saved = await StoryVideoExporter.saveToPhotos(destination)
                    try? FileManager.default.removeItem(at: destination)
                }
            } else if let data = try? await client.mediaData(from: url) {
                saved = await ModulaPhotoLibrarySaver.save(data)
            }
            navigation.flash(saved ? "Saved to Photos" : "Couldn’t save to Photos", symbol: saved ? "photo.badge.checkmark" : "exclamationmark.triangle")
            HapticEngine.shared.play(saved ? .saveComplete : .failure)
        }
    }

    private func copyLink(_ item: StoryItem) {
        guard item.audience == .everyone else { share(item); return }
        UIPasteboard.general.url = ModulaShareLink.story(item.id)
        app.navigation.flash("Story link copied", symbol: "link")
        HapticEngine.shared.play(.confirmation)
    }

    private func share(_ item: StoryItem) {
        app.navigation.presented = .universalShare(.content(.init(
            kind: .story, title: "\(item.author.displayName)’s story",
            subtitle: item.text, url: ModulaShareLink.story(item.id),
            imageURL: item.media?.posterURL ?? (item.kind == .image ? item.media?.url : nil),
            access: item.audience.shareAccess)))
        if !reduceMotion { HapticEngine.shared.play(.selection) }
    }

    private func reportCurrent(category: String) {
        guard let item = currentItem else { return }
        Task {
            if await app.profile.report(
                profileID: item.author.id,
                category: category,
                details: "Story \(item.id)"
            ) {
                app.navigation.flash("Thanks, report sent", symbol: "flag")
            } else {
                app.navigation.flash("Couldn’t send report", symbol: "exclamationmark.triangle")
            }
        }
    }
}

enum StoryPrefetchPlan {
    /// The next `limit` photo stories after `index` (text and video items need no decode).
    static func upcomingImages(in items: [StoryItem], after index: Int, limit: Int = 2) -> [StoryItem] {
        guard index + 1 < items.count else { return [] }
        return Array(items[(index + 1)...].filter { $0.kind == .image && $0.media?.url != nil }.prefix(limit))
    }
}

enum StoryViewerGate {
    /// Tap zones are live once the item rendered, and also when its media failed:
    /// a broken image must not trap the viewer (previously only the small Previous/Next
    /// buttons worked). Videos keep explicit navigation until playback finishes.
    static func allowsTapNavigation(item: StoryItem?, loadedID: StoryID?, failedID: StoryID?) -> Bool {
        guard let item, item.kind != .video else { return false }
        return loadedID == item.id || failedID == item.id
    }
}

struct StoryProgressBar: View {
    let count: Int
    let index: Int
    let progress: Double

    var body: some View {
        HStack(spacing: count > 12 ? 2 : 3) {
            ForEach(0..<count, id: \.self) { idx in
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.32))
                        Capsule()
                            .fill(Color.white)
                            .frame(width: proxy.size.width * fill(for: idx))
                    }
                }
                .frame(height: 2.5)
            }
        }
        // Liquid Glass track instead of a shadow: the shadow re-rendered offscreen on every progress tick.
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .modulaGlass(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Story \(index + 1) of \(count)")
        .accessibilityIdentifier("story.progress")
    }

    private func fill(for idx: Int) -> CGFloat {
        if idx < index { return 1 }
        if idx > index { return 0 }
        return CGFloat(min(max(progress, 0), 1))
    }
}

// MARK: - Filters

struct StoryFilter: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let systemImage: String

    static let catalog: [StoryFilter] = [
        .init(id: "none", title: "Original", systemImage: "circle"),
        .init(id: "vivid", title: "Vivid", systemImage: "sun.max.fill"),
        .init(id: "warm", title: "Warm", systemImage: "flame.fill"),
        .init(id: "cool", title: "Cool", systemImage: "snowflake"),
        .init(id: "mono", title: "Mono", systemImage: "circle.lefthalf.filled"),
        .init(id: "fade", title: "Fade", systemImage: "cloud.fill"),
        .init(id: "noir", title: "Noir", systemImage: "moon.fill"),
        .init(id: "chrome", title: "Chrome", systemImage: "sparkles"),
        .init(id: "dramatic", title: "Drama", systemImage: "theatermasks.fill"),
        .init(id: "sepia", title: "Sepia", systemImage: "camera.filters"),
        .init(id: "bloom", title: "Bloom", systemImage: "sun.haze.fill"),
        .init(id: "vignette", title: "Vignette", systemImage: "circle.dashed"),
        .init(id: "instant", title: "Instant", systemImage: "camera.fill"),
        .init(id: "process", title: "Process", systemImage: "drop.fill"),
        .init(id: "tonal", title: "Tonal", systemImage: "circle.righthalf.filled"),
        .init(id: "transfer", title: "Retro", systemImage: "film.fill"),
    ] + PhotoFilterDialLook.allCases.map(\.storyFilter)
}

enum StoryFilterEngine {
    nonisolated(unsafe) private static let context = CIContext(options: [.useSoftwareRenderer: false])

    @MainActor
    static func apply(_ filter: StoryFilter, to image: UIImage, intensity: Double = 1) -> UIImage {
        applySync(filter.id, to: image, intensity: intensity)
    }

    /// Speed: renders the look on a background executor. A full-resolution (2160 px) Core Image render used to
    /// run on the main actor on every filter change / slider settle, and the ~20 live strip thumbnails were all
    /// rendered on main when a photo was picked (a visible hitch as the editor opened).
    static func applyAsync(_ filterID: String, to image: UIImage, intensity: Double = 1) async -> UIImage {
        guard filterID != "none", intensity > 0.01 else { return image }
        return await Task.detached(priority: .userInitiated) { applySync(filterID, to: image, intensity: intensity) }.value
    }

    /// Strip thumbnails for every look, rendered off the main actor in one pass.
    static func thumbnails(for thumb: UIImage, filterIDs: [String]) async -> [String: UIImage] {
        await Task.detached(priority: .utility) {
            var thumbs: [String: UIImage] = [:]
            thumbs.reserveCapacity(filterIDs.count)
            for id in filterIDs {
                if Task.isCancelled { break }
                thumbs[id] = applySync(id, to: thumb, intensity: 1)
            }
            return thumbs
        }.value
    }

    nonisolated static func applySync(_ filterID: String, to image: UIImage, intensity: Double = 1) -> UIImage {
        guard filterID != "none", intensity > 0.01, let cg = image.cgImage else { return image }
        let source = CIImage(cgImage: cg)
        var output = ciApply(filterID, to: source).cropped(to: source.extent)
        if intensity < 0.99 {
            output = source.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: output,
                kCIInputTimeKey: intensity,
            ]).cropped(to: source.extent)
        }
        guard let rendered = context.createCGImage(output, from: output.extent) else { return image }
        return UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Pure Core Image chain, shared by still filters and the live camera.
    nonisolated static func ciApply(_ filterID: String, to ci: CIImage) -> CIImage {
        guard filterID != "none" else { return ci }
        let output: CIImage?
        switch filterID {
        case "vivid":
            let f = CIFilter.colorControls()
            f.inputImage = ci
            f.saturation = 1.45
            f.contrast = 1.12
            output = f.outputImage
        case "warm":
            let f = CIFilter.temperatureAndTint()
            f.inputImage = ci
            f.neutral = CIVector(x: 6500, y: 0)
            f.targetNeutral = CIVector(x: 4500, y: 0)
            output = f.outputImage
        case "cool":
            let f = CIFilter.temperatureAndTint()
            f.inputImage = ci
            f.neutral = CIVector(x: 6500, y: 0)
            f.targetNeutral = CIVector(x: 9000, y: 0)
            output = f.outputImage
        case "mono":
            let f = CIFilter.photoEffectMono()
            f.inputImage = ci
            output = f.outputImage
        case "fade":
            let f = CIFilter.photoEffectFade()
            f.inputImage = ci
            output = f.outputImage
        case "noir":
            let f = CIFilter.photoEffectNoir()
            f.inputImage = ci
            output = f.outputImage
        case "chrome":
            let f = CIFilter.photoEffectChrome()
            f.inputImage = ci
            output = f.outputImage
        case "dramatic":
            let f = CIFilter.colorControls()
            f.inputImage = ci
            f.contrast = 1.35
            f.saturation = 0.85
            f.brightness = -0.03
            output = f.outputImage
        case "sepia":
            let f = CIFilter.sepiaTone()
            f.inputImage = ci
            f.intensity = 0.85
            output = f.outputImage
        case "bloom":
            let f = CIFilter.bloom()
            f.inputImage = ci
            f.radius = 12
            f.intensity = 0.7
            output = f.outputImage?.cropped(to: ci.extent)
        case "vignette":
            let f = CIFilter.vignette()
            f.inputImage = ci
            f.intensity = 1.2
            f.radius = 1.6
            output = f.outputImage
        case "instant":
            let f = CIFilter.photoEffectInstant()
            f.inputImage = ci
            output = f.outputImage
        case "process":
            let f = CIFilter.photoEffectProcess()
            f.inputImage = ci
            output = f.outputImage
        case "tonal":
            let f = CIFilter.photoEffectTonal()
            f.inputImage = ci
            output = f.outputImage
        case "transfer":
            let f = CIFilter.photoEffectTransfer()
            f.inputImage = ci
            output = f.outputImage
        case "bw":
            let f = CIFilter.photoEffectMono()
            f.inputImage = ci
            output = f.outputImage
        case "dreamy":
            let bloom = CIFilter.bloom()
            bloom.inputImage = ci
            bloom.radius = 10
            bloom.intensity = 0.55
            let glowed = (bloom.outputImage ?? ci).cropped(to: ci.extent)
            let color = CIFilter.colorControls()
            color.inputImage = glowed
            color.saturation = 0.78
            color.contrast = 0.9
            color.brightness = 0.05
            output = color.outputImage?.cropped(to: ci.extent)
        case "soft-light":
            output = softLight(ci)
        case "dither":
            let dither = CIFilter(name: "CIDither")
            dither?.setValue(ci, forKey: kCIInputImageKey)
            dither?.setValue(0.82, forKey: kCIInputIntensityKey)
            output = dither?.outputImage?.cropped(to: ci.extent)
        default:
            output = ci
        }
        return output ?? ci
    }

    /// Soft-light blend of a slightly warmed copy over the original, then a gentle lift.
    private static func softLight(_ ci: CIImage) -> CIImage {
        let warm = CIFilter.temperatureAndTint()
        warm.inputImage = ci
        warm.neutral = CIVector(x: 6500, y: 0)
        warm.targetNeutral = CIVector(x: 5600, y: 0)
        let warmed = (warm.outputImage ?? ci).cropped(to: ci.extent)
        let blend = CIFilter(name: "CISoftLightBlendMode")
        blend?.setValue(warmed, forKey: kCIInputImageKey)
        blend?.setValue(ci, forKey: kCIInputBackgroundImageKey)
        let blended = (blend?.outputImage ?? warmed).cropped(to: ci.extent)
        let color = CIFilter.colorControls()
        color.inputImage = blended
        color.contrast = 0.94
        color.brightness = 0.02
        color.saturation = 1.02
        return (color.outputImage ?? blended).cropped(to: ci.extent)
    }
}

/// Stackable photo effects layered on top of the chosen filter (each 0...1).
struct StoryFX: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case grain, vignette, glow, leak, blur, sharpen
        var id: Self { self }
        var title: String {
            switch self {
            case .grain: "Grain"
            case .vignette: "Vignette"
            case .glow: "Glow"
            case .leak: "Light leak"
            case .blur: "Blur back"
            case .sharpen: "Sharpen"
            }
        }
        var symbol: String {
            switch self {
            case .grain: "circle.grid.3x3.fill"
            case .vignette: "circle.dashed"
            case .glow: "sun.haze.fill"
            case .leak: "light.max"
            case .blur: "person.and.background.dotted"
            case .sharpen: "triangle.lefthalf.filled"
            }
        }
        var defaultAmount: Double {
            switch self {
            case .grain: 0.35
            case .vignette: 0.5
            case .glow: 0.45
            case .leak: 0.5
            case .blur: 0.6
            case .sharpen: 0.4
            }
        }
    }

    var values: [Kind: Double] = [:]
    subscript(_ kind: Kind) -> Double {
        get { values[kind] ?? 0 }
        set { values[kind] = min(max(newValue, 0), 1) }
    }
    var isIdentity: Bool { values.values.allSatisfy { $0 < 0.01 } }
}

extension StoryFilterEngine {
    nonisolated(unsafe) private static let fxContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Person mask for "Blur back", computed once per photo (segmentation is the slow step).
    @MainActor private static var maskCache: (image: UIImage, mask: UIImage)?

    /// Vision person segmentation (the slowest step of "Blur back"); safe on any executor.
    nonisolated static func segmentPerson(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let seg = CIFilter.personSegmentation()
        seg.inputImage = CIImage(cgImage: cg)
        seg.qualityLevel = 1
        guard let raw = seg.outputImage,
              let mask = fxContext.createCGImage(raw, from: raw.extent) else { return nil }
        return UIImage(cgImage: mask)
    }

    @MainActor
    private static func personMask(for source: UIImage?, fallback: UIImage) -> UIImage? {
        if let source, let cached = maskCache, cached.image === source { return cached.mask }
        guard let mask = segmentPerson(source ?? fallback) else { return nil }
        if let source { maskCache = (source, mask) }
        return mask
    }

    /// Same mask, but a cache miss segments on a background executor.
    @MainActor
    static func personMaskAsync(for source: UIImage?, fallback: UIImage) async -> UIImage? {
        if let source, let cached = maskCache, cached.image === source { return cached.mask }
        let input = source ?? fallback
        guard let mask = await Task.detached(priority: .userInitiated, operation: { segmentPerson(input) }).value else { return nil }
        if let source { maskCache = (source, mask) }
        return mask
    }

    @MainActor
    static func applyFX(_ fx: StoryFX, to image: UIImage, maskSource: UIImage? = nil) -> UIImage {
        guard !fx.isIdentity else { return image }
        let mask = fx[.blur] > 0.01 ? personMask(for: maskSource, fallback: image) : nil
        return applyFXSync(fx, to: image, mask: mask)
    }

    /// Speed: effects (blur back, glow, grain…) render on a background executor; only the mask cache lookup
    /// touches the main actor. Finishes the round-1 move of the filter render off main.
    @MainActor
    static func applyFXAsync(_ fx: StoryFX, to image: UIImage, maskSource: UIImage? = nil) async -> UIImage {
        guard !fx.isIdentity else { return image }
        let mask = fx[.blur] > 0.01 ? await personMaskAsync(for: maskSource, fallback: image) : nil
        return await Task.detached(priority: .userInitiated) { applyFXSync(fx, to: image, mask: mask) }.value
    }

    nonisolated static func applyFXSync(_ fx: StoryFX, to image: UIImage, mask maskImage: UIImage?) -> UIImage {
        guard !fx.isIdentity, let cg = image.cgImage else { return image }
        let source = CIImage(cgImage: cg)
        let extent = source.extent
        var out = source

        if fx[.blur] > 0.01 {
            if let maskCG = maskImage?.cgImage {
                let mask = CIImage(cgImage: maskCG)
                let scaled = mask.transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width, y: extent.height / mask.extent.height))
                let blurred = out.clampedToExtent().applyingGaussianBlur(sigma: 4 + 22 * fx[.blur]).cropped(to: extent)
                let blend = CIFilter.blendWithMask()
                blend.inputImage = out
                blend.backgroundImage = blurred
                blend.maskImage = scaled
                out = blend.outputImage?.cropped(to: extent) ?? out
            }
        }
        if fx[.sharpen] > 0.01 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = out
            f.sharpness = Float(fx[.sharpen] * 1.6)
            out = f.outputImage?.cropped(to: extent) ?? out
        }
        if fx[.glow] > 0.01 {
            let f = CIFilter.bloom()
            f.inputImage = out
            f.radius = Float(6 + 16 * fx[.glow])
            f.intensity = Float(fx[.glow] * 0.9)
            out = f.outputImage?.cropped(to: extent) ?? out
        }
        if fx[.leak] > 0.01 {
            let g = CIFilter.radialGradient()
            g.center = CGPoint(x: extent.minX + extent.width * 0.12, y: extent.maxY - extent.height * 0.08)
            g.radius0 = 0
            g.radius1 = Float(max(extent.width, extent.height) * 0.75)
            g.color0 = CIColor(red: 1, green: 0.5, blue: 0.22, alpha: CGFloat(0.85 * fx[.leak]))
            g.color1 = CIColor(red: 1, green: 0.2, blue: 0.4, alpha: 0)
            if let leak = g.outputImage?.cropped(to: extent) {
                let screen = CIFilter.screenBlendMode()
                screen.inputImage = leak
                screen.backgroundImage = out
                out = screen.outputImage?.cropped(to: extent) ?? out
            }
        }
        if fx[.vignette] > 0.01 {
            let f = CIFilter.vignette()
            f.inputImage = out
            f.intensity = Float(fx[.vignette] * 2)
            f.radius = 1.6
            out = f.outputImage?.cropped(to: extent) ?? out
        }
        if fx[.grain] > 0.01, let noise = CIFilter.randomGenerator().outputImage {
            let mono = CIFilter.colorControls()
            mono.inputImage = noise.cropped(to: extent)
            mono.saturation = 0
            mono.contrast = 1.1
            let grain = (mono.outputImage ?? noise).cropped(to: extent)
            let soft = CIFilter.softLightBlendMode()
            soft.inputImage = grain
            soft.backgroundImage = out
            if let grained = soft.outputImage?.cropped(to: extent) {
                out = out.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: grained,
                    kCIInputTimeKey: fx[.grain] * 0.8,
                ]).cropped(to: extent)
            }
        }
        guard let rendered = fxContext.createCGImage(out, from: extent) else { return image }
        return UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Create Story v2 — model

enum StoryTextStyle: String, CaseIterable, Identifiable, Sendable {
    case classic, strong, typewriter, serif, neon, outline, script, marker, chalk
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: "Classic"
        case .strong: "Strong"
        case .typewriter: "Type"
        case .serif: "Editor"
        case .neon: "Neon"
        case .outline: "Outline"
        case .script: "Script"
        case .marker: "Marker"
        case .chalk: "Chalk"
        }
    }
    /// Story-only display faces; app UI fonts are untouched.
    var font: Font {
        switch self {
        case .classic: .system(size: 30, weight: .bold, design: .rounded)
        case .strong: .system(size: 32, weight: .black, design: .default)
        case .typewriter: .system(size: 24, weight: .medium, design: .monospaced)
        case .serif: .system(size: 30, weight: .semibold, design: .serif)
        case .neon: .system(size: 30, weight: .heavy, design: .rounded)
        case .outline: .system(size: 32, weight: .black, design: .rounded)
        case .script: .custom("SnellRoundhand-Black", size: 36)
        case .marker: .custom("MarkerFelt-Wide", size: 30)
        case .chalk: .custom("ChalkboardSE-Bold", size: 28)
        }
    }
}

enum StoryTextBackground: String, CaseIterable, Sendable {
    case none, solid, soft, highlight, outline, neon
    var symbol: String {
        switch self {
        case .none: "character"
        case .solid: "character.textbox"
        case .soft: "square.fill.text.grid.1x2"
        case .highlight: "highlighter"
        case .outline: "square.dashed"
        case .neon: "lightbulb.max"
        }
    }
    var fillsWithColour: Bool { self == .solid || self == .highlight }
}

enum StoryTextAlign: String, CaseIterable, Sendable {
    case center, leading, trailing
    var text: TextAlignment {
        switch self {
        case .center: .center
        case .leading: .leading
        case .trailing: .trailing
        }
    }
    var symbol: String {
        switch self {
        case .center: "text.aligncenter"
        case .leading: "text.alignleft"
        case .trailing: "text.alignright"
        }
    }
}

struct StoryTextSpec: Equatable, Sendable {
    var text: String = ""
    var style: StoryTextStyle = .classic
    var colorHex: String = "#FFFFFF"
    var background: StoryTextBackground = .none
    var alignment: StoryTextAlign = .center
    var animation: StoryTextAnimation = .none
}

struct StoryLayer: Identifiable, Equatable {
    enum Content: Equatable {
        case emoji(String)
        case animated(String)
        case mascot(String)
        case sprout(String)
        case gif(URL)
        case text(StoryTextSpec)
        case location(String)
        case mention(String)
        case poll(question: String, a: String, b: String)
        case question(String)
        case countdown(title: String, date: Date)
        case slider(prompt: String, emoji: String)
        case quiz(question: String, options: [String])
        case time(Date)
        case addYours(String)
        case reply(String)
        /// Visual link sticker (baked into the image; not tappable for viewers yet).
        case link(String)
        /// Subject lifted from a photo; the bitmap lives in the composer's image map (keyed by layer id).
        case cutout

        var isInteractive: Bool {
            switch self {
            case .location, .mention, .link, .poll, .question, .countdown, .slider, .quiz, .addYours, .reply: true
            default: false
            }
        }

        /// P8: stickers that travel as data and render live in the viewer
        /// (poll/quiz/question/Add Yours) instead of being baked into the image.
        /// Music is item-level now, not a layer.
        var isLiveSticker: Bool {
            switch self {
            case .poll, .quiz, .question, .addYours: true
            default: false
            }
        }
    }
    let id: String
    var content: Content
    var x: CGFloat = 0.5
    var y: CGFloat = 0.42
    var scale: CGFloat = 1
    var rotation: Double = 0

    /// Tap routes beside drag / pinch / rotate, so a layer is never
    /// gesture-only. Steps match the gesture clamps exactly.
    mutating func centre() { x = 0.5; y = 0.5 }
    mutating func stepScale(_ factor: CGFloat) { scale = min(max(scale * factor, 0.3), 4) }
    mutating func straighten() { rotation = 0 }
}

enum StoryBrush: String, CaseIterable, Identifiable, Sendable {
    case pen, marker, neon, eraser
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .marker: "highlighter"
        case .neon: "wand.and.rays"
        case .eraser: "eraser"
        }
    }
}

struct StoryDrawStroke: Identifiable, Equatable, Sendable {
    let id: String
    var points: [CGPoint]
    var colorHex: String
    var width: CGFloat
    var brush: StoryBrush
}

struct StoryGradientBG: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let hexes: [String]
    var colors: [Color] { hexes.map { Color(hex: $0) } }
    static let catalog: [StoryGradientBG] = [
        .init(id: "sunset", title: "Sunset", hexes: ["#FF6B6B", "#FFD93D", "#FF8E53"]),
        .init(id: "ocean", title: "Ocean", hexes: ["#667EEA", "#764BA2"]),
        .init(id: "mint", title: "Mint", hexes: ["#11998E", "#38EF7D"]),
        .init(id: "candy", title: "Candy", hexes: ["#F093FB", "#F5576C"]),
        .init(id: "sky", title: "Sky", hexes: ["#4FACFE", "#00F2FE"]),
        .init(id: "aurora", title: "Aurora", hexes: ["#0F2027", "#2C5364", "#36D1DC"]),
        .init(id: "peach", title: "Peach", hexes: ["#FFECD2", "#FCB69F"]),
        .init(id: "noir", title: "Noir", hexes: ["#232526", "#414345"]),
        // Round 8: richer backgrounds (three-stop, same family as the chat / Board mesh palettes).
        .init(id: "lagoon", title: "Lagoon", hexes: ["#0BA5A4", "#5EE7DF", "#2F80ED"]),
        .init(id: "nebula", title: "Nebula", hexes: ["#2B1055", "#7597DE", "#C471F5"]),
        .init(id: "lava", title: "Lava Lamp", hexes: ["#F83600", "#FE8C00", "#F9D423"]),
        .init(id: "sorbet", title: "Sorbet", hexes: ["#FBC2EB", "#A6C1EE", "#FDE2C9"]),
        .init(id: "midnight", title: "Midnight", hexes: ["#0F0C29", "#302B63", "#24243E"]),
        .init(id: "citrus", title: "Citrus", hexes: ["#D4FC79", "#96E6A1", "#F6D365"]),
        .init(id: "holo", title: "Holo", hexes: ["#A1FFCE", "#FAFFD1", "#E0C3FC"]),
        // Solid colours
        .init(id: "solid.black", title: "Black", hexes: ["#000000", "#000000"]),
        .init(id: "solid.white", title: "White", hexes: ["#F7F7F7", "#F7F7F7"]),
        .init(id: "solid.red", title: "Red", hexes: ["#FF3B30", "#FF3B30"]),
        .init(id: "solid.orange", title: "Orange", hexes: ["#FF9500", "#FF9500"]),
        .init(id: "solid.yellow", title: "Yellow", hexes: ["#FFD60A", "#FFD60A"]),
        .init(id: "solid.green", title: "Green", hexes: ["#34C759", "#34C759"]),
        .init(id: "solid.blue", title: "Blue", hexes: ["#0A84FF", "#0A84FF"]),
        .init(id: "solid.purple", title: "Purple", hexes: ["#7656D6", "#7656D6"]),
        .init(id: "solid.pink", title: "Pink", hexes: ["#FF2D55", "#FF2D55"]),
    ]
}

enum StoryCollageLayout: String, CaseIterable, Identifiable, Sendable {
    case twoRows, twoColumns, threeRows, grid
    var id: String { rawValue }
    var slots: Int {
        switch self {
        case .twoRows, .twoColumns: 2
        case .threeRows: 3
        case .grid: 4
        }
    }
    var symbol: String {
        switch self {
        case .twoRows: "rectangle.split.1x2"
        case .twoColumns: "rectangle.split.2x1"
        case .threeRows: "rectangle.split.3x1"
        case .grid: "rectangle.split.2x2"
        }
    }
    var title: String {
        switch self {
        case .twoRows: "Stack"
        case .twoColumns: "Side by side"
        case .threeRows: "Triptych"
        case .grid: "Grid"
        }
    }
    func rects(in size: CGSize) -> [CGRect] {
        let w = size.width, h = size.height
        switch self {
        case .twoRows: return [CGRect(x: 0, y: 0, width: w, height: h / 2), CGRect(x: 0, y: h / 2, width: w, height: h / 2)]
        case .twoColumns: return [CGRect(x: 0, y: 0, width: w / 2, height: h), CGRect(x: w / 2, y: 0, width: w / 2, height: h)]
        case .threeRows: return (0..<3).map { CGRect(x: 0, y: h * CGFloat($0) / 3, width: w, height: h / 3) }
        case .grid: return [
            CGRect(x: 0, y: 0, width: w / 2, height: h / 2), CGRect(x: w / 2, y: 0, width: w / 2, height: h / 2),
            CGRect(x: 0, y: h / 2, width: w / 2, height: h / 2), CGRect(x: w / 2, y: h / 2, width: w / 2, height: h / 2),
        ]
        }
    }
}

/// An empty layout is a place to add photos, not a story: no
/// caption, audience or Share until a frame holds a photo.
enum StoryLayoutSharePolicy {
    static func isEmptyLayout(hasLayout: Bool, imageCount: Int) -> Bool {
        hasLayout && imageCount == 0
    }

    static func canShare(hasLayout: Bool, imageCount: Int, hasPrepared: Bool) -> Bool {
        if isEmptyLayout(hasLayout: hasLayout, imageCount: imageCount) { return false }
        return hasPrepared
    }
}

enum StoryMusicCatalog {
    static let tracks: [(title: String, artist: String)] = []
}

/// Speed: picked photos are decoded straight to the editor's working size with ImageIO, off the
/// main actor. `UIImage(data:)` + a thumbnail pass decoded the full original first (a 48 MP photo
/// is ~190 MB of pixels) on the main thread, which stalled the picker dismissal.
enum StoryPhotoDecoder {
    nonisolated static func decode(_ data: Data, maxPixel: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: maxPixel) ?? UIImage(data: data)
        }.value
    }
}

/// Decodes GIF data into an animated UIImage (frames capped for memory).
enum StoryGIFDecoder {
    static func animatedImage(from data: Data, maxFrames: Int = 48, maxPixel: CGFloat = 360) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return UIImage(data: data) }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return UIImage(data: data) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        var frames: [UIImage] = []
        var duration: Double = 0
        let step = max(1, count / maxFrames)
        for i in stride(from: 0, to: count, by: step) {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, i, options as CFDictionary) else { continue }
            frames.append(UIImage(cgImage: cg))
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.08
            duration += max(delay, 0.02) * Double(step)
        }
        guard !frames.isEmpty else { return UIImage(data: data) }
        return UIImage.animatedImage(with: frames, duration: duration)
    }
}

private struct StoryAnimatedImageView: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }
    func updateUIView(_ uiView: UIImageView, context: Context) {
        if uiView.image !== image { uiView.image = image }
        if image.images != nil, !uiView.isAnimating { uiView.startAnimating() }
    }
}

// MARK: - Create Story v2 — shared render views (edit stage + baking)

struct StoryBackgroundView: View {
    var image: UIImage?
    var gradient: StoryGradientBG?
    var collage: StoryCollageLayout?
    var collageImages: [UIImage] = []
    var showsPlaceholders = true
    /// Pinch/pan crop of the photo background (offset is a fraction of the canvas).
    var imageScale: CGFloat = 1
    var imageOffset: CGSize = .zero
    /// Editing only: an empty frame is itself the button that
    /// opens the photo picker. Nil when baking, so a published
    /// image never carries a control.
    var onEmptyCellTap: (() -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            if let collage {
                // While editing, cells sit below the Retake / close bar so controls never overlap a frame.
                let inset: CGFloat = showsPlaceholders ? 64 : 0
                let area = CGSize(width: geo.size.width, height: max(geo.size.height - inset, 1))
                ZStack(alignment: .topLeading) {
                    Color.black
                    ForEach(Array(collage.rects(in: area).enumerated().map { ($0.offset, $0.element.offsetBy(dx: 0, dy: inset)) }), id: \.0) { index, rect in
                        Group {
                            if index < collageImages.count {
                                Image(uiImage: collageImages[index])
                                    .resizable()
                                    .scaledToFill()
                            } else if showsPlaceholders {
                                Button { onEmptyCellTap?() } label: {
                                    ZStack {
                                        Color(white: 0.16)
                                        VStack(spacing: 8) {
                                            Image(systemName: "photo.badge.plus")
                                                .font(.system(size: 26, weight: .semibold))
                                            Text("Add photo")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .foregroundStyle(.white.opacity(0.88))
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.38), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(onEmptyCellTap == nil)
                                .accessibilityLabel("Add a photo to this frame")
                            } else {
                                Color(white: 0.1)
                            }
                        }
                        .frame(width: max(rect.width - 6, 1), height: max(rect.height - 6, 1))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .offset(x: rect.minX + 3, y: rect.minY + 3)
                    }
                }
            } else if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(imageScale)
                    .offset(x: imageOffset.width * geo.size.width, y: imageOffset.height * geo.size.height)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .background(Color.black)
                    .clipped()
            } else if let gradient {
                LinearGradient(colors: gradient.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                Color(white: 0.08)
            }
        }
    }
}

struct StoryDrawingCanvas: View {
    var strokes: [StoryDrawStroke]
    var body: some View {
        Canvas { context, size in
            for stroke in strokes {
                guard let first = stroke.points.first else { continue }
                var path = Path()
                path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                if stroke.points.count == 1 {
                    path.addLine(to: CGPoint(x: first.x * size.width + 0.1, y: first.y * size.height + 0.1))
                }
                for point in stroke.points.dropFirst() {
                    path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                }
                let colour = Color(hex: stroke.colorHex)
                switch stroke.brush {
                case .pen:
                    context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                case .marker:
                    context.stroke(path, with: .color(colour.opacity(0.5)), style: StrokeStyle(lineWidth: stroke.width * 2.6, lineCap: .square, lineJoin: .round))
                case .neon:
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: stroke.width * 1.4))
                        layer.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: stroke.width * 2.2, lineCap: .round, lineJoin: .round))
                    }
                    context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                    context.stroke(path, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: max(1, stroke.width * 0.35), lineCap: .round, lineJoin: .round))
                case .eraser:
                    var eraser = context
                    eraser.blendMode = .clear
                    eraser.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: stroke.width * 3, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A layer still loading shows a spinner only on the live canvas.
/// Baking -- the published image, a saved photo, a video overlay --
/// must never flatten a ProgressView into the file: an unloaded GIF
/// or cutout is omitted until its image exists, and a loaded GIF
/// bakes its first frame.
enum StoryLayerLoadingPolicy {
    static func showsSpinner(isBaking: Bool, hasImage: Bool) -> Bool {
        !isBaking && !hasImage
    }
}

struct StoryLayerView: View {
    let layer: StoryLayer
    var gif: UIImage?
    var isBaking = false
    var accent: Color = Color(hex: "#7656D6")
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch layer.content {
        case .emoji(let emoji):
            Text(emoji).font(.system(size: 72))
        case .animated(let raw):
            if let style = ModulaAnimatedSticker.Style(rawValue: raw) {
                ModulaAnimatedSticker(style: style, size: 120)
            }
        case .mascot(let raw):
            if let kind = ModulaMascotKind(rawValue: raw) {
                ModulaMascotSticker(kind: kind, size: 130)
            }
        case .sprout(let raw):
            if let item = SproutStickerPack.sticker(id: raw) {
                SproutStickerImage(assetName: item.assetName, size: 140)
            }
        case .gif:
            Group {
                if let gif {
                    if isBaking {
                        Image(uiImage: gif.images?.first ?? gif).resizable().scaledToFit()
                    } else {
                        StoryAnimatedImageView(image: gif)
                    }
                } else if StoryLayerLoadingPolicy.showsSpinner(isBaking: isBaking, hasImage: false) {
                    ProgressView().tint(.white)
                } else {
                    // Baking an unloaded GIF omits it; the frame
                    // below keeps the layer's place and size.
                    Color.clear
                }
            }
            .frame(width: 160, height: 160 * ((gif?.size.height ?? 160) / max(gif?.size.width ?? 160, 1)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .text(let spec):
            textView(spec)
                .modifier(StoryTextAnimationModifier(animation: spec.animation, enabled: !isBaking && !reduceMotion))
        case .location(let place):
            Label(place.uppercased(), systemImage: "mappin.and.ellipse")
                .font(.system(size: 17, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Color(hex: "#7656D6"), Color(hex: "#FF2D55")], startPoint: .leading, endPoint: .trailing))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        case .mention(let handle):
            let clean = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
            HStack(spacing: 7) {
                Image(systemName: "at")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(LinearGradient(colors: [Color(hex: "#FF9500"), Color(hex: "#FF2D55")], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                Text((clean.isEmpty ? "username" : clean).lowercased())
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color(hex: "#FF9500"), Color(hex: "#FF2D55")], startPoint: .leading, endPoint: .trailing))
                    .lineLimit(1)
            }
            .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
            .background(Color.white, in: Capsule())
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        case .link(let url):
            let host = URL(string: url.contains("://") ? url : "https://" + url)?.host() ?? url
            HStack(spacing: 7) {
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color(hex: "#0A84FF"), in: Circle())
                Text(host.isEmpty ? "Add link" : host.uppercased())
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(hex: "#0A84FF"))
                    .lineLimit(1)
            }
            .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
            .background(Color.white, in: Capsule())
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        case .poll(let question, let a, let b):
            VStack(spacing: 10) {
                Text(question)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
                VStack(spacing: 6) {
                    pollOption(a)
                    pollOption(b)
                }
                .padding(10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .frame(width: 230)
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        case .question(let prompt):
            VStack(spacing: 0) {
                Text(prompt)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [accent, Color(hex: "#FF2D55")], startPoint: .leading, endPoint: .trailing))
                Text("Type something…")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Color(white: 0.94))
            }
            .frame(width: 230)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        case .countdown(let title, let date):
            VStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(accent)
                Text(date, format: .dateTime.day().month(.abbreviated).hour().minute())
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.black)
                Label("Countdown", systemImage: "timer")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(minWidth: 200)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        case .slider, .quiz, .time, .addYours, .reply, .cutout:
            extraStickers
        }
    }

    @ViewBuilder
    private var extraStickers: some View {
        switch layer.content {
        case .cutout:
            if let gif {
                Image(uiImage: gif).resizable().scaledToFit()
                    .frame(width: 220, height: 220 * gif.size.height / max(gif.size.width, 1))
                    .shadow(color: .white, radius: 0, x: 2, y: 0)
                    .shadow(color: .white, radius: 0, x: -2, y: 0)
                    .shadow(color: .white, radius: 0, x: 0, y: 2)
                    .shadow(color: .white, radius: 0, x: 0, y: -2)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            } else if StoryLayerLoadingPolicy.showsSpinner(isBaking: isBaking, hasImage: false) {
                ProgressView().tint(.white)
            }
            // Baking an unloaded cutout omits it, spinner and all.
        case .slider(let prompt, let emoji):
            VStack(spacing: 12) {
                Text(prompt.isEmpty ? "How much?" : prompt)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.9)).frame(height: 8)
                    Capsule().fill(LinearGradient(colors: [accent, Color(hex: "#FF2D55")], startPoint: .leading, endPoint: .trailing)).frame(width: 90, height: 8)
                    Text(emoji).font(.system(size: 34)).offset(x: 72)
                }
                .frame(height: 40)
            }
            .padding(16)
            .frame(width: 240)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        case .quiz(let question, let options):
            VStack(spacing: 0) {
                Text(question.isEmpty ? "Quiz" : question)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [Color(hex: "#0A84FF"), accent], startPoint: .leading, endPoint: .trailing))
                VStack(spacing: 6) {
                    ForEach(Array(options.enumerated()), id: \.offset) { i, option in
                        HStack(spacing: 10) {
                            Text(["A", "B", "C", "D"][min(i, 3)])
                                .font(.system(size: 13, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Color(white: 0.55), in: Circle())
                            Text(option).font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color(white: 0.94), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(10)
            }
            .frame(width: 240)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        case .time(let date):
            VStack(spacing: 0) {
                Text(date, format: .dateTime.hour().minute())
                    .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                Text(date, format: .dateTime.weekday(.wide).day().month(.abbreviated))
                    .font(.system(size: 13, weight: .semibold))
                    .opacity(0.85)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
        case .addYours(let prompt):
            VStack(spacing: 6) {
                Label("ADD YOURS", systemImage: "camera.fill")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(accent)
                Text(prompt.isEmpty ? "Show me yours" : prompt)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                Text("Tap to join in")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(minWidth: 210)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        case .reply(let prompt):
            Label(prompt.isEmpty ? "Reply to my story" : prompt, systemImage: "arrowshape.turn.up.left.fill")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Color.white, in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        default:
            EmptyView()
        }
    }

    private func pollOption(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(Color(white: 0.94), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func textView(_ spec: StoryTextSpec) -> some View {
        let colour = Color(hex: spec.colorHex)
        let darkOnColour = StoryTextContrast.prefersDarkText(hex: spec.colorHex)
        let foreground: Color = spec.background.fillsWithColour ? (darkOnColour ? .black : .white) : colour
        let display = spec.text.isEmpty ? "Tap to type" : (spec.style == .strong ? spec.text.uppercased() : spec.text)
        return Text(display)
            .font(spec.style.font)
            .multilineTextAlignment(spec.alignment.text)
            .foregroundStyle(foreground)
            .shadow(color: spec.style == .neon ? colour.opacity(0.95) : .clear, radius: 10)
            .shadow(color: spec.style == .neon ? colour.opacity(0.6) : .clear, radius: 22)
            .shadow(color: spec.style == .outline ? .black : .clear, radius: 0, x: 1.5, y: 1.5)
            .shadow(color: spec.style == .outline ? .black : .clear, radius: 0, x: -1.5, y: -1.5)
            .shadow(color: spec.background == .none && spec.style != .neon && spec.style != .outline ? .black.opacity(0.35) : .clear, radius: 4, y: 1)
            .padding(.horizontal, spec.background == .none ? 4 : 12)
            .padding(.vertical, spec.background == .none ? 2 : 6)
            .background {
                switch spec.background {
                case .none: Color.clear
                case .solid: RoundedRectangle(cornerRadius: 10, style: .continuous).fill(colour)
                case .soft: RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.45))
                case .highlight:
                    // Marker-style swipe: tighter, slightly tilted, translucent.
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(colour.opacity(0.88))
                        .rotationEffect(.degrees(-1.2))
                        .padding(.vertical, 3)
                case .outline:
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(colour, lineWidth: 2.5)
                case .neon:
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.35))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(colour, lineWidth: 2))
                        .shadow(color: colour.opacity(0.9), radius: 8)
                        .shadow(color: colour.opacity(0.5), radius: 18)
                }
            }
            .frame(maxWidth: 300)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(spec.text.isEmpty ? 0.7 : 1)
    }
}

/// Everything that is flattened into the published JPEG (WYSIWYG with the edit canvas).
struct StoryBakeView: View {
    let size: CGSize
    var image: UIImage?
    var gradient: StoryGradientBG?
    var collage: StoryCollageLayout?
    var collageImages: [UIImage]
    var strokes: [StoryDrawStroke]
    var layers: [StoryLayer]
    var gifs: [String: UIImage]
    var accent: Color
    var imageScale: CGFloat = 1
    var imageOffset: CGSize = .zero

    var body: some View {
        ZStack {
            StoryBackgroundView(image: image, gradient: gradient, collage: collage, collageImages: collageImages, showsPlaceholders: false, imageScale: imageScale, imageOffset: imageOffset)
            StoryDrawingCanvas(strokes: strokes)
            ForEach(layers) { layer in
                StoryLayerView(layer: layer, gif: gifs[layer.id], isBaking: true, accent: accent)
                    .scaleEffect(layer.scale)
                    .rotationEffect(.degrees(layer.rotation))
                    .position(x: layer.x * size.width, y: layer.y * size.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

// MARK: - Create Story v2 — composer

@MainActor
struct StoryCreateView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var collagePickerItems: [PhotosPickerItem] = []
    @State private var showsCamera = true
    @State private var showsLibraryPicker = false
    @State private var showsCollagePicker = false
    @State private var sourceImage: UIImage?
    @State private var filteredPreview: UIImage?
    @State private var filterThumbs: [String: UIImage] = [:]
    @State private var prepared: PreparedImage?
    @State private var caption = ""
    @State private var busy = false
    @State private var draftMedia: CreationMedia?
    @State private var visibility = "public"
    @State private var published = false
    /// True once a restore attempt has finished (saveDraft waits for it, so a
    /// saved draft is never overwritten before it has been read). This is NOT
    /// "a draft was found" — see draftRestored.
    @State private var restored = false
    /// True only when restoreDraft actually loaded a saved draft. The create
    /// mode gate reads this, never restored: a launch with no saved draft
    /// must still apply the mode its entry point asked for.
    @State private var draftRestored = false
    @State private var draftID = "story-primary"
    @State private var filter = StoryFilter.catalog[0]
    @State private var videoURL: URL?
    @State private var toast: String?

    // v2 canvas state
    @State private var canvasSize = CGSize(width: 390, height: 693)
    @State private var gradientBG: StoryGradientBG?
    @State private var collageLayout: StoryCollageLayout?
    @State private var collageImages: [UIImage] = []
    @State private var layers: [StoryLayer] = []
    @State private var gifImages: [String: UIImage] = [:]
    @State private var strokes: [StoryDrawStroke] = []
    @State private var activeStroke: StoryDrawStroke?
    @State private var brush: StoryBrush = .pen
    @State private var drawColorHex = "#FFFFFF"
    @State private var drawWidth: CGFloat = 6
    @State private var tool: Tool?
    @State private var sheet: StorySheet?
    @State private var editingTextID: String?
    @State private var textSpec = StoryTextSpec()
    @FocusState private var textFocused: Bool
    @State private var draggingID: String?
    @State private var overTrash = false
    @State private var snapX = false
    @State private var snapY = false
    @State private var history: [StoryEditSnapshot] = []
    @State private var future: [StoryEditSnapshot] = []
    @State private var committed = StoryEditSnapshot()
    @State private var restoringHistory = false
    @State private var filterIntensity: Double = 1
    @State private var fx = StoryFX()
    @State private var fxTab = "filters"
    @State private var fxSelected: StoryFX.Kind = .grain
    @State private var railExpanded = false
    @State private var comparing = false
    @State private var filterToast: String?
    @State private var refilterTask: Task<Void, Never>?
    @State private var showsDrafts = false
    @State private var showsDraftsMenu = false
    @State private var dragBase: [String: CGPoint] = [:]
    @State private var scaleBase: [String: CGFloat] = [:]
    @State private var rotationBase: [String: Double] = [:]
    @State private var bakeTask: Task<Void, Never>?
    @State private var interactiveNoticeShown = false
    @State private var showsCloseFriends = false
    @State private var addYoursPrompt: String?
    /// P8: item-level music attached to this story (not a layer/sticker).
    @State private var musicTrack: StoryMusic?
    /// P8: poll/quiz close time, in hours (server window 5 min–7 days; default 24h).
    @State private var stickerDurationHours = 24
    @State private var bgScale: CGFloat = 1
    @State private var bgOffset: CGSize = .zero
    @State private var bgScaleBase: CGFloat?
    @State private var bgOffsetBase: CGSize?
    @State private var cutoutItems: [PhotosPickerItem] = []
    @State private var videoTime: Double = 0
    @State private var captions: [StoryCaption] = []
    @State private var captioning = false
    @State private var exporting = false

    // sticker sheet + forms
    @State private var gifQuery = ""
    @State private var gifs: [ModulaGif] = []
    @State private var gifStatus: String?
    @State private var formA = ""
    @State private var formB = ""
    @State private var formC = ""
    @State private var formDate = Date().addingTimeInterval(86_400)

    private static let canvasSpace = "story.canvas"
    private static let palette = ["#FFFFFF", "#000000", "#FF2D55", "#FF9500", "#FFD60A", "#30D158", "#64D2FF", "#0A84FF", "#BF5AF2", "#FF6FB5"]
    private static let emoji = ["😀", "😍", "🥹", "😂", "🔥", "✨", "🎉", "💜", "🦋", "🌟", "👑", "🐾", "😎", "🫶", "💫", "🎵", "🌈", "⚡", "🍓", "☕️", "🌙", "🌸", "🍕", "🏝️"]

    private enum Tool: String, CaseIterable, Identifiable {
        case draw, music, filters, layout
        var id: String { rawValue }
    }

    private enum StickerTab: String, CaseIterable, Identifiable {
        case emoji = "Emoji", animated = "Animated", mascot = "Mascots", gif = "GIFs"
        var id: String { rawValue }
    }

    private enum StorySheet: String, Identifiable {
        case stickers, location, mention, link, poll, question, countdown, slider, quiz, addYours, reply
        var id: String { rawValue }
        var title: String {
            switch self {
            case .stickers: "Stickers"
            case .location: "Location"
            case .mention: "Mention"
            case .link: "Link"
            case .poll: "Poll"
            case .question: "Question"
            case .countdown: "Countdown"
            case .slider: "Emoji slider"
            case .quiz: "Quiz"
            case .addYours: "Add Yours"
            case .reply: "Reply sticker"
            }
        }
    }

    private var availability: StoryComposerAvailability {
        StoryComposerAvailability.resolve(hasVideo: videoURL != nil, capabilities: app.stories.capabilities)
    }
    private var hasMedia: Bool { sourceImage != nil || videoURL != nil || gradientBG != nil || collageLayout != nil }
    private var isEmptyLayout: Bool {
        StoryLayoutSharePolicy.isEmptyLayout(hasLayout: collageLayout != nil, imageCount: collageImages.count)
    }
    private var canShare: Bool {
        StoryLayoutSharePolicy.canShare(hasLayout: collageLayout != nil, imageCount: collageImages.count, hasPrepared: prepared != nil)
    }
    private var accent: Color { app.appearance.liveAccent }
    private var spring: Animation { reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.3, dampingFraction: 0.84) }

    var body: some View {
        Group {
            if app.stories.capabilities.create {
                composer
            } else {
                ModulaEmptyState(
                    title: "Create story",
                    message: "Publishing stories isn’t available yet.",
                    symbol: "plus.circle"
                )
            }
        }
        .modulaCanvas()
        .navigationTitle("Create story")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        // The system back chevron was still drawn under our own close (X) — one control only.
        .navigationBarBackButtonHidden(true)
        .photosPicker(isPresented: $showsLibraryPicker, selection: $pickerItems, maxSelectionCount: 1, matching: .images)
        .photosPicker(isPresented: $showsCollagePicker, selection: $collagePickerItems, maxSelectionCount: (collageLayout ?? .grid).slots, matching: .images)
        .onChange(of: cutoutItems) { _, items in
            Task { await loadCutout(items) }
        }
        .onChange(of: pickerItems) { _, items in
            Task { await loadPicker(items) }
        }
        .onChange(of: collagePickerItems) { _, items in
            Task { await loadCollage(items) }
        }
        .task {
            // A-D1: consume the pending mode unconditionally, before anything
            // can skip it — a mode left pending would leak into a later
            // composer launch (including an Add Yours launch, which never
            // sets one). It is applied only when no draft was restored: the
            // draft's own state wins, and the text path would clear its media.
            let pendingMode = app.stories.takeCreateMode()
            let draftWasRestored = await restoreDraft()
            if let mode = StoryCreateLaunch.modeToApply(pendingMode: pendingMode, draftRestored: draftWasRestored) {
                switch mode {
                case .camera:
                    break
                case .text:
                    startTextStory()
                case .photo:
                    showsLibraryPicker = true
                }
            }
            // P8: a tapped Add Yours sticker lands here with its prompt.
            if let prompt = app.stories.takeAddYoursPrompt() {
                if hasMedia {
                    addLayer(.addYours(prompt))
                } else {
                    addYoursPrompt = prompt
                }
            }
            #if DEBUG
            await injectUITestPhotoIfRequested()
            #endif
        }
        .onChange(of: caption) { _, _ in saveDraft() }
        .onChange(of: visibility) { _, _ in saveDraft() }
        .onChange(of: filter) { _, _ in filterIntensity = 1; refilter() }
        .onChange(of: filterIntensity) { _, _ in refilter() }
        .onChange(of: fx) { _, _ in refilter() }
        .sheet(isPresented: $showsDrafts) {
            Group {
                // Shared-sheet step 4b: a media gallery, so .full.
                ModulaSheet(sizing: .full) {
                    StoryDraftsGallery(currentID: draftID) { id in
                        showsDrafts = false
                        openDraft(id)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsCloseFriends) {
            Group {
                ModulaSheet(sizing: .form) {
                    CloseFriendsSheet()
                }
            }
            .modulaSheetStyle()
        }
        .onDisappear {
            bakeTask?.cancel()
            if !published { saveDraft(); app.drafts.flush() }
        }
        .overlay(alignment: .bottom) {
            if let message = toast ?? app.stories.actionError ?? app.drafts.saveError {
                ModulaErrorBanner(message: message, identifier: "story.create.error") {
                    toast = nil
                    app.stories.setActionError(nil)
                }
            }
        }
        .sheet(item: $sheet) { item in
            Group {
                // Shared-sheet step 4b: the fixed .height(340/240) detents
                // go. The form sheets are plain VStacks, so they measure
                // truly (.content()); the stickers sheet holds a 420 pt
                // media panel, so it is scrollable (.form).
                ModulaSheet(sizing: item == .stickers ? .form : .content(),
                            contentScrolls: item == .stickers) {
                    sheetContent(item)
                        .presentationContentInteraction(.resizes)
                        .modulaGlassPresentation(fallback: .ultraThinMaterial)
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("story.create")
        .accessibilityValue(RouteSerializer.serialize(.stories(.create)))
    }

    private var composer: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            if showsCamera || !hasMedia {
                captureStage
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
            } else {
                editStage
                    .transition(reduceMotion ? .opacity : .scale(scale: 1.02).combined(with: .opacity))
            }

            if editingTextID == nil {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if hasMedia && !showsCamera, let tool {
                        toolChrome(tool)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    bottomBar
                }
                .opacity(draggingID == nil ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: draggingID == nil)
            }

            if editingTextID != nil {
                textEditorOverlay
                    .transition(.opacity)
            }
        }
        .animation(spring, value: showsCamera)
        .animation(spring, value: hasMedia)
        .animation(spring, value: tool)
        .animation(spring, value: editingTextID)
    }

    // MARK: Capture

    private var captureStage: some View {
        StoryCaptureStage(
            // Recording is always local; publishing video still depends on the backend capability.
            canVideo: true,
            libraryItems: $pickerItems,
            onPhoto: { image in Task { await accept(image: image) } },
            onVideo: { url in
                do {
                    videoURL = url
                    captions = []
                    sourceImage = nil
                    filteredPreview = nil
                    prepared = nil
                    gradientBG = nil
                    collageLayout = nil
                    // Music and any photo tool left open do not travel
                    // into a local video.
                    musicTrack = nil
                    tool = nil
                    showsCamera = false
                    HapticEngine.shared.play(.success)
                    app.navigation.flash("Video stories can’t be shared yet — edit it here, then save to Photos", symbol: "video")
                }
            },
            onText: { startTextStory() },
            onLayout: {
                withAnimation(spring) {
                    clearMedia()
                    collageLayout = .grid
                    showsCamera = false
                    tool = .layout
                }
                HapticEngine.shared.play(.selection)
            },
            onClose: {
                if hasMedia {
                    withAnimation(spring) { showsCamera = false }
                } else {
                    app.navigation.close()
                }
            }
        )
        .disabled(busy)
    }

    private func captureChip(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, ModulaSpacing.md)
            .frame(height: ModulaLayout.minimumTouch)
            .modulaGlass(in: Capsule(), interactive: false)
    }

    // MARK: Edit stage

    private var editStage: some View {
        GeometryReader { geo in
            ZStack {
                if let videoURL {
                    StoryLoopingVideo(url: videoURL) { videoTime = $0 }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .overlay {
                            if let line = captions.first(where: { videoTime >= $0.start && videoTime <= $0.end }) {
                                StoryCaptionPill(text: line.text)
                                    .position(x: geo.size.width / 2, y: geo.size.height * 0.8)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay {
                            if exporting || captioning {
                                ProgressView(captioning ? "Captioning…" : "Exporting…")
                                    .tint(.white).foregroundStyle(.white)
                                    .padding(18)
                                    .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }
                } else {
                    StoryBackgroundView(
                        image: comparing ? sourceImage : (filteredPreview ?? sourceImage),
                        gradient: gradientBG,
                        collage: collageLayout,
                        collageImages: collageImages,
                        imageScale: bgScale,
                        imageOffset: bgOffset,
                        onEmptyCellTap: { showsCollagePicker = true }
                    )
                    .gesture(backgroundCropGesture(in: geo.size), including: sourceImage != nil && collageLayout == nil && tool != .draw ? .all : .none)
                    .onTapGesture {
                        if gradientBG != nil, collageLayout == nil, tool != .draw { beginText() }
                    }
                }

                StoryDrawingCanvas(strokes: strokes + (activeStroke.map { [$0] } ?? []))

                ForEach(layers) { layer in
                    StoryLayerView(layer: layer, gif: gifImages[layer.id], accent: accent)
                        .scaleEffect(layer.scale * (draggingID == layer.id && overTrash ? 0.45 : 1))
                        .rotationEffect(.degrees(layer.rotation))
                        .opacity(editingTextID == layer.id ? 0 : (draggingID == layer.id && overTrash ? 0.6 : 1))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if case .text(let spec) = layer.content {
                                editingTextID = layer.id
                                textSpec = spec
                                HapticEngine.shared.play(.selection)
                            }
                        }
                        .contextMenu {
                            Button("Bring to Front", systemImage: "square.3.layers.3d.top.filled") { moveLayer(layer.id, .front) }
                            Button("Bring Forward", systemImage: "square.2.layers.3d.top.filled") { moveLayer(layer.id, .forward) }
                            Button("Send Backward", systemImage: "square.2.layers.3d.bottom.filled") { moveLayer(layer.id, .backward) }
                            Button("Send to Back", systemImage: "square.3.layers.3d.bottom.filled") { moveLayer(layer.id, .back) }
                            Divider()
                            Button("Centre", systemImage: "dot.scope") { adjustLayer(layer.id) { $0.centre() } }
                            Button("Make Larger", systemImage: "plus.magnifyingglass") { adjustLayer(layer.id) { $0.stepScale(1.25) } }
                            Button("Make Smaller", systemImage: "minus.magnifyingglass") { adjustLayer(layer.id) { $0.stepScale(0.8) } }
                            Button("Straighten", systemImage: "level") { adjustLayer(layer.id) { $0.straighten() } }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                withAnimation(spring) { layers.removeAll { $0.id == layer.id }; gifImages[layer.id] = nil }
                                scheduleBake()
                            }
                        }
                        .gesture(layerGesture(layer.id))
                        .position(x: layer.x * geo.size.width, y: layer.y * geo.size.height)
                        .allowsHitTesting(tool != .draw && editingTextID == nil)
                        .animation(.snappy(duration: 0.18), value: overTrash)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }

                if draggingID != nil {
                    StorySnapGuides(vertical: snapX, horizontal: snapY)
                        .allowsHitTesting(false)
                }

                if tool == .draw {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(drawGesture(in: geo.size))
                }

                if draggingID != nil {
                    trashZone
                        .position(x: geo.size.width / 2, y: geo.size.height - 110)
                        .transition(.scale.combined(with: .opacity))
                }

                if editingTextID == nil && draggingID == nil {
                    // Soft scrims keep chrome legible over bright photos.
                    LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 140)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                    LinearGradient(colors: [.clear, .black.opacity(0.38)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 170)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .allowsHitTesting(false)
                    editTopBar
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    if tool == nil || tool == .draw {
                        toolRail
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(.top, 64)
                            .padding(.trailing, 10)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                if let filterToast {
                    Text(filterToast)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .id(filterToast)
                }
            }
            .coordinateSpace(name: Self.canvasSpace)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, size in canvasSize = size }
        }
        .animation(spring, value: layers.count)
        .animation(.snappy(duration: 0.2), value: draggingID)
    }

    private var trashZone: some View {
        Image(systemName: "trash")
            .font(.system(size: overTrash ? 24 : 20, weight: .semibold))
            .foregroundStyle(overTrash ? Color.white : Color.white.opacity(0.9))
            .frame(width: overTrash ? 70 : 56, height: overTrash ? 70 : 56)
            .background(overTrash ? Color.red.opacity(0.9) : Color.black.opacity(0.45), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1.5))
            .animation(.snappy(duration: 0.18), value: overTrash)
            .accessibilityLabel("Drop here to delete")
    }

    private var editTopBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(spring) {
                    clearMedia()
                    showsCamera = true
                }
                HapticEngine.shared.play(.selection)
            } label: {
                Label(isEmptyLayout ? "Camera" : "Retake", systemImage: "chevron.backward")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .modulaGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("story.create.retake")
            if !isEmptyLayout {
            Button {
                showsDraftsMenu = true
                HapticEngine.shared.play(.selection)
            } label: {
                Image(systemName: "square.stack")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Drafts")
            .popover(isPresented: $showsDraftsMenu, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                draftsMenuContent
            }
            .presentationCompactAdaptation(.popover)
            }
            if bgScale != 1 || bgOffset != .zero {
                Button {
                    withAnimation(spring) { bgScale = 1; bgOffset = .zero }
                    scheduleBake()
                    HapticEngine.shared.play(.selection)
                } label: {
                    Label("Reset crop", systemImage: "crop")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .modulaGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if !isEmptyLayout {
            ModulaGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    Button { undo() } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(history.isEmpty)
                    .opacity(history.isEmpty ? 0.4 : 1)
                    .accessibilityLabel("Undo")
                    Button { redo() } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(future.isEmpty)
                    .opacity(future.isEmpty ? 0.4 : 1)
                    .accessibilityLabel("Redo")
                }
            }
            }
            Button {
                app.navigation.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    /// Drafts menu shown as a popover anchored below the top bar (not a
    /// native Menu, whose sheet-style presentation covered undo/redo).
    private var draftsMenuContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showsDraftsMenu = false
                startNewDraft()
            } label: {
                Label("New story", systemImage: "plus")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
            Divider()
            Button {
                showsDraftsMenu = false
                showsDrafts = true
            } label: {
                Label("Drafts (\(app.drafts.stories.count))", systemImage: "square.stack")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
        }
        .frame(width: 220)
    }

    /// Four primary tools, the rest behind "More" so the canvas isn't crowded.
    private var toolRail: some View {
        VStack(alignment: .trailing, spacing: 8) {
            railButton("textformat", label: "Text", active: false) { beginText() }
            railButton("face.smiling", label: "Stickers", active: false) { sheet = .stickers }
            railButton("camera.filters", label: "Effects", active: tool == .filters) { toggle(.filters) }
            railButton("scribble.variable", label: "Draw", active: tool == .draw) { toggle(.draw) }
            if railExpanded {
                Group {
                    if availability.showsMusic {
                        railButton("music.note", label: "Music", active: tool == .music) { toggle(.music) }
                    }
                    railButton("list.bullet", label: "Poll", active: sheet == .poll) {
                        noticeInteractive(for: .poll)
                        sheet = .poll
                    }
                    railButton("questionmark", label: "Question", active: sheet == .question) {
                        noticeInteractive(for: .question)
                        sheet = .question
                    }
                    railButton("rectangle.split.2x2", label: "Layout", active: tool == .layout) {
                        if collageLayout == nil {
                            withAnimation(spring) {
                                if let image = sourceImage { collageImages = [image] }
                                collageLayout = .twoRows
                                gradientBG = nil
                            }
                            scheduleBake()
                        }
                        toggle(.layout)
                    }
                    if videoURL != nil {
                        railButton("captions.bubble", label: captions.isEmpty ? "Captions" : "Captions on", active: !captions.isEmpty) {
                            if captions.isEmpty { Task { await makeCaptions() } } else { withAnimation(spring) { captions = [] } }
                        }
                    }
                    railButton("arrow.down.to.line", label: "Save", active: false) {
                        Task { await saveToPhotos() }
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.8, anchor: .topTrailing)))
            }
            Button {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { railExpanded.toggle() }
                HapticEngine.shared.play(.selection)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .rotationEffect(.degrees(railExpanded ? 180 : 0))
                    .frame(width: 44, height: 44)
                    .modulaGlass(in: Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
            .accessibilityLabel(railExpanded ? "Fewer tools" : "More tools")
            .accessibilityIdentifier("story.rail.more")
        }
    }

    private func railButton(_ symbol: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 8) {
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 3, y: 1)
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(active ? Color.black : Color.white)
                    .frame(width: 44, height: 44)
                    .background { if active { Circle().fill(.white) } }
                    .modulaGlass(in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func backgroundCropGesture(in size: CGSize) -> some Gesture {
        let pinch = MagnifyGesture()
            .onChanged { value in
                if bgScaleBase == nil { bgScaleBase = bgScale }
                bgScale = min(max((bgScaleBase ?? 1) * value.magnification, 1), 4)
            }
            .onEnded { _ in bgScaleBase = nil; scheduleBake() }
        let pan = DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard bgScale > 1.01 else { return }
                if bgOffsetBase == nil { bgOffsetBase = bgOffset }
                let base = bgOffsetBase ?? .zero
                let limit = (bgScale - 1) / 2
                bgOffset = CGSize(
                    width: min(max(base.width + value.translation.width / max(size.width, 1), -limit), limit),
                    height: min(max(base.height + value.translation.height / max(size.height, 1), -limit), limit)
                )
            }
            .onEnded { value in
                bgOffsetBase = nil
                if bgScale <= 1.01, tool == nil || tool == .filters,
                   abs(value.translation.width) > 60, abs(value.translation.width) > abs(value.translation.height) * 1.6 {
                    stepFilter(value.translation.width < 0 ? 1 : -1)
                    return
                }
                scheduleBake()
            }
        return pinch.simultaneously(with: pan)
    }

    private func adjustLayer(_ id: String, _ change: (inout StoryLayer) -> Void) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(spring) { change(&layers[index]) }
        HapticEngine.shared.play(.selection)
        scheduleBake()
    }

    private func toggle(_ next: Tool) {
        withAnimation(spring) { tool = tool == next ? nil : next }
    }

    // MARK: Gestures

    private func layerGesture(_ id: String) -> some Gesture {
        let drag = DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.canvasSpace))
            .onChanged { value in
                guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
                if dragBase[id] == nil {
                    dragBase[id] = CGPoint(x: layers[i].x, y: layers[i].y)
                    draggingID = id
                    HapticEngine.shared.play(.lightImpact)
                }
                let base = dragBase[id] ?? .zero
                let w = max(canvasSize.width, 1), h = max(canvasSize.height, 1)
                var nx = min(max(base.x + value.translation.width / w, 0.02), 0.98)
                var ny = min(max(base.y + value.translation.height / h, 0.02), 0.98)
                // Snap to the centre lines (≈10pt magnet) with a tick on entry.
                let sx = abs(nx - 0.5) * w < 10, sy = abs(ny - 0.5) * h < 10
                if sx { nx = 0.5 }
                if sy { ny = 0.5 }
                if sx != snapX || sy != snapY {
                    if (sx && !snapX) || (sy && !snapY) { HapticEngine.shared.play(.selection) }
                    snapX = sx; snapY = sy
                }
                layers[i].x = nx
                layers[i].y = ny
                let over = isOverTrash(value.location)
                if over != overTrash {
                    overTrash = over
                    HapticEngine.shared.play(.dragThreshold)
                }
            }
            .onEnded { value in
                dragBase[id] = nil
                if isOverTrash(value.location) {
                    withAnimation(spring) {
                        layers.removeAll { $0.id == id }
                        gifImages[id] = nil
                    }
                    HapticEngine.shared.play(.drop)
                }
                draggingID = nil
                overTrash = false
                snapX = false; snapY = false
                scheduleBake()
            }
        let pinch = MagnifyGesture()
            .onChanged { value in
                guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
                if scaleBase[id] == nil { scaleBase[id] = layers[i].scale }
                layers[i].scale = min(max((scaleBase[id] ?? 1) * value.magnification, 0.3), 4)
            }
            .onEnded { _ in scaleBase[id] = nil; scheduleBake() }
        let rotate = RotateGesture()
            .onChanged { value in
                guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
                if rotationBase[id] == nil { rotationBase[id] = layers[i].rotation }
                layers[i].rotation = (rotationBase[id] ?? 0) + value.rotation.degrees
            }
            .onEnded { _ in rotationBase[id] = nil; scheduleBake() }
        return drag.simultaneously(with: pinch.simultaneously(with: rotate))
    }

    private func isOverTrash(_ location: CGPoint) -> Bool {
        let centre = CGPoint(x: canvasSize.width / 2, y: canvasSize.height - 110)
        return hypot(location.x - centre.x, location.y - centre.y) < 64
    }

    private func drawGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let point = CGPoint(
                    x: min(max(value.location.x / max(size.width, 1), 0), 1),
                    y: min(max(value.location.y / max(size.height, 1), 0), 1)
                )
                if activeStroke == nil {
                    activeStroke = StoryDrawStroke(id: UUID().uuidString, points: [point], colorHex: drawColorHex, width: drawWidth, brush: brush)
                } else if let last = activeStroke?.points.last,
                          hypot((point.x - last.x) * size.width, (point.y - last.y) * size.height) > 1.5 {
                    activeStroke?.points.append(point)
                }
            }
            .onEnded { _ in
                if let stroke = activeStroke {
                    strokes.append(stroke)
                    scheduleBake()
                }
                activeStroke = nil
            }
    }

    // MARK: Text editor

    private var textEditorOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { commitText() }

            VStack(spacing: 14) {
                HStack {
                    Button {
                        textSpec.alignment = next(textSpec.alignment)
                        HapticEngine.shared.play(.selection)
                    } label: { editorIcon(textSpec.alignment.symbol) }
                    .accessibilityLabel("Alignment")
                    Button {
                        textSpec.background = next(textSpec.background)
                        HapticEngine.shared.play(.selection)
                    } label: { editorIcon(textSpec.background.symbol) }
                    .accessibilityLabel("Text background")
                    Button {
                        textSpec.animation = next(textSpec.animation)
                        HapticEngine.shared.play(.selection)
                    } label: { editorIcon(textSpec.animation.symbol) }
                    .accessibilityLabel("Text animation: \(textSpec.animation.title)")
                    if textSpec.animation != .none {
                        Text(textSpec.animation.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.modulaOnPrimary)
                    }
                    Spacer()
                    Button("Done") { commitText() }
                        .font(.headline)
                        .foregroundStyle(Color.modulaOnPrimary)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .modulaPrimaryCTA()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)

                Spacer(minLength: 0)

                TextField("Start typing…", text: $textSpec.text, axis: .vertical)
                    .font(textSpec.style.font)
                    .multilineTextAlignment(textSpec.alignment.text)
                    .foregroundStyle(textSpec.background == .solid ? (StoryTextContrast.prefersDarkText(hex: textSpec.colorHex) ? Color.black : .white) : Color(hex: textSpec.colorHex))
                    .tint(Color(hex: textSpec.colorHex))
                    .lineLimit(1...6)
                    .focused($textFocused)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background {
                        if textSpec.background == .solid {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: textSpec.colorHex))
                        }
                    }
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                    .padding(.horizontal, 24)

                Spacer(minLength: 0)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StoryTextStyle.allCases) { style in
                            Button {
                                textSpec.style = style
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Text(style.title)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(textSpec.style == style ? Color.black : Color.white)
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .background(textSpec.style == style ? Color.white : Color.white.opacity(0.16), in: Capsule())
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .modulaHorizontalRail()
                colourRow(selection: textSpec.colorHex) { textSpec.colorHex = $0 }
            }
            .padding(.vertical, 14)
        }
        .onAppear { textFocused = true }
    }

    private func editorIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(Color.white.opacity(0.16), in: Circle())
            .contentTransition(.symbolEffect(.replace))
    }

    private func next<T: CaseIterable & Equatable>(_ value: T) -> T {
        let all = Array(T.allCases)
        let i = all.firstIndex(of: value) ?? 0
        return all[(i + 1) % all.count]
    }

    private func colourRow(selection: String, onPick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // System colour picker includes an eyedropper to sample colours from the image.
                ColorPicker("Pick colour", selection: Binding(
                    get: { Color(hex: selection) },
                    set: { onPick(storyHexString($0)) }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 30, height: 30)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                .accessibilityLabel("Custom colour or eyedropper")
                ForEach(Self.palette, id: \.self) { hex in
                    Button {
                        onPick(hex)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(.white, lineWidth: selection == hex ? 3 : 1.2))
                            .scaleEffect(selection == hex ? 1.12 : 1)
                            .animation(.snappy(duration: 0.18), value: selection)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Colour \(hex)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .modulaHorizontalRail()
    }

    private func beginText() {
        let layer = StoryLayer(id: UUID().uuidString, content: .text(StoryTextSpec(colorHex: textSpec.colorHex)), x: 0.5, y: 0.4)
        textSpec = StoryTextSpec(style: textSpec.style, colorHex: textSpec.colorHex, background: textSpec.background, alignment: textSpec.alignment, animation: textSpec.animation)
        withAnimation(spring) {
            layers.append(layer)
            editingTextID = layer.id
        }
    }

    private func commitText() {
        guard let id = editingTextID else { return }
        let trimmed = textSpec.text.trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation(spring) {
            if let i = layers.firstIndex(where: { $0.id == id }) {
                if trimmed.isEmpty {
                    layers.remove(at: i)
                } else {
                    var spec = textSpec
                    spec.text = trimmed
                    layers[i].content = .text(spec)
                }
            }
            editingTextID = nil
        }
        textFocused = false
        scheduleBake()
    }

    /// Light backdrops (Peach, White, Yellow…) get dark text and vice versa, but only while the
    /// text is still the default black/white: a colour the user picked is never overridden.
    private func autoContrastText(on bg: StoryGradientBG) {
        let darkVotes = bg.hexes.filter { StoryTextContrast.prefersDarkText(hex: $0) }.count
        let wanted = darkVotes * 2 > bg.hexes.count ? "#111111" : "#FFFFFF"
        let defaults: Set<String> = ["#FFFFFF", "#111111", "#000000"]
        if defaults.contains(textSpec.colorHex.uppercased()) { textSpec.colorHex = wanted }
        for i in layers.indices {
            if case .text(var spec) = layers[i].content, defaults.contains(spec.colorHex.uppercased()), spec.colorHex != wanted {
                spec.colorHex = wanted
                layers[i].content = .text(spec)
            }
        }
    }

    private func startTextStory() {
        withAnimation(spring) {
            clearMedia()
            gradientBG = StoryGradientBG.catalog.randomElement() ?? StoryGradientBG.catalog[0]
            showsCamera = false
            tool = .filters
        }
        if let gradientBG { autoContrastText(on: gradientBG) }
        HapticEngine.shared.play(.selection)
        beginText()
    }

    // MARK: Tool chrome

    @ViewBuilder
    private func toolChrome(_ tool: Tool) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text(toolTitle(tool)).font(.headline).foregroundStyle(.white)
                Spacer()
                Button {
                    withAnimation(spring) { self.tool = nil }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Text("Done").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(height: 34)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                .accessibilityIdentifier("story.tool.done")
            }
            .padding(.horizontal, 18)
            switch tool {
            case .draw: drawChrome
            case .music: musicChrome
            case .filters: filtersChrome
            case .layout: layoutChrome
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private func toolTitle(_ tool: Tool) -> String {
        switch tool {
        case .draw: "Draw"
        case .music: "Music"
        case .filters: sourceImage != nil && collageLayout == nil ? "Filters & Effects" : "Background"
        case .layout: "Layout"
        }
    }

    private var drawChrome: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(StoryBrush.allCases) { item in
                    Button {
                        brush = item
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .labelStyle(.iconOnly)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(brush == item ? Color.black : Color.white)
                            .frame(width: 44, height: 44)
                            .background(brush == item ? Color.white : Color.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    .accessibilityLabel(item.title)
                }
                Slider(value: $drawWidth, in: 2...22)
                    .tint(.white)
                    .accessibilityLabel("Brush width")
                Button {
                    if !strokes.isEmpty { strokes.removeLast(); scheduleBake() }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                .disabled(strokes.isEmpty)
                .opacity(strokes.isEmpty ? 0.4 : 1)
                .accessibilityLabel("Undo stroke")
            }
            .padding(.horizontal, 16)
            if brush != .eraser {
                colourRow(selection: drawColorHex) { drawColorHex = $0 }
            }
        }
    }

    /// P8: music is attached at the item level (not a sticker layer). Picking a
    /// track sets it; picking it again (or the X) clears it. The track rides in
    /// the create body as an item-level reference.
    private var musicChrome: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let track = musicTrack {
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.caption.weight(.bold)).lineLimit(1)
                        Text(track.artist).font(.caption2).opacity(0.75).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button { musicTrack = nil; HapticEngine.shared.play(.selection) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove music")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if StoryMusicCatalog.tracks.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.subheadline.weight(.semibold))
                    Text("No tracks available yet — music library isn’t connected yet.")
                        .font(.caption)
                }
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
            } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StoryMusicCatalog.tracks, id: \.title) { track in
                        Button {
                            musicTrack = .houseTrack(title: track.title, artist: track.artist)
                            app.navigation.flash("Music added to story", symbol: "music.note")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "music.note")
                                    .font(.system(size: 13, weight: .bold))
                                    .frame(width: 30, height: 30)
                                    .background(accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title).font(.caption.weight(.bold)).lineLimit(1)
                                    Text(track.artist).font(.caption2).opacity(0.75).lineLimit(1)
                                }
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(width: 160, alignment: .leading)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    }
                }
                .padding(.horizontal, 16)
            }
            .modulaHorizontalRail()
            }
        }
    }

    @ViewBuilder
    private var filtersChrome: some View {
        if sourceImage != nil && collageLayout == nil {
            ModulaSegmentedControl(segments: [.init(id: "filters", title: "Filters"), .init(id: "effects", title: "Effects")],
                                   selection: Binding(get: { fxTab }, set: { v in withAnimation(spring) { fxTab = v } }),
                                   accessibilityLabel: "Filters or effects", identifier: { "story.fx.tab.\($0)" })
                .environment(\.colorScheme, .dark)
                .padding(.horizontal, 18)
            if fxTab == "filters" {
                filterStrip.transition(.opacity.combined(with: .move(edge: .leading)))
                sliderRow(symbol: "circle.lefthalf.filled", value: $filterIntensity, label: "Filter intensity")
                    .opacity(filter.id == "none" ? 0.35 : 1)
                    .disabled(filter.id == "none")
            } else {
                effectChips.transition(.opacity.combined(with: .move(edge: .trailing)))
                sliderRow(symbol: fxSelected.symbol, value: Binding(get: { fx[fxSelected] }, set: { fx[fxSelected] = $0 }),
                          label: "\(fxSelected.title) amount")
            }
            fxActions
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(StoryGradientBG.catalog) { item in
                        Button {
                            withAnimation(spring) {
                                gradientBG = item
                                collageLayout = nil
                            }
                            autoContrastText(on: item)
                            scheduleBake()
                            HapticEngine.shared.play(.selection)
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(LinearGradient(colors: item.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 54, height: 54)
                                    .overlay {
                                        Circle().strokeBorder(gradientBG?.id == item.id ? Color.white : Color.white.opacity(0.25), lineWidth: gradientBG?.id == item.id ? 2.5 : 1)
                                    }
                                Text(item.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(gradientBG?.id == item.id ? Color.white : Color.white.opacity(0.7))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.title) background")
                    }
                }
                .padding(.horizontal, 16)
            }
            .modulaHorizontalRail()
        }
    }

    /// Hold to see the original, a random look, and reset.
    private var fxActions: some View {
        HStack(spacing: 10) {
            Label("Hold to compare", systemImage: comparing ? "eye.fill" : "eye")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(comparing ? Color.black : Color.white)
                .padding(.horizontal, 12).frame(height: 34)
                .background(Capsule().fill(comparing ? Color.white : Color.white.opacity(0.14)))
                .contentShape(Capsule())
                .onLongPressGesture(minimumDuration: 0.05, maximumDistance: 40, perform: {}, onPressingChanged: { pressing in
                    withAnimation(.easeOut(duration: 0.12)) { comparing = pressing }
                    if pressing { HapticEngine.shared.play(.selection) }
                })
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { comparing.toggle() }
            Spacer(minLength: 0)
            Button {
                let pool = Self.stripFilters.filter { $0.id != "none" && $0.id != filter.id }
                if let pick = pool.randomElement() {
                    withAnimation(spring) { filter = pick }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { filterToast = pick.title }
                    let shown = pick.title
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(900))
                        if filterToast == shown { withAnimation(.easeOut(duration: 0.3)) { filterToast = nil } }
                    }
                }
                HapticEngine.shared.play(.success)
            } label: {
                Image(systemName: "dice.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(Circle().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
            .accessibilityLabel("Surprise me")
            Button {
                withAnimation(spring) {
                    filter = StoryFilter.catalog[0]
                    fx = StoryFX()
                }
                HapticEngine.shared.play(.warning)
            } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(Circle().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
            .disabled(filter.id == "none" && fx.isIdentity)
            .opacity(filter.id == "none" && fx.isIdentity ? 0.4 : 1)
            .accessibilityLabel("Reset filters and effects")
        }
        .padding(.horizontal, 18)
    }

    private func sliderRow(symbol: String, value: Binding<Double>, label: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).frame(width: 22)
            Slider(value: value, in: 0...1).tint(.white).accessibilityLabel(label)
            Text("\(Int(value.wrappedValue * 100))")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 18)
    }

    /// Live thumbnails of the actual photo; auto-centres the current look.
    private var filterStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Self.stripFilters) { item in
                        let on = filter.id == item.id
                        Button {
                            withAnimation(spring) { filter = item }
                            HapticEngine.shared.play(.selection)
                        } label: {
                            VStack(spacing: 6) {
                                Group {
                                    if let thumb = filterThumbs[item.id] {
                                        Image(uiImage: thumb).resizable().scaledToFill()
                                    } else {
                                        Color.white.opacity(0.18)
                                    }
                                }
                                .frame(width: 62, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(on ? Color.white : Color.white.opacity(0.18), lineWidth: on ? 2.5 : 1)
                                }
                                .scaleEffect(on ? 1.05 : 1)
                                Text(item.title)
                                    .font(.caption2.weight(on ? .bold : .semibold))
                                    .foregroundStyle(on ? Color.white : Color.white.opacity(0.65))
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: on)
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityLabel(item.title)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 4)
            }
            .modulaHorizontalRail()
            .onChange(of: filter) { _, next in withAnimation(spring) { proxy.scrollTo(next.id, anchor: .center) } }
            .onAppear { proxy.scrollTo(filter.id, anchor: .center) }
        }
    }

    private var effectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(StoryFX.Kind.allCases) { kind in
                    let selected = fxSelected == kind
                    let active = fx[kind] > 0.01
                    Button {
                        withAnimation(spring) {
                            fxSelected = kind
                            if !active { fx[kind] = kind.defaultAmount }
                        }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: kind.symbol)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(active ? Color.black : Color.white)
                                .frame(width: 54, height: 54)
                                .background(Circle().fill(active ? Color.white : Color.white.opacity(0.12)))
                                .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 2).padding(-4))
                                .symbolEffect(.bounce, value: active)
                            Text(kind.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.65))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    .contextMenu { Button("Turn off", systemImage: "xmark") { fx[kind] = 0 } }
                    .accessibilityLabel(kind.title)
                    .accessibilityValue(active ? "\(Int(fx[kind] * 100)) percent" : "Off")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
        .modulaHorizontalRail()
    }

    private var layoutChrome: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(StoryCollageLayout.allCases) { item in
                    Button {
                        withAnimation(spring) {
                            collageLayout = item
                            gradientBG = nil
                            if collageImages.count > item.slots { collageImages = Array(collageImages.prefix(item.slots)) }
                        }
                        scheduleBake()
                        HapticEngine.shared.play(.selection)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 19, weight: .semibold))
                            Text(item.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(collageLayout == item ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(collageLayout == item ? Color.white : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                    .accessibilityLabel("\(item.title), \(item.slots) photos")
                    .accessibilityAddTraits(collageLayout == item ? .isSelected : [])
                }
            }
            Button {
                showsCollagePicker = true
                HapticEngine.shared.play(.selection)
            } label: {
                Label(collageImages.isEmpty ? "Add photos" : "Add or change photos", systemImage: "photo.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("story.create.layout.photos")
        }
        .padding(.horizontal, 16)
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ item: StorySheet) -> some View {
        switch item {
        case .stickers: stickerSheet
        case .location:
            formSheet(item, fields: { glassField("Where are you?", text: $formA) }) {
                addLayer(.location(formA))
            }
        case .mention:
            formSheet(item, fields: { glassField("@username", text: $formA) }) {
                addLayer(.mention(formA))
            }
        case .link:
            formSheet(item, fields: { glassField("https://", text: $formA) }) {
                addLayer(.link(formA.trimmingCharacters(in: .whitespaces)))
            }
        case .poll:
            formSheet(item, fields: {
                glassField("Ask a question…", text: $formA)
                glassField("Option 1 (Yes)", text: $formB)
                glassField("Option 2 (No)", text: $formC)
                stickerDurationPicker
            }) {
                addLayer(.poll(question: formA, a: formB.isEmpty ? "Yes" : formB, b: formC.isEmpty ? "No" : formC))
            }
        case .question:
            formSheet(item, fields: { glassField("Ask me a question", text: $formA) }) {
                addLayer(.question(formA.isEmpty ? "Ask me a question" : formA))
            }
        case .slider:
            formSheet(item, fields: {
                glassField("Ask something…", text: $formA)
                glassField("Emoji (😍)", text: $formB)
            }) {
                addLayer(.slider(prompt: formA, emoji: formB.isEmpty ? "😍" : String(formB.prefix(2))))
            }
        case .quiz:
            formSheet(item, fields: {
                glassField("Quiz question", text: $formA)
                glassField("Answer A (correct)", text: $formB)
                glassField("Answer B", text: $formC)
                stickerDurationPicker
            }) {
                addLayer(.quiz(question: formA, options: [formB.isEmpty ? "Yes" : formB, formC.isEmpty ? "No" : formC]))
            }
        case .addYours:
            formSheet(item, fields: { glassField("Prompt, e.g. Show your desk setup", text: $formA) }) {
                addLayer(.addYours(formA))
            }
        case .reply:
            formSheet(item, fields: { glassField("Reply to my story", text: $formA) }) {
                addLayer(.reply(formA))
            }
        case .countdown:
            formSheet(item, fields: {
                glassField("Countdown name", text: $formA)
                DatePicker("Ends", selection: $formDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .padding(.horizontal, 4)
            }) {
                addLayer(.countdown(title: formA.isEmpty ? "Countdown" : formA, date: formDate))
            }
        }
    }

    /// P8: poll/quiz close time picker (1h / 6h / 24h / 3 days / 7 days, default 24h).
    private var stickerDurationPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Closes in").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ModulaSegmentedControl(
                segments: [.init(id: 1, title: "1h"), .init(id: 6, title: "6h"), .init(id: 24, title: "24h"),
                           .init(id: 72, title: "3 days"), .init(id: 168, title: "7 days")],
                selection: $stickerDurationHours,
                accessibilityLabel: "Closes in"
            )
        }
    }

    private func glassField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .modulaGlass(in: Capsule(), interactive: true)
    }

    private func formSheet<Fields: View>(_ item: StorySheet, @ViewBuilder fields: () -> Fields, onAdd: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.title).font(.headline)
            fields()
            Button {
                onAdd()
                sheet = nil
                noticeInteractive(for: item)
            } label: {
                Text("Add to story").font(.headline).frame(maxWidth: .infinity).frame(height: 48)
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            .disabled(![.question, .countdown, .poll, .slider, .quiz, .addYours, .reply].contains(item) && formA.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(20)
        .onAppear {
            formA = ""; formB = ""; formC = ""
        }
    }

    private var stickerSheet: some View {
        VStack(spacing: 10) {
            // Interactive stickers: compact, scrollable tile row with icon previews.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    interactiveChip("Location", symbol: "mappin.and.ellipse") { sheet = .location }
                    interactiveChip("Mention", symbol: "at") { sheet = .mention }
                    interactiveChip("Link", symbol: "link") { sheet = .link }
                    interactiveChip("Poll", symbol: "chart.bar.xaxis") { sheet = .poll }
                    interactiveChip("Question", symbol: "questionmark.bubble") { sheet = .question }
                    interactiveChip("Countdown", symbol: "timer") { sheet = .countdown }
                    interactiveChip("Slider", symbol: "slider.horizontal.below.rectangle") { sheet = .slider }
                    interactiveChip("Quiz", symbol: "checklist") { sheet = .quiz }
                    interactiveChip("Add Yours", symbol: "camera.on.rectangle") { sheet = .addYours }
                    interactiveChip("Reply", symbol: "arrowshape.turn.up.left") { sheet = .reply }
                    interactiveChip("Time", symbol: "clock") {
                        addLayer(.time(Date()), y: 0.3)
                        sheet = nil
                    }
                    PhotosPicker(selection: $cutoutItems, maxSelectionCount: 1, matching: .images) {
                        StickerToolTile(title: "Cutout", symbol: "person.crop.rectangle.badge.plus", accent: accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sticker from photo")
                    if availability.showsMusic {
                        interactiveChip("Music", symbol: "music.note") {
                            sheet = nil
                            withAnimation(spring) { tool = .music }
                        }
                    }
                
                }
                .padding(.vertical, 2)
            }
            .modulaHorizontalRail()
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .modulaHorizontalEdgeFade()
            .padding(.top, 14)

            // Shared emoji / Faces / Stickers / GIF panel (same as comments + composer).
            ModulaComposerMediaPanel(
                client: app.client,
                initialTab: .stickers,
                contentHeight: 420,
                onEmoji: { emoji in
                    addLayer(.emoji(emoji)); sheet = nil
                },
                onGif: { gif in
                    sheet = nil
                    Task { await addGif(gif) }
                },
                onSticker: { sticker in
                    addLayer(Self.storyContent(for: sticker)); sheet = nil
                },
                surface: .stories
            )
        }
    }

    /// Local sticker tokens become real mascot / animated layers instead of a
    /// placeholder 🐾 emoji (the "greyed paw").
    private static func storyContent(for sticker: ModulaSticker) -> StoryLayer.Content {
        if let local = ModulaLocalSticker.extract(sticker.id).stickers.first {
            switch local.kind {
            case .mascot: return .mascot(local.value)
            case .anim: return .animated(local.value)
            case .emoji: return .emoji(local.value)
            case .sprout: return .sprout(local.value)
            }
        }
        return .emoji(sticker.emoji)
    }

    private func interactiveChip(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            StickerToolTile(title: title, symbol: symbol, accent: accent)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .accessibilityLabel(title)
    }

    private var gifSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search GIFs", text: $gifQuery)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .modulaGlass(in: Capsule(), interactive: true)
                .onSubmit { Task { await loadGifs() } }
            if let gifStatus {
                Text(gifStatus).font(.footnote).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(gifs) { gif in
                    Button {
                        Task { await addGif(gif) }
                        sheet = nil
                    } label: {
                        AsyncImage(url: gif.previewURL) { phase in
                            if let image = phase.image {
                                // Find 545: GIF previews are real media;
                                // the shimmer placeholder still inverts.
                                image.resizable().scaledToFill()
                                    .accessibilityIgnoresInvertColors(true)
                            } else {
                                ModulaShimmerBlock()
                            }
                        }
                        .frame(height: 96)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    .accessibilityLabel(gif.title ?? "GIF")
                }
            }
        }
        .task { if gifs.isEmpty { await loadGifs() } }
    }

    private func loadGifs() async {
        let repo = GreenfieldGifRepository(client: app.client)
        do {
            let query = gifQuery.trimmingCharacters(in: .whitespaces)
            let result = query.isEmpty ? try await repo.trending() : try await repo.search(query)
            gifs = result.items
            gifStatus = result.items.isEmpty ? "No GIFs found." : nil
        } catch ModulaGifError.notConfigured {
            gifStatus = "GIF stickers aren’t available right now."
        } catch {
            gifStatus = "Couldn’t load GIFs."
        }
    }

    private func addGif(_ gif: ModulaGif) async {
        let id = UUID().uuidString
        withAnimation(spring) {
            layers.append(StoryLayer(id: id, content: .gif(gif.url), x: 0.5, y: 0.45))
        }
        HapticEngine.shared.play(.selection)
        let data: Data?
        if let d = try? await app.client.mediaData(from: gif.url, maximumBytes: 12_000_000) {
            data = d
        } else {
            data = try? await URLSession.shared.data(from: gif.url).0
        }
        guard let data else {
            layers.removeAll { $0.id == id }
            toast = "Couldn’t load that GIF."
            return
        }
        let image = await Task.detached(priority: .userInitiated) { StoryGIFDecoder.animatedImage(from: data) }.value
        if let image {
            gifImages[id] = image
            scheduleBake()
        } else {
            layers.removeAll { $0.id == id }
        }
    }

    private func loadCutout(_ items: [PhotosPickerItem]) async {
        guard let item = items.first else { return }
        cutoutItems = []
        sheet = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = await StoryPhotoDecoder.decode(data, maxPixel: 2160) else {
            toast = "Couldn’t open that photo."
            return
        }
        let id = UUID().uuidString
        withAnimation(spring) {
            layers.append(StoryLayer(id: id, content: .cutout, x: 0.5, y: 0.5))
        }
        if let lifted = await StorySubjectLifter.lift(image) {
            gifImages[id] = lifted
            HapticEngine.shared.play(.success)
            scheduleBake()
        } else {
            layers.removeAll { $0.id == id }
            toast = "Couldn’t find a subject in that photo."
            HapticEngine.shared.play(.failure)
        }
    }

    private func addLayer(_ content: StoryLayer.Content, y: CGFloat = 0.42) {
        let jitter = CGFloat.random(in: -0.04...0.04)
        withAnimation(spring) {
            layers.append(StoryLayer(id: UUID().uuidString, content: content, x: 0.5 + jitter, y: y + jitter, rotation: content.isInteractive ? 0 : Double.random(in: -8...8)))
        }
        HapticEngine.shared.play(.selection)
        scheduleBake()
    }

    private func noticeInteractive(for item: StorySheet? = nil) {
        guard !interactiveNoticeShown else { return }
        // P8: poll, question, quiz and Add Yours are live stickers once the server
        // advertises them — no "coming soon" notice for those. The rest still bake.
        if let item, app.stories.capabilities.stickers, [.poll, .question, .quiz, .addYours].contains(item) { return }
        interactiveNoticeShown = true
        app.navigation.flash("This sticker posts as part of the image — people can’t tap it", symbol: "sparkles")
    }

    // MARK: Bottom bar

    /// One glass tray: caption on top; media buttons, audience and a black/white Share below.
    private var bottomBar: some View {
        VStack(spacing: 10) {
            if hasMedia && !showsCamera && availability.primaryAction == .saveVideoToPhotos {
                Label("Video stories can’t be shared yet — this edit is yours to save", systemImage: "video")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("story.create.videoLocalOnly")
            }
            if hasMedia && !showsCamera && !isEmptyLayout && availability.showsCaptionAndAudience {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Add a caption…", text: $caption, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .foregroundStyle(.white)
                        .tint(.white)
                        .disabled(busy)
                        .accessibilityIdentifier("story.create.caption")
                    if !caption.isEmpty {
                        Text("\(caption.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .contentTransition(.numericText())
                            .padding(.bottom, 3)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 4)
                Divider().overlay(Color.white.opacity(0.15))
            }

            if isEmptyLayout && !showsCamera {
                Label("Tap a frame, or add photos to start your layout", systemImage: "rectangle.split.2x2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("story.create.layout.empty")
            }
            HStack(spacing: 10) {
                if !showsCamera && !isEmptyLayout {
                    Button {
                        withAnimation(spring) { showsCamera = true }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    .accessibilityLabel("Open camera")

                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 1, matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo library")

                    if availability.showsCaptionAndAudience {
                    Menu {
                        Picker("Audience", selection: $visibility) {
                            Label("Everyone", systemImage: "globe").tag("public")
                            Label("Followers", systemImage: "person.2").tag("followers")
                            if app.stories.capabilities.privacy || visibility == "close" {
                                Label("Close Friends", systemImage: "star.circle.fill").tag("close")
                            }
                            if visibility == StoryPublishAudience.unknown {
                                Label("Choose audience", systemImage: "questionmark.circle").tag(StoryPublishAudience.unknown)
                            }
                        }
                        if app.stories.capabilities.closeFriends {
                            Button("Manage Close Friends…", systemImage: "star.circle") {
                                showsCloseFriends = true
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: audienceSymbol).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(visibility == "close" ? Color.green : .white)
                            Text(audienceTitle).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).opacity(0.7)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .contentTransition(.interpolate)
                    }
                    .disabled(busy)
                    .accessibilityLabel("Audience, \(audienceTitle)")
                    }
                }

                Spacer(minLength: 0)

                // Hidden while the camera is up so it never collides with the mode picker.
                // A recording has no share path in this client, so its primary
                // action is the real one — saving the edited video — in the
                // same place, never a permanently grey Share.
                if !showsCamera {
                    if isEmptyLayout {
                        Button {
                            showsCollagePicker = true
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Label("Add photos", systemImage: "photo.badge.plus")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 44)
                                .background(Capsule().fill(.white))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .accessibilityIdentifier("story.create.layout.addPhotos")
                    } else if availability.primaryAction == .saveVideoToPhotos {
                        Button {
                            Task { await saveToPhotos() }
                        } label: {
                            HStack(spacing: 6) {
                                if exporting {
                                    ProgressView().tint(.black)
                                } else {
                                    Text("Save to Photos").font(.headline)
                                    Image(systemName: "arrow.down.to.line").font(.system(size: 14, weight: .bold))
                                }
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(.white))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .disabled(exporting || captioning)
                        .accessibilityLabel(exporting ? "Saving video to Photos" : "Save video to Photos")
                        .accessibilityIdentifier("story.create.saveVideo")
                        .transition(.opacity.combined(with: .scale(0.9)))
                    } else {
                        Button {
                            Task { await publish() }
                        } label: {
                            HStack(spacing: 6) {
                                if busy {
                                    ProgressView().tint(.black)
                                } else {
                                    Text("Share").font(.headline)
                                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                                }
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(.white))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .success))
                        .disabled(!canShare || busy)
                        .opacity(!canShare ? 0.45 : 1)
                        .accessibilityLabel("Share story")
                        .accessibilityIdentifier("story.create.share")
                        .transition(.opacity.combined(with: .scale(0.9)))
                    }
                }
            }
        }
        .padding(.horizontal, showsCamera ? 0 : 12)
        .padding(.vertical, showsCamera ? 0 : 10)
        .background {
            if !showsCamera {
                Color.clear.modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
            }
        }
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.45), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .animation(spring, value: caption.isEmpty)
    }

    private var audienceTitle: String {
        switch visibility {
        case "public": "Everyone"
        case "followers": "Followers"
        case "close": "Close Friends"
        default: "Choose audience"
        }
    }

    private var audienceSymbol: String {
        switch visibility {
        case "public": "globe"
        case "followers": "person.2"
        case "close": "star.circle.fill"
        default: "questionmark.circle"
        }
    }

    // MARK: Media + baking

    private func clearMedia() {
        bakeTask?.cancel()
        sourceImage = nil
        filteredPreview = nil
        filterThumbs = [:]
        prepared = nil
        draftMedia = nil
        videoURL = nil
        gradientBG = nil
        collageLayout = nil
        collageImages = []
        layers = []
        gifImages = [:]
        musicTrack = nil
        strokes = []
        history = []
        future = []
        committed = StoryEditSnapshot()
        filterIntensity = 1
        fx = StoryFX()
        activeStroke = nil
        editingTextID = nil
        tool = nil
        filter = StoryFilter.catalog[0]
        bgScale = 1
        bgOffset = .zero
        captions = []
        videoTime = 0
    }

    /// Debounced so dragging an intensity / effect slider doesn't queue a render per tick.
    private func refilter() {
        guard sourceImage != nil else { return }
        refilterTask?.cancel()
        refilterTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled, let sourceImage else { return }
            let filtered = await StoryFilterEngine.applyAsync(filter.id, to: sourceImage, intensity: filterIntensity)
            guard !Task.isCancelled, sourceImage === self.sourceImage else { return }
            let finished = fx.isIdentity ? filtered : await StoryFilterEngine.applyFXAsync(fx, to: filtered, maskSource: sourceImage)
            guard !Task.isCancelled, sourceImage === self.sourceImage else { return }
            filteredPreview = finished
            scheduleBake(delay: 0)
        }
    }

    /// Swipe across the photo (like Instagram) to step through filters; the name flashes up.
    private func stepFilter(_ delta: Int) {
        let list = Self.stripFilters
        let i = list.firstIndex(where: { $0.id == filter.id }) ?? 0
        let next = list[(i + delta + list.count) % list.count]
        withAnimation(spring) { filter = next }
        HapticEngine.shared.play(.selection)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { filterToast = next.title }
        let shown = next.title
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            if filterToast == shown { withAnimation(.easeOut(duration: 0.3)) { filterToast = nil } }
        }
    }

    /// One strip of looks (the dial's B/W duplicates Mono).
    private static let stripFilters: [StoryFilter] = StoryFilter.catalog.filter { $0.id != "bw" }

    /// Downsamples off the main thread so filters and baking stay instant.
    private func downsampled(_ image: UIImage, maxPixel: CGFloat = 2160) async -> UIImage {
        let longest = max(image.size.width, image.size.height) * image.scale
        guard longest > maxPixel else { return image }
        let ratio = maxPixel / longest
        let target = CGSize(width: image.size.width * image.scale * ratio, height: image.size.height * image.scale * ratio)
        return await image.byPreparingThumbnail(ofSize: target) ?? image
    }

    private func accept(image: UIImage) async {
        let base = await downsampled(image)
        sourceImage = base
        videoURL = nil
        gradientBG = nil
        collageLayout = nil
        collageImages = []
        filteredPreview = await StoryFilterEngine.applyAsync(filter.id, to: base, intensity: filterIntensity)
        withAnimation(spring) { showsCamera = false }
        HapticEngine.shared.play(.success)
        scheduleBake(delay: 0)
        if let prompt = addYoursPrompt {
            addYoursPrompt = nil
            addLayer(.addYours(prompt))
        }
        if let thumb = await base.byPreparingThumbnail(ofSize: CGSize(width: 140, height: 140)) {
            let thumbs = await StoryFilterEngine.thumbnails(for: thumb, filterIDs: StoryFilter.catalog.map(\.id))
            guard sourceImage === base else { return }
            filterThumbs = thumbs
        }
    }

    private func loadCollage(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        collagePickerItems = []
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = await StoryPhotoDecoder.decode(data, maxPixel: 1440) {
                images.append(image)
            }
        }
        let slots = (collageLayout ?? .grid).slots
        withAnimation(spring) {
            if collageLayout == nil { collageLayout = images.count >= 4 ? .grid : (images.count == 3 ? .threeRows : .twoRows) }
            collageImages = Array((collageImages + images).suffix(slots))
        }
        HapticEngine.shared.play(.success)
        scheduleBake(delay: 0)
    }

    private var currentSnapshot: StoryEditSnapshot { StoryEditSnapshot(layers: layers, strokes: strokes) }

    /// Every finished edit funnels through scheduleBake, so that is where history checkpoints.
    private func commitHistory() {
        if restoringHistory { restoringHistory = false; committed = currentSnapshot; return }
        let now = currentSnapshot
        guard now != committed else { return }
        history.append(committed)
        if history.count > 50 { history.removeFirst() }
        future.removeAll()
        committed = now
    }

    private func undo() {
        guard let previous = history.popLast() else { return }
        future.append(currentSnapshot)
        apply(previous)
    }

    private func redo() {
        guard let next = future.popLast() else { return }
        history.append(currentSnapshot)
        apply(next)
    }

    private func apply(_ snapshot: StoryEditSnapshot) {
        restoringHistory = true
        withAnimation(spring) {
            layers = snapshot.layers
            strokes = snapshot.strokes
        }
        HapticEngine.shared.play(.selection)
        scheduleBake()
    }

    private func moveLayer(_ id: String, _ move: StoryLayerMove) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(spring) {
            let layer = layers.remove(at: i)
            let target: Int
            switch move {
            case .front: target = layers.count
            case .forward: target = min(i + 1, layers.count)
            case .backward: target = max(i - 1, 0)
            case .back: target = 0
            }
            layers.insert(layer, at: target)
        }
        HapticEngine.shared.play(.selection)
        scheduleBake()
    }

    private func scheduleBake(delay: Double = 0.35) {
        commitHistory()
        bakeTask?.cancel()
        bakeTask = Task { @MainActor in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            await bakePrepared()
        }
    }

    /// Layers that flatten into the published image. P8 live stickers travel as data
    /// when the server advertises them and render live in the viewer instead — baking
    /// them would show them twice (once in the image, once as an overlay).
    private var bakeableLayers: [StoryLayer] {
        app.stories.capabilities.stickers ? layers.filter { !$0.content.isLiveSticker } : layers
    }

    private func renderComposite() -> UIImage? {
        guard videoURL == nil else { return nil }
        let base = filteredPreview ?? sourceImage
        guard base != nil || gradientBG != nil || (collageLayout != nil && !collageImages.isEmpty) else { return nil }
        let size = CGSize(width: max(canvasSize.width, 1), height: max(canvasSize.height, 1))
        let view = StoryBakeView(
            size: size,
            image: base,
            gradient: gradientBG,
            collage: collageLayout,
            collageImages: collageImages,
            strokes: strokes,
            layers: bakeableLayers,
            gifs: gifImages,
            accent: accent,
            imageScale: bgScale,
            imageOffset: bgOffset
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1080 / size.width
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private func bakePrepared() async {
        guard let composited = renderComposite(),
              let data = composited.jpegData(compressionQuality: 0.92) else { return }
        do {
            let image = try await MediaPreparation.jpegStrippingMetadata(
                data, maxPixel: StoryUploadBudget.targetLongEdge, quality: StoryUploadBudget.preferredQuality
            )
            guard !Task.isCancelled else { return }
            prepared = image
            if let accountID = app.auth.account?.accountId {
                draftMedia = try app.draftMedia.importJPEG(image.data, accountID: accountID, width: image.width, height: image.height)
            }
            saveDraft()
        } catch {
            app.stories.setActionError("Couldn’t prepare that photo.")
        }
    }

    private func makeCaptions() async {
        guard let videoURL, !captioning else { return }
        captioning = true
        defer { captioning = false }
        switch await StoryCaptioner.transcribe(videoURL) {
        case .success(let lines) where !lines.isEmpty:
            withAnimation(spring) { captions = lines }
            HapticEngine.shared.play(.success)
        case .success:
            toast = StoryCaptionError.noSpeech.message
        case .failure(let error):
            toast = error.message
            HapticEngine.shared.play(.failure)
        }
    }

    private func renderOverlay<V: View>(_ view: V, size: CGSize) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1080 / max(size.width, 1)
        renderer.isOpaque = false
        return renderer.cgImage
    }

    private func overlayView(_ subset: [StoryLayer], strokes: [StoryDrawStroke], size: CGSize) -> some View {
        let visible = app.stories.capabilities.stickers ? subset.filter { !$0.content.isLiveSticker } : subset
        return ZStack {
            StoryDrawingCanvas(strokes: strokes)
            ForEach(visible) { layer in
                StoryLayerView(layer: layer, gif: gifImages[layer.id], isBaking: true, accent: accent)
                    .scaleEffect(layer.scale)
                    .rotationEffect(.degrees(layer.rotation))
                    .position(x: layer.x * size.width, y: layer.y * size.height)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Burns layers, drawings, animated text and captions into the video (on device).
    private func exportVideo() async -> URL? {
        guard let videoURL else { return nil }
        let size = canvasSize
        func animation(_ layer: StoryLayer) -> StoryTextAnimation {
            if case .text(let spec) = layer.content { return spec.animation }
            return .none
        }
        let still = layers.filter { animation($0) == .none }
        let moving = layers.filter { animation($0) != .none }
        let staticImage = (still.isEmpty && strokes.isEmpty) ? nil : renderOverlay(overlayView(still, strokes: strokes, size: size), size: size)
        let animated: [StoryAnimatedOverlay] = moving.compactMap { layer in
            renderOverlay(overlayView([layer], strokes: [], size: size), size: size).map {
                StoryAnimatedOverlay(image: $0, animation: animation(layer), center: CGPoint(x: layer.x * size.width, y: layer.y * size.height))
            }
        }
        let captionImages: [StoryCaptionOverlay] = captions.compactMap { line in
            renderOverlay(StoryCaptionPill(text: line.text).position(x: size.width / 2, y: size.height * 0.8), size: size).map {
                StoryCaptionOverlay(image: $0, start: line.start, end: line.end)
            }
        }
        exporting = true
        defer { exporting = false }
        if staticImage == nil, animated.isEmpty, captionImages.isEmpty { return videoURL }
        return try? await StoryVideoExporter.export(video: videoURL, canvas: size, staticOverlay: staticImage, animated: animated, captions: captionImages, captionCenterY: 0.8)
    }

    private func saveToPhotos() async {
        if videoURL != nil {
            guard let url = await exportVideo() else {
                app.navigation.flash("Couldn’t export that video", symbol: "exclamationmark.triangle")
                HapticEngine.shared.play(.failure)
                return
            }
            let saved = await StoryVideoExporter.saveToPhotos(url)
            app.navigation.flash(saved ? "Video saved to Photos" : "Couldn’t save to Photos", symbol: saved ? "photo.badge.checkmark" : "exclamationmark.triangle")
            HapticEngine.shared.play(saved ? .saveComplete : .failure)
            return
        }
        bakeTask?.cancel()
        await bakePrepared()
        guard let prepared else {
            app.navigation.flash("Nothing to save yet", symbol: "exclamationmark.triangle")
            return
        }
        let saved = await ModulaPhotoLibrarySaver.save(prepared.data)
        app.navigation.flash(saved ? "Saved to Photos" : "Couldn’t save to Photos", symbol: saved ? "photo.badge.checkmark" : "exclamationmark.triangle")
        HapticEngine.shared.play(saved ? .saveComplete : .failure)
    }

    private func loadPicker(_ items: [PhotosPickerItem]) async {
        guard let item = items.first else { return }
        pickerItems = []
        if let data = try? await item.loadTransferable(type: Data.self),
           let image = await StoryPhotoDecoder.decode(data, maxPixel: 2160) {
            await accept(image: image)
            return
        }
        // This picker only offers images, so a decode failure is a
        // photo that would not open — never blame a video for it.
        app.stories.setActionError("Couldn’t open that photo. Try another one.")
    }

    private func publish() async {
        // Claimed synchronously, before the capability probe or any
        // other await: Share and the audience menu are disabled only
        // by busy, so a second tap during a slow probe must find the
        // publish already in flight, not start a duplicate. The defer
        // releases it on every exit, blocked audiences included.
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if videoURL != nil {
            toast = "Video stories can’t be shared yet — save the video to Photos instead."
            HapticEngine.shared.play(.failure)
            return
        }
        // Audit 2: re-probe (a failed probe no longer latches), then fail
        // closed before baking or uploading anything. Close Friends is
        // never silently widened to Followers, and an unknown audience
        // is never Everyone; the draft stays exactly as chosen.
        await app.stories.probeCapabilities()
        let audience: String
        switch StoryPublishAudience.decision(visibility: visibility, closeFriendsEnabled: app.stories.capabilities.closeFriends) {
        case .publish(let value): audience = value
        case let blocked:
            toast = blocked.blockedMessage
            HapticEngine.shared.play(.failure)
            return
        }
        bakeTask?.cancel()
        await bakePrepared()
        guard let prepared else { return }
        let closesAt = Date().addingTimeInterval(TimeInterval(stickerDurationHours * 3600))
        let stickers = app.stories.capabilities.stickers ? StoryStickerCodec.fromLayers(layers, closesAt: closesAt) : nil
        let music = app.stories.capabilities.music ? musicTrack : nil
        if await app.stories.publish(image: prepared, caption: caption, visibility: audience, stickers: stickers, music: music) {
            published = true
            ModulaMascotEvent.post(.published)
            CelebrationCenter.shared.reach(.firstStory)
            app.drafts.discardStory(id: draftID, keepForRecovery: false)
            app.navigation.close()
            HapticEngine.shared.play(.success)
            if ModulaPreferences.offerToSaveStories {
                let data = prepared.data
                let navigation = app.navigation
                Task {
                    let saved = await ModulaPhotoLibrarySaver.save(data)
                    navigation.flash(saved ? "Story saved to Photos" : "Couldn’t save to Photos", symbol: saved ? "photo.badge.checkmark" : "exclamationmark.triangle")
                }
            }
        }
    }

    #if DEBUG
    private func injectUITestPhotoIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("--uitest-story-large-photo"), prepared == nil else { return }
        guard GreenfieldEnvironmentLabel.isIsolatedFixture(host: await app.client.apiOriginHost) else { return }
        let data = await Task.detached(priority: .userInitiated) { StoryUITestPhoto.detailedJPEG() }.value
        guard let data, let image = UIImage(data: data) else { return }
        await accept(image: image)
    }
    #endif

    /// Switch to another saved story draft (current work is saved first).
    private func openDraft(_ id: String) {
        guard id != draftID else { return }
        saveDraft()
        app.drafts.flush()
        clearMedia()
        caption = ""
        restored = false
        draftRestored = false
        app.drafts.pendingResumeID = id
        Task { await restoreDraft() }
    }

    /// Start a fresh story without overwriting the current draft.
    private func startNewDraft() {
        saveDraft()
        app.drafts.flush()
        clearMedia()
        caption = ""
        draftID = "story-\(UUID().uuidString.prefix(8))"
        withAnimation(spring) { showsCamera = true }
    }

    private func saveDraft() {
        guard restored, !published else { return }
        app.drafts.upsertStory(StoryDraft(id: draftID, mediaAssetIDs: draftMedia.map { [$0.id] } ?? [],
            caption: caption, lastEdited: Date(), media: draftMedia, visibility: visibility), debounce: false)
    }

    /// Loads the saved draft for draftID, if one exists. Returns true only
    /// when a saved draft was actually loaded (draftRestored); the separate
    /// restored flag still flips on every path via defer, because saveDraft
    /// and the re-entry guard above rely on it meaning "the restore attempt
    /// finished", not "a draft was found".
    @discardableResult
    private func restoreDraft() async -> Bool {
        guard !restored else { return draftRestored }
        defer { restored = true }
        if let resume = app.drafts.pendingResumeID, app.drafts.stories.contains(where: { $0.id == resume }) {
            draftID = resume
            app.drafts.pendingResumeID = nil
        }
        guard let saved = app.drafts.stories.first(where: { $0.id == draftID }) else {
            showsCamera = true
            return false
        }
        draftRestored = true
        caption = saved.caption
        visibility = StoryPublishAudience.restored(saved.visibility)
        draftMedia = saved.media
        guard let media = saved.media else {
            showsCamera = true
            return true
        }
        do {
            // Speed: read and decode the draft photo off the main actor, at the editor's working
            // size (it used to decode the full original on main and filter at full size).
            let fileURL = app.draftMedia.fileURL(media)
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: fileURL) }.value
            if let image = await StoryPhotoDecoder.decode(data, maxPixel: 2160) {
                sourceImage = image
                filteredPreview = image
                showsCamera = false
                let preparedImage = try await MediaPreparation.jpegStrippingMetadata(
                    data, maxPixel: StoryUploadBudget.targetLongEdge, quality: StoryUploadBudget.preferredQuality
                )
                prepared = preparedImage
            }
        } catch {
            app.stories.setActionError("The draft photo couldn’t be restored. Choose it again to continue.")
            showsCamera = true
        }
        return true
    }
}

// MARK: - Shared press + shimmer primitives

/// Skeleton placeholder with a soft travelling highlight (static under Reduce Motion).
struct ModulaShimmerBlock: View {
    var cornerRadius: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var phase: CGFloat = -1

    var body: some View {
        let still = ModulaEffectGate.reduceMotion(systemReduceMotion)
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.primary.opacity(0.08))
            .overlay {
                if !still {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.28), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: phase * geo.size.width * 1.4)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
            }
            .onAppear {
                guard !still else { return }
                withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { phase = 1 }
            }
            .accessibilityHidden(true)
    }
}

#if DEBUG
enum StoryUITestPhoto {
    /// Gradient plus deterministic grain: compresses like a real high-detail photo,
    /// so the prepared 3072px q0.9 JPEG lands above the story byte budget and must be fitted.
    nonisolated static func detailedJPEG(width: Int = 2304, height: Int = 3072) -> Data? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 255, count: bytesPerRow * height)
        var seed: UInt32 = 0x9E37_79B9
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let grain = Int(seed >> 24) - 128
                let offset = y * bytesPerRow + x * 4
                pixels[offset] = UInt8(clamping: 54 + x * 120 / width + grain / 2)
                pixels[offset + 1] = UInt8(clamping: 156 - y * 90 / height + grain / 2)
                pixels[offset + 2] = UInt8(clamping: 170 + (x + y) * 60 / (width + height) + grain / 2)
            }
        }
        let output = NSMutableData()
        let made: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ), let image = context.makeImage(),
                let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                return false
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            return CGImageDestinationFinalize(destination)
        }
        return made ? output as Data : nil
    }
}

#Preview("Story rings") {
    HStack {
        StoryRing(state: .unseen, accent: .teal)
        StoryRing(state: .seen, accent: .teal)
        StoryRing(state: .own, accent: .teal)
    }
    .padding()
}
#endif

/// Picks dark or light text for a story background colour (WCAG relative luminance).
enum StoryTextContrast {
    static func prefersDarkText(hex: String) -> Bool {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        if value.count == 3 { value = value.map { "\($0)\($0)" }.joined() }
        guard value.count >= 6, let rgb = UInt64(value.prefix(6), radix: 16) else { return false }
        func channel(_ shift: UInt64) -> Double {
            let c = Double((rgb >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        // Contrast vs white = 1.05 / (L + 0.05); vs black = (L + 0.05) / 0.05.
        return (luminance + 0.05) / 0.05 > 1.05 / (luminance + 0.05)
    }
}


/// Compact visual tile for an interactive story sticker (icon preview + label).
private struct StickerToolTile: View {
    let title: String
    let symbol: String
    let accent: Color

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(accent.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(width: 64)
        .contentShape(Rectangle())
    }
}


struct StoryEditSnapshot: Equatable {
    var layers: [StoryLayer] = []
    var strokes: [StoryDrawStroke] = []
}

enum StoryLayerMove { case front, forward, backward, back }

/// Centre alignment guides shown while a layer is magnetised to them.
private struct StorySnapGuides: View {
    let vertical: Bool
    let horizontal: Bool
    var body: some View {
        ZStack {
            if vertical {
                Rectangle().fill(Color.yellow.opacity(0.9)).frame(width: 1).frame(maxHeight: .infinity)
            }
            if horizontal {
                Rectangle().fill(Color.yellow.opacity(0.9)).frame(height: 1).frame(maxWidth: .infinity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: vertical)
        .animation(.easeOut(duration: 0.12), value: horizontal)
        .accessibilityHidden(true)
    }
}

/// On-device grid of saved story drafts.
private struct StoryDraftsGallery: View {
    let currentID: String
    let onOpen: (String) -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                if app.drafts.stories.isEmpty {
                    ModulaEmptyState(title: "No drafts", message: "Stories you leave unfinished show up here.", symbol: "square.stack")
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                            ForEach(app.drafts.stories.sorted { $0.lastEdited > $1.lastEdited }, id: \.id) { draft in
                                Button { onOpen(draft.id) } label: { tile(draft) }
                                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                                    .contextMenu {
                                        Button("Delete draft", systemImage: "trash", role: .destructive) {
                                            app.drafts.discardStory(id: draft.id)
                                        }
                                        .disabled(draft.id == currentID)
                                    }
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Story drafts")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func tile(_ draft: StoryDraft) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                // Downsampled off the main thread (was a full-resolution decode per tile, per render).
                if let media = draft.media, media.kind == .image {
                    LocalMediaThumbnail(url: app.draftMedia.fileURL(media), pointSize: 220)
                } else {
                    LinearGradient(colors: [Color(hex: "#667EEA"), Color(hex: "#764BA2")], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(Image(systemName: "textformat").font(.title2).foregroundStyle(.white.opacity(0.8)))
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .aspectRatio(9 / 16, contentMode: .fill)
            .clipped()
            Text(draft.lastEdited, format: .relative(presentation: .named))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(6)
                .shadow(radius: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if draft.id == currentID {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white, lineWidth: 2)
            }
        }
        .accessibilityLabel("Draft, \(draft.preview)")
    }
}


// MARK: - Story glass transition

private struct StoryGlassDissolve: ViewModifier {
    let blur: CGFloat
    let scale: CGFloat
    let opacity: Double
    func body(content: Content) -> some View {
        content.blur(radius: blur).scaleEffect(scale).opacity(opacity)
    }
}

extension AnyTransition {
    /// Incoming story sharpens from a frosted blur; the outgoing one frosts over and fades.
    static var storyGlass: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: StoryGlassDissolve(blur: 18, scale: 1.04, opacity: 0),
                                 identity: StoryGlassDissolve(blur: 0, scale: 1, opacity: 1)),
            removal: .modifier(active: StoryGlassDissolve(blur: 14, scale: 0.98, opacity: 0),
                               identity: StoryGlassDissolve(blur: 0, scale: 1, opacity: 1))
        )
    }
}

// MARK: - Story viewers (owner only, `viewers` capability; reactions merged when advertised)

struct StoryViewersSheet: View {
    let itemID: StoryID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var viewers: [StoryViewerEntry] = []
    @State private var total = 0
    @State private var cursor: String?
    @State private var loading = true
    @State private var failed = false
    @State private var summary: [StoryEmojiCount] = []

    var body: some View {
        NavigationStack {
            List {
                if !summary.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(summary, id: \.emoji) { entry in
                                    Text("\(entry.emoji) \(entry.count)")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(Capsule().fill(Color(uiColor: .secondarySystemBackground)))
                                }
                            }
                        }
                        .modulaHorizontalRail()
                    }
                }
                Section(total == 1 ? "1 viewer" : "\(total) viewers") {
                    ForEach(viewers) { viewer in
                        Button {
                            dismiss()
                            app.navigation.open(.profile(viewer.person.handle.isEmpty ? viewer.person.id : viewer.person.handle, .overview))
                        } label: {
                            HStack(spacing: 12) {
                                ModulaAvatar(initials: viewer.person.initials, url: viewer.person.avatarURL, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(viewer.person.displayName).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                    if !viewer.person.handle.isEmpty {
                                        Text("@\(viewer.person.handle)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if let reaction = viewer.reaction { Text(reaction).font(.title3) }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .onAppear {
                            if viewer.id == viewers.last?.id, cursor != nil { Task { await loadMore() } }
                        }
                    }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    if failed, viewers.isEmpty { Text("Viewers aren’t available right now.").foregroundStyle(.secondary) }
                    if !loading, !failed, viewers.isEmpty { Text("No views yet.").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Viewers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .task { await loadFirst() }
            // Live: `story.reaction` over the messaging socket (when it's connected).
            .task(id: app.messaging.storyReactionPulse[itemID] ?? 0) {
                guard (app.messaging.storyReactionPulse[itemID] ?? 0) > 0 else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                await refreshLive()
            }
        }
        .accessibilityIdentifier("story.viewers")
    }

    private func loadFirst() async {
        loading = true
        // Brings the messaging socket up (once per account) so `story.reaction` arrives live.
        Task { await app.messaging.probeCapabilities() }
        async let page = app.stories.viewers(itemID: itemID)
        async let reactions = app.stories.reactions(itemID: itemID)
        if let page = await page {
            viewers = page.items
            total = page.viewerCount
            cursor = page.hasMore ? page.nextCursor : nil
        } else {
            failed = true
        }
        summary = (await reactions)?.summary ?? []
        loading = false
    }

    /// Re-reads the first page + summary and merges reactions into the list in place.
    private func refreshLive() async {
        async let page = app.stories.viewers(itemID: itemID)
        async let reactions = app.stories.reactions(itemID: itemID)
        if let page = await page {
            let fresh = Dictionary(page.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let known = Set(viewers.map(\.id))
            viewers = page.items.filter { !known.contains($0.id) } + viewers.map { fresh[$0.id] ?? $0 }
            total = page.viewerCount
        }
        if let summary = await reactions?.summary { self.summary = summary }
    }

    private func loadMore() async {
        guard !loading, let next = cursor else { return }
        loading = true
        if let page = await app.stories.viewers(itemID: itemID, cursor: next) {
            let known = Set(viewers.map(\.id))
            viewers += page.items.filter { !known.contains($0.id) }
            cursor = page.hasMore ? page.nextCursor : nil
        } else {
            cursor = nil
        }
        loading = false
    }
}

// MARK: - Story highlights (`highlights` + `archive` capabilities)

struct StoryHighlightRef: Identifiable, Hashable {
    let id: String
}

/// One highlight: swipe through its items; the owner can edit or delete it.
struct StoryHighlightSheet: View {
    let highlightID: String
    let ownerHandle: String
    var onEdit: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var highlight: StoryHighlight?
    @State private var loaded = false
    @State private var page: StoryID?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Group {
                if let highlight, !highlight.items.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 0) {
                            ForEach(highlight.items) { item in
                                StoryArchiveTile(item: item, large: true)
                                    .containerRelativeFrame(.horizontal)
                                    .id(item.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $page)
                    .modulaHorizontalRail()
                } else if loaded {
                    ModulaEmptyState(title: "Nothing here", message: "This highlight has no stories you can see.", symbol: "sparkles")
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color.black.opacity(0.94).ignoresSafeArea())
            .navigationTitle(highlight?.title ?? "Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
                if highlight?.isOwner == true {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Edit Highlight", systemImage: "pencil") { dismiss(); onEdit() }
                            Button("Delete Highlight", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("Highlight options")
                    }
                }
            }
            .confirmationDialog("Delete this highlight?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        if await app.stories.deleteHighlight(id: highlightID, ownerHandle: ownerHandle) { dismiss() }
                    }
                }
            } message: {
                Text("The stories stay in your archive.")
            }
            .task {
                highlight = await app.stories.highlight(id: highlightID)
                loaded = true
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("story.highlight")
    }
}

/// Create (nil id) or edit a highlight: title + items picked from `GET /v1/stories/archive`.
struct StoryHighlightEditor: View {
    let highlightID: String?
    let ownerHandle: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var archive: [StoryArchiveItem] = []
    @State private var cursor: String?
    @State private var selected: [StoryID] = []
    @State private var cover: StoryID?
    @State private var loading = true
    @State private var saving = false

    private var maxTitle: Int { app.stories.capabilities.highlightTitleMax }
    private var maxItems: Int { app.stories.capabilities.highlightMaxItems }
    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !selected.isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Highlight name", text: $title)
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(uiColor: .secondarySystemBackground)))
                        .onChange(of: title) { _, value in
                            if value.count > maxTitle { title = String(value.prefix(maxTitle)) }
                        }
                    Text(selected.isEmpty ? "Pick stories from your archive" : "\(selected.count) selected · long-press to set the cover")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(archive) { item in
                            let index = selected.firstIndex(of: item.id)
                            Button { toggle(item.id) } label: {
                                StoryArchiveTile(item: item, large: false)
                                    .overlay(alignment: .topTrailing) {
                                        ZStack {
                                            Circle().fill(index == nil ? Color.black.opacity(0.35) : app.appearance.liveAccent)
                                            if let index { Text("\(index + 1)").font(.caption2.bold()).foregroundStyle(.white) }
                                        }
                                        .frame(width: 24, height: 24)
                                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                                        .padding(6)
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        if cover == item.id || (cover == nil && selected.first == item.id) {
                                            Text("Cover").font(.caption2.bold()).foregroundStyle(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Capsule().fill(.black.opacity(0.55)))
                                                .padding(6)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Use as Cover", systemImage: "photo") {
                                    if index == nil { toggle(item.id) }
                                    cover = item.id
                                }
                            }
                            .accessibilityLabel(item.caption ?? "Story")
                            .accessibilityAddTraits(index == nil ? .isButton : [.isButton, .isSelected])
                            .onAppear {
                                if item.id == archive.last?.id, cursor != nil { Task { await loadMore() } }
                            }
                        }
                    }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    if !loading, archive.isEmpty {
                        ModulaEmptyState(title: "No stories yet", message: "Stories you post are kept in your archive for highlights.", symbol: "clock.arrow.circlepath")
                    }
                }
                .padding(ModulaLayout.contentInset)
            }
            .navigationTitle(highlightID == nil ? "New Highlight" : "Edit Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .disabled(!canSave)
                }
            }
            .task { await loadFirst() }
        }
        .interactiveDismissDisabled(saving)
        .accessibilityIdentifier("story.highlight.editor")
    }

    private func toggle(_ id: StoryID) {
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
            if cover == id { cover = nil }
        } else if selected.count < maxItems {
            selected.append(id)
        }
        HapticEngine.shared.play(.selection)
    }

    private func loadFirst() async {
        if let highlightID, let existing = await app.stories.highlight(id: highlightID) {
            title = existing.title
            selected = existing.items.map(\.id)
            cover = existing.coverItemID
        }
        if let page = await app.stories.archive() {
            archive = page.items
            cursor = page.next
        }
        loading = false
    }

    private func loadMore() async {
        guard !loading, let next = cursor else { return }
        loading = true
        if let page = await app.stories.archive(cursor: next) {
            let known = Set(archive.map(\.id))
            archive += page.items.filter { !known.contains($0.id) }
            cursor = page.next
        } else {
            cursor = nil
        }
        loading = false
    }

    private func save() async {
        saving = true
        let ok = await app.stories.saveHighlight(
            id: highlightID,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            itemIDs: selected,
            coverItemID: cover ?? selected.first,
            ownerHandle: ownerHandle
        )
        saving = false
        if ok {
            HapticEngine.shared.play(.success)
            dismiss()
        } else {
            HapticEngine.shared.play(.failure)
        }
    }
}

/// Archive / highlight item thumbnail (image or video poster via the media URL).
struct StoryArchiveTile: View {
    let item: StoryArchiveItem
    var large: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(uiColor: .secondarySystemBackground)
            if let url = item.mediaURL, !item.isVideo {
                ModulaAnimatedRemoteImage(url: url)
                    .scaledToFill()
            } else {
                Image(systemName: item.isVideo ? "play.rectangle.fill" : "photo")
                    .font(large ? .largeTitle : .title3)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if large, let caption = item.caption, !caption.isEmpty {
                Text(caption)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(16)
                    .shadow(radius: 6)
            }
        }
        .aspectRatio(large ? nil : 9.0 / 16.0, contentMode: .fit)
        .frame(maxHeight: large ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: large ? 0 : 12, style: .continuous))
        .contentShape(Rectangle())
    }
}
