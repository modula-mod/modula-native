import SwiftUI
import UIKit
import XCTest
@testable import Modula

final class EffectKitTests: XCTestCase {
    func testAverageRGBOfSolidImage() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let image = renderer.image { context in
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let rgb = try XCTUnwrap(ModulaImageTint.averageRGB(cg))
        XCTAssertEqual(rgb.0, 1, accuracy: 0.05)
        XCTAssertEqual(rgb.1, 0, accuracy: 0.05)
        XCTAssertEqual(rgb.2, 0, accuracy: 0.05)
    }

    func testAdjustedColourShiftsHueAndClampsBrightness() {
        let red = Color(hue: 0, saturation: 1, brightness: 1)
        let shifted = UIColor(red.modulaAdjusted(hue: 1.0 / 3.0, brightness: 2))
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(shifted.getHue(&h, saturation: &s, brightness: &b, alpha: &a))
        XCTAssertEqual(Double(h), 1.0 / 3.0, accuracy: 0.02)
        XCTAssertLessThanOrEqual(b, 1)
    }

    func testProfileTabsAndLayoutsAreStable() {
        XCTAssertEqual(ProfileContentTab.allCases.map(\.title), ["Posts", "Modules", "Links"])
        XCTAssertEqual(ProfilePostLayout(rawValue: "grid"), .grid)
        XCTAssertEqual(ProfilePostLayout(rawValue: "list"), .list)
        XCTAssertNil(ProfilePostLayout(rawValue: "carousel"))
    }

    func testReduceMotionGate() {
        XCTAssertTrue(ModulaEffectGate.reduceMotion(true))
    }

    // MARK: - Motion policy (M02/M03)
    //
    // The decision matrix only: what a phone actually shows, the hero frame
    // rate and any platform-level suppression are device checks, not claimed
    // here. AnyTransition and ContentTransition are not Equatable, so the
    // tests pin the decision those two are derived from, plus every part of
    // the policy that can be observed directly.

    func testMotionPolicyMatrix() {
        let cases: [(system: Bool, extra: Bool, reduced: Bool)] = [
            (false, false, false),
            (true, false, true),
            (false, true, true),
            (true, true, true)
        ]
        for entry in cases {
            let policy = ModulaMotionPolicy(systemReduceMotion: entry.system,
                                            extraMotionReduction: entry.extra)
            XCTAssertEqual(policy.isReduced, entry.reduced, "system \(entry.system), extra \(entry.extra)")
            XCTAssertEqual(policy.allowsDecorativeMotion, !entry.reduced)
        }
    }

    func testExtraMotionReductionAloneStopsDecorativeMotion() {
        // The M02 bug in one case: iOS Reduce Motion off, Modula's own Extra
        // motion reduction on. The hero used to bounce and orbit regardless.
        let policy = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: true)
        XCTAssertNil(policy.animation(.snappy), "no decorative state-change animation")
        XCTAssertFalse(policy.isActive(true), "no orbit or pulse, even when its condition holds")
        XCTAssertEqual(policy.trigger(true, still: false), false, "bounce trigger stays frozen")
        XCTAssertEqual(policy.trigger("case-1", still: ""), "")
        XCTAssertEqual(policy.trigger(4_096, still: 0), 0)
    }

    func testSystemReduceMotionAloneStopsDecorativeMotion() {
        let policy = ModulaMotionPolicy(systemReduceMotion: true, extraMotionReduction: false)
        XCTAssertNil(policy.animation(.spring(duration: 0.42, bounce: 0.2).delay(0.1)),
                     "a stagger is not shortened, it does not run")
        XCTAssertFalse(policy.isActive(true))
        XCTAssertEqual(policy.trigger(true, still: false), false)
    }

    func testBothSwitchesOnIsStillReduced() {
        let policy = ModulaMotionPolicy(systemReduceMotion: true, extraMotionReduction: true)
        XCTAssertTrue(policy.isReduced)
        XCTAssertNil(policy.animation(.default))
        XCTAssertFalse(policy.isActive(true))
    }

    func testMotionPermittedKeepsTheCallersEffect() {
        let policy = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: false)
        XCTAssertNotNil(policy.animation(.snappy))
        XCTAssertTrue(policy.isActive(true))
        XCTAssertFalse(policy.isActive(false), "the caller condition still decides")
        XCTAssertEqual(policy.trigger(true, still: false), true)
        XCTAssertEqual(policy.trigger("case-1", still: ""), "case-1")
    }

    func testReducedTriggerNeverChangesWithTheUnderlyingState() {
        // A bounce fires on a trigger change, so every state a status page
        // can land in must map to the same still value.
        let policy = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: true)
        let states: [ServiceComponentState] = [.operational, .degraded, .outage, .unknown]
        XCTAssertEqual(states.map { policy.trigger($0, still: .unknown) },
                       [.unknown, .unknown, .unknown, .unknown])
    }

    // MARK: - Hero morph hand-off (motion polish, sheet hero namespace)

    @MainActor func testHeroMorphArmConsumeOnce() {
        let route = AppRoute.post("post-1", .root)
        ModulaHeroMorph.disarm()
        ModulaHeroMorph.arm("hero.root.post.post-1", for: route)
        XCTAssertEqual(ModulaHeroMorph.consume(route), "hero.root.post.post-1")
        XCTAssertNil(ModulaHeroMorph.consume(route), "armed id is one-shot")
    }

    @MainActor func testHeroMorphConsumeIgnoresOtherRoute() {
        let route = AppRoute.post("post-1", .root)
        ModulaHeroMorph.disarm()
        ModulaHeroMorph.arm("hero.root.post.post-1", for: route)
        XCTAssertNil(ModulaHeroMorph.consume(.post("post-2", .root)))
        XCTAssertEqual(ModulaHeroMorph.consume(route), "hero.root.post.post-1")
        ModulaHeroMorph.disarm()
    }

    @MainActor func testHeroMorphSourceIDFormat() {
        XCTAssertEqual(
            ModulaHeroMorph.sourceID(scope: "profile", kind: "post", key: "abc"),
            "hero.profile.post.abc")
    }

    // Finds 109/110: phases and celebrations obey the one policy.
    func testReducedPhasesAreOneStillPose() {
        for policy in [ModulaMotionPolicy(systemReduceMotion: true, extraMotionReduction: false),
                       ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: true)] {
            XCTAssertEqual(policy.phases([0.22, 0.72], still: 0.47), [0.47])
            XCTAssertFalse(policy.allowsCelebration)
            XCTAssertFalse(policy.isActive(true), "no repeating symbol loop when reduced")
        }
        let full = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: false)
        XCTAssertEqual(full.phases([0.22, 0.72], still: 0.47), [0.22, 0.72])
        XCTAssertTrue(full.allowsCelebration)
        XCTAssertTrue(full.isActive(true))
        XCTAssertFalse(full.isActive(false), "a loop still needs its real state")
    }

    // Find 111: current never under "other"; a group keeps every session.
    func testSessionGroupingExcludesCurrentAndKeepsAll() {
        func session(_ id: String, current: Bool = false, platform: String? = "iPhone",
                     agent: String? = "Modula/1", place: String? = "London") -> GreenfieldSessionInfo {
            GreenfieldSessionInfo(id: id, current: current, platform: platform,
                                  userAgent: agent, lastActive: nil, location: place)
        }
        XCTAssertTrue(GreenfieldSessionGrouping.others([session("me", current: true)]).isEmpty,
                      "just this device")
        let groups = GreenfieldSessionGrouping.others([
            session("me", current: true), session("a"), session("b"),
            session("c", platform: "Mac"), session("d")])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].sessions.map(\.id), ["a", "b", "d"],
                       "sign out must be able to revoke all three, in server order")
        XCTAssertEqual(groups[0].count, 3)
        XCTAssertEqual(groups[1].sessions.map(\.id), ["c"])
        // Same device in another place is its own row, never silently merged.
        XCTAssertEqual(GreenfieldSessionGrouping.others(
            [session("a"), session("b", place: "Paris")]).count, 2)
    }

    func testSessionDecoderDropsDeadRowsAndReadsLastSeen() throws {
        let json = """
        [{"sessionId":"live","status":"active","lastSeenAt":"2026-12-12T20:00:00.000Z","expiresAt":"2027-01-01T00:00:00.000Z","revokedAt":null},
         {"sessionId":"revoked","status":"revoked","expiresAt":"2027-01-01T00:00:00.000Z"},
         {"sessionId":"revokedAt","status":"active","revokedAt":"2026-12-01T00:00:00.000Z","expiresAt":"2027-01-01T00:00:00.000Z"},
         {"sessionId":"expired","status":"active","expiresAt":"2026-12-01T00:00:00.000Z"},
         {"sessionId":"me","status":"active","current":true,"expiresAt":"2027-01-01T00:00:00.000Z"}]
        """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let now = try XCTUnwrap(GreenfieldTimestamp.parse("2026-12-12T22:00:00.000Z"))
        let sessions = GreenfieldSessionDecoder.decode(value.array ?? [], now: now)
        XCTAssertEqual(sessions.map(\.id), ["live", "me"])
        XCTAssertEqual(sessions.first?.lastActive, "2026-12-12T20:00:00.000Z")
        XCTAssertTrue(GreenfieldSessionDecoder.identifiesCurrent(sessions))
        XCTAssertFalse(GreenfieldSessionDecoder.identifiesCurrent(Array(sessions.dropLast())),
                       "no current marker means read-only, never a guess")
    }
}

// MARK: - Finds 377 / 381
//
// The pure decisions only: bento plans, mode transitions and dust
// arithmetic. What a phone shows -- the morph, the tiles under a
// thumb, dust over a Form -- is a device check, not claimed here.

final class Finds377And381Tests: XCTestCase {

    // Find 377: every plan tiles the surface exactly, hero largest.
    func testBentoPlansTileTheSurfaceWithoutGapsOrOverlap() {
        for count in 1...PostGalleryBento.maximumTiles {
            let slots = PostGalleryBento.slots(count: count)
            XCTAssertEqual(slots.count, count, "count \(count)")
            let area = slots.reduce(0) { $0 + $1.width * $1.height }
            XCTAssertEqual(Double(area), 1, accuracy: 0.001, "count \(count) leaves no gap")
            for slot in slots {
                XCTAssertGreaterThanOrEqual(slot.minX, 0)
                XCTAssertGreaterThanOrEqual(slot.minY, 0)
                XCTAssertLessThanOrEqual(slot.maxX, 1.001)
                XCTAssertLessThanOrEqual(slot.maxY, 1.001)
                // A tile is a button: at least 44 points on a 240-point
                // card, spacing included, in both directions.
                let frame = PostGalleryBento.frame(slot: slot, in: CGSize(width: 240, height: 330))
                XCTAssertGreaterThanOrEqual(frame.width, 43.9, "count \(count) tile width")
                XCTAssertGreaterThanOrEqual(frame.height, 43.9, "count \(count) tile height")
            }
            for a in slots.indices {
                for b in slots.indices where b > a {
                    let shared = slots[a].intersection(slots[b])
                    XCTAssertLessThanOrEqual(shared.isNull ? 0 : Double(shared.width * shared.height), 0.0001,
                                             "count \(count) slots \(a) and \(b) overlap")
                }
            }
            let hero = slots[0].width * slots[0].height
            for slot in slots.dropFirst() {
                XCTAssertGreaterThanOrEqual(hero, slot.width * slot.height,
                                            "count \(count): the gathered-from page keeps the largest tile")
            }
        }
        XCTAssertTrue(PostGalleryBento.slots(count: 0).isEmpty)
        XCTAssertEqual(PostGalleryBento.slots(count: 99).count, PostGalleryBento.maximumTiles)
    }

    func testGatheringKeepsIdentityAndOrder() {
        XCTAssertEqual(PostGalleryBento.orderedIndices(count: 6, hero: 3), [3, 0, 1, 2, 4, 5],
                       "hero first, the rest never shuffled")
        XCTAssertEqual(PostGalleryBento.orderedIndices(count: 6, hero: 99).first, 5)
        XCTAssertEqual(PostGalleryBento.orderedIndices(count: 6, hero: -2).first, 0)
        XCTAssertTrue(PostGalleryBento.orderedIndices(count: 0, hero: 0).isEmpty)
    }

    func testGalleryModesOnlyMoveTheWayTheControlsOffer() {
        var surface = PostGallerySurfaceState()
        XCTAssertEqual(surface.mode, .browse)
        surface.focus("a")
        XCTAssertEqual(surface.mode, .browse,
                       "a carousel tap opens the viewer; focus comes from the gathered set")
        surface.gather()
        surface.focus("a")
        XCTAssertEqual(surface.mode, .focused("a"))
        surface.leaveFocus()
        XCTAssertEqual(surface.mode, .gathered, "leaving focus returns to the set, not a lost place")
        surface.browse()
        XCTAssertEqual(surface.mode, .browse)
        XCTAssertEqual(PostGalleryMode.browse.spokenState, "browsing")
        XCTAssertEqual(PostGalleryMode.gathered.spokenState, "gathered")
        XCTAssertEqual(PostGalleryMode.focused("a").spokenState, "focused")
    }

    // Find 381: bounded, deterministic, and nothing when motion is off.
    func testValueDustIsBoundedAndObeysTheEffectsBudget() {
        XCTAssertTrue(ModulaValueDust.make(scale: 0, seed: 7).isEmpty)
        XCTAssertEqual(ModulaValueDust.make(scale: 1, seed: 7).count, ModulaValueDust.maximumParticles)
        XCTAssertEqual(ModulaValueDust.make(scale: 5, seed: 7).count, ModulaValueDust.maximumParticles,
                       "no caller can ask for more dust than the bound")
        XCTAssertLessThan(ModulaValueDust.make(scale: 0.35, seed: 7).count,
                          ModulaValueDust.maximumParticles)
        XCTAssertEqual(ModulaValueDust.make(scale: 1, seed: 7), ModulaValueDust.make(scale: 1, seed: 7))
        for budget in [ModulaEffectsBudget.resolve(intensity: .off, reduceMotion: false, lowPower: false),
                       ModulaEffectsBudget.resolve(intensity: .full, reduceMotion: true, lowPower: false)] {
            XCTAssertTrue(ModulaValueDust.make(scale: budget.particles, seed: 7).isEmpty,
                          "Off and Reduce Motion draw no dust; the landed fact stands still")
        }
    }

    func testValueDustLeavesTheSourceAndLandsOnTheDestination() throws {
        let source = CGRect(x: 20, y: 40, width: 200, height: 44)
        let destination = CGRect(x: 20, y: 260, width: 240, height: 30)
        for particle in ModulaValueDust.make(scale: 1, seed: 11) {
            let start = try XCTUnwrap(ModulaValueDust.state(particle, t: particle.delay,
                                                            from: source, to: destination))
            XCTAssertTrue(source.insetBy(dx: -0.001, dy: -0.001).contains(start.point),
                          "a grain starts inside the value that moved")
            let end = try XCTUnwrap(ModulaValueDust.state(particle, t: ModulaValueDust.lifetime,
                                                          from: source, to: destination))
            XCTAssertTrue(destination.insetBy(dx: -0.001, dy: -0.001).contains(end.point),
                          "and reassembles inside the place it landed")
            XCTAssertEqual(end.opacity, 0, accuracy: 0.001,
                           "faded into the fact already shown there")
            XCTAssertNil(ModulaValueDust.state(particle, t: ModulaValueDust.lifetime + 0.01,
                                               from: source, to: destination))
            if particle.delay > 0 {
                XCTAssertNil(ModulaValueDust.state(particle, t: 0, from: source, to: destination))
            }
        }
    }

    // MARK: - Finds 434 / 438 / 443 / 445

    func testExitsAreFasterThanEntrancesForEveryPersonality() {
        for personality in AppearanceStore.MotionPersonality.allCases {
            for exit in [ModulaMotion.Role.dismissal, .dismiss, .railCollapse] {
                XCTAssertTrue(ModulaMotion.isExit(exit))
                for entrance in [ModulaMotion.Role.presentation, .reveal, .railExpand, .sheetPresent] {
                    XCTAssertTrue(ModulaMotion.isEntrance(entrance))
                    XCTAssertLessThan(ModulaMotion.duration(exit, personality: personality),
                                      ModulaMotion.duration(entrance, personality: personality),
                                      "\(personality): an exit must not linger as long as an entrance")
                }
            }
            // Instant feedback stays the fastest thing in the table.
            XCTAssertLessThanOrEqual(ModulaMotion.duration(.instantFeedback, personality: personality),
                                     ModulaMotion.duration(.dismiss, personality: personality))
        }
        XCTAssertFalse(ModulaMotion.isExit(.selection))
        XCTAssertFalse(ModulaMotion.isEntrance(.navigation),
                       "navigation goes both ways, so it is neither")
    }

    func testScrollEdgeFadeIsCappedAndGated() {
        XCTAssertLessThanOrEqual(ModulaScrollEdgeFadeMetrics.band, 32)
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.band, ModulaRailFade.width,
                       "rails agree on the fade band")
        let full = ModulaEffectsBudget.resolve(intensity: .full, reduceMotion: false, lowPower: false)
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.treatment(reduceMotion: false, reduceTransparency: false, budget: full), .softFade)
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.treatment(reduceMotion: true, reduceTransparency: false, budget: full), .plain,
                       "Reduce Motion is plain scroll")
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.treatment(reduceMotion: true, reduceTransparency: true, budget: full), .plain)
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.treatment(reduceMotion: false, reduceTransparency: true, budget: full), .solidFade)
        for budget in [ModulaEffectsBudget.resolve(intensity: .off, reduceMotion: false, lowPower: false),
                       ModulaEffectsBudget.resolve(intensity: .full, reduceMotion: false, lowPower: true)] {
            XCTAssertEqual(ModulaScrollEdgeFadeMetrics.treatment(reduceMotion: false, reduceTransparency: false, budget: budget), .plain,
                           "Effects Off and Low Power remove the cue")
        }
        // Plain draws no overlay at all; the fades are overlays of a
        // known width, never a filter around the scroll view.
        XCTAssertNil(ModulaScrollEdgeFadeMetrics.Treatment.plain.width)
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.Treatment.softFade.width, ModulaScrollEdgeFadeMetrics.band)
        XCTAssertEqual(ModulaScrollEdgeFadeMetrics.Treatment.solidFade.width, ModulaScrollEdgeFadeMetrics.solidFadeWidth)
    }

    func testScrollEdgeFadeOnlyTouchesEdgesThatHideContent() {
        func hidden(_ x: CGFloat, content: CGFloat = 900) -> ModulaRailFade {
            ModulaScrollEdgeFadeMetrics.hidden(contentOffsetX: x, containerWidth: 300,
                                               contentWidth: content, insetLeading: 16, insetTrailing: 16)
        }
        XCTAssertEqual(hidden(-16), ModulaRailFade(leading: false, trailing: true), "at rest, the first card is still")
        XCTAssertEqual(hidden(300), ModulaRailFade(leading: true, trailing: true))
        XCTAssertEqual(hidden(616), ModulaRailFade(leading: true, trailing: false))
        XCTAssertEqual(hidden(0, content: 200), ModulaRailFade(), "a rail that fits is never faded")
    }

    /// Review 6354604566: the overlay alignment flips in
    /// right-to-left, a LinearGradient's unit points do not. Opaque
    /// must start at the physical edge the band sits on, in both
    /// directions, or the band is a hard inner stripe.
    func testScrollEdgeFadeGradientStartsAtThePhysicalEdge() {
        func points(_ edge: ModulaScrollEdgeFadeMetrics.Edge,
                    _ direction: LayoutDirection) -> (start: UnitPoint, end: UnitPoint) {
            ModulaScrollEdgeFadeMetrics.gradientPoints(edge: edge, layoutDirection: direction)
        }
        // Left to right: leading is the physical left (x 0).
        XCTAssertEqual(points(.leading, .leftToRight).start, .leading)
        XCTAssertEqual(points(.leading, .leftToRight).end, .trailing)
        XCTAssertEqual(points(.trailing, .leftToRight).start, .trailing)
        XCTAssertEqual(points(.trailing, .leftToRight).end, .leading)
        // Right to left: leading is the physical right (x 1), so the
        // opaque end moves with it, and trailing mirrors.
        XCTAssertEqual(points(.leading, .rightToLeft).start, .trailing)
        XCTAssertEqual(points(.leading, .rightToLeft).end, .leading)
        XCTAssertEqual(points(.trailing, .rightToLeft).start, .leading)
        XCTAssertEqual(points(.trailing, .rightToLeft).end, .trailing)
        // The two bands are never the same gradient.
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            XCTAssertNotEqual(points(.leading, direction).start,
                              points(.trailing, direction).start)
        }
    }

    func testSystemSymbolValidationNeverLeavesABlankSlot() {
        XCTAssertEqual(ModulaSystemSymbol.existing("photo"), "photo")
        XCTAssertEqual(ModulaSystemSymbol.existing("  photo  "), "photo", "server whitespace is not a different symbol")
        XCTAssertNil(ModulaSystemSymbol.existing(nil))
        XCTAssertNil(ModulaSystemSymbol.existing(""))
        XCTAssertNil(ModulaSystemSymbol.existing("modula.no.such.symbol.814"))
        // A candidate past the cap is refused before it can become a
        // cache key, however it is padded, and the fallback stands.
        let essay = String(repeating: "a", count: ModulaSystemSymbol.maximumNameLength + 1)
        XCTAssertNil(ModulaSystemSymbol.existing(essay))
        XCTAssertNil(ModulaSystemSymbol.existing("  " + essay + "  "))
        XCTAssertEqual(ModulaSystemSymbol.validated(essay, fallback: "rectangle.stack"),
                       "rectangle.stack")
        XCTAssertGreaterThanOrEqual(ModulaSystemSymbol.maximumNameLength, 64,
                                    "the cap stays clear of real symbol names")
        XCTAssertEqual(ModulaSystemSymbol.validated("photo", fallback: "rectangle.stack"), "photo",
                       "a drawable declared symbol is kept")
        XCTAssertEqual(ModulaSystemSymbol.validated("modula.no.such.symbol.814", fallback: "rectangle.stack"),
                       "rectangle.stack")
        XCTAssertEqual(ModulaSystemSymbol.validated(nil, fallback: "puzzlepiece.extension"),
                       "puzzlepiece.extension")
        XCTAssertNotNil(UIImage(systemName: ModulaSystemSymbol.validated("modula.no.such.symbol.814",
                                                                          fallback: "modula.also.absent.814")),
                        "even a bad fallback draws something")
        // The catalog-absent literals from the audit: whichever name
        // this iOS answers with, it must be drawable here.
        for (name, fallback) in [("doc.badge.clock", "clock"), ("shield.checkered", "shield"),
                                 ("dot.radiowaves.left.and.right.slash", "dot.radiowaves.left.and.right"),
                                 ("doc.questionmark", "doc"), ("chart.bar.doc.horizontal", "chart.bar"),
                                 ("rectangle.roundedtop", "rectangle")] {
            let resolved = ModulaSystemSymbol.validated(name, fallback: fallback)
            XCTAssertTrue([name, fallback].contains(resolved), name)
            XCTAssertNotNil(UIImage(systemName: resolved), name)
        }
    }

    func testThemeTravelModeAndGeometry() {
        XCTAssertEqual(ModulaThemeTravelMetrics.mode(reduceMotion: false, personality: .standard, from: .light, to: .dark), .travel)
        XCTAssertEqual(ModulaThemeTravelMetrics.mode(reduceMotion: true, personality: .standard, from: .light, to: .dark), .fade)
        XCTAssertEqual(ModulaThemeTravelMetrics.mode(reduceMotion: false, personality: .calm, from: .dark, to: .light), .fade)
        XCTAssertEqual(ModulaThemeTravelMetrics.mode(reduceMotion: false, personality: .expressive, from: .light, to: nil), .fade,
                       "System has no scheme of its own to travel to")
        XCTAssertEqual(ModulaThemeTravelMetrics.mode(reduceMotion: false, personality: .standard, from: .dark, to: .dark), .instant)
        XCTAssertEqual(ModulaThemeTravelMetrics.originFraction(index: 0, count: 3), 1.0 / 6.0, accuracy: 0.001)
        XCTAssertEqual(ModulaThemeTravelMetrics.originFraction(index: 2, count: 3), 5.0 / 6.0, accuracy: 0.001)
        XCTAssertEqual(ModulaThemeTravelMetrics.originFraction(index: 9, count: 3), 5.0 / 6.0, accuracy: 0.001)
        let size = CGSize(width: 300, height: 60)
        let origin = CGPoint(x: 50, y: 60)
        XCTAssertEqual(ModulaThemeTravelMetrics.radius(progress: 0, size: size, origin: origin), 0)
        XCTAssertGreaterThanOrEqual(ModulaThemeTravelMetrics.radius(progress: 1, size: size, origin: origin),
                                    hypot(250, 60), "the furthest corner is covered before the layers collapse")
        XCTAssertEqual(ModulaThemeTravelMetrics.radius(progress: 2, size: size, origin: origin),
                       ModulaThemeTravelMetrics.radius(progress: 1, size: size, origin: origin))
    }

    func testPeelDragRevealsHidesAndIgnoresStrayTouches() {
        XCTAssertNil(ModulaPeelRevealMath.revealed(afterDrag: CGSize(width: -10, height: -10), currently: false))
        XCTAssertEqual(ModulaPeelRevealMath.revealed(afterDrag: CGSize(width: -30, height: -20), currently: false), true)
        XCTAssertEqual(ModulaPeelRevealMath.revealed(afterDrag: CGSize(width: 30, height: 20), currently: true), false)
        XCTAssertNil(ModulaPeelRevealMath.revealed(afterDrag: CGSize(width: -60, height: 0), currently: true),
                     "peeling an open card further changes nothing")
        XCTAssertEqual(ModulaPeelRevealMath.fold(translation: .zero), ModulaPeelRevealMath.restingFold)
        XCTAssertEqual(ModulaPeelRevealMath.fold(translation: CGSize(width: -400, height: -400)),
                       ModulaPeelRevealMath.maximumFold, "the fold is capped")
        XCTAssertEqual(ModulaPeelRevealMath.fold(translation: CGSize(width: 80, height: 80)),
                       ModulaPeelRevealMath.restingFold, "dragging away does not grow the fold")
    }

    func testPostSpoilerSegmentsComeFromTheRedactingParser() {
        XCTAssertTrue(PostSpoilerSegments.segments(in: "An ordinary post").isEmpty)
        XCTAssertEqual(PostSpoilerSegments.segments(in: "The ending is ||she leaves|| tonight"), ["she leaves"])
        XCTAssertEqual(PostSpoilerSegments.segments(in: "||one|| and ||two||"), ["one", "two"])
        // Whatever the card can show, the redacted text above it cannot.
        let text = "The ending is ||she leaves|| tonight"
        XCTAssertFalse(ModulaRichText.plainText(text).contains("she leaves"))
        XCTAssertTrue(PostSpoilerSegments.segments(in: "||unclosed").isEmpty,
                      "an unclosed marker was never a spoiler")
    }
}

final class XFindsA2Tests: XCTestCase {
    func testPassengerCalmLayoutIsExactAndOffByDefaultShape() {
        XCTAssertEqual(ModulaPassengerCalm.contentInset(base: 18, enabled: false), 18)
        XCTAssertEqual(ModulaPassengerCalm.contentInset(base: 18, enabled: true), 28)
        XCTAssertEqual(ModulaPassengerCalm.settingsRowMinHeight(enabled: false), 52)
        XCTAssertEqual(ModulaPassengerCalm.settingsRowMinHeight(enabled: true), 62)
    }

    func testPassengerCalmReducesMotionWithoutPretendingExtraIsOn() {
        let policy = ModulaMotionPolicy(systemReduceMotion: false,
                                        extraMotionReduction: false,
                                        passengerCalm: true)
        XCTAssertTrue(policy.isReduced)
        XCTAssertFalse(policy.extraMotionReduction,
                       "Passenger Calm is never reported as the Extra motion reduction switch")
        XCTAssertFalse(policy.allowsDecorativeMotion)
        XCTAssertFalse(policy.isActive(true))
        let feel = MolibooMotionFeelPolicy(systemReduceMotion: false,
                                           extraMotionReduction: false,
                                           playfulAnimations: true,
                                           hapticsEnabled: true,
                                           passengerCalm: true)
        XCTAssertEqual(feel.motion, .stillReduceMotion)
        XCTAssertEqual(feel.calmFooter, "Passenger Calm is on, so Moliboos stay calm.")
    }

    func testSettingsCardDropsStrayDividersOnly() {
        XCTAssertEqual(SettingsCardComposition.keptIndices(isDivider: []), [])
        XCTAssertEqual(SettingsCardComposition.keptIndices(isDivider: [true, true]), [])
        XCTAssertEqual(SettingsCardComposition.keptIndices(isDivider: [false, false]), [0, 1])
        XCTAssertEqual(SettingsCardComposition.keptIndices(
            isDivider: [true, false, true, true, false, true]), [1, 2, 4])
        XCTAssertEqual(SettingsCardComposition.keptIndices(
            isDivider: [false, true, false, true, false]), [0, 1, 2, 3, 4])
    }
}
