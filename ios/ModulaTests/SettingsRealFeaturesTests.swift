import XCTest
@testable import Modula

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
                XCTAssertFalse(field.key.contains(fragment), "\(field.key) contains \(fragment)")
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
        XCTAssertEqual(store.kindRaw, ModulaMascotKind.pip.rawValue)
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
        XCTAssertEqual(shown.subtitle, "Unique lineage · Studio, wardrobe and sounds")
        XCTAssertEqual(shown.dnaPalette,
                       ["#FFD45C", "#FF9E7A", "#7A5CFF"].compactMap { MolibooRGB(hex: $0) })
        XCTAssertEqual(shown.action, .openMoliboo)
        // The DNA body word is a form, not the canon Puff, and there is no
        // default face to fall back to.
        XCTAssertNil(shown.kind)
    }

    func testUnnamedCompanionIsNotGivenAnInventedName() throws {
        let shown = card(companion: try companion(name: .null))
        XCTAssertEqual(shown.title, "Your Moliboo")
        XCTAssertEqual(shown.subtitle, "Not named yet · Meet them in Moliboo")
        XCTAssertFalse(shown.dnaPalette.isEmpty)
    }

    func testServerCharacterIsTheFaceEvenWhenPremium() throws {
        // Ember is a premium composer mascot. A bonded record naming it
        // must still draw Ember, never the entitlement fallback Pip, and
        // the chosen name still wins over the character name.
        let shown = card(companion: try companion(
            characterKey: .string("ember"), characterName: .string("Ember")))
        XCTAssertEqual(shown.kind, .ember)
        XCTAssertEqual(shown.title, "Miso")
        // A key this build cannot draw is no face, not a guessed one.
        let unknown = card(companion: try companion(characterKey: .string("not-a-kind")))
        XCTAssertNil(unknown.kind)
        XCTAssertEqual(unknown.title, "Miso")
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
        XCTAssertNil(shown.kind)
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
            XCTAssertNil(shown.kind)
            XCTAssertTrue(shown.dnaPalette.isEmpty)
        }
    }
}
