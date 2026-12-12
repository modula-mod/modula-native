import XCTest
@testable import Modula

/// Moliboo Presence S2 (DESIGN §1.3, §7 row S2): care reflection — the idle
/// life wired to the SERVER bonding state (care actions, bond levels from
/// care-day thresholds 7/30/90) — Focus-state reflection beyond S1's
/// Do Not Disturb path, and day-mood wearing.
///
/// UNEXECUTED: written on the VPS, which has no Xcode. They are owed a run
/// in the Thu/Fri Mac session together with the compile-check.
final class MolibooPresenceS2Tests: XCTestCase {

    // MARK: - Fixtures

    /// A fixed "today": 2026-12-09 12:00 UTC.
    private var today: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
    }

    private func bonding(lastCareDate: String?, totalCareDays: Int, bondLevel: Int) -> MolibooBondingState {
        MolibooBondingState(instanceId: "3f8a2c1e-0000-4000-8000-000000000001",
                            currentStreak: 0, longestStreak: totalCareDays,
                            totalCareDays: totalCareDays, totalCareActions: totalCareDays,
                            lastCareDate: lastCareDate, bondLevel: bondLevel)
    }

    private var t0: Date { Date(timeIntervalSinceReferenceDate: 1_000_000) }

    // MARK: - Server contract: bonding decode + thresholds

    func testBondingStateDecodesTheServerShape() {
        // The exact field set of GET /v1/me/moliboos/:instanceId/bonding.
        let json: JSONValue = .object([
            "instanceId": .string("3f8a2c1e-0000-4000-8000-000000000001"),
            "currentStreak": .number(4),
            "longestStreak": .number(12),
            "totalCareDays": .number(31),
            "totalCareActions": .number(57),
            "lastCareDate": .string("2026-12-08"),
            "bondLevel": .number(3),
        ])
        let state = MolibooBondingState(json: json)
        XCTAssertEqual(state?.totalCareDays, 31)
        XCTAssertEqual(state?.bondLevel, 3)
        XCTAssertEqual(state?.lastCareDate, "2026-12-08")
        XCTAssertEqual(state?.currentStreak, 4)
    }

    func testBondingStateRejectsAPayloadWithoutTheServerFields() {
        XCTAssertNil(MolibooBondingState(json: .object(["instanceId": .string("x")])),
                     "A payload without totalCareDays/bondLevel is not a bonding state — never decoded into a guess.")
        XCTAssertNil(MolibooBondingState(json: .object([:])))
    }

    func testBondLevelThresholdsMatchTheServer() {
        // Server: 1 = 0–6 days, 2 = 7–29, 3 = 30–89, 4 = 90+.
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 0), 1)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 6), 1)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 7), 2)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 29), 2)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 30), 3)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 89), 3)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 90), 4)
        XCTAssertEqual(MolibooBondingMath.bondLevel(totalCareDays: 400), 4)
    }

    func testDaysSinceLastCareCountsUTCDays() {
        XCTAssertEqual(MolibooBondingMath.daysSinceLastCare(lastCareDate: "2026-12-09", today: today), 0)
        XCTAssertEqual(MolibooBondingMath.daysSinceLastCare(lastCareDate: "2026-12-08", today: today), 1)
        XCTAssertEqual(MolibooBondingMath.daysSinceLastCare(lastCareDate: "2026-12-02", today: today), 7)
        XCTAssertNil(MolibooBondingMath.daysSinceLastCare(lastCareDate: nil, today: today))
        XCTAssertNil(MolibooBondingMath.daysSinceLastCare(lastCareDate: "not-a-date", today: today))
    }

    func testGenesisCompanionParsesTheServerInstanceId() {
        let json: JSONValue = .object([
            "registryId": .string("MLB-GEN-000001"),
            "instanceId": .string("3f8a2c1e-0000-4000-8000-000000000001"),
        ])
        let companion = MolibooGenesisCompanion(json: json)
        XCTAssertEqual(companion?.instanceId, "3f8a2c1e-0000-4000-8000-000000000001",
                       "The bonding routes are keyed by the Genesis instance UUID the server already sends.")
    }

    // MARK: - Care reflection: energy mapping

    func testCaredForTodayIsFullEnergy() {
        let profile = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-12-09", totalCareDays: 3, bondLevel: 1), today: today)
        XCTAssertEqual(profile.bounceScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(profile.blinkIntervalScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(profile.breathPeriodScale, 1.0, accuracy: 0.001)
        XCTAssertTrue(profile.mayInitiatePlay)
        XCTAssertEqual(profile.stageDimAmount, 0, accuracy: 0.001)
    }

    func testEnergyStepsDownAsCareRecedes() {
        let yesterday = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-12-08", totalCareDays: 3, bondLevel: 1), today: today)
        let twoDays = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-12-07", totalCareDays: 3, bondLevel: 1), today: today)
        let weekAgo = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-12-02", totalCareDays: 3, bondLevel: 1), today: today)
        XCTAssertGreaterThan(yesterday.bounceScale, twoDays.bounceScale)
        XCTAssertGreaterThan(twoDays.bounceScale, weekAgo.bounceScale)
        XCTAssertLessThan(yesterday.blinkIntervalScale, twoDays.blinkIntervalScale,
                          "Quieter also means blinking more slowly.")
        XCTAssertLessThan(yesterday.breathPeriodScale, weekAgo.breathPeriodScale)
    }

    func testBondLevelLiftsEnergyThroughAQuietStretch() {
        let newBond = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-12-07", totalCareDays: 2, bondLevel: 1), today: today)
        let deepBond = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-12-07", totalCareDays: 95, bondLevel: 4), today: today)
        XCTAssertGreaterThan(deepBond.bounceScale, newBond.bounceScale,
                             "A bond built over 90+ care days carries the companion further.")
        XCTAssertLessThanOrEqual(deepBond.bounceScale, 1.0, "The lift never exceeds full energy.")
    }

    func testNeglectIsQuieterNeverSadAndNeverZero() {
        let neglected = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: "2026-11-01", totalCareDays: 2, bondLevel: 1), today: today)
        let neverCared = MolibooCareEnergyProfile(
            bonding: bonding(lastCareDate: nil, totalCareDays: 0, bondLevel: 1), today: today)
        for profile in [neglected, neverCared] {
            XCTAssertGreaterThan(profile.bounceScale, 0, "Neglect never freezes the companion solid.")
            XCTAssertEqual(profile.bounceScale, 0.45, accuracy: 0.001, "Neglect bottoms out at the quiet floor.")
            XCTAssertFalse(profile.mayInitiatePlay, "A neglected companion does not initiate Play beats.")
            XCTAssertLessThanOrEqual(profile.stageDimAmount, 0.09,
                                     "The stage dims a little (max ~8 points) — never a grey punishment world.")
        }
        // Quieter-not-sad is structural: the profile carries no expression
        // at all, so there is no sad state for neglect to map to. The
        // World's emotion continues to come from its existing sources.
    }

    func testUnavailableBondingBehavesNeutrally() {
        let profile = MolibooCareEnergyProfile(bonding: nil, today: today)
        XCTAssertEqual(profile, .neutral, "No server answer → S1 behaviour, never a fabricated care state.")
        XCTAssertEqual(profile.bounceScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(profile.blinkIntervalScale, 1.0, accuracy: 0.001)
        XCTAssertTrue(profile.mayInitiatePlay)
        XCTAssertEqual(profile.stageDimAmount, 0, accuracy: 0.001)
    }

    // MARK: - Care action mapping (local → server)

    func testLocalCareActionsMapOnlyWhereAnHonestCounterpartExists() {
        XCTAssertEqual(MolibooServerCareAction.forLocalCareAction(.feed), .feed)
        XCTAssertEqual(MolibooServerCareAction.forLocalCareAction(.play), .play)
        XCTAssertEqual(MolibooServerCareAction.forLocalCareAction(.bath), .groom, "A bath is grooming.")
        XCTAssertNil(MolibooServerCareAction.forLocalCareAction(.cuddle))
        XCTAssertNil(MolibooServerCareAction.forLocalCareAction(.nap))
        XCTAssertNil(MolibooServerCareAction.forLocalCareAction(.dance))
        XCTAssertNil(MolibooServerCareAction.forLocalCareAction(.photo))
    }

    func testBondingPathsMatchTheServerRoutes() {
        XCTAssertEqual(MolibooBondingAPI.Path.bonding("abc"), "/v1/me/moliboos/abc/bonding")
        XCTAssertEqual(MolibooBondingAPI.Path.care("abc"), "/v1/me/moliboos/abc/care")
    }

    // MARK: - Focus reflection (S2 extension of S1's calmQuiet path)

    func testIdleFocusMeansCalmQuietPresence() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(10), period: .afternoon, focus: .idle, quietActive: false)
        XCTAssertEqual(machine.phase, .calmQuiet, "The user's attention is idle — the companion settles with them.")
        XCTAssertFalse(machine.mayInitiateAmbient)
    }

    func testInvisibleFocusMeansQuietPresence() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(10), period: .afternoon, focus: .invisible, quietActive: false)
        XCTAssertEqual(machine.phase, .calmQuiet, "Invisible ⇒ the companion does not perform or initiate.")
        XCTAssertFalse(machine.mayInitiateAmbient)
    }

    func testDoNotDisturbKindAlsoMeansCalmQuiet() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(10), period: .afternoon, focus: .doNotDisturb, quietActive: false)
        XCTAssertEqual(machine.phase, .calmQuiet)
    }

    func testIdleFocusLetsTheCompanionDozeAtTheSingleThreshold() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(179), period: .afternoon, focus: .idle, quietActive: false)
        XCTAssertEqual(machine.phase, .calmQuiet)
        machine.tick(now: t0.addingTimeInterval(180), period: .afternoon, focus: .idle, quietActive: false)
        XCTAssertEqual(machine.phase, .dozing,
                       "Under Idle Focus the companion mirrors the user and dozes without the daytime doubling.")
    }

    func testOnlineFocusKeepsS1Behaviour() {
        var machine = MolibooIdleStateMachine(sleepAfterSeconds: 180, start: t0)
        machine.tick(now: t0.addingTimeInterval(10), period: .afternoon, focus: .online, quietActive: false)
        XCTAssertEqual(machine.phase, .awake)
        machine.tick(now: t0.addingTimeInterval(240), period: .afternoon, focus: .online, quietActive: false)
        XCTAssertEqual(machine.phase, .awake, "Daytime doze still needs twice the inactivity under Online Focus.")
        // And the S1 signature keeps its meaning: quiet (DND) ⇒ calmQuiet.
        machine.tick(now: t0.addingTimeInterval(20), period: .afternoon, quietActive: true)
        XCTAssertEqual(machine.phase, .calmQuiet)
    }

    // MARK: - Day-mood wearing (§1.3: worn lightly — expression + posture)

    @MainActor
    func testDayMoodWearingFollowsTheRealDerivation() {
        // Midday, a week-long streak: the day mood celebrates, and the
        // figure wears it as a happy expression + celebrate posture.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 14))!
        let resident = MolibooGenesisCompanion(registryID: "MLB-GEN-S2", instanceId: nil, characterID: nil, characterNumber: nil, characterKey: nil, characterName: nil, familyID: nil, familyLabel: nil, name: "Luna", bornAt: nil, origin: nil, bond: nil, transferable: false, status: nil, dna: nil, embeddedCertificate: nil, revealIsNew: nil)
        let mood = MolibooDayMood.resolve(now: midday, resident: resident, streak: 7, calendar: calendar)
        XCTAssertEqual(mood.tone, .celebrate)
        XCTAssertEqual(mood.emotion, .happy)
        XCTAssertEqual(mood.mascotMood, .celebrate, "The Board figure wears the same mood as a still pose — within its S1 motion ceiling.")
    }

    @MainActor
    func testDayMoodWithoutACompanionIsCalm() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 14))!
        let mood = MolibooDayMood.resolve(now: midday, resident: nil, streak: 0, calendar: calendar)
        XCTAssertEqual(mood.tone, .calm)
        XCTAssertEqual(mood.mascotMood, .idle)
    }
}
