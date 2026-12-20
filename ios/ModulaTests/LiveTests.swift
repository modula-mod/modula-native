import XCTest
@testable import Modula

/// P1 LIVE: payload decoding + error mapping. Pure Swift, no network, no
/// LiveKit — the decoders are deliberately tolerant because the server API
/// is built in parallel (branch server/p1-live-streaming); these tests pin
/// the shapes the client accepts.
final class LiveTests: XCTestCase {
    private func json(_ raw: String) -> JSONValue {
        let data = Data(raw.utf8)
        let decoded = try! JSONDecoder().decode(JSONValue.self, from: data)
        return decoded
    }

    // MARK: - Streams

    func testStreamDecodesFullShape() {
        let value = json("""
        {
          "stream": {
            "id": "live-1",
            "host": { "actorId": "actor-1", "handle": "ana", "displayName": "Ana", "isFollowing": true },
            "title": "Morning build",
            "status": "live",
            "audience": "public",
            "startedAt": "2026-12-04T23:00:00Z",
            "viewerCount": 12,
            "peakViewers": 40,
            "chatMode": "open",
            "replayReelId": "reel-9"
          }
        }
        """)
        let stream = LivePayloadDecoder.stream(from: value)
        XCTAssertEqual(stream?.id, "live-1")
        XCTAssertEqual(stream?.host.actorId, "actor-1")
        XCTAssertEqual(stream?.host.handle, "ana")
        XCTAssertEqual(stream?.host.isFollowing, true)
        XCTAssertEqual(stream?.title, "Morning build")
        XCTAssertEqual(stream?.status, .live)
        XCTAssertEqual(stream?.viewerCount, 12)
        XCTAssertEqual(stream?.peakViewers, 40)
        XCTAssertEqual(stream?.chatMode, .open)
        XCTAssertEqual(stream?.replayReelId, "reel-9")
        XCTAssertNotNil(stream?.startedAt)
    }

    func testStreamDecodesRootShapeWithFlattenedHost() {
        let value = json("""
        {
          "id": "live-2",
          "hostActorId": "actor-2",
          "hostHandle": "ben",
          "title": "",
          "status": "scheduled",
          "scheduledFor": "2026-12-05T18:00:00.000Z"
        }
        """)
        let stream = LivePayloadDecoder.stream(from: value)
        XCTAssertEqual(stream?.id, "live-2")
        XCTAssertEqual(stream?.host.actorId, "actor-2")
        XCTAssertEqual(stream?.host.handle, "ben")
        XCTAssertEqual(stream?.status, .scheduled)
        XCTAssertEqual(stream?.displayTitle, "Untitled live")
        XCTAssertNotNil(stream?.scheduledFor)
        XCTAssertEqual(stream?.viewerCount, 0)
        XCTAssertEqual(stream?.chatMode, .open)
    }

    func testStreamDecodingIgnoresUnknownFieldsAndBadStatus() {
        let value = json("""
        { "id": "live-3", "host": { "actorId": "a", "handle": "h" }, "status": "weird", "futureField": 1 }
        """)
        let stream = LivePayloadDecoder.stream(from: value)
        XCTAssertNotNil(stream)
        XCTAssertEqual(stream?.status, .ended)
    }

    func testStreamDecodingRequiresHostAndId() {
        XCTAssertNil(LivePayloadDecoder.stream(from: json("{ \"title\": \"x\" }")))
        XCTAssertNil(LivePayloadDecoder.stream(from: json("{ \"id\": \"x\" }")))
        XCTAssertNil(LivePayloadDecoder.stream(from: nil))
    }

    func testStreamsPageAcceptsStreamsOrItems() {
        let a = LivePayloadDecoder.streamsPage(from: json("""
        { "streams": [{ "id": "1", "host": { "actorId": "a", "handle": "h" }, "status": "live" }], "nextCursor": "c1" }
        """))
        XCTAssertEqual(a.streams.count, 1)
        XCTAssertEqual(a.nextCursor, "c1")
        let b = LivePayloadDecoder.streamsPage(from: json("""
        { "items": [{ "id": "2", "host": { "actorId": "a", "handle": "h" }, "status": "live" }] }
        """))
        XCTAssertEqual(b.streams.count, 1)
        XCTAssertNil(b.nextCursor)
    }

    // MARK: - Capabilities

    func testCapabilitiesNestedAndRootShapes() {
        let nested = LivePayloadDecoder.capabilities(from: json("""
        { "live": { "enabled": true, "livekitUrl": "wss://live.modula.digital", "maxDurationMinutes": 240, "minFollowers": 1000, "minAge": 18 } }
        """))
        XCTAssertTrue(nested.enabled)
        XCTAssertEqual(nested.liveKitURL, "wss://live.modula.digital")
        // Server reports minutes; the client stores seconds.
        XCTAssertEqual(nested.maxDurationSeconds, 240 * 60)
        // Eligibility rules ride with the probe, not local constants.
        XCTAssertEqual(nested.minFollowers, 1000)
        XCTAssertEqual(nested.minAge, 18)
        XCTAssertEqual(nested.requirementsText, "You need 1,000 followers to go live. You must be 18 or over to go live.")

        let root = LivePayloadDecoder.capabilities(from: json("{ \"enabled\": false }"))
        XCTAssertFalse(root.enabled)
        XCTAssertEqual(root.maxDurationSeconds, 4 * 3600)
        XCTAssertEqual(root.minFollowers, 0)
        XCTAssertEqual(root.minAge, 0)
        XCTAssertNil(root.requirementsText)

        let empty = LivePayloadDecoder.capabilities(from: nil)
        XCTAssertFalse(empty.enabled)
    }

    // MARK: - Token

    func testTokenAcceptsRootAndNestedShapes() {
        let root = LivePayloadDecoder.token(from: json("""
        { "token": "tok-1", "url": "wss://live.modula.digital" }
        """), fallbackURL: nil)
        XCTAssertEqual(root?.token, "tok-1")
        XCTAssertEqual(root?.url, "wss://live.modula.digital")

        let nested = LivePayloadDecoder.token(from: json("""
        { "token": { "token": "tok-2", "url": "wss://live.example" } }
        """), fallbackURL: nil)
        XCTAssertEqual(nested?.token, "tok-2")

        let fallback = LivePayloadDecoder.token(from: json("{ \"token\": \"tok-3\" }"), fallbackURL: "wss://fallback")
        XCTAssertEqual(fallback?.url, "wss://fallback")

        XCTAssertNil(LivePayloadDecoder.token(from: json("{ \"token\": \"tok-4\" }"), fallbackURL: nil))
        XCTAssertNil(LivePayloadDecoder.token(from: json("{ \"url\": \"wss://x\" }"), fallbackURL: nil))
    }

    // MARK: - Chat

    func testChatPageDecodesMessages() {
        // Server shape (LiveChatMessageDto): the author rides under "actor".
        let page = LivePayloadDecoder.chatPage(from: json("""
        { "messages": [
          { "id": "m1", "streamId": "s", "actor": { "actorId": "a1", "handle": "ana", "displayName": "Ana" }, "body": "hello", "createdAt": "2026-12-04T23:00:01Z" },
          { "id": "m2", "streamId": "s", "actor": { "actorId": "a2", "handle": "ben" }, "body": "hi" }
        ], "nextCursor": "n1" }
        """))
        XCTAssertEqual(page.messages.count, 2)
        XCTAssertEqual(page.messages[0].actorId, "a1")
        XCTAssertEqual(page.messages[0].authorHandle, "ana")
        XCTAssertEqual(page.messages[0].authorDisplayName, "Ana")
        XCTAssertEqual(page.messages[0].body, "hello")
        XCTAssertNotNil(page.messages[0].createdAt)
        XCTAssertEqual(page.messages[1].actorId, "a2")
        XCTAssertEqual(page.messages[1].authorHandle, "ben")
        XCTAssertEqual(page.nextCursor, "n1")
    }

    func testChatMessageActorWinsOverLegacyAuthorShape() {
        // The legacy "author" shape is still accepted as a fallback, but
        // "actor" wins when both are present — otherwise host mute/ban
        // would target the wrong (empty) actorId.
        let actorFirst = LivePayloadDecoder.chatMessage(from: json("""
        { "id": "m1", "streamId": "s", "actor": { "actorId": "a1", "handle": "ana" }, "author": { "actorId": "wrong", "handle": "mallory" }, "body": "hi" }
        """))
        XCTAssertEqual(actorFirst?.actorId, "a1")
        XCTAssertEqual(actorFirst?.authorHandle, "ana")
        let legacy = LivePayloadDecoder.chatMessage(from: json("""
        { "id": "m2", "streamId": "s", "actorId": "a2", "author": { "handle": "ben" }, "body": "hi" }
        """))
        XCTAssertEqual(legacy?.actorId, "a2")
        XCTAssertEqual(legacy?.authorHandle, "ben")
    }

    func testChatMessageRequiresId() {
        XCTAssertNil(LivePayloadDecoder.chatMessage(from: json("{ \"body\": \"x\" }")))
    }

    // MARK: - Errors

    func testLiveErrorMapping() {
        XCTAssertEqual(
            LiveError.from(APIError.rejected(409, "LIVE_ALREADY_ACTIVE")).userFacingMessage,
            "You're already live. End your current live before starting another."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(403, "LIVE_MIN_FOLLOWERS")).userFacingMessage,
            "You don't have enough followers to go live yet."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(403, "LIVE_UNDERAGE")).userFacingMessage,
            "You don't meet the minimum age to go live."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(503, "CAPABILITY_UNAVAILABLE")).userFacingMessage,
            "Live isn't available yet. The streaming service is still being set up."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(404, "NOT_FOUND")).userFacingMessage,
            "This live couldn't be found. It may have ended."
        )
        // Unknown codes keep the underlying error (diagnostics preserved).
        if case .underlying = LiveError.from(APIError.rejected(500, "SOMETHING_ELSE")) {
        } else {
            XCTFail("Unknown codes should stay as the underlying APIError")
        }
    }


    /// A real server envelope: frozen top-level code, Live meaning in
    /// details.reason (register-live-routes), decoded by the client.
    private func envelopeError(status: Int, code: String, reason: String?, extra: String = "") -> APIError {
        let details = reason.map { ",\"details\":{\"reason\":\"\($0)\"\($0.isEmpty ? "" : extra)}" } ?? ""
        let raw = "{\"ok\":false,\"error\":{\"code\":\"\(code)\"\(details)}}"
        return GreenfieldClient.decodedError(from: Data(raw.utf8), status: status)
    }

    func testLiveEligibilityReasonsReachTheCopyFromARealEnvelope() {
        let followers = LiveError.from(envelopeError(
            status: 403, code: "FORBIDDEN", reason: "LIVE_MIN_FOLLOWERS",
            extra: ",\"followers\":12,\"minFollowers\":250"))
        XCTAssertEqual(followers.userFacingMessage, "You need 250 followers to go live.",
                       "the refusal's own counts, never a local constant")
        let underage = LiveError.from(envelopeError(status: 403, code: "FORBIDDEN", reason: "LIVE_UNDERAGE"))
        XCTAssertEqual(underage.userFacingMessage, "You don't meet the minimum age to go live.")
        let custom = LiveCapabilities(enabled: true, liveKitURL: nil, maxDurationSeconds: 3600,
                                      maxCoHosts: 0, minFollowers: 250, minAge: 21)
        XCTAssertEqual(underage.userFacingMessage(capabilities: custom), "You must be 21 or over to go live.")
        // Bare FORBIDDEN is never guessed to be eligibility, and never
        // gets module-permissions wording through a Live reason.
        let bare = LiveError.from(envelopeError(status: 403, code: "FORBIDDEN", reason: nil))
        if case .notEligible = bare { XCTFail("bare FORBIDDEN must not become eligibility") }
        XCTAssertFalse(LiveError.from(envelopeError(
            status: 403, code: "FORBIDDEN", reason: "LIVE_VIEWER_LIMIT")).userFacingMessage.contains("module"))
        XCTAssertEqual(LiveError.from(envelopeError(
            status: 403, code: "FORBIDDEN", reason: "LIVE_VIEWER_LIMIT")).userFacingMessage,
            "This live is full right now.")
        XCTAssertEqual(LiveError.from(envelopeError(
            status: 409, code: "CONFLICT", reason: "LIVE_ALREADY_ACTIVE")).userFacingMessage,
            "You're already live. End your current live before starting another.")
        XCTAssertEqual(LiveError.from(envelopeError(
            status: 403, code: "FORBIDDEN", reason: "LIVE_CHAT_OFF")).userFacingMessage,
            "Comments are off for this live.")
        XCTAssertEqual(LiveError.from(envelopeError(
            status: 400, code: "VALIDATION_FAILED", reason: "LIVE_AGE_DECLARATION_REQUIRED")).userFacingMessage,
            "Confirm your date of birth to go live.")
        // A non-Live reason changes no other caller's error shape.
        XCTAssertEqual(envelopeError(status: 403, code: "FORBIDDEN", reason: "SOMETHING_ELSE"),
                       .rejected(403, "FORBIDDEN"))
        // A 5xx reason is still an unconfirmed chat outcome.
        XCTAssertTrue(LiveError.from(envelopeError(
            status: 500, code: "SERVER_ERROR", reason: "LIVE_CHAT_OFF")).chatOutcomeUnknown)
        XCTAssertFalse(LiveCapabilities.disabled.enabled)
    }

    private func chat(_ id: String, at seconds: TimeInterval) -> LiveChatMessage {
        LiveChatMessage(id: id, streamId: "s", actorId: "a", authorHandle: "ana",
                        authorDisplayName: nil, body: id,
                        createdAt: Date(timeIntervalSince1970: seconds),
                        deletedAt: nil, deletedBy: nil)
    }

    func testChatMergeCapDeletionWindowAndOwnSend() {
        let existing = (0..<100).map { chat("m\($0)", at: TimeInterval($0)) }
        let page = (51...100).map { chat("m\($0)", at: TimeInterval($0)) }
        let merged = LiveChatMerge.polled(existing: existing, page: page, isComplete: false)
        XCTAssertEqual(merged.count, 100)
        XCTAssertEqual(merged.last?.id, "m100")
        XCTAssertEqual(LiveChatScrollPolicy.newlySeenIDs(
            old: existing.map(\.id), new: merged.map(\.id)), ["m100"],
            "identity sees growth at the cap where count cannot")
        XCTAssertTrue(LiveChatScrollPolicy.shouldFollow(
            atBottom: true, old: existing.map(\.id), new: merged.map(\.id)))

        // Deleted inside the window goes; older than the window proves
        // nothing; a complete page is the whole history.
        let three = [chat("a", at: 1), chat("b", at: 2), chat("c", at: 3)]
        XCTAssertEqual(LiveChatMerge.polled(
            existing: three, page: [chat("c", at: 3)], isComplete: false).map(\.id),
            ["a", "b", "c"], "absence older than the window is not deletion")
        XCTAssertEqual(LiveChatMerge.polled(
            existing: three, page: [chat("a", at: 1), chat("c", at: 3)], isComplete: false).map(\.id),
            ["a", "c"], "absent inside the window was deleted")
        XCTAssertEqual(LiveChatMerge.polled(
            existing: three, page: [chat("c", at: 3)], isComplete: true).map(\.id), ["c"])
        // An own send the poll could not have seen survives it, empty or not.
        let own = chat("own", at: 10)
        XCTAssertEqual(LiveChatMerge.polled(
            existing: three + [own], page: [], isComplete: true,
            pollStartedAt: Date(timeIntervalSince1970: 5)).map(\.id), ["own"])
        XCTAssertEqual(LiveChatMerge.own(existing: three, message: chat("b", at: 2)).map(\.id),
                       ["a", "b", "c"], "own upsert never deletes anyone else")
    }

    func testChatScrollAndHeartPolicies() {
        XCTAssertTrue(LiveChatScrollPolicy.isAtBottom(offsetY: 0, containerHeight: 260, contentHeight: 100))
        XCTAssertFalse(LiveChatScrollPolicy.isAtBottom(offsetY: 100, containerHeight: 260, contentHeight: 1000))
        XCTAssertFalse(LiveChatScrollPolicy.shouldFollow(atBottom: false, old: ["a"], new: ["a", "b"]))
        XCTAssertEqual(LiveHeartMotion.make(reduceMotion: true, risen: true, xJitter: 5, drift: 20),
                       LiveHeartMotion(offsetX: 5, offsetY: 0, scale: 1, opacity: 0))
    }

    func testBirthdateHelpers() {
        XCTAssertTrue(LiveBirthdateDefaults.isAdult(Date(timeIntervalSince1970: 0)))
        XCTAssertFalse(LiveBirthdateDefaults.isAdult(Date()))
        let date = ISO8601DateFormatter().date(from: "2000-05-06T00:00:00Z")!
        XCTAssertEqual(LivePayloadDecoder.birthdateString(from: date), "2000-05-06")
    }

    func testBirthdateBoundary() {
        let calendar = Calendar.current
        let eighteenYearsAgo = calendar.date(byAdding: .year, value: -18, to: Date())!
        XCTAssertTrue(LiveBirthdateDefaults.isAdult(eighteenYearsAgo))
        let oneDayTooYoung = calendar.date(byAdding: .day, value: 1, to: eighteenYearsAgo)!
        XCTAssertFalse(LiveBirthdateDefaults.isAdult(oneDayTooYoung))
        let nineteenYearsAgo = calendar.date(byAdding: .year, value: -19, to: Date())!
        XCTAssertTrue(LiveBirthdateDefaults.isAdult(nineteenYearsAgo))
    }

    // MARK: - Dates

    func testDateParsesBareDateAndRoundTripsBirthdate() {
        let parsed = LivePayloadDecoder.date(from: .string("2000-05-06"))
        XCTAssertNotNil(parsed)
        XCTAssertEqual(LivePayloadDecoder.birthdateString(from: parsed!), "2000-05-06")
        XCTAssertNil(LivePayloadDecoder.date(from: .string("")))
        XCTAssertNil(LivePayloadDecoder.date(from: .string("not-a-date")))
    }

    // MARK: - Viewers

    func testViewerCountAliases() {
        XCTAssertEqual(LivePayloadDecoder.viewerCount(from: json("{ \"viewerCount\": 5 }")), 5)
        XCTAssertEqual(LivePayloadDecoder.viewerCount(from: json("{ \"viewers\": 6 }")), 6)
        XCTAssertEqual(LivePayloadDecoder.viewerCount(from: json("{ \"count\": 7 }")), 7)
        XCTAssertEqual(LivePayloadDecoder.viewerCount(from: json("{ }")), 0)
        XCTAssertEqual(LivePayloadDecoder.viewerCount(from: nil), 0)
    }

    func testViewersPageSkipsEntriesWithoutActorId() {
        let page = LivePayloadDecoder.viewersPage(from: json("""
        { "count": 3, "viewers": [
          { "actorId": "a1", "handle": "ana", "displayName": "Ana" },
          { "handle": "nobody" },
          { "id": "a3", "handle": "cy" }
        ] }
        """))
        XCTAssertEqual(page.count, 3)
        XCTAssertEqual(page.viewers.count, 2)
        XCTAssertEqual(page.viewers[0].handle, "ana")
        XCTAssertEqual(page.viewers[1].actorId, "a3")
    }

    func testIsFollowingShapes() {
        XCTAssertEqual(LivePayloadDecoder.isFollowing(from: json("{ \"profile\": { \"isFollowing\": true } }")), true)
        XCTAssertEqual(LivePayloadDecoder.isFollowing(from: json("{ \"isFollowing\": false }")), false)
        XCTAssertNil(LivePayloadDecoder.isFollowing(from: json("{ }")))
    }

    // MARK: - More decoder aliases

    func testStreamsPageAcceptsRootArray() {
        let page = LivePayloadDecoder.streamsPage(from: json("""
        [{ "id": "1", "host": { "actorId": "a", "handle": "h" }, "status": "live" }]
        """))
        XCTAssertEqual(page.streams.count, 1)
        XCTAssertNil(page.nextCursor)
    }

    func testChatMessageAliases() {
        let message = LivePayloadDecoder.chatMessage(from: json("""
        { "messageId": "m9", "streamId": "s", "actorId": "a", "text": "hey" }
        """))
        XCTAssertEqual(message?.id, "m9")
        XCTAssertEqual(message?.body, "hey")
    }

    func testHostFlattenedPrimaryHandle() {
        let stream = LivePayloadDecoder.stream(from: json("""
        { "id": "live-9", "hostActorId": "a9", "primaryHandle": "pri", "status": "live" }
        """))
        XCTAssertEqual(stream?.host.handle, "pri")
    }

    func testTokenLivekitTokenAndWsUrl() {
        let token = LivePayloadDecoder.token(from: json("""
        { "livekitToken": "tok-9", "wsUrl": "wss://live.example" }
        """), fallbackURL: nil)
        XCTAssertEqual(token?.token, "tok-9")
        XCTAssertEqual(token?.url, "wss://live.example")
    }

    // MARK: - More error mapping

    func testLiveErrorMappingMoreCodes() {
        XCTAssertEqual(
            LiveError.from(APIError.rejected(410, "LIVE_STREAM_ENDED")).userFacingMessage,
            "This live has ended."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(403, "LIVE_CHAT_FORBIDDEN")).userFacingMessage,
            "You can't send messages in this live."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(429, "RATE_LIMITED")).userFacingMessage,
            "You're going live too often. Try again in a bit."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(429, "TOO_MANY_REQUESTS")).userFacingMessage,
            "You're going live too often. Try again in a bit."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(403, "LIVE_UNDERAGE")).userFacingMessage,
            "You don't meet the minimum age to go live."
        )
        // Server codes the first review found unmapped (server #371).
        XCTAssertEqual(
            LiveError.from(APIError.rejected(403, "LIVE_MIN_FOLLOWERS")).userFacingMessage,
            "You don't have enough followers to go live yet."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(409, "LIVE_INVALID_STATE")).userFacingMessage,
            "This live can't be changed right now."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(403, "LIVE_CHAT_OFF")).userFacingMessage,
            "Comments are off for this live."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(429, "LIVE_CHAT_SLOW_MODE")).userFacingMessage,
            "Slow mode is on — wait a moment before sending again."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(400, "LIVE_AGE_DECLARATION_REQUIRED")).userFacingMessage,
            "Confirm your date of birth to go live."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(409, "LIVE_AGE_DECLARATION_EXISTS")).userFacingMessage,
            "Your date of birth is already set on your identity and can't be changed."
        )
        // Status fallbacks when the code is unknown.
        XCTAssertEqual(
            LiveError.from(APIError.rejected(404, "SOME_CODE")).userFacingMessage,
            "This live couldn't be found. It may have ended."
        )
        XCTAssertEqual(
            LiveError.from(APIError.rejected(503, "SOME_CODE")).userFacingMessage,
            "Live isn't available yet. The streaming service is still being set up."
        )
        // A non-API error keeps diagnostics as the underlying error.
        if case .underlying = LiveError.from(NSError(domain: "test", code: 1, userInfo: nil)) {
        } else {
            XCTFail("Non-API errors should stay as the underlying error")
        }
    }

    // MARK: - Contract pins (server #371)

    func testReportCategoriesMatchServerAllowlist() {
        // The server accepts exactly {spam, harassment, impersonation,
        // illegal-content, privacy, other}; "inappropriate" is rejected.
        let serverCategories: Set<String> = ["spam", "harassment", "impersonation", "illegal-content", "privacy", "other"]
        XCTAssertEqual(Set(LiveReportCategory.allCases.map(\.rawValue)), serverCategories)
    }

    func testListPathIncludesStatusWhenGiven() {
        let scheduled = LiveRepository.Paths.list(status: .scheduled, cursor: nil)
        XCTAssertTrue(scheduled.contains("status=scheduled"), scheduled)
        let live = LiveRepository.Paths.list(status: .live, cursor: "c1")
        XCTAssertTrue(live.contains("status=live"), live)
        XCTAssertTrue(live.contains("cursor=c1"), live)
        let unfiltered = LiveRepository.Paths.list(status: nil, cursor: nil)
        XCTAssertFalse(unfiltered.contains("status="), unfiltered)
    }

    func testReportPathIsDedicatedLiveRoute() {
        XCTAssertEqual(LiveRepository.Paths.report("abc"), "/v1/live/streams/abc/report")
        XCTAssertEqual(LiveRepository.Paths.goLive("abc"), "/v1/live/streams/abc/go-live")
    }
}

/// I07: a live comment that fails keeps its words, and no completion touches
/// the next draft. The views only draw this state, so these are the rules the
/// viewer and the host both run; the request itself is the device fixture.
final class LiveChatSendStateTests: XCTestCase {
    func testFailureKeepsTheCommentAndTheNextDraft() throws {
        var state = LiveChatSendState(draft: "  first  ")
        let attempt = try XCTUnwrap(state.begin(streamId: "live-1"))
        XCTAssertEqual(attempt.text, "first")
        XCTAssertEqual(state.draft, "", "the draft changes hands at the tap")
        state.draft = "second"
        XCTAssertTrue(state.fail(attempt, message: "Slow mode is on", outcomeUnknown: false))
        XCTAssertEqual(state.draft, "second", "a late failure never replaces what was typed since")
        XCTAssertEqual(state.failed.map(\.text), ["first"])
        XCTAssertNil(state.inFlight)
    }

    func testSuccessLeavesTheNextDraftAndAStaleCompletionSettlesNothing() throws {
        var state = LiveChatSendState(draft: "first")
        let attempt = try XCTUnwrap(state.begin(streamId: "live-1"))
        state.draft = "second"
        XCTAssertTrue(state.succeed(attempt))
        XCTAssertEqual(state.draft, "second")
        // The host counts only a true here, so a repeat or late answer can
        // neither count twice nor resurrect a failure.
        XCTAssertFalse(state.succeed(attempt))
        XCTAssertFalse(state.fail(attempt, message: "late", outcomeUnknown: true))
        XCTAssertTrue(state.failed.isEmpty)
    }

    func testNothingToSendOrASendAwayLeavesEverythingAsItWas() throws {
        var state = LiveChatSendState(draft: "   ")
        XCTAssertNil(state.begin(streamId: "live-1"))
        XCTAssertEqual(state.draft, "   ")
        state.draft = "first"
        _ = try XCTUnwrap(state.begin(streamId: "live-1"))
        state.draft = "second"
        XCTAssertNil(state.begin(streamId: "live-1"), "sends are serialised")
        XCTAssertEqual(state.draft, "second")
        XCTAssertFalse(state.canSend)
    }

    func testRefusedCommentSendsAgainExactlyWithoutReadingTheDraft() throws {
        var state = LiveChatSendState(draft: "first")
        let attempt = try XCTUnwrap(state.begin(streamId: "live-1"))
        XCTAssertTrue(state.fail(attempt, message: "refused", outcomeUnknown: false))
        state.draft = "second"
        let again = try XCTUnwrap(state.beginAgain(failedId: attempt.id))
        XCTAssertEqual(again.text, "first")
        XCTAssertEqual(again.streamId, "live-1")
        XCTAssertEqual(state.draft, "second")
        XCTAssertTrue(state.failed.isEmpty)
        XCTAssertNil(state.beginAgain(failedId: attempt.id))
    }

    func testUnconfirmedCommentIsKeptButNeverSentAgainOrRedrafted() throws {
        // No client id or dedupe on the server: a lost answer may be a posted
        // comment, so the text stays visible and only Discard resolves it.
        var state = LiveChatSendState(draft: "maybe posted")
        let attempt = try XCTUnwrap(state.begin(streamId: "live-1"))
        XCTAssertTrue(state.fail(attempt, message: "unconfirmed", outcomeUnknown: true))
        XCTAssertNil(state.beginAgain(failedId: attempt.id))
        XCTAssertFalse(state.restoreForEditing(failedId: attempt.id))
        XCTAssertEqual(state.failed.map(\.text), ["maybe posted"])
        state.discard(failedId: attempt.id)
        XCTAssertTrue(state.failed.isEmpty)
    }

    func testEditOnlyIntoAnEmptyField() throws {
        var state = LiveChatSendState(draft: "blocked word")
        let attempt = try XCTUnwrap(state.begin(streamId: "live-1"))
        XCTAssertTrue(state.fail(attempt, message: "refused", outcomeUnknown: false))
        state.draft = "next"
        XCTAssertFalse(state.restoreForEditing(failedId: attempt.id))
        XCTAssertEqual(state.draft, "next")
        state.draft = ""
        XCTAssertTrue(state.restoreForEditing(failedId: attempt.id))
        XCTAssertEqual(state.draft, "blocked word")
        XCTAssertTrue(state.failed.isEmpty)
    }

    func testFailuresAccumulateInsteadOfOverwriting() throws {
        var state = LiveChatSendState()
        for text in ["one", "two"] {
            state.draft = text
            let attempt = try XCTUnwrap(state.begin(streamId: "live-1"))
            XCTAssertTrue(state.fail(attempt, message: "refused", outcomeUnknown: false))
        }
        XCTAssertEqual(state.failed.map(\.text), ["one", "two"])
    }

    func testChatOutcomeAndCopy() {
        XCTAssertFalse(LiveError.chatSlowMode.chatOutcomeUnknown)
        XCTAssertFalse(LiveError.chatOff.chatOutcomeUnknown)
        XCTAssertFalse(LiveError.underlying(.rejected(403, "LIVE_CHAT_FORBIDDEN")).chatOutcomeUnknown)
        XCTAssertFalse(LiveError.underlying(.unauthenticated).chatOutcomeUnknown)
        XCTAssertTrue(LiveError.underlying(.invalidResponse).chatOutcomeUnknown,
                      "transport errors and undecodable successes both land here")
        XCTAssertTrue(LiveError.underlying(.invalidResponse).chatUserFacingMessage.contains("may already be in the chat"))
        // Chat hits RATE_LIMITED at one message per two seconds; the shared
        // line is about going live.
        XCTAssertEqual(LiveError.rateLimited.chatUserFacingMessage,
                       "You're sending messages too quickly — wait a moment.")
    }

    func testChatOutcomeUnknownForAccountChangedAndServerFailures() {
        // GreenfieldClient throws accountChanged after a successful send when
        // the account epoch changed mid-request, so the comment may already
        // be posted; Send again would duplicate it, possibly under the newly
        // active account.
        XCTAssertTrue(LiveError.from(APIError.accountChanged).chatOutcomeUnknown)
        XCTAssertTrue(LiveError.from(APIError.accountChanged).chatUserFacingMessage
            .contains("may already be in the chat"))

        // A 5xx is not a known refusal: envelope errors, the non-envelope
        // SERVER_UNAVAILABLE a proxy 502/503 becomes, and a 5xx carrying a
        // code that would otherwise be mapped (and its status discarded).
        for error in [APIError.rejected(500, "REQUEST_FAILED"),
                      .rejected(502, "SERVER_UNAVAILABLE"),
                      .rejected(500, "LIVE_CHAT_OFF"),
                      .rejected(599, "SERVER_UNAVAILABLE"),
                      .dependencyRejected(500, "DEPENDENCY_UNSATISFIED", [])] {
            XCTAssertTrue(LiveError.from(error).chatOutcomeUnknown, "\(error)")
        }

        // The 503 path: capability copy is kept for the rest of Live, but the
        // status is carried, so a chat send still reads as unconfirmed.
        for code in ["CAPABILITY_UNAVAILABLE", "SERVER_UNAVAILABLE", "SOMETHING_ELSE"] {
            let failure = LiveError.from(APIError.rejected(503, code))
            XCTAssertTrue(failure.chatOutcomeUnknown, code)
            XCTAssertEqual(failure.userFacingMessage,
                           "Live isn't available yet. The streaming service is still being set up.")
            XCTAssertTrue(failure.chatUserFacingMessage.contains("may already be in the chat"), code)
        }
        XCTAssertTrue(LiveError.from(APIError.rejected(500, "CAPABILITY_UNAVAILABLE")).chatOutcomeUnknown)

        // 4xx refusals and local pre-flight stay retryable.
        for error in [APIError.rejected(400, "VALIDATION_FAILED"),
                      .rejected(403, "LIVE_CHAT_FORBIDDEN"),
                      .rejected(404, "NOT_FOUND"),
                      .rejected(409, "LIVE_INVALID_STATE"),
                      .rejected(413, "PAYLOAD_TOO_LARGE"),
                      .rejected(429, "RATE_LIMITED"),
                      .dependencyRejected(409, "DEPENDENCY_UNSATISFIED", []),
                      .stepUpRequired(StepUpRequirement(action: nil, maxAgeSeconds: nil)),
                      .unconfigured, .unauthenticated, .secureStorage] {
            XCTAssertFalse(LiveError.from(error).chatOutcomeUnknown, "\(error)")
        }
        XCTAssertFalse(LiveError.capabilityUnavailable(status: 403).chatOutcomeUnknown)
        XCTAssertFalse(LiveError.missingLiveKitURL.chatOutcomeUnknown)
        XCTAssertFalse(LiveError.notFound.chatOutcomeUnknown)
        XCTAssertFalse(LiveError.rateLimited.chatOutcomeUnknown)
    }
}

/// Audio rooms honesty (SCREEN-COMMUNITIES slice 4): this build has no media
/// client, so a server that enables rooms — and even claims recording —
/// yields a labelled preview of real state, never Listen in, mute, speaker
/// or recording. Kept in this existing file: the audio account-reset test's
/// file and the project file are both owned by open PRs.
final class AudioRoomHonestyTests: XCTestCase {
    private func capabilities(_ raw: String) -> AudioRoomCapabilities {
        let value = try! JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
        return AudioRoomPayloadDecoder.capabilities(value)
    }

    func testEnabledServerWithRecordingClaimIsPreviewOnlyWithoutMedia() {
        let caps = capabilities("""
        {"capabilities": {"enabled": true, "maxSpeakers": 13, "maxCoHosts": 3,
         "maxDurationMs": 14400000, "maxScheduleAheadMs": 2592000000,
         "reactionKinds": ["love"], "recording": true}}
        """)
        XCTAssertTrue(caps.canBrowse, "real rooms stay browsable")
        XCTAssertEqual(caps.availability, .previewOnly)
        XCTAssertFalse(caps.canJoinAudio)
        XCTAssertTrue(caps.recordingEnabled, "the server claim is kept as reported")
        XCTAssertFalse(caps.canRecord, "but it is never acted on without media")
        XCTAssertFalse(caps.hasMediaClient, "the decoder can never conjure a media client")
    }

    func testDisabledOrDegenerateCapabilitiesAreUnavailable() {
        XCTAssertEqual(AudioRoomCapabilities.disabled.availability, .unavailable)
        XCTAssertEqual(capabilities(#"{"capabilities": {"enabled": false, "recording": true}}"#).availability,
                       .unavailable)
        XCTAssertEqual(capabilities(#"{"capabilities": {"enabled": true, "maxSpeakers": 1, "recording": true}}"#).availability,
                       .unavailable)
        XCTAssertEqual(AudioRoomPayloadDecoder.capabilities(nil).availability, .unavailable)
    }

    func testMediaClientIsTheOnlyWayToLiveAudioAndRecordingStillNeedsTheServer() {
        var caps = capabilities(#"{"capabilities": {"enabled": true, "maxSpeakers": 13, "recording": true}}"#)
        caps.hasMediaClient = true
        XCTAssertEqual(caps.availability, .liveAudio)
        XCTAssertTrue(caps.canJoinAudio)
        XCTAssertTrue(caps.canRecord)

        var noRecording = capabilities(#"{"capabilities": {"enabled": true, "maxSpeakers": 13, "recording": false}}"#)
        noRecording.hasMediaClient = true
        XCTAssertTrue(noRecording.canJoinAudio)
        XCTAssertFalse(noRecording.canRecord)
    }

    func testPreviewCopySaysNoListeningSpeakingOrRecording() {
        XCTAssertTrue(AudioRoomCopy.previewMessage.contains("can’t listen, speak or record"))
        XCTAssertTrue(AudioRoomCopy.previewMessage.contains("real rooms"))
        XCTAssertEqual(AudioRoomClientError.mediaUnavailable.errorDescription,
                       AudioRoomCopy.mediaUnavailable)
    }

    func testRemovedOrBlockedJoinCopyDoesNotAssertWhichOrMentionModules() {
        // The server answers removed and blocked joins with the same
        // FORBIDDEN code, and the client receives only the code.
        let message = AudioRoomCopy.joinErrorMessage(APIError.rejected(403, "FORBIDDEN"))
        XCTAssertTrue(message.contains("may have been removed"))
        XCTAssertFalse(message.contains("module"))
        XCTAssertFalse(AudioRoomCopy.joinErrorMessage(APIError.rejected(409, "CONFLICT"))
            .contains("removed"))
    }

    private func room(status: String, viewerRole: String?) -> AudioRoom? {
        let role = viewerRole.map { "\"\($0)\"" } ?? "null"
        let raw = """
        {"id":"11111111-1111-4111-8111-111111111111","title":"Room","status":"\(status)",
         "version":1,"host":{"id":"host-1","handle":"ana","displayName":"Ana"},
         "coHosts":[],"speakers":[],"listenerCount":0,"recordingEnabled":true,
         "viewerRole":\(role)}
        """
        return AudioRoomPayloadDecoder.room(
            try! JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)))
    }

    func testNullOrUnknownViewerRoleIsNotAParticipant() {
        XCTAssertNil(room(status: "live", viewerRole: nil)?.myRole)
        XCTAssertEqual(room(status: "live", viewerRole: nil)?.isParticipant, false)
        XCTAssertNil(room(status: "live", viewerRole: "future_role")?.myRole,
                     "an unknown role is never a listener by default")
        XCTAssertEqual(room(status: "live", viewerRole: "listener")?.myRole, .listener)
        XCTAssertEqual(room(status: "live", viewerRole: "co_host")?.myRole, .coHost)
    }

    func testExitActionFollowsTheServerLifecycle() {
        // Host leave of a live room ends it for everyone server-side.
        XCTAssertEqual(room(status: "live", viewerRole: "host")?.exitAction, .end)
        XCTAssertEqual(room(status: "live", viewerRole: "co_host")?.exitAction, .leave)
        XCTAssertEqual(room(status: "live", viewerRole: "speaker")?.exitAction, .leave)
        XCTAssertEqual(room(status: "live", viewerRole: "listener")?.exitAction, .leave,
                       "joined from another client still gets a way out")
        XCTAssertEqual(room(status: "scheduled", viewerRole: "host")?.exitAction, .cancel)
        XCTAssertEqual(room(status: "scheduled", viewerRole: "listener")?.exitAction, .leave)
        XCTAssertNil(room(status: "live", viewerRole: nil)?.exitAction)
        // Participant rows survive the end server-side; no Leave is offered.
        XCTAssertNil(room(status: "ended", viewerRole: "host")?.exitAction)
        XCTAssertNil(room(status: "cancelled", viewerRole: "listener")?.exitAction)
    }

    func testClipsStateIsRoomAndRequestScoped() {
        let clip = AudioRoomClip(
            id: "c1", title: "Clip", startMs: 0, endMs: 1000, storageKey: nil,
            status: "ready", createdAt: Date(timeIntervalSince1970: 0))
        let loading = AudioRoomClipsState.loading(roomID: "b", request: 2)
        XCTAssertTrue(loading.isCurrent(roomID: "b", request: 2))
        XCTAssertFalse(loading.isCurrent(roomID: "a", request: 1),
                       "a slow room-A response can never land under room B")
        XCTAssertFalse(loading.isCurrent(roomID: "b", request: 1),
                       "nor can an older request for the same room")
        XCTAssertEqual(AudioRoomClipsState.loaded(roomID: "a", request: 1, clips: [clip]).forRoom("b"),
                       .idle)
        XCTAssertEqual(AudioRoomClipsState.failed(roomID: "a", request: 1, message: "x").forRoom("b"),
                       .idle)
        XCTAssertEqual(loading.forRoom("b"), loading)
        // Empty is a loaded answer, distinct from loading and failure.
        XCTAssertNotEqual(AudioRoomClipsState.loaded(roomID: "b", request: 2, clips: []), loading)
    }
}


/// Finds 376 / 387 and the 2026-12-13 composer dock rule that retired
/// Find 379's keyboard popover: layered theatre chrome, one panel under
/// the field at a time, and the graded inbox pull. Policies only; no
/// simulator run.
final class Finds376379387Tests: XCTestCase {
    func testTheatreLayersAreIndependent() {
        var layout = LiveTheatreLayout()
        XCTAssertTrue(layout.isFull)
        layout.hideControls()
        XCTAssertFalse(layout.showsControls)
        XCTAssertTrue(layout.showsSocialPanel, "hiding controls never takes the comments")
        layout.setSocialPanel(false)
        layout.showControls()
        XCTAssertTrue(layout.showsControls)
        XCTAssertFalse(layout.showsSocialPanel, "restoring controls never forces comments back")
        XCTAssertFalse(layout.isFull)
        layout.showEverything()
        XCTAssertEqual(layout, LiveTheatreLayout())
    }

    func testAttachTrayTurnsTheKeyboardOffAndDocksInItsPlace() {
        // Andrei, 2026-12-13: "Better turn off the keyboard." "+" over a
        // live keyboard, over the emoji panel, and at rest all land in the
        // one docked tray state — never a tray and a keyboard together.
        let docked = ComposerDockState(focused: false, attachTrayOpen: true, mediaPanelOpen: false)
        XCTAssertEqual(ComposerDockState(focused: true).togglingAttachTray(), docked)
        XCTAssertEqual(ComposerDockState(mediaPanelOpen: true).togglingAttachTray(), docked)
        XCTAssertEqual(ComposerDockState().togglingAttachTray(), docked)
        // Closing the tray only closes the tray: the keyboard stays down
        // until the person taps the text.
        XCTAssertEqual(docked.togglingAttachTray(), ComposerDockState())
        // A host-requested panel (chat's GIF chip) gets the emoji button's
        // rule from every starting state.
        let panel = ComposerDockState(focused: false, attachTrayOpen: false, mediaPanelOpen: true)
        XCTAssertEqual(ComposerDockState(focused: true).openingMediaPanel(), panel)
        XCTAssertEqual(docked.openingMediaPanel(), panel)
        // The tray counts as composing, or a comments sheet could unlock
        // its compact detent under it; rest is the only idle state.
        XCTAssertTrue(docked.isComposing)
        XCTAssertTrue(panel.isComposing)
        XCTAssertTrue(ComposerDockState(focused: true).isComposing)
        XCTAssertFalse(ComposerDockState().isComposing)
        // Mention and hashtag suggestions belong to typing, never stacked
        // above a tray or panel.
        XCTAssertTrue(ComposerDockState(focused: true).showsSuggestions)
        XCTAssertFalse(docked.showsSuggestions)
        XCTAssertFalse(panel.showsSuggestions)
    }

    func testInboxPullDepthGradesOneStage() {
        XCTAssertEqual(InboxPullStage.resolve(pull: 0, pullToSearch: true), .none)
        XCTAssertEqual(InboxPullStage.resolve(pull: 69, pullToSearch: true), .none)
        XCTAssertEqual(InboxPullStage.resolve(pull: 70, pullToSearch: true), .refresh)
        XCTAssertEqual(InboxPullStage.resolve(pull: 149, pullToSearch: true), .refresh)
        XCTAssertEqual(InboxPullStage.resolve(pull: 150, pullToSearch: true), .search)
        XCTAssertEqual(InboxPullStage.resolve(pull: 400, pullToSearch: true), .search)
        // Gestures setting off: no deep stage, a long pull still refreshes.
        XCTAssertEqual(InboxPullStage.resolve(pull: 400, pullToSearch: false), .refresh)
        XCTAssertNil(InboxPullStage.none.releaseTitle)
        XCTAssertNotNil(InboxPullStage.refresh.releaseTitle)
        XCTAssertNotNil(InboxPullStage.search.releaseTitle)
    }
}


/// Find 431: mid-stream safety policies. Pure state only; the server
/// enforcement (PATCH while live, sendChat modes, moderator routes) is
/// pinned in the server suite, and no simulator run is claimed here.
final class LiveSafetyPolicyTests: XCTestCase {
    private func stream(id: String = "live-1", title: String = "Old", mode: LiveChatMode = .slow,
                        context: LiveViewerContext? = nil, updatedAt: Date? = nil) -> LiveStream {
        LiveStream(id: id, host: LiveHost(actorId: "host-1", handle: "ana"), title: title,
                   status: .live, audience: "public", scheduledFor: nil, startedAt: nil,
                   endedAt: nil, viewerCount: 0, peakViewers: 0, chatMode: mode,
                   recordingURL: nil, replayReelId: nil, createdAt: nil, updatedAt: updatedAt,
                   viewerContext: context)
    }

    private func context(host: Bool = false, moderator: Bool = false,
                         muted: Bool = false, banned: Bool = false) -> LiveViewerContext {
        LiveViewerContext(isHost: host, isModerator: moderator, isMuted: muted, isBanned: banned)
    }

    func testPauseRemembersAndResumeRestoresTheInterruptedMode() {
        var control = LiveControlState(stream: stream(mode: .followers))
        XCTAssertTrue(control.confirm(stream(mode: .off)))
        XCTAssertEqual(control.stream.chatMode, .off)
        XCTAssertEqual(control.resumeMode, .followers,
                       "resuming must not silently reopen a followers-only room")
        XCTAssertTrue(control.confirm(stream(mode: .followers)))
        XCTAssertEqual(control.resumeMode, .open, "a later pause starts from the then-current mode")
        XCTAssertTrue(control.confirm(stream(mode: .off)))
        XCTAssertEqual(control.resumeMode, .followers)
    }

    func testOnlyTheSameStreamsConfirmedResponseIsAdopted() {
        var control = LiveControlState(stream: stream())
        XCTAssertFalse(control.confirm(stream(id: "live-2", title: "Other", mode: .off)))
        XCTAssertEqual(control.stream.title, "Old")
        XCTAssertEqual(control.stream.chatMode, .slow)
        XCTAssertTrue(control.confirm(stream(title: "Corrected", mode: .slow)))
        XCTAssertEqual(control.stream.title, "Corrected")
    }

    func testViewerPollAdoptsTitleAndPauseNotOnlyTheEnd() {
        let current = stream()
        let fresh = stream(title: "Corrected", mode: .off)
        XCTAssertEqual(LiveSafetyPolicy.adopted(fresh: fresh, current: current), fresh)
        XCTAssertEqual(LiveSafetyPolicy.adopted(fresh: stream(id: "live-2"), current: current), current)
    }

    func testTitleBoundsMatchTheServer() {
        XCTAssertNil(LiveSafetyPolicy.validatedTitle("   "))
        XCTAssertEqual(LiveSafetyPolicy.validatedTitle("  Hello  "), "Hello")
        XCTAssertNotNil(LiveSafetyPolicy.validatedTitle(String(repeating: "a", count: 140)))
        XCTAssertNil(LiveSafetyPolicy.validatedTitle(String(repeating: "a", count: 141)))
        XCTAssertEqual(LiveSafetyPolicy.modes, [.open, .slow, .followers, .off])
    }

    func testModeratorsDecodeTheServerShapeAndDropIdlessEntries() throws {
        let raw = #"{"moderators":[{"actorId":"a1","handle":"bea","displayName":"Bea","grantedBy":"host-1"},{"handle":"ghost"},{"actorId":"","handle":"empty"}]}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
        XCTAssertEqual(LivePayloadDecoder.moderators(from: value),
                       [LiveModerator(actorId: "a1", handle: "bea", displayName: "Bea")])
        XCTAssertTrue(LivePayloadDecoder.moderators(from: nil).isEmpty)
    }

    func testViewerContextDecodesFromGetStreamAndStaysAbsentInListShape() throws {
        // GET one stream (service getStream) carries the context;
        // list/PATCH/go-live DTOs omit it entirely.
        let full = #"{"id":"live-1","host":{"actorId":"host-1","handle":"ana"},"title":"T","status":"live","chatMode":"off","isHost":false,"isModerator":true,"isMuted":false,"isBanned":false}"#
        let decoded = LivePayloadDecoder.stream(
            from: try JSONDecoder().decode(JSONValue.self, from: Data(full.utf8)))
        XCTAssertEqual(decoded?.viewerContext, context(moderator: true))
        XCTAssertEqual(decoded?.isModerator, true)
        let bare = #"{"id":"live-1","host":{"actorId":"host-1","handle":"ana"},"title":"T","status":"live","chatMode":"off"}"#
        let listShape = LivePayloadDecoder.stream(
            from: try JSONDecoder().decode(JSONValue.self, from: Data(bare.utf8)))
        XCTAssertNil(listShape?.viewerContext, "absent is not an all-false role")
        XCTAssertEqual(listShape?.isModerator, false)
    }

    func testModeratorPostsDuringPauseAndMuteOrBanStillStops() {
        // Server sendChat order: ban, mute, then the off exemption.
        XCTAssertFalse(LiveSafetyPolicy.canComment(stream(mode: .off, context: context())))
        XCTAssertFalse(LiveSafetyPolicy.canComment(stream(mode: .off)), "no context, no exemption")
        XCTAssertTrue(LiveSafetyPolicy.canComment(stream(mode: .off, context: context(moderator: true))),
                      "the banner promise: moderators post during the pause")
        XCTAssertTrue(LiveSafetyPolicy.canComment(stream(mode: .off, context: context(host: true, moderator: true))))
        XCTAssertFalse(LiveSafetyPolicy.canComment(stream(mode: .off, context: context(moderator: true, muted: true))))
        XCTAssertFalse(LiveSafetyPolicy.canComment(stream(mode: .open, context: context(muted: true))))
        XCTAssertFalse(LiveSafetyPolicy.canComment(stream(mode: .open, context: context(moderator: true, banned: true))))
        XCTAssertTrue(LiveSafetyPolicy.canComment(stream(mode: .open, context: context())))
        XCTAssertTrue(LiveSafetyPolicy.canComment(stream(mode: .followers, context: context(moderator: true))))
    }

    func testOnlyHostOrModeratorModeratesAndBanRemovesIt() {
        XCTAssertFalse(LiveSafetyPolicy.canModerate(stream(context: context())))
        XCTAssertFalse(LiveSafetyPolicy.canModerate(stream()))
        XCTAssertTrue(LiveSafetyPolicy.canModerate(stream(context: context(moderator: true))))
        XCTAssertTrue(LiveSafetyPolicy.canModerate(stream(context: context(host: true, moderator: true))))
        XCTAssertTrue(LiveSafetyPolicy.canModerate(stream(context: context(moderator: true, muted: true))),
                      "requireHostOrMod does not check mutes")
        XCTAssertFalse(LiveSafetyPolicy.canModerate(stream(context: context(moderator: true, banned: true))))
    }

    func testHostPollReconcilesUnknownOutcomeAndStaleResponseIsRefused() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_015)
        // Resume PATCH landed, its answer was lost: the 15-second
        // poll adopts the server's open comments, no indefinite
        // paused banner over an open room.
        var control = LiveControlState(stream: stream(mode: .off, context: context(host: true, moderator: true), updatedAt: t0))
        XCTAssertTrue(control.confirm(stream(title: "New", mode: .open,
                                              context: context(host: true, moderator: true), updatedAt: t1)))
        XCTAssertEqual(control.stream.chatMode, .open)
        XCTAssertEqual(control.stream.title, "New")
        // A GET that raced that PATCH (older stamp) cannot undo it.
        XCTAssertFalse(control.confirm(stream(mode: .off, updatedAt: t0)))
        XCTAssertEqual(control.stream.chatMode, .open)
        // Equal stamps adopt, so reconciliation never wedges.
        XCTAssertTrue(control.confirm(stream(mode: .slow, updatedAt: t1)))
        XCTAssertEqual(control.stream.chatMode, .slow)
        XCTAssertTrue(control.stream.isHost, "a context-free PATCH shape keeps the known role")
        // Viewer adoption has the same stale guard.
        let current = stream(mode: .off, context: context(moderator: true), updatedAt: t1)
        XCTAssertEqual(LiveSafetyPolicy.adopted(fresh: stream(mode: .open, updatedAt: t0), current: current), current)
    }

    func testSafetyErrorCopyIsNotChatCopyAndUnknownIsUnknown() {
        XCTAssertEqual(LiveError.chatForbidden.nonChatUserFacingMessage(),
                       "You don't have permission to do that in this live.")
        XCTAssertFalse(LiveError.chatForbidden.outcomeUnknown)
        XCTAssertTrue(LiveError.underlying(.invalidResponse).outcomeUnknown)
        XCTAssertEqual(LiveError.underlying(.invalidResponse).nonChatUserFacingMessage(),
                       "Couldn't confirm that change. It may have taken effect.")
    }

    func testModeratorPathsEscapeBothIds() {
        XCTAssertEqual(LiveRepository.Paths.moderators("live-1"), "/v1/live/streams/live-1/moderators")
        XCTAssertEqual(LiveRepository.Paths.moderator("live-1", actorId: "a/b"),
                       "/v1/live/streams/live-1/moderators/a%2Fb")
    }
}
/// X find 467: errors beside the field, summary only on submit.
final class AudioRoomCreateValidationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func errors(title: String = "Friday room", description: String = "",
                        schedule: Bool = false, startsAt: Date? = nil) -> [AudioRoomCreateFieldError] {
        AudioRoomCreateValidation.errors(
            title: title, description: description, schedule: schedule,
            startsAt: startsAt ?? now.addingTimeInterval(3600), now: now)
    }

    func testValidFormHasNoErrors() {
        XCTAssertTrue(errors().isEmpty)
        XCTAssertTrue(errors(description: String(repeating: "a", count: AudioRoomLimits.maxDescriptionLength),
                             schedule: true).isEmpty)
        XCTAssertTrue(errors(title: String(repeating: "a", count: AudioRoomLimits.maxTitleLength)).isEmpty)
    }

    func testEmptyAndWhitespaceTitleIsAFieldErrorNotAGreyButton() {
        for title in ["", "   ", "\n\t"] {
            XCTAssertEqual(errors(title: title).map(\.code), ["audioRoom.title.required"])
        }
    }

    func testOverLongTextIsAnErrorNeverASilentTruncation() {
        let found = errors(title: String(repeating: "a", count: AudioRoomLimits.maxTitleLength + 1),
                           description: String(repeating: "b", count: AudioRoomLimits.maxDescriptionLength + 5))
        XCTAssertEqual(found.map(\.field), [.title, .description], "form order, for the summary")
        XCTAssertEqual(found.map(\.code), ["audioRoom.title.tooLong", "audioRoom.description.tooLong"])
        XCTAssertTrue(found[0].message.contains("\(AudioRoomLimits.maxTitleLength)"))
        XCTAssertTrue(found[0].message.contains("\(AudioRoomLimits.maxTitleLength + 1)"))
    }

    func testScheduledStartMustStillBeInTheFuture() {
        XCTAssertEqual(errors(schedule: true, startsAt: now).map(\.code), ["audioRoom.starts.inPast"])
        XCTAssertEqual(errors(schedule: true, startsAt: now.addingTimeInterval(-60)).map(\.field), [.starts])
        XCTAssertTrue(errors(schedule: false, startsAt: now.addingTimeInterval(-60)).isEmpty,
                      "an unscheduled room has no start to correct")
    }

    func testBlurChecksOneFieldOnly() {
        // A bad description does not surface while the title is the
        // field being left.
        XCTAssertNil(AudioRoomCreateValidation.error(
            for: .title, title: "Room",
            description: String(repeating: "b", count: 999),
            schedule: true, startsAt: now, now: now))
    }
}
