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

    func test_oneNotNowStopsEveryAutomaticOfferForGood() {
        // Find 468: no cool-down after which asking resumes, however
        // long ago the refusal was. Only the person returning to
        // Settings themselves reopens it.
        for age in [300.0, 8.0 * 86_400, 365.0 * 86_400] {
            let declined = PushPrePromptPolicy(
                launches: 99, dismissals: 1,
                lastDismissedAt: Date().addingTimeInterval(-age))
            XCTAssertFalse(declined.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true))
            XCTAssertFalse(declined.shouldOffer(moment: .activityViewed, status: .notDetermined, signedIn: true, flagEnabled: true))
            XCTAssertFalse(declined.allowsPrimer(status: .notDetermined, flagEnabled: true))
            XCTAssertTrue(declined.shouldOffer(moment: .settings, status: .notDetermined, signedIn: true, flagEnabled: true),
                          "the explicit Settings tap is always honoured")
        }
        let settings = PushPrePromptPolicy(launches: 99, dismissals: 1, lastDismissedAt: Date())
        XCTAssertFalse(settings.shouldOffer(moment: .settings, status: .denied, signedIn: true, flagEnabled: true),
                       "even Settings cannot re-ask a decided iOS prompt")
        XCTAssertFalse(settings.shouldOffer(moment: .settings, status: .notDetermined, signedIn: true, flagEnabled: false))
    }

    func test_primerOffersNothingWhenFlagOffDecidedOrDeclined() {
        // First Run (like onboarding) may offer the one-time iOS
        // prompt only on the policy's terms. Flag off offers nothing, ever.
        let fresh = PushPrePromptPolicy(launches: 1, dismissals: 0, lastDismissedAt: nil)
        XCTAssertFalse(fresh.allowsPrimer(status: .notDetermined, flagEnabled: false))
        XCTAssertTrue(fresh.allowsPrimer(status: .notDetermined, flagEnabled: true),
                      "a tap-through primer has no launch condition")
        for decided in [UNAuthorizationStatus.authorized, .denied, .provisional, .ephemeral] {
            XCTAssertFalse(fresh.allowsPrimer(status: decided, flagEnabled: true))
        }
        let declined = PushPrePromptPolicy(launches: 1, dismissals: 1,
                                           lastDismissedAt: Date().addingTimeInterval(-90 * 86_400))
        XCTAssertFalse(declined.allowsPrimer(status: .notDetermined, flagEnabled: true),
                       "a Not now months earlier is not re-asked by First Run")
    }

    func test_examplesAreRealCategoriesLabelledAsExamples() {
        XCTAssertFalse(PushPrePromptExample.all.isEmpty)
        for example in PushPrePromptExample.all {
            XCTAssertTrue(PushCategoryKey.allCases.contains(example.category))
            XCTAssertEqual(example.title, example.category.title)
            XCTAssertEqual(example.detail, example.category.detail)
            XCTAssertTrue(example.accessibilityLabel.hasPrefix("Example. "),
                          "VoiceOver reads it as an example, not a notification")
        }
        XCTAssertEqual(Set(PushPrePromptExample.all.map(\.id)).count,
                       PushPrePromptExample.all.count)
    }

    func test_firstRunDismissalIncrementsTheSameBackOffThePolicyReads() {
        let suite = "firstrun-push-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let previous = PushNotificationController.current
        defer { PushNotificationController.current = previous }
        let controller = PushNotificationController(client: GreenfieldClient(baseURL: nil), defaults: defaults)
        XCTAssertEqual(controller.policy.dismissals, 0)
        XCTAssertTrue(controller.policy.allowsPrimer(status: .notDetermined, flagEnabled: true))
        // The exact call First Run's "Another time" makes.
        controller.dismissPrePrompt()
        XCTAssertEqual(controller.policy.dismissals, 1)
        XCTAssertNotNil(controller.policy.lastDismissedAt)
        XCTAssertFalse(controller.policy.allowsPrimer(status: .notDetermined, flagEnabled: true),
                       "the refusal starts from the First Run dismissal")
        XCTAssertFalse(controller.policy.shouldOffer(moment: .messageSent, status: .notDetermined, signedIn: true, flagEnabled: true),
                       "and the soft pre-prompt reads the same refusal")
        controller.dismissPrePrompt()
        XCTAssertEqual(controller.policy.dismissals, 2)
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

/// Holds one scripted request in flight until the test opens it, so
/// flush ownership across an account bind is exercised deterministically.
@MainActor
private final class DurableSaveGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false

    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
final class NotificationDurableSaveTests: XCTestCase {
    private func push(version: Int, likes: Bool = true, comments: Bool = true, timezone: String = "Europe/London", quietStart: String = "22:00", quietEnd: String = "07:00") -> JSONValue {
        .object([
            "enabled": .bool(true),
            "categories": .object(["likes": .bool(likes), "comments": .bool(comments)]),
            "quietHours": .object(["enabled": .bool(true), "start": .string(quietStart), "end": .string(quietEnd), "timezone": .string(timezone)]),
            "version": .number(Double(version)), "updatedAt": .string("2026-12-11T00:00:00Z"),
        ])
    }

    private func digests(version: Int, weekly: Bool = false, morning: Bool = false, timeZone: String = "Europe/London") -> JSONValue {
        .object([
            "preferences": .object([:]), "version": .number(Double(version)),
            "digests": .object([
                "deliveryEmail": .null, "emailVerified": .bool(false),
                "weeklyEnabled": .bool(weekly), "morningEnabled": .bool(morning),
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


    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("scripted request never arrived")
    }

    func testQuietHoursConflictReappliesOnlyTheChangedSubkey() async {
        let script = SettingsScript()
        let model = PushPreferencesModel()
        model.defaults = UserDefaults(suiteName: "durable-\(UUID().uuidString)")!
        script.handler = { [self] _, _ in push(version: 1) }
        await model.load(transport: script.transport, accountID: "a")
        // This iPhone changes only the end; another device has already
        // moved the start to 23:00, so the first PATCH 409s.
        model.patch(PushPreferencesModel.quietHoursPatch(end: "08:00"), transport: script.transport, accountID: "a")
        var patchCount = 0
        script.handler = { [self] method, _ in
            if method == "GET" { return push(version: 2, quietStart: "23:00") }
            patchCount += 1
            if patchCount == 1 { throw APIError.rejected(409, "CONFLICT") }
            return push(version: 3, quietStart: "23:00", quietEnd: "08:00")
        }
        await model.flushNow()
        XCTAssertEqual(script.lastPatch?.objectBody?["quietHours"], .object(["end": .string("08:00")]),
                       "the re-apply names only the changed subkey, never a stale enabled/start/end snapshot")
        XCTAssertEqual(script.lastPatch?.objectBody?["expectedVersion"], .number(2))
        XCTAssertEqual(model.preferences?.quietHours.start, "23:00", "the other device's start survives")
        XCTAssertEqual(model.preferences?.quietHours.end, "08:00")
        XCTAssertEqual(PushPreferencesModel.quietHoursPatch(enabled: false),
                       ["quietHours": .object(["enabled": .bool(false)])])
        XCTAssertEqual(PushPreferencesModel.quietHoursPatch(start: "21:30"),
                       ["quietHours": .object(["start": .string("21:30")])])
    }

    func testCategoriesPatchSuccessNeverMovesConfirmedStateBackwards() async {
        let script = SettingsScript()
        let model = NotificationPreferencesModel()
        script.handler = { _, _ in
            .object(["likeEnabled": .bool(true), "commentEnabled": .bool(false), "version": .number(2)])
        }
        await model.load(transport: script.transport, accountID: "a")
        model.set(["likeEnabled": .bool(false)], transport: script.transport, accountID: "a")
        // An answer older than the confirmed state, as if a fresher
        // load landed while the PATCH was in flight.
        script.handler = { _, _ in
            .object(["likeEnabled": .bool(false), "commentEnabled": .bool(true), "version": .number(1)])
        }
        await model.flushNow()
        XCTAssertEqual(model.values["version"], .number(2))
        XCTAssertFalse(model.bool("commentEnabled"), "the fresher confirmed state is kept")
        XCTAssertFalse(model.unsynced)
    }

    func testPushFlushOwnershipSurvivesPreviousAccountLateReturn() async {
        let model = PushPreferencesModel()
        model.defaults = UserDefaults(suiteName: "durable-\(UUID().uuidString)")!
        let gateA = DurableSaveGate()
        let gateB = DurableSaveGate()
        var getResponse = push(version: 1)
        var patchCount = 0
        let transport: SettingsTransport = { method, _, _ in
            if method == "GET" { return getResponse }
            patchCount += 1
            switch patchCount {
            case 1: await gateA.wait(); return self.push(version: 2, likes: false)
            case 2: await gateB.wait(); return self.push(version: 6, comments: false)
            default: return self.push(version: 7, likes: false, comments: false)
            }
        }
        await model.load(transport: transport, accountID: "a")
        model.patch(["categories": .object(["likes": .bool(false)])], transport: transport, accountID: "a")
        let flushA = Task { await model.flushNow() }
        await waitUntil { patchCount == 1 }
        getResponse = push(version: 5)
        await model.load(transport: transport, accountID: "b")
        model.patch(["categories": .object(["comments": .bool(false)])], transport: transport, accountID: "b")
        let flushB = Task { await model.flushNow() }
        await waitUntil { patchCount == 2 }
        gateA.open()
        await flushA.value
        // A's late return must not clear B's flush ownership: a further
        // change queues behind B's in-flight PATCH instead of starting
        // a second, concurrent flush.
        model.patch(["categories": .object(["likes": .bool(false)])], transport: transport, accountID: "b")
        await model.flushNow()
        XCTAssertEqual(patchCount, 2, "no concurrent flush while account B's PATCH is in flight")
        gateB.open()
        await flushB.value
        XCTAssertEqual(patchCount, 3, "B's own flush sends the queued change")
        XCTAssertFalse(model.unsynced)
        XCTAssertEqual(model.preferences?.version, 7)
        XCTAssertEqual(model.preferences?.categories["likes"], false)
        XCTAssertEqual(model.preferences?.categories["comments"], false)
    }

    func testCategoriesFlushOwnershipSurvivesPreviousAccountLateReturn() async {
        let model = NotificationPreferencesModel()
        let gateA = DurableSaveGate()
        let gateB = DurableSaveGate()
        func values(_ version: Int, like: Bool = true, comment: Bool = true) -> JSONValue {
            .object(["likeEnabled": .bool(like), "commentEnabled": .bool(comment), "version": .number(Double(version))])
        }
        var getResponse = values(1)
        var patchCount = 0
        let transport: SettingsTransport = { method, _, _ in
            if method == "GET" { return getResponse }
            patchCount += 1
            switch patchCount {
            case 1: await gateA.wait(); return values(2, like: false)
            case 2: await gateB.wait(); return values(6, comment: false)
            default: return values(7, like: false, comment: false)
            }
        }
        await model.load(transport: transport, accountID: "a")
        model.set(["likeEnabled": .bool(false)], transport: transport, accountID: "a")
        let flushA = Task { await model.flushNow() }
        await waitUntil { patchCount == 1 }
        getResponse = values(5)
        await model.load(transport: transport, accountID: "b")
        model.set(["commentEnabled": .bool(false)], transport: transport, accountID: "b")
        let flushB = Task { await model.flushNow() }
        await waitUntil { patchCount == 2 }
        gateA.open()
        await flushA.value
        model.set(["likeEnabled": .bool(false)], transport: transport, accountID: "b")
        await model.flushNow()
        XCTAssertEqual(patchCount, 2, "no concurrent flush while account B's PATCH is in flight")
        gateB.open()
        await flushB.value
        XCTAssertEqual(patchCount, 3, "B's own flush sends the queued change")
        XCTAssertFalse(model.unsynced)
        XCTAssertEqual(model.values["version"], .number(7))
        XCTAssertFalse(model.bool("likeEnabled"))
        XCTAssertFalse(model.bool("commentEnabled"))
    }

    func testDigestsFlushOwnershipSurvivesPreviousAccountLateReturn() async {
        let model = DigestsSettingsModel()
        let gateA = DurableSaveGate()
        let gateB = DurableSaveGate()
        var getResponse = digests(version: 1)
        var patchCount = 0
        let transport: SettingsTransport = { method, _, _ in
            if method == "GET" { return getResponse }
            patchCount += 1
            switch patchCount {
            case 1: await gateA.wait(); return self.digests(version: 2, weekly: true)
            case 2: await gateB.wait(); return self.digests(version: 6, weekly: true)
            default: return self.digests(version: 7, weekly: true, morning: true)
            }
        }
        await model.load(transport: transport, accountID: "a")
        model.set(["digests.weekly": .bool(true)], transport: transport, accountID: "a")
        let flushA = Task { await model.flushNow() }
        await waitUntil { patchCount == 1 }
        getResponse = digests(version: 5)
        await model.load(transport: transport, accountID: "b")
        model.set(["digests.weekly": .bool(true)], transport: transport, accountID: "b")
        let flushB = Task { await model.flushNow() }
        await waitUntil { patchCount == 2 }
        gateA.open()
        await flushA.value
        model.set(["digests.morning": .bool(true)], transport: transport, accountID: "b")
        await model.flushNow()
        XCTAssertEqual(patchCount, 2, "no concurrent flush while account B's PATCH is in flight")
        gateB.open()
        await flushB.value
        XCTAssertEqual(patchCount, 3, "B's own flush sends the queued change")
        XCTAssertFalse(model.unsynced)
        XCTAssertTrue(model.weekly)
        XCTAssertTrue(model.morning)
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

/// Foreground push in the island (2026-12-16): the notification's own
/// copy, never re-expanded, and nothing while locked, quiet, or in
/// the chat it names.
@MainActor
final class ForegroundIslandNotificationTests: XCTestCase {
    private func compose(title: String = "Ada", body: String = "hello",
                         payload: PushPayload, gate: Bool = true, quiet: Bool = false,
                         open: String? = nil) -> ForegroundIslandNotification? {
        ForegroundNotificationPolicy.compose(
            title: title, body: body, identifier: "req-1", payload: payload,
            gateReady: gate, quiet: quiet, openConversationID: open)
    }

    func testServerCopyIsExactAndChatCoalescesWithRealtime() {
        let payload = PushPayload(userInfo: ["modula": [
            "category": "messages", "conversationId": "c1", "messageId": "m1",
            "deepLink": "modula://messages/c1"]])
        let note = compose(payload: payload)
        XCTAssertEqual(note?.title, "Ada")
        XCTAssertEqual(note?.body, "hello")
        XCTAssertEqual(note?.dedupeKey, "chat.c1")
        XCTAssertEqual(note?.eventID, "m1")
    }

    func testLockedQuietAndOpenChatShowNothing() {
        let payload = PushPayload(userInfo: ["modula": ["conversationId": "c1"]])
        XCTAssertNil(compose(payload: payload, gate: false))
        XCTAssertNil(compose(payload: payload, quiet: true))
        XCTAssertNil(compose(payload: payload, open: "c1"))
        XCTAssertNotNil(compose(payload: payload, open: "other"))
    }

    func testLocalReminderWithoutPayloadKeepsItsWords() {
        let note = compose(title: "Finish your draft", body: "Your draft is waiting in Drafts.",
                           payload: PushPayload(userInfo: [:]))
        XCTAssertEqual(note?.title, "Finish your draft")
        XCTAssertEqual(note?.dedupeKey, "push.req-1")
        XCTAssertNil(compose(title: " ", body: "", payload: PushPayload(userInfo: [:])))
    }

    func testActivityPushNamesItsCategory() {
        let payload = PushPayload(userInfo: ["modula": [
            "category": "likes", "notificationId": "n1"]])
        XCTAssertEqual(compose(payload: payload)?.symbol, PushCategoryKey.likes.symbol)
        XCTAssertEqual(compose(payload: payload)?.dedupeKey, "push.n1")
    }
}
