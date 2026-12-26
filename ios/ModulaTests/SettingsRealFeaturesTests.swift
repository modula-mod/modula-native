import XCTest
@testable import Modula

/// A download that never leaves the device: writes known bytes to a
/// temporary file, like the real downloader's result.
private struct StubAttachmentDownloader: AttachmentRemoteDownloading {
    func download(from url: URL) async throws -> URL {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("stub-download-\(UUID().uuidString)")
        try Data(repeating: 7, count: 64).write(to: destination)
        return destination
    }
}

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
        XCTAssertEqual(QuietHoursWindow.stored(defaults), QuietHoursWindow(enabled: true, startMinutes: 21 * 60 + 30, endMinutes: 6 * 60 + 30, timezoneIdentifier: "Europe/London"))
        QuietHoursWindow.mirror(
            PushPreferences.QuietHours(enabled: false, start: "23:00", end: "08:00", timezone: "UTC"),
            defaults: defaults
        )
        XCTAssertEqual(QuietHoursWindow.stored(defaults), QuietHoursWindow(enabled: false, startMinutes: 23 * 60, endMinutes: 8 * 60, timezoneIdentifier: "UTC"))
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
        XCTAssertTrue(CreatorInsightsView.untrackedLabel(insights.notTracked).contains("identity views"))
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

    /// Downloads is not a detour around a post's audience: provenance
    /// travels with the file, legacy files are blocked for export, a
    /// conflict stays blocked, and the purge takes the index with it.
    func testDownloadsProvenanceGatesExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-prov-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivateFileStore(domain: .attachmentDownloads, rootURL: root)
        let index = DownloadedMediaIndex(store: store)
        func item(_ name: String) -> DownloadedMedia? { index.list().first { $0.filename == name } }

        // A legacy index, written before provenance existed, and a
        // file with no entry at all: listed, viewable, never shared.
        try store.saveData(Data(repeating: 1, count: 10), filename: "legacy.pdf")
        try store.saveData(Data(#"{"legacy.pdf":{"title":"Old.pdf","kind":"pdf","savedAt":0}}"#.utf8),
                           filename: DownloadedMediaIndex.indexFilename)
        try store.saveData(Data(repeating: 2, count: 10), filename: "stray.docx")
        XCTAssertEqual(item("legacy.pdf")?.title, "Old.pdf")
        XCTAssertEqual(item("legacy.pdf")?.shareGate, .blocked)
        XCTAssertEqual(item("legacy.pdf")?.availableMenuActions, [.delete])
        XCTAssertEqual(item("stray.docx")?.shareGate, .blocked)

        // Opening the legacy file from its post gives it that source,
        // keeping its original saved date; the gate is the post's.
        index.record(filename: "legacy.pdf", title: "Old.pdf", kind: "pdf", mimeType: "application/pdf",
                     provenance: .post("p1"), at: Date(timeIntervalSince1970: 9_999))
        XCTAssertEqual(item("legacy.pdf")?.shareGate, .post("p1"))
        XCTAssertEqual(item("legacy.pdf")?.availableMenuActions, [.share, .delete])
        XCTAssertNotEqual(item("legacy.pdf")?.savedAt, Date(timeIntervalSince1970: 9_999))

        // The same source again changes nothing; a different one is a
        // sticky conflict, blocked however often it is re-opened.
        index.record(filename: "legacy.pdf", title: nil, kind: "pdf", mimeType: nil, provenance: .post("p1"))
        XCTAssertEqual(item("legacy.pdf")?.shareGate, .post("p1"))
        index.record(filename: "legacy.pdf", title: nil, kind: "pdf", mimeType: nil, provenance: .post("p2"))
        XCTAssertEqual(item("legacy.pdf")?.provenance, .conflicting)
        XCTAssertEqual(item("legacy.pdf")?.shareGate, .blocked)
        index.record(filename: "legacy.pdf", title: nil, kind: "pdf", mimeType: nil, provenance: .post("p1"))
        XCTAssertEqual(item("legacy.pdf")?.shareGate, .blocked, "a conflict is never quietly re-established")

        // Own mail is the one recorded established source; a blocked,
        // empty or merely established gate records nothing.
        try store.saveData(Data(repeating: 3, count: 10), filename: "mail.pdf")
        index.record(filename: "mail.pdf", title: "Mail.pdf", kind: "pdf", mimeType: nil, provenance: .ownFile)
        XCTAssertEqual(item("mail.pdf")?.shareGate, .ownFile)
        XCTAssertNil(DownloadProvenance(gate: .blocked))
        XCTAssertNil(DownloadProvenance(gate: .established),
                     "an everyone story was safe on that screen, not for ever")
        XCTAssertNil(DownloadProvenance(gate: .post("  ")))
        XCTAssertEqual(DownloadProvenance(gate: .post("p9")), .post("p9"))

        // The account-change purge: files and index go together, so a
        // later file under the same name inherits no source or title.
        _ = try index.removeAll()
        XCTAssertTrue(index.list().isEmpty)
        try store.saveData(Data(repeating: 4, count: 10), filename: "mail.pdf")
        XCTAssertEqual(item("mail.pdf")?.shareGate, .blocked)
        XCTAssertNotEqual(item("mail.pdf")?.title, "Mail.pdf")
    }

    /// The manager itself records the source, on a fresh download and
    /// on a cached legacy file alike.
    func testDownloadManagerRecordsProvenance() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-mgr-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivateFileStore(domain: .attachmentDownloads, rootURL: root)
        let manager = AttachmentDownloadManager(store: store, downloader: StubAttachmentDownloader())
        let attachment = ModulaAttachment(
            id: "att-1", kind: .pdf, remoteURL: URL(string: "https://modula.digital/f.pdf"),
            mimeType: "application/pdf", filename: "Contract.pdf")
        _ = try await manager.download(attachment, provenance: .post("p7"))
        var listed = await manager.listDownloads()
        XCTAssertEqual(listed.first?.shareGate, .post("p7"))
        XCTAssertEqual(listed.first?.title, "Contract.pdf")

        // A file already on disk with no entry: the cached read records
        // the caller's source instead of leaving it unprovenanced.
        let legacy = ModulaAttachment(
            id: "att-2", kind: .pdf, remoteURL: URL(string: "https://modula.digital/g.pdf"),
            mimeType: "application/pdf", filename: "Old.pdf")
        try store.saveData(Data(repeating: 5, count: 10), filename: "att-2.pdf")
        _ = await manager.cachedURL(for: legacy, provenance: .post("p8"))
        listed = await manager.listDownloads()
        XCTAssertEqual(listed.first { $0.filename == "att-2.pdf" }?.shareGate, .post("p8"))

        // Removing an attachment removes its index entry too.
        try await manager.remove(attachment)
        listed = await manager.listDownloads()
        XCTAssertNil(listed.first { $0.title == "Contract.pdf" })
    }

    func testLocalFilePreviewIsHonestAboutWhatItShows() {
        func kind(_ name: String) -> ModulaLocalFilePreviewKind {
            ModulaLocalFilePreviewKind.resolve(URL(fileURLWithPath: "/tmp/\(name)"))
        }
        XCTAssertEqual(kind("a.pdf"), .pdf)
        XCTAssertEqual(kind("a.DOCX"), .document)
        XCTAssertEqual(kind("a.txt"), .document)
        XCTAssertEqual(kind("a.jpg"), .image)
        XCTAssertEqual(kind("a.mov"), .video)
        XCTAssertEqual(kind("a.m4a"), .audio)
        XCTAssertEqual(kind("a.zip"), .unsupported)
        XCTAssertEqual(kind("a.html"), .unsupported)
        XCTAssertEqual(kind("a"), .unsupported)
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
        // The real app, entitlement declared, file published: ready.
        XCTAssertTrue(PasskeySupport.nativeCreationReady(
            bundleID: "digital.modula.app.native", hasEntitlement: true, associationPublished: true))
        // The file is prepared but not published today, so the same
        // build fails closed rather than offering a button iOS refuses.
        XCTAssertFalse(PasskeySupport.nativeCreationReady(
            bundleID: "digital.modula.app.native", hasEntitlement: true, associationPublished: false))
        XCTAssertFalse(PasskeySupport.nativeCreationReady(
            bundleID: "digital.modula.app.native", hasEntitlement: false, associationPublished: true))
        // The bundle an older constant wrongly named, and the test and
        // extension bundles, are never this app.
        for bundle in ["digital.modula.app", "digital.modula.app.native.ModulaTests",
                       "digital.modula.app.native.liveactivities"] {
            XCTAssertFalse(PasskeySupport.nativeCreationReady(
                bundleID: bundle, hasEntitlement: true, associationPublished: true), bundle)
        }
        XCTAssertFalse(PasskeySupport.nativeCreationReady(
            bundleID: "digital.modula.app.native", teamID: "OTHERTEAM1",
            hasEntitlement: true, associationPublished: true))
        XCTAssertEqual(PasskeySupport.expectedAppID, "M29V4ZGUNK.digital.modula.app.native")
    }
}

// MARK: - Settings audit S01/S05: typed allowlist device export / restore

@MainActor
final class DeviceSettingsBackupTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "modula.tests.device-backup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func plist(_ payload: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
    }

    private func file(version: Int = DeviceSettingsBackup.currentVersion,
                      values: [String: Any],
                      extra: [String: Any] = [:]) throws -> Data {
        var payload: [String: Any] = ["format": "modula.device-settings", "version": version, "values": values]
        for (key, value) in extra { payload[key] = value }
        return try plist(payload)
    }

    /// S01 fixture: a device full of private activity exports none of it.
    func testExportContainsOnlyAllowlistedSafePreferences() throws {
        let defaults = makeDefaults()
        let secrets: [String: Any] = [
            "messages.inbox.previewLines.v1": Data("decrypted-e2ee-text".utf8),
            "messages.drafts.v1": "unsent draft",
            "messages.scheduled.v1": "scheduled secret",
            "messages.pinnedMessages.v1": "pinned excerpt",
            "messages.lockedChats.v1": ["chat-1"],
            "messages.hidden.v1": ["chat-2"],
            "messages.nicknames.v1": ["chat-1": "nickname"],
            "messages.v2.disabled": true,
            "browser.history.v1": ["https://example.com/private"],
            "browser.extensions.installed": ["ext-1"],
            "search.saved.v1": ["private query"],
            "composer.mascot.assistant.context": "name, birthday, notes",
            "composer.mascot.assistant.rules": "rules",
            "composer.mascot.assistant.autoSend": true,
            "board.mood.v1": "mood",
            "community.local.settings": Data("blocked words".utf8),
            "calls.notes.v1": "call note",
            "push.registeredDeviceID": "voip-id",
            "reels.remix.drafts.v1": Data("remix".utf8),
            "saved.folders.v1": ["folder"],
            "moliboo.care.v1.pip": "care",
            "activity.dismissed.v1": ["event-1"],
            // Device settings that are still never exported: a restore must not widen an
            // audience, re-enable link previews, or keep photo location metadata.
            ModulaPreferences.Key.creatorDefaultAudience: "close",
            ModulaPreferences.Key.chatsLinkPreviews: false,
            ModulaPreferences.Key.mediaSaveOriginals: true,
            ModulaPreferences.Key.sharingIncludeHandle: true,
            ModulaPreferences.Key.focusFilterActive: true,
            ModulaPreferences.Key.labsVerboseLogging: true,
        ]
        for (key, value) in secrets { defaults.set(value, forKey: key) }
        defaults.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        defaults.set("high", forKey: ModulaPreferences.Key.mediaVideoQuality)
        defaults.set(1.5, forKey: ModulaPreferences.Key.audioVoicePlaybackSpeed)
        // A corrupt stored value is dropped, not exported.
        defaults.set("ultra", forKey: ModulaPreferences.Key.cameraFormat)

        let export = try DeviceSettingsBackup.exportData(defaults)
        XCTAssertEqual(export.count, 3)
        let text = String(decoding: export.data, as: UTF8.self)
        for key in secrets.keys { XCTAssertFalse(text.contains(key), "export leaked \(key)") }
        for fragment in ["decrypted-e2ee-text", "unsent draft", "scheduled secret", "private query",
                         "birthday", "voip-id", "example.com"] {
            XCTAssertFalse(text.contains(fragment), "export leaked \(fragment)")
        }
        let plan = try DeviceSettingsBackup.plan(from: export.data)
        XCTAssertEqual(Set(plan.items.map(\.key)),
                       [ModulaPreferences.Key.batteryDataSaver, ModulaPreferences.Key.mediaVideoQuality,
                        ModulaPreferences.Key.audioVoicePlaybackSpeed])
    }

    func testSchemaHasNoContentAccountOrProtectionKeys() {
        let banned = ["messages.", "browser.", "search.", "board.", "calls.", "community.", "reels.",
                      "saved.", "moliboo.", "activity.", "composer.", "home.", "chat.", "display.",
                      "push.", "e2ee", "lock", "token", "secret", "audience", "linkPreviews",
                      "saveOriginals", "extension", "disabled", "autoSend", "quietHours", "digests", "labs"]
        for field in DeviceSettingsBackup.fields {
            for fragment in banned {
                // Dotted fragments name a key COMPONENT: "board." must
                // catch settings.board.x, not settings.keyboard.x.
                let hit = fragment.hasSuffix(".")
                    ? field.key.hasPrefix(fragment) || field.key.contains("." + fragment)
                    : field.key.contains(fragment)
                XCTAssertFalse(hit, "\(field.key) contains \(fragment)")
            }
        }
        XCTAssertEqual(Set(DeviceSettingsBackup.fields.map(\.key)).count, DeviceSettingsBackup.fields.count)
    }

    func testRoundTripAppliesOnlyListedSettings() throws {
        let source = makeDefaults()
        source.set(false, forKey: ModulaPreferences.Key.timeRelative)
        source.set("imperial", forKey: ModulaPreferences.Key.unitsDistance)
        let plan = try DeviceSettingsBackup.plan(from: DeviceSettingsBackup.exportData(source).data)
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertNotNil(plan.exportedAt)

        let target = makeDefaults()
        target.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        target.set("keep me", forKey: "messages.drafts.v1")
        XCTAssertEqual(try DeviceSettingsBackup.apply(plan, into: target), 2)
        XCTAssertEqual(target.object(forKey: ModulaPreferences.Key.timeRelative) as? Bool, false)
        XCTAssertEqual(target.string(forKey: ModulaPreferences.Key.unitsDistance), "imperial")
        // Absent from the file: untouched, including data a restore must never reach.
        XCTAssertEqual(target.object(forKey: ModulaPreferences.Key.batteryDataSaver) as? Bool, true)
        XCTAssertEqual(target.string(forKey: "messages.drafts.v1"), "keep me")
    }

    /// S05 crafted files: every one is rejected whole, before any write.
    func testCraftedFilesAreRejected() throws {
        let safe = ModulaPreferences.Key.batteryDataSaver
        let cases: [(String, Data)] = [
            ("version 1", try file(version: 1, values: [safe: true])),
            ("future version", try file(version: 99, values: [safe: true])),
            ("scheduled injection", try file(values: [safe: true, "messages.scheduled.v1": "send this"])),
            ("e2ee disable", try file(values: ["messages.v2.disabled": true])),
            ("chat locks", try file(values: ["messages.lockedChats.v1": [String]() ])),
            ("assistant autoSend", try file(values: ["composer.mascot.assistant.autoSend": true])),
            ("extensions", try file(values: ["browser.extensions.installed": ["ext"]])),
            ("audience widening", try file(values: [ModulaPreferences.Key.creatorDefaultAudience: "public"])),
            ("unknown top level", try file(values: [safe: true], extra: ["accountID": "someone"])),
            ("integer is not bool", try file(values: [safe: 1])),
            ("string is not bool", try file(values: [safe: "yes"])),
            ("choice outside set", try file(values: [ModulaPreferences.Key.mediaVideoQuality: "ultra"])),
            ("number out of range", try file(values: [ModulaPreferences.Key.audioVoicePlaybackSpeed: 40.0])),
            ("bool is not number", try file(values: [ModulaPreferences.Key.audioVoicePlaybackSpeed: true])),
            ("empty values", try file(values: [:])),
            ("wrong format", try plist(["format": "other", "version": 2, "values": [safe: true]])),
            ("not a plist", Data("hello".utf8)),
            ("oversized", Data(repeating: 65, count: DeviceSettingsBackup.maxBytes + 1)),
        ]
        for (name, data) in cases {
            XCTAssertThrowsError(try DeviceSettingsBackup.plan(from: data), name)
        }
    }

    func testVersionOneIsNamedAsUnsupported() throws {
        XCTAssertThrowsError(try DeviceSettingsBackup.plan(from: file(version: 1, values: ["board.mood.v1": "x"]))) { error in
            XCTAssertEqual(error as? DeviceSettingsBackup.BackupError, .unsupportedVersion(1))
        }
    }

    func testRollbackRestoresPreviousValuesOnMismatch() throws {
        let defaults = makeDefaults()
        defaults.set(true, forKey: ModulaPreferences.Key.timeRelative)
        let plan = try DeviceSettingsBackup.plan(from: file(values: [
            ModulaPreferences.Key.timeRelative: false,
            ModulaPreferences.Key.batteryDataSaver: true,
        ]))
        XCTAssertThrowsError(try DeviceSettingsBackup.apply(plan, into: defaults) { defaults, key, value in
            // One write lands wrong; the whole restore must be put back.
            defaults.set(key == ModulaPreferences.Key.batteryDataSaver ? "wrong" : value, forKey: key)
        }) { error in
            XCTAssertEqual(error as? DeviceSettingsBackup.BackupError, .applyFailed)
        }
        XCTAssertEqual(defaults.object(forKey: ModulaPreferences.Key.timeRelative) as? Bool, true)
        XCTAssertNil(defaults.object(forKey: ModulaPreferences.Key.batteryDataSaver))
    }

    func testAccountSwitchPurgeCoversAuditGaps() {
        let keys = Set(AccountScopedDefaultsPurge.accountKeys)
        for key in ["reels.remix.drafts.v1", "reels.series.v1", "reels.retention.v1", "activity.dismissed.v1",
                    "messages.hidden.v1", "messages.archived.v1", "messages.lastRead.v1",
                    "messages.outgoingColor.v1", "community.local.settings",
                    "composer.mascot.assistant.context", "composer.mascot.assistant.rules",
                    "composer.mascot.assistant.autoSend", "composer.mascot.assistant.enabled",
                    "composer.mascot.assistant.kind", "moliboo.modes.conversations",
                    "settings.quietHours.manualActive", "settings.quietHours.manualUntil",
                    "messages.inbox.previewLines.v1"] {
            XCTAssertTrue(keys.contains(key), "purge missing \(key)")
        }
    }

    /// Decrypted / disappearing text must never reach plaintext defaults again.
    func testPreviewCacheNeverPersistsMessageText() {
        InboxChatPreviewCache.clear()
        let message = Message(id: "m-e2ee", conversationID: "chat-e2ee", sender: MessagingFixtures.sophia,
                              body: .text("decrypted secret"), sentAt: MessagingFixtures.now,
                              delivery: .sent, isOwn: false)
        InboxChatPreviewCache.remember(conversationID: "chat-e2ee", messages: [message])
        XCTAssertNil(UserDefaults.standard.object(forKey: "messages.inbox.previewLines.v1"))
        InboxChatPreviewCache.clear()
    }

    func testPreviewCacheDropsExpiredDisappearingMessages() {
        InboxChatPreviewCache.clear()
        var expired = Message(id: "m-old", conversationID: "chat-ttl", sender: MessagingFixtures.sophia,
                              body: .text("gone"), sentAt: Date(timeIntervalSinceNow: -3600),
                              delivery: .sent, isOwn: false)
        expired.expiresAt = Date(timeIntervalSinceNow: -60)
        let live = Message(id: "m-live", conversationID: "chat-ttl", sender: MessagingFixtures.sophia,
                           body: .text("still here"), sentAt: Date(), delivery: .sent, isOwn: false)
        let conversation = Conversation(id: "chat-ttl", kind: .direct, participants: [MessagingFixtures.sophia],
                                        lastMessage: nil, unreadCount: 0, updatedAt: Date(), titleOverride: nil)
        XCTAssertEqual(InboxChatPreviewCache.build(conversation: conversation, messages: [expired, live]).map(\.text),
                       ["still here"])
        InboxChatPreviewCache.clear()
    }
    /// Review 6285738877 Blocking 1: the live singleton, not just its defaults.
    /// With auto-send on it can post as the user, so nothing may survive.
    func testAssistantSharedStoreDoesNotSurviveAccountChange() {
        let store = MascotAssistantStore.shared
        store.enabled = true
        store.autoSend = true
        store.kindRaw = "previous-account-kind"
        store.rules = [.fresh(keywords: ["zebra-secret"])]
        store.context = MascotUserContext(name: "Previous", bio: "private bio", notes: "private notes")
        store.persistRules()
        store.persistContext()

        store.resetForAccountChange()

        XCTAssertFalse(store.enabled)
        XCTAssertFalse(store.autoSend)
        XCTAssertEqual(store.kindRaw, ModulaMascotSettings.off, "no Pip assistant default (A0)")
        XCTAssertNil(store.match(in: "zebra-secret"))
        XCTAssertTrue(store.context.isEmpty)
        // The didSets wrote defaults on the way through; none may be left behind.
        for key in [MascotAssistantSettings.enabledKey, MascotAssistantSettings.kindKey,
                    MascotAssistantSettings.autoSendKey, MascotAssistantSettings.rulesKey,
                    MascotAssistantSettings.contextKey] {
            XCTAssertNil(UserDefaults.standard.object(forKey: key), "assistant key survived: \(key)")
        }
    }

    func testEmptyExportIsExplainedAndVersionCopySplitsOlderFromNewer() {
        XCTAssertThrowsError(try DeviceSettingsBackup.exportData(makeDefaults())) { error in
            XCTAssertEqual(error as? DeviceSettingsBackup.BackupError, .nothingToExport)
        }
        XCTAssertTrue(DeviceSettingsBackup.BackupError.unsupportedVersion(1).userMessage.contains("older"))
        XCTAssertTrue(DeviceSettingsBackup.BackupError.unsupportedVersion(99).userMessage.contains("newer"))
        XCTAssertFalse(DeviceSettingsBackup.BackupError.unsupportedVersion(99).userMessage.contains("older"))
    }

    // MARK: Preview revalidation (review 6285738877 Blocking 3)

    private func previewConversation(id: String, snippet: MessagePreview? = nil,
                                     ttl: Int? = nil) -> Conversation {
        Conversation(id: id, kind: .direct, participants: [MessagingFixtures.sophia],
                     lastMessage: snippet, unreadCount: 0, updatedAt: Date(), titleOverride: nil,
                     disappearingTtlSeconds: ttl)
    }

    private func previewMessage(_ id: String, _ chat: String, _ text: String, at: Date) -> Message {
        Message(id: id, conversationID: chat, sender: MessagingFixtures.sophia,
                body: .text(text), sentAt: at, delivery: .sent, isOwn: false)
    }

    /// A line remembered while live, read back after its deadline with no thread
    /// loaded: neither the line nor the same message's snippet may show.
    func testRememberedPreviewLineExpiresInMemoryAndSnippetDoesNotReviveIt() {
        InboxChatPreviewCache.clear()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var message = previewMessage("m-ttl", "chat-expiry", "disappearing", at: start)
        message.expiresAt = start.addingTimeInterval(60)
        InboxChatPreviewCache.remember(conversationID: "chat-expiry", messages: [message], now: start)
        let conversation = previewConversation(
            id: "chat-expiry",
            snippet: MessagePreview(id: "m-ttl", body: "disappearing", sentAt: start, senderID: nil))
        XCTAssertEqual(InboxChatPreviewCache.lines(for: conversation, messages: [], now: start).map(\.text),
                       ["disappearing"])
        XCTAssertEqual(InboxChatPreviewCache.lines(for: conversation, messages: [],
                                                   now: start.addingTimeInterval(61)), [])
        InboxChatPreviewCache.clear()
    }

    /// All-expired and all-deleted loaded threads preview as empty, and the stale
    /// snippet stays suppressed once the thread is no longer loaded.
    func testAllExpiredOrDeletedThreadClearsPreviewAndSnippet() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for deleted in [false, true] {
            InboxChatPreviewCache.clear()
            let chat = deleted ? "chat-deleted" : "chat-all-expired"
            var message = previewMessage("m-gone", chat, "gone", at: start)
            if deleted { message.isDeleted = true } else { message.expiresAt = start.addingTimeInterval(-1) }
            let conversation = previewConversation(
                id: chat,
                snippet: MessagePreview(id: "m-gone", body: "gone", sentAt: start, senderID: nil))
            XCTAssertEqual(InboxChatPreviewCache.lines(for: conversation, messages: [message], now: start), [])
            XCTAssertEqual(InboxChatPreviewCache.lines(for: conversation, messages: [], now: start), [])
        }
        InboxChatPreviewCache.clear()
    }

    /// A deletion inside a still-live thread changes the visible tail, so no
    /// cache hit can return the pre-deletion lines.
    func testPreviewCacheHitCannotReturnDeletedLine() {
        InboxChatPreviewCache.clear()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let keep = previewMessage("m-keep", "chat-hit", "keep", at: start)
        var gone = previewMessage("m-gone", "chat-hit", "gone", at: start.addingTimeInterval(1))
        let conversation = previewConversation(id: "chat-hit")
        XCTAssertEqual(InboxChatPreviewCache.lines(for: conversation, messages: [keep, gone], now: start).map(\.text),
                       ["keep", "gone"])
        gone.isDeleted = true
        XCTAssertEqual(InboxChatPreviewCache.lines(for: conversation, messages: [keep, gone], now: start).map(\.text),
                       ["keep"])
        InboxChatPreviewCache.clear()
    }

    /// Snippet-only chats: the disappearing timer and a server-blanked deleted
    /// body both suppress the snippet (and any remembered line for it).
    func testSnippetTimerAndBlankedDeletedBodyAreSuppressed() {
        InboxChatPreviewCache.clear()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let timed = previewConversation(
            id: "chat-snippet-ttl",
            snippet: MessagePreview(id: "m1", body: "timed", sentAt: start, senderID: nil), ttl: 60)
        XCTAssertEqual(InboxChatPreviewCache.lines(for: timed, messages: [], now: start).map(\.text), ["timed"])
        XCTAssertEqual(InboxChatPreviewCache.lines(for: timed, messages: [],
                                                   now: start.addingTimeInterval(61)), [])

        let live = previewConversation(
            id: "chat-snippet-deleted",
            snippet: MessagePreview(id: "m2", body: "before", sentAt: start, senderID: nil))
        XCTAssertEqual(InboxChatPreviewCache.lines(for: live, messages: [], now: start).map(\.text), ["before"])
        let blanked = previewConversation(
            id: "chat-snippet-deleted",
            snippet: MessagePreview(id: "m2", body: "", sentAt: start, senderID: nil))
        XCTAssertEqual(InboxChatPreviewCache.lines(for: blanked, messages: [], now: start), [])
        InboxChatPreviewCache.clear()
    }
}

// MARK: - S12 root summaries

/// Settings S12: one Battery & Data name with a summary that names each
/// independent switch, and a companion card that can only show the acting
/// identity's bonded Genesis record.
@MainActor
final class SettingsS12RootSummaryTests: XCTestCase {

    func testBatteryDataSummaryNamesEachIndependentSwitch() {
        XCTAssertEqual(SettingsBatteryDataSummary.title, "Battery & Data")
        // The shipped defaults: Data Saver off, the Low Power pause on. The
        // old root said "Power Saving: Off" for exactly this state.
        XCTAssertEqual(SettingsBatteryDataSummary.subtitle(dataSaver: false, pauseAutoplayOnLowPower: true),
                       "Data saver off · Low Power pause on")
        XCTAssertEqual(SettingsBatteryDataSummary.subtitle(dataSaver: true, pauseAutoplayOnLowPower: false),
                       "Data saver on · Low Power pause off")
        XCTAssertEqual(SettingsBatteryDataSummary.subtitle(dataSaver: true, pauseAutoplayOnLowPower: true),
                       "Data saver on · Low Power pause on")
        XCTAssertEqual(SettingsBatteryDataSummary.subtitle(dataSaver: false, pauseAutoplayOnLowPower: false),
                       "Data saver off · Low Power pause off")
    }

    func testBatteryDataTitleMatchesTheRegistryDestination() {
        XCTAssertEqual(SettingsRegistry.destination(for: .battery(.root))?.title,
                       SettingsBatteryDataSummary.title)
    }

    /// A Genesis record in the live server shape (DNA, no canon character),
    /// with the fields a test needs to vary.
    private func companion(
        name: JSONValue = .string("Miso"),
        characterKey: JSONValue = .null,
        characterName: JSONValue = .null,
        body: String = "puff",
        palette: [String] = ["#FFD45C", "#FF9E7A", "#7A5CFF"]
    ) throws -> MolibooGenesisCompanion {
        var colours: [String: JSONValue] = ["name": .string("dawn")]
        for (key, hex) in zip(["primary", "secondary", "accent"], palette) {
            colours[key] = .string(hex)
        }
        return try XCTUnwrap(MolibooGenesisCompanion(json: .object([
            "registryId": .string("MLB-GEN-018e0000-0000-7000-8000-000000000002"),
            "name": name,
            "characterKey": characterKey,
            "characterName": characterName,
            "origin": .string("Modula Genesis"),
            "bond": .string("Original"),
            "transferStatus": .string("non-transferable"),
            "dna": .object([
                "appearance": .object([
                    "body": .string(body),
                    "silhouette": .string("round"),
                    "eyes": .string("sparkle"),
                    "palette": .object(colours),
                ]),
                "lineage": .object(["family": .string("Unique lineage")]),
            ]),
        ])))
    }

    private func card(
        accountID: String? = "account-a",
        storeAccountID: String? = "account-a",
        phase: MolibooGenesisLoadPhase? = .loaded,
        companion: MolibooGenesisCompanion? = nil
    ) -> SettingsCompanionCardPresentation {
        SettingsCompanionCard.presentation(
            accountID: accountID, storeAccountID: storeAccountID,
            phase: phase, companion: companion)
    }

    func testBondedCompanionShowsItsOwnNameAndDNAColours() throws {
        let shown = card(companion: try companion())
        XCTAssertEqual(shown.eyebrow, "MOLIBOO · YOUR COMPANION")
        XCTAssertEqual(shown.title, "Miso")
        XCTAssertEqual(shown.subtitle, "Unique lineage · Studio and sounds", "no wardrobe promise: DNA dressing is not ready")
        XCTAssertEqual(shown.dnaPalette,
                       ["#FFD45C", "#FF9E7A", "#7A5CFF"].compactMap { MolibooRGB(hex: $0) })
        XCTAssertEqual(shown.action, .openMoliboo)
        // The DNA itself is the face; the body word is a form, not the
        // canon Puff, and there is no default face to fall back to.
        XCTAssertEqual(shown.dna?.body, "puff")
    }

    func testUnnamedCompanionIsNotGivenAnInventedName() throws {
        let shown = card(companion: try companion(name: .null))
        XCTAssertEqual(shown.title, "Your Moliboo")
        XCTAssertEqual(shown.subtitle, "Not named yet · Meet them in Moliboo")
        XCTAssertFalse(shown.dnaPalette.isEmpty)
    }

    func testCharacterKeyNeverBecomesTheFace() throws {
        // A0: even a record carrying a canon key draws its own DNA,
        // never that character, and the chosen name wins.
        let shown = card(companion: try companion(
            characterKey: .string("ember"), characterName: .string("Ember")))
        XCTAssertEqual(shown.dna?.body, "puff")
        XCTAssertEqual(shown.title, "Miso")
        XCTAssertFalse(shown.subtitle.contains("wardrobe"))
    }

    func testMalformedDNAColoursAreDroppedNotGuessed() throws {
        let shown = card(companion: try companion(palette: ["#FFD45C", "sunny", "#12345"]))
        XCTAssertEqual(shown.dnaPalette, [MolibooRGB(hex: "#FFD45C")].compactMap { $0 })
    }

    func testPreviousIdentitysCompanionNeverShows() throws {
        let shown = card(accountID: "account-b", storeAccountID: "account-a",
                         companion: try companion())
        XCTAssertEqual(shown.title, "Your Moliboo")
        XCTAssertEqual(shown.subtitle, "Loading your companion…")
        XCTAssertNil(shown.dna)
        XCTAssertTrue(shown.dnaPalette.isEmpty)
    }

    func testLoadedCompanionSurvivesARefreshAndAFailedRefresh() throws {
        let record = try companion()
        XCTAssertEqual(card(phase: .loading, companion: record).title, "Miso")
        XCTAssertEqual(card(phase: .failed, companion: record).title, "Miso")
        XCTAssertEqual(card(phase: .failed, companion: record).action, .openMoliboo)
    }

    func testHonestStatesWithoutARecord() {
        let signedOut = card(accountID: nil, storeAccountID: nil, phase: nil)
        XCTAssertEqual(signedOut.eyebrow, "MOLIBOO")
        XCTAssertEqual(signedOut.subtitle, "Sign in to meet your companion")
        XCTAssertEqual(signedOut.action, .signIn)

        XCTAssertEqual(card(phase: .idle).subtitle, "Loading your companion…")
        XCTAssertEqual(card(phase: .loading).subtitle, "Loading your companion…")
        XCTAssertEqual(card(storeAccountID: nil, phase: nil).subtitle, "Loading your companion…")

        let failed = card(phase: .failed)
        XCTAssertEqual(failed.subtitle, "Couldn’t load your companion · Tap to try again")
        XCTAssertEqual(failed.action, .retry)
        XCTAssertEqual(failed.accessibilityHint, "Tries loading your companion again")

        XCTAssertEqual(card(phase: .notBorn).subtitle, "Not born yet")
        XCTAssertEqual(card(phase: .loaded).subtitle, "Not born yet")
        for shown in [signedOut, failed, card(phase: .notBorn)] {
            XCTAssertNil(shown.dna)
            XCTAssertTrue(shown.dnaPalette.isEmpty)
        }
    }
}

/// Addition-1 Step M correctness: the catalogue latest version can never be
/// presented as the installed version. The helper takes no latest version at
/// all, so the only way to show one would be to change its signature.
final class ModuleInstalledVersionTests: XCTestCase {
    func testAccountInstallationWins() {
        XCTAssertEqual(ModuleInstalledVersion.installed(installationVersion: "1.2.0",
                                                        activeReleaseVersion: "1.1.0",
                                                        manifestVersion: "1.0.0"), "1.2.0")
    }

    func testActiveReleaseBeforeBundledManifest() {
        XCTAssertEqual(ModuleInstalledVersion.installed(installationVersion: nil,
                                                        activeReleaseVersion: "1.1.0",
                                                        manifestVersion: "1.0.0"), "1.1.0")
        XCTAssertEqual(ModuleInstalledVersion.installed(installationVersion: "",
                                                        activeReleaseVersion: "1.1.0",
                                                        manifestVersion: "1.0.0"), "1.1.0")
    }

    func testBundledOnlyAndUnknown() {
        XCTAssertEqual(ModuleInstalledVersion.installed(installationVersion: nil,
                                                        activeReleaseVersion: nil,
                                                        manifestVersion: "1.0.0"), "1.0.0")
        XCTAssertNil(ModuleInstalledVersion.installed(installationVersion: nil,
                                                      activeReleaseVersion: nil,
                                                      manifestVersion: nil))
        XCTAssertNil(ModuleInstalledVersion.installed(installationVersion: "",
                                                      activeReleaseVersion: "",
                                                      manifestVersion: ""))
    }
}

/// Finds 60 + 63: tip reset queue, settings scope and current value.
final class Finds6063Tests: XCTestCase {
    func testTipResetIsQueuedOnceAndConsumedOnce() throws {
        let suite = "finds60.tips.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(ModulaTips.consumeResetPending(defaults: defaults))
        ModulaTips.requestReset(defaults: defaults)
        XCTAssertTrue(ModulaTips.suppressedThisLaunch, "nothing shows or records until the wipe")
        XCTAssertTrue(ModulaTips.consumeResetPending(defaults: defaults))
        XCTAssertFalse(ModulaTips.consumeResetPending(defaults: defaults), "one wipe, not one per launch")
    }

    func testScopeOnlyWhereVerified() {
        XCTAssertEqual(SettingsSearchDetail.scope(for: .appearance(.theme)), .thisPhone)
        XCTAssertEqual(SettingsSearchDetail.scope(for: .privacy(.appLock)), .thisPhone)
        XCTAssertEqual(SettingsSearchDetail.scope(for: .account(.root)), .identity)
        XCTAssertEqual(SettingsSearchDetail.scope(for: .notifications(.quietHours)), .identity)
        XCTAssertEqual(SettingsSearchDetail.scope(for: .notifications(.push)), .thisPhone)
        // Mixed roots and information pages claim nothing.
        XCTAssertNil(SettingsSearchDetail.scope(for: .privacy(.root)))
        XCTAssertNil(SettingsSearchDetail.scope(for: .notifications(.root)))
        XCTAssertNil(SettingsSearchDetail.scope(for: .dataStorage(.root)))
        XCTAssertNil(SettingsSearchDetail.scope(for: .about(.root)))
        XCTAssertNil(SettingsSearchDetail.scope(for: .root))
    }

    func testCurrentValuesAreNamedAndServerStateIsNeverGuessed() {
        var values = SettingsSearchDetail.Values()
        values.theme = "Dark"
        values.fontFamily = "Rounded"
        values.textSize = "Large"
        values.tabCount = 5
        values.dataSaver = true
        values.feedMode = "For You"
        XCTAssertEqual(SettingsSearchDetail.value(for: .appearance(.theme), values: values), "Now: Dark")
        XCTAssertEqual(SettingsSearchDetail.value(for: .appearance(.typography), values: values), "Now: Rounded · Large")
        XCTAssertEqual(SettingsSearchDetail.value(for: .appearance(.tabBar), values: values), "Now: 5 tabs")
        XCTAssertEqual(SettingsSearchDetail.value(for: .battery(.root), values: values), "Data Saver on")
        XCTAssertEqual(SettingsSearchDetail.value(for: .feed(.root), values: values), "Opens on: For You")
        XCTAssertNil(SettingsSearchDetail.value(for: .notifications(.quietHours), values: values),
                     "server state is not read from a local mirror")
        XCTAssertNil(SettingsSearchDetail.value(for: .appearance(.accent), values: values),
                     "an empty value states nothing")
    }

    func testSubtitlePutsScopeAndValueAfterTheBreadcrumb() {
        var values = SettingsSearchDetail.Values()
        values.theme = "System"
        XCTAssertEqual(
            SettingsSearchDetail.subtitle(crumb: "Settings › Appearance", registrySubtitle: "Light, dark or system",
                                          route: .appearance(.theme), values: values),
            "Settings › Appearance · This phone · Now: System")
        XCTAssertEqual(
            SettingsSearchDetail.subtitle(crumb: "Settings › Privacy", registrySubtitle: "People you have blocked",
                                          route: .privacy(.blocked), values: values),
            "Settings › Privacy · Your identity · People you have blocked")
        XCTAssertEqual(
            SettingsSearchDetail.subtitle(crumb: "Settings › Content", registrySubtitle: "Posts you kept",
                                          route: nil, values: values),
            "Settings › Content · Posts you kept", "top-level results keep their old line")
    }
}

// MARK: - Finds 134/136: Downloads actions you can see, toast account safety

@MainActor
final class Find134136Tests: XCTestCase {
    private func item(kind: String = "pdf", bytes: Int64 = 2_048) -> DownloadedMedia {
        DownloadedMedia(filename: "private-on-disk-name.pdf",
                        url: URL(fileURLWithPath: "/private/downloads/private-on-disk-name.pdf"),
                        title: "Contract.pdf", kind: kind, bytes: bytes,
                        savedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testDownloadsMenusShareOneOrderWithDeleteDestructiveAndLast() {
        // Both the visible ellipsis and the long-press menu iterate this
        // one list, so this order is the order of each.
        XCTAssertEqual(DownloadedMedia.menuActions, [.share, .delete])
        XCTAssertEqual(DownloadedMedia.menuActions.last, .delete)
        XCTAssertEqual(DownloadedMedia.menuActions.filter(\.isDestructive), [.delete])
    }

    func testDownloadsPreviewIsMetadataOnly() {
        let metadata = item().previewMetadata
        XCTAssertEqual(metadata.title, "Contract.pdf")
        XCTAssertEqual(metadata.kind, "PDF")
        XCTAssertEqual(metadata.size, ByteCountFormatter.string(fromByteCount: 2_048, countStyle: .file))
        XCTAssertEqual(metadata.savedAt, Date(timeIntervalSince1970: 1_700_000_000))
        // Nothing about where the private file lives reaches the preview.
        for field in [metadata.title, metadata.kind, metadata.size] {
            XCTAssertFalse(field.contains("private-on-disk-name"), field)
            XCTAssertFalse(field.contains("/private/"), field)
        }
        XCTAssertEqual(item(kind: "image").kindLabel, "Photo")
        XCTAssertEqual(item(kind: "voice").kindLabel, "Audio")
        XCTAssertEqual(item(kind: "something-else").kindLabel, "File")
    }

    func testAccountChangePurgesCurrentQueuePausedAndAction() {
        let center = ModulaToastCenter()
        var fired: [String] = []
        center.show("Archived chat", symbol: "archivebox", actionTitle: "Undo") { fired.append("current") }
        center.show("Activity dismissed", symbol: "bell", actionTitle: "Undo") { fired.append("queued") }
        center.setPaused(true)
        XCTAssertNotNil(center.current)
        XCTAssertTrue(center.paused)

        center.resetForAccountChange()

        XCTAssertNil(center.current)
        XCTAssertFalse(center.paused, "a paused toast must not hold the next account's timer")
        center.performAction()
        center.dismiss()
        XCTAssertNil(center.current, "the queued toast went with the account")
        XCTAssertTrue(fired.isEmpty, "no previous-account closure may fire")
    }

    func testDismissAlreadySleepingCannotLandAfterAccountChange() async throws {
        let center = ModulaToastCenter()
        var fired = false
        center.show("First", symbol: "checkmark.circle")
        center.show("Queued undo", symbol: "bell", actionTitle: "Undo") { fired = true }
        center.dismiss()  // the queued toast is now sleeping outside current and queue
        center.resetForAccountChange()
        center.show("Next account", symbol: "checkmark.circle")

        try await Task.sleep(for: .milliseconds(500))

        XCTAssertEqual(center.current?.message, "Next account",
                       "the sleeping toast is dropped, not re-queued behind the next account's")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(center.current)
        XCTAssertFalse(fired)
    }

    func testToastsWorkNormallyInTheNewGeneration() {
        let center = ModulaToastCenter()
        center.show("Saved", symbol: "checkmark.circle")
        let before = center.generation
        center.resetForAccountChange()
        XCTAssertEqual(center.generation, before + 1)

        var fired = false
        center.show("Saved", symbol: "checkmark.circle", actionTitle: "Undo") { fired = true }
        XCTAssertEqual(center.current?.count, 1, "same words, new account: no coalescing with the old toast")
        XCTAssertEqual(center.current?.generation, center.generation)
        center.performAction()
        XCTAssertTrue(fired)
        XCTAssertNil(center.current)
    }
}

/// 2026-12-14 Settings flow: the edge blur behind the root chrome is
/// measured, so its ramp can never fade through the title or the
/// pinned search capsule again (the hand-picked 0.45 held full
/// strength for barely half the chrome).
final class SettingsFlowFoundationTests: XCTestCase {
    func testBlurStaysSolidBehindStatusAndNavigationBar() {
        for safeTop: CGFloat in [0, 20, 47, 59, 62] {
            let solid = SettingsTopBlur.solidFraction(safeTop: safeTop)
                * SettingsTopBlur.totalHeight(safeTop: safeTop)
            XCTAssertEqual(solid, SettingsTopBlur.chromeHeight(safeTop: safeTop), accuracy: 0.001,
                           "safeTop \(safeTop): the ramp starts where the navigation bar ends")
            XCTAssertGreaterThan(SettingsTopBlur.solidFraction(safeTop: safeTop), 0.5)
            XCTAssertLessThan(SettingsTopBlur.solidFraction(safeTop: safeTop), 1)
        }
    }

    func testChromeIsStatusBarPlusNavigationBar() {
        XCTAssertEqual(SettingsTopBlur.chromeHeight(safeTop: 59), 59 + 44)
        XCTAssertEqual(SettingsTopBlur.totalHeight(safeTop: 59),
                       SettingsTopBlur.chromeHeight(safeTop: 59) + SettingsTopBlur.fade)
    }

    func testPullDownHeroExpandsAvatarFromCircleToFullBleedZeroCornerRadius() {
        let rest = ModulaIslandAvatarMorphMath.pullDownHero(
            pull: 0, restCoverHeight: 294, avatarSize: 88, containerWidth: 430, reduceMotion: false
        )
        XCTAssertFalse(rest.isActive)
        XCTAssertEqual(rest.cornerRadius, 44, accuracy: 0.001)

        let mid = ModulaIslandAvatarMorphMath.pullDownHero(
            pull: 55, restCoverHeight: 294, avatarSize: 88, containerWidth: 430, reduceMotion: false
        )
        XCTAssertTrue(mid.isActive)
        XCTAssertGreaterThan(mid.width, 88)
        XCTAssertLessThan(mid.width, 430)
        XCTAssertLessThan(mid.cornerRadius, 44)

        let full = ModulaIslandAvatarMorphMath.pullDownHero(
            pull: 120, restCoverHeight: 294, avatarSize: 88, containerWidth: 430, reduceMotion: false
        )
        XCTAssertTrue(full.isActive)
        XCTAssertEqual(full.width, 430, accuracy: 0.001)
        XCTAssertEqual(full.cornerRadius, 0, accuracy: 0.001)
        XCTAssertEqual(full.localTopY, -120, accuracy: 0.001, "Pinned to physical y = 0")
        XCTAssertEqual(full.blendGradientOpacity, 1, accuracy: 0.001)
    }

    func testDynamicIslandMetaballMorphAbsorbsAvatarAndSwapsTitle() {
        let rest = ModulaIslandAvatarMorphMath.islandMorph(
            scrollUp: 0, restAvatarCenterY: 294, avatarSize: 88, safeAreaTop: 62, containerWidth: 430, reduceMotion: false
        )
        XCTAssertTrue(rest.hasIsland)
        XCTAssertFalse(rest.isActive)
        XCTAssertEqual(rest.titleSwapProgress, 0, accuracy: 0.001)

        let bridging = ModulaIslandAvatarMorphMath.islandMorph(
            scrollUp: 225, restAvatarCenterY: 294, avatarSize: 88, safeAreaTop: 62, containerWidth: 430, reduceMotion: false
        )
        XCTAssertTrue(bridging.isActive)
        XCTAssertGreaterThan(bridging.metaballOpacity, 0.5)
        XCTAssertLessThan(bridging.diameter, 88)
        XCTAssertEqual(bridging.settingsTitleOpacity, 0, accuracy: 0.001, "Settings title clears before avatar passes through nav bar")

        let absorbed = ModulaIslandAvatarMorphMath.islandMorph(
            scrollUp: 300, restAvatarCenterY: 294, avatarSize: 88, safeAreaTop: 62, containerWidth: 430, reduceMotion: false
        )
        XCTAssertFalse(absorbed.isActive)
        XCTAssertTrue(absorbed.hidesInFlowAvatar)
        XCTAssertEqual(absorbed.titleSwapProgress, 1, accuracy: 0.001)
        XCTAssertEqual(absorbed.handleOpacity, 0, accuracy: 0.001)
    }
}

/// Finds E: muted/blocked search filters only loaded rows, keeps server
/// order, and its announcement is silent when not searching.
final class RelationshipListSearchTests: XCTestCase {
    private func item(_ id: String, _ name: String, _ handle: String) -> RelationshipListResponse.Item {
        .init(profileId: id, actorId: id, handle: handle, displayName: name, avatarUrl: nil, since: "")
    }

    func testSearchMatchesNameHandleDiacriticsAndEveryTerm() {
        let items = [item("1", "Ștefan Pop", "stefan"), item("2", "Ana Pop", "ana"), item("3", "Bob", "bob")]
        XCTAssertEqual(RelationshipListSearch.filtered(items, query: "").map(\.id), ["1", "2", "3"])
        XCTAssertEqual(RelationshipListSearch.filtered(items, query: "stefan").map(\.id), ["1"])
        XCTAssertEqual(RelationshipListSearch.filtered(items, query: "@ana pop").map(\.id), ["2"])
        XCTAssertTrue(RelationshipListSearch.filtered(items, query: "ana bob").isEmpty)
        XCTAssertEqual(RelationshipListSearch.filtered(items, query: "pop").map(\.id), ["1", "2"], "server order kept")
    }

    func testAnnouncementOnlyWhileSearching() {
        XCTAssertNil(RelationshipListSearch.announcement(matches: 3, total: 3, query: "  "))
        XCTAssertEqual(RelationshipListSearch.announcement(matches: 0, total: 3, query: "x"), "No matches in this list")
        XCTAssertEqual(RelationshipListSearch.announcement(matches: 1, total: 3, query: "x"), "1 of 3 accounts")
        XCTAssertEqual(RelationshipListSearch.announcement(matches: 1, total: 1, query: "x"), "1 of 1 account")
    }
}

/// Find 548: a legal reading place is a section identity in one exact
/// document version, never an offset and never a stale section.
final class LegalReadingPlaceTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "legal-reading-place-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testRoundTripAndClear() {
        let defaults = defaults()
        let document = LegalDocument.document(.privacy)
        let section = document.sections[1]
        LegalReadingPlaceStore.save(sectionID: section.id, document: document, defaults: defaults)
        XCTAssertEqual(LegalReadingPlaceStore.load(document: document, defaults: defaults)?.id, section.id)
        LegalReadingPlaceStore.clear(document: document, defaults: defaults)
        XCTAssertNil(LegalReadingPlaceStore.load(document: document, defaults: defaults))
    }

    func testUnknownSectionIsNotSavedOrOffered() {
        let defaults = defaults()
        let document = LegalDocument.document(.terms)
        LegalReadingPlaceStore.save(sectionID: "no-such-section", document: document, defaults: defaults)
        XCTAssertNil(LegalReadingPlaceStore.load(document: document, defaults: defaults))
        defaults.set([document.version, "removed"], forKey: LegalReadingPlaceStore.key(for: document.kind))
        XCTAssertNil(LegalReadingPlaceStore.load(document: document, defaults: defaults))
    }

    func testAnotherVersionIsNotOffered() {
        let defaults = defaults()
        let document = LegalDocument.document(.privacy)
        defaults.set(["0.0.0-old", document.sections[0].id], forKey: LegalReadingPlaceStore.key(for: document.kind))
        XCTAssertNil(LegalReadingPlaceStore.load(document: document, defaults: defaults))
    }

    func testPurgeFamilyCoversTheKey() {
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains(LegalReadingPlaceStore.keyPrefix))
    }
}


// MARK: - PostPresentationPreferences

@MainActor
final class PostPresentationPreferencesTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "PostPresentationPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testDefaultsAndPersistenceRoundTrip() {
        let defaults = makeDefaults()
        let store = PostPresentationPreferences(defaults: defaults)

        XCTAssertEqual(store.feedCardDensity, .cozy)
        XCTAssertEqual(store.mediaFraming, .rounded)
        XCTAssertEqual(store.composerActionOrder, ComposerQuickAction.defaultOrder)
        XCTAssertEqual(store.enabledComposerActions, ComposerQuickAction.defaultOrder)
        XCTAssertTrue(store.isDefault)

        store.feedCardDensity = .compact
        store.mediaFraming = .edgeToEdge
        XCTAssertTrue(store.setComposerAction(.schedule, enabled: false))
        store.moveComposerAction(.poll, direction: -2)
        XCTAssertFalse(store.isDefault)

        let reloaded = PostPresentationPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.feedCardDensity, .compact)
        XCTAssertEqual(reloaded.mediaFraming, .edgeToEdge)
        XCTAssertFalse(reloaded.isComposerActionEnabled(.schedule))
        XCTAssertEqual(reloaded.composerActionOrder, store.composerActionOrder)
        XCTAssertEqual(reloaded.composerActionOrder.firstIndex(of: .poll), 2)
    }

    func testCannotDisableLastComposerQuickAction() {
        let store = PostPresentationPreferences(defaults: makeDefaults())
        for action in ComposerQuickAction.defaultOrder.dropFirst() {
            XCTAssertTrue(store.setComposerAction(action, enabled: false))
        }
        XCTAssertEqual(store.enabledComposerActions, [.photo])
        XCTAssertFalse(store.setComposerAction(.photo, enabled: false))
        XCTAssertEqual(store.enabledComposerActions, [.photo])
    }

    func testOrderedEnabledComposerToolIDsFiltersAndPreservesExtensions() {
        let store = PostPresentationPreferences(defaults: makeDefaults())
        store.moveComposerAction(.poll, direction: -4) // move poll to front
        store.setComposerAction(.video, enabled: false)

        let available = ["photo", "video", "file", "poll", "media", "captionHelp", "forge.stickers"]
        let result = store.orderedEnabledComposerToolIDs(from: available)

        XCTAssertEqual(result.first, "poll")
        XCTAssertFalse(result.contains("video"))
        XCTAssertTrue(result.contains("photo"))
        XCTAssertEqual(Array(result.suffix(2)), ["captionHelp", "forge.stickers"])
    }

    func testResetRestoresDefaultsAndPersists() {
        let defaults = makeDefaults()
        let store = PostPresentationPreferences(defaults: defaults)
        store.feedCardDensity = .balanced
        store.mediaFraming = .edgeToEdge
        store.setComposerAction(.mention, enabled: false)
        store.moveComposerAction(from: 0, to: 3)
        XCTAssertFalse(store.isDefault)

        store.reset()
        XCTAssertTrue(store.isDefault)
        XCTAssertEqual(store.feedCardDensity, .cozy)
        XCTAssertEqual(store.mediaFraming, .rounded)
        XCTAssertEqual(store.composerActionOrder, ComposerQuickAction.defaultOrder)
        XCTAssertEqual(store.enabledComposerActions, ComposerQuickAction.defaultOrder)

        let reloaded = PostPresentationPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.isDefault)
    }

    func testPostPresentationRouteIsRegisteredAndAvailable() {
        XCTAssertEqual(SettingsEligibility.decision(forRoute: .appearance(.postPresentation), developerMode: false), .available)
        XCTAssertEqual(SettingsRegistry.destination(for: .appearance(.postPresentation))?.title, "Post & Media")
        XCTAssertNil(AppearanceSettingsView.anchor(for: .postPresentation))
    }
}
