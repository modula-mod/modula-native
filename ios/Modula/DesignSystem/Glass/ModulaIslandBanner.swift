import SwiftUI
import UIKit

// ModulaIslandBanner.swift was rewritten wholesale on 2026-12-19
// (Andrei's direction: rewrite the component, do not keep patching
// it). One file now owns the whole island surface: the metrics and
// geometry contracts, the toast centre (unchanged API, triggers,
// copy, durations and Undo), and ModulaIslandHost — the single
// presenter, mounted at the app root in the app's own window. The
// separate alert-level toast window, the never-mounted shell
// banner host and the gooey banner presenter are deleted; the
// pull seed and chooser render on this same surface, so a pull
// that commits a refresh hands over to the session toast on one
// silhouette instead of cutting between two hosts.

struct IslandBannerMetrics: Equatable {
    enum Style: Equatable { case island, notch, bar }

    var style: Style
    var seedWidth: CGFloat
    var seedHeight: CGFloat
    var expandedWidth: CGFloat
    var expandedHeight: CGFloat
    /// Distance from the absolute top of the screen to the seed’s top edge.
    var topPadding: CGFloat
    /// Absolute Y of the settled capsule top: the runtime
    /// safe-area top + 8 pt. Researched 2026-12-19 (see
    /// islandfix-1219/RESEARCH-POSITION.md): the hardware
    /// cutout top (11 pt) is the SYSTEM island's anchor, but
    /// this capsule is app-owned content, and app content
    /// belongs below the safe area with one standard 8 pt
    /// step. On a 59 pt island phone the settle is 67 pt:
    /// 19 pt clear of the cutout's foot (48 pt), and 44 pt
    /// above the old below-header settle (111 pt). The legacy
    /// gooey layout (IslandGooeyLayout) reads the same field.
    var settledBodyTop: CGFloat

    /// The hardware Dynamic Island cutout, as a device class:
    /// ~125 × 37 pt (corner radius ~18.5, half the height) on
    /// every island phone — the same physical sensor pill at the
    /// same ~460 ppi density class from the 14 Pro on. NOT the
    /// 168 × 37 Minimal Live Activity footprint (cutout + side
    /// slots): the seed used 168 until 2026-12-19 and so overhung
    /// the real black cutout by ~21 pt on each side in every
    /// state, a root part of the "not aligned" and oversized-blob
    /// verdicts (Andrei's researched dimensions, 2026-12-19).
    static let cutoutWidth: CGFloat = 125
    static let cutoutHeight: CGFloat = 37

    static func resolve(safeAreaTop: CGFloat, containerWidth: CGFloat) -> Self {
        let expandedWidth = min(max(containerWidth - 48, 160), 300)
        // Tall enough for icon + label; still reads as island material, not a card.
        let expandedHeight: CGFloat = 44
        // The researched settle anchor: safe-area top + 8 pt
        // (RESEARCH-POSITION.md, 2026-12-19). The two previous
        // settles were both internal guesses: +52 (111 pt on a
        // 59 pt phone) hung over the feed tab row, and the
        // cutout top line (11 pt) put app content in the
        // status/cutout band. +8 clears the safe area on every
        // device class: 67 pt at a 59 pt inset, 70 at 62,
        // 55 at a 47 pt notch, 28 at a 20 pt status bar.
        let settledBodyTop = max(safeAreaTop, 20) + 8

        // Dynamic Island devices (14 Pro → current Pros / island phones): top inset ≥ 59.
        // The seed IS the hardware cutout: ~125 × 37 pt with its
        // top edge ~11 pt from the top of the screen, on every
        // island phone (see cutoutWidth). The 168 pt width used
        // until 2026-12-19 was the Minimal Live Activity
        // footprint, not the cutout: the app's black shape
        // overhung the hardware pill on both sides in every
        // state and its growth read as a separate, larger pill
        // floating around the notch (Andrei, 2026-12-18/19).
        if safeAreaTop >= 59 {
            return Self(
                style: .island,
                seedWidth: cutoutWidth,
                seedHeight: cutoutHeight,
                expandedWidth: expandedWidth,
                expandedHeight: expandedHeight,
                // Hardware island sits just under the top bezel (~11pt).
                topPadding: 11,
                settledBodyTop: settledBodyTop
            )
        }

        // Notch / tall status cutout: morph from a centered top capsule.
        if safeAreaTop >= 44 {
            return Self(
                style: .notch,
                seedWidth: 168,
                seedHeight: 30,
                expandedWidth: expandedWidth,
                expandedHeight: expandedHeight,
                topPadding: max(safeAreaTop - 34, 8),
                settledBodyTop: settledBodyTop
            )
        }

        // Home-button / thin status bar: grow from a slim top-center bar.
        return Self(
            style: .bar,
            seedWidth: 72,
            seedHeight: 6,
            expandedWidth: expandedWidth,
            expandedHeight: expandedHeight,
            topPadding: max(safeAreaTop - 2, 6),
            settledBodyTop: settledBodyTop
        )
    }
}

// MARK: - Math

private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    a + (b - a) * t
}

private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = ((x - edge0) / (edge1 - edge0)).clamped(to: 0...1)
    return t * t * (3 - 2 * t)
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

// MARK: - Layout / progress to geometry

struct IslandGooeyLayout: Equatable {
    var canvasHeight: CGFloat
    var islandRect: CGRect
    var dripRect: CGRect
    var bodyRect: CGRect
    var neckRect: CGRect
    var dripVisible: Bool
    var bodyVisible: Bool
    var neckVisible: Bool
    /// Top inset for label row (matches body capsule).
    var contentTop: CGFloat
    var bodyWidth: CGFloat
    var bodyHeight: CGFloat

    /// Mid-morph drip should protrude below the island while still overlapping it.
    var isConnectedDrip: Bool {
        dripVisible && dripRect.maxY > islandRect.maxY && dripRect.minY < islandRect.maxY + 8
    }

    static func resolve(
        metrics: IslandBannerMetrics,
        morph: CGFloat,
        containerWidth: CGFloat
    ) -> Self {
        let t = morph.clamped(to: 0...1)
        let islandW = metrics.seedWidth
        let islandH = metrics.seedHeight
        let islandX = (containerWidth - islandW) / 2
        let islandRect = CGRect(x: islandX, y: 0, width: islandW, height: islandH)

        // Early phase: thick teardrop drip from island bottom-center (banking refs).
        let dripPhase = smoothstep(0.0, 0.42, t)
        let dripDiameter = lerp(12, min(islandW * 0.48, 52), dripPhase)
        let dripTravel = lerp(0, islandH * 0.85 + 18, dripPhase)
        let dripCenterY = islandRect.maxY - dripDiameter * 0.35 + dripTravel
        let dripRect = CGRect(
            x: containerWidth / 2 - dripDiameter / 2,
            y: dripCenterY - dripDiameter / 2,
            width: dripDiameter,
            height: dripDiameter
        )

        // Later phase: toast body grows from the drip while a neck stays attached.
        let bodyPhase = smoothstep(0.28, 1.0, t)
        let bodyW = lerp(max(dripDiameter * 1.05, 36), metrics.expandedWidth, bodyPhase)
        let bodyH = lerp(max(dripDiameter * 0.95, 28), metrics.expandedHeight, bodyPhase)
        // Short overlap under the island so the metaball neck stays concave, not a T-junction.
        let neckGap = lerp(-2, 4, bodyPhase)
        let bodyY = islandRect.maxY + neckGap + lerp(0, dripTravel * 0.35, 1 - bodyPhase)
        // Settled, the body rests BELOW the navigation header (the
        // metrics' settledBodyTop, in canvas coordinates), not in
        // the header band: at the old island + 5 settle the body
        // covered the wordmark and the header capsule on every
        // message (Andrei, 2026-12-18). The neck below spans the
        // whole drop, so the shape stays one piece anchored on
        // the cutout.
        let bodyYSettled = metrics.settledBodyTop - metrics.topPadding
        let bodyRect = CGRect(
            x: (containerWidth - bodyW) / 2,
            y: lerp(bodyY, bodyYSettled, bodyPhase),
            width: bodyW,
            height: bodyH
        )

        // The neck is a centred strand: it starts inside the
        // island and ends inside the body at EVERY morph value,
        // settled included. The old short ellipse stopped at the
        // island's foot (and neckVisible cut out at 0.98), so it
        // could never have bridged the longer drop to the
        // below-header settle.
        let neckW = lerp(dripDiameter * 0.55, min(36, bodyW * 0.22), bodyPhase)
        let neckTop = islandRect.maxY - 14
        let neckRect = CGRect(
            x: containerWidth / 2 - neckW / 2,
            y: neckTop,
            width: neckW,
            height: max(0, bodyRect.minY + 14 - neckTop)
        )

        let dripVisible = t > 0.02 && t < 0.88
        let bodyVisible = t > 0.22
        let neckVisible = t > 0.12

        let canvasHeight = max(
            islandRect.maxY,
            bodyVisible ? bodyRect.maxY : dripRect.maxY,
            neckVisible ? neckRect.maxY : 0
        ) + 16

        return Self(
            canvasHeight: canvasHeight,
            islandRect: islandRect,
            dripRect: dripRect,
            bodyRect: bodyRect,
            neckRect: neckRect,
            dripVisible: dripVisible,
            bodyVisible: bodyVisible,
            neckVisible: neckVisible,
            contentTop: bodyRect.minY,
            bodyWidth: bodyW,
            bodyHeight: bodyH
        )
    }
}

// MARK: - Crisp metaball silhouette

struct IslandGooeyCanvas: View {
    var layout: IslandGooeyLayout
    var fill: Color = .black

    var body: some View {
        IslandMetaballShape(layout: layout)
            .fill(fill)
            .allowsHitTesting(false)
    }
}

struct IslandMetaballShape: Shape {
    var layout: IslandGooeyLayout

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addPath(Capsule(style: .continuous).path(in: layout.islandRect))

        if layout.dripVisible {
            path.addEllipse(in: layout.dripRect)
            if let bridge = MetaballBridge.path(
                c1: CGPoint(x: layout.islandRect.midX, y: layout.islandRect.maxY - layout.islandRect.height * 0.28),
                r1: layout.islandRect.height * 0.42,
                c2: CGPoint(x: layout.dripRect.midX, y: layout.dripRect.midY),
                r2: layout.dripRect.width * 0.5
            ) {
                path.addPath(bridge)
            }
        }

        if layout.bodyVisible {
            path.addPath(Capsule(style: .continuous).path(in: layout.bodyRect))
            // One island→body bridge between two on-axis circles.
            // The old second bridge (drip→body, landing on a small
            // circle inside the wide body) plus the separate neck
            // ellipse stacked three competing outlines at the
            // waist, and the morph read lumpy and asymmetric on
            // device (Andrei, 2026-12-19: the "Link copied"
            // dumbbell). Every primitive here is centred on the
            // cutout's axis and every bridge joins two on-axis
            // circles, so the union is mirror-symmetric about the
            // axis at every morph value. At the settled drop the
            // bridge's reach runs out and the strand alone joins
            // the shapes — by design, not detachment.
            if let bridge = MetaballBridge.path(
                c1: CGPoint(x: layout.islandRect.midX, y: layout.islandRect.maxY - layout.islandRect.height * 0.2),
                r1: layout.islandRect.height * 0.45,
                c2: CGPoint(x: layout.bodyRect.midX, y: layout.bodyRect.minY + layout.bodyRect.height * 0.28),
                r2: min(layout.bodyRect.height * 0.5, layout.bodyRect.width * 0.2)
            ) {
                path.addPath(bridge)
            }
            // The strand itself: a centred capsule from inside
            // the island to inside the body, at every morph value.
            if layout.neckVisible {
                path.addPath(Capsule(style: .continuous).path(in: layout.neckRect))
            }
        }

        return path
    }
}

enum MetaballBridge {
    static func path(
        c1: CGPoint,
        r1: CGFloat,
        c2: CGPoint,
        r2: CGFloat,
        handleSize: CGFloat = 2.35,
        v: CGFloat = 0.5
    ) -> Path? {
        let dx = c2.x - c1.x
        let dy = c2.y - c1.y
        let d = hypot(dx, dy)
        guard r1 > 0.5, r2 > 0.5, d > 0.5 else { return nil }

        let maxDist = r1 + r2 * 2.35
        guard d < maxDist, d > abs(r1 - r2) else { return nil }

        let u1: CGFloat
        let u2: CGFloat
        if d < r1 + r2 {
            u1 = acos(clampedCos(((r1 * r1) + (d * d) - (r2 * r2)) / (2 * r1 * d)))
            u2 = acos(clampedCos(((r2 * r2) + (d * d) - (r1 * r1)) / (2 * r2 * d)))
        } else {
            u1 = 0
            u2 = 0
        }

        let angleBetween = atan2(dy, dx)
        let maxSpread = acos(clampedCos((r1 - r2) / d))
        let angle1 = angleBetween + u1 + (maxSpread - u1) * v
        let angle2 = angleBetween - u1 - (maxSpread - u1) * v
        let angle3 = angleBetween + .pi - u2 - (.pi - u2) * v
        let angle4 = angleBetween - .pi + u2 + (.pi - u2) * v

        let p1 = point(on: c1, radius: r1, angle: angle1)
        let p2 = point(on: c1, radius: r1, angle: angle2)
        let p3 = point(on: c2, radius: r2, angle: angle3)
        let p4 = point(on: c2, radius: r2, angle: angle4)

        let totalRadius = r1 + r2
        let d2Base = min(v * handleSize, hypot(p1.x - p3.x, p1.y - p3.y) / totalRadius)
        let d2 = d2Base * min(1, (d * 2) / totalRadius)

        let h1 = r1 * d2
        let h2 = r2 * d2
        let leftAngle = atan2(p1.y - p4.y, p1.x - p4.x)
        let rightAngle = atan2(p2.y - p3.y, p2.x - p3.x)

        let hp1 = point(on: p1, radius: h1, angle: leftAngle + .pi / 2)
        let hp2 = point(on: p2, radius: h1, angle: rightAngle - .pi / 2)
        let hp3 = point(on: p3, radius: h2, angle: rightAngle - .pi / 2)
        let hp4 = point(on: p4, radius: h2, angle: leftAngle + .pi / 2)

        var path = Path()
        path.move(to: p1)
        path.addCurve(to: p3, control1: hp1, control2: hp3)
        path.addLine(to: p4)
        path.addCurve(to: p2, control1: hp4, control2: hp2)
        path.closeSubpath()
        return path
    }

    private static func point(on center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private static func clampedCos(_ value: CGFloat) -> CGFloat {
        min(1, max(-1, value))
    }
}

// MARK: - Unified toast system

enum ModulaToastTone: Sendable {
    case success, info, warning, error

    var tint: Color {
        switch self {
        case .success: .green
        case .info: .accentColor
        case .warning: .orange
        case .error: .red
        }
    }

    /// Infer tone from the SF Symbol legacy `flash` callers pass.
    static func infer(symbol: String) -> ModulaToastTone {
        if symbol.contains("xmark.octagon") || symbol.contains("exclamationmark.octagon") { return .error }
        if symbol.contains("exclamationmark") || symbol.contains("slash") && symbol.contains("wifi") { return .warning }
        if symbol.contains("checkmark") || symbol.contains("fill") { return .success }
        return .info
    }
}

enum ModulaIslandLane: Int, Sendable {
    case offline = 0
    case session = 1
    case confirmation = 2
    case notification = 3
    case heldError = 4
}

struct ModulaToast: Identifiable, Equatable {
    var id = UUID()
    var message: String
    var symbol: String
    var tone: ModulaToastTone
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
    var count = 1
    var bump = 0
    /// Rich notification copy. When `title` is set the presenters draw the
    /// expanded island (avatar or symbol, title, up to two body lines);
    /// `message` stays the one-line/accessibility summary.
    var title: String? = nil
    var body: String? = nil
    var avatarURL: URL? = nil
    var avatarInitials: String? = nil
    /// Stable identity for coalescing bursts (one chat, one store error)
    /// even when the words change between arrivals.
    var dedupeKey: String? = nil
    /// Tap destination, distinct from the button `action`.
    var onTap: (@MainActor () -> Void)? = nil
    /// Run only when the person puts the item away (swipe, close, the
    /// VoiceOver Dismiss action) -- never on a programmatic clear, so a
    /// store error is cleared exactly once, by its owner.
    var onDismiss: (@MainActor () -> Void)? = nil
    var lane: ModulaIslandLane = .confirmation
    /// No timer at all: leaves on dismissal, its action, or a reset.
    var held = false
    var showsProgress = false
    /// A real fraction only; nil while `showsProgress` is indeterminate.
    var fraction: Double? = nil
    var accessibilityID: String? = nil
    var enqueuedAt = Date()
    /// Account generation this toast was shown under (find 136). A toast
    /// from a previous generation is never presented and its action —
    /// which may capture the previous account's ids — never fires.
    var generation = 0

    static func == (a: ModulaToast, b: ModulaToast) -> Bool {
        a.id == b.id && a.count == b.count && a.bump == b.bump && a.message == b.message
            && a.title == b.title && a.body == b.body && a.symbol == b.symbol
            && a.fraction == b.fraction && a.held == b.held && a.lane == b.lane
            && a.actionTitle == b.actionTitle && a.avatarURL == b.avatarURL
    }

    var isRich: Bool { title != nil }

    /// An action only counts when both presenters can actually render it
    /// as a button. A closure with no (or a blank) title is not a recovery
    /// path, and must never be the reason a toast is held on screen.
    var hasReachableAction: Bool {
        action != nil && !(actionTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum ModulaToastPolicy {
    static func autoDismissDelay(hasReachableAction: Bool,
                                 voiceOverRunning: Bool,
                                 switchControlRunning: Bool) -> Double? {
        if hasReachableAction && (voiceOverRunning || switchControlRunning) { return nil }
        return hasReachableAction ? 4.0 : 2.0
    }

    static func shouldCoalesce(current: ModulaToast,
                               incoming: ModulaToast,
                               assistiveTechRunning: Bool) -> Bool {
        guard current.lane == incoming.lane else { return false }
        let sameKey = current.dedupeKey != nil && current.dedupeKey == incoming.dedupeKey
        // Keyed items coalesce by key alone: two chats saying "ok" are
        // two notifications, and one store's error is never another's.
        if current.dedupeKey != nil || incoming.dedupeKey != nil {
            guard sameKey else { return false }
        } else {
            guard current.message == incoming.message else { return false }
        }
        // Either toast carrying a recovery action keeps them separate:
        // coalescing would replace one Undo closure with the other, or
        // bury an action inside a plain confirmation's timer.
        if assistiveTechRunning && (current.hasReachableAction || incoming.hasReachableAction) {
            return false
        }
        return true
    }

    static func enqueue(_ toast: ModulaToast,
                        into queue: [ModulaToast],
                        assistiveTechRunning: Bool) -> [ModulaToast] {
        var queue = queue
        // A burst under one stable key (three messages in one chat) is
        // one waiting item with the real count and the latest words.
        if let key = toast.dedupeKey,
           let index = queue.firstIndex(where: { $0.dedupeKey == key }) {
            if toast.lane == .heldError {
                queue[index].message = toast.message
                queue[index].onDismiss = toast.onDismiss
                queue[index].action = toast.action
                queue[index].actionTitle = toast.actionTitle
            } else {
                queue[index].count += 1
                queue[index].title = toast.title
                queue[index].body = toast.body
                queue[index].message = toast.message
                queue[index].onTap = toast.onTap
                queue[index].enqueuedAt = toast.enqueuedAt
            }
            return queue
        }
        if assistiveTechRunning && toast.hasReachableAction {
            queue.append(toast)
            return queue
        }
        guard toast.lane != .confirmation
                || !queue.contains(where: { $0.message == toast.message && $0.lane == .confirmation })
        else { return queue }
        if toast.lane.rawValue >= ModulaIslandLane.notification.rawValue {
            // Ahead of plain confirmations, behind anything its own lane
            // or higher already waiting, and never ahead of a recovery.
            let index = queue.firstIndex {
                $0.lane.rawValue < toast.lane.rawValue && !$0.hasReachableAction
            } ?? queue.endIndex
            queue.insert(toast, at: index)
            return queue
        }
        queue.append(toast)
        if assistiveTechRunning {
            // The bound is on plain confirmations alone (review
            // 6382509642). A held error has no button and a
            // notification's tap is not a reachable action, so counting
            // "no action" here evicted a persistent error waiting behind
            // a held Undo -- without dismissal, without clearing its
            // store. Held items, notifications and recoveries are never
            // in the pool.
            let plain = { (item: ModulaToast) in
                item.lane == .confirmation && !item.hasReachableAction && !item.held
            }
            while queue.filter(plain).count > 3,
                  let oldest = queue.firstIndex(where: plain) {
                queue.remove(at: oldest)
            }
        } else if queue.allSatisfy({ $0.lane == .confirmation }) {
            while queue.count > 3 { queue.removeFirst() }
        } else {
            while queue.filter({ $0.lane == .confirmation }).count > 3,
                  let oldest = queue.firstIndex(where: { $0.lane == .confirmation }) {
                queue.remove(at: oldest)
            }
        }
        return queue
    }

    // MARK: Island lanes (2026-12-16)

    /// The toast-shaped timer rule. Held items are never timed; a
    /// notification the person can open is not timed under assistive
    /// tech either (the same promise an Undo already had), and sighted
    /// it gets long enough to read two lines and decide.
    static func autoDismissDelay(for toast: ModulaToast,
                                 voiceOverRunning: Bool,
                                 switchControlRunning: Bool) -> Double? {
        if toast.held { return nil }
        let assistive = voiceOverRunning || switchControlRunning
        if assistive && (toast.hasReachableAction || toast.onTap != nil) { return nil }
        if toast.lane == .notification { return 5.0 }
        return autoDismissDelay(hasReachableAction: toast.hasReachableAction,
                                voiceOverRunning: voiceOverRunning,
                                switchControlRunning: switchControlRunning)
    }

    /// A held error or a real notification takes the island from a plain
    /// confirmation; the confirmation is re-queued, never dropped. An
    /// assistive-held recovery action is never preempted.
    static func shouldPreempt(current: ModulaToast, incoming: ModulaToast,
                              assistiveTechRunning: Bool) -> Bool {
        guard incoming.lane.rawValue > current.lane.rawValue else { return false }
        if assistiveTechRunning && current.hasReachableAction { return false }
        return true
    }

    /// Stale low-priority items waiting behind a held error are dropped
    /// rather than replayed minutes later. Held items and recovery
    /// actions never expire.
    static func pruneStale(_ queue: [ModulaToast], now: Date) -> [ModulaToast] {
        queue.filter { toast in
            if toast.held || toast.hasReachableAction { return true }
            let age = now.timeIntervalSince(toast.enqueuedAt)
            return toast.lane == .notification ? age <= 60 : age <= 15
        }
    }

    // MARK: Sessions

    /// Begin (or join) an ongoing session. Joining the same id is the
    /// rapid-refresh coalesce: one island item, one token, a holder
    /// count, so the first finisher cannot end the second's refresh.
    static func beginSession(id: String, title: String, symbol: String,
                             generation: Int, in sessions: [ModulaIslandSession])
        -> (sessions: [ModulaIslandSession], token: UUID) {
        var sessions = sessions.filter { $0.generation == generation }
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            sessions[index].holders += 1
            sessions[index].suppressed = false
            return (sessions, sessions[index].token)
        }
        let session = ModulaIslandSession(id: id, title: title, symbol: symbol,
                                          generation: generation)
        sessions.append(session)
        return (sessions, session.token)
    }

    /// End one holder. A stale token (an earlier episode of the same id,
    /// or a previous account) ends nothing.
    static func endSession(id: String, token: UUID,
                           in sessions: [ModulaIslandSession]) -> [ModulaIslandSession] {
        var sessions = sessions
        guard let index = sessions.firstIndex(where: { $0.id == id && $0.token == token })
        else { return sessions }
        sessions[index].holders -= 1
        if sessions[index].holders <= 0 { sessions.remove(at: index) }
        return sessions
    }

    static func updateSession(id: String, title: String?, fraction: Double??,
                              in sessions: [ModulaIslandSession]) -> [ModulaIslandSession] {
        var sessions = sessions
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return sessions }
        if let title { sessions[index].title = title }
        if let fraction { sessions[index].fraction = fraction.map { min(max($0, 0), 1) } }
        return sessions
    }
}

struct ModulaIslandSession: Identifiable, Equatable {
    var id: String
    var title: String
    var symbol: String
    var fraction: Double? = nil
    var holders = 1
    var generation: Int
    var token = UUID()
    var toastID = UUID()
    /// Swiped away by the person; the work continues, the island rests.
    var suppressed = false

    var toast: ModulaToast {
        ModulaToast(id: toastID, message: title, symbol: symbol, tone: .info,
                    dedupeKey: "session.\(id)", lane: .session,
                    showsProgress: true, fraction: fraction, generation: generation)
    }
}

@MainActor
final class ModulaToastCenter {
    static let shared = ModulaToastCenter()

    private(set) var current: ModulaToast?
    private var queue: [ModulaToast] = []
    private(set) var sessions: [ModulaIslandSession] = []
    private(set) var offline = false
    private var offlineSuppressed = false
    private var offlineToastID = UUID()
    @ObservationIgnored private var identityKey: String?
    @ObservationIgnored private var identityKeyLearned = false
    /// Recent notification event ids, so the socket and a foreground
    /// push carrying the same message show it once, not as a burst of two.
    @ObservationIgnored private var seenNotificationEvents: [String] = []
    private var timer: Task<Void, Never>?
    /// The item `advance()` removed from the queue and is sleeping
    /// before presenting, and that sleeping task. Tracked so a held
    /// error cleared in the gap (its screen left) is cancelled rather
    /// than presented afterwards (review 6382509642).
    @ObservationIgnored private var pendingAdvance: ModulaToast?
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    /// Which banner instances currently own each held-error key. Two
    /// screens can share one key and store (Channels list/detail,
    /// InMail inbox/thread); the item leaves only when the last owner
    /// goes, so a disappearing instance can never clear the item
    /// another just presented, whatever SwiftUI's order.
    @ObservationIgnored private var heldErrorOwners: [String: Set<UUID>] = [:]
    private(set) var paused = false
    /// Bumped on every account change. Purging current/queue is not quite
    /// enough on its own: a dismiss already sleeping between toasts, or a
    /// timer already armed, holds the old toast outside both — the
    /// generation check is what stops those landing under the next account.
    private(set) var generation = 0
    @ObservationIgnored private var assistiveTechObservers: [NSObjectProtocol] = []

    init() {
        // The hold is a live condition, not a present-time snapshot:
        // switching VoiceOver or Switch Control on must stop a timer
        // already counting down an Undo, and switching it off must let
        // a held toast time out normally instead of sitting there.
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification,
                     UIAccessibility.switchControlStatusDidChangeNotification] {
            assistiveTechObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.restartTimer() }
                }
            )
        }
    }

    private var assistiveTechRunning: Bool {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }

    /// Find 136: nothing a previous account queued, paused or armed may
    /// appear — or run its Undo closure — under the next one.
    func resetForAccountChange() {
        generation &+= 1
        timer?.cancel()
        timer = nil
        advanceTask?.cancel()
        advanceTask = nil
        pendingAdvance = nil
        heldErrorOwners = [:]
        current = nil
        queue = []
        sessions = []
        seenNotificationEvents = []
        offlineSuppressed = false
        paused = false
    }

    /// An acting-identity switch is a reset too: a notification composed
    /// under one identity never survives into another. The first key
    /// learned at launch resets nothing.
    func setIdentityKey(_ key: String?) {
        guard identityKeyLearned else {
            identityKeyLearned = true
            identityKey = key
            return
        }
        guard identityKey != key else { return }
        identityKey = key
        resetForAccountChange()
    }

    /// What the island shows right now: the timed/held item first, then
    /// the newest ongoing session, then the offline floor. Observed only
    /// by the toast window -- never by Home or any list.
    var visible: ModulaToast? {
        if let current { return current }
        if let session = sessions.last(where: { !$0.suppressed && $0.generation == generation }) {
            return session.toast
        }
        guard offline, !offlineSuppressed else { return nil }
        return ModulaToast(id: offlineToastID,
                           message: "You're offline. Showing saved content",
                           symbol: "wifi.slash", tone: .warning,
                           dedupeKey: "offline", lane: .offline,
                           generation: generation)
    }

    func show(_ message: String, symbol: String, tone: ModulaToastTone? = nil,
              actionTitle: String? = nil, action: (@MainActor () -> Void)? = nil) {
        let resolvedTone = tone ?? ModulaToastTone.infer(symbol: symbol)
        admit(ModulaToast(message: message, symbol: symbol, tone: resolvedTone,
                          actionTitle: actionTitle, action: action, generation: generation))
    }

    /// Device-local switch for the notification lane only (Settings ->
    /// Notifications -> Push). Errors, refresh and confirmations are the
    /// app answering the person, so they are never gated by it.
    nonisolated static let inAppBannersKey = "settings.notifications.inAppBanners"
    static var inAppBannersEnabled: Bool {
        UserDefaults.standard.object(forKey: inAppBannersKey) as? Bool ?? true
    }

    /// A real notification: an incoming message, a foreground push.
    /// Callers compose and vet the copy (preview setting, quiet hours,
    /// lock); the centre only lanes, coalesces and times it.
    /// Returns whether an item was actually admitted, so a foreground
    /// push dropped for banners-off or an already-seen event does not
    /// still play its sound over nothing.
    @discardableResult
    func notify(title: String, body: String?, symbol: String = "bell.fill",
                avatarURL: URL? = nil, avatarInitials: String? = nil,
                dedupeKey: String, eventID: String? = nil,
                onTap: (@MainActor () -> Void)? = nil) -> Bool {
        guard Self.inAppBannersEnabled else { return false }
        if let eventID {
            guard !seenNotificationEvents.contains(eventID) else { return false }
            seenNotificationEvents.append(eventID)
            if seenNotificationEvents.count > 64 { seenNotificationEvents.removeFirst(seenNotificationEvents.count - 64) }
        }
        let summary = body.map { $0.isEmpty ? title : "\(title). \($0)" } ?? title
        admit(ModulaToast(message: summary, symbol: symbol, tone: .info,
                          title: title, body: body, avatarURL: avatarURL,
                          avatarInitials: avatarInitials, dedupeKey: dedupeKey,
                          onTap: onTap, lane: .notification, generation: generation))
        return true
    }

    /// A store failure that stays until the person puts it away. The same
    /// key updates in place; `onDismiss` clears the owning store.
    func showHeldError(key: String, message: String,
                       symbol: String = "exclamationmark.triangle",
                       accessibilityID: String? = nil,
                       actionTitle: String? = nil,
                       action: (@MainActor () -> Void)? = nil,
                       owner: UUID? = nil,
                       onDismiss: (@MainActor () -> Void)? = nil) {
        if let owner { heldErrorOwners[key, default: []].insert(owner) }
        if var pending = pendingAdvance, pending.dedupeKey == key, pending.lane == .heldError {
            // Already captured by a sleeping advance: update that item
            // in place rather than presenting a second copy beside it.
            pending.message = message
            pending.onDismiss = onDismiss
            pending.action = action
            pending.actionTitle = actionTitle
            pendingAdvance = pending
            return
        }
        if var shown = current, shown.dedupeKey == key, shown.lane == .heldError {
            shown.message = message
            shown.onDismiss = onDismiss
            shown.action = action
            shown.actionTitle = actionTitle
            current = shown
            return
        }
        admit(ModulaToast(message: message, symbol: symbol, tone: .error,
                          actionTitle: actionTitle, action: action,
                          dedupeKey: key, onDismiss: onDismiss,
                          lane: .heldError, held: true,
                          accessibilityID: accessibilityID, generation: generation))
    }

    /// The owning screen left, or its error resolved: drop the held item
    /// without running its dismissal (the store is not the person's tap).
    /// With an owner token the item drops only when the last owner of
    /// the key goes; a stale token (a previous account's banner) removes
    /// nothing another owner still holds. An item already captured by a
    /// sleeping advance is cancelled in the gap, never presented after
    /// its screen left, and the queue moves on without it.
    func clearHeldError(key: String, owner: UUID? = nil) {
        if let owner {
            heldErrorOwners[key]?.remove(owner)
            if let remaining = heldErrorOwners[key], !remaining.isEmpty { return }
        }
        heldErrorOwners[key] = nil
        queue.removeAll { $0.dedupeKey == key && $0.lane == .heldError }
        if let pending = pendingAdvance, pending.dedupeKey == key, pending.lane == .heldError {
            advanceTask?.cancel()
            advanceTask = nil
            pendingAdvance = nil
            if current == nil { advance() }
            return
        }
        guard let shown = current, shown.dedupeKey == key, shown.lane == .heldError else { return }
        timer?.cancel()
        current = nil
        advance()
    }

    // MARK: Sessions

    @discardableResult
    func beginSession(id: String, title: String, symbol: String = "arrow.clockwise") -> UUID {
        let isNew = !sessions.contains { $0.id == id }
        let result = ModulaToastPolicy.beginSession(
            id: id, title: title, symbol: symbol, generation: generation, in: sessions)
        sessions = result.sessions
        if isNew { AccessibilityNotification.Announcement(title).post() }
        return result.token
    }

    func updateSession(id: String, title: String? = nil, fraction: Double?? = nil) {
        // Progress callbacks fire often, including with no session up
        // or no change; assigning the array anyway invalidates the
        // toast window for nothing.
        let updated = ModulaToastPolicy.updateSession(id: id, title: title,
                                                      fraction: fraction, in: sessions)
        if updated != sessions { sessions = updated }
    }

    func endSession(id: String, token: UUID) {
        sessions = ModulaToastPolicy.endSession(id: id, token: token, in: sessions)
    }

    /// One real refresh in the island, ending neutrally: the stores
    /// swallow their own errors, so completion here never claims
    /// "Updated", a count, or success the caller did not prove.
    ///
    /// The work itself is never delayed -- this returns the moment it
    /// finishes. The *presentation* has a floor, though: #901 had
    /// none, the morph took longer than a fast Home refresh, and on
    /// Andrei's phone refresh looked exactly like before
    /// (2026-12-17). A session that cannot finish arriving is not a
    /// presentation; the island completes its morph, holds a beat,
    /// then melts back on its own task.
    func runRefresh(id: String = "refresh", title: String = "Refreshing",
                    minimumPresentation: Double = 1.05,
                    _ action: () async -> Void) async {
        let token = beginSession(id: id, title: title)
        let started = Date()
        await action()
        let remaining = minimumPresentation - Date().timeIntervalSince(started)
        guard remaining > 0 else {
            endSession(id: id, token: token)
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(remaining * 1000)))
            self?.endSession(id: id, token: token)
        }
    }

    func setOffline(_ value: Bool) {
        guard offline != value else { return }
        offline = value
        offlineSuppressed = false
        if value { offlineToastID = UUID() }
    }

    /// One burst item with the real count and the latest words, whether
    /// it is on the island now or captured by a sleeping advance.
    private func coalesced(_ existing: ModulaToast, with toast: ModulaToast) -> ModulaToast {
        var shown = existing
        shown.count += 1
        shown.bump += 1
        if toast.hasReachableAction { shown.action = toast.action; shown.actionTitle = toast.actionTitle }
        if toast.lane == .notification {
            shown.title = toast.title
            shown.body = toast.body
            shown.message = toast.message
            shown.onTap = toast.onTap
            shown.avatarURL = toast.avatarURL
            shown.avatarInitials = toast.avatarInitials
        }
        return shown
    }

    /// A preempting arrival must not jump over its own burst (review
    /// 6383334654). `admit` coalesces against the shown or pending
    /// item, and `enqueue` merges a waiting same-key item, but the
    /// preempt paths did neither for the queue: a chat whose first
    /// message queued behind a paused confirmation (or behind a
    /// pending recovery) showed the second message with count 1,
    /// then replayed the stale first one afterwards. Take every
    /// queued item under the same key and lane out of the queue
    /// before presenting, and for a notification carry its real
    /// count into the latest words. A held error keeps the incoming
    /// item as it is, exactly as its in-place updates do -- errors
    /// are not a burst count.
    private func absorbingQueuedSameKey(_ toast: ModulaToast) -> ModulaToast {
        guard let key = toast.dedupeKey else { return toast }
        let queued = queue.filter { $0.dedupeKey == key && $0.lane == toast.lane }
        guard !queued.isEmpty else { return toast }
        queue.removeAll { $0.dedupeKey == key && $0.lane == toast.lane }
        var merged = toast
        if toast.lane == .notification {
            merged.count += queued.reduce(0) { $0 + $1.count }
        }
        return merged
    }

    private func admit(_ toast: ModulaToast) {
        if let shown = current, shown.generation == generation,
           ModulaToastPolicy.shouldCoalesce(current: shown, incoming: toast,
                                            assistiveTechRunning: assistiveTechRunning) {
            current = coalesced(shown, with: toast)
            HapticEngine.shared.play(.selection)
            restartTimer()
            return
        }
        if let shown = current {
            if !paused, ModulaToastPolicy.shouldPreempt(
                current: shown, incoming: toast, assistiveTechRunning: assistiveTechRunning) {
                timer?.cancel()
                let arrival = absorbingQueuedSameKey(toast)
                queue.insert(shown, at: 0)
                present(arrival)
                return
            }
            queue = ModulaToastPolicy.enqueue(toast, into: queue,
                                               assistiveTechRunning: assistiveTechRunning)
            return
        }
        if let pending = pendingAdvance {
            // The 260 ms gap is not an empty island (review 6382664191):
            // the pending item already owns it, so an arrival here is
            // laned against that item exactly as it would be against a
            // shown one. Presenting it merely because `current` is nil
            // let a dismissal inside the gap run advance() a second
            // time and overwrite the single pending slot, losing a held
            // error outright -- neither shown, queued, nor dismissed.
            if pending.generation == generation,
               ModulaToastPolicy.shouldCoalesce(current: pending, incoming: toast,
                                                assistiveTechRunning: assistiveTechRunning) {
                // A burst continuing into the gap stays one item with
                // the real count; the sleeping task presents the
                // tracked value, so the latest words are what shows.
                pendingAdvance = coalesced(pending, with: toast)
                return
            }
            if !paused, ModulaToastPolicy.shouldPreempt(
                current: pending, incoming: toast, assistiveTechRunning: assistiveTechRunning) {
                // A higher lane in the gap -- a held error over a pending
                // confirmation -- takes the island now, and the pending
                // item goes back to the head of the queue, never dropped.
                // shouldPreempt already refuses an assistive-held
                // recovery, and a paused island is not preempted either,
                // so both keep their place and the arrival queues below.
                advanceTask?.cancel()
                advanceTask = nil
                pendingAdvance = nil
                let arrival = absorbingQueuedSameKey(toast)
                queue.insert(pending, at: 0)
                present(arrival)
                return
            }
            queue = ModulaToastPolicy.enqueue(toast, into: queue,
                                               assistiveTechRunning: assistiveTechRunning)
            return
        }
        present(toast)
    }

    private func present(_ toast: ModulaToast) {
        guard toast.generation == generation else { return }
        current = toast
        let announcement = toast.hasReachableAction
            ? toast.actionTitle.map { "\(toast.message). \($0) available" } ?? toast.message
            : toast.message
        AccessibilityNotification.Announcement(announcement).post()
        switch toast.tone {
        case .error, .warning: HapticEngine.shared.play(.lightImpact)
        default: HapticEngine.shared.play(.selection)
        }
        restartTimer()
    }

    private func restartTimer() {
        timer?.cancel()
        guard !paused, let toast = current else { return }
        // Nil is the held case: no timer is armed at all, rather than a
        // longer one. Re-evaluated on every assistive-tech status change.
        guard let hold = ModulaToastPolicy.autoDismissDelay(
            for: toast,
            voiceOverRunning: UIAccessibility.isVoiceOverRunning,
            switchControlRunning: UIAccessibility.isSwitchControlRunning
        ) else { return }
        let id = toast.id
        let armed = generation
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(hold))
            guard !Task.isCancelled, let self, self.generation == armed, self.current?.id == id else { return }
            self.expireCurrent()
        }
    }

    func setPaused(_ value: Bool) {
        paused = value
        if value { timer?.cancel() } else { restartTimer() }
    }

    /// The timer ran out: the item leaves, but nobody dismissed it, so a
    /// store's error is never cleared from here (held items have no timer
    /// anyway; this keeps the two doors distinct).
    private func expireCurrent() {
        timer?.cancel()
        current = nil
        advance()
    }

    func dismiss() {
        guard let shown = current else {
            // A session or the offline floor was swiped away: the work
            // and the state continue, the island rests until they change.
            if let index = sessions.lastIndex(where: { !$0.suppressed }) {
                sessions[index].suppressed = true
            } else if offline {
                offlineSuppressed = true
            }
            return
        }
        timer?.cancel()
        current = nil
        if shown.generation == generation { shown.onDismiss?() }
        advance()
    }

    private func advance() {
        // One pending slot, one owner (review 6382664191): until the
        // sleeping task presents its item, or a clear or reset cancels
        // it, no second advance may remove the next queued item and
        // overwrite the slot -- the first task would wake to a different
        // id, return, and its item would be gone without a dismissal.
        guard pendingAdvance == nil else { return }
        queue.removeAll { $0.generation != generation }
        queue = ModulaToastPolicy.pruneStale(queue, now: Date())
        guard !queue.isEmpty else { return }
        let next = queue.removeFirst()
        pendingAdvance = next
        let armed = generation
        advanceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            // An account change during the gap drops `next` outright — it
            // is not re-queued behind the next account's toasts. So does
            // a held-error clear in the gap: the pending item must still
            // be this one, and the value presented is the tracked one,
            // so an in-place update during the sleep is what shows.
            guard !Task.isCancelled, let self, self.generation == armed,
                  let pending = self.pendingAdvance, pending.id == next.id,
                  pending.generation == armed else { return }
            self.pendingAdvance = nil
            self.advanceTask = nil
            guard self.current == nil else { self.queue.insert(pending, at: 0); return }
            self.present(pending)
        }
    }

    func performAction() {
        // The closure captures ids from the account that showed the toast;
        // a stale one is dropped, never run under whoever signed in since.
        guard let toast = current, toast.generation == generation else {
            current = nil
            return
        }
        toast.action?()
        dismiss()
    }

    /// Tap opens the destination the notification was composed with.
    func performTap() {
        guard let toast = current, toast.generation == generation, let onTap = toast.onTap else { return }
        timer?.cancel()
        current = nil
        onTap()
        advance()
    }
}

private struct IslandBannerLeadingMark: View {
    var symbol: String

    var body: some View {
        let tone = ModulaToastTone.infer(symbol: symbol)
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(tone.tint)
            .symbolRenderingMode(.hierarchical)
            .frame(width: 30, height: 30)
            .background(Circle().fill(tone.tint.opacity(0.28)))
    }
}

/// The one island item both presenters draw: the black Dynamic Island
/// morph and the glass fallback (no island, Reduce Motion, landscape).
/// Message and buttons stay separate accessibility elements -- they used
/// to be combined into one static text, which left the Undo button
/// inside it unreachable by VoiceOver and Switch Control while the
/// announcement promised it. The symbol is decorative and the repeat
/// count is folded into the label, so the tree is the words, then the
/// buttons. No AppEnvironment is read here: it needs none,
/// and the avatar is cache-only for exactly that reason.
struct ModulaIslandToastContent: View {
    var toast: ModulaToast
    var center: ModulaToastCenter
    /// True on the black island material, false on the glass pill.
    var dark: Bool
    var calm: Bool
    var maxWidth: CGFloat

    private var primary: Color { dark ? .white : .primary }
    private var secondary: Color { dark ? .white.opacity(0.72) : .secondary }

    var body: some View {
        // Telegram's banner discipline: the circular mark (photo,
        // initials or tone disc) is optically centred against the
        // words at any height — one clean row, never top-hung.
        HStack(alignment: .center, spacing: 10) {
            leading
            words
            if toast.count > 1 {
                Text("×\(toast.count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(secondary)
                    .contentTransition(.numericText())
                    .accessibilityHidden(true)
            }
            if toast.hasReachableAction, let title = toast.actionTitle {
                Button(title) { center.performAction() }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    // A real pill, not bare text floating on the
                    // material: on the black island a quiet white
                    // capsule, on glass a soft accent wash.
                    .background(Capsule().fill(dark ? Color.white.opacity(0.16)
                                                  : Color.accentColor.opacity(0.12)))
                    .contentShape(Capsule())
                    .padding(.leading, ModulaSpacing.xxs)
                    .accessibilityIdentifier("shell.toast.action")
                    .accessibilityAction(named: "Dismiss") { center.dismiss() }
            }
            if toast.held {
                Button { center.dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("shell.toast.dismiss")
            }
        }
        .padding(.horizontal, toast.isRich ? 14 : ModulaLayout.contentInset)
        .padding(.vertical, toast.isRich ? 10 : 0)
        .frame(minWidth: toast.showsProgress ? 196 : nil, minHeight: toast.showsProgress ? 52 : 46)
        .frame(maxWidth: maxWidth)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture { if toast.onTap != nil { center.performTap() } }
    }

    @ViewBuilder
    private var leading: some View {
        if toast.showsProgress {
            progressMark
                .accessibilityHidden(true)
        } else if toast.isRich, toast.avatarURL != nil || toast.avatarInitials != nil {
            IslandCachedAvatar(url: toast.avatarURL, initials: toast.avatarInitials ?? "",
                               dark: dark)
                .accessibilityHidden(true)
        } else {
            // The tone chip: the symbol sits in a soft disc of its
            // own tone, so the row opens with a designed mark
            // instead of a bare glyph floating on the material.
            Image(systemName: toast.symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(toast.tone.tint)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 30, height: 30)
                .background(Circle().fill(toast.tone.tint.opacity(dark ? 0.28 : 0.15)))
                .contentTransition(calm ? .identity : .symbolEffect(.replace))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var progressMark: some View {
        if let fraction = toast.fraction {
            // A real fraction, drawn as a ring; never a percentage the
            // feed did not send.
            ZStack {
                Circle().stroke(secondary.opacity(0.35), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(fraction, 0.02))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
            .animation(calm ? nil : .easeOut(duration: 0.2), value: fraction)
        } else {
            ProgressView()
                .controlSize(.regular)
                .tint(dark ? .white : Color.accentColor)
        }
    }

    @ViewBuilder
    private var words: some View {
        if let title = toast.title {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                if let body = toast.body, !body.isEmpty {
                    Text(body)
                        .font(.subheadline)
                        .foregroundStyle(secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(toast.accessibilityID ?? "shell.toast")
            .accessibilityAddTraits(toast.onTap == nil ? [] : .isButton)
            .accessibilityAction { if toast.onTap != nil { center.performTap() } }
            .accessibilityAction(named: "Dismiss") { center.dismiss() }
        } else {
            Text(toast.message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primary)
                .lineLimit(toast.held ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(label)
                .accessibilityIdentifier(toast.accessibilityID ?? "shell.toast")
                .accessibilityAction(named: "Dismiss") { center.dismiss() }
        }
    }

    private var label: String {
        toast.count > 1 ? "\(toast.message), ×\(toast.count)" : toast.message
    }
}

private struct IslandCachedAvatar: View {
    var url: URL?
    var initials: String
    var dark: Bool

    var body: some View {
        Group {
            if let url, let image = ModulaRemoteImageCache.shared.image(for: "avatar:\(url.path)") {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Circle()
                    .fill(Color.accentColor.opacity(dark ? 0.35 : 0.18))
                    .overlay(
                        Text(initials.isEmpty ? "m" : initials)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(dark ? .white : Color.accentColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    )
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(Circle())
    }
}

/// Which presenter a toast takes, kept pure so the matrix can be
/// proved without a phone. On a Dynamic Island device in portrait
/// the island always presents: the gooey morph when motion is
/// allowed, the settled island body (fade only) when the motion
/// policy is reduced. The detached glass pill remains for
/// notch/bar devices and for landscape, where the island sits on
/// the side and cannot host a top-centre item.
enum ModulaToastPresenterChoice: Equatable {
    case islandMorph
    case islandSettled
    case glass

    static func resolve(style: IslandBannerMetrics.Style, calm: Bool, portrait: Bool) -> Self {
        guard style == .island, portrait else { return .glass }
        return calm ? .islandSettled : .islandMorph
    }
}

// MARK: - Island toast geometry

enum IslandToastGeometry {
    /// How far past settled the expansion spring's overshoot may
    /// carry the geometry. The spring itself settles near 0.06;
    /// the cap keeps a wild value from blowing the shape up.
    static let maxOvershoot: CGFloat = 0.16

    struct Layout: Equatable {
        /// The hardware seed rect: the shape at morph 0.
        var island: CGRect
        /// The ONE silhouette at this morph value: a capsule that
        /// is the island itself at morph 0 and the settled pill at
        /// morph 1. Its top edge starts on the seed's top line and
        /// travels to the researched settle anchor (safe-area
        /// top + 8) as the morph completes -- one shape the whole
        /// way, never a second shape hung below it on a strand.
        var body: CGRect
        var stretch: CGFloat
        var widen: CGFloat
        /// 0 at rest and at settled, 1 mid-flow: the shape is
        /// travelling, not parked.
        var flow: CGFloat
        /// Spring overshoot past settled (0 at and below morph 1).
        var overshoot: CGFloat
    }

    /// The content's top edge: the seed's top line at morph 0,
    /// the researched settle anchor (metrics.settledBodyTop:
    /// safe-area top + 8) at morph 1, interpolated between.
    /// History: the pre-Draft-6 body travelled to safe-area
    /// + 52 on a neck strand and hung over the feed tab row;
    /// Draft 6/7 pinned the top to the seed line (11 pt) and
    /// the settled capsule sat in the status/cutout band --
    /// the system island's anchor, not an app banner's
    /// (Andrei, Draft 7: "sits way to high", 2026-12-19).
    /// The spring's overshoot goes into the capsule's size,
    /// never into a dip past the settle anchor.
    static func bodyTop(metrics: IslandBannerMetrics, morph: CGFloat) -> CGFloat {
        let t = min(max(morph, 0), 1)
        return metrics.topPadding + (metrics.settledBodyTop - metrics.topPadding) * t
    }

    static func resolve(metrics: IslandBannerMetrics, containerWidth: CGFloat,
                        bodySize: CGSize, morph: CGFloat, bump: CGFloat = 1) -> Layout {
        let island = CGRect(x: (containerWidth - metrics.seedWidth) / 2, y: metrics.topPadding,
                            width: metrics.seedWidth, height: metrics.seedHeight)
        let t = min(max(morph, 0), 1)
        let over = min(max(morph - 1, 0), maxOvershoot)
        // Stretch leads, widen trails: the capsule lengthens a
        // breath first, then spreads sideways into the toast.
        // Both interpolate the ONE body rect between the seed
        // rect and the settled pill rect -- there is no neck, no
        // bead and no second shape for a waist to form between.
        let stretch = smoothstepToast(0, 0.5, t)
        let widen = smoothstepToast(0.32, 1, t)
        let flow = sin(.pi * t)
        // Mid-flow the capsule runs a little long and wide --
        // liquid under tension -- and the overshoot swells it
        // once more before it settles into the pinned settled
        // shape.
        let swell = 1 + flow * 0.03 + over * 0.5
        let w = (island.width + (bodySize.width - island.width) * widen) * bump * swell
        let h = (island.height + (bodySize.height - island.height) * stretch) * (1 + over * 0.35)
            + flow * 5 * stretch
        let body = CGRect(x: (containerWidth - w) / 2,
                          y: bodyTop(metrics: metrics, morph: morph),
                          width: w, height: h)
        return Layout(island: island, body: body,
                      stretch: stretch, widen: widen, flow: flow, overshoot: over)
    }
}

private struct IslandToastMorph: View, @MainActor Animatable {
    var metrics: IslandBannerMetrics
    var containerWidth: CGFloat
    var bodySize: CGSize
    var morph: CGFloat
    var bump: CGFloat

    var animatableData: CGFloat {
        get { morph }
        set { morph = newValue }
    }

    var body: some View {
        let layout = IslandToastGeometry.resolve(
            metrics: metrics, containerWidth: containerWidth,
            bodySize: bodySize, morph: morph, bump: bump)
        let body = layout.body
        // One capsule, drawn exactly as the geometry resolves
        // it -- no blur, no alpha threshold. The old composite
        // (island + body + neck strand + bead, fused under a
        // blur of 8 and a 0.5 threshold) fattened the 125 x 37
        // seed past the real cutout and pinched the strand
        // into a waist with concave notches on both sides
        // (Andrei, Draft 6, 2026-12-19). A single rounded rect
        // renders at exactly the resolved size at every morph
        // value: at rest the seed IS the cutout, mid-morph it
        // is one growing capsule, and settled it is the pill.
        Path(roundedRect: body, cornerRadius: body.height / 2)
            .fill(.black)
            .frame(width: containerWidth, height: body.maxY + 30)
            .frame(maxWidth: .infinity, alignment: .top)
            .accessibilityHidden(true)
    }
}

private func smoothstepToast(_ e0: CGFloat, _ e1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = min(max((x - e0) / (e1 - e0), 0), 1)
    return t * t * (3 - 2 * t)
}

// MARK: - Island host: one surface, in the app's own window

/// The one island presentation surface, mounted at the app root in the
/// app's own window. It replaces three predecessors at once: the
/// separate alert-level toast window (ModulaToastWindow +
/// ModulaToastHost + IslandToastPresenter), the shell banner host
/// (ModulaIslandBannerHost — never actually mounted anywhere; every
/// `flash` already routed to the toast centre), and the pull overlay
/// host (ModulaPullOverlayHost).
///
/// Why the rewrite (diagnosis, 2026-12-19): the old presenter's
/// springs were proved working in a clean simulator run — the
/// silhouette's measured area sweeps through intermediate values
/// (4,290 → 6,570 → 9,316 → 13,450 pt²) as it pours. But the
/// presentation lived in a foreign hosting root (a passthrough
/// UIWindow with its own UIHostingController, no app environment),
/// and its reduced-motion path set the morph to settled instantly
/// and faded the finished silhouette over 0.16 s — perceptually no
/// animation at all, which is exactly what a phone in any
/// reduced-motion state (system Reduce Motion, Modula's Extra
/// motion reduction, Passenger Calm) reported on every build.
/// Here the surface lives in the app's real hierarchy: the
/// environment it reads is the app's own, the calm decision is the
/// app's one motion policy evaluated in the window the person is
/// looking at, and the calm presentation is a visible fade of the
/// settled silhouette — calm, not a cut.
///
/// One morph, one spring: `morph` is the only animated value, its
/// target is a pure function of what the centre is showing, and
/// every arrival, swap and dismissal travels through the same two
/// springs. The pull seed and the toast share this surface, so a
/// pull that commits a refresh hands over to the session toast on
/// the same island instead of cutting between two hosts.
struct ModulaIslandHost: View {
    @State private var center = ModulaToastCenter.shared
    private var pullCenter = ModulaPullOverlayCenter.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    @State private var displayed: ModulaToast?
    @State private var morph: CGFloat = 0
    @State private var contentSize = CGSize(width: 200, height: 44)
    @State private var generation = 0
    @State private var bumpScale: CGFloat = 1
    @State private var calmOpacity: Double = 0
    @GestureState private var drag: CGFloat = 0

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    /// The host ignores the safe area so the seed can sit on the
    /// hardware cutout, which makes its own GeometryReader report a
    /// zero top inset (verified live on the simulator, 2026-12-19:
    /// safeTop printed 0.0, so the metrics silently resolved to the
    /// home-button bar style and the settle anchor floored at
    /// 20 + 8 = 28 pt, inside the cutout band). The window still
    /// knows the real inset; the metrics and the send layer are
    /// resolved against it.
    private var hostSafeAreaTop: CGFloat {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        let window = windows.first(where: \.isKeyWindow) ?? windows.first
        return window?.safeAreaInsets.top ?? 0
    }

    var body: some View {
        GeometryReader { geo in
            let safeTop = max(geo.safeAreaInsets.top, hostSafeAreaTop)
            let metrics = IslandBannerMetrics.resolve(
                safeAreaTop: safeTop,
                containerWidth: geo.size.width)
            ZStack(alignment: .top) {
                pullLayer(metrics: metrics, containerWidth: geo.size.width)
                toastLayer(metrics: metrics, containerWidth: geo.size.width)
                IslandSendLayer(size: geo.size, safeTop: safeTop, calm: calm)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("shell.islandHost")
    }

    // MARK: Toast island

    @ViewBuilder
    private func toastLayer(metrics: IslandBannerMetrics, containerWidth: CGFloat) -> some View {
        // Swiping up pulls the toast back toward the island.
        let pull = !calm && drag < 0 ? max(0, 1 + drag / 140) : 1
        let m = morph * pull
        ZStack(alignment: .top) {
            if let toast = displayed {
                IslandToastMorph(metrics: metrics, containerWidth: containerWidth,
                                 bodySize: contentSize, morph: m, bump: bumpScale)
                    .allowsHitTesting(false)
                content(toast, containerWidth: containerWidth)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { contentSize = $0 }
                    .opacity(Double(smoothstepToast(0.5, 0.88, m)))
                    .blur(radius: (1 - smoothstepToast(0.5, 0.92, m)) * 5)
                    .scaleEffect(bumpScale * (0.9 + 0.1 * smoothstepToast(0.45, 1, m)), anchor: .top)
                    .padding(.top, IslandToastGeometry.bodyTop(metrics: metrics, morph: m))
                    .gesture(swipe)
                    .onLongPressGesture(minimumDuration: 0.05, maximumDistance: 30, pressing: { center.setPaused($0) }, perform: {})
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Calm: the settled silhouette fades as one shape; there is
        // no morph for the fade to travel through. The fade is slow
        // enough to read as a fade — the old window's 0.16 s read as
        // a cut, which is why a calm phone looked broken.
        .opacity(calm ? calmOpacity : 1)
        .onAppear { sync(center.visible) }
        // Find 136: `displayed` outlives `current` by the closing morph, so
        // an account change cuts it at once rather than fading the previous
        // account's words out over the next account's screen.
        .onChange(of: center.generation) { _, _ in
            generation += 1
            displayed = nil
            morph = 0
            calmOpacity = 0
        }
        .onChange(of: center.visible?.id) { _, _ in sync(center.visible) }
        // Same item, new words or a real progress fraction: update in
        // place, never re-morph.
        .onChange(of: center.visible) { _, next in
            if let next, next.id == displayed?.id { displayed = next }
        }
        .onChange(of: center.visible?.bump) { _, _ in
            guard !calm else { return }
            bumpScale = 1.05
            withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) { bumpScale = 1 }
        }
    }

    private func sync(_ next: ModulaToast?) {
        generation += 1
        let gen = generation
        if let next {
            if calm {
                // Reduced motion: no morph. The settled silhouette
                // (the one capsule at morph 1) fades in and
                // out in place — the confirmation still comes from
                // the island, it simply does not travel to get there.
                displayed = next
                morph = 1
                withAnimation(.easeInOut(duration: 0.35)) { calmOpacity = 1 }
                return
            }
            if displayed != nil, morph > 0.85 {
                // Already open: swap content in place.
                withAnimation(.easeInOut(duration: 0.2)) { displayed = next }
                return
            }
            displayed = next
            morph = 0
            // The liquid flow: a soft, under-damped spring so the
            // shape pours out of the cutout, overshoots a breath
            // past settled (the geometry follows it, capped) and
            // settles — Telegram's banner elasticity, not a cut.
            withAnimation(.spring(response: 0.58, dampingFraction: 0.68)) { morph = 1 }
            return
        }
        guard displayed != nil else { return }
        if calm {
            withAnimation(.easeInOut(duration: 0.3)) { calmOpacity = 0 }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(320))
                guard gen == generation, center.visible == nil else { return }
                displayed = nil
            }
            return
        }
        // The melt back: the same film in reverse — the capsule
        // shrinks back into the cutout it grew from. Nearly
        // critically damped so it pours home without bouncing,
        // and the view outlives the whole journey.
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { morph = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(620))
            guard gen == generation, center.visible == nil else { return }
            displayed = nil
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($drag) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                if value.translation.height < -16 || value.predictedEndTranslation.height < -40 {
                    // Continue from the pulled position so it keeps melting upward.
                    if !calm { morph = max(0, 1 + value.translation.height / 140) }
                    center.dismiss()
                }
            }
    }

    private func content(_ toast: ModulaToast, containerWidth: CGFloat) -> some View {
        ModulaIslandToastContent(toast: toast, center: center, dark: true, calm: calm,
                                 maxWidth: containerWidth)
            .frame(width: toast.isRich ? min(containerWidth, 380) : nil)
            .fixedSize(horizontal: !toast.isRich && !toast.held, vertical: true)
            // `displayed` outlives `visible` by the closing morph; a toast
            // already dismissed must not leave a focusable Undo behind it.
            .accessibilityHidden(center.visible?.id != toast.id)
    }

    // MARK: Pull seed + chooser

    @ViewBuilder
    private func pullLayer(metrics: IslandBannerMetrics, containerWidth: CGFloat) -> some View {
        if let state = pullCenter.state, !pullCenter.dismissed {
            ZStack(alignment: .top) {
                // No full-screen frost or dim (2026-12-19): Apple's
                // refresh control, X and Telegram all keep pull
                // feedback local to the top of the list — here the
                // island seed and the chooser are the whole
                // presentation. This clear layer draws nothing; it
                // only keeps the tap-outside-to-dismiss behaviour
                // the frost used to carry.
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    // While the finger drives the pull, let touches reach the scroll view; once released
                    // (e.g. refreshing) this is a tap-to-dismiss surface.
                    .allowsHitTesting(!state.interacting)
                    .onTapGesture { pullCenter.dismiss() }
                    .accessibilityLabel("Dismiss")
                    .accessibilityAddTraits(.isButton)

                // The island itself answers the finger. One black
                // capsule anchored on the cutout (see
                // ModulaPullIslandGeometry): the finger grows the
                // island, the current destination's mark sits in
                // the grown part below the hardware, and on a
                // refresh commit the toast session takes over the
                // same silhouette. It shows for every destination,
                // not only Refresh — sliding sideways used to
                // make the island vanish mid-pull — and it is not
                // gated on decorative-motion policy, because a
                // shape under the person's own finger is direct
                // manipulation, not decoration; Reduce Motion only
                // stills the mark's turn.
                if metrics.style == .island {
                    let seed = ModulaPullIslandGeometry.resolve(
                        metrics: metrics,
                        containerWidth: containerWidth,
                        progress: state.progress)
                    ZStack(alignment: .topLeading) {
                        Capsule(style: .continuous).fill(.black)
                            .frame(width: seed.frame.width, height: seed.frame.height)
                            .position(x: seed.frame.midX, y: seed.frame.midY)
                        if seed.markOpacity > 0 {
                            Image(systemName: state.destination.symbol)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(
                                    state.destination == .refresh && !calm
                                        ? Double(seed.stretch) * 180 : 0))
                                .opacity(Double(seed.markOpacity))
                                .position(seed.markCenter)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                if state.chooserVisible {
                    ModulaPullActionsChooser(
                        destination: state.destination,
                        refreshing: state.refreshing,
                        progress: state.chooserProgress,
                        liftsAboveContent: state.liftsAboveContent,
                        includeSearch: state.includeSearch
                    )
                    .padding(.top, max(state.anchorY, 0) + 6)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .transition(.opacity)
        }
    }
}

// MARK: - Send into the Dynamic Island (AirDrop-style)

@MainActor @Observable
final class IslandSendEffect {
    static let shared = IslandSendEffect()
    private(set) var token = 0
    private(set) var title = "Sent"
    private(set) var symbol = "paperplane.fill"
    var accent: Color = .accentColor

    func fire(_ title: String = "Sent", symbol: String = "paperplane.fill", accent: Color? = nil) {
        self.title = title
        self.symbol = symbol
        if let accent { self.accent = accent }
        token &+= 1
        HapticEngine.shared.play(.lightImpact)
    }
}

struct IslandSendLayer: View {
    var size: CGSize
    var safeTop: CGFloat
    var calm: Bool
    @State private var effect = IslandSendEffect.shared
    @State private var start: Date?
    @State private var run = 0

    private let duration: Double = 1.2
    private var hasIsland: Bool { safeTop >= 58 }
    private var island: CGRect {
        // Same cutout the toast seed uses (IslandBannerMetrics):
        // the true ~125 × 37 hardware pill, not the 168 pt
        // Minimal Live Activity footprint the seed used before
        // 2026-12-19.
        let w: CGFloat = hasIsland ? IslandBannerMetrics.cutoutWidth : 110
        let h: CGFloat = hasIsland ? IslandBannerMetrics.cutoutHeight : 30
        let y = hasIsland ? max(safeTop - 48, 9) : max(safeTop, 20) + 4
        return CGRect(x: (size.width - w) / 2, y: y, width: w, height: h)
    }

    var body: some View {
        ZStack {
            if let start {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
                    let t = min(1, ctx.date.timeIntervalSince(start) / (calm ? 0.45 : duration))
                    if calm { calmFrame(t) } else { frame(t, time: ctx.date.timeIntervalSince(start)) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: effect.token) { _, _ in
            run &+= 1
            let mine = run
            start = Date()
            Task { @MainActor in
                if calm {
                    ModulaToastCenter.shared.show(effect.title, symbol: "checkmark.circle")
                    try? await Task.sleep(for: .milliseconds(480))
                } else {
                    try? await Task.sleep(for: .milliseconds(Int(duration * 0.82 * 1000)))
                    guard mine == run else { return }
                    HapticEngine.shared.play(.success)
                    try? await Task.sleep(for: .milliseconds(Int(duration * 0.2 * 1000)))
                }
                if mine == run { start = nil }
            }
        }
    }

    private func ease(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }

    @ViewBuilder
    private func frame(_ t: Double, time: Double) -> some View {
        // 0–0.15 detach (scale into card) · 0.15–0.72 rise · 0.72–0.86 genie squeeze · 0.86–1 ripple.
        let detach = ease(clamp(t / 0.15))
        let rise = ease(clamp((t - 0.15) / 0.57))
        let squeeze = ease(clamp((t - 0.72) / 0.14))
        let ripple = clamp((t - 0.84) / 0.16)
        let startW = min(size.width - 48, 340), startH: CGFloat = 132
        let cardW = startW * (1 - 0.12 * detach) * (1 - 0.35 * rise)
        let cardH = startH * (1 - 0.12 * detach) * (1 - 0.35 * rise)
        let w = cardW + (island.width - cardW) * squeeze
        let h = cardH + (island.height - cardH) * squeeze
        let startY = size.height - 150
        let cy = startY + (island.midY + cardH * 0.35 - startY) * rise + (island.midY - (island.midY + cardH * 0.35)) * squeeze
        let radius = 26 + (h / 2 - 26) * squeeze
        let intensity = 0.25 + 0.75 * rise
        ZStack {
            if squeeze < 1 {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(squeeze > 0.4 ? AnyShapeStyle(Color.black) : AnyShapeStyle(.regularMaterial))
                    if squeeze < 0.5 {
                        HStack(spacing: 10) {
                            Image(systemName: effect.symbol)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(effect.accent)
                            Text(effect.title)
                                .font(.headline)
                        }
                        .opacity(1 - squeeze * 2)
                        .scaleEffect(1 - 0.3 * squeeze)
                    }
                    Rectangle()
                        .fill(.white)
                        .colorEffect(ShaderLibrary.islandSendGlow(.float2(w + 40, h + 40), .float(time), .float(intensity), .float(radius)))
                        .frame(width: w + 40, height: h + 40)
                        .blendMode(.plusLighter)
                        .opacity(1 - squeeze)
                }
                .frame(width: w, height: h)
                // Genie: the bottom pinches harder than the top as it is sucked upward.
                .scaleEffect(x: 1 - 0.25 * squeeze * (1 - squeeze) * 4, y: 1, anchor: .top)
                .shadow(color: effect.accent.opacity(0.35 * intensity), radius: 18)
                .position(x: size.width / 2, y: cy)
            }
            if ripple > 0 {
                Capsule(style: .continuous)
                    .strokeBorder(effect.accent.opacity(0.9 * (1 - ripple)), lineWidth: 2.5)
                    .frame(width: island.width + 70 * ripple, height: island.height + 40 * ripple)
                    .position(x: island.midX, y: island.midY)
                Capsule(style: .continuous)
                    .fill(effect.accent.opacity(0.55 * (1 - ripple)))
                    .frame(width: island.width, height: island.height)
                    .blur(radius: 6)
                    .position(x: island.midX, y: island.midY)
                    .blendMode(.plusLighter)
            }
        }
    }

    @ViewBuilder
    private func calmFrame(_ t: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: effect.symbol).foregroundStyle(effect.accent)
            Text(effect.title).font(.headline)
        }
        .padding(.horizontal, 22)
        .frame(height: 64)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
        .opacity(1 - t)
        .position(x: size.width / 2, y: size.height - 150)
    }
}


// MARK: - Dynamic Island Avatar Morph & Pull-Down Hero

/// Pure geometry math for stretchy full-bleed identity headers:
/// 1. Pull-down rubber-band hero avatar expansion (circle -> full-width edge-to-edge photo)
/// 2. Scroll-up Telegram-style Dynamic Island metaball avatar absorption + nav title handoff
enum ModulaIslandAvatarMorphMath {
    struct PullDownHeroState: Equatable {
        var isActive: Bool
        var progress: CGFloat
        var width: CGFloat
        var height: CGFloat
        /// Top edge relative to the header's local origin (which moves down by +pull in the ScrollView).
        var localTopY: CGFloat
        var cornerRadius: CGFloat
        var ringOpacity: Double
        var blendGradientOpacity: Double
    }

    struct IslandMorphState: Equatable {
        var hasIsland: Bool
        var isActive: Bool
        var hidesInFlowAvatar: Bool
        var progress: CGFloat
        var diameter: CGFloat
        var centerY: CGFloat
        var islandTopY: CGFloat
        var islandWidth: CGFloat
        var islandHeight: CGFloat
        var metaballOpacity: Double
        var photoOpacity: Double
        var photoDarken: Double
        var settingsTitleOpacity: Double
        var titleSwapProgress: CGFloat
        var handleOpacity: Double
    }

    static func clamp(_ value: CGFloat, _ lower: CGFloat = 0, _ upper: CGFloat = 1) -> CGFloat {
        min(max(value, lower), upper)
    }

    static func smoothstep(_ t: CGFloat) -> CGFloat {
        let x = clamp(t)
        return x * x * (3 - 2 * x)
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    /// Computes the pull-down hero expansion frame from live rubber-band overscroll (pull >= 0).
    static func pullDownHero(
        pull: CGFloat,
        restCoverHeight: CGFloat,
        avatarSize: CGFloat,
        containerWidth: CGFloat,
        reduceMotion: Bool
    ) -> PullDownHeroState {
        let clampedPull = max(0, pull)
        let active = !reduceMotion && clampedPull > 0.5 && containerWidth > avatarSize
        guard active else {
            return PullDownHeroState(
                isActive: false,
                progress: 0,
                width: avatarSize,
                height: avatarSize,
                localTopY: restCoverHeight - avatarSize / 2,
                cornerRadius: avatarSize / 2,
                ringOpacity: 1,
                blendGradientOpacity: 0
            )
        }
        let progress = smoothstep(clampedPull / 110)
        let width = lerp(avatarSize, containerWidth, progress)
        let restTopScreenY = restCoverHeight - avatarSize / 2 + clampedPull
        let restBottomScreenY = restCoverHeight + avatarSize / 2 + clampedPull
        let targetBottomScreenY = restCoverHeight + avatarSize / 2 + 64 + clampedPull
        let screenTopY = lerp(restTopScreenY, 0, progress)
        let screenBottomY = lerp(restBottomScreenY, targetBottomScreenY, progress)
        let height = max(avatarSize, screenBottomY - screenTopY)
        return PullDownHeroState(
            isActive: true,
            progress: progress,
            width: width,
            height: height,
            localTopY: screenTopY - clampedPull,
            cornerRadius: (avatarSize / 2) * (1 - progress),
            ringOpacity: Double(max(0, 1 - progress * 3)),
            blendGradientOpacity: Double(progress)
        )
    }

    /// Computes the scroll-up Dynamic Island metaball absorption state (scrollUp >= 0).
    static func islandMorph(
        scrollUp: CGFloat,
        restAvatarCenterY: CGFloat,
        avatarSize: CGFloat,
        safeAreaTop: CGFloat,
        containerWidth: CGFloat,
        reduceMotion: Bool
    ) -> IslandMorphState {
        let metrics = IslandBannerMetrics.resolve(safeAreaTop: safeAreaTop, containerWidth: containerWidth)
        let hasIsland = metrics.style == .island
        let islandTopY = metrics.topPadding
        let islandWidth = metrics.seedWidth
        let islandHeight = metrics.seedHeight
        let islandCenterY = islandTopY + islandHeight / 2

        let morphStart: CGFloat = 12
        let morphEnd = max(morphStart + 120, restAvatarCenterY - islandCenterY)
        let rawProgress = clamp((scrollUp - morphStart) / (morphEnd - morphStart))

        // Clear "Settings" early (0.12 -> 0.38) before the rising avatar enters the nav bar,
        // and glide the identity name in only as the avatar finishes absorbing into the island (0.82 -> 0.98).
        let settingsTitleOpacity = Double(1 - smoothstep((rawProgress - 0.12) / 0.26))
        let titleSwapProgress = smoothstep((rawProgress - 0.82) / 0.16)
        let handleOpacity = Double(1 - smoothstep((rawProgress - 0.15) / 0.45))

        guard scrollUp > morphStart else {
            return IslandMorphState(
                hasIsland: hasIsland,
                isActive: false,
                hidesInFlowAvatar: false,
                progress: 0,
                diameter: avatarSize,
                centerY: restAvatarCenterY,
                islandTopY: islandTopY,
                islandWidth: islandWidth,
                islandHeight: islandHeight,
                metaballOpacity: 0,
                photoOpacity: 1,
                photoDarken: 0,
                settingsTitleOpacity: 1,
                titleSwapProgress: 0,
                handleOpacity: 1
            )
        }

        let eased = smoothstep(rawProgress)
        let diameter = lerp(avatarSize, hasIsland ? 26 : 38, eased)
        let centerY = lerp(restAvatarCenterY - morphStart, islandCenterY, rawProgress)
        let isActive = rawProgress < 1.0

        if hasIsland && !reduceMotion {
            let avatarTopY = centerY - diameter / 2
            let islandBottomY = islandTopY + islandHeight
            let gap = avatarTopY - islandBottomY
            let metaballFadeIn = clamp((56 - gap) / 30)
            let metaballFadeOut = clamp((1 - rawProgress) / 0.08)
            let metaballOpacity = Double(metaballFadeIn * metaballFadeOut)
            let photoDarken = Double(clamp((28 - gap) / 36))
            let photoOpacity = max(0, 1 - photoDarken)
            return IslandMorphState(
                hasIsland: true,
                isActive: isActive,
                hidesInFlowAvatar: true,
                progress: rawProgress,
                diameter: diameter,
                centerY: centerY,
                islandTopY: islandTopY,
                islandWidth: islandWidth,
                islandHeight: islandHeight,
                metaballOpacity: metaballOpacity,
                photoOpacity: photoOpacity,
                photoDarken: photoDarken,
                settingsTitleOpacity: settingsTitleOpacity,
                titleSwapProgress: titleSwapProgress,
                handleOpacity: handleOpacity
            )
        } else {
            return IslandMorphState(
                hasIsland: hasIsland,
                isActive: isActive,
                hidesInFlowAvatar: true,
                progress: rawProgress,
                diameter: diameter,
                centerY: centerY,
                islandTopY: islandTopY,
                islandWidth: islandWidth,
                islandHeight: islandHeight,
                metaballOpacity: 0,
                photoOpacity: Double(1 - rawProgress),
                photoDarken: 0,
                settingsTitleOpacity: settingsTitleOpacity,
                titleSwapProgress: titleSwapProgress,
                handleOpacity: handleOpacity
            )
        }
    }
}

/// Clips bottom corners cleanly while leaving the top open so a stretchy cover
/// or pull-down hero photo extending into negative Y is never clipped.
struct TopOpenBottomRoundedRect: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let topAllowance: CGFloat = 800
        let extended = CGRect(
            x: rect.minX,
            y: rect.minY - topAllowance,
            width: rect.width,
            height: rect.height + topAllowance
        )
        return UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: radius,
            bottomTrailingRadius: radius,
            topTrailingRadius: 0,
            style: .continuous
        ).path(in: extended)
    }
}

/// High-resolution avatar artwork that stays crisp both as an 88 pt circle and
/// when expanded edge-to-edge on pull-down.
struct ModulaAvatarHeroImage: View {
    let initials: String
    let url: URL?
    var accent: Color

    var body: some View {
        Group {
            if let url {
                ModulaRemoteImage(
                    url: url,
                    cacheKey: "avatar-hero:\(url.path)",
                    maximumPixelSize: 1200
                ) { phase in
                    switch phase {
                    case .success(let image):
                        Image(uiImage: image).resizable().scaledToFill()
                    default:
                        initialsFill
                    }
                }
            } else {
                initialsFill
            }
        }
    }

    private var initialsFill: some View {
        LinearGradient(
            colors: [accent, accent.opacity(0.72)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Text(initials)
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }
}

/// Pull-down hero avatar expansion layer: smoothly un-rounds the circular avatar
/// into a full-width edge-to-edge hero photo pinned to y = 0 with a bottom blend
/// gradient into the surface color.
struct ModulaPullDownHeroAvatar: View {
    let state: ModulaIslandAvatarMorphMath.PullDownHeroState
    let initials: String
    let url: URL?
    let accent: Color
    let surfaceColor: Color
    let safeAreaTop: CGFloat

    var body: some View {
        if state.isActive {
            let shape = RoundedRectangle(cornerRadius: state.cornerRadius, style: .continuous)
            ModulaAvatarHeroImage(initials: initials, url: url, accent: accent)
                .frame(width: state.width, height: state.height)
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.24 * state.blendGradientOpacity), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: safeAreaTop + 60)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, surfaceColor.opacity(0.68), surfaceColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 112)
                    .opacity(state.blendGradientOpacity)
                    .allowsHitTesting(false)
                }
                .clipShape(shape)
                .overlay {
                    if state.ringOpacity > 0.01 {
                        shape.strokeBorder(.white.opacity(0.92 * state.ringOpacity), lineWidth: 3)
                    }
                }
                .shadow(color: .black.opacity(0.25 * (1 - Double(state.progress))), radius: 10, y: 4)
                .frame(maxWidth: .infinity, alignment: .top)
                .offset(y: state.localTopY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Screen-top overlay that renders the Telegram-style Dynamic Island gooey/metaball
/// liquid bridge and rising avatar as the user scrolls up.
struct ModulaIslandAvatarMorphOverlay: View {
    let state: ModulaIslandAvatarMorphMath.IslandMorphState
    let initials: String
    let url: URL?
    let accent: Color

    var body: some View {
        if state.isActive {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .top) {
                    if state.hasIsland && state.metaballOpacity > 0.005 {
                        Canvas { context, size in
                            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
                            context.addFilter(.blur(radius: 10))
                            context.drawLayer { ctx in
                                let islandRect = CGRect(
                                    x: (size.width - state.islandWidth) / 2,
                                    y: state.islandTopY,
                                    width: state.islandWidth,
                                    height: state.islandHeight
                                )
                                ctx.fill(
                                    Path(roundedRect: islandRect, cornerRadius: state.islandHeight / 2),
                                    with: .color(.black)
                                )
                                let circleRect = CGRect(
                                    x: (size.width - state.diameter) / 2,
                                    y: state.centerY - state.diameter / 2,
                                    width: state.diameter,
                                    height: state.diameter
                                )
                                ctx.fill(Path(ellipseIn: circleRect), with: .color(.black))
                            }
                        }
                        .opacity(state.metaballOpacity)
                    }

                    if state.photoOpacity > 0.005 {
                        ModulaAvatarHeroImage(initials: initials, url: url, accent: accent)
                            .frame(width: state.diameter, height: state.diameter)
                            .overlay(Color.black.opacity(state.photoDarken))
                            .clipShape(Circle())
                            .overlay {
                                Circle().strokeBorder(
                                    .white.opacity(0.92 * max(0, 1 - Double(state.progress) * 2.2)),
                                    lineWidth: max(1, 3 * (1 - state.progress))
                                )
                            }
                            .shadow(
                                color: .black.opacity(0.22 * max(0, 1 - Double(state.progress) * 1.6)),
                                radius: 8 * (1 - state.progress),
                                y: 3 * (1 - state.progress)
                            )
                            .opacity(state.photoOpacity)
                            .position(x: width / 2, y: state.centerY)
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
