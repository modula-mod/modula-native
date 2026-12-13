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

    func testStageMilestoneFences() {
        func stage(_ signal: AliveMolibooSignal, dozing: Bool = false,
                   elapsed: TimeInterval) -> MolibooSpriteState {
            MolibooSpriteAdapter.stageState(
                plan: AliveMolibooBehaviour.plan(.init(signal: signal)),
                signal: signal, dozing: dozing, milestoneElapsed: elapsed)
        }
        // A blank id is not a real milestone: no celebration, ever.
        XCTAssertEqual(stage(.milestone(id: "  "), elapsed: 0.2), .idle)
        XCTAssertEqual(stage(.milestone(id: ""), elapsed: 0), .idle)
        // Dozing outranks even a real milestone, early and late.
        XCTAssertEqual(stage(.milestone(id: "m1"), dozing: true, elapsed: 0.2), .sleep)
        XCTAssertEqual(stage(.milestone(id: "m1"), dozing: true, elapsed: 9), .sleep)
        // A real milestone celebrates once, then is present.
        XCTAssertEqual(stage(.milestone(id: "m1"), elapsed: 0.2), .celebrate)
        XCTAssertEqual(stage(.milestone(id: "m1"), elapsed: 1.7), .idle)
        XCTAssertEqual(stage(.milestone(id: "m1"), elapsed: 9), .idle)
        // Other signals are untouched by the milestone timing.
        XCTAssertEqual(stage(.working(runID: "r1"), elapsed: 0.2), .review)
        XCTAssertEqual(stage(.blocked, elapsed: 0.2), .waiting)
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

    // MARK: - Sprite wearables (2026-12-13)

    func testSpriteWearableCatalogueHonesty() {
        let c = MolibooSpriteWearablesCatalogue.self
        XCTAssertEqual(c.items.count, 57)          // 80 - 20 collapsed - 3 art-pruned
        XCTAssertEqual(Set(c.items.map(\.id)).count, 57)
        XCTAssertEqual(c.legacyIDMap.count, 12)  // 8 restored as real silhouettes
        for (old, new) in c.legacyIDMap {
            XCTAssertNil(c.item(id: old), old)
            XCTAssertNotNil(c.item(id: new), new)
        }
        for id in c.artPruned { XCTAssertNil(c.resolved(id: id), id) }
        XCTAssertEqual(c.items(family: "cub").count, 57)
        XCTAssertTrue(c.items(family: "wisp").allSatisfy {
            [.head, .face, .tail, .aura].contains($0.slot) })
        XCTAssertFalse(c.items(family: "sprite").contains { $0.slot == .back })
        XCTAssertFalse(c.items(family: "orb").contains { [.hand, .feet, .tail].contains($0.slot) })
        XCTAssertTrue(c.items.filter { $0.slot == .feet }.allSatisfy { $0.families == ["cub"] })
        // Expansion + district + citizen parts: 101 more, family-true.
        XCTAssertEqual(c.allItems.count, 158)
        XCTAssertEqual(Set(c.allItems.map(\.id)).count, 158)
        XCTAssertTrue(c.allItems(family: "wisp").allSatisfy {
            [.head, .face, .tail, .aura].contains($0.slot) })
        XCTAssertFalse(c.allItems(family: "sprite").contains { $0.slot == .back })
        XCTAssertFalse(c.allItems(family: "orb").contains { [.hand, .feet, .tail].contains($0.slot) })
        for set in MolibooSpriteWearableExpansion.sets {
            for id in set.itemIDs { XCTAssertNotNil(MolibooSpriteOutfit.wearable(id: id), id) }
            XCTAssertLessThanOrEqual(set.itemIDs.count, 4, set.id)
        }
        for id in MolibooSpriteWearableExpansion.restoredIDs {
            XCTAssertNotNil(c.allItems.first { $0.id == id }, id)
            XCTAssertNil(c.legacyIDMap[id], id)
        }
    }

    func testCitizenPartsArePartsNotClones() {
        let sources = MolibooSpriteWearableExpansion.citizenPartSources
        XCTAssertEqual(sources.count, 42)
        let expansion = MolibooSpriteWearableExpansion.items
        for (id, source) in sources {
            XCTAssertNotNil(expansion.first { $0.id == id }, id)
            XCTAssertFalse(source.isEmpty, id)
            // Legends are non-wearable in the registry; no mythic clone,
            // no citizen number, no poster number in any credit.
            XCTAssertFalse(source.contains("Legends"), id)
            XCTAssertFalse(source.contains("#"), id)
        }
        // Every designed set is ordinary distinct slots, at most four.
        XCTAssertEqual(MolibooSpriteWearableExpansion.sets.count, 28)
        for set in MolibooSpriteWearableExpansion.sets {
            let slots = set.itemIDs.compactMap { MolibooSpriteOutfit.wearable(id: $0)?.slot }
            XCTAssertEqual(slots.count, set.itemIDs.count, set.id)
            XCTAssertEqual(Set(slots).count, slots.count, set.id)
        }
        // Family truth for the new wave, by name.
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            ResidentOutfit(items: [.feet: "underground-skateboard"]), family: "wisp"))
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            ResidentOutfit(items: [.back: "enchanted-petal-wings"]), family: "sprite"))
        XCTAssertEqual(MolibooSpriteOutfit.resolve(
            ResidentOutfit(items: [.head: "clocklings-gear-ears"]), family: "wisp"),
            ["clocklings-gear-ears"])
    }

    func testResidentTenRefitUnderOwnIDs() {
        XCTAssertEqual(Set(MolibooSpriteOutfit.resident.keys),
                       Set(ResidentWearablesCatalogue.items.map(\.id)))
        for item in ResidentWearablesCatalogue.items {
            XCTAssertEqual(MolibooSpriteOutfit.resident[item.id]?.slot.rawValue,
                           item.slot.rawValue, item.id)
        }
    }

    func testNoDropGate() {
        func outfit(_ items: [ResidentWearableSlot: String]) -> ResidentOutfit {
            ResidentOutfit(items: items)
        }
        XCTAssertEqual(MolibooSpriteOutfit.resolve(.bare, family: "cub"), [])
        XCTAssertEqual(MolibooSpriteOutfit.resolve(
            outfit([.neck: "teal-explorer-scarf", .feet: "cub-explorer-boots"]),
            family: "cub")?.count, 2)
        // Orb lantern: fins, no paw — whole being keeps the rig.
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            outfit([.hand: "warm-hand-lantern"]), family: "orb"))
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            outfit([.head: "mosslight-flower-crown", .hand: "warm-hand-lantern"]),
            family: "orb"))   // never a partial outfit
        XCTAssertNil(MolibooSpriteOutfit.resolve(outfit([.head: "nope"]), family: "cub"))
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            outfit([.neck: "mosslight-flower-crown"]), family: "cub"))  // wrong slot
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            outfit([.face: "observatory-reading-glasses"]), family: "cub"))  // art-pruned
        XCTAssertNil(MolibooSpriteOutfit.resolve(
            outfit([.feet: "hedgerow-trail-boots"]), family: "wisp"))
        // A collapsed Track C id resolves to its survivor; tail slot works.
        XCTAssertEqual(MolibooSpriteOutfit.resolve(
            outfit([.neck: "hedgerow-mustard-scarf"]), family: "puff"),
            ["cinder-chunky-scarf"])
        XCTAssertEqual(MolibooSpriteOutfit.resolve(
            outfit([.tail: "observatory-moon-bell"]), family: "wisp"),
            ["observatory-moon-bell"])
    }

    func testPainterRoutingIsExclusive() {
        // Every expansion id is kept away from the first-wave painter
        // (the restored paper fan was double-painted with its old pruned
        // art), and every first-wave/resident id still reaches it.
        let expansion = MolibooSpriteWearableExpansion.items
        XCTAssertTrue(MolibooSpriteWearablePainter.firstWaveItems(expansion).isEmpty)
        let fan = expansion.first { $0.id == "duskpaper-fan-circlet" }!
        XCTAssertTrue(MolibooSpriteWearablePainter.firstWaveItems([fan]).isEmpty)
        let own = MolibooSpriteWearablesCatalogue.items
            + Array(MolibooSpriteOutfit.resident.values)
        XCTAssertEqual(Set(MolibooSpriteWearablePainter.firstWaveItems(own).map(\.id)),
                       Set(own.map(\.id)))
        XCTAssertEqual(MolibooSpriteWearablePainter.firstWaveItems(own + expansion).count,
                       own.count)
    }

    func testAnchorArmRadiusMatchesPainter() {
        let look = MolibooSpriteLook(family: "cub", body: MolibooRGB(hex: "#F2A65A")!,
                                     accent: MolibooRGB(hex: "#F6C6B8")!,
                                     cream: MolibooRGB(hex: "#FFF1D6")!)
        let a = MolibooSpriteAnchors.anchors(look: look, pose: .rest)
        // Shoulder (0.27, -0.36), radius 0.155 — not the old 0.20.
        let d = hypot(a["handR"]!.x - 0.27, a["handR"]!.y + 0.36)
        XCTAssertEqual(d, 0.155, accuracy: 0.001)
        XCTAssertEqual(a["tailTip"]!.y, -0.51, accuracy: 0.001)
    }
    func testWallDurationHonoursTempoLowPowerAndCycles() {
        let base = MolibooSpriteClips.clip(.wakeStretch).duration
        XCTAssertEqual(MolibooSpriteClips.wallDuration(.wakeStretch), base, accuracy: 0.001)
        XCTAssertEqual(MolibooSpriteClips.wallDuration(.wakeStretch, tempo: 0.7), base / 0.7, accuracy: 0.001)
        XCTAssertEqual(MolibooSpriteClips.wallDuration(.wakeStretch, tempo: 0.1), base / 0.7, accuracy: 0.001)
        XCTAssertEqual(MolibooSpriteClips.wallDuration(.dance, lowPower: true, cycles: 2),
                       MolibooSpriteClips.clip(.dance).duration * 2 * 1.7, accuracy: 0.001)
    }

    func testLegalSetsAreFamilyTrueAndOnePerSlot() {
        for family in families {
            for set in MolibooSpriteWearableExpansion.legalSets(family: family) {
                let items = set.itemIDs.compactMap(MolibooSpriteOutfit.wearable(id:))
                XCTAssertEqual(items.count, set.itemIDs.count, set.id)
                XCTAssertGreaterThanOrEqual(items.count, 2, set.id)
                XCTAssertTrue(items.allSatisfy { $0.families.contains(family) }, "\(set.id) \(family)")
                XCTAssertEqual(Set(items.map(\.slot)).count, items.count, set.id)
            }
        }
        XCTAssertTrue(MolibooSpriteWearableExpansion.legalSets(family: "nope").isEmpty)
    }

    func testSmallSizeDetailFloorRestsAuraAndTailOnly() {
        let ids = MolibooSpriteWearableExpansion.sets.flatMap(\.itemIDs)
        let small = MolibooSpriteWearablePainter.paintedItems(itemIDs: ids, family: "cub", u: 32)
        XCTAssertFalse(small.contains { [.aura, .tail].contains($0.slot) })
        let large = MolibooSpriteWearablePainter.paintedItems(itemIDs: ids, family: "cub", u: 160)
        XCTAssertTrue(Set(small.map(\.id)).isSubset(of: Set(large.map(\.id))))
    }

}
