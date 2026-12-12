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
}
