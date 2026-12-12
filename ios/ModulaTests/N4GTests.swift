import XCTest
@testable import Modula

final class EdgePickerPreferencesTests: XCTestCase {
    func testDefaultsAreCanonical() {
        let prefs = EdgePickerPreferences.default
        XCTAssertEqual(prefs.position, .middle)
        XCTAssertEqual(prefs.size, .standard)
        XCTAssertEqual(prefs.side, .right)
        XCTAssertEqual(prefs.labelBehavior, .onChange)
        XCTAssertEqual(prefs.glassIntensity, .standard)
        XCTAssertEqual(prefs.visibility, .always)
        XCTAssertEqual(prefs.motion, .followAppearance)
        XCTAssertEqual(prefs.haptics, .followAppearance)
    }

    @MainActor
    func testResetEdgePickerDoesNotResetTheme() {
        let defaults = UserDefaults(suiteName: "modula.edge-picker.test.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults)
        store.theme = .dark
        store.accent = .ocean
        store.edgePicker.size = .large
        store.edgePicker.side = .left
        store.resetEdgePicker()
        XCTAssertEqual(store.theme, .dark)
        XCTAssertEqual(store.accent, .ocean)
        XCTAssertEqual(store.edgePicker, .default)
    }

    @MainActor
    func testLegacySnapshotMigratesMissingEdgePicker() throws {
        let defaults = UserDefaults(suiteName: "modula.edge-picker.migrate.\(UUID().uuidString)")!
        // Encode a v2-shaped blob without edgePicker via a minimal JSON object.
        let legacy = """
        {"theme":"light","darkStyle":"standard","accent":"modulaTeal","fontFamily":"system","textSize":"standard","appIcon":"default","density":"standard","motion":"standard","haptics":"standard","contrastTransparency":"standard","iconStyle":"balanced","interfaceShape":"balanced","moduleBranding":"blend"}
        """.data(using: .utf8)!
        defaults.set(legacy, forKey: "modula.native.appearance.v2")
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.theme, .light)
        XCTAssertEqual(store.edgePicker, .default)
    }
}

final class ModulaSurfaceSystemTests: XCTestCase {
    func testMaterialAndShapeTokensExist() {
        XCTAssertEqual(ModulaMaterial.allCases.count, 8)
        XCTAssertEqual(ModulaShapeRole.allCases.count, 8)
        XCTAssertGreaterThan(ModulaShapeRole.contentCard.radius(for: .soft), ModulaShapeRole.contentCard.radius(for: .precise))
        XCTAssertEqual(ModulaShapeRole.capsule.radius(for: .balanced), 999)
    }

    func testTrailingSafeAreaSeparatesLoopAndActionRail() {
        XCTAssertGreaterThanOrEqual(TrailingInteractionSafeArea.edgeLoop, 46)
        XCTAssertGreaterThanOrEqual(TrailingInteractionSafeArea.postActionRail, 44)
        XCTAssertGreaterThan(TrailingInteractionSafeArea.contentClearance, 0)
    }

    func testCountFormatDoesNotInventZero() {
        XCTAssertNil(ModulaCountFormat.compact(0))
        XCTAssertEqual(ModulaCountFormat.compact(368), "368")
        XCTAssertEqual(ModulaCountFormat.compact(1_280), "1.3K")
        XCTAssertEqual(ModulaCountFormat.compact(24_600), "24.6K")
    }
}

final class N4GChromeContractTests: XCTestCase {
    func testHomeKeepsContextRailWithoutDuplicateTabs() {
        XCTAssertTrue(ShellChromePolicy.policy(for: .home("following")).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .activity(.all)).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .me(.overview)).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .discover(.trending)).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .settings(.appearance(.typography))).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .productHub(.featured)).contextRailVisible)
        XCTAssertEqual(AppTab.defaultBar.map(\.rawValue), ["home", "discover", "modules", "accessories", "activity"])
    }

    func testProfileLoopStaysOnFrozenSections() {
        XCTAssertEqual(Array(ProfileSection.allCases.prefix(3)), [.overview, .posts, .modules])
        XCTAssertEqual(HomeMode.allCases, [.following, .forYou, .modules])
        XCTAssertEqual(ActivityMode.allCases, [.all, .mentions, .requests])
    }

    func testFontSamplesCoverUsefulGlyphs() {
        XCTAssertEqual(FontSampleKind.allCases.map(\.id), ["letters", "numbers", "body", "symbols"])
        XCTAssertEqual(FontSampleKind.letters.label, "Letters")
        XCTAssertEqual(FontSampleKind.numbers.label, "Numbers")
    }

    func testOnboardingStillHasFiveStepsAndThreeValueRows() {
        XCTAssertEqual(OnboardingStep.count, 5)
        XCTAssertLessThanOrEqual(OnboardingStep.intro.points.count, 3)
        XCTAssertEqual(OnboardingStep.intro.next, .you)
        XCTAssertNil(OnboardingStep.finale.next)
    }
}

final class NotificationPreferenceRowTests: XCTestCase {
    /// The explicit boolean fields `NotificationPreferencesService.patch`
    /// applies in server main 944511b8 (the route passes the body to
    /// that service, which reads only named fields). A row outside
    /// this set would be silently ignored by the server.
    private let serverBooleanKeys: Set<String> = [
        "followEnabled", "likeEnabled", "reactionEnabled", "repostEnabled",
        "quoteEnabled", "replyEnabled", "commentEnabled", "mentionEnabled",
        "moduleEventEnabled", "extensionEnabled", "adminAnnouncementEnabled",
        "liveEnabled", "inAppEnabled", "emailEnabled", "webPushEnabled",
        "digestMode", "connectorFailureEnabled", "aiCompletionEnabled",
        "automationFailureEnabled", "dimonTransactionConfirmationEnabled",
    ]

    func testEveryRowKeyIsAServerFieldAndUnique() {
        let keys = NotificationPreferenceRow.all.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertTrue(Set(keys).isSubset(of: serverBooleanKeys), "unknown keys: \(Set(keys).subtracting(serverBooleanKeys))")
        for row in NotificationPreferenceRow.all {
            if let requirement = row.requirement {
                XCTAssertTrue(keys.contains(requirement.key), "\(row.key) needs a row for \(requirement.key)")
            }
        }
    }

    func testLiveAndActivityAnnouncementsAreOfferedWithServerDefaults() {
        let live = NotificationPreferenceRow.social.first { $0.key == "liveEnabled" }
        XCTAssertEqual(live?.title, "Live")
        XCTAssertEqual(live?.fallback, true)
        XCTAssertNil(live?.requirement)
        let announcements = NotificationPreferenceRow.fromModula.first { $0.key == "adminAnnouncementEnabled" }
        // Named for Activity only: the push and the message are
        // governed elsewhere, so the title must not promise them.
        XCTAssertEqual(announcements?.title, "Announcements in Activity")
        XCTAssertEqual(announcements?.fallback, true)
    }

    func testFieldsWithoutConsistentNativeRowAreNotOffered() {
        let keys = Set(NotificationPreferenceRow.all.map(\.key))
        for notOffered in ["bundleStyle", "frequency", "digestMode",
                           "channelPreferences", "categoryPreferences",
                           "modulePreferences", "dimonTransactionConfirmationEnabled"] {
            XCTAssertFalse(keys.contains(notOffered), "\(notOffered) must not be offered")
        }
    }

    func testReactionsNeedLikesAndKeepTheirStoredChoice() throws {
        let reactions = try XCTUnwrap(NotificationPreferenceRow.social.first { $0.key == "reactionEnabled" })
        XCTAssertTrue(reactions.dependencySatisfied(values: ["likeEnabled": .bool(true)]))
        XCTAssertFalse(reactions.dependencySatisfied(values: ["likeEnabled": .bool(false), "reactionEnabled": .bool(true)]))
        // Likes defaults on server-side when the key is absent.
        XCTAssertTrue(reactions.dependencySatisfied(values: [:]))
        XCTAssertTrue(reactions.detail(dependencySatisfied: true).contains("Needs Likes on too"))
        let blocked = reactions.detail(dependencySatisfied: false)
        XCTAssertTrue(blocked.contains("Likes is off"))
        XCTAssertTrue(blocked.contains("choice is kept"))
    }

    func testExtensionsNeedModuleActivityWhichDefaultsOff() throws {
        let extensions = try XCTUnwrap(NotificationPreferenceRow.modules.first { $0.key == "extensionEnabled" })
        XCTAssertEqual(extensions.fallback, false)
        // Module activity defaults off, so an absent key blocks.
        XCTAssertFalse(extensions.dependencySatisfied(values: [:]))
        XCTAssertTrue(extensions.dependencySatisfied(values: ["moduleEventEnabled": .bool(true)]))
        XCTAssertFalse(extensions.dependencySatisfied(values: ["moduleEventEnabled": .bool(false), "extensionEnabled": .bool(true)]))
        XCTAssertTrue(extensions.detail(dependencySatisfied: false).contains("choice is kept"))
    }

    func testRowsWithoutARequirementAreNeverBlocked() {
        for row in NotificationPreferenceRow.all where row.requirement == nil {
            XCTAssertTrue(row.dependencySatisfied(values: [:]))
            XCTAssertEqual(row.detail(dependencySatisfied: false), row.detail)
        }
    }

    func testAnnouncementMessagesAreADifferentStore() {
        XCTAssertEqual(DigestsSettingsModel.announcementsKey, "announcements")
        XCTAssertFalse(NotificationPreferenceRow.all.map(\.key).contains("announcements"))
        // Missing key receives, explicit false excludes, a change
        // still syncing wins over the confirmed value.
        XCTAssertTrue(DigestsSettingsModel.announcementsValue(intent: nil, stored: nil))
        XCTAssertFalse(DigestsSettingsModel.announcementsValue(intent: nil, stored: .bool(false)))
        XCTAssertTrue(DigestsSettingsModel.announcementsValue(intent: .bool(true), stored: .bool(false)))
        XCTAssertFalse(DigestsSettingsModel.announcementsValue(intent: .bool(false), stored: .bool(true)))
    }
}
