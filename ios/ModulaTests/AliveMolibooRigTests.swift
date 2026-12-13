import SwiftUI
import XCTest
@testable import Modula

/// Alive Moliboo A2: the Swift evaluator is the same being as the A1
/// reference, and the behaviour policy keeps its honesty fences.
/// Golden frames are read from the single source in `Tools/moliboo/rig`,
/// never copied here, so a drift in either place fails loudly.
final class AliveMolibooRigTests: XCTestCase {
    private struct Golden: Decodable {
        struct Frame: Decodable {
            var rig: String
            var rigVersion: String
            var slots: [String: String?]
            var world: [String: MolibooRigTransform]
        }
        struct Case: Decodable {
            var rig: String
            var input: MolibooRigInput
            var frame: Frame
        }
        var cases: [String: Case]
    }

    private func repoFile(_ path: String) throws -> Data {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: repo.appending(path: path))
    }

    private func rigs() throws -> [String: MolibooRig] {
        ["grounded": try MolibooRig.decode(repoFile("Tools/moliboo/rig/examples/grounded-blob.rig.json")),
         "wisp": try MolibooRig.decode(repoFile("Tools/moliboo/rig/examples/wisp-drop.rig.json"))]
    }

    func testGoldenFramesMatchTheReferenceExactly() throws {
        let golden = try JSONDecoder().decode(
            Golden.self, from: repoFile("Tools/moliboo/rig/tests/golden-frames.json"))
        let rigs = try rigs()
        XCTAssertEqual(golden.cases.count, 7, "a golden case appeared or vanished; review it, do not skip it")
        for (name, testCase) in golden.cases {
            let rig = try XCTUnwrap(rigs[testCase.rig], name)
            XCTAssertEqual(rig.id, testCase.frame.rig, name)
            XCTAssertEqual(rig.rigVersion, testCase.frame.rigVersion, name)
            let result = MolibooRigEvaluator.goldenWorld(rig, input: testCase.input)
            XCTAssertEqual(result.slots, testCase.frame.slots, name)
            XCTAssertEqual(Set(result.world.keys), Set(testCase.frame.world.keys), name)
            for (bone, expected) in testCase.frame.world {
                let actual = try XCTUnwrap(result.world[bone], "\(name).\(bone)")
                for channel in MolibooRigEvaluator.channels {
                    XCTAssertEqual(actual[channel], expected[channel], accuracy: 1e-9,
                                   "\(name).\(bone).\(channel)")
                }
            }
        }
    }

    func testUnknownSchemaIsRefusedNotGuessed() throws {
        var json = try XCTUnwrap(String(
            data: repoFile("Tools/moliboo/rig/examples/grounded-blob.rig.json"), encoding: .utf8))
        json = json.replacingOccurrences(of: "modula.moliboo.rig.1", with: "modula.moliboo.rig.99")
        XCTAssertThrowsError(try MolibooRig.decode(Data(json.utf8))) {
            XCTAssertEqual($0 as? MolibooRig.DecodeError, .unsupportedSchema("modula.moliboo.rig.99"))
        }
    }

    func testHitRegionsSpringsAndJointLimits() throws {
        let rig = try XCTUnwrap(rigs()["grounded"])
        let frame = MolibooRigEvaluator.evaluate(rig)
        XCTAssertEqual(MolibooRigEvaluator.hitTest(rig, world: frame.world,
                                                   point: MolibooRigPoint(x: 0, y: -0.05)), "head")
        XCTAssertEqual(MolibooRigEvaluator.hitTest(rig, world: frame.world,
                                                   point: MolibooRigPoint(x: 0, y: 0.34)), "belly")
        XCTAssertNil(MolibooRigEvaluator.hitTest(rig, world: frame.world,
                                                 point: MolibooRigPoint(x: 0.9, y: 0.9)))

        var state: [String: MolibooRigEvaluator.SpringState] = [:]
        var offsets: [String: Double] = [:]
        (state, offsets) = MolibooRigEvaluator.stepSprings(rig, state: state, dt: 1.0 / 60,
                                                           impulses: ["bodySquash": 4])
        XCTAssertLessThanOrEqual(abs(offsets["bodySquash"] ?? 1), 0.16)
        for _ in 0..<240 {
            (state, offsets) = MolibooRigEvaluator.stepSprings(rig, state: state, dt: 1.0 / 60)
        }
        XCTAssertLessThan(abs(offsets["bodySquash"] ?? 1), 0.002, "a poke settles")

        // A wild spring offset still cannot break the body's joint limit.
        let wild = MolibooRigEvaluator.evaluate(
            rig, input: MolibooRigInput(springOffsets: ["bodySquash": 9]))
        XCTAssertLessThanOrEqual(wild.pose["body"]?.scaleY ?? 99, 1.22)
    }

    func testDNABecomesBoundedMotionOnly() {
        let playful = MolibooRigEvaluator.personalityFromDNA(
            curiosity: 90, energy: 90, sociability: 90, humour: "playful", patience: "low")
        let gentle = MolibooRigEvaluator.personalityFromDNA(
            curiosity: 20, energy: 15, sociability: 10, humour: "gentle", patience: "high")
        XCTAssertGreaterThan(playful.tempo, gentle.tempo)
        XCTAssertGreaterThan(playful.mischief, gentle.mischief * 3)
        XCTAssertGreaterThan(gentle.shyness, playful.shyness)
        let wild = MolibooRigEvaluator.personalityFromDNA(energy: 999, humour: "???")
        XCTAssertTrue((0.7...1.4).contains(wild.tempo) && (0...1).contains(wild.mischief))
    }

    // MARK: - Naming

    func testBornUnnamedAndNeverSomebodyElsesName() {
        XCTAssertEqual(AliveMolibooNaming.displayName(provided: nil), "Your Moliboo")
        XCTAssertEqual(AliveMolibooNaming.displayName(provided: "   "), "Your Moliboo")
        XCTAssertNotEqual(AliveMolibooNaming.displayName(provided: nil), "Nebbi")
        XCTAssertEqual(AliveMolibooNaming.displayName(provided: "  Puf  "), "Puf",
                       "the name the person chose, trimmed and otherwise untouched")
    }

    // MARK: - Behaviour fences

    func testNoSignalMeansNoWorkSleepOrCelebration() {
        for signal in [AliveMolibooSignal.none, .working(runID: ""), .milestone(id: "  ")] {
            let plan = AliveMolibooBehaviour.plan(AliveMolibooContext(signal: signal))
            XCTAssertEqual(plan.clipIDs, ["idle"], "\(signal) is not a real signal")
            XCTAssertEqual(plan.statusLabel, "Here with you")
        }
    }

    func testRealSignalsOutrankPlay() {
        let playing = AliveMolibooContext(movement: .run, expression: .tease, teasing: .playful)
        var context = playing
        context.signal = .quietHours
        XCTAssertEqual(AliveMolibooBehaviour.plan(context).clipIDs, ["idle", "sleepy"])
        XCTAssertFalse(AliveMolibooBehaviour.plan(context).allowsRoaming)
        context.signal = .working(runID: "run-1")
        XCTAssertEqual(AliveMolibooBehaviour.plan(context).clipIDs, ["idle"])
        XCTAssertEqual(AliveMolibooBehaviour.plan(context).statusLabel, "Working")
        context.signal = .blocked
        XCTAssertEqual(AliveMolibooBehaviour.plan(context).clipIDs, ["idle", "smile"],
                       "a blocked chat is calm idle, never a frozen companion")
        XCTAssertFalse(AliveMolibooBehaviour.plan(context).isStill)
        XCTAssertFalse(AliveMolibooBehaviour.plan(context).allowsRoaming)
        context.reduceMotion = true
        XCTAssertTrue(AliveMolibooBehaviour.plan(context).isStill,
                      "Reduce Motion still holds the blocked pose")
        context.reduceMotion = false
        context.signal = .milestone(id: "first-module")
        XCTAssertEqual(AliveMolibooBehaviour.plan(context).clipIDs, ["jump", "laugh"])
        context.reduceMotion = true
        let calm = AliveMolibooBehaviour.plan(context)
        XCTAssertEqual(calm.clipIDs, ["idle", "smile"], "a celebration survives Reduce Motion as a pose")
        XCTAssertTrue(calm.isStill)
    }

    func testTeasingIsThePersonsOptionAndStops() {
        func tease(_ mutate: (inout AliveMolibooContext) -> Void) -> [String] {
            var context = AliveMolibooContext(expression: .tease, teasing: .playful)
            mutate(&context)
            return AliveMolibooBehaviour.plan(context).clipIDs
        }
        XCTAssertEqual(tease { _ in }, ["idle", "tease"])
        XCTAssertEqual(tease { $0.teasing = .off }, ["idle"])
        XCTAssertEqual(tease { $0.teasing = .gentle; $0.ignoredTeases = 1 }, ["idle"],
                       "gentle stops after one unanswered tease")
        XCTAssertEqual(tease { $0.ignoredTeases = 2 }, ["idle"], "playful still stops")
        XCTAssertEqual(tease { $0.focusOrDND = true }, ["idle"])
        XCTAssertEqual(tease { $0.signal = .working(runID: "run-1") }, ["idle"])
    }

    func testReduceMotionAndLowPowerNeverRoam() {
        let reduced = AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .run, expression: .smile, reduceMotion: true))
        XCTAssertEqual(reduced.clipIDs, ["idle", "smile"])
        XCTAssertTrue(reduced.isStill && !reduced.allowsRoaming)
        XCTAssertEqual(reduced.playing(at: 99).map(\.time), reduced.playing(at: 0).map(\.time),
                       "a still pose holds its frame")
        let low = AliveMolibooBehaviour.plan(AliveMolibooContext(movement: .run, lowPower: true))
        XCTAssertEqual(low.clipIDs, ["idle"])
        XCTAssertFalse(low.allowsRoaming)
    }

    func testForbiddenRoamingSettlesInFlightTravelWhereItIs() {
        // Every real signal forbids a walk, not only quiet hours.
        for signal in [AliveMolibooSignal.quietHours, .working(runID: "run-1"),
                       .blocked, .milestone(id: "first-module")] {
            XCTAssertFalse(AliveMolibooBehaviour.plan(AliveMolibooContext(
                movement: .walk, signal: signal)).allowsRoaming, "\(signal) must not roam")
        }
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        var journey = AliveMolibooTravel()
        journey.begin(toFraction: 0.82, at: start, duration: 2)
        XCTAssertTrue(journey.isTravelling(at: start.addingTimeInterval(1)))
        let midway = journey.fraction(at: start.addingTimeInterval(1))
        XCTAssertGreaterThan(midway, 0.5)
        XCTAssertLessThan(midway, 0.82)
        journey.settle(at: start.addingTimeInterval(1))
        XCTAssertFalse(journey.isTravelling(at: start.addingTimeInterval(1)))
        XCTAssertEqual(journey.fraction(at: start.addingTimeInterval(60)), midway,
                       accuracy: 1e-9,
                       "a settled figure never slides on to the old target")
        XCTAssertEqual(journey.targetFraction, midway, accuracy: 1e-9)
    }

    func testLocomotionAndTouch() {
        XCTAssertEqual(AliveMolibooBehaviour.plan(
            AliveMolibooContext(movement: .walk)).clipIDs, ["walk"])
        XCTAssertTrue(AliveMolibooBehaviour.plan(
            AliveMolibooContext(movement: .run)).allowsRoaming)
        XCTAssertEqual(AliveMolibooBehaviour.plan(
            AliveMolibooContext(movement: .jump, expression: .laugh)).clipIDs, ["jump", "laugh"])
        XCTAssertEqual(AliveMolibooBehaviour.poke(region: "belly")?.expression, .smile)
        XCTAssertNil(AliveMolibooBehaviour.poke(region: "nowhere"))
        XCTAssertEqual(AliveMolibooBehaviour.tickle(burstCount: 1).expression, .laugh)
        XCTAssertEqual(AliveMolibooBehaviour.tickle(burstCount: 4).expression, .shy,
                       "too much tickling is enough, not louder")
        XCTAssertEqual(AliveMolibooBehaviour.blink(at: 0.07, interval: 3.7, enabled: true), 1, accuracy: 1e-9)
        XCTAssertEqual(AliveMolibooBehaviour.blink(at: 0.07, interval: 3.7, enabled: false), 0)
    }

    /// The prototype rig ships from the A1 source file, so the stage can
    /// never be a different skeleton from the golden frames.
    func testGroundedPrototypeIsBundledWithItsClips() throws {
        let rig = try XCTUnwrap(MolibooRig.groundedBlobPrototype(),
                                "grounded-blob.rig.json must be in the app bundle")
        XCTAssertEqual(rig.family, "groundedBlob")
        XCTAssertTrue(Set(["idle", "walk", "run", "jump", "smile", "laugh", "tease", "sleepy"])
            .isSubset(of: Set((rig.clips ?? []).map(\.id))))
        XCTAssertEqual(rig.expressions?.contains("sad"), false, "no sad-face punishment")
    }
    // MARK: - A3 resident wiring

    func testEveryDNABodyGetsItsOwnFamilyAndUnknownGetsNothing() throws {
        func dna(_ body: String?, silhouette: String? = nil, eyes: String? = nil) -> MolibooGenesisDNA {
            MolibooGenesisDNA(body: body, silhouette: silhouette, eyes: eyes, aptitudes: [])
        }
        let expected = ["puff": "floatingBlob", "orb": "floatingBlob", "wisp": "wispDrop",
                        "sprite": "spriteWinged", "cub": "cub"]
        for (body, family) in expected {
            let figure = try XCTUnwrap(AliveMolibooResidentFigure.resolve(dna: dna(body)), body)
            XCTAssertEqual(figure.rig.family, family, body)
            XCTAssertNotEqual(figure.rig.family, "groundedBlob",
                              "no DNA body is the grounded prototype")
            // Every clip the plan can ask for exists in this family.
            let carried = Set((figure.rig.clips ?? []).map(\.id))
            for plan in ["idle", "walk", "run", "jump", "smile", "laugh", "tease", "shy", "sleepy"] {
                XCTAssertTrue(carried.contains(figure.clipNames[plan] ?? plan), "\(body).\(plan)")
            }
            XCTAssertEqual(figure.rig.expressions?.contains("sad"), false, body)
        }
        XCTAssertNil(AliveMolibooResidentFigure.resolve(dna: dna("dragon")),
                     "an unknown body keeps the static figure, never a substitute")
        XCTAssertNil(AliveMolibooResidentFigure.resolve(dna: dna(nil)))
        XCTAssertNil(AliveMolibooResidentFigure.resolve(dna: nil))

        // Bodies stay themselves: a wisp has no feet, a sprite has wings,
        // a cub has ears and a tail, and the words never lie about it.
        let wisp = try XCTUnwrap(AliveMolibooResidentFigure.resolve(dna: dna("wisp")))
        XCTAssertFalse(wisp.rig.bones.contains { $0.id.hasPrefix("foot") })
        XCTAssertEqual(AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .run, words: wisp.words)).statusLabel, "Gliding fast")
        let sprite = try XCTUnwrap(AliveMolibooResidentFigure.resolve(dna: dna("sprite")))
        XCTAssertTrue(Set(["wingL", "wingR"]).isSubset(of: Set(sprite.rig.bones.map(\.id))))
        let cub = try XCTUnwrap(AliveMolibooResidentFigure.resolve(dna: dna("cub", silhouette: "wide", eyes: "sleepy")))
        XCTAssertTrue(Set(["earL", "earR", "tail", "footL"]).isSubset(of: Set(cub.rig.bones.map(\.id))))
        XCTAssertEqual(cub.style.scaleX, 1.08, "bounded body-only silhouette (2026-12-13)")
        XCTAssertEqual(cub.style.eyeSet, "sleepy")
        XCTAssertEqual(AliveMolibooResidentFigure.resolve(dna: dna("orb", eyes: "???"))?.style.eyeSet,
                       "round", "unknown eyes stay round, never invented")
    }

    func testResidentSignalsKeepTheA2Fences() throws {
        // The World hands in quiet / milestone(id) / working(runID) /
        // blocked / none; whatever the family, roaming and teasing obey.
        let wisp = try XCTUnwrap(AliveMolibooResidentFigure.resolve(
            dna: MolibooGenesisDNA(body: "wisp", aptitudes: [])))
        for signal in [AliveMolibooSignal.quietHours, .working(runID: "chat-1"),
                       .milestone(id: "celebration:goal-completed:g1"), .blocked] {
            let plan = AliveMolibooBehaviour.plan(AliveMolibooContext(
                movement: .run, expression: .tease, signal: signal,
                teasing: .playful, words: wisp.words))
            XCTAssertFalse(plan.allowsRoaming, "\(signal)")
            XCTAssertFalse(plan.clipIDs.contains("tease"), "\(signal)")
        }
        XCTAssertTrue(AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .run, reduceMotion: true, words: wisp.words)).isStill)
        XCTAssertFalse(AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .run, lowPower: true, words: wisp.words)).allowsRoaming)
    }

    // MARK: - Ambient life (2026-12-13: the stage read as no difference)

    private func ambientBeat(_ index: Int, _ mutate: (inout AliveMolibooContext) -> Void = { _ in },
                             dozing: Bool = false) -> AliveMolibooAmbientBeat? {
        var context = AliveMolibooContext(expression: .smile)
        mutate(&context)
        return AliveMolibooAmbientScheduler.beat(index: index, context: context, dozing: dozing)
    }

    func testAmbientCycleGreetsWalksTeasesRunsAndRests() throws {
        let beats = try (0..<AliveMolibooAmbientScheduler.cycleLength).map {
            try XCTUnwrap(ambientBeat($0), "beat \($0)")
        }
        XCTAssertEqual(beats[0].movement, .jump, "opening the World is greeted, visibly")
        XCTAssertEqual(beats[0].expression, .smile)
        XCTAssertEqual(beats.map(\.movement), [.jump, .walk, .rest, .run, .jump, .walk, .rest, .rest])
        XCTAssertEqual(beats[2].expression, .tease, "Gentle is the default and it teases")
        XCTAssertEqual(beats[4].expression, .laugh)
        // Travel is real travel, bounded clear of the edges and rail.
        for beat in beats {
            if let target = beat.targetFraction {
                XCTAssertTrue(AliveMolibooAmbientScheduler.stageBounds.contains(target))
                XCTAssertGreaterThan(beat.travelSeconds, 0)
            }
            XCTAssertGreaterThanOrEqual(beat.holdSeconds, 2, "alive, not frantic")
        }
        let run = try XCTUnwrap(beats[3].targetFraction)
        let walked = try XCTUnwrap(beats[1].targetFraction)
        XCTAssertGreaterThanOrEqual(abs(walked - run), 0.3,
                                    "the run crosses a visible share of the stage")
        XCTAssertEqual(ambientBeat(AliveMolibooAmbientScheduler.cycleLength), beats[0],
                       "the cycle repeats")
        XCTAssertEqual(ambientBeat(-1), beats.last, "a negative index still lands in the cycle")
        // Every beat plays through the plan as real clips.
        for beat in beats {
            let plan = AliveMolibooBehaviour.plan(AliveMolibooContext(
                movement: beat.movement, expression: beat.expression))
            XCTAssertFalse(plan.isStill)
            XCTAssertEqual(plan.allowsRoaming, beat.movement == .walk || beat.movement == .run)
        }
    }

    func testAmbientTeasingObeysThePersonsSetting() {
        XCTAssertEqual(ambientBeat(2) { $0.teasing = .off }?.expression, .smile,
                       "Off means off: a smiling pause, never a tease")
        XCTAssertEqual(ambientBeat(2) { $0.teasing = .gentle; $0.ignoredTeases = 1 }?.expression,
                       .smile, "Gentle stops after one unanswered tease")
        XCTAssertEqual(ambientBeat(2) { $0.teasing = .playful; $0.ignoredTeases = 1 }?.expression,
                       .tease)
        XCTAssertEqual(ambientBeat(2) { $0.teasing = .playful; $0.ignoredTeases = 2 }?.expression,
                       .smile, "Playful still stops")
        // The rest of the cycle is untouched by the Teasing setting.
        XCTAssertEqual(ambientBeat(3) { $0.teasing = .off }?.movement, .run)
    }

    func testAmbientLifeStopsForEveryRealFence() {
        for index in 0..<AliveMolibooAmbientScheduler.cycleLength {
            XCTAssertNil(ambientBeat(index) { $0.reduceMotion = true }, "Reduce Motion \(index)")
            XCTAssertNil(ambientBeat(index) { $0.lowPower = true }, "Low Power \(index)")
            XCTAssertNil(ambientBeat(index) { $0.focusOrDND = true }, "Focus/DND \(index)")
            XCTAssertNil(ambientBeat(index, dozing: true), "dozing \(index)")
            for signal in [AliveMolibooSignal.quietHours, .working(runID: "chat-1"),
                           .milestone(id: "m-1"), .blocked] {
                XCTAssertNil(ambientBeat(index) { $0.signal = signal }, "\(signal) \(index)")
            }
        }
        // An unidentified signal is no signal, so life goes on.
        XCTAssertNotNil(ambientBeat(0) { $0.signal = .working(runID: "") })
        // What stands instead: a held smile, idle, sleepy, calm idle.
        let reduced = AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .run, expression: .smile, reduceMotion: true))
        XCTAssertEqual(reduced.clipIDs, ["idle", "smile"]); XCTAssertTrue(reduced.isStill)
        let low = AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .run, expression: .smile, lowPower: true))
        XCTAssertEqual(low.clipIDs, ["idle", "smile"]); XCTAssertFalse(low.allowsRoaming)
        XCTAssertEqual(AliveMolibooBehaviour.plan(AliveMolibooContext(
            expression: .smile, signal: .quietHours)).clipIDs, ["idle", "sleepy"],
            "DND and quiet hours are sleepy, not a show")
        XCTAssertEqual(AliveMolibooBehaviour.plan(AliveMolibooContext(
            expression: .sleepy)).statusLabel, "Resting")
    }

    // Review 6319324348: the ambient task is keyed on this value, so
    // every input that can change under it must change the identity,
    // and every fence must read fenced in it — that seam is what a
    // struct view's captured task could never see.
    func testAmbientFenceIdentityChangesWithEveryInput() {
        let base = AliveMolibooAmbientFences(
            compact: true, signal: .none, focusOrDND: false, dozing: false,
            reduceMotion: false, lowPower: false, teasing: .gentle,
            restingExpression: .smile, sceneActive: true, words: .grounded)
        XCTAssertTrue(base.allowsAmbient)
        XCTAssertEqual(base, base, "an unchanged body keeps its task")
        var variants: [(String, AliveMolibooAmbientFences)] = []
        func variant(_ name: String, _ mutate: (inout AliveMolibooAmbientFences) -> Void) {
            var fences = base; mutate(&fences); variants.append((name, fences))
        }
        variant("compact") { $0.compact = false }
        variant("signal") { $0.signal = .blocked }
        variant("working") { $0.signal = .working(runID: "chat-1") }
        variant("focus") { $0.focusOrDND = true }
        variant("dozing") { $0.dozing = true }
        variant("reduceMotion") { $0.reduceMotion = true }
        variant("lowPower") { $0.lowPower = true }
        variant("scene") { $0.sceneActive = false }
        for (name, fences) in variants {
            XCTAssertNotEqual(fences, base, "\(name) must restart the task")
            XCTAssertFalse(fences.allowsAmbient, "\(name) must fence ambient life")
            // Clearing the fence is the identity change that starts it.
            XCTAssertTrue(base.allowsAmbient, "\(name) cleared")
            for index in 0..<AliveMolibooAmbientScheduler.cycleLength
            where name != "compact" && name != "scene" {
                XCTAssertNil(AliveMolibooAmbientScheduler.beat(
                    index: index, context: fences.context(ignoredTeases: 0),
                    dozing: fences.dozing), "\(name) beat \(index)")
            }
        }
        // Allowed changes still restart, so the loop never decides a
        // beat from a stale teasing setting, resting emotion or body.
        variant("teasing") { $0.teasing = .off }
        variant("resting") { $0.restingExpression = .sleepy }
        variant("words") { $0.words.slow = "Gliding" }
        for (name, fences) in variants.suffix(3) {
            XCTAssertNotEqual(fences, base, "\(name) must restart the task")
            XCTAssertTrue(fences.allowsAmbient, name)
        }
        // The context a restarted loop decides from is the new fences,
        // with the live ignored count the view keeps in state.
        var fenced = base; fenced.focusOrDND = true; fenced.restingExpression = .sleepy
        XCTAssertEqual(fenced.context(ignoredTeases: 1).focusOrDND, true)
        XCTAssertEqual(fenced.context(ignoredTeases: 1).expression, .sleepy)
        XCTAssertEqual(fenced.context(ignoredTeases: 1).ignoredTeases, 1)
    }

    func testNoBeatPlayingMeansTheRestingFace() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        // On appear nothing is showing: fenced or not, the resting
        // face stands, and dozing is sleepy — never a seeded smile.
        XCTAssertEqual(AliveMolibooBehaviour.effectiveExpression(
            shown: .smile, until: nil, at: now, dozing: false, resting: .sleepy), .sleepy)
        XCTAssertEqual(AliveMolibooBehaviour.effectiveExpression(
            shown: .smile, until: nil, at: now, dozing: false, resting: .neutral), .neutral)
        XCTAssertEqual(AliveMolibooBehaviour.effectiveExpression(
            shown: .smile, until: nil, at: now, dozing: true, resting: .smile), .sleepy)
        // A showing face stands to its expiry, then resting returns.
        XCTAssertEqual(AliveMolibooBehaviour.effectiveExpression(
            shown: .laugh, until: now.addingTimeInterval(1), at: now,
            dozing: false, resting: .neutral), .laugh)
        XCTAssertEqual(AliveMolibooBehaviour.effectiveExpression(
            shown: .laugh, until: now.addingTimeInterval(-1), at: now,
            dozing: false, resting: .neutral), .neutral)
        // Falling asleep mid-beat still reads asleep.
        XCTAssertEqual(AliveMolibooBehaviour.effectiveExpression(
            shown: .laugh, until: now.addingTimeInterval(10), at: now,
            dozing: true, resting: .smile), .sleepy)
    }

    func testTiredOrLonelyRestingGetsASubduedCycleNotTheShow() throws {
        for resting in [AliveMolibooExpression.sleepy, .neutral, .shy] {
            let beats = try (0..<AliveMolibooAmbientScheduler.cycleLength).map {
                try XCTUnwrap(ambientBeat($0) { $0.expression = resting }, "\(resting) \($0)")
            }
            XCTAssertTrue(beats.allSatisfy { $0.expression == resting },
                          "\(resting): no smiling or laughing between rests")
            XCTAssertTrue(beats.allSatisfy { $0.movement == .rest || $0.movement == .walk },
                          "\(resting): no run, jump or tease")
            XCTAssertTrue(beats.contains { $0.movement == .walk },
                          "\(resting): subdued, not frozen")
            for beat in beats {
                if let target = beat.targetFraction {
                    XCTAssertTrue(AliveMolibooAmbientScheduler.stageBounds.contains(target))
                    XCTAssertGreaterThanOrEqual(beat.travelSeconds, 2, "a slow crossing")
                }
                XCTAssertGreaterThanOrEqual(beat.holdSeconds, 3)
            }
        }
        // Excited keeps the full cycle, exactly as a smile does.
        XCTAssertEqual(ambientBeat(4) { $0.expression = .laugh }?.expression, .laugh)
        XCTAssertEqual(ambientBeat(3) { $0.expression = .laugh }?.movement, .run)
    }

    func testWorldEmotionMapsOnlyToClipsTheArtCarries() {
        XCTAssertEqual(MolibooEmotion.calm.aliveExpression, .smile)
        XCTAssertEqual(MolibooEmotion.happy.aliveExpression, .smile)
        XCTAssertEqual(MolibooEmotion.excited.aliveExpression, .laugh)
        XCTAssertEqual(MolibooEmotion.sleepy.aliveExpression, .sleepy)
        XCTAssertEqual(MolibooEmotion.tired.aliveExpression, .sleepy)
        XCTAssertEqual(MolibooEmotion.sad.aliveExpression, .neutral,
                       "no sad-face punishment")
        XCTAssertEqual(MolibooEmotion.thinking.aliveExpression, .neutral,
                       "no thinking face exists yet; none is faked")
        XCTAssertEqual(MolibooEmotion.curious.aliveExpression, .neutral)
    }

    // MARK: - 2026-12-13 art overhaul

    func testCrestAndShadowNeverClip() {
        for size in [CGSize(width: 248, height: 248), CGSize(width: 180, height: 180),
                     CGSize(width: 360, height: 292)] {
            let b = AliveMolibooRigRenderer.figureBounds(in: size, largeFigure: true)
            XCTAssertGreaterThanOrEqual(b.minY, 0, "crest + idle bob clip in \(size)")
            XCTAssertLessThanOrEqual(b.maxY, size.height, "shadow clips in \(size)")
            XCTAssertGreaterThanOrEqual(b.minX, 0)
            XCTAssertLessThanOrEqual(b.maxX, size.width)
        }
    }

    func testDerivedPaletteBoundsForHardDNA() throws {
        // Andrei's green/yellow, pale-on-pale, same-hue, dark, violet.
        for (p, sec, a) in [("#63D67B", "#2E8B6B", "#F6CE5A"), ("#F2F2E8", "#FFFFFF", "#FFE08A"),
                            ("#5CC8E8", "#5CC8E8", "#5CC8E8"), ("#23233F", "#101020", "#FF8AC2"),
                            ("#8A6BE8", "#3A3FA8", "#FF8AC2")] {
            let pal = AliveMolibooPalette(primary: try XCTUnwrap(MolibooRGB(hex: p)),
                                          secondary: try XCTUnwrap(MolibooRGB(hex: sec)),
                                          accent: try XCTUnwrap(MolibooRGB(hex: a)))
            XCTAssertGreaterThan(pal.light.luminance, pal.mid.luminance, p)
            XCTAssertLessThan(pal.dark.luminance, pal.mid.luminance - 0.03, "shading inverts for \(p)")
            XCTAssertLessThan(pal.outline.luminance, pal.dark.luminance + 0.01, p)
            XCTAssertGreaterThan(pal.belly.luminance, pal.mid.luminance, p)
            XCTAssertGreaterThan(pal.blush.red, pal.blush.green, "blush stays warm")
        }
    }

    func testNoBrowsAtRestAndFamilyTruth() throws {
        XCTAssertFalse(AliveMolibooRigRenderer.showsBrows(slots: ["eyeL": "eyeBead", "eyeR": "eyeBead"]))
        XCTAssertFalse(AliveMolibooRigRenderer.showsBrows(slots: ["eyeL": "eyeHappy", "eyeR": "eyeHappy"]))
        XCTAssertFalse(AliveMolibooRigRenderer.showsBrows(slots: ["eyeL": "eyeNarrow", "eyeR": "eyeNarrow"]),
                       "sleepy has no brows")
        XCTAssertTrue(AliveMolibooRigRenderer.showsBrows(slots: ["eyeL": "eyeNarrow", "eyeR": "eyeBead"]),
                      "tease only")
        func rig(_ n: String) throws -> MolibooRig {
            try MolibooRig.decode(repoFile("Tools/moliboo/rig/examples/\(n).rig.json"))
        }
        let wisp = try rig("wisp-drop")
        XCTAssertFalse(wisp.bones.contains { $0.id.hasPrefix("foot") || $0.id.hasPrefix("arm") },
                       "a wisp never grows legs or arms")
        for name in ["floating-blob", "sprite-winged", "cub"] {
            let r = try rig(name)
            XCTAssertTrue(Set(["armL", "armR"]).isSubset(of: Set(r.bones.map(\.id))), "\(name) paws")
        }
        XCTAssertFalse(try rig("floating-blob").bones.contains { $0.id.hasPrefix("foot") },
                       "floating hovers; its shadow does the ground")
    }
}

final class MolibooDNAV2Tests: XCTestCase {
    func testCatalogueCountsAndUniqueIDs() {
        let c = MolibooDNAV2Catalogue.self
        XCTAssertEqual(c.bodyShapes.count, 25)
        for f in ["puff", "orb", "wisp", "sprite", "cub"] {
            XCTAssertEqual(c.bodyShapes.filter { $0.family == f }.count, 5, f)
        }
        XCTAssertEqual(c.eyes.count, 24); XCTAssertEqual(c.mouths.count, 24)
        XCTAssertEqual(c.cheeks.count, 18); XCTAssertEqual(c.faceMarkings.count, 12)
        XCTAssertEqual(c.brows.count, 10); XCTAssertEqual(c.patterns.count, 26)
        XCTAssertEqual(c.ramps.count, 28); XCTAssertEqual(c.textures.count, 22)
        XCTAssertEqual(c.postures.count, 12); XCTAssertEqual(c.motifs.count, 6)
        for ids in [c.eyes.map(\.id), c.mouths.map(\.id), c.bodyShapes.map(\.id),
                    c.ramps.map(\.id), c.patterns, c.textures.map(\.id), c.postures.map(\.id)] {
            XCTAssertEqual(Set(ids).count, ids.count)
        }
        XCTAssertEqual(c.textures.filter { $0.families.contains("wisp") }.count, 10)
        XCTAssertEqual(c.textures.filter { $0.families.contains("puff") }.count, 15)
    }

    private func dna(version: Int, eye: String = "eye_01_classic_bead",
                     texture: String = "gouache", body: String = "puff",
                     shape: String = "puff_mochi") throws -> MolibooGenesisDNA {
        let json = """
        {"version":\(version),"appearance":{"body":"\(body)","silhouette":"round","eyes":"round",
        "palette":{"primary":"#6FA287","secondary":"#596C62","accent":"#E9B44C"},
        "traits":{"motif":"petal","body_shape":"\(shape)","width_step":0,"height_step":0,
        "eye_set":"\(eye)","mouth_set":"mouth_02_classic","cheek_set":"cheek_01_soft_round",
        "face_marking":"face_01_clean","brow_style":"brow_02_long_arc","ramp":"mosslight",
        "pattern":"plain_belly","texture":"\(texture)","posture":"attentive"}},"aptitudes":[]}
        """
        return MolibooGenesisDNA(json: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func testV2DecodesAndV1StaysLegacy() throws {
        let v2 = try dna(version: 2)
        XCTAssertEqual(MolibooDNAV2Identity.resolve(family: "puff", traits: v2.v2Traits)?.shape.id, "puff_mochi")
        XCTAssertTrue(MolibooDNAV2Identity.resolve(family: "puff", traits: v2.v2Traits)!.faceIsLegal)
        // Unknown trait, wrong-family shape and illegal texture never invent.
        XCTAssertNil(MolibooDNAV2Identity.resolve(family: "puff", traits: try dna(version: 2, eye: "eye_99_nope").v2Traits))
        XCTAssertNil(MolibooDNAV2Identity.resolve(family: "puff", traits: try dna(version: 2, shape: "cub_mochi").v2Traits))
        XCTAssertNil(MolibooDNAV2Identity.resolve(family: "wisp", traits: try dna(version: 2, texture: "short_fur", body: "wisp", shape: "wisp_drop").v2Traits))
        let v1 = MolibooGenesisDNA(body: "puff", silhouette: "wide", eyes: "sparkle",
                                   palettePrimary: "#63D67B", paletteSecondary: "#2E8B6B",
                                   paletteAccent: "#F6CE5A", aptitudes: [])
        XCTAssertNil(v1.version); XCTAssertNil(v1.v2Traits)
        if let figure = AliveMolibooResidentFigure.resolve(dna: v1) {
            XCTAssertNil(figure.style.identity)
            XCTAssertEqual(figure.style.scaleX, 1.08); XCTAssertEqual(figure.style.scaleY, 0.94)
            XCTAssertEqual(figure.style.eyeSet, "sparkle")
        }
    }

    func testRampContrastFloors() throws {
        func ratio(_ a: MolibooRGB, _ b: MolibooRGB) -> Double {
            func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            func lum(_ c: MolibooRGB) -> Double { 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue) }
            return (max(lum(a), lum(b)) + 0.05) / (min(lum(a), lum(b)) + 0.05)
        }
        for r in MolibooDNAV2Catalogue.ramps {
            let mid = try XCTUnwrap(MolibooRGB(hex: r.mid))
            XCTAssertGreaterThanOrEqual(ratio(try XCTUnwrap(MolibooRGB(hex: r.outline)), mid), 2.2, r.id)
            XCTAssertGreaterThanOrEqual(ratio(try XCTUnwrap(MolibooRGB(hex: r.belly)), mid), 1.35, r.id)
            let marking = ratio(try XCTUnwrap(MolibooRGB(hex: r.marking)), mid)
            XCTAssertTrue((1.05...1.65).contains(marking), "\(r.id) marking \(marking)")
        }
    }
}
