import XCTest
@testable import Modula

/// Moliboo Presence S1 (DESIGN §1, §5.3): DNA→stage-sky determinism, the
/// Presence v1 style provider + per-user selection, the idle state machine
/// (sleep/wake, Focus Do Not Disturb), gaze drift, and the §1.4 motion policy
/// (Reduce Motion / Low Power / backgrounded / Board ceiling).
///
/// UNEXECUTED: written on the VPS, which has no Xcode. They are owed a run in
/// the Thu/Fri Mac session together with the compile-check.
final class MolibooPresenceTests: XCTestCase {

    // MARK: - Fixtures

    private func dna(primary: String? = "#FFD45C",
                     secondary: String? = "#FF9E7A",
                     accent: String? = "#7A5CFF",
                     family: String? = "Dreamers") -> MolibooGenesisDNA {
        MolibooGenesisDNA(body: "puff", silhouette: "round", eyes: "sparkle",
                          paletteName: "dawn", palettePrimary: primary,
                          paletteSecondary: secondary, paletteAccent: accent,
                          curiosity: 72, energy: 41, sociability: 58,
                          humour: "playful", patience: "high", communication: "warm",
                          aptitudes: ["research"], lineageFamily: family,
                          lineageOrigin: "Modula Genesis", generation: 1)
    }

    private var t0: Date { Date(timeIntervalSinceReferenceDate: 1_000_000) }

    // MARK: - DNA → stage sky

    func testSkyIsDeterministicForTheSameDNA() {
        let a = MolibooStageSky(dna: dna(), period: .afternoon)
        let b = MolibooStageSky(dna: dna(), period: .afternoon)
        XCTAssertNotNil(a)
        XCTAssertEqual(a, b, "The same DNA must always derive the same sky — two launches of one companion, one home.")
    }

    func testSkyGradientPairComesFromTheDNAPalette() {
        // A non-Dreamers family, so the §1.2 Dreamers dusk blend is not in play.
        let sky = MolibooStageSky(dna: dna(family: "The Originals"), period: .afternoon)
        XCTAssertNotNil(sky)
        // Afternoon tint is near-neutral (6%), so the pair still reads as the
        // DNA's own primary/secondary — derived, not themed.
        XCTAssertEqual(sky?.top.red ?? 0, 1.0, accuracy: 0.08)     // #FF…
        XCTAssertEqual(sky?.bottom.green ?? 0, 0.62, accuracy: 0.08) // …9E…
        XCTAssertEqual(sky?.particle, MolibooRGB(hex: "#7A5CFF"), "Particle colour is the DNA accent.")
    }

    func testDifferentDNAPalettesGiveDifferentSkies() {
        let a = MolibooStageSky(dna: dna(), period: .afternoon)
        let b = MolibooStageSky(dna: dna(primary: "#3EC6FF", secondary: "#1D4ED8", accent: "#0F172A"), period: .afternoon)
        XCTAssertNotNil(a); XCTAssertNotNil(b)
        XCTAssertNotEqual(a?.top, b?.top)
        XCTAssertNotEqual(a?.bottom, b?.bottom)
    }

    func testSkyIsNilWithoutADNAPalette() {
        XCTAssertNil(MolibooStageSky(dna: nil, period: .afternoon), "No companion DNA → no DNA sky; the caller keeps today's stage.")
        XCTAssertNil(MolibooStageSky(dna: dna(primary: nil, secondary: nil, accent: nil), period: .afternoon))
        XCTAssertNil(MolibooStageSky(dna: dna(primary: "not-a-colour"), period: .afternoon))
    }

    func testParticleCharacterFollowsLineageFamily() {
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "Dreamers"), .stars)
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "Stardust / Cosmic"), .stars)
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "Angels / Celestial"), .sparkles)
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "Underground / Nature"), .petals)
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "Tech / Neon"), .embers)
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "The Originals"), .motes)
        // Unknown families still resolve deterministically (stable hash, not hashValue).
        XCTAssertEqual(MolibooStageParticleCharacter.from(lineageFamily: "Unique lineage"),
                       MolibooStageParticleCharacter.from(lineageFamily: "Unique lineage"))
    }

    func testDreamersSkyIsDuskierThanTheSamePaletteInAnotherFamily() {
        let dreamers = MolibooStageSky(dna: dna(family: "Dreamers"), period: .afternoon)
        let originals = MolibooStageSky(dna: dna(family: "The Originals"), period: .afternoon)
        XCTAssertNotNil(dreamers); XCTAssertNotNil(originals)
        XCTAssertLessThan(dreamers?.top.luminance ?? 1, originals?.top.luminance ?? 0,
                          "§1.2: a Dreamers-lineage companion gets a duskier sky.")
    }

    func testTimeOfDayTintsTheLight() {
        let day = MolibooStageSky(dna: dna(family: "The Originals"), period: .afternoon)
        let night = MolibooStageSky(dna: dna(family: "The Originals"), period: .night)
        XCTAssertNotNil(day); XCTAssertNotNil(night)
        XCTAssertLessThan(night?.top.luminance ?? 1, day?.top.luminance ?? 0, "Night light is darker than day light.")
        XCTAssertLessThan(night?.bottom.luminance ?? 1, day?.bottom.luminance ?? 0)
        XCTAssertEqual(day?.particleCharacter, night?.particleCharacter,
                       "Time of day tints the light; it never changes the DNA-derived particle character.")
    }

    // MARK: - Presence style provider (§5.3)

    func testStyleProviderResolvesV1() {
        let provider = MolibooPresenceV1StyleProvider()
        let style = provider.style(for: .v1)
        XCTAssertEqual(style.version, .v1)
        XCTAssertEqual(style.version.title, "Presence v1")
        XCTAssertGreaterThan(style.sleepAfterSeconds, 0)
        XCTAssertFalse(style.blinkInterval.isEmpty)
    }

    func testStyleSelectionDefaultsToV1AndPersists() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "MolibooPresenceTests.\(UUID().uuidString)"))
        let store = MolibooPresenceStyleStore(defaults: suite)
        XCTAssertEqual(store.selectedVersion, .v1, "Default selection is Presence v1.")
        store.selectedVersion = .v1
        XCTAssertEqual(MolibooPresenceStyleStore(defaults: suite).selectedVersion, .v1)
        XCTAssertEqual(store.currentStyle().version, .v1)
    }

    func testUnknownStoredStyleVersionFallsBackToV1() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "MolibooPresenceTests.\(UUID().uuidString)"))
        suite.set("v99-from-a-future-build", forKey: MolibooPresenceStyleStore.selectionKey)
        let store = MolibooPresenceStyleStore(defaults: suite)
        XCTAssertEqual(store.selectedVersion, .v1, "An unknown stored version resolves to v1, never to nothing.")
        XCTAssertEqual(store.currentStyle().version, .v1)
    }

    // MARK: - Idle state machine (§1.3)

    func testDozesAfterProlongedInactivityAtNight() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(179), period: .night, quietActive: false)
        XCTAssertEqual(machine.phase, .awake)
        machine.tick(now: t0.addingTimeInterval(180), period: .night, quietActive: false)
        XCTAssertEqual(machine.phase, .dozing)
        XCTAssertFalse(machine.mayInitiateAmbient)
    }

    func testDaytimeDozeNeedsTwiceTheInactivity() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(240), period: .afternoon, quietActive: false)
        XCTAssertEqual(machine.phase, .awake, "Three minutes idle at midday is not sleep.")
        machine.tick(now: t0.addingTimeInterval(360), period: .afternoon, quietActive: false)
        XCTAssertEqual(machine.phase, .dozing)
    }

    func testAnyInteractionWakesInstantly() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(600), period: .night, quietActive: false)
        XCTAssertEqual(machine.phase, .dozing)
        machine.interact(at: t0.addingTimeInterval(600))
        XCTAssertEqual(machine.phase, .awake, "A tap or a message wakes the companion in the same instant.")
        XCTAssertTrue(machine.mayInitiateAmbient)
    }

    func testDoNotDisturbMeansCalmQuietPresence() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(10), period: .afternoon, quietActive: true)
        XCTAssertEqual(machine.phase, .calmQuiet)
        XCTAssertFalse(machine.mayInitiateAmbient, "Under Focus Do Not Disturb the companion never initiates.")
        machine.tick(now: t0.addingTimeInterval(20), period: .afternoon, quietActive: false)
        XCTAssertEqual(machine.phase, .awake)
    }

    func testGazeDriftIsDeterministicBoundedAndGated() {
        let now = t0.addingTimeInterval(42)
        let a = MolibooIdleStateMachine.gazeDrift(at: now, phase: .awake, reduceMotion: false)
        let b = MolibooIdleStateMachine.gazeDrift(at: now, phase: .awake, reduceMotion: false)
        XCTAssertEqual(a, b, "Gaze drift is a pure function of time.")
        XCTAssertLessThanOrEqual(abs(a), 0.6)
        let calm = MolibooIdleStateMachine.gazeDrift(at: now, phase: .calmQuiet, reduceMotion: false)
        XCTAssertLessThanOrEqual(abs(calm), abs(a), "Do Not Disturb damps the drift.")
        XCTAssertEqual(MolibooIdleStateMachine.gazeDrift(at: now, phase: .dozing, reduceMotion: false), 0)
        XCTAssertEqual(MolibooIdleStateMachine.gazeDrift(at: now, phase: .awake, reduceMotion: true), 0,
                       "Reduce Motion: no drift, ever.")
    }

    // MARK: - Motion policy (§1.4)

    func testMotionPolicyModes() {
        XCTAssertEqual(MolibooPresenceMotionPolicy.mode(reduceMotion: false, lowPowerMode: false, sceneActive: true), .full)
        XCTAssertEqual(MolibooPresenceMotionPolicy.mode(reduceMotion: false, lowPowerMode: true, sceneActive: true),
                       .breathingAndBlinkOnly, "Low Power Mode ⇒ breathing + blink only.")
        XCTAssertEqual(MolibooPresenceMotionPolicy.mode(reduceMotion: true, lowPowerMode: false, sceneActive: true),
                       .still, "Reduce Motion ⇒ still; expressions cross-fade or cut.")
        XCTAssertEqual(MolibooPresenceMotionPolicy.mode(reduceMotion: false, lowPowerMode: false, sceneActive: false),
                       .paused, "Backgrounded ⇒ paused.")
        XCTAssertEqual(MolibooPresenceMotionPolicy.mode(reduceMotion: true, lowPowerMode: true, sceneActive: false), .paused)
    }

    func testMotionPolicyGates() {
        XCTAssertTrue(MolibooPresenceMotionPolicy.allowsDriftOrMorph(.full))
        XCTAssertFalse(MolibooPresenceMotionPolicy.allowsDriftOrMorph(.breathingAndBlinkOnly))
        XCTAssertFalse(MolibooPresenceMotionPolicy.allowsDriftOrMorph(.still))
        XCTAssertTrue(MolibooPresenceMotionPolicy.allowsBreathingAndBlink(.full))
        XCTAssertTrue(MolibooPresenceMotionPolicy.allowsBreathingAndBlink(.breathingAndBlinkOnly))
        XCTAssertFalse(MolibooPresenceMotionPolicy.allowsBreathingAndBlink(.still))
        XCTAssertFalse(MolibooPresenceMotionPolicy.allowsBreathingAndBlink(.paused))
        for mode in [MolibooPresenceMotionMode.full, .breathingAndBlinkOnly, .still, .paused] {
            XCTAssertTrue(MolibooPresenceMotionPolicy.particleFieldIsStatic(mode),
                          "The v1 particle field is static unless transitioning, in every mode.")
        }
    }

    // MARK: - Motion and feel policy (the Settings toggles tell the truth)

    private func feel(system: Bool = false, extra: Bool = false,
                      playful: Bool = true, haptics: Bool = true) -> MolibooMotionFeelPolicy {
        MolibooMotionFeelPolicy(systemReduceMotion: system, extraMotionReduction: extra,
                                playfulAnimations: playful, hapticsEnabled: haptics)
    }

    func testMotionFeelMatrix() {
        // Motion is full only when nothing is reduced and playful is on. The
        // haptics toggle never changes the motion answer.
        for system in [false, true] {
            for extra in [false, true] {
                for playful in [false, true] {
                    for haptics in [false, true] {
                        let p = feel(system: system, extra: extra, playful: playful, haptics: haptics)
                        let expected: MolibooMotionFeelPolicy.Motion =
                            (system || extra) ? .stillReduceMotion : (playful ? .full : .stillPlayfulOff)
                        XCTAssertEqual(p.motion, expected,
                                       "system \(system) extra \(extra) playful \(playful) haptics \(haptics)")
                        XCTAssertEqual(p.allowsPlayfulMotion, expected == .full)
                        XCTAssertEqual(p.isStill, expected != .full)
                    }
                }
            }
        }
    }

    func testReduceMotionAlwaysWins() {
        // Playful on cannot re-allow what iOS refused, and the reason
        // stays Reduce Motion even when playful is off too, so the hub
        // copy can say why the Moliboo is calm.
        XCTAssertEqual(feel(system: true, playful: true).motion, .stillReduceMotion)
        XCTAssertEqual(feel(system: true, playful: false).motion, .stillReduceMotion)
        // Modula's own Extra motion reduction is the same refusal, never
        // a second, weaker one this policy could override.
        XCTAssertEqual(feel(extra: true, playful: true).motion, .stillReduceMotion)
        XCTAssertNil(feel(system: true).animation(.snappy))
        XCTAssertNil(feel(extra: true).animation(.spring))
    }

    func testPlayfulOffIsStillAndFullMotionKeepsItsAnimation() {
        XCTAssertEqual(feel(playful: false).motion, .stillPlayfulOff)
        XCTAssertTrue(feel(playful: false).isStill)
        XCTAssertNil(feel(playful: false).animation(.snappy),
                     "Playful off: the change lands still, it does not spring there.")
        XCTAssertEqual(feel().motion, .full)
        XCTAssertNotNil(feel().animation(.snappy))
    }

    func testHapticsOffMeansNoCallInEveryMotionState() {
        // The pure decision behind playHaptic/playHapticTexture: off is
        // off whether the Moliboo is moving, still by choice or still by
        // Reduce Motion, and stillness alone never silences a tap the
        // person left on.
        for p in [feel(haptics: false), feel(playful: false, haptics: false),
                  feel(system: true, haptics: false), feel(extra: true, haptics: false)] {
            XCTAssertFalse(p.shouldPlayHaptics)
        }
        XCTAssertTrue(feel().shouldPlayHaptics)
        XCTAssertTrue(feel(playful: false).shouldPlayHaptics)
        XCTAssertTrue(feel(system: true).shouldPlayHaptics)
    }

    func testCelebrationSymbolAndCardInspectAreStillWheneverMotionIs() {
        // The Moliboo-off celebration symbol and the binder inspect
        // zoom follow the same precedence as everything else: iOS
        // Reduce Motion, Extra motion reduction and Playful off each
        // refuse both, whatever the other toggles say, and only full
        // motion may bounce or zoom. Haptics never change the answer.
        for p in [feel(system: true), feel(system: true, playful: false),
                  feel(extra: true), feel(extra: true, playful: false),
                  feel(system: true, extra: true), feel(playful: false),
                  feel(extra: true, haptics: false), feel(playful: false, haptics: false)] {
            XCTAssertFalse(p.allowsCelebrationSymbolBounce)
            XCTAssertEqual(p.cardInspectPresentation, .still)
        }
        XCTAssertTrue(feel().allowsCelebrationSymbolBounce)
        XCTAssertEqual(feel().cardInspectPresentation, .zoom)
        XCTAssertTrue(feel(haptics: false).allowsCelebrationSymbolBounce,
                      "Haptics off silences taps, it does not still the Moliboo.")
        XCTAssertEqual(feel(haptics: false).cardInspectPresentation, .zoom)
    }

    func testCalmFooterNamesTheSettingThatActuallyWon() {
        XCTAssertNil(feel().calmFooter)
        XCTAssertEqual(feel(system: true).calmFooter,
                       "Reduce Motion is on, so Moliboos stay calm.")
        XCTAssertEqual(feel(extra: true).calmFooter,
                       "Extra motion reduction is on, so Moliboos stay calm.",
                       "Extra alone is never reported as iOS Reduce Motion.")
        XCTAssertEqual(feel(system: true, extra: true).calmFooter,
                       "Reduce Motion and Extra motion reduction are on, so Moliboos stay calm.")
        XCTAssertEqual(feel(playful: false).calmFooter,
                       "Playful animations are off, so Moliboos stay calm.")
        // Precedence in the copy too: reduced motion is the reason
        // even when Playful animations are also off.
        XCTAssertEqual(feel(extra: true, playful: false).calmFooter,
                       "Extra motion reduction is on, so Moliboos stay calm.")
        XCTAssertEqual(feel(system: true, playful: false).calmFooter,
                       "Reduce Motion is on, so Moliboos stay calm.")
    }

    // MARK: - Premium door honesty

    func testPremiumDoorWithoutEntitlementOffersNothingToBuy() {
        let copy = MolibooPremiumDoor.copy(name: "Test Character", hasEntitlement: false)
        XCTAssertEqual(copy.status, "Not available yet")
        XCTAssertEqual(copy.title, "Test Character is not available yet")
        XCTAssertEqual(copy.closeLabel, "Close")
        XCTAssertFalse(copy.showsUpgradeAction,
                       "No entitlement exists, so the sheet must not show an upgrade action.")
        XCTAssertTrue(copy.explanation.contains("Premium is not available yet"))
        XCTAssertTrue(copy.explanation.contains("nothing to buy or upgrade"))
        XCTAssertTrue(copy.bondedNote.contains("bonded Moliboo is never sold"))
        // None of the stale placeholder claims may come back: no hard-coded
        // count, no invented benefits, no character-class claim, no price.
        let all = [copy.status, copy.title, copy.explanation, copy.bondedNote, copy.closeLabel]
            .joined(separator: " ")
        for banned in ["Upgrade to Premium", "Premium Moliboo", "All 15", "Exclusive",
                       "seasonal", "coming soon", "Not now", "£", "$", "€"] {
            XCTAssertFalse(all.contains(banned), "Premium copy must not claim: \(banned)")
        }
    }

    func testPremiumDoorWithEntitlementStillShowsNoUpgrade() {
        let copy = MolibooPremiumDoor.copy(name: "Test Character", hasEntitlement: true)
        XCTAssertEqual(copy.status, "Available")
        XCTAssertFalse(copy.showsUpgradeAction)
        XCTAssertTrue(copy.bondedNote.contains("never sold"))
    }

    func testPremiumAccessibilitySuffixNamesTheLock() {
        XCTAssertEqual(MolibooPremiumDoor.accessibilitySuffix(isPremium: false, hasEntitlement: false), "")
        XCTAssertEqual(MolibooPremiumDoor.accessibilitySuffix(isPremium: false, hasEntitlement: true), "")
        XCTAssertEqual(MolibooPremiumDoor.accessibilitySuffix(isPremium: true, hasEntitlement: false),
                       ", locked, Premium not available yet")
        XCTAssertEqual(MolibooPremiumDoor.accessibilitySuffix(isPremium: true, hasEntitlement: true),
                       ", Premium")
    }

    func testBoardWidgetCeilingIsStatic() {
        XCTAssertEqual(MolibooPresenceMotionPolicy.boardMode(sceneActive: true), .still,
                       "The Board shows a static/near-static render — at most the blink, never stage animation.")
        XCTAssertEqual(MolibooPresenceMotionPolicy.boardMode(sceneActive: false), .paused)
        XCTAssertFalse(MolibooPresenceMotionPolicy.allowsDriftOrMorph(MolibooPresenceMotionPolicy.boardMode(sceneActive: true)))
    }
}
