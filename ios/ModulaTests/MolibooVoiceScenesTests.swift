import UIKit
import XCTest
@testable import Modula

final class MolibooVoiceScenesTests: XCTestCase {
    private func dna(_ body: String, primary: String = "#7AC7B8",
                     energy: Int = 60) -> MolibooGenesisDNA {
        MolibooGenesisDNA(body: body, silhouette: "round", eyes: "round",
                          paletteName: "tide", palettePrimary: primary,
                          paletteSecondary: "#2C6E6A", paletteAccent: "#F2A65A",
                          curiosity: 70, energy: energy, sociability: 55,
                          humour: "gentle", patience: "steady",
                          communication: "warm", aptitudes: [],
                          lineageFamily: nil, lineageOrigin: nil, generation: 1)
    }

    func testSameMolibooSameVoiceAndFamiliesDiffer() throws {
        let a = try XCTUnwrap(MolibooVoice.derive(dna: dna("cub")))
        XCTAssertEqual(a, MolibooVoice.derive(dna: dna("cub")))
        XCTAssertNotEqual(a.fingerprint,
                          MolibooVoice.derive(dna: dna("cub", primary: "#B87AC7"))?.fingerprint)
        var bases = Set<Double>()
        for family in ["cub", "puff", "orb", "wisp", "sprite"] {
            let v = try XCTUnwrap(MolibooVoice.derive(dna: dna(family)))
            bases.insert(v.baseFrequency)
            XCTAssertTrue((0.92...1.09).contains(v.pitch), family)
            XCTAssertTrue((0.9...1.12).contains(v.pace), family)
        }
        XCTAssertEqual(bases.count, 5)
        XCTAssertNil(MolibooVoice.derive(dna: dna("unknown")))
        XCTAssertNil(MolibooVoice.derive(dna: nil))
        // A wisp breathes, an orb rings clean.
        XCTAssertGreaterThan(try XCTUnwrap(MolibooVoice.derive(dna: dna("wisp"))).brightness,
                             try XCTUnwrap(MolibooVoice.derive(dna: dna("orb"))).brightness)
    }

    func testEveryCueIsShortQuietAndReal() throws {
        for family in ["cub", "puff", "orb", "wisp", "sprite"] {
            let v = try XCTUnwrap(MolibooVoice.derive(dna: dna(family)))
            for cue in MolibooVoiceCue.allCases {
                let tones = v.tones(cue, travelSeconds: 1.6)
                XCTAssertFalse(tones.isEmpty, "\(family) \(cue)")
                XCTAssertTrue(tones.contains { $0.gain > 0 }, "\(family) \(cue)")
                XCTAssertTrue(tones.allSatisfy { $0.gain >= 0 && $0.gain <= 0.26 && $0.dur > 0 },
                              "\(family) \(cue)")
                let span = tones.reduce(0) { $0 + $1.dur }
                XCTAssertLessThanOrEqual(span, cue.isLocomotion ? 2.6 : 1.3, "\(family) \(cue) \(span)")
            }
            // A run steps more often than a walk over the same journey.
            XCTAssertGreaterThan(v.tones(.run, travelSeconds: 1.6).count,
                                 v.tones(.walk, travelSeconds: 1.6).count, family)
            // Travel is capped: no drum loop from a long crossing.
            XCTAssertLessThanOrEqual(v.tones(.walk, travelSeconds: 60).reduce(0) { $0 + $1.dur }, 2.6)
        }
    }

    func testSoundGateFences() {
        func ok(_ cue: MolibooVoiceCue = .boop, _ origin: MolibooSoundOrigin = .direct,
                enabled: Bool = true, volume: Double = 0.8,
                _ fences: MolibooSoundFences = MolibooSoundFences(),
                since: TimeInterval? = nil, protected: Bool = false) -> Bool {
            MolibooSoundGate.shouldSound(cue: cue, origin: origin, enabled: enabled,
                                         volume: volume, fences: fences,
                                         secondsSinceSameCue: since,
                                         ambientProtected: protected)
        }
        XCTAssertTrue(ok())
        XCTAssertFalse(ok(enabled: false))
        XCTAssertFalse(ok(volume: 0))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(focusOrDND: true)))
        XCTAssertFalse(ok(.sleep, .ambient, MolibooSoundFences(focusOrDND: true, dozing: true)))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(dozing: true)))
        XCTAssertTrue(ok(.sleep, .ambient, MolibooSoundFences(dozing: true)))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(voiceOver: true)))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(sceneActive: false)))
        // Ambient is fenced harder than a finger.
        XCTAssertFalse(ok(.laugh, .ambient, MolibooSoundFences(reduceMotion: true)))
        XCTAssertFalse(ok(.laugh, .ambient, MolibooSoundFences(lowPower: true)))
        XCTAssertFalse(ok(.walk, .ambient, protected: true))
        XCTAssertTrue(ok(.boop, .direct, MolibooSoundFences(reduceMotion: true)))
        XCTAssertFalse(ok(.walk, .direct, MolibooSoundFences(reduceMotion: true)))
        XCTAssertFalse(ok(.spin, .direct, MolibooSoundFences(reduceMotion: true)))
        // Rate limits.
        XCTAssertFalse(ok(.walk, .ambient, since: 0.2))
        XCTAssertTrue(ok(.walk, .ambient, since: 1.0))
        XCTAssertFalse(ok(.boop, .direct, since: 0.05))
    }

    @MainActor
    func testSettingsAreAccountKeyedAndPurged() {
        let suite = "moliboo.voice.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: ModulaMascotSettings.soundsKey)
        let store = MolibooSoundSettingsStore(defaults: defaults)
        store.activate(accountID: "a1")
        XCTAssertFalse(store.settings.enabled, "the old off toggle is honoured")
        store.setEnabled(true); store.setVolume(0.4)
        let fresh = MolibooSoundSettingsStore(defaults: defaults)
        fresh.activate(accountID: "a1")
        XCTAssertEqual(fresh.settings, MolibooSoundSettings(enabled: true, volume: 0.4))
        fresh.resetForAccountChange()
        fresh.setVolume(0.1)   // no account: nothing is resurrected
        let again = MolibooSoundSettingsStore(defaults: defaults)
        again.activate(accountID: "a1")
        XCTAssertEqual(again.settings.volume, 0.4)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes
            .contains(MolibooSoundSettingsStore.keyPrefix))
    }

    func testScenesArePaintedGroundedAndHonest() {
        XCTAssertEqual(MolibooHomeScene.allCases.count, 7)
        // Shipped raw values keep a chosen home chosen.
        XCTAssertEqual(MolibooHomeScene(rawValue: "studio"), .studio)
        XCTAssertEqual(MolibooHomeScene(rawValue: "meadow"), .meadow)
        XCTAssertEqual(MolibooHomeScene(rawValue: "library"), .library)
        for scene in MolibooHomeScene.allCases {
            XCTAssertNotNil(UIImage(named: scene.assetName), scene.rawValue)
            XCTAssertTrue(scene.groundBand.contains(scene.standingFraction), scene.rawValue)
            XCTAssertFalse(scene.title.isEmpty || scene.line.isEmpty)
            XCTAssertEqual(scene.timeTint(.morning).opacity, 0, scene.rawValue)
        }
        // The clock never fakes weather or a sunrise over the night hill.
        XCTAssertEqual(MolibooHomeScene.starlit.timeTint(.night).opacity, 0)
        XCTAssertGreaterThan(MolibooHomeScene.seaside.timeTint(.night).opacity, 0)
        XCTAssertEqual(MolibooHomeScene.library.drift, .dust)
        XCTAssertEqual(MolibooHomeScene.woodland.drift, .leaves)
        XCTAssertEqual(MolibooHomeScene.starlit.drift, .stars)
    }

    func testFlourishesOnlyReplaceTheSmilingRest() throws {
        let happy = AliveMolibooContext(expression: .smile)
        var seen: [MolibooSpriteState] = []
        for cycle in 0..<3 {
            let index = cycle * AliveMolibooAmbientScheduler.cycleLength + 6
            let beat = try XCTUnwrap(AliveMolibooAmbientScheduler.beat(
                index: index, context: happy, dozing: false))
            seen.append(try XCTUnwrap(MolibooLife.flourish(index: index, beat: beat,
                                                           spriteCapable: true)))
            // The same beat on a v1 or rig-held being stays the
            // smiling rest: no spin, sniff or yawn without a sprite.
            XCTAssertNil(MolibooLife.flourish(index: index, beat: beat, spriteCapable: false))
        }
        XCTAssertEqual(seen, [.spin, .sniff, .yawn])
        // No other beat, and no subdued face, ever flourishes.
        for index in 0..<24 where index % 8 != 6 {
            let beat = try XCTUnwrap(AliveMolibooAmbientScheduler.beat(
                index: index, context: happy, dozing: false))
            XCTAssertNil(MolibooLife.flourish(index: index, beat: beat, spriteCapable: true), "\(index)")
        }
        for face in [AliveMolibooExpression.sleepy, .neutral, .shy] {
            let beat = try XCTUnwrap(AliveMolibooAmbientScheduler.beat(
                index: 6, context: AliveMolibooContext(expression: face), dozing: false))
            XCTAssertNil(MolibooLife.flourish(index: 6, beat: beat, spriteCapable: true), "\(face)")
        }
        // Silent states stay silent; a bath bubbles.
        XCTAssertNil(MolibooLife.cue(for: .sleep))
        XCTAssertNil(MolibooLife.cue(for: .review))
        XCTAssertNil(MolibooLife.cue(for: .failed))
        XCTAssertEqual(MolibooLife.cue(for: .bathBubbles), .bathBubbles)
        XCTAssertEqual(MolibooLife.cue(for: .tickle), .laugh)
    }

    func testSpriteOnlyReactionsNeverReachTheRig() {
        for state in [MolibooSpriteState.wave, .spin, .sniff, .yawn] {
            XCTAssertTrue(MolibooLife.requiresSpriteFigure(state), "\(state)")
            XCTAssertFalse(MolibooLife.mayReact(state, spriteCapable: false), "\(state)")
            XCTAssertTrue(MolibooLife.mayReact(state, spriteCapable: true), "\(state)")
            // No sound is reached and no sparkle drawn for it either.
            XCTAssertNil(MolibooLife.drawnReaction(state, spriteCapable: false), "\(state)")
            XCTAssertEqual(MolibooLife.drawnReaction(state, spriteCapable: true), state)
        }
        // Care and touch keep their rig expression, springs and marks.
        for state in [MolibooSpriteState.tickle, .pokeHead, .dance, .munch,
                      .nuzzle, .bathBubbles, .wakeStretch] {
            XCTAssertFalse(MolibooLife.requiresSpriteFigure(state), "\(state)")
            XCTAssertEqual(MolibooLife.drawnReaction(state, spriteCapable: false), state)
        }
        XCTAssertNil(MolibooLife.drawnReaction(nil, spriteCapable: true))
    }

    func testOffStageFenceCoversFocusDNDAndInvisible() {
        func fenced(mode: MolibooMode = .companion, server: PresenceFocus? = nil,
                    quiet: Bool = false, known: Bool = false) -> Bool {
            MolibooSoundFenceResolver.focusOrDND(mode: mode, serverFocus: server,
                                                 quietActive: quiet, known: known)
        }
        XCTAssertFalse(fenced())
        XCTAssertFalse(fenced(server: PresenceFocus(invisible: false, idlePinned: true,
                                                    effectiveStatus: .idle)))
        XCTAssertTrue(fenced(mode: .focus), "the Moliboo's own Focus posture")
        XCTAssertTrue(fenced(quiet: true), "Do Not Disturb / quiet hours")
        XCTAssertTrue(fenced(server: PresenceFocus(invisible: true, idlePinned: false,
                                                   effectiveStatus: .invisible)),
                      "the server Invisible mask")
        XCTAssertTrue(fenced(server: PresenceFocus(invisible: false, idlePinned: false,
                                                   effectiveStatus: .invisible)))
        XCTAssertTrue(fenced(known: true), "the World's resolved visit fence")

        // The stored posture: this being's World mode wins, else the
        // home default, and another being's Focus never leaks in.
        let suite = "moliboo.voice.fence.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MolibooModeStore(defaults: defaults)
        store.userChose(.focus, forConversation: "world.r1")
        store.homeDefault = .companion
        XCTAssertEqual(MolibooSoundFenceResolver.mode(registryID: "r1", store: store), .focus)
        XCTAssertEqual(MolibooSoundFenceResolver.mode(registryID: "r2", store: store), .companion)
        XCTAssertEqual(MolibooSoundFenceResolver.mode(registryID: nil, store: store), .companion)
        XCTAssertEqual(MolibooSoundFenceResolver.mode(registryID: "", store: store), .companion)
    }
}
