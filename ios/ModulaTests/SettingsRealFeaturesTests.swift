import XCTest
@testable import Modula

/// Settings audit S11 race stub: the second `GET /v1/accounts/me` (the
/// background launch check, or the earlier of two overlapping refreshes) is
/// held open until the test releases or fails it, then answers with the
/// handle the test names — a read the server processed early but delivered
/// late. Every other read answers at once: the first (sign-in) with the old
/// handle, any later one with the new handle. A test can also hold the next
/// username POST itself open, unsettled, and release it naming the handle
/// the server committed.
private final class HeldAccountReadProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var accountReads = 0
    nonisolated(unsafe) private static var held: HeldAccountReadProtocol?
    nonisolated(unsafe) private static var handlePosts = 0
    nonisolated(unsafe) private static var heldPost: HeldAccountReadProtocol?
    nonisolated(unsafe) private static var holdNextPost = false

    private static let oldAccount = #"{"ok":true,"data":{"accountId":"acct-a","primaryHandle":"old.name","status":"active"}}"#
    private static let newAccount = #"{"ok":true,"data":{"accountId":"acct-a","primaryHandle":"new.name","status":"active"}}"#
    private static var tokens: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let access = formatter.string(from: Date().addingTimeInterval(900))
        let refresh = formatter.string(from: Date().addingTimeInterval(30 * 86_400))
        return #"{"ok":true,"data":{"accessToken":"access-1","refreshToken":"refresh-1","sessionId":"s","accessExpiresAt":"\#(access)","refreshExpiresAt":"\#(refresh)"}}"#
    }

    static var accountReadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return accountReads
    }

    static var handlePostCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return handlePosts
    }

    static func reset() {
        lock.lock()
        accountReads = 0
        held = nil
        handlePosts = 0
        heldPost = nil
        holdNextPost = false
        lock.unlock()
    }

    static func holdNextHandlePost() {
        lock.lock()
        holdNextPost = true
        lock.unlock()
    }

    static func releaseHeldHandlePost(handle: String) {
        lock.lock()
        let post = heldPost
        heldPost = nil
        lock.unlock()
        post?.finish(body: "{\"ok\":true,\"data\":{\"handle\":\"\(handle)\",\"accountId\":\"acct-a\"}}")
    }

    static func releaseHeldRead(handle: String = "old.name") {
        lock.lock()
        let read = held
        held = nil
        lock.unlock()
        read?.finish(body: "{\"ok\":true,\"data\":{\"accountId\":\"acct-a\",\"primaryHandle\":\"\(handle)\",\"status\":\"active\"}}")
    }

    static func failHeldRead() {
        lock.lock()
        let read = held
        held = nil
        lock.unlock()
        read?.fail()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
        case ("POST", "/v1/sessions"):
            finish(status: 201, body: Self.tokens)
        case ("POST", "/v1/accounts/me/handle"):
            Self.lock.lock()
            Self.handlePosts += 1
            let hold = Self.holdNextPost
            Self.holdNextPost = false
            if hold { Self.heldPost = self }
            Self.lock.unlock()
            if hold { return }
            finish(body: #"{"ok":true,"data":{"handle":"new.name","accountId":"acct-a"}}"#)
        case ("GET", "/v1/accounts/me"):
            Self.lock.lock()
            Self.accountReads += 1
            let read = Self.accountReads
            if read == 2 { Self.held = self }
            Self.lock.unlock()
            if read == 2 { return }
            finish(body: read == 1 ? Self.oldAccount : Self.newAccount)
        default:
            finish(status: 404, body: "{}")
        }
    }

    private func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
    }

    private func finish(status: Int = 200, body: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class SettingsRealFeaturesTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    // MARK: Phase 1 — local preferences that change behaviour

    func testSharingMethodFollowsPreferences() {
        XCTAssertEqual(PostSharing.method(copyAsLink: true, preferSystemSheet: true), .copyLink)
        XCTAssertEqual(PostSharing.method(copyAsLink: false, preferSystemSheet: true), .systemSheet)
        XCTAssertEqual(PostSharing.method(copyAsLink: false, preferSystemSheet: false), .modulaSheet)
    }

    func testInlineMessageContentHonoursChatSettings() {
        let text = "look https://example.com/photo.png"
        if case .image? = MessageInlineContent.detect(in: text, inlineMedia: true, linkPreviews: true) {} else { XCTFail("expected inline image") }
        if case .link? = MessageInlineContent.detect(in: text, inlineMedia: false, linkPreviews: true) {} else { XCTFail("expected link preview") }
        XCTAssertNil(MessageInlineContent.detect(in: text, inlineMedia: false, linkPreviews: false))
        XCTAssertNil(MessageInlineContent.detect(in: "no links here", inlineMedia: true, linkPreviews: true))
    }

    func testLargeUploadsWaitForWiFiOnlyWhenPreferred() {
        let big = CreationStudioStore.largeUploadThreshold + 1
        XCTAssertTrue(CreationStudioStore.shouldWaitForWiFi(pendingBytes: big, prefersWiFi: true, expensiveNetwork: true))
        XCTAssertFalse(CreationStudioStore.shouldWaitForWiFi(pendingBytes: big, prefersWiFi: false, expensiveNetwork: true))
        XCTAssertFalse(CreationStudioStore.shouldWaitForWiFi(pendingBytes: big, prefersWiFi: true, expensiveNetwork: false))
        XCTAssertFalse(CreationStudioStore.shouldWaitForWiFi(pendingBytes: 1_024, prefersWiFi: true, expensiveNetwork: true))
    }

    func testPreferenceStoreDefaultsAndOverrides() {
        let suite = "settings-real-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = ModulaPreferences.store
        ModulaPreferences.store = defaults
        defer { ModulaPreferences.store = previous; defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ModulaPreferences.feedDefaultMode, .following)
        XCTAssertTrue(ModulaPreferences.videoStartsMuted)
        defaults.set("modules", forKey: ModulaPreferences.Key.feedDefaultMode)
        defaults.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        XCTAssertEqual(ModulaPreferences.feedDefaultMode, .modules)
        XCTAssertFalse(ModulaPreferences.highResolutionUploads, "Data saver caps upload resolution")
        XCTAssertFalse(ModulaPreferences.chatLinkPreviews, "Data saver turns off link previews")
    }

    // MARK: Phase 1 — quiet hours

    func testQuietHoursWindowCrossesMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 10, day: 3, hour: hour, minute: minute))!
        }
        let overnight = QuietHoursWindow(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60)
        XCTAssertTrue(overnight.contains(at(23), calendar: calendar))
        XCTAssertTrue(overnight.contains(at(6, 59), calendar: calendar))
        XCTAssertFalse(overnight.contains(at(7), calendar: calendar))
        XCTAssertFalse(overnight.contains(at(12), calendar: calendar))
        let day = QuietHoursWindow(enabled: true, startMinutes: 9 * 60, endMinutes: 17 * 60)
        XCTAssertTrue(day.contains(at(12), calendar: calendar))
        XCTAssertFalse(QuietHoursWindow(enabled: false, startMinutes: 0, endMinutes: 23 * 60).contains(at(12), calendar: calendar))
        XCTAssertEqual(QuietHoursWindow.clock(7 * 60 + 5), "07:05")
        XCTAssertEqual(QuietHoursWindow.minutes("22:30"), 22 * 60 + 30)
        XCTAssertNil(QuietHoursWindow.minutes("25:00"))
    }

    /// The local window the badge reads is only a mirror of the canonical
    /// server store: mirroring a server window is what updates it.
    func testQuietHoursMirrorFollowsCanonicalStore() {
        let suite = "quiet-hours-mirror-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(QuietHoursWindow.stored(defaults), QuietHoursWindow(enabled: false, startMinutes: 22 * 60, endMinutes: 7 * 60))
        QuietHoursWindow.mirror(
            PushPreferences.QuietHours(enabled: true, start: "21:30", end: "06:30", timezone: "Europe/London"),
            defaults: defaults
        )
        XCTAssertEqual(QuietHoursWindow.stored(defaults), QuietHoursWindow(enabled: true, startMinutes: 21 * 60 + 30, endMinutes: 6 * 60 + 30))
        QuietHoursWindow.mirror(
            PushPreferences.QuietHours(enabled: false, start: "23:00", end: "08:00", timezone: "UTC"),
            defaults: defaults
        )
        XCTAssertEqual(QuietHoursWindow.stored(defaults), QuietHoursWindow(enabled: false, startMinutes: 23 * 60, endMinutes: 8 * 60))
    }

    // MARK: Phase 2 — mutes/blocks, insights, payouts, invoices

    func testRelationshipListDecodesAndBuildsUndoPath() throws {
        let value = try json(#"{"items":[{"profileId":"p 1","actorId":"a1","handle":"ada","displayName":"Ada","avatarUrl":null,"since":"2026-10-01T10:00:00.000Z"}]}"#)
        let list = try GreenfieldValueDecoder.decode(RelationshipListResponse.self, from: value)
        XCTAssertEqual(list.items.first?.handle, "ada")
        XCTAssertEqual(RelationshipListKind.muted.undoPath(profileID: "p 1"), "/v1/profiles/p%201/mute")
        XCTAssertEqual(RelationshipListKind.blocked.undoPath(profileID: "p1"), "/v1/profiles/p1/block")
    }

    func testInsightsDecodeTotalsAndTrend() throws {
        let value = try json("""
        {"days":7,"generatedAt":"2026-10-03T19:00:00.000Z",
         "totals":{"likes":3,"reactions":1,"comments":2,"shares":0,"saves":1,"newFollowers":2,"posts":1,"storyViews":4,"followers":10},
         "series":[{"date":"2026-10-02","likes":1,"reactions":0,"comments":1,"shares":0,"saves":0,"newFollowers":1,"posts":1,"storyViews":2}],
         "topPosts":[{"postId":"post-1","kind":"text","excerpt":"Hello","createdAt":"2026-10-02T09:00:00.000Z","likes":3,"reactions":1,"replies":2,"reposts":0,"shares":0,"saves":1}],
         "notTracked":["impressions","profileViews","reach"]}
        """)
        let insights = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
        XCTAssertEqual(insights.totals.engagement, 7)
        XCTAssertEqual(insights.series.first?.engagement, 2)
        XCTAssertEqual(insights.topPosts.first?.interactions, 7)
        XCTAssertEqual(CreatorInsightsResponse.trend([1, 1, 2, 2]) ?? 0, 1.0, accuracy: 0.001)
        XCTAssertNil(CreatorInsightsResponse.trend([0, 0, 3, 4]), "No baseline means no trend, never an invented one")
        XCTAssertEqual(CreatorInsightsView.trendLabel(-0.25), "Down 25% versus the first half of the period")
        XCTAssertTrue(CreatorInsightsView.untrackedLabel(insights.notTracked).contains("profile views"))
    }

    func testPayoutsAndInvoicesHaveTrueZeroState() throws {
        let ledger = try GreenfieldValueDecoder.decode(PayoutsLedgerResponse.self, from: json(#"{"provider":null,"payoutsEnabled":false,"reason":"No payment provider","balances":[],"entries":[]}"#))
        XCTAssertNil(ledger.provider)
        XCTAssertFalse(ledger.payoutsEnabled)
        XCTAssertTrue(ledger.entries.isEmpty)
        let invoices = try GreenfieldValueDecoder.decode(InvoicesResponse.self, from: json(#"{"provider":null,"items":[]}"#))
        XCTAssertTrue(invoices.items.isEmpty)
        XCTAssertEqual(SettingsMoney.format(minor: 1234, currency: "GBP", locale: Locale(identifier: "en_GB")), "£12.34")
        XCTAssertEqual(SettingsMoney.format(minor: 500, currency: "JPY", locale: Locale(identifier: "en_GB")), "JP¥500")
    }

    func testDigestStatusDecodesAndLabelsOutcomes() throws {
        let value = try json("""
        {"preferences":{"digests.weekly":true},"version":2,"updatedAt":null,
         "digests":{"deliveryEmail":"an***@example.com","emailVerified":true,"weeklyEnabled":true,"morningEnabled":false,"timeZone":"Europe/London",
          "schedule":{"morning":"Daily","weekly":"Mondays"},"recent":[{"kind":"weekly","period":"2026-W41","outcome":"quiet","at":"2026-10-05T08:00:00.000Z"}]}}
        """)
        let response = try GreenfieldValueDecoder.decode(AppPreferencesResponse.self, from: value)
        XCTAssertTrue(response.digests.weeklyEnabled)
        XCTAssertEqual(response.digests.recent.first?.id, "weekly-2026-W41")
        XCTAssertEqual(DigestsSettingsView.outcomeLabel("quiet"), "Skipped — nothing new")
        XCTAssertEqual(DigestsSettingsView.outcomeLabel("queued"), "Sent")
    }

    // MARK: Phase 3 — deletion and username

    func testDeletionStatusDecodesPendingRequest() throws {
        let none = try GreenfieldValueDecoder.decode(DeletionStatusResponse.self, from: json(#"{"request":null,"gracePeriodDays":7}"#))
        XCTAssertNil(none.request)
        let pending = try GreenfieldValueDecoder.decode(DeletionStatusResponse.self, from: json(#"{"request":{"requestId":"r1","state":"WAITING_RETENTION","requestedAt":"2026-10-03T19:00:00.000Z","scheduledFor":"2026-10-10T19:00:00.000Z","cancellable":true},"gracePeriodDays":7}"#))
        XCTAssertEqual(pending.request?.state, "WAITING_RETENTION")
        XCTAssertNotNil(SettingsISODate.parse(pending.request?.scheduledFor))
    }

    func testUsernameRulesMirrorServer() {
        XCTAssertEqual(UsernameRules.sanitize("Ada Lovelace!"), "adalovelace")
        XCTAssertNil(UsernameRules.problem("ada.lovelace"))
        XCTAssertNil(UsernameRules.problem("a_1"))
        XCTAssertNotNil(UsernameRules.problem("ad"))
        XCTAssertNotNil(UsernameRules.problem(".ada"))
        XCTAssertNotNil(UsernameRules.problem("ada..x"))
        XCTAssertNotNil(UsernameRules.problem("ada-"))
    }

    // MARK: Settings audit S11 — the username page names the submitted/server handle

    private var usernameSubmission: UsernameChangeSubmission {
        UsernameChangeSubmission(accountID: "acct-a", previousHandle: "old.name", submittedHandle: "new.name")
    }

    func testUsernameChangeConfirmsTheServerHandleNotLaterFieldText() throws {
        // The delayed A/B case: @new.name was submitted and the server confirmed it.
        // Nothing in the outcome reads live field text, so @typed.later cannot appear.
        let response = try json(#"{"handle":"new.name","accountId":"acct-a"}"#)
        XCTAssertEqual(UsernameChangeOutcome.resolve(response: response, submission: usernameSubmission),
                       .confirmed("new.name"))
        // The server's canonical handle wins over the submitted text when they differ.
        let canonical = try json(#"{"handle":"canonical.name","accountId":"acct-a"}"#)
        XCTAssertEqual(UsernameChangeOutcome.resolve(response: canonical, submission: usernameSubmission),
                       .confirmed("canonical.name"))
    }

    func testUsernameChangeUnconfirmedAnswersClaimNoUsername() throws {
        for body in [
            #"{}"#,
            #"{"handle":"new.name"}"#,                                   // no account
            #"{"handle":"new.name","accountId":"acct-b"}"#,             // another account
            #"{"handle":"Not Valid!","accountId":"acct-a"}"#,           // invalid handle
            #"{"handle":42,"accountId":"acct-a"}"#,                     // not a string
            #"{"accountId":"acct-a"}"#,                                  // no handle
        ] {
            XCTAssertEqual(UsernameChangeOutcome.resolve(response: try json(body), submission: usernameSubmission),
                           .unconfirmed, body)
        }
        let copy = UsernameChangeOutcome.unconfirmedMessage(submission: usernameSubmission)
        XCTAssertTrue(copy.contains("@new.name"), copy)
        XCTAssertTrue(copy.contains("Check Current"), copy)
        XCTAssertFalse(copy.contains("is now"), copy)
    }

    func testUsernameFinalHandleOnlyYieldsToAProvenNetworkRead() {
        func network(_ handle: String) -> AccountRefreshOutcome {
            .network(GreenfieldAccount(accountId: "acct-a", primaryHandle: handle, status: "active"))
        }
        // The A to B to C regression: both post-change refreshes lose connectivity,
        // so the offline cache still holds handle.a throughout. A failed refresh
        // carries no handle at all, so the stale cache can never be mistaken for a
        // newer third handle and the page can never say the username is now @handle.a.
        XCTAssertEqual(UsernameChangeOutcome.finalHandle(confirmed: "handle.b", refresh: .failed), "handle.b")
        XCTAssertEqual(UsernameChangeOutcome.finalHandle(confirmed: "handle.c", refresh: .failed), "handle.c")
        XCTAssertEqual(UsernameChangeOutcome.finalHandle(confirmed: "handle.c", refresh: .discarded), "handle.c")
        // Superseded is not failed: a newer change already judged Current, so
        // the older confirmed handle may be neither applied nor claimed.
        XCTAssertNil(UsernameChangeOutcome.finalHandle(confirmed: "handle.b", refresh: .superseded))
        // A proven network read started after the change (the revalidation
        // never joins a GET already in flight — the held-read test below) and
        // wins, whether it
        // agrees, names a third handle (another device changed it again), or reads
        // the earlier one back.
        XCTAssertEqual(UsernameChangeOutcome.finalHandle(confirmed: "handle.c", refresh: network("handle.c")), "handle.c")
        XCTAssertEqual(UsernameChangeOutcome.finalHandle(confirmed: "handle.c", refresh: network("third.name")), "third.name")
        XCTAssertEqual(UsernameChangeOutcome.finalHandle(confirmed: "handle.c", refresh: network("handle.a")), "handle.a")
    }

    func testAccountRefreshAdoptionIsBoundToTheCapturedAccount() async {
        // The captured account, still signed in, named by the answer: adopt.
        XCTAssertTrue(AuthenticationStore.mayAdoptRefresh(capturedAccountID: "acct-a",
                                                          currentAccountID: "acct-a",
                                                          freshAccountID: "acct-a"))
        // Sign-out during the refresh (account nil while revocation is still being
        // attempted): the departing account is never resurrected.
        XCTAssertFalse(AuthenticationStore.mayAdoptRefresh(capturedAccountID: "acct-a",
                                                           currentAccountID: nil,
                                                           freshAccountID: "acct-a"))
        // Switched to another account, or the answer names another account.
        XCTAssertFalse(AuthenticationStore.mayAdoptRefresh(capturedAccountID: "acct-a",
                                                           currentAccountID: "acct-b",
                                                           freshAccountID: "acct-a"))
        XCTAssertFalse(AuthenticationStore.mayAdoptRefresh(capturedAccountID: "acct-a",
                                                           currentAccountID: "acct-a",
                                                           freshAccountID: "acct-b"))
        // Nobody signed in when the refresh starts: discarded, and nobody appears.
        let store = AuthenticationStore(client: GreenfieldClient(baseURL: nil))
        let outcome = await store.refreshAccount()
        XCTAssertEqual(outcome, .discarded)
        XCTAssertNil(store.account)
    }

    func testPostChangeRefreshNeverJoinsASlowPreChangeAccountRead() async throws {
        // The coalescing regression: identical concurrent GETs share one round
        // trip, so a slow accounts/me read started before the username POST
        // could be handed to the post-change refresh as a proven network read,
        // and the pre-change handle would outrank the confirmed one. Here the
        // background launch check is that slow read, held open across the POST.
        HeldAccountReadProtocol.reset()
        defer { HeldAccountReadProtocol.reset() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldAccountReadProtocol.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://username-race-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: configuration))
        _ = try await client.signIn(email: "a@b.c", password: "pw")   // read 1: old handle, cached
        let store = AuthenticationStore(client: client)
        await store.restoreFast()                                     // background read 2: held open
        for _ in 0..<200 where HeldAccountReadProtocol.accountReadCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(HeldAccountReadProtocol.accountReadCount, 2)
        XCTAssertEqual(store.account?.primaryHandle, "old.name")

        let flight = try XCTUnwrap(store.beginAccountChange())
        let change = try await client.authenticatedJSON(
            "POST", path: "/v1/accounts/me/handle",
            body: .object(["handle": .string("new.name")]))
        store.endAccountChange(flight)
        XCTAssertEqual(change["handle"]?.string, "new.name")
        let refresh = await store.refreshAccount()
        XCTAssertEqual(HeldAccountReadProtocol.accountReadCount, 3,
                       "The post-change refresh starts its own request instead of joining the held one")
        guard case .network(let fresh) = refresh else {
            XCTFail("Expected a network read, got \(refresh)")
            return
        }
        XCTAssertEqual(fresh.primaryHandle, "new.name")
        XCTAssertEqual(store.account?.primaryHandle, "new.name")

        // The slow pre-change read finally lands, still naming the old handle.
        // It was superseded, so it is neither adopted nor written back into
        // the offline cache.
        HeldAccountReadProtocol.releaseHeldRead()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.account?.primaryHandle, "new.name",
                       "A superseded launch check must not put the old account back")
        let cached = await client.cachedRestore()
        XCTAssertEqual(cached?.primaryHandle, "new.name",
                       "Only the revalidation that started last writes the offline cache")
    }

    /// Two overlapping post-change refreshes, the leave-and-reopen race: the
    /// change to handle.b confirmed, but its refresh read is held open; the
    /// reopened page still shows old.name, the change to new.name lands and
    /// its refresh adopts new.name first. The earlier refresh is then
    /// released naming handle.b, or failed — either way it must come back
    /// superseded, adopt nothing, and give the page no handle to apply or
    /// claim. Awaiting the earlier task is the completion signal, so nothing
    /// here rests on a settle sleep.
    private func assertSlowEarlierRefreshIsInert(heldReadFails: Bool) async throws {
        HeldAccountReadProtocol.reset()
        defer { HeldAccountReadProtocol.reset() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldAccountReadProtocol.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://username-race-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: configuration))
        let store = AuthenticationStore(client: client,
                                        pendingStore: PendingSignupStore(namespace: "username-race-\(UUID().uuidString)"))
        let signedIn = await store.signIn(email: "a@b.c", password: "pw")   // read 1: old.name
        XCTAssertTrue(signedIn)
        XCTAssertEqual(store.account?.primaryHandle, "old.name")

        // The earlier POST has settled and released the flight, as the page
        // does before refreshing, so the newer change may be submitted
        // while this refresh is still being delivered.
        store.endAccountChange(try XCTUnwrap(store.beginAccountChange()))
        let earlier = Task { await store.refreshAccount() }   // read 2: held open
        for _ in 0..<200 where HeldAccountReadProtocol.accountReadCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(HeldAccountReadProtocol.accountReadCount, 2)

        store.endAccountChange(try XCTUnwrap(store.beginAccountChange()))
        let newer = await store.refreshAccount()   // read 3: new.name
        XCTAssertEqual(newer, .network(GreenfieldAccount(accountId: "acct-a",
                                                         primaryHandle: "new.name",
                                                         status: "active")))
        XCTAssertEqual(HeldAccountReadProtocol.accountReadCount, 3)
        XCTAssertEqual(store.account?.primaryHandle, "new.name")

        if heldReadFails {
            HeldAccountReadProtocol.failHeldRead()
        } else {
            HeldAccountReadProtocol.releaseHeldRead(handle: "handle.b")
        }
        let earlierOutcome = await earlier.value
        XCTAssertEqual(earlierOutcome, .superseded,
                       heldReadFails ? "A late failure is superseded, not failed"
                                     : "A late answer naming handle.b is superseded")
        XCTAssertNil(UsernameChangeOutcome.finalHandle(confirmed: "handle.b", refresh: earlierOutcome),
                     "The page gets no handle to apply or claim for the older change")
        XCTAssertEqual(store.account?.primaryHandle, "new.name",
                       "The slow earlier refresh must not put handle.b back over new.name")
        let cached = await client.cachedRestore()
        XCTAssertEqual(cached?.primaryHandle, "new.name",
                       "Only the revalidation that started last writes the offline cache")
    }

    func testSlowEarlierRefreshAnswerIsSupersededByANewerRefresh() async throws {
        try await assertSlowEarlierRefreshIsInert(heldReadFails: false)
    }

    func testSlowEarlierRefreshFailureIsSupersededByANewerRefresh() async throws {
        try await assertSlowEarlierRefreshIsInert(heldReadFails: true)
    }

    func testUnsettledChangeBlocksASecondSubmissionSoCommitsCannotReorder() async throws {
        // The reordered-commit race: handle.b submitted on a throttled
        // connection, the page left and reopened with fresh per-view state
        // while that POST is still unsettled, new.name submitted over it.
        // Submission order would not be commit order — the newer POST could
        // commit first and the older one last, and no ordering of the
        // refreshes could then say which handle stands when a read fails.
        // The store holds the flight across views instead: while the older
        // POST is held open here, a second change cannot be begun at all,
        // so it can never commit first. The older change is the one the
        // server holds, and its refresh adopts it.
        HeldAccountReadProtocol.reset()
        defer { HeldAccountReadProtocol.reset() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldAccountReadProtocol.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://username-race-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: configuration))
        let store = AuthenticationStore(client: client,
                                        pendingStore: PendingSignupStore(namespace: "username-race-\(UUID().uuidString)"))
        let signedIn = await store.signIn(email: "a@b.c", password: "pw")   // read 1: old.name
        XCTAssertTrue(signedIn)

        let flight = try XCTUnwrap(store.beginAccountChange())
        HeldAccountReadProtocol.holdNextHandlePost()
        let post = Task {
            try await client.authenticatedJSON(
                "POST", path: "/v1/accounts/me/handle",
                body: .object(["handle": .string("handle.b")]))
        }
        for _ in 0..<200 where HeldAccountReadProtocol.handlePostCount < 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(HeldAccountReadProtocol.handlePostCount, 1)
        XCTAssertTrue(store.accountChangeInFlight,
                      "A reopened page sees the earlier change still in flight and stays locked")
        XCTAssertNil(store.beginAccountChange(),
                     "No second change can be submitted while the earlier POST is unsettled")
        XCTAssertEqual(HeldAccountReadProtocol.handlePostCount, 1,
                       "The refused change sent nothing, so it cannot commit first")

        // The held POST settles: handle.b is what the server committed. The
        // page releases the flight and refreshes; the read (read 2, held by
        // the stub) is released naming handle.b.
        HeldAccountReadProtocol.releaseHeldHandlePost(handle: "handle.b")
        let response = try await post.value
        store.endAccountChange(flight)
        XCTAssertEqual(response["handle"]?.string, "handle.b")
        XCTAssertFalse(store.accountChangeInFlight)
        let refresh = Task { await store.refreshAccount() }
        for _ in 0..<200 where HeldAccountReadProtocol.accountReadCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(HeldAccountReadProtocol.accountReadCount, 2)
        HeldAccountReadProtocol.releaseHeldRead(handle: "handle.b")
        let outcome = await refresh.value
        XCTAssertEqual(outcome, .network(GreenfieldAccount(accountId: "acct-a",
                                                           primaryHandle: "handle.b",
                                                           status: "active")))
        XCTAssertEqual(store.account?.primaryHandle, "handle.b",
                       "Current names the handle the server holds")
        let cached = await client.cachedRestore()
        XCTAssertEqual(cached?.primaryHandle, "handle.b")

        // Settled, the next change may fly — and the earlier token, released
        // again late, cannot clear its flight.
        let next = try XCTUnwrap(store.beginAccountChange())
        store.endAccountChange(flight)
        XCTAssertTrue(store.accountChangeInFlight,
                      "A stale token must not release a later change")
        XCTAssertNil(store.beginAccountChange())
        store.endAccountChange(next)
        XCTAssertFalse(store.accountChangeInFlight)
    }

    func testUsernameFailureNamesTheSubmissionAndNeverSaysTaken() {
        // One server CONFLICT covers claimed and reserved handles alike.
        for code in ["CONFLICT", "HANDLE_TAKEN", "HANDLE_UNAVAILABLE"] {
            let error = APIError.rejected(409, code)
            XCTAssertTrue(UsernameChangeOutcome.isUnavailable(error), code)
            let copy = UsernameChangeOutcome.failureMessage(error, submission: usernameSubmission)
            XCTAssertEqual(copy, "@new.name isn’t available. Try another.", code)
        }
        let limited = APIError.rejected(429, "RATE_LIMITED")
        XCTAssertFalse(UsernameChangeOutcome.isUnavailable(limited))
        XCTAssertFalse(UsernameChangeOutcome.failureMessage(limited, submission: usernameSubmission).contains("@"),
                       "A rate limit says nothing about the handle")
        XCTAssertFalse(UsernameChangeOutcome.isUnavailable(APIError.accountChanged))
    }

    func testUsernameLostAnswersAreUnconfirmedNotFailures() {
        // The change may have landed before the answer was lost. Transport errors
        // outside the connectivity list count too, as does accountChanged: this is
        // only asked once the same account is known to be signed in, and the client
        // can throw it after a successful response whose epoch moved (signed out and
        // back in during the POST), so the change may have committed.
        for error: Error in [URLError(.timedOut), URLError(.networkConnectionLost),
                             URLError(.badServerResponse), URLError(.cancelled),
                             URLError(.secureConnectionFailed), CancellationError(),
                             APIError.invalidResponse, APIError.accountChanged,
                             APIError.rejected(500, "SERVER_UNAVAILABLE"),
                             NSError(domain: "unrecognised", code: 1)] {
            XCTAssertTrue(UsernameChangeOutcome.isUncertain(error), "\(error)")
            XCTAssertEqual(UsernameChangeOutcome.failureMessage(error, submission: usernameSubmission),
                           UsernameChangeOutcome.unconfirmedMessage(submission: usernameSubmission))
        }
        // Definitive: the server, or the client before sending, said no.
        for error: Error in [APIError.rejected(409, "CONFLICT"), APIError.rejected(429, "RATE_LIMITED"),
                             APIError.rejected(400, "VALIDATION_FAILED"),
                             APIError.rejected(401, "UNAUTHENTICATED"), APIError.unauthenticated,
                             APIError.unconfigured,
                             APIError.stepUpRequired(StepUpRequirement(action: nil, maxAgeSeconds: nil))] {
            XCTAssertFalse(UsernameChangeOutcome.isUncertain(error), "\(error)")
        }
    }

    func testUsernameAvailabilityIsBoundToItsCandidate() throws {
        XCTAssertEqual(UsernameAvailability.parse(response: try json(#"{"handle":"new.name","available":true}"#),
                                                  candidate: "new.name"),
                       UsernameAvailability(handle: "new.name", isAvailable: true))
        XCTAssertEqual(UsernameAvailability.parse(response: try json(#"{"handle":"new.name","available":false,"reason":"Handle is reserved"}"#),
                                                  candidate: "new.name")?.isAvailable, false)
        // An answer about other text, or no answer at all, is not this candidate's.
        XCTAssertNil(UsernameAvailability.parse(response: try json(#"{"handle":"typed.later","available":true}"#),
                                                candidate: "new.name"))
        XCTAssertNil(UsernameAvailability.parse(response: try json(#"{"handle":"new.name"}"#), candidate: "new.name"))
        XCTAssertNil(UsernameAvailability.parse(response: try json(#"{"available":true}"#), candidate: "new.name"))
    }

    func testReportLabels() {
        XCTAssertEqual(MyReportsView.statusLabel("reviewing"), "In review")
        XCTAssertEqual(MyReportsView.statusLabel("dismissed"), "No action")
        XCTAssertEqual(MyReportsView.targetLabel("post"), "Post")
    }

    // MARK: Phase 4 — downloads

    func testDownloadsIndexListsDeletesAndClears() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivateFileStore(domain: .attachmentDownloads, rootURL: root)
        let index = DownloadedMediaIndex(store: store)
        try store.saveData(Data(repeating: 1, count: 2_048), filename: "a.jpg")
        index.record(filename: "a.jpg", title: "Sunset.jpg", kind: "image", mimeType: "image/jpeg", at: Date(timeIntervalSince1970: 100))
        try store.saveData(Data(repeating: 2, count: 1_024), filename: "b.pdf")
        let listed = index.list()
        XCTAssertEqual(listed.count, 2)
        XCTAssertEqual(listed.first { $0.filename == "a.jpg" }?.title, "Sunset.jpg")
        XCTAssertEqual(listed.first { $0.filename == "b.pdf" }?.kind, "pdf", "Unindexed files are still listed by type")
        try index.remove(filename: "a.jpg")
        XCTAssertEqual(index.list().map(\.filename), ["b.pdf"])
        XCTAssertEqual(try index.removeAll(), 1_024)
        XCTAssertTrue(index.list().isEmpty)
    }

    // MARK: Registry honesty

    func testImplementedPagesAreNoLongerMarkedUnavailable() {
        for route: SettingsRoute in [.account(.username), .account(.deleteAccount), .safety(.muted), .safety(.reporting), .privacy(.blocked), .creator(.insights), .monetisation(.payouts), .monetisation(.invoices), .notifications(.social), .notifications(.modules), .notifications(.quietHours)] {
            XCTAssertEqual(SettingsRegistry.destination(for: route)?.availability, .implemented, "\(route)")
        }
        XCTAssertEqual(SettingsRegistry.destination(for: .account(.email))?.availability, .capabilityUnavailable)
    }

    // MARK: Phase 6 — decision-gated pages show real data

    func testConnectorProvidersDecodeLiveShapeAndNeverClaimAvailability() throws {
        let value = try json(#"[{"providerId":"modula.github","displayName":"GitHub","configuredStatus":"not-configured","operational":false,"privacySummary":"After permission.","capabilities":["identity.profile.read"],"extra":1}]"#)
        let providers = try GreenfieldValueDecoder.decode([ConnectorProvider].self, from: value)
        XCTAssertEqual(providers.first?.canConnect, false)
        XCTAssertEqual(providers.first?.statusLabel, "Not set up on Modula’s servers yet")
        XCTAssertEqual(ConnectorsSettingsView.connectionTitle(try json(#"{"displayName":"Work GitHub"}"#)), "Work GitHub")
    }

    func testPasskeyCreationNeedsMatchingAssociation() {
        XCTAssertFalse(PasskeySupport.nativeCreationReady(bundleID: "digital.modula.app.native", hasEntitlement: true))
        XCTAssertFalse(PasskeySupport.nativeCreationReady(bundleID: "digital.modula.app", hasEntitlement: false))
        XCTAssertTrue(PasskeySupport.nativeCreationReady(bundleID: "digital.modula.app", hasEntitlement: true))
    }
}
