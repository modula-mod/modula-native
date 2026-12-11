import Foundation
import XCTest
import UserNotifications
@testable import Modula

@MainActor
final class PushNotificationTests: XCTestCase {
    func test_hexEncodesDeviceToken() {
        XCTAssertTrue(PushAPI.hexToken(Data([0x00, 0xab, 0xff, 0x10])) == "00abff10")
    }

    func test_neverOffersWithoutFlagSignInOrWhenDecided() {
        let policy = PushPrePromptPolicy(launches: 5, dismissals: 0, lastDismissedAt: nil)
        XCTAssertFalse(policy.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: false))
        XCTAssertFalse(policy.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: false, flagEnabled: true))
        XCTAssertFalse(policy.shouldOffer(moment: .messageSent, status: .authorized, signedIn: true, flagEnabled: true))
        XCTAssertFalse(policy.shouldOffer(moment: .messageSent, status: .denied, signedIn: true, flagEnabled: true))
        XCTAssertTrue(policy.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true))
    }

    func test_activityMomentWaitsForSecondLaunch() {
        let first = PushPrePromptPolicy(launches: 1, dismissals: 0, lastDismissedAt: nil)
        XCTAssertFalse(first.shouldOffer(moment: .activityViewed, status: .notDetermined, signedIn: true, flagEnabled: true))
        let second = PushPrePromptPolicy(launches: 2, dismissals: 0, lastDismissedAt: nil)
        XCTAssertTrue(second.shouldOffer(moment: .activityViewed, status: .notDetermined, signedIn: true, flagEnabled: true))
    }

    func test_coolDownGrowsAndCapsAfterDismissals() {
        let now = Date()
        let recent = PushPrePromptPolicy(launches: 9, dismissals: 1, lastDismissedAt: now.addingTimeInterval(-3 * 86_400))
        XCTAssertFalse(recent.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true, now: now))
        let later = PushPrePromptPolicy(launches: 9, dismissals: 1, lastDismissedAt: now.addingTimeInterval(-8 * 86_400))
        XCTAssertTrue(later.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true, now: now))
        let twice = PushPrePromptPolicy(launches: 9, dismissals: 2, lastDismissedAt: now.addingTimeInterval(-8 * 86_400))
        XCTAssertFalse(twice.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true, now: now))
        let capped = PushPrePromptPolicy(launches: 9, dismissals: 3, lastDismissedAt: now.addingTimeInterval(-90 * 86_400))
        XCTAssertFalse(capped.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true, now: now))
        XCTAssertTrue(capped.shouldOffer(moment: .settings, status: .notDetermined, signedIn: true, flagEnabled: true, now: now))
    }

    func test_parsesPayloadAndDeepLinksIntoCanonicalRoutes() {
        let payload = PushPayload(userInfo: ["modula": ["deliveryId": "d1", "category": "comments", "deepLink": "modula://post/p1/comments", "resourceType": "post", "resourceId": "p1"]])
        XCTAssertTrue(payload.route == .post("p1", .comments))
        XCTAssertTrue(PushPayload(userInfo: ["modula": ["deepLink": "modula://activity/requests"]]).route == .activity(.requests))
        XCTAssertTrue(PushPayload(userInfo: ["modula": ["deepLink": "modula://messages/c1"]]).route == .messages(.conversation("c1")))
        XCTAssertTrue(PushPayload(userInfo: ["modula": ["deepLink": "modula://profile/alice"]]).route == .profile("alice", .overview))
        XCTAssertTrue(PushPayload(userInfo: ["modula": ["deepLink": "https://evil.example/post/1"]]).route == nil)
        XCTAssertTrue(PushPayload(userInfo: [:]).route == nil)
    }

    func test_mapsActionsToRealGreenfieldRoutes() {
        let post = PushPayload(userInfo: ["modula": ["category": "comments", "resourceType": "post", "resourceId": "p1"]])
        XCTAssertTrue(PushNotificationAction.like.request(for: post)?.path == "/v1/posts/p1/like")
        let reply = PushNotificationAction.reply("  nice  ").request(for: post)
        XCTAssertTrue(reply?.path == "/v1/posts/p1/comments")
        XCTAssertTrue(reply?.body == .object(["text": .string("nice")]))
        XCTAssertTrue(PushNotificationAction.reply("   ").request(for: post) == nil)
        let message = PushPayload(userInfo: ["modula": ["category": "messages", "conversationId": "c1"]])
        XCTAssertTrue(PushNotificationAction.reply("hi").request(for: message)?.path == "/v1/conversations/c1/messages")
        let request = PushPayload(userInfo: ["modula": ["category": "follows", "followRequestId": "r1"]])
        XCTAssertTrue(PushNotificationAction.accept.request(for: request)?.path == "/v1/follow-requests/r1/accept")
        XCTAssertTrue(PushNotificationAction.open.request(for: post) == nil)
        XCTAssertTrue(PushNotificationAction(identifier: PushNotificationCategories.replyAction, text: "x") == .reply("x"))
        XCTAssertTrue(PushNotificationAction(identifier: UNNotificationDefaultActionIdentifier, text: nil) == .open)
    }

    func test_registersCategoriesMatchingTheWorker() throws {
        let ids = Set(PushNotificationCategories.all().map(\.identifier))
        XCTAssertTrue(ids == ["MODULA_COMMENT", "MODULA_MESSAGE", "MODULA_FOLLOW_REQUEST", "MODULA_GUBIC_INVITE"])
        let message = try XCTUnwrap(PushNotificationCategories.all().first { $0.identifier == "MODULA_MESSAGE" })
        let actions = Set(message.actions.map(\.identifier))
        XCTAssertTrue(actions.contains(PushNotificationCategories.replyAction))
        XCTAssertTrue(actions.contains(PushNotificationCategories.markReadAction))
    }

    func test_messageMarkReadAndIdempotentReply() {
        UserDefaults.standard.removeObject(forKey: MessagingV3FlagStore.key)
        let payload = PushPayload(userInfo: ["modula": [
            "category": "messages",
            "conversationId": "c1",
            "messageId": "m1",
            "messageType": "text"
        ]])
        XCTAssertEqual(payload.messageId, "m1")
        XCTAssertEqual(payload.messageType, "text")
        XCTAssertTrue(PushNotificationAction(identifier: PushNotificationCategories.markReadAction, text: nil) == .markRead)
        let mark = PushNotificationAction.markRead.request(for: payload)
        XCTAssertEqual(mark?.method, "POST")
        XCTAssertEqual(mark?.path, "/v1/conversations/c1/read")
        let reply = PushNotificationAction.reply("hi").request(for: payload)
        XCTAssertEqual(reply?.path, "/v1/conversations/c1/messages")
        XCTAssertEqual(reply?.body, .object(["text": .string("hi")]))
        var caps = MessagingBackendCapabilities.production
        caps.idempotentSend = true
        MessagingV3FlagStore.save(caps)
        let idempotent = PushNotificationAction.reply("hi").request(for: payload)
        XCTAssertEqual(idempotent?.body?["text"], .string("hi"))
        XCTAssertEqual(idempotent?.body?["clientMessageId"]?.string?.count, 36)
        UserDefaults.standard.removeObject(forKey: MessagingV3FlagStore.key)
    }

    func test_decodesServerPreferences() throws {
        let json = #"{"enabled":true,"categories":{"likes":false,"molibooCare":true},"quietHours":{"enabled":true,"start":"22:00","end":"07:00","timezone":"Europe/London"},"version":3,"updatedAt":"2026-11-01T00:00:00Z"}"#
        let prefs = try JSONDecoder().decode(PushPreferences.self, from: Data(json.utf8))
        XCTAssertTrue(prefs.categories["likes"] == false)
        XCTAssertTrue(prefs.quietHours.timezone == "Europe/London")
        XCTAssertTrue(prefs.version == 3)
        XCTAssertEqual(prefs.updatedAt, "2026-11-01T00:00:00Z")
    }
}

// MARK: - Audit S03/S04: durable notification saves, quiet-hours zone

@MainActor
private final class SettingsScript {
    var requests: [(method: String, body: JSONValue?)] = []
    var handler: @MainActor (String, JSONValue?) throws -> JSONValue = { _, _ in throw APIError.invalidResponse }
    var transport: SettingsTransport {
        { [weak self] method, _, body in
            guard let self else { throw APIError.invalidResponse }
            self.requests.append((method, body))
            return try self.handler(method, body)
        }
    }
    var patches: [JSONValue?] { requests.filter { $0.method == "PATCH" }.map(\.body) }
    var lastPatch: JSONValue? { patches.last ?? nil }
}

@MainActor
final class NotificationDurableSaveTests: XCTestCase {
    private func push(version: Int, likes: Bool = true, comments: Bool = true, timezone: String = "Europe/London") -> JSONValue {
        .object([
            "enabled": .bool(true),
            "categories": .object(["likes": .bool(likes), "comments": .bool(comments)]),
            "quietHours": .object(["enabled": .bool(true), "start": .string("22:00"), "end": .string("07:00"), "timezone": .string(timezone)]),
            "version": .number(Double(version)), "updatedAt": .string("2026-12-11T00:00:00Z"),
        ])
    }

    private func digests(version: Int, weekly: Bool = false, timeZone: String = "Europe/London") -> JSONValue {
        .object([
            "preferences": .object([:]), "version": .number(Double(version)),
            "digests": .object([
                "deliveryEmail": .null, "emailVerified": .bool(false),
                "weeklyEnabled": .bool(weekly), "morningEnabled": .bool(false),
                "timeZone": .string(timeZone),
                "schedule": .object(["morning": .string("Daily"), "weekly": .string("Mondays")]),
                "recent": .array([]),
            ]),
        ])
    }

    func testRefreshAndFailureKeepPendingPushChangeUnsynced() async {
        let script = SettingsScript()
        let model = PushPreferencesModel()
        model.defaults = UserDefaults(suiteName: "durable-\(UUID().uuidString)")!
        script.handler = { [self] _, _ in push(version: 1) }
        await model.load(transport: script.transport, accountID: "a")
        model.patch(["categories": .object(["likes": .bool(false)])], transport: script.transport, accountID: "a")
        XCTAssertEqual(model.preferences?.categories["likes"], false)
        // Refresh answers with the pre-change state and the sync fails:
        // the intent stays on screen, named unsynced, never discarded.
        script.handler = { [self] method, _ in
            if method == "PATCH" { throw APIError.invalidResponse }
            return push(version: 1)
        }
        await model.load(transport: script.transport, accountID: "a")
        XCTAssertEqual(model.preferences?.categories["likes"], false)
        XCTAssertTrue(model.unsynced)
        XCTAssertNotNil(model.error)
        script.handler = { [self] _, _ in push(version: 2, likes: false) }
        await model.flushNow()
        XCTAssertFalse(model.unsynced)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.preferences?.version, 2)
    }

    func testPushConflictRefetchesAndReappliesOnlyNamedKeys() async {
        let script = SettingsScript()
        let model = PushPreferencesModel()
        model.defaults = UserDefaults(suiteName: "durable-\(UUID().uuidString)")!
        script.handler = { [self] _, _ in push(version: 1) }
        await model.load(transport: script.transport, accountID: "a")
        model.patch(["categories": .object(["likes": .bool(false)])], transport: script.transport, accountID: "a")
        var patchCount = 0
        script.handler = { [self] method, _ in
            if method == "GET" { return push(version: 2, comments: false) }
            patchCount += 1
            if patchCount == 1 { throw APIError.rejected(409, "CONFLICT") }
            return push(version: 3, likes: false, comments: false)
        }
        await model.flushNow()
        XCTAssertEqual(model.preferences?.categories["likes"], false, "the member's change survives the 409")
        XCTAssertEqual(model.preferences?.categories["comments"], false, "the other device's change is kept too")
        XCTAssertFalse(model.unsynced)
        XCTAssertEqual(script.lastPatch?.objectBody?["expectedVersion"], .number(2))
        XCTAssertEqual(script.lastPatch?.objectBody?["categories"], .object(["likes": .bool(false)]))
    }

    func testPreviousAccountStateAndIntentNeverCarryOver() async {
        let script = SettingsScript()
        let model = PushPreferencesModel()
        model.defaults = UserDefaults(suiteName: "durable-\(UUID().uuidString)")!
        script.handler = { [self] _, _ in push(version: 1) }
        await model.load(transport: script.transport, accountID: "a")
        model.patch(["categories": .object(["likes": .bool(false)])], transport: script.transport, accountID: "a")
        script.handler = { [self] _, _ in push(version: 5, timezone: "UTC") }
        await model.load(transport: script.transport, accountID: "b")
        XCTAssertEqual(model.preferences?.version, 5)
        XCTAssertEqual(model.preferences?.categories["likes"], true)
        XCTAssertFalse(model.unsynced)
        XCTAssertTrue(script.patches.isEmpty, "account A's pending change is never sent as B")
    }

    func testCategoriesFailedFirstLoadIsNotEditableAndFailureKeepsIntent() async {
        let script = SettingsScript()
        let model = NotificationPreferencesModel()
        script.handler = { _, _ in throw APIError.invalidResponse }
        await model.load(transport: script.transport, accountID: "a")
        XCTAssertFalse(model.loaded, "no editable defaults after a failed load")
        model.set(["likeEnabled": .bool(false)], transport: script.transport, accountID: "a")
        XCTAssertFalse(model.unsynced)
        script.handler = { method, _ in
            if method == "PATCH" { throw APIError.invalidResponse }
            return .object(["likeEnabled": .bool(true), "version": .number(1)])
        }
        await model.load(transport: script.transport, accountID: "a")
        model.set(["likeEnabled": .bool(false)], transport: script.transport, accountID: "a")
        await model.flushNow()
        XCTAssertFalse(model.bool("likeEnabled"))
        XCTAssertTrue(model.unsynced)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(script.lastPatch?.objectBody?["expectedVersion"], .number(1))
    }

    func testDigestsFailureIsVisibleNotSilentAndToggleSendsNoTimeZone() async {
        let script = SettingsScript()
        let model = DigestsSettingsModel()
        script.handler = { [self] _, _ in digests(version: 1) }
        await model.load(transport: script.transport, accountID: "a")
        model.set(["digests.weekly": .bool(true)], transport: script.transport, accountID: "a")
        script.handler = { _, _ in throw APIError.invalidResponse }
        await model.flushNow()
        XCTAssertTrue(model.weekly, "the choice is kept, not silently reverted")
        XCTAssertTrue(model.unsynced)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(script.lastPatch, .object(["preferences": .object(["digests.weekly": .bool(true)])]),
                       "only the named key; no device time-zone restamp")
        script.handler = { [self] _, _ in digests(version: 9, weekly: false, timeZone: "UTC") }
        await model.load(transport: script.transport, accountID: "b")
        XCTAssertFalse(model.weekly)
        XCTAssertEqual(model.timeZone, "UTC")
        XCTAssertFalse(model.unsynced)
    }

    func testPatchMergeKeepsSiblingKeysAndNewerWins() {
        let merged = SettingsPatch.merging(
            ["categories": .object(["likes": .bool(false), "comments": .bool(false)]), "enabled": .bool(true)],
            ["categories": .object(["likes": .bool(true)])]
        )
        XCTAssertEqual(merged["categories"], .object(["likes": .bool(true), "comments": .bool(false)]))
        XCTAssertEqual(merged["enabled"], .bool(true))
    }

    func testQuietHoursMirrorEvaluatesInSavedZoneAcrossDST() {
        let suite = "quiet-zone-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        QuietHoursWindow.mirror(
            PushPreferences.QuietHours(enabled: true, start: "22:00", end: "07:00", timezone: "America/New_York"),
            defaults: defaults
        )
        let window = QuietHoursWindow.stored(defaults)
        XCTAssertEqual(window.timezoneIdentifier, "America/New_York")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int) -> Date {
            utc.date(from: DateComponents(year: y, month: mo, day: d, hour: h))!
        }
        XCTAssertTrue(window.contains(at(2026, 1, 2, 4)), "23:00 in New York in winter, whatever this iPhone's zone")
        XCTAssertFalse(window.contains(at(2026, 1, 2, 12)), "07:00 in New York: window over")
        XCTAssertTrue(window.contains(at(2026, 7, 2, 3)), "23:00 in New York under DST")
        XCTAssertFalse(window.contains(at(2026, 7, 2, 4 + 7)), "07:00 in New York under DST")
    }
}

private extension JSONValue {
    var objectBody: [String: JSONValue]? {
        if case .object(let object) = self { return object }
        return nil
    }
}
