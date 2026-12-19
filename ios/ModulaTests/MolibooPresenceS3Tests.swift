import XCTest
@testable import Modula

/// Moliboo Presence S3 (DESIGN §2, §7 row S3): modes, not personas —
/// the mode state model (per-conversation + home default), palette-
/// bounded accent derivation, wardrobe accessory gating on ownership,
/// the suggestion rules (once per conversation, never self-switch),
/// stage pre-selection (visible, reversible, visit-only), and the
/// Focus suppression flags S4/S6 will consume.
///
/// UNEXECUTED: written on the VPS, which has no Xcode. They are owed a
/// run in the Thu/Fri Mac session together with the compile-check.
final class MolibooPresenceS3Tests: XCTestCase {

    // MARK: - Fixtures

    private func dna(primary: String? = "#FFD45C",
                     secondary: String? = "#FF9E7A",
                     accent: String? = "#7A5CFF",
                     energy: Int? = 41,
                     sociability: Int? = 58,
                     patience: String? = "high",
                     communication: String? = "warm") -> MolibooGenesisDNA {
        MolibooGenesisDNA(body: "puff", silhouette: "round", eyes: "sparkle",
                          paletteName: "dawn", palettePrimary: primary,
                          paletteSecondary: secondary, paletteAccent: accent,
                          curiosity: 72, energy: energy, sociability: sociability,
                          humour: "playful", patience: patience, communication: communication,
                          aptitudes: ["research"], lineageFamily: "Dreamers",
                          lineageOrigin: "Modula Genesis", generation: 1)
    }

    private func store() throws -> MolibooModeStore {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "MolibooPresenceS3Tests.\(UUID().uuidString)"))
        return MolibooModeStore(defaults: suite)
    }

    private func glasses() -> MascotWardrobeItem {
        // The catalogue's round glasses: face slot, common (free) unlock.
        try! XCTUnwrap(MascotWardrobeCatalog.item(id: "face.roundglasses"))
    }

    // MARK: - The mode set (§2.1, DECIDED §8.1)

    func testTheStarterSetIsExactlyCompanionPlannerCoachFocus() {
        XCTAssertEqual(MolibooMode.allCases, [.companion, .planner, .coach, .focus],
                       "No Saver: there is no finance module to stand behind it.")
    }

    func testEveryModeAnnouncesTheSameMolibooShiftingPosture() {
        for mode in MolibooMode.allCases {
            XCTAssertTrue(mode.postureLine.hasPrefix("Same me"),
                          "\(mode.title) must be announced as the same Moliboo shifting posture, never a replacement arriving.")
        }
    }

    // MARK: - Home default + per-conversation model (§2.4.4)

    func testHomeDefaultIsCompanionUntilAModeIsUsed() throws {
        let store = try store()
        XCTAssertEqual(store.homeDefault, .companion)
    }

    func testAUserChoiceSticksPerConversationAndBecomesTheHomeDefault() throws {
        let store = try store()
        store.userChose(.planner, forConversation: "thread-a")
        XCTAssertEqual(store.mode(forConversation: "thread-a"), .planner)
        XCTAssertNil(store.mode(forConversation: "thread-b"),
                     "A choice in one conversation never leaks into another.")
        XCTAssertEqual(store.homeDefault, .planner, "The home default is the last mode used.")
    }

    func testAUserChoiceIsNeverSilentlyOverridden() throws {
        let store = try store()
        store.userChose(.coach, forConversation: "thread-a")
        // A stage pre-selection arriving later must not rewrite it.
        store.requestStagePreSelection(MolibooStagePreSelection(mode: .planner, referringSourceDescription: "your Lisbon goal"))
        XCTAssertEqual(store.mode(forConversation: "thread-a"), .coach)
        XCTAssertEqual(MolibooModeStore.visitStartingMode(preSelection: nil,
                                                          conversationMode: store.mode(forConversation: "thread-a"),
                                                          homeDefault: store.homeDefault), .coach)
    }

    func testConversationEndClearsOnlyThatConversationsMode() throws {
        let store = try store()
        store.userChose(.focus, forConversation: "thread-a")
        store.userChose(.planner, forConversation: "thread-b")
        store.conversationEnded("thread-a")
        XCTAssertNil(store.mode(forConversation: "thread-a"))
        XCTAssertEqual(store.mode(forConversation: "thread-b"), .planner)
    }

    func testAnUnknownStoredHomeDefaultFallsBackToCompanion() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "MolibooPresenceS3Tests.\(UUID().uuidString)"))
        suite.set("saver", forKey: MolibooModeStore.homeDefaultKey)
        XCTAssertEqual(MolibooModeStore(defaults: suite).homeDefault, .companion,
                       "A mode that does not exist (e.g. written by another build) resolves to Companion, never a crash or a costume.")
    }

    // MARK: - Accent derivation — within the DNA palette only (§2.2)

    func testCompanionAccentIsTheDNAAccentItself() {
        let fx = MolibooModeEffects.resolve(mode: .companion, dna: dna(), equippedFaceItem: nil, owns: { _ in false })
        XCTAssertEqual(fx.accent, MolibooRGB(hex: "#7A5CFF"))
    }

    func testPlannerAccentDeepensTowardTheDNASecondary() {
        let fx = MolibooModeEffects.resolve(mode: .planner, dna: dna(), equippedFaceItem: nil, owns: { _ in false })
        let accent = MolibooRGB(hex: "#7A5CFF")!
        let secondary = MolibooRGB(hex: "#FF9E7A")!
        XCTAssertEqual(fx.accent, accent.blended(toward: secondary, amount: 0.55))
    }

    func testCoachAccentIsTheDNAEnergeticColour() {
        let fx = MolibooModeEffects.resolve(mode: .coach, dna: dna(), equippedFaceItem: nil, owns: { _ in false })
        XCTAssertEqual(fx.accent, MolibooRGB(hex: "#7A5CFF"), "The energetic colour is the DNA accent itself.")
    }

    func testEveryModeAccentStaysWithinThePaletteBounds() {
        // Palette-bounded: each channel of every mode accent lies within
        // the range spanned by the DNA palette's own colours — a mode
        // can blend the palette, never leave it.
        let palette = ["#FFD45C", "#FF9E7A", "#7A5CFF"].compactMap { MolibooRGB(hex: $0) }
        let lo = MolibooRGB(red: palette.map(\.red).min()!, green: palette.map(\.green).min()!, blue: palette.map(\.blue).min()!)
        let hi = MolibooRGB(red: palette.map(\.red).max()!, green: palette.map(\.green).max()!, blue: palette.map(\.blue).max()!)
        for mode in MolibooMode.allCases {
            let fx = MolibooModeEffects.resolve(mode: mode, dna: dna(), equippedFaceItem: nil, owns: { _ in false })
            let a = try! XCTUnwrap(fx.accent)
            XCTAssertTrue(a.red >= lo.red && a.red <= hi.red, "\(mode) red left the palette")
            XCTAssertTrue(a.green >= lo.green && a.green <= hi.green, "\(mode) green left the palette")
            XCTAssertTrue(a.blue >= lo.blue && a.blue <= hi.blue, "\(mode) blue left the palette")
        }
    }

    func testNoDNAPaletteMeansNoModeAccent() {
        for mode in MolibooMode.allCases {
            let fx = MolibooModeEffects.resolve(mode: mode, dna: dna(primary: nil, secondary: nil, accent: nil),
                                                equippedFaceItem: nil, owns: { _ in false })
            XCTAssertNil(fx.accent, "No DNA palette → no accent is invented for \(mode).")
        }
        let noDNA = MolibooModeEffects.resolve(mode: .planner, dna: nil, equippedFaceItem: nil, owns: { _ in false })
        XCTAssertNil(noDNA.accent)
    }

    // MARK: - Accessory gating (§2.1/§2.2 — owned AND equipped, Planner only)

    func testPlannerWearsEquippedGlassesOnlyWhenOwned() {
        let item = glasses()
        let owned = MolibooModeEffects.resolve(mode: .planner, dna: dna(), equippedFaceItem: item, owns: { _ in true })
        XCTAssertEqual(owned.accessoryItemID, "face.roundglasses")
        let unowned = MolibooModeEffects.resolve(mode: .planner, dna: dna(), equippedFaceItem: item, owns: { _ in false })
        XCTAssertNil(unowned.accessoryItemID, "An accessory the user does not own never appears — mode code grants nothing.")
    }

    func testNoAccessoryWhenNothingIsEquippedOrInOtherModes() {
        let item = glasses()
        XCTAssertNil(MolibooModeEffects.resolve(mode: .planner, dna: dna(), equippedFaceItem: nil, owns: { _ in true }).accessoryItemID,
                     "Owned but not equipped in Studio → not worn. Modes never equip.")
        for mode in [MolibooMode.companion, .coach, .focus] {
            XCTAssertNil(MolibooModeEffects.resolve(mode: mode, dna: dna(), equippedFaceItem: item, owns: { _ in true }).accessoryItemID,
                         "The accessory is Planner's posture only.")
        }
    }

    // MARK: - Focus suppression flags (§2.1 — consumed by S4/S6)

    func testFocusSuppressesGreetingsCelebrationsAndInitiationAndDimsTheStage() {
        let fx = MolibooModeEffects.resolve(mode: .focus, dna: dna(), equippedFaceItem: nil, owns: { _ in false })
        XCTAssertTrue(fx.suppressesProactiveGreeting)
        XCTAssertTrue(fx.suppressesCelebrations)
        XCTAssertFalse(fx.allowsAmbientInitiation)
        XCTAssertGreaterThan(fx.stageDimAmount, 0)
    }

    func testOtherModesSuppressNothingAndDoNotDim() {
        for mode in [MolibooMode.companion, .planner, .coach] {
            let fx = MolibooModeEffects.resolve(mode: mode, dna: dna(), equippedFaceItem: nil, owns: { _ in false })
            XCTAssertFalse(fx.suppressesProactiveGreeting, "\(mode)")
            XCTAssertFalse(fx.suppressesCelebrations, "\(mode)")
            XCTAssertTrue(fx.allowsAmbientInitiation, "\(mode)")
            XCTAssertEqual(fx.stageDimAmount, 0, "\(mode)")
        }
    }

    // MARK: - Tone bounds (§2.2 — DNA temperament bounds the posture)

    func testAGentleMoliboosCoachIsStillGentle() {
        let gentle = MolibooToneProfile.resolve(mode: .coach, dna: dna(energy: 100, patience: "high", communication: "warm"))
        XCTAssertLessThanOrEqual(gentle.directness, 0.7,
                                 "High patience + warm communication caps Coach directness — the temperament wins.")
        let bold = MolibooToneProfile.resolve(mode: .coach, dna: dna(energy: 100, patience: "low", communication: "blunt"))
        XCTAssertGreaterThan(bold.directness, gentle.directness)
    }

    func testFocusIsAlwaysTerseAndOnlyCoachMayUseImperatives() {
        for energy in [0, 50, 100] {
            let focus = MolibooToneProfile.resolve(mode: .focus, dna: dna(energy: energy))
            XCTAssertLessThanOrEqual(focus.verbosity, 0.25)
            XCTAssertFalse(focus.mayUseImperativesAboutUserCommitments)
        }
        XCTAssertTrue(MolibooToneProfile.resolve(mode: .coach, dna: dna()).mayUseImperativesAboutUserCommitments)
        for mode in [MolibooMode.companion, .planner, .focus] {
            XCTAssertFalse(MolibooToneProfile.resolve(mode: mode, dna: dna()).mayUseImperativesAboutUserCommitments, "\(mode)")
        }
    }

    func testToneProfilesStayInBoundsWithoutDNA() {
        for mode in MolibooMode.allCases {
            let p = MolibooToneProfile.resolve(mode: mode, dna: nil)
            for v in [p.directness, p.warmth, p.verbosity] {
                XCTAssertTrue((0...1).contains(v), "\(mode) profile out of bounds without DNA")
            }
        }
    }

    // MARK: - Expression weighting (§2.2)

    func testCompanionLeavesTheRestingExpressionUntouched() {
        for e in MolibooEmotion.allCases {
            XCTAssertEqual(MolibooModeEffects.weightedRestingEmotion(mode: .companion, resting: e), e,
                           "Companion is the S1/S2 behaviour exactly — non-regression.")
        }
    }

    func testPlannerLeansThoughtfulCoachLeansAlertFocusLeansCalm() {
        XCTAssertEqual(MolibooModeEffects.weightedRestingEmotion(mode: .planner, resting: .calm), .curious)
        XCTAssertEqual(MolibooModeEffects.weightedRestingEmotion(mode: .coach, resting: .calm), .happy)
        XCTAssertEqual(MolibooModeEffects.weightedRestingEmotion(mode: .focus, resting: .excited), .calm)
        XCTAssertEqual(MolibooModeEffects.weightedRestingEmotion(mode: .focus, resting: .sleepy), .sleepy,
                       "Focus never wakes a dozing companion.")
    }

    // MARK: - Suggestion mechanics (§2.4.3)

    func testASuggestionIsOfferedAtMostOncePerConversation() {
        var s = MolibooModeSuggestionState()
        XCTAssertTrue(s.offer(mode: .coach, conversationID: "thread-a"))
        s.dismiss()
        XCTAssertFalse(s.offer(mode: .planner, conversationID: "thread-a"),
                       "Dismissed or ignored, it never re-asks in the same conversation.")
        XCTAssertTrue(s.offer(mode: .planner, conversationID: "thread-b"),
                      "A different conversation has its own one offer.")
    }

    func testAnOfferNeverSwitchesTheModeItself() throws {
        let store = try store()
        store.userChose(.companion, forConversation: "thread-a")
        var s = MolibooModeSuggestionState()
        XCTAssertTrue(s.offer(mode: .coach, conversationID: "thread-a"))
        XCTAssertEqual(store.mode(forConversation: "thread-a"), .companion,
                       "The Moliboo NEVER self-switches: an offer changes nothing.")
        // Only the user's accept hands a mode back, applied as a user choice.
        let accepted = s.accept()
        XCTAssertEqual(accepted, .coach)
        if let accepted { store.userChose(accepted, forConversation: "thread-a") }
        XCTAssertEqual(store.mode(forConversation: "thread-a"), .coach)
    }

    func testASecondOfferCannotDisplaceAPendingOne() {
        var s = MolibooModeSuggestionState()
        XCTAssertTrue(s.offer(mode: .coach, conversationID: "thread-a"))
        XCTAssertFalse(s.offer(mode: .planner, conversationID: "thread-b"))
        XCTAssertEqual(s.pending?.mode, .coach)
    }

    func testConversationEndResetsItsOfferBudget() {
        var s = MolibooModeSuggestionState()
        XCTAssertTrue(s.offer(mode: .coach, conversationID: "thread-a"))
        s.conversationEnded("thread-a")
        XCTAssertNil(s.pending)
        XCTAssertTrue(s.offer(mode: .planner, conversationID: "thread-a"),
                      "A new conversation (same id reused by a fresh thread) may be offered once in its own turn.")
    }

    // MARK: - Stage pre-selection (§2.4.2)

    func testPreSelectionReasonCitesTheRealReferringSource() {
        let pre = MolibooStagePreSelection(mode: .planner, referringSourceDescription: "your Lisbon goal")
        XCTAssertEqual(pre.reasonLine, "Planner — because you opened your Lisbon goal")
    }

    func testPreSelectionStartsTheVisitButWritesNoChoice() throws {
        let store = try store()
        store.userChose(.companion, forConversation: "world")
        let pre = MolibooStagePreSelection(mode: .planner, referringSourceDescription: "your Lisbon goal")
        store.requestStagePreSelection(pre)
        XCTAssertEqual(store.pendingStagePreSelection(), pre)
        XCTAssertEqual(MolibooModeStore.visitStartingMode(preSelection: pre,
                                                          conversationMode: store.mode(forConversation: "world"),
                                                          homeDefault: store.homeDefault), .planner,
                       "The visit starts in Planner, visibly.")
        store.consumeStagePreSelection()
        XCTAssertNil(store.pendingStagePreSelection())
        XCTAssertEqual(store.mode(forConversation: "world"), .companion,
                       "Pre-selection is visit-only: the stored user choice is untouched, so reverting is one tap back to it.")
        XCTAssertEqual(store.homeDefault, .companion)
    }

    func testVisitStartingModeFallsBackConversationThenHomeDefault() {
        XCTAssertEqual(MolibooModeStore.visitStartingMode(preSelection: nil, conversationMode: .coach, homeDefault: .planner), .coach)
        XCTAssertEqual(MolibooModeStore.visitStartingMode(preSelection: nil, conversationMode: nil, homeDefault: .planner), .planner)
        XCTAssertEqual(MolibooModeStore.visitStartingMode(preSelection: nil, conversationMode: nil, homeDefault: .companion), .companion)
    }

    // MARK: - The edge notch reel (§2.3)

    /// The shared Hub notch, fed postures: one fixed order, every
    /// mode named, and a stop carries a name and a mark only -- no
    /// portrait or colour a mode could be mistaken for.
    func testEdgeReelStopsAreEveryModeInOneFixedOrder() {
        let items = MolibooMode.edgeReelItems
        XCTAssertEqual(items.map(\.id), ["companion", "planner", "coach", "focus"])
        XCTAssertEqual(items.map(\.title), MolibooMode.allCases.map(\.title))
        XCTAssertEqual(items.map(\.label), items.map(\.title),
                       "No invented count beside a posture.")
        XCTAssertEqual(items.map(\.symbol), MolibooMode.allCases.map(\.symbol))
        for mode in MolibooMode.allCases {
            XCTAssertEqual(items[mode.edgeReelIndex].id, mode.rawValue)
        }
        // The reel loops (the shared geometry), so Focus wraps to
        // Companion and no mode is ever out of reach.
        XCTAssertEqual(ProductHubDistricts.wrapped(MolibooMode.focus.edgeReelIndex + 1,
                                                   count: items.count),
                       MolibooMode.companion.edgeReelIndex)
    }

    /// A drag is a preview, never a choice: passing through Focus
    /// persists nothing, announces nothing and suppresses nothing;
    /// letting go somewhere else commits exactly that mode, and
    /// letting go back home commits nothing at all.
    func testModeReelCommitsOnlyOnRelease() {
        let timing = ModulaEdgeReelSelectionTiming.onRelease
        for target in MolibooMode.allCases.indices {
            XCTAssertNil(timing.dragSelection(target: target))
        }
        XCTAssertEqual(timing.releaseSelection(start: 0, target: 3, previewed: 3), 3)
        XCTAssertEqual(timing.releaseSelection(start: 0, target: 2, previewed: 1), 2,
                       "A flick past the last previewed detent still lands where it settles.")
        XCTAssertNil(timing.releaseSelection(start: 2, target: 2, previewed: 3),
                     "Back where you started is not a switch.")
    }

    func testModeCycleVisitsEveryModeAndReturns() {
        var mode = MolibooMode.companion
        var seen: [MolibooMode] = [mode]
        for _ in 0..<MolibooMode.allCases.count { mode = mode.next; seen.append(mode) }
        XCTAssertEqual(seen.last, .companion)
        XCTAssertEqual(Set(seen.dropLast()), Set(MolibooMode.allCases))
    }
    /// The being stands on the painted ground, at hero scale, and
    /// the stage stays painted to the sheet's resting edge (reviews
    /// 6321090676 and 6321202910; redesign proposal 2026-12-19 S3,
    /// slice R1). The first cut bared the bottom; the second bought
    /// coverage with a mirrored extension and staged the being in a
    /// fixed 408pt box that capped it at ~30% of the screen. R1
    /// deletes both: the stage is derived from the screen and the
    /// scene -- the sheet rests at the collapsed detent, the contact
    /// shadow sits on the measured standing fraction just above it,
    /// the figure's drawn bounds are 34-38% of the screen height,
    /// and the painting reaches the top, both edges and behind the
    /// resting sheet with no mirror anywhere.
    func testHomeSceneGroundAnchoredAndCoveredAtEveryPortraitHeight() {
        let containers: [(CGSize, CGFloat)] = [
            (CGSize(width: 320, height: 568), 20),
            (CGSize(width: 375, height: 667), 20),
            (CGSize(width: 393, height: 852), 59),
            (CGSize(width: 430, height: 932), 59),
            (CGSize(width: 820, height: 1180), 24),
        ]
        for (size, safeTop) in containers {
            for scene in MolibooHomeScene.allCases {
                let place = MolibooHomeStageGeometry.placement(
                    container: size, safeAreaTop: safeTop, scene: scene)
                let band = MolibooHomeStageGeometry.groundBand(scene)
                let standing = MolibooHomeStageGeometry.standingFraction(scene)
                XCTAssertTrue(band.contains(standing),
                              "\(scene) standing fraction is inside its measured ground")
                // Standing: that fraction of the painting is the
                // contact shadow, and the shadow the geometry
                // promises is the shadow the rig's landmarks give.
                XCTAssertEqual(place.art.minY + standing * place.art.height,
                               place.groundY, accuracy: 0.001,
                               "\(scene) ground on the shadow at \(size)")
                let shadowCentre = place.figureCanvas.minY
                    + place.figureCanvas.height * MolibooHomeStageGeometry.centreYFraction
                    + place.figureUnit * MolibooHomeStageGeometry.shadowCentreBelowCentre
                XCTAssertEqual(shadowCentre, place.groundY, accuracy: 0.001,
                               "\(scene) canvas shadow on the ground at \(size)")
                // The ground sits inside the stage: below the
                // chrome, clear of the resting sheet, and the
                // ground band itself starts above that sheet.
                XCTAssertGreaterThan(place.groundY, place.stageTop)
                XCTAssertLessThan(place.groundY, place.sheetRestTop - 20,
                                  "\(scene) feet clear of the sheet at \(size)")
                XCTAssertLessThan(place.art.minY + band.lowerBound * place.art.height,
                                  place.sheetRestTop,
                                  "\(scene) rug or clearing starts above the sheet at \(size)")
                // Hero scale: the drawn bounds (crest to shadow,
                // the rig's own 1.46 units) are 34-38% of the
                // screen height, and the crest clears the chrome.
                let boundsHeight = place.figureUnit * MolibooHomeStageGeometry.boundsHeightPerUnit
                XCTAssertGreaterThanOrEqual(boundsHeight, size.height * 0.34,
                                            "\(scene) figure at hero scale at \(size)")
                XCTAssertLessThanOrEqual(boundsHeight, size.height * 0.38,
                                         "\(scene) figure at hero scale at \(size)")
                let crest = shadowCentre - place.figureUnit
                    * (MolibooHomeStageGeometry.shadowCentreBelowCentre
                       + MolibooHomeStageGeometry.boundsAboveCentre)
                XCTAssertGreaterThan(crest, place.stageTop,
                                     "\(scene) crest clears the section bar at \(size)")
                // Coverage: the art at its own aspect reaches the
                // top and both edges, and its bottom reaches behind
                // the resting sheet -- the sheet's own surface
                // covers the rest, so nothing is mirrored.
                XCTAssertEqual(place.art.height / place.art.width,
                               MolibooHomeStageGeometry.artHeightOverWidth, accuracy: 0.001)
                XCTAssertLessThanOrEqual(place.art.minX, 0)
                XCTAssertGreaterThanOrEqual(place.art.maxX, size.width)
                XCTAssertLessThanOrEqual(place.art.minY, 0,
                                         "\(scene) art starts at or above the top at \(size)")
                XCTAssertGreaterThanOrEqual(place.art.maxY, place.sheetRestTop,
                                            "\(scene) painted behind the resting sheet at \(size)")
            }
        }
        // The review's own phone, in numbers: chrome ends at 173,
        // the sheet rests at 571, the contact shadow at 533, the
        // Studio rug begins at 474 -- the being stands on the rug in
        // front of the shelves, clear of the sheet.
        let studio = MolibooHomeStageGeometry.placement(
            container: CGSize(width: 393, height: 852), safeAreaTop: 59, scene: .studio)
        XCTAssertEqual(studio.stageTop, 173)
        XCTAssertEqual(studio.sheetRestTop, 570.84, accuracy: 0.01)
        XCTAssertEqual(studio.groundY, 532.50, accuracy: 0.01)
        XCTAssertEqual(studio.art.minY + 0.746 * studio.art.height, 474.34, accuracy: 0.5)
    }
}
