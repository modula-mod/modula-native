import SwiftUI
import UIKit
import XCTest
@testable import Modula

/// Together (2026-12-13): real facts only, rituals fenced by rest, a
/// keepsake shelf that invents no date, and a game with no RNG and no
/// fail state.
final class MolibooTogetherTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testCareTodayIsOnlyTodaysRealRecords() {
        var life = MolibooLifeState()
        life.lastUsed = ["bath": date(2026, 12, 13, 9),
                         "feed": date(2026, 12, 12, 9),
                         // A photo record cannot tell a picture made
                         // from a camera an older build merely opened,
                         // so it is never claimed as really done.
                         "photo": date(2026, 12, 13, 10),
                         "dance": date(2026, 12, 13, 18)]
        XCTAssertEqual(MolibooTogetherFacts.careToday(life: life, now: date(2026, 12, 13), calendar: calendar),
                       [.bath, .dance])
        XCTAssertTrue(MolibooTogetherFacts.careToday(life: MolibooLifeState(), now: date(2026, 12, 13),
                                                     calendar: calendar).isEmpty)
    }

    func testTeaseIsSilenceWithoutCareAndNeverGuilt() {
        XCTAssertNil(MolibooTogetherFacts.tease(careToday: []))
        XCTAssertNil(MolibooTogetherFacts.tease(careToday: [.photo]),
                     "no photo-face tease from an ambiguous record")
        for action in MolibooCareAction.allCases where action != .photo {
            let line = MolibooTogetherFacts.tease(careToday: [action]) ?? ""
            XCTAssertFalse(line.isEmpty, action.rawValue)
            for banned in ["miss", "forgot", "sad", "jealous", "streak", "decay", "buy"] {
                XCTAssertFalse(line.lowercased().contains(banned), line)
            }
        }
    }

    func testRitualsYieldToRest() {
        XCTAssertEqual(MolibooTinyRitual.offered(period: .morning, quiet: false, focusPosture: false, resting: false),
                       .morningStretch)
        XCTAssertEqual(MolibooTinyRitual.offered(period: .night, quiet: false, focusPosture: false, resting: false),
                       .nightBreathing)
        for period in MolibooTimeOfDay.allCases {
            XCTAssertNil(MolibooTinyRitual.offered(period: period, quiet: true, focusPosture: false, resting: false))
            XCTAssertNil(MolibooTinyRitual.offered(period: period, quiet: false, focusPosture: true, resting: false))
            XCTAssertNil(MolibooTinyRitual.offered(period: period, quiet: false, focusPosture: false, resting: true))
        }
    }

    func testDaysAndAnniversariesFromRealGenesisOnly() {
        XCTAssertNil(MolibooTogetherFacts.daysTogether(bornAt: nil, now: date(2026, 12, 13), calendar: calendar))
        XCTAssertNil(MolibooTogetherFacts.daysTogether(bornAt: date(2027, 1, 1), now: date(2026, 12, 13), calendar: calendar))
        XCTAssertEqual(MolibooTogetherFacts.daysTogether(bornAt: date(2026, 12, 3), now: date(2026, 12, 13), calendar: calendar), 10)
        // 29 February keeps 28 February in a non-leap year, as celebrations state.
        let leap = MolibooTogetherFacts.anniversary(bornAt: date(2024, 2, 29), years: 1, calendar: calendar)
        XCTAssertEqual(leap.map { calendar.dateComponents([.year, .month, .day], from: $0) },
                       DateComponents(year: 2025, month: 2, day: 28))
        let next = MolibooTogetherFacts.nextAnniversary(bornAt: date(2025, 12, 13), now: date(2026, 12, 13), calendar: calendar)
        XCTAssertEqual(next?.years, 2, "today is here, not next")
    }

    func testKeepsakesInventNothing() {
        XCTAssertTrue(MolibooKeepsakeShelf.build(
            personalName: nil, bornAt: nil, certificateID: nil, certificateIssuedAt: nil,
            totalCareDays: nil, wornNames: [], now: date(2026, 12, 13)).isEmpty)

        let shelf = MolibooKeepsakeShelf.build(
            personalName: "Luna", bornAt: date(2024, 12, 1), certificateID: "MLB-CERT-1",
            certificateIssuedAt: nil, totalCareDays: 30, wornNames: ["Scarf"],
            now: date(2026, 12, 13))
        XCTAssertEqual(shelf.map(\.id),
                       ["genesis", "anniversary-1", "anniversary-2", "certificate", "named",
                        "care-1", "care-7", "care-30", "look-now"])
        // No known date, no shown date.
        XCTAssertNil(shelf.first { $0.id == "named" }?.date)
        XCTAssertNil(shelf.first { $0.id == "certificate" }?.date)
        XCTAssertNil(shelf.first { $0.id == "care-30" }?.date)
        XCTAssertNotNil(shelf.first { $0.id == "genesis" }?.date)
        // A threshold not reached is not a keepsake; an unknown total claims none.
        XCTAssertFalse(shelf.contains { $0.id == "care-90" })
        XCTAssertTrue(MolibooKeepsakeShelf.build(
            personalName: nil, bornAt: nil, certificateID: nil, certificateIssuedAt: nil,
            totalCareDays: nil, wornNames: [], now: date(2026, 12, 13)).isEmpty)
    }

    func testSparkleGameIsDeterministicAndCannotBeLost() {
        XCTAssertEqual((0..<9).map(MolibooSparkleGame.target), MolibooSparkleGame.positions)
        XCTAssertEqual(Set(MolibooSparkleGame.positions), Set(0..<9))
        XCTAssertEqual(MolibooSparkleGame.target(round: 9), MolibooSparkleGame.target(round: 0))
        XCTAssertEqual(MolibooSparkleGame.distance(0, 8), 4)
        for guess in 0..<9 {
            let hint = MolibooSparkleGame.hint(guess: guess, target: 4).lowercased()
            for banned in ["lost", "fail", "wrong", "game over", "prize"] {
                XCTAssertFalse(hint.contains(banned), hint)
            }
        }
    }

    func testFencesAskForNothing() {
        let open = MolibooTogetherFences(quiet: false, focusPosture: false,
                                         resting: false, reduceMotion: false)
        XCTAssertFalse(open.asksForNothing)
        XCTAssertTrue(open.motionAllowed)
        // Quiet (Do Not Disturb, Invisible or quiet hours, resolved by
        // World), Focus posture and rest each stop rituals, teasing,
        // ambient life and the jump button; motion off — system or
        // in-app — stops the motion without hiding the words.
        for fences in [MolibooTogetherFences(quiet: true, focusPosture: false, resting: false, reduceMotion: false),
                       MolibooTogetherFences(quiet: false, focusPosture: true, resting: false, reduceMotion: false),
                       MolibooTogetherFences(quiet: false, focusPosture: false, resting: true, reduceMotion: false)] {
            XCTAssertTrue(fences.asksForNothing)
            XCTAssertFalse(fences.motionAllowed)
        }
        let still = MolibooTogetherFences(quiet: false, focusPosture: false,
                                          resting: false, reduceMotion: true)
        XCTAssertFalse(still.asksForNothing)
        XCTAssertFalse(still.motionAllowed)
    }

    private func rgb(_ color: Color) -> MolibooTogetherRGB {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return MolibooTogetherRGB(red: Double(r), green: Double(g), blue: Double(b))
    }

    @MainActor func testLightTodayIsReadableOnEverySkyAndPaletteInAllEightThemes() {
        // Text chosen for the sky, sampled across the whole real
        // gradient under its scrim — never for the app scheme.
        for period in MolibooTimeOfDay.allCases {
            let style = MolibooTogetherLight.style(period: period)
            let ends = period.sky.map(rgb)
            XCTAssertEqual(ends.count, 2)
            for step in 0...20 {
                let t = Double(step) / 20
                let sky = MolibooTogetherRGB(
                    red: ends[0].red + (ends[1].red - ends[0].red) * t,
                    green: ends[0].green + (ends[1].green - ends[0].green) * t,
                    blue: ends[0].blue + (ends[1].blue - ends[0].blue) * t)
                    .underBlackScrim(style.scrimOpacity)
                XCTAssertGreaterThanOrEqual(style.text.contrast(against: sky), 4.5,
                                            "\(period) text at \(t)")
                XCTAssertGreaterThanOrEqual(style.detail.contrast(against: sky), 4.5,
                                            "\(period) detail at \(t)")
            }
        }
        // The screen itself draws ModulaPalette, so pin the roles it
        // uses in every canvas: two light, six dark, all distinct.
        var palettes = AppearanceStore.LightStyle.allCases.map {
            ModulaPalette.resolve(scheme: .light, light: $0, dark: .standard, accent: .teal)
        }
        palettes += AppearanceStore.DarkStyle.allCases.map {
            ModulaPalette.resolve(scheme: .dark, light: .standard, dark: $0, accent: .teal)
        }
        XCTAssertEqual(palettes.count, 8)
        XCTAssertEqual(Set(palettes.map { "\(rgb($0.canvas))" }).count, 8)
        for palette in palettes {
            for text in [palette.primary, palette.secondary] {
                for background in [palette.canvas, palette.surface] {
                    XCTAssertGreaterThanOrEqual(rgb(text).contrast(against: rgb(background)), 4.5)
                }
            }
        }
    }

    func testRefreshLandsOnTheNextLightBoundaryOrMidnight() {
        XCTAssertEqual(MolibooTogetherFacts.nextRefresh(after: date(2026, 12, 13, 4), calendar: calendar),
                       date(2026, 12, 13, 5))
        XCTAssertEqual(MolibooTogetherFacts.nextRefresh(after: date(2026, 12, 13, 12), calendar: calendar),
                       date(2026, 12, 13, 17), "on a boundary, the next one")
        XCTAssertEqual(MolibooTogetherFacts.nextRefresh(after: date(2026, 12, 13, 20), calendar: calendar),
                       date(2026, 12, 13, 21))
        XCTAssertEqual(MolibooTogetherFacts.nextRefresh(after: date(2026, 12, 13, 23), calendar: calendar),
                       date(2026, 12, 14, 0), "midnight, so today never goes stale")
    }

    func testSpritePosesAreRealDistinctDrawingsOnEveryFamily() {
        XCTAssertEqual(MolibooPhotoPose.allCases.map(\.rawValue), ["smile", "laugh", "shy", "sleepy"])
        for family in ["cub", "puff", "orb", "wisp", "sprite"] {
            XCTAssertEqual(MolibooPhotoPose.spriteAvailable(family: family),
                           MolibooPhotoPose.allCases, family)
            let drawings = MolibooPhotoPose.allCases.map { $0.spritePose(family: family) }
            for i in drawings.indices {
                for j in drawings.indices where j > i {
                    XCTAssertNotEqual(drawings[i], drawings[j], "\(family) \(i) vs \(j)")
                }
            }
            // The face itself says the pose, in every family dialect.
            XCTAssertEqual(MolibooPhotoPose.smile.spritePose(family: family).mouth, "smile", family)
            XCTAssertEqual(MolibooPhotoPose.laugh.spritePose(family: family).eyes, "happy", family)
            XCTAssertEqual(MolibooPhotoPose.laugh.spritePose(family: family).mouth, "open", family)
            XCTAssertEqual(MolibooPhotoPose.shy.spritePose(family: family).mouth, "small", family)
            XCTAssertGreaterThan(MolibooPhotoPose.shy.spritePose(family: family).gazeY, 0, family)
            XCTAssertEqual(MolibooPhotoPose.sleepy.spritePose(family: family).eyes, "sleepy", family)
        }
    }

    /// A clip name in the JSON is not proof: evaluate every pose on
    /// every real rig and require the frame itself to change.
    func testRigPosesReallyChangeTheEvaluatedFrame() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["cub", "floating-blob", "sprite-winged", "wisp-drop", "grounded-blob"] {
            let rig = try MolibooRig.decode(Data(contentsOf: repo.appending(
                path: "Tools/moliboo/rig/examples/\(name).rig.json")))
            let personality = MolibooRigPersonality.neutral.patch
            XCTAssertEqual(MolibooPhotoPose.rigAvailable(rig: rig, personality: personality),
                           MolibooPhotoPose.allCases, name)
            let idle = MolibooRigEvaluator.evaluate(rig, input: MolibooRigInput(
                playing: [MolibooRigPlaying(clip: "idle", time: 0)], personality: personality))
            let frames = MolibooPhotoPose.allCases.map {
                $0.rigFrame(rig: rig, personality: personality)
            }
            for (pose, frame) in zip(MolibooPhotoPose.allCases, frames) {
                XCTAssertNotEqual(frame, idle, "\(name) \(pose.rawValue) vs idle")
            }
            for i in frames.indices {
                for j in frames.indices where j > i {
                    XCTAssertNotEqual(frames[i], frames[j], "\(name) \(i) vs \(j)")
                }
            }
            // The expression slots carry it too, not only a transform.
            XCTAssertEqual(frames[1].slots["eyeL"] ?? nil, "eyeHappy", name)
            XCTAssertEqual(frames[3].slots["eyeL"] ?? nil, "eyeNarrow", name)
        }
    }

    /// The call site passes reachabilityKind(for:) directly and the
    /// view shows a Focus row only for a non-nil kind, so a confirmed
    /// offline read-back can never be dressed as Online Focus by the
    /// session's .online fallback, and no read-back shows no row.
    func testConfirmedOfflineShowsNoFocusRow() {
        XCTAssertNil(ModulaFocus.reachabilityKind(for: .offline),
                     "offline is no row, never Online Focus")
        XCTAssertNil(ModulaFocus.reachabilityKind(for: nil),
                     "no read-back is no row")
        XCTAssertEqual(ModulaFocus.reachabilityKind(for: .online), .online)
        XCTAssertEqual(ModulaFocus.reachabilityKind(for: .idle), .idle)
        XCTAssertEqual(ModulaFocus.reachabilityKind(for: .invisible), .invisible)
        // Every server status, pinned: only online may say so.
        for status in [PresenceEffectiveStatus.idle, .offline, .invisible] {
            XCTAssertNotEqual(ModulaFocus.reachabilityKind(for: status), .online, status.rawValue)
        }
    }

    /// Play reuses Photo's body knowledge: only a resolved figure is
    /// offered a turn, and an absent or still body is said plainly,
    /// on screen and to VoiceOver, with no look claimed for it.
    func testStageOffersATurnOnlyToABodyThatCanTakeOne() {
        XCTAssertTrue(MolibooTogetherStageBody.alive.offersTurn(motionAllowed: true))
        XCTAssertFalse(MolibooTogetherStageBody.alive.offersTurn(motionAllowed: false),
                       "the fences still win")
        for body in [MolibooTogetherStageBody.stillFigure, .none] {
            XCTAssertFalse(body.offersTurn(motionAllowed: true))
            XCTAssertFalse(body.offersTurn(motionAllowed: false))
            XCTAssertNotNil(body.note, "said plainly, not an inert button")
        }
        XCTAssertNil(MolibooTogetherStageBody.alive.note)

        XCTAssertEqual(
            MolibooTogetherStageBody.alive.accessibilityLabel(
                name: "Luna", sceneTitle: "Meadow", look: "in the look worn now"),
            "Luna on the Meadow stage, in the look worn now")
        let still = MolibooTogetherStageBody.stillFigure.accessibilityLabel(
            name: "Luna", sceneTitle: "Meadow", look: "in the look worn now")
        XCTAssertTrue(still.contains("still figure"), still)
        XCTAssertTrue(still.contains("no alive rig"), still)
        XCTAssertFalse(still.contains("look worn"), "the still figure is not dressed by the stage")
        let empty = MolibooTogetherStageBody.none.accessibilityLabel(
            name: "Luna", sceneTitle: "Meadow", look: "natural")
        XCTAssertTrue(empty.contains("empty"), empty)
        XCTAssertFalse(empty.contains("Luna"), "nobody is labelled on an empty stage")
    }

    /// Photo draws the figure only where DNA exists, so its label
    /// branches on the same body: no DNA is the empty scene naming
    /// nobody, while a drawn figure keeps its label.
    func testPhotoLabelsNobodyInAnEmptyScene() {
        let empty = MolibooTogetherStageBody.none.photoAccessibilityLabel(
            name: "Luna", sceneTitle: "Meadow", poseSpoken: "smiling")
        XCTAssertEqual(empty,
                       "The Meadow, empty — no figure has arrived from the server yet")
        XCTAssertFalse(empty.contains("Luna"), "nobody is labelled in an empty scene")
        XCTAssertEqual(
            MolibooTogetherStageBody.alive.photoAccessibilityLabel(
                name: "Luna", sceneTitle: "Meadow", poseSpoken: "smiling"),
            "Luna, smiling, in the Meadow")
        XCTAssertEqual(
            MolibooTogetherStageBody.alive.photoAccessibilityLabel(
                name: "Luna", sceneTitle: "Meadow", poseSpoken: nil),
            "Luna in the Meadow")
        XCTAssertEqual(
            MolibooTogetherStageBody.stillFigure.photoAccessibilityLabel(
                name: "Luna", sceneTitle: "Meadow", poseSpoken: "smiling"),
            "Luna in the Meadow", "the still figure takes no pose")
    }
}
