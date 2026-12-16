import XCTest
@testable import Modula

final class AuthErrorMappingTests: XCTestCase {
    func testInvalidCredentialsMapsToFriendlyCopy() {
        let error = APIError.rejected(401, "INVALID_CREDENTIALS")
        XCTAssertEqual(error.userFacingMessage, "Email or password is incorrect.")
        XCTAssertTrue(error.diagnosticDescription.contains("INVALID_CREDENTIALS"))
        XCTAssertNotEqual(error.userFacingMessage, error.diagnosticDescription)
    }

    func testUnauthenticatedMapsToSignInCopy() {
        XCTAssertEqual(APIError.rejected(401, "UNAUTHENTICATED").userFacingMessage, "Sign in to modula to continue.")
    }
}

@MainActor
final class ShellChromePolicyN3ATests: XCTestCase {
    func testActivityKeepsTabBarWithoutDuplicateRail() {
        let policy = ShellChromePolicy.policy(for: .activity(.all))
        XCTAssertTrue(policy.bottomBarVisible)
        XCTAssertFalse(policy.contextRailVisible)
        XCTAssertFalse(policy.shellAccessoryVisible)
    }

    func testAuthHidesRootChrome() {
        for route in [AppRoute.auth(.login), .auth(.forgotPassword), .auth(.register)] {
            let policy = ShellChromePolicy.policy(for: route)
            XCTAssertFalse(policy.bottomBarVisible, RouteSerializer.serialize(route))
            XCTAssertFalse(policy.contextRailVisible, RouteSerializer.serialize(route))
            XCTAssertFalse(policy.shellAccessoryVisible, RouteSerializer.serialize(route))
        }
    }

    func testAccountSettingsHidesRootChrome() {
        let policy = ShellChromePolicy.policy(for: .settings(.account(.root)))
        XCTAssertFalse(policy.bottomBarVisible)
        XCTAssertFalse(policy.contextRailVisible)
        XCTAssertFalse(policy.shellAccessoryVisible)
    }

    func testGeneralSettingsHidesTabBarWithoutAccessoryTools() {
        let policy = ShellChromePolicy.policy(for: .settings(.appearance(.root)))
        XCTAssertFalse(policy.bottomBarVisible)
        XCTAssertFalse(policy.contextRailVisible)
        XCTAssertFalse(policy.shellAccessoryVisible)
    }

    func testAuthReturnRouteRoundTrip() {
        let coordinator = NavigationCoordinator()
        coordinator.select(.activity)
        coordinator.requestAuthentication(returningTo: .activity(.mentions))
        XCTAssertEqual(coordinator.pendingReturnRoute, .activity(.mentions))
        XCTAssertEqual(coordinator.currentRoute, .auth(.login))
        coordinator.completeAuthenticationReturn()
        XCTAssertNil(coordinator.pendingReturnRoute)
        XCTAssertEqual(coordinator.currentRoute, .activity(.mentions))
    }
}

final class ActivityPayloadDecoderTests: XCTestCase {
    func testDecodesDemoActivityShape() {
        let payload: JSONValue = .array([
            .object([
                "id": .string("activity-1"),
                "group": .string("today"),
                "type": .string("like"),
                "actor": .object([
                    "id": .string("profile-gaia"),
                    "handle": .string("gaia.modula"),
                    "displayName": .string("Gaia")
                ]),
                "description": .string("liked your post"),
                "timestamp": .string("2026-07-26T21:38:51.715Z"),
                "preview": .string("Phase 1 goal")
            ]),
            .object([
                "id": .string("activity-4"),
                "group": .string("earlier"),
                "type": .string("mention"),
                "actor": .object([
                    "id": .string("profile-sophia"),
                    "displayName": .string("Sophia")
                ]),
                "description": .string("mentioned you"),
                "timestamp": .string("2026-07-25T10:00:00.000Z"),
                "preview": .string("hello @you")
            ])
        ])
        let page = ActivityPayloadDecoder.page(from: payload)
        XCTAssertEqual(page.events.count, 2)
        XCTAssertEqual(page.events[0].kind, .like)
        XCTAssertEqual(page.events[1].kind, .mention)
        XCTAssertEqual(page.events[0].preview?.text, "Phase 1 goal")
        XCTAssertEqual(page.events[0].actor?.displayName, "Gaia")
    }

    func testDecodesPaginatedEnvelopeWithCursor() {
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "id": .string("n1"),
                    "type": .string("follow_request"),
                    "isRead": .bool(false),
                    "createdAt": .string("2026-09-15T12:00:00.000Z"),
                    "from": .object(["id": .string("u1"), "displayName": .string("Mia")])
                ])
            ]),
            "nextCursor": .string("cursor-2"),
            "unreadCount": .number(3)
        ])
        let page = ActivityPayloadDecoder.page(from: payload, defaultKindHint: .followRequest)
        XCTAssertEqual(page.events.count, 1)
        XCTAssertEqual(page.events[0].kind, .followRequest)
        XCTAssertEqual(page.nextCursor, "cursor-2")
        XCTAssertEqual(page.unreadCount, 3)
        XCTAssertFalse(page.events[0].isRead)
        XCTAssertEqual(page.events[0].destination, .activityRequests)
    }

    func testMalformedItemsAreSkipped() {
        let payload: JSONValue = .array([
            .object(["type": .string("like")]),
            .object(["id": .string("ok"), "type": .string("comment"), "description": .string("commented")])
        ])
        let page = ActivityPayloadDecoder.page(from: payload)
        XCTAssertEqual(page.events.map(\.id), ["ok"])
    }

    func testDeterministicSummaryCategories() {
        let events = [
            ActivityEvent(
                id: "1", kind: .mention, actor: ActivityActor(id: "a", handle: nil, displayName: "Sophia", avatarURL: nil),
                actors: [], createdAt: Date(), isRead: false, subject: nil,
                preview: ActivityPreview(text: "Phase 1 goal", thumbnailURL: nil),
                destination: .none, descriptionText: "mentioned you", groupHint: "today", requestID: nil
            ),
            ActivityEvent(
                id: "2", kind: .like, actor: ActivityActor(id: "b", handle: nil, displayName: "Marcus", avatarURL: nil),
                actors: [], createdAt: Date(), isRead: true, subject: nil, preview: nil,
                destination: .none, descriptionText: "liked your post", groupHint: "today", requestID: nil
            ),
            ActivityEvent(
                id: "3", kind: .followRequest, actor: ActivityActor(id: "c", handle: nil, displayName: "Mia", avatarURL: nil),
                actors: [], createdAt: Date(), isRead: false, subject: nil, preview: nil,
                destination: .activityRequests, descriptionText: "wants to follow you", groupHint: nil, requestID: "3"
            )
        ]
        let summary = ActivitySummary.aggregates(from: events, pendingRequests: 2)
        XCTAssertEqual(summary.source, .aggregates)
        XCTAssertEqual(summary.unreadCount, 2)
        XCTAssertEqual(summary.mentionCount, 1)
        XCTAssertEqual(summary.requestCount, 2)
        XCTAssertEqual(summary.reactionCount, 1)
        XCTAssertTrue(summary.mostActiveNames.contains("Sophia") || summary.mostActiveNames.contains("Marcus") || summary.mostActiveNames.contains("Mia"))
        XCTAssertFalse(summary.highlights.isEmpty)
    }

    func testActivityFilterUnread() {
        let unread = ActivityEvent(
            id: "1", kind: .like, actor: nil, actors: [], createdAt: Date(), isRead: false,
            subject: nil, preview: nil, destination: .none, descriptionText: "liked", groupHint: nil, requestID: nil
        )
        let read = ActivityEvent(
            id: "2", kind: .like, actor: nil, actors: [], createdAt: Date(), isRead: true,
            subject: nil, preview: nil, destination: .none, descriptionText: "liked", groupHint: nil, requestID: nil
        )
        XCTAssertTrue(ActivityFilter.unread.matches(unread))
        XCTAssertFalse(ActivityFilter.unread.matches(read))
        XCTAssertTrue(ActivityFilter.posts.matches(unread))
        XCTAssertTrue(ActivityFilter.modules.matches(
            ActivityEvent(id: "3", kind: .moduleUpdate, actor: nil, actors: [], createdAt: Date(), isRead: true,
                          subject: nil, preview: nil, destination: .none, descriptionText: "updated", groupHint: nil, requestID: nil)
        ))
        XCTAssertTrue(ActivityFilter.following.matches(
            ActivityEvent(id: "4", kind: .follow, actor: nil, actors: [], createdAt: Date(), isRead: false,
                          subject: nil, preview: nil, destination: .none, descriptionText: "followed", groupHint: nil, requestID: nil)
        ))
        XCTAssertTrue(ActivityFilter.system.matches(
            ActivityEvent(id: "5", kind: .system, actor: nil, actors: [], createdAt: Date(), isRead: false,
                          subject: nil, preview: nil, destination: .none, descriptionText: "notice", groupHint: nil, requestID: nil)
        ))
        XCTAssertFalse(ActivityFilter.following.matches(unread))
    }
}

@MainActor
final class ActivityRouteAndAccessoryTests: XCTestCase {
    func testActivityRoutesRoundTrip() {
        XCTAssertEqual(RouteParser.parse("/activity"), .activity(.all))
        XCTAssertEqual(RouteSerializer.serialize(.activity(.all)), "/activity/all")
        XCTAssertEqual(RouteParser.parse("/activity/mentions"), .activity(.mentions))
        XCTAssertEqual(RouteParser.parse("/activity/requests"), .activity(.requests))
    }

    func testActivityAccessoryDoesNotDuplicateRailModes() {
        let config = ShellAccessoryConfiguration.configuration(for: .activity(.mentions), activity: nil, signedIn: true)
        XCTAssertEqual(config.title, "Activity")
        XCTAssertFalse(config.actions.contains(where: { $0.title == "Mentions" || $0.title == "All" || $0.title == "Requests" }))
        XCTAssertEqual(Set(config.actions.map(\.id)), Set(["summary", "filter", "mark-read"]))
        XCTAssertFalse(config.showsSearch)
    }

    func testMarkAllReadDisabledWhenEverythingRead() {
        let store = ActivityStore(client: GreenfieldClient(baseURL: URL(string: "https://example.invalid")))
        // Empty store → no unread → mark-read disabled
        let config = ShellAccessoryConfiguration.configuration(for: .activity(.all), activity: store, signedIn: true)
        XCTAssertFalse(config.actions.first { $0.id == "mark-read" }?.enabled ?? true)
    }
}

@MainActor
final class GreenfieldAuthContractTests: XCTestCase {
    func testInvalidPasswordAgainstProductionRejectsWithMappedError() async throws {
        // Contract probe only — never stores credentials. Confirms encoding + error mapping path.
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        do {
            _ = try await client.signIn(email: "native-n3a-invalid@example.invalid", password: "definitely-wrong-password")
            XCTFail("Expected rejection")
        } catch let error as APIError {
            XCTAssertEqual(error, .rejected(401, "INVALID_CREDENTIALS"))
            XCTAssertEqual(error.userFacingMessage, "Email or password is incorrect.")
        }
    }

    func testProtectedNotificationRequiresAuthentication() async throws {
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        do {
            _ = try await client.authenticatedJSON("GET", path: "/v1/notifications?limit=1")
            XCTFail("Expected unauthenticated")
        } catch let error as APIError {
            XCTAssertEqual(error, .unauthenticated)
        }
    }

    func testFixtureLoginAgainstNativeN1Succeeds() async throws {
        let secretPath = ProcessInfo.processInfo.environment["N1_SECRET_FILE"]
            ?? "/Users/msjoy/Developer/modula-native/.env.n1.local"
        let data = try Data(contentsOf: URL(fileURLWithPath: secretPath))
        struct Fixture: Decodable { let email: String; let password: String }
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        // Debug app points at the Cloudflare N1 edge, not localhost tunnel.
        let client = GreenfieldClient(baseURL: URL(string: "https://native-n1.modula.digital"))
        let account = try await client.signIn(email: fixture.email, password: fixture.password)
        XCTAssertEqual(account.status, "active")
        XCTAssertFalse(account.accountId.isEmpty)
        try await client.signOut()
    }
}

final class NotificationDetailResolverTests: XCTestCase {
    private func event(_ id: String) -> ActivityEvent {
        ActivityEvent(
            id: id, kind: .followRequest, actor: nil, actors: [], createdAt: Date(), isRead: false,
            subject: nil, preview: nil, destination: .activityRequests,
            descriptionText: "wants to follow you", groupHint: nil, requestID: id
        )
    }

    private func loadedStates(events: [ActivityMode: [ActivityEvent]] = [:]) -> [ActivityMode: ActivityModeState] {
        Dictionary(uniqueKeysWithValues: NotificationDetailResolver.searchedModes.map { mode in
            (mode, ActivityModeState(events: events[mode] ?? [], loadState: .loaded))
        })
    }

    func testFindsEventInRequestsTimeline() {
        // B1: request-type notifications live in the requests timeline,
        // which resolve must load and search even on a cold open.
        let target = event("req-1")
        let result = NotificationDetailResolver.resolve(
            notificationID: "req-1", signedIn: true,
            states: loadedStates(events: [.requests: [target]])
        )
        XCTAssertEqual(result, .found(target, .requests))
    }

    func testFindsEventInAllTimeline() {
        let target = event("n-1")
        let result = NotificationDetailResolver.resolve(
            notificationID: "n-1", signedIn: true,
            states: loadedStates(events: [.all: [target]])
        )
        XCTAssertEqual(result, .found(target, .all))
    }

    func testNotFoundOnlyAfterSuccessfulLoad() {
        let result = NotificationDetailResolver.resolve(
            notificationID: "missing", signedIn: true, states: loadedStates()
        )
        XCTAssertEqual(result, .notFound)
    }

    func testLoadFailureDoesNotClaimNotFound() {
        // B2: a failed timeline load must surface as an error, never as
        // "this notification isn't in your recent activity".
        var states = loadedStates()
        states[.requests] = ActivityModeState(loadState: .failed("Network unavailable"))
        let result = NotificationDetailResolver.resolve(
            notificationID: "missing", signedIn: true, states: states
        )
        XCTAssertEqual(result, .loadFailed("Network unavailable"))
        XCTAssertNotEqual(result, .notFound)
    }

    func testUnloadedTimelineDoesNotClaimNotFound() {
        var states = loadedStates()
        states[.mentions] = ActivityModeState(loadState: .idle)
        let result = NotificationDetailResolver.resolve(
            notificationID: "missing", signedIn: true, states: states
        )
        guard case .loadFailed = result else {
            return XCTFail("Expected loadFailed, got \(result)")
        }
    }

    func testSignedOutDoesNotClaimNotFound() {
        let states = Dictionary(uniqueKeysWithValues: NotificationDetailResolver.searchedModes.map {
            ($0, ActivityModeState())
        })
        let result = NotificationDetailResolver.resolve(
            notificationID: "missing", signedIn: false, states: states
        )
        XCTAssertEqual(result, .signedOut)
    }
}

final class NotificationPriorityTests: XCTestCase {
    private func event(_ id: String, tier: NotificationPriorityTier?) -> ActivityEvent {
        ActivityEvent(
            id: id, kind: .mention, actor: nil, actors: [], createdAt: Date(), isRead: false,
            subject: nil, preview: nil, destination: .none, descriptionText: "mentioned you",
            groupHint: nil, requestID: nil,
            priority: tier.map { ActivityPriority(tier: $0, reason: "because", digestDueAt: nil) }
        )
    }

    func testDecodesRecordedTierAndReasonOnly() {
        let payload: JSONValue = .array([
            .object(["id": .string("a"), "type": .string("module_event"), "body": .string("timer"),
                     "priorityTier": .string("digest"), "priorityReason": .string("Module notifications wait in your digest."),
                     "digestDueAt": .string("2026-12-12T18:00:00.000Z")]),
            .object(["id": .string("b"), "type": .string("like"), "body": .string("liked")]),
            .object(["id": .string("c"), "type": .string("like"), "body": .string("liked"),
                     "priorityTier": .string("critical"), "priorityReason": .string("self-declared")]),
            .object(["id": .string("d"), "type": .string("like"), "body": .string("liked"),
                     "priorityTier": .string("interrupt")])
        ])
        let events = ActivityPayloadDecoder.page(from: payload).events
        XCTAssertEqual(events[0].priority?.tier, .digest)
        XCTAssertEqual(events[0].priority?.reason, "Module notifications wait in your digest.")
        XCTAssertNotNil(events[0].priority?.digestDueAt)
        // Undeployed server, unknown tier, and tier-without-reason stay unlabelled.
        XCTAssertNil(events[1].priority)
        XCTAssertNil(events[2].priority)
        XCTAssertNil(events[3].priority)
    }

    func testPriorityOrdersByPositionStably() {
        let clusters = ActivityCluster.build([
            event("digest", tier: .digest), event("normal", tier: nil),
            event("always", tier: .alwaysInterrupt), event("direct", tier: .interrupt),
            event("held", tier: .held), event("direct2", tier: .interrupt)
        ])
        XCTAssertEqual(clusters.map(\.lead.id), ["always", "direct", "direct2", "normal", "digest", "held"])
        XCTAssertEqual(NotificationPriorityTier.digest.label, "Digest")
    }

    func testStackShowsAndSpeaksLeadPriority() {
        let stack = ActivityCluster(events: [event("lead", tier: .digest), event("other", tier: .standard)])
        XCTAssertTrue(stack.isStack)
        XCTAssertEqual(stack.displayedPriority?.tier, .digest)
        XCTAssertEqual(stack.displayedPriority?.reason, "because")
        XCTAssertTrue(stack.voiceOver.contains("Digest. because"))
        let unlabelled = ActivityCluster(events: [event("a", tier: nil), event("b", tier: nil)])
        XCTAssertNil(unlabelled.displayedPriority)
        XCTAssertFalse(unlabelled.voiceOver.contains("because"))
    }

    func testAnnouncementMirrorDecodesFlagged() {
        let payload: JSONValue = .array([
            .object(["id": .string("ann"), "type": .string("admin_announcement"), "body": .string("news"),
                     "priorityTier": .string("standard"), "priorityReason": .string("An announcement from Modula, shown in Activity.")]),
            .object(["id": .string("like"), "type": .string("like"), "body": .string("liked")])
        ])
        let events = ActivityPayloadDecoder.page(from: payload).events
        XCTAssertTrue(events[0].isAnnouncement)
        XCTAssertEqual(events[0].priority?.tier, .standard)
        XCTAssertFalse(events[1].isAnnouncement)
    }

    func testRulesDecodeAndLabels() {
        let rules = NotificationPriorityRulesSection.Rule.decode(.object([
            "rules": .array([
                .object(["id": .string("1"), "scopeLabel": .string("Module notifications (timer)"), "action": .string("digest")]),
                .object(["id": .string("2"), "scopeLabel": .string("mention from Bob"), "action": .string("always_interrupt")]),
                .object(["id": .string("broken")])
            ])
        ]))
        XCTAssertEqual(rules.map(\.id), ["1", "2"])
        XCTAssertTrue(rules[1].actionLabel.contains("Focus and iOS still apply"))
    }
}

/// Find 449 (client fallback slice) and find 546 coverage (thermal
/// autoplay and ambient-motion rungs). Written, not run here.
final class FindsMid1216Tests: XCTestCase {
    private func event(_ fields: [String: JSONValue]) -> ActivityEvent? {
        ActivityPayloadDecoder.decodeEvent(.object(fields))
    }

    func testUnrecognisedActivityKeepsServerWordsAndOffersNoAction() throws {
        let decoded = try XCTUnwrap(event([
            "id": .string("u1"), "type": .string("hologram_wave"),
            "body": .string("waved in three dimensions"),
            "postId": .string("p1"), "moduleId": .string("m1"),
            "requestId": .string("r1"), "preview": .string("secret excerpt"),
        ]))
        XCTAssertEqual(decoded.kind, .unknown)
        XCTAssertEqual(decoded.descriptionText, "waved in three dimensions")
        XCTAssertEqual(decoded.destination, .none)
        XCTAssertNil(decoded.preview)
        XCTAssertNil(decoded.subject)
        XCTAssertNil(decoded.requestID)
    }

    func testUnrecognisedActivityWithoutWordsSaysSoPlainly() throws {
        let blank = try XCTUnwrap(event([
            "id": .string("u2"), "type": .string("hologram_wave"),
            "description": .string(""), "body": .string("   "),
            "postId": .string("p1"),
        ]))
        XCTAssertEqual(blank.descriptionText,
                       "sent new activity this version of modula cannot show yet")
        XCTAssertEqual(blank.destination, .none)
        // An empty first field never hides real words behind it.
        let titled = try XCTUnwrap(event([
            "id": .string("u3"), "type": .string("hologram_wave"),
            "description": .string("  "), "title": .string("A new kind of wave"),
        ]))
        XCTAssertEqual(titled.descriptionText, "A new kind of wave")
    }

    func testKnownAndAnnouncementActivityUnchanged() throws {
        let like = try XCTUnwrap(event([
            "id": .string("l1"), "type": .string("like"), "postId": .string("p1"),
        ]))
        XCTAssertEqual(like.descriptionText, "liked your post")
        XCTAssertEqual(like.destination, .post("p1"))
        let request = try XCTUnwrap(event([
            "id": .string("f1"), "type": .string("follow_request"), "requestId": .string("r9"),
        ]))
        XCTAssertEqual(request.requestID, "r9")
        XCTAssertEqual(request.destination, .activityRequests)
        // admin_announcement parses to .unknown but is recognised: it
        // keeps its words, flag and destination.
        let announcement = try XCTUnwrap(event([
            "id": .string("a1"), "type": .string("admin_announcement"),
            "body": .string("news"), "postId": .string("p2"),
        ]))
        XCTAssertTrue(announcement.isAnnouncement)
        XCTAssertEqual(announcement.descriptionText, "news")
        XCTAssertEqual(announcement.destination, .post("p2"))
    }

    func testThermalShedsAutoplayOnlyAtSeriousAndCritical() {
        let suite = "finds-mid-1216-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = ModulaPreferences.store
        ModulaPreferences.store = defaults
        defer { ModulaPreferences.store = previous; defaults.removePersistentDomain(forName: suite) }

        for thermal in [ProcessInfo.ThermalState.nominal, .fair] {
            XCTAssertTrue(ModulaPreferences.allowsVideoAutoplay(
                systemReduceMotion: false, lowPowerMode: false,
                expensiveNetwork: false, thermal: thermal))
        }
        for thermal in [ProcessInfo.ThermalState.serious, .critical] {
            XCTAssertFalse(ModulaPreferences.allowsVideoAutoplay(
                systemReduceMotion: false, lowPowerMode: false,
                expensiveNetwork: false, thermal: thermal))
        }
        defaults.set(true, forKey: ModulaPreferences.Key.audioAutoplayPreviews)
        XCTAssertTrue(ModulaPreferences.allowsAudioAutoplayPreview(thermal: .fair))
        XCTAssertFalse(ModulaPreferences.allowsAudioAutoplayPreview(thermal: .serious))
        // Heat never rewrites the person's switch.
        XCTAssertTrue(ModulaPreferences.audioAutoplayPreviews)
    }

    func testThermalMotionShedIsDistinctFromUserSwitches() {
        let hot = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: false,
                                     thermalMotionShed: true)
        XCTAssertTrue(hot.isReduced)
        XCTAssertFalse(hot.allowsDecorativeMotion)
        XCTAssertFalse(hot.systemReduceMotion)
        XCTAssertFalse(hot.extraMotionReduction)
        XCTAssertFalse(hot.passengerCalm)
        let cool = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: false)
        XCTAssertFalse(cool.isReduced)
        XCTAssertFalse(ModulaPreferences.thermalShedsUnaskedWork(.nominal))
        XCTAssertFalse(ModulaPreferences.thermalShedsUnaskedWork(.fair))
        XCTAssertTrue(ModulaPreferences.thermalShedsUnaskedWork(.serious))
        XCTAssertTrue(ModulaPreferences.thermalShedsUnaskedWork(.critical))
    }
}
