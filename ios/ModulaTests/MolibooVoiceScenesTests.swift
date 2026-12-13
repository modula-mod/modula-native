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
                _ fences: MolibooSoundFences = MolibooSoundFences(serverFocusUnconfirmed: false),
                since: TimeInterval? = nil, protected: Bool = false) -> Bool {
            MolibooSoundGate.shouldSound(cue: cue, origin: origin, enabled: enabled,
                                         volume: volume, fences: fences,
                                         secondsSinceSameCue: since,
                                         ambientProtected: protected)
        }
        XCTAssertTrue(ok())
        XCTAssertFalse(ok(enabled: false))
        XCTAssertFalse(ok(volume: 0))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(focusOrDND: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.sleep, .ambient, MolibooSoundFences(focusOrDND: true, dozing: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(dozing: true, serverFocusUnconfirmed: false)))
        XCTAssertTrue(ok(.sleep, .ambient, MolibooSoundFences(dozing: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(voiceOver: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.boop, .direct, MolibooSoundFences(sceneActive: false, serverFocusUnconfirmed: false)))
        // Ambient is fenced harder than a finger.
        XCTAssertFalse(ok(.laugh, .ambient, MolibooSoundFences(reduceMotion: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.laugh, .ambient, MolibooSoundFences(lowPower: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.walk, .ambient, protected: true))
        XCTAssertTrue(ok(.boop, .direct, MolibooSoundFences(reduceMotion: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.walk, .direct, MolibooSoundFences(reduceMotion: true, serverFocusUnconfirmed: false)))
        XCTAssertFalse(ok(.spin, .direct, MolibooSoundFences(reduceMotion: true, serverFocusUnconfirmed: false)))
        // Rate limits.
        XCTAssertFalse(ok(.walk, .ambient, since: 0.2))
        XCTAssertTrue(ok(.walk, .ambient, since: 1.0))
        XCTAssertFalse(ok(.boop, .direct, since: 0.05))
    }

    func testModeReelTickReadsTheFullFence() {
        // The edge reel's tick bypasses MolibooSounds, so its Bool
        // is the full alive fence: a local Focus kind that reads
        // online can never sound it past Quiet Hours, Invisible or
        // a server that has not answered yet.
        let clear = MolibooSoundFences(serverFocusUnconfirmed: false)
        XCTAssertTrue(clear.allowsModeReelTick(stageDozing: false),
                      "resolved, confirmed and awake may tick")
        XCTAssertFalse(MolibooSoundFences(
            serverFocusUnconfirmed: false,
            visitModeUnresolved: true).allowsModeReelTick(stageDozing: false),
            "an unresolved visit may yet be Focus")
        XCTAssertFalse(MolibooSoundFences().allowsModeReelTick(stageDozing: false),
                       "unconfirmed by default is quiet")
        XCTAssertFalse(MolibooSoundFences(
            serverFocusUnconfirmed: true).allowsModeReelTick(stageDozing: false),
            "no server confirmation, no tick")
        XCTAssertFalse(MolibooSoundFences(
            focusOrDND: true,
            serverFocusUnconfirmed: false).allowsModeReelTick(stageDozing: false),
            "Focus, Do Not Disturb and Invisible share this fence")
        XCTAssertFalse(MolibooSoundFences(
            dozing: true,
            serverFocusUnconfirmed: false).allowsModeReelTick(stageDozing: false))
        XCTAssertFalse(clear.allowsModeReelTick(stageDozing: true),
                       "the stage's dozing, which a session fence never carries")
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

    @MainActor
    func testSoundFenceSessionFailsClosedUntilConfirmedAndOnFailure() async {
        struct Offline: Error {}
        let preferences: JSONValue = .object([
            "enabled": .bool(true), "categories": .object([:]),
            "quietHours": .object([
                "enabled": .bool(false), "start": .string("22:00"),
                "end": .string("07:00"), "timezone": .string("UTC"),
                "manualActive": .bool(false), "manualUntil": .null,
                "activeNow": .bool(false), "effectiveEndsAt": .null]),
            "version": .number(1), "updatedAt": .string("2000-01-01T00:00:00.000Z")])
        func readBack(invisible: Bool) -> MolibooSoundFenceSession.Transport {
            { _, path, _ in
                if path == FocusSession.focusPath {
                    return .object(["invisible": .bool(invisible), "idlePinned": .bool(false),
                                    "effectiveStatus": .string(invisible ? "invisible" : "online")])
                }
                return preferences
            }
        }
        func fences(_ session: MolibooSoundFenceSession) -> MolibooSoundFences {
            session.fences(registryID: nil, reduceMotion: false, sceneActive: true)
        }
        // Unconfirmed is quiet in the gate itself, direct or ambient.
        for origin in [MolibooSoundOrigin.direct, .care, .ambient] {
            XCTAssertFalse(MolibooSoundGate.shouldSound(
                cue: .boop, origin: origin, enabled: true, volume: 0.8,
                fences: MolibooSoundFences(serverFocusUnconfirmed: true),
                secondsSinceSameCue: nil))
        }
        let session = MolibooSoundFenceSession()
        XCTAssertTrue(fences(session).serverFocusUnconfirmed,
                      "quiet before any load, never a guessed online")
        await session.load(accountID: "a1") { _, _, _ in throw Offline() }
        XCTAssertTrue(fences(session).serverFocusUnconfirmed, "quiet on failure")
        // A Focus answer without the Quiet Hours read-back is not a
        // confirmation either.
        await session.load(accountID: "a1") { _, path, _ in
            if path == FocusSession.focusPath {
                return .object(["invisible": .bool(false), "idlePinned": .bool(false),
                                "effectiveStatus": .string("online")])
            }
            throw Offline()
        }
        XCTAssertTrue(fences(session).serverFocusUnconfirmed)
        await session.load(accountID: "a1", transport: readBack(invisible: false))
        XCTAssertFalse(fences(session).serverFocusUnconfirmed)
        // A failed reload drops the earlier success rather than
        // sounding on a state the server may have moved past.
        await session.load(accountID: "a1") { _, _, _ in throw Offline() }
        XCTAssertTrue(fences(session).serverFocusUnconfirmed)
        await session.load(accountID: "a1", transport: readBack(invisible: true))
        XCTAssertFalse(fences(session).serverFocusUnconfirmed)
        XCTAssertTrue(fences(session).focusOrDND, "the confirmed Invisible mask")
        // Another account starts unconfirmed; nobody is quiet too.
        session.activate(accountID: "a2")
        XCTAssertTrue(fences(session).serverFocusUnconfirmed)
        await session.load(accountID: nil, transport: readBack(invisible: false))
        XCTAssertTrue(fences(session).serverFocusUnconfirmed)
        // A tab-bar confirmation never confirms an unconfirmed session,
        // and only ever lands for its own account.
        session.activate(accountID: "a1")
        session.adoptConfirmedFocus(
            PresenceFocus(invisible: false, idlePinned: false, effectiveStatus: .online),
            accountID: "a1")
        XCTAssertTrue(fences(session).serverFocusUnconfirmed)
        XCTAssertNil(session.focus)
        await session.load(accountID: "a1", transport: readBack(invisible: false))
        session.adoptConfirmedFocus(
            PresenceFocus(invisible: true, idlePinned: false, effectiveStatus: .invisible),
            accountID: "someone-else")
        XCTAssertEqual(session.focus?.invisible, false, "another account's state never lands")
        session.adoptConfirmedFocus(
            PresenceFocus(invisible: true, idlePinned: false, effectiveStatus: .invisible),
            accountID: "a1")
        XCTAssertTrue(fences(session).focusOrDND,
                      "turning Invisible on quiets cues at once")
    }

    @MainActor
    func testLegacyMascotCuesShareTheGateAndVolume() {
        // Every legacy cue is judged as a real voice cue: a hop is
        // motion, so Reduce Motion holds it like a jump.
        XCTAssertEqual(MascotSound.Cue.allCases.count, 6)
        XCTAssertEqual(MascotSound.Cue.hop.gateCue, .jump)
        XCTAssertEqual(MascotSound.Cue.pop.gateCue, .boop)
        XCTAssertEqual(MascotSound.Cue.tick.gateCue, .sniff)
        for cue in MascotSound.Cue.allCases {
            for fenced in [MolibooSoundFences(focusOrDND: true, serverFocusUnconfirmed: false),
                           MolibooSoundFences(serverFocusUnconfirmed: true),
                           MolibooSoundFences(voiceOver: true, serverFocusUnconfirmed: false),
                           MolibooSoundFences(sceneActive: false, serverFocusUnconfirmed: false)] {
                XCTAssertFalse(MolibooSoundGate.shouldSound(
                    cue: cue.gateCue, origin: .direct, enabled: true, volume: 0.8,
                    fences: fenced, secondsSinceSameCue: nil), cue.rawValue)
            }
            XCTAssertFalse(MolibooSoundGate.shouldSound(
                cue: cue.gateCue, origin: .direct, enabled: true, volume: 0,
                fences: MolibooSoundFences(serverFocusUnconfirmed: false), secondsSinceSameCue: nil), cue.rawValue)
            XCTAssertFalse(MolibooSoundGate.shouldSound(
                cue: cue.gateCue, origin: .ambient, enabled: true, volume: 0.8,
                fences: MolibooSoundFences(lowPower: true, serverFocusUnconfirmed: false),
                secondsSinceSameCue: nil), cue.rawValue)
        }
        XCTAssertFalse(MolibooSoundGate.shouldSound(
            cue: MascotSound.Cue.hop.gateCue, origin: .direct, enabled: true, volume: 0.8,
            fences: MolibooSoundFences(reduceMotion: true, serverFocusUnconfirmed: false), secondsSinceSameCue: nil))
        // The account's volume scales the tones, and the buffer key
        // bucket moves with it so no old buffer replays louder.
        let tones = [ModulaSynthTone(from: 520, to: 880, dur: 0.09, gain: 0.32)]
        XCTAssertEqual(MolibooSounds.scaled(tones, volume: 1), tones)
        XCTAssertEqual(MolibooSounds.scaled(tones, volume: 0.5)[0].gain,
                       0.32 * pow(0.5, 1.4), accuracy: 0.000001)
        XCTAssertLessThan(MolibooSounds.scaled(tones, volume: 0.5)[0].gain, 0.32)
        XCTAssertNotEqual(MolibooSounds.volumeBucket(0.5), MolibooSounds.volumeBucket(1))
    }

    @MainActor
    func testUnconfirmedWorldAndStudioStagesStayQuietSeparatelyFromMotion() async {
        struct Offline: Error {}
        func sounds(_ fences: MolibooSoundFences,
                    _ origin: MolibooSoundOrigin = .direct) -> Bool {
            MolibooSoundGate.shouldSound(cue: .boop, origin: origin, enabled: true,
                                         volume: 0.8, fences: fences,
                                         secondsSinceSameCue: nil)
        }
        // An unsupplied fence is unconfirmed, never a guessed online.
        XCTAssertTrue(MolibooSoundFences().serverFocusUnconfirmed)
        XCTAssertFalse(sounds(MolibooSoundFences()))
        let companion = MolibooGenesisCompanion(
            registryID: "MLB-GEN-730", instanceId: nil, characterID: nil,
            characterNumber: nil, characterKey: nil, characterName: nil,
            familyID: nil, familyLabel: nil, name: "Luna", bornAt: nil,
            origin: nil, bond: nil, transferable: false, status: nil,
            dna: nil, embeddedCertificate: nil, revealIsNew: nil)
        XCTAssertTrue(AliveMolibooResidentView(companion: companion)
            .soundFences.serverFocusUnconfirmed,
            "a resident handed no fence stays quiet")

        // The World path: the visit posture and a motion fence that
        // reads online (the local fallback) confirm nothing. Before
        // the session's Focus + Quiet Hours read-backs land, and
        // after they fail, the resident carries the unconfirmed
        // fence whole and the stage merge cannot clear it.
        let world = MolibooSoundFenceSession()
        func worldFences() -> MolibooSoundFences {
            world.fences(registryID: companion.registryID, visitMode: .resolved(.companion),
                         knownFocusOrDND: false, reduceMotion: false,
                         sceneActive: true)
        }
        do {
            let fences = worldFences()
            let resident = AliveMolibooResidentView(
                companion: companion, focusOrDND: false,
                soundFences: fences, compact: true)
            XCTAssertFalse(resident.focusOrDND, "motion is told no Focus state")
            XCTAssertEqual(resident.soundFences, fences, "the full fence, not a bool")
            let staged = resident.soundFences.mergingStage(
                quietHoursSignal: false, dozing: false, reduceMotion: false,
                lowPower: false, sceneActive: true)
            XCTAssertTrue(staged.serverFocusUnconfirmed)
            XCTAssertFalse(sounds(staged), "quiet on a tap")
            XCTAssertFalse(sounds(staged, .ambient), "quiet unasked")
            XCTAssertFalse(sounds(staged, .care), "quiet for care")
        }
        await world.load(accountID: "a1") { _, _, _ in throw Offline() }
        XCTAssertTrue(worldFences().serverFocusUnconfirmed, "a failed World load")
        XCTAssertFalse(sounds(worldFences()))

        // The Studio path: its session's full fence reaches the
        // wardrobe content exactly, where only the motion bool used
        // to survive, and the fitting stage preserves every field.
        let studio = MolibooSoundFenceSession()
        var studioFences = studio.fences(registryID: companion.registryID,
                                         visitMode: .resolved(.companion),
                                         knownFocusOrDND: false,
                                         reduceMotion: false, sceneActive: true)
        studioFences.voiceOver = true
        studioFences.lowPower = true
        let content = MolibooResidentWardrobeContent(
            companion: companion, outfit: .bare, scene: .studio,
            focusOrDND: studioFences.focusOrDND, soundFences: studioFences)
        XCTAssertEqual(content.soundFences, studioFences)
        XCTAssertTrue(content.soundFences.serverFocusUnconfirmed)
        let fitting = content.soundFences.mergingStage(
            quietHoursSignal: false, dozing: false, reduceMotion: false,
            lowPower: false, sceneActive: true)
        XCTAssertEqual(fitting, studioFences, "the stage clears nothing")
        XCTAssertFalse(sounds(fitting))
        XCTAssertTrue(MolibooResidentWardrobeContent(
            companion: companion, outfit: .bare, scene: .studio)
            .soundFences.serverFocusUnconfirmed,
            "a wardrobe handed no fence stays quiet")

        // Confirmed is not permanently quiet, and the stage's own
        // conditions only ever add: a quiet-hours signal, dozing,
        // Reduce Motion, Low Power or an inactive scene each fence
        // a confirmed fence without touching its confirmation.
        let confirmed = MolibooSoundFences(serverFocusUnconfirmed: false)
        let open = confirmed.mergingStage(quietHoursSignal: false, dozing: false,
                                          reduceMotion: false, lowPower: false,
                                          sceneActive: true)
        XCTAssertEqual(open, confirmed)
        XCTAssertTrue(sounds(open))
        let held = confirmed.mergingStage(quietHoursSignal: true, dozing: true,
                                          reduceMotion: true, lowPower: true,
                                          sceneActive: false)
        XCTAssertTrue(held.focusOrDND && held.dozing && held.reduceMotion
                      && held.lowPower && !held.sceneActive)
        XCTAssertFalse(held.serverFocusUnconfirmed)
        XCTAssertFalse(sounds(held))
    }

    @MainActor
    func testConfirmedServerNeverSoundsAnUnresolvedVisit() async {
        // The race this fences: the World's sound session loads in
        // its own task and can confirm the server Focus and Quiet
        // Hours before arrival resolves the visit's posture, whose
        // presentation state still reads Companion. A pending Focus
        // pre-selection is in no stored mode, so confirmed plus
        // unresolved must be quiet -- on the stage, and in the
        // Studio and stickers that visit opened.
        let defaults = UserDefaults.standard
        let keys = [QuietHoursWindow.enabledKey, QuietHoursWindow.startKey,
                    QuietHoursWindow.endKey, QuietHoursWindow.manualActiveKey,
                    QuietHoursWindow.manualUntilKey, QuietHoursWindow.timezoneKey,
                    ModulaPreferences.Key.focusFilterActive]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(false, forKey: ModulaPreferences.Key.focusFilterActive)
        let session = MolibooSoundFenceSession()
        await session.load(accountID: "a1") { _, path, _ in
            if path == FocusSession.focusPath {
                return .object(["invisible": .bool(false), "idlePinned": .bool(false),
                                "effectiveStatus": .string("online")])
            }
            return .object([
                "enabled": .bool(true), "categories": .object([:]),
                "quietHours": .object([
                    "enabled": .bool(false), "start": .string("22:00"),
                    "end": .string("07:00"), "timezone": .string("UTC"),
                    "manualActive": .bool(false), "manualUntil": .null,
                    "activeNow": .bool(false), "effectiveEndsAt": .null]),
                "version": .number(1),
                "updatedAt": .string("2000-01-01T00:00:00.000Z")])
        }
        func fences(_ visitMode: MolibooVisitModeResolution) -> MolibooSoundFences {
            session.fences(registryID: "MLB-GEN-730", visitMode: visitMode,
                           knownFocusOrDND: false, reduceMotion: false,
                           sceneActive: true)
        }
        func sounds(_ fences: MolibooSoundFences,
                    _ origin: MolibooSoundOrigin = .direct) -> Bool {
            MolibooSoundGate.shouldSound(cue: .boop, origin: origin, enabled: true,
                                         volume: 0.8, fences: fences,
                                         secondsSinceSameCue: nil)
        }

        let unresolved = fences(.unresolved)
        XCTAssertFalse(unresolved.serverFocusUnconfirmed,
                       "the server really did confirm first")
        XCTAssertTrue(unresolved.visitModeUnresolved)
        XCTAssertFalse(unresolved.focusOrDND,
                       "motion is told no Focus state nobody resolved")
        for origin in [MolibooSoundOrigin.direct, .care, .ambient] {
            XCTAssertFalse(sounds(unresolved, origin),
                           "confirmed plus unresolved is quiet")
        }
        XCTAssertFalse(sounds(unresolved.mergingStage(
            quietHoursSignal: false, dozing: false, reduceMotion: false,
            lowPower: false, sceneActive: true)),
            "the stage merge cannot clear it")

        let focus = fences(.resolved(.focus))
        XCTAssertFalse(focus.visitModeUnresolved)
        XCTAssertTrue(focus.focusOrDND, "the resolved Focus posture")
        XCTAssertFalse(sounds(focus))
        XCTAssertFalse(sounds(focus, .ambient))

        let companion = fences(.resolved(.companion))
        XCTAssertFalse(companion.visitModeUnresolved)
        XCTAssertFalse(companion.focusOrDND)
        XCTAssertTrue(sounds(companion),
                      "a resolved Companion is audible, not quiet for good")

        // The surfaces a visit opens carry the resolution itself:
        // unresolved is passed as unresolved, never a Companion.
        let resident = MolibooGenesisCompanion(
            registryID: "MLB-GEN-730", instanceId: nil, characterID: nil,
            characterNumber: nil, characterKey: nil, characterName: nil,
            familyID: nil, familyLabel: nil, name: "Luna", bornAt: nil,
            origin: nil, bond: nil, transferable: false, status: nil,
            dna: nil, embeddedCertificate: nil, revealIsNew: nil)
        XCTAssertEqual(MolibooResidentStudioView(
            resident: resident, knownFocusOrDND: false,
            visitMode: .unresolved).visitMode, .unresolved)
        XCTAssertNil(MolibooResidentStudioView(resident: resident).visitMode,
                     "a Settings door has no visit and keeps the stored posture")
        XCTAssertEqual(MolibooStickerSheet(
            resident: resident, knownFocusOrDND: false,
            visitMode: .unresolved) { _ in }.visitMode, .unresolved)
    }
}
