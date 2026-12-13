import XCTest
@testable import Modula

final class MolibooSpriteStatesTests: XCTestCase {
    let families = ["puff", "orb", "wisp", "sprite", "cub"]

    func testEveryStateHasHeldDrawingsAndAStill() {
        for s in MolibooSpriteState.allCases {
            let c = MolibooSpriteClips.clip(s)
            XCTAssertGreaterThanOrEqual(c.frames.count, 4, s.rawValue)
            XCTAssertLessThanOrEqual(c.frames.count, 8, s.rawValue)
            XCTAssertTrue(c.frames.allSatisfy { $0.hold >= 0.07 && $0.hold <= 1.0 }, s.rawValue)
            XCTAssertTrue(c.frames.indices.contains(c.stillIndex), s.rawValue)
            XCTAssertFalse(s.label.isEmpty)
        }
        XCTAssertEqual(MolibooSpriteClips.clip(.jump).duration, 0.85, accuracy: 0.001)
        XCTAssertFalse(MolibooSpriteClips.clip(.failed).loops)
    }

    func testSteppedNotInterpolated() {
        // Inside one hold the drawing does not move at all.
        let a = MolibooSpriteClips.pose(state: .run, family: "cub", at: 0.01)
        let b = MolibooSpriteClips.pose(state: .run, family: "cub", at: 0.07)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, MolibooSpriteClips.pose(state: .run, family: "cub", at: 0.09))
        // Loops wrap; one-shots end at rest, never stranded.
        XCTAssertEqual(MolibooSpriteClips.pose(state: .idle, family: "cub", at: 0.1),
                       MolibooSpriteClips.pose(state: .idle, family: "cub",
                                               at: 0.1 + MolibooSpriteClips.clip(.idle).duration))
        let end = MolibooSpriteClips.pose(state: .failed, family: "cub", at: 99)
        XCTAssertEqual(end.squashY, 1, accuracy: 0.001)
        XCTAssertEqual(end.eyes, "open")
    }

    func testFamilyTruthInEveryFrame() {
        for s in MolibooSpriteState.allCases {
            for i in MolibooSpriteClips.clip(s).frames.indices {
                let wisp = MolibooSpriteClips.framePose(state: s, family: "wisp", index: i)
                XCTAssertEqual(wisp.armL, 0); XCTAssertEqual(wisp.armR, 0)
                XCTAssertEqual(wisp.legPhase, 0)
                let orb = MolibooSpriteClips.framePose(state: s, family: "orb", index: i)
                XCTAssertEqual(orb.armR, 0); XCTAssertEqual(orb.legPhase, 0)
                for f in ["puff", "sprite"] {
                    XCTAssertEqual(MolibooSpriteClips.framePose(state: s, family: f, index: i).legPhase, 0)
                }
            }
        }
        // Meaning is moved, not dropped: a wisp wave tilts and trails.
        let wave = MolibooSpriteClips.framePose(state: .wave, family: "wisp", index: 1)
        XCTAssertNotEqual(wave.tailDeg, 0)
        XCTAssertLessThan(wave.tiltDeg, -5)
    }

    func testLeftRunLeansLeft() {
        // Tilt is rotated before the painter's facing flip.
        XCTAssertGreaterThan(MolibooSpriteClips.pose(state: .run, family: "cub", at: 0.2).tiltDeg, 0)
        XCTAssertLessThan(MolibooSpriteClips.pose(state: .run, family: "cub", at: 0.2, facing: -1).tiltDeg, 0)
    }

    func testReduceMotionAndLowPower() {
        for s in MolibooSpriteState.allCases {
            XCTAssertEqual(MolibooSpriteClips.pose(state: s, family: "cub", at: 0, reduceMotion: true),
                           MolibooSpriteClips.pose(state: s, family: "cub", at: 7.3, reduceMotion: true))
        }
    }

    func testHonestyFences() {
        func plan(_ signal: AliveMolibooSignal) -> AliveMolibooPlan {
            AliveMolibooBehaviour.plan(.init(signal: signal))
        }
        XCTAssertEqual(MolibooSpriteAdapter.state(plan: plan(.working(runID: "  ")),
                                                  signal: .working(runID: "  "), dozing: false), .idle)
        XCTAssertEqual(MolibooSpriteAdapter.state(plan: plan(.working(runID: "r1")),
                                                  signal: .working(runID: "r1"), dozing: false), .review)
        XCTAssertEqual(MolibooSpriteAdapter.state(plan: plan(.blocked), signal: .blocked,
                                                  dozing: false), .waiting)
        XCTAssertEqual(MolibooSpriteAdapter.state(plan: plan(.none), signal: .none,
                                                  dozing: true), .sleep)
        // Low Power / Reduce Motion plans never travel.
        for ctx in [AliveMolibooContext(movement: .run, lowPower: true),
                    AliveMolibooContext(movement: .run, reduceMotion: true)] {
            let p = AliveMolibooBehaviour.plan(ctx)
            XCTAssertFalse(p.allowsRoaming)
            XCTAssertNotEqual(MolibooSpriteAdapter.state(plan: p, signal: .none, dozing: false), .run)
        }
    }

    func testLookCompass() {
        var seen = Set<String>()
        for i in 0..<16 {
            let p = MolibooSpriteClips.look(degrees: Double(i) * 22.5, family: "cub")
            seen.insert("\(p.gazeX),\(p.gazeY)")
        }
        XCTAssertEqual(seen.count, 16)
        XCTAssertEqual(MolibooSpriteClips.look(degrees: 10, family: "cub"),
                       MolibooSpriteClips.look(degrees: 0, family: "cub")) // quantised
        XCTAssertNil(MolibooSpriteClips.lookDegrees(dx: 0.02, dy: 0.02))
        XCTAssertEqual(MolibooSpriteClips.lookDegrees(dx: 1, dy: 0) ?? -1, 90, accuracy: 0.001)
    }

    func testAnchorsFollowTheFrame() {
        let look = MolibooSpriteLook(family: "cub", body: MolibooRGB(hex: "#F2A65A")!,
                                     accent: MolibooRGB(hex: "#F6C6B8")!,
                                     cream: MolibooRGB(hex: "#FFF1D6")!)
        let rest = MolibooSpriteAnchors.anchors(look: look, pose: .rest)
        let wave = MolibooSpriteAnchors.anchors(
            look: look, pose: MolibooSpriteClips.framePose(state: .wave, family: "cub", index: 1))
        XCTAssertLessThan(wave["handR"]!.y, rest["handR"]!.y - 0.2)   // paw went up
        let run = MolibooSpriteAnchors.anchors(
            look: look, pose: MolibooSpriteClips.framePose(state: .run, family: "cub", index: 0))
        XCTAssertNotEqual(run["footL"]!.x, rest["footL"]!.x)
        var wispLook = look; wispLook.family = "wisp"
        let wisp = MolibooSpriteAnchors.anchors(look: wispLook, pose: .rest)
        XCTAssertNil(wisp["handR"]); XCTAssertNil(wisp["footL"])
    }

    func testBlinkOnlyClosesOpenEyes() {
        XCTAssertEqual(MolibooSpriteClips.pose(state: .sleep, family: "cub", at: 0.2, blink: true).eyes,
                       "sleepy")
        XCTAssertEqual(MolibooSpriteClips.pose(state: .idle, family: "cub", at: 0.2, blink: true).eyes,
                       "blink")
    }

    func testPrunedMappingAndVisibleSpace() {
        XCTAssertEqual(MolibooSpriteAdapter.crests.count, 24)
        XCTAssertEqual(Set(MolibooSpriteAdapter.crests.values).count, 9)
        XCTAssertEqual(Set(MolibooSpriteAdapter.ears.values).count, 5)
        XCTAssertEqual(Set(MolibooSpriteAdapter.wings.values).count, 5)
        XCTAssertEqual(Set(MolibooSpriteAdapter.sideFeatures.values).count, 4)
        XCTAssertEqual(MolibooSpriteAdapter.tails.count, 24)
        XCTAssertEqual(Set(MolibooSpriteAdapter.tails.values).count, 5)
        XCTAssertEqual(MolibooSpriteAdapter.visibleSpace(family: "cub", completeSilhouette: true),
                       9 * 5 * 5 * 4 * 28 * 4 * 4 * 4)
        XCTAssertEqual(MolibooSpriteAdapter.visibleSpace(family: "wisp", completeSilhouette: true),
                       9 * 4 * 5 * 4 * 28 * 4 * 4 * 4)
        XCTAssertEqual(MolibooSpriteAdapter.visibleSpace(family: "cub", completeSilhouette: false),
                       4 * 28 * 4 * 4 * 4)
    }

    func testSilhouetteValidation() throws {
        var t = MolibooDNAV2Traits(motif: nil, bodyShape: nil, widthStep: nil, heightStep: nil, eyeSet: nil, mouthSet: nil, cheekSet: nil, faceMarking: nil, browStyle: nil, ramp: nil, pattern: nil, texture: nil, posture: nil)
        XCTAssertNotNil(MolibooSpriteAdapter.silhouette(family: "cub", traits: t))
        t.crest = "sprout_pair"  // partial group refuses
        XCTAssertNil(MolibooSpriteAdapter.silhouette(family: "cub", traits: t))
        t.ears = "flop_long"; t.featureScaleStep = 2; t.tailTrail = "plume_grand"
        XCTAssertNotNil(MolibooSpriteAdapter.silhouette(family: "cub", traits: t))
        t.wings = "petal_grand"  // wings on a cub refuse
        XCTAssertNil(MolibooSpriteAdapter.silhouette(family: "cub", traits: t))
        t.wings = nil; t.tailTrail = "nope"
        XCTAssertNil(MolibooSpriteAdapter.silhouette(family: "cub", traits: t))
    }
}
