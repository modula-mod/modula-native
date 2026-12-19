import XCTest
@testable import Modula

/// Tempo Chat foundation (spec v1): countdown maths, the phase
/// state machine, and the DTO shape the native side builds against.
/// No live timers are faked anywhere — every value here is computed
/// from a real expires_at.
final class TempoChatTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Countdown maths

    func testFractionRemainingDrainsWithTheClock() {
        let clock = TempoClock(expiresAt: t0.addingTimeInterval(3600), lifetime: 3600)
        XCTAssertEqual(clock.fractionRemaining(at: t0) ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(clock.fractionRemaining(at: t0.addingTimeInterval(1800)) ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(clock.fractionRemaining(at: t0.addingTimeInterval(3600)) ?? -1, 0, accuracy: 0.001)
        // Past the end the fraction clamps at zero, never negative.
        XCTAssertEqual(clock.fractionRemaining(at: t0.addingTimeInterval(7200)) ?? -1, 0, accuracy: 0.001)
    }

    func testFractionIsUnknownWithoutALifetime() {
        // A tempo record whose DTO named no lifetime: the remaining
        // time is still exact, the fraction honestly unknown.
        let clock = TempoClock(expiresAt: t0.addingTimeInterval(600), lifetime: nil)
        XCTAssertNil(clock.fractionRemaining(at: t0))
        XCTAssertEqual(clock.remaining(at: t0), 600, accuracy: 0.001)
    }

    func testRemainingTextFormats() {
        XCTAssertEqual(TempoClock.format(remaining: 24 * 3600), "24h")
        XCTAssertEqual(TempoClock.format(remaining: 2 * 3600 + 14 * 60), "2h 14m")
        XCTAssertEqual(TempoClock.format(remaining: 3600), "1h")
        XCTAssertEqual(TempoClock.format(remaining: 42 * 60), "42m")
        XCTAssertEqual(TempoClock.format(remaining: 45), "45s")
        XCTAssertEqual(TempoClock.format(remaining: 0), "Ended")
        XCTAssertEqual(TempoClock.format(remaining: -30), "Ended")
    }

    func testPreciseTextShowsSecondsInsideTheWarningWindow() {
        let clock = TempoClock(expiresAt: t0.addingTimeInterval(272), lifetime: 3600)
        XCTAssertEqual(clock.preciseRemainingText(at: t0), "4m 32s")
    }

    func testWarningWindowIsTheLastFiveMinutes() {
        let clock = TempoClock(expiresAt: t0.addingTimeInterval(3600), lifetime: 3600)
        XCTAssertFalse(clock.isWarning(at: t0))
        XCTAssertFalse(clock.isWarning(at: t0.addingTimeInterval(3600 - 301)))
        XCTAssertTrue(clock.isWarning(at: t0.addingTimeInterval(3600 - 300)))
        XCTAssertTrue(clock.isWarning(at: t0.addingTimeInterval(3600 - 1)))
        // Ended is not "warning": at zero the chat is over.
        XCTAssertFalse(clock.isWarning(at: t0.addingTimeInterval(3600)))
        XCTAssertTrue(clock.isEnded(at: t0.addingTimeInterval(3600)))
    }

    func testDurationsAreTheSpecLifetimes() {
        XCTAssertEqual(TempoDuration.allCases.map(\.seconds), [3600, 10800, 86400])
        XCTAssertEqual(TempoDuration(seconds: 10800), .threeHours)
        XCTAssertNil(TempoDuration(seconds: 7200))
    }

    // MARK: - Phase state machine

    func testPhaseIgnoresNonTempoKinds() {
        XCTAssertEqual(
            TempoPhase.resolve(kind: .direct, expiresAt: t0.addingTimeInterval(60),
                               keepRequestedBy: nil, viewerID: "me", now: t0),
            .notTempo)
        XCTAssertEqual(
            TempoPhase.resolve(kind: .group, expiresAt: t0.addingTimeInterval(60),
                               keepRequestedBy: nil, viewerID: "me", now: t0),
            .notTempo)
    }

    func testPhaseWithoutExpiryDrawsNothing() {
        // kind=tempo but the DTO named no expires_at: no fake timer.
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: nil,
                               keepRequestedBy: nil, viewerID: "me", now: t0),
            .notTempo)
    }

    func testPhaseActiveThenWarningThenEnded() {
        let expiry = t0.addingTimeInterval(3600)
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: expiry,
                               keepRequestedBy: nil, viewerID: "me", now: t0),
            .active)
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: expiry,
                               keepRequestedBy: nil, viewerID: "me",
                               now: t0.addingTimeInterval(3600 - 120)),
            .warning)
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: expiry,
                               keepRequestedBy: nil, viewerID: "me",
                               now: t0.addingTimeInterval(3600)),
            .ended)
    }

    func testPhaseKeepStates() {
        let expiry = t0.addingTimeInterval(3600)
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: expiry,
                               keepRequestedBy: "me", viewerID: "me", now: t0),
            .keepRequestedByMe)
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: expiry,
                               keepRequestedBy: "them", viewerID: "me", now: t0),
            .keepRequestedByPeer)
        // A keep request still loses to the end: once the time is
        // gone, the chat is ended whatever was asked.
        XCTAssertEqual(
            TempoPhase.resolve(kind: .tempo, expiresAt: expiry,
                               keepRequestedBy: "them", viewerID: "me",
                               now: t0.addingTimeInterval(3600)),
            .ended)
    }

    func testConvertedChatIsNotTempo() {
        // After a confirmed keep, the server returns a normal kind
        // with the expiry cleared: the converted state is notTempo.
        XCTAssertEqual(
            TempoPhase.resolve(kind: .direct, expiresAt: nil,
                               keepRequestedBy: nil, viewerID: "me", now: t0),
            .notTempo)
    }

    // MARK: - DTO shape

    func testTempoConversationDecodesFromDTO() {
        let expiry = t0.addingTimeInterval(3 * 3600)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let payload: JSONValue = .object([
            "id": .string("tempo-1"),
            "kind": .string("tempo"),
            "expiresAt": .string(formatter.string(from: expiry)),
            "tempoLifetimeSeconds": .number(10800),
            "tempoKeepRequestedBy": .string("them"),
            "participants": .array([
                .object(["id": .string("them"), "displayName": .string("Sophia")]),
            ]),
        ])
        let conversation = MessagingPayloadDecoder.conversation(payload)
        XCTAssertEqual(conversation?.kind, .tempo)
        XCTAssertEqual(conversation?.tempoExpiresAt?.timeIntervalSince1970 ?? -1,
                       expiry.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(conversation?.tempoLifetimeSeconds, 10800)
        XCTAssertEqual(conversation?.tempoKeepRequestedBy, "them")
        XCTAssertEqual(conversation?.tempoClock?.lifetime ?? -1, 10800, accuracy: 0.001)
        XCTAssertEqual(
            conversation?.tempoPhase(viewerID: "me", now: t0),
            .keepRequestedByPeer)
    }

    func testTempoConversationDecodesSnakeCaseDTO() {
        let expiry = t0.addingTimeInterval(3600)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let payload: JSONValue = .object([
            "id": .string("tempo-2"),
            "kind": .string("tempo"),
            "expires_at": .string(formatter.string(from: expiry)),
            "tempo_ttl_seconds": .number(3600),
        ])
        let conversation = MessagingPayloadDecoder.conversation(payload)
        XCTAssertEqual(conversation?.kind, .tempo)
        XCTAssertEqual(conversation?.tempoExpiresAt?.timeIntervalSince1970 ?? -1,
                       expiry.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(conversation?.tempoLifetimeSeconds, 3600)
        XCTAssertNil(conversation?.tempoKeepRequestedBy)
    }

    func testNormalConversationHasNoTempoClock() {
        let payload: JSONValue = .object([
            "id": .string("plain-1"),
            "kind": .string("direct"),
            "participants": .array([]),
        ])
        let conversation = MessagingPayloadDecoder.conversation(payload)
        XCTAssertEqual(conversation?.kind, .direct)
        XCTAssertNil(conversation?.tempoExpiresAt)
        XCTAssertNil(conversation?.tempoClock)
        XCTAssertEqual(conversation?.tempoPhase(viewerID: "me", now: t0), .notTempo)
    }
}
