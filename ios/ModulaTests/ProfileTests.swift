import SwiftUI
import XCTest
@testable import Modula

final class ProfileTests: XCTestCase {
    func testHeroReservesOnlyTheVisibleHalfOfTheAvatar() {
        let size = ProfileIdentityMetrics.avatarSize(sizeClass: .compact)
        XCTAssertEqual(ProfileIdentityMetrics.overlap(avatarSize: size), 52)
        XCTAssertEqual(ProfileIdentityMetrics.contentHeight(avatarSize: size), 52)
        XCTAssertEqual(ProfileFullBleedMetrics.coverHeight(sizeClass: .compact, safeAreaTop: 59, accessibility: false), 315)
        XCTAssertLessThan(ProfileFullBleedMetrics.coverHeight(sizeClass: .compact, safeAreaTop: 59, accessibility: true), 315)
    }

    func testProfileRoutesRoundTrip() {
        XCTAssertEqual(RouteParser.parse("/me"), .me(.overview))
        XCTAssertEqual(RouteSerializer.serialize(.me(.overview)), "/me")
        XCTAssertEqual(RouteParser.parse("/me/posts"), .me(.posts))
        XCTAssertEqual(RouteParser.parse("/profile/andrei.modula"), .profile("andrei.modula", .overview))
        XCTAssertEqual(
            RouteSerializer.serialize(.profile("andrei.modula", .overview)),
            "/profile/andrei.modula/overview"
        )
        for section in ProfileSection.allCases {
            let me = AppRoute.me(section)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(me)), me)
            let other = AppRoute.profile("sophia", section)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(other)), other)
        }
    }

    func testUniversalAndCustomSchemeProfileLinks() {
        XCTAssertEqual(RouteParser.parse("modula://profile/andrei.modula"), .profile("andrei.modula", .overview))
        XCTAssertEqual(
            RouteParser.parse("https://modula.digital/profile/andrei.modula/posts"),
            .profile("andrei.modula", .posts)
        )
        XCTAssertEqual(RouteParser.parse("https://modula.digital/me/edit"), .me(.edit))
    }

    func testProfileIdentityResolution() {
        XCTAssertEqual(ProfileIdentity.resolving(routeUserID: nil), .me)
        XCTAssertEqual(ProfileIdentity.resolving(routeUserID: ""), .me)
        XCTAssertEqual(ProfileIdentity.resolving(routeUserID: "andrei.modula"), .handle("andrei.modula"))
    }

    func testDecodeProfileDto() throws {
        let json: JSONValue = .object([
            "id": .string("profile-andrei"),
            "handle": .string("andrei.modula"),
            "displayName": .string("Andrei"),
            "kind": .string("person"),
            "bio": .string("Building Modula"),
            "pronouns": .string("he/him"),
            "avatarUri": .string("https://cdn.example/a.png"),
            "coverUri": .string("https://cdn.example/c.jpg"),
            "followerCount": .number(5),
            "followingCount": .number(4),
            "moduleCount": .number(14),
            "postCount": .number(5),
            "joinedAt": .string("2026-01-12T12:00:00.000Z"),
            "location": .object([
                "label": .string("United Kingdom"),
                "visibility": .string("public")
            ]),
            "website": .object([
                "id": .string("link-website"),
                "label": .string("Modula"),
                "url": .string("https://modula.digital"),
                "domain": .string("modula.digital"),
                "visibility": .string("public")
            ]),
            "links": .array([
                .object([
                    "id": .string("link-gh"),
                    "label": .string("GitHub"),
                    "url": .string("https://github.com/modula-labs"),
                    "domain": .string("github.com"),
                    "visibility": .string("public")
                ])
            ]),
            "featuredModuleIds": .array([.string("module-vault-notes")]),
            "identityClaims": .array([]),
            "isFollowing": .bool(false),
            "followsViewer": .bool(true),
            "version": .number(8),
            "focusStatus": .object([
                "id": .string("focused"),
                "label": .string("Focused"),
                "message": .string("Building"),
                "updatedAt": .string("2026-07-16T09:00:00.000Z")
            ])
        ])
        let profile = try XCTUnwrap(ProfilePayloadDecoder.profile(from: json))
        XCTAssertEqual(profile.handle, "andrei.modula")
        XCTAssertEqual(profile.displayName, "Andrei")
        XCTAssertEqual(profile.followerCount, 5)
        XCTAssertEqual(profile.postCount, 5)
        XCTAssertEqual(profile.pronouns, "he/him")
        XCTAssertEqual(profile.location?.label, "United Kingdom")
        XCTAssertEqual(profile.website?.url?.host, "modula.digital")
        XCTAssertEqual(profile.publicLinks.count, 2)
        XCTAssertEqual(profile.featuredModuleIds, ["module-vault-notes"])
        XCTAssertFalse(profile.isVerified)
        XCTAssertEqual(profile.followState, .none)
        XCTAssertEqual(profile.shareURL.absoluteString, "https://modula.digital/profile/andrei.modula")
        XCTAssertNotNil(profile.avatarURL)
        XCTAssertNotNil(profile.coverURL)
    }

    func testVerificationRequiresClaim() throws {
        let json: JSONValue = .object([
            "id": .string("p1"),
            "handle": .string("ada"),
            "displayName": .string("Ada"),
            "bio": .string(""),
            "followerCount": .number(0),
            "followingCount": .number(0),
            "moduleCount": .number(0),
            "postCount": .number(0),
            "joinedAt": .string("2026-01-01T00:00:00.000Z"),
            "identityClaims": .array([
                .object([
                    "kind": .string("modula"),
                    "label": .string("Verified"),
                    "verified": .bool(true)
                ])
            ]),
            "links": .array([]),
            "featuredModuleIds": .array([]),
            "isFollowing": .bool(false),
            "followsViewer": .bool(false),
            "focusStatus": .object([
                "id": .string("available"),
                "label": .string("Available"),
                "message": .string(""),
                "updatedAt": .string("2026-01-01T00:00:00.000Z")
            ])
        ])
        let profile = try XCTUnwrap(ProfilePayloadDecoder.profile(from: json))
        XCTAssertTrue(profile.isVerified)
    }

    func testProfileVisibilityRoundTripsFromGreenfieldResponseIntoEditDraft() throws {
        let json: JSONValue = .object([
            "id": .string("private-profile"),
            "handle": .string("private.person"),
            "displayName": .string("Private Person"),
            "kind": .string("person"),
            "bio": .string("Owner-only profile"),
            "followerCount": .number(0),
            "followingCount": .number(0),
            "moduleCount": .number(0),
            "postCount": .number(0),
            "joinedAt": .string("2026-01-01T00:00:00.000Z"),
            "visibility": .string("private"),
            "identityClaims": .array([]),
            "links": .array([]),
            "featuredModuleIds": .array([]),
            "isFollowing": .bool(false),
            "followsViewer": .bool(false)
        ])

        let profile = try XCTUnwrap(ProfilePayloadDecoder.profile(from: json))
        XCTAssertEqual(profile.visibility, .private)
        XCTAssertEqual(ProfileEditDraft.from(profile).visibility, .private)
    }

    func testProfileVisibilityParsesLegacyTeamsAsFollowers() {
        // Greenfield enforces legacy "teams" exactly like followers, so
        // the client must say so. Changed-fields-only saving means an
        // unchanged scope is never rewritten.
        XCTAssertEqual(ProfileVisibility(parsing: "teams"), .followers)
        XCTAssertEqual(ProfileVisibility(parsing: "Teams"), .followers)
    }

    func testProfileDecodesActorIDSeparatelyFromProfileID() throws {
        // The profile payload carries two id spaces: `id` is the profile
        // id, `actorId` is the actor id custom-feed `profiles` rules need.
        let json: JSONValue = .object([
            "id": .string("profile-ada-account"),
            "actorId": .string("actor-ada-account"),
            "handle": .string("ada"),
            "displayName": .string("Ada"),
            "bio": .string(""),
            "followerCount": .number(0),
            "followingCount": .number(0),
            "moduleCount": .number(0),
            "postCount": .number(0),
            "joinedAt": .string("2026-01-01T00:00:00.000Z"),
            "identityClaims": .array([]),
            "links": .array([]),
            "featuredModuleIds": .array([]),
            "isFollowing": .bool(false),
            "followsViewer": .bool(false)
        ])
        let profile = try XCTUnwrap(ProfilePayloadDecoder.profile(from: json))
        XCTAssertEqual(profile.id, "profile-ada-account")
        XCTAssertEqual(profile.actorID, "actor-ada-account")

        // Older servers do not emit `actorId`: decoding must not fail,
        // and actorID stays nil so callers fall back to the profile id.
        let legacy: JSONValue = .object([
            "id": .string("profile-ada-account"),
            "handle": .string("ada"),
            "displayName": .string("Ada")
        ])
        let legacyProfile = try XCTUnwrap(ProfilePayloadDecoder.profile(from: legacy))
        XCTAssertNil(legacyProfile.actorID)
    }

    func testCountFormattingAccessibility() {
        XCTAssertEqual(ProfileCountFormatter.compact(999), "999")
        XCTAssertTrue(ProfileCountFormatter.compact(1_200).contains("1"))
        XCTAssertTrue(ProfileCountFormatter.compact(1_200).uppercased().contains("K"))
        let voice = ProfileCountFormatter.accessibility(1_824, noun: "followers")
        XCTAssertTrue(voice.contains("1"))
        XCTAssertTrue(voice.contains("824") || voice.contains("1,824") || voice.contains("1824"))
        XCTAssertTrue(voice.lowercased().contains("followers"))
        XCTAssertFalse(voice.contains("K"))
    }

    func testShellChromeOwnVersusPushedProfile() {
        let meRoot = ShellChromePolicy.policy(for: .me(.overview), isTabRoot: true)
        XCTAssertTrue(meRoot.bottomBarVisible)
        XCTAssertFalse(meRoot.contextRailVisible)
        XCTAssertFalse(meRoot.shellAccessoryVisible)
        XCTAssertFalse(meRoot.showsBack)

        let pushed = ShellChromePolicy.policy(for: .profile("sophia", .overview), isTabRoot: false)
        XCTAssertTrue(pushed.bottomBarVisible)
        XCTAssertFalse(pushed.contextRailVisible)
        XCTAssertFalse(pushed.shellAccessoryVisible)
        XCTAssertTrue(pushed.showsBack)
    }

    @MainActor
    func testRailReplaceContextOrTopPreservesHomeStack() {
        let coordinator = NavigationCoordinator()
        coordinator.select(.home)
        coordinator.push(.profile("sophia", .overview))
        XCTAssertEqual(coordinator.selectedTab, .home)
        XCTAssertEqual(coordinator.currentRoute, .profile("sophia", .overview))
        coordinator.replaceContextOrTop(with: .profile("sophia", .posts))
        XCTAssertEqual(coordinator.selectedTab, .home)
        XCTAssertEqual(coordinator.currentRoute, .profile("sophia", .posts))
        XCTAssertFalse(coordinator.isAtTabRoot)
        coordinator.close()
        XCTAssertEqual(coordinator.currentRoute, .home("following"))
    }

    @MainActor
    func testHomeAuthorPushDoesNotStealProfileTab() {
        let coordinator = NavigationCoordinator()
        coordinator.select(.home)
        let homeRoot = coordinator.root(for: .home)
        coordinator.push(.profile("andrei.modula", .overview))
        XCTAssertEqual(coordinator.selectedTab, .home)
        XCTAssertEqual(coordinator.root(for: .profile), .me(.overview))
        XCTAssertEqual(coordinator.root(for: .home), homeRoot)
    }

    func testEditDraftFromProfile() {
        let profile = ModulaProfile(
            id: "p1",
            handle: "ada",
            displayName: "Ada",
            kind: "person",
            avatarURL: nil,
            coverURL: nil,
            coverColour: nil,
            bio: "Notes",
            pronouns: nil,
            location: nil,
            website: nil,
            followerCount: 0,
            followingCount: 0,
            moduleCount: 0,
            postCount: 0,
            joinedAt: nil,
            focusStatus: nil,
            identityClaims: [],
            links: [],
            featuredModuleIds: [],
            isFollowing: false,
            followsViewer: false,
            version: 3,
            visibility: .public
        )
        let draft = ProfileEditDraft.from(profile)
        XCTAssertEqual(draft.displayName, "Ada")
        XCTAssertEqual(draft.bio, "Notes")
        XCTAssertEqual(draft.expectedVersion, 3)
        XCTAssertEqual(draft.visibility, .public)
    }

    func testContextActionsOwnVersusOther() {
        let own = ProfileContextActions.moreMenu(isOwn: true)
        XCTAssertTrue(own.contains { $0.id == "edit" })
        XCTAssertTrue(own.contains { $0.id == "modula-code" })
        XCTAssertTrue(own.contains { $0.id == "preview-visitor" })
        XCTAssertFalse(own.contains { $0.id == "mute" })
        XCTAssertFalse(own.contains { $0.id == "block" })
        XCTAssertFalse(own.contains { $0.id == "report" })

        let other = ProfileContextActions.moreMenu(isOwn: false)
        XCTAssertTrue(other.contains { $0.id == "mute" })
        XCTAssertTrue(other.contains { $0.id == "block" })
        XCTAssertTrue(other.contains { $0.id == "report" })
        XCTAssertFalse(other.contains { $0.id == "edit" })
        XCTAssertFalse(other.contains { $0.id == "preview-visitor" })
    }

    func testMediaMenusExposeOwnerEdits() {
        let avatarOwn = ProfileContextActions.avatarMenu(isOwn: true, hasPhoto: true)
        XCTAssertTrue(avatarOwn.contains { $0.id == "view-photo" })
        XCTAssertTrue(avatarOwn.contains { $0.id == "change-photo" })
        XCTAssertTrue(avatarOwn.contains { $0.id == "edit-photo" })
        XCTAssertTrue(avatarOwn.contains { $0.id == "remove-photo" })

        let avatarEmpty = ProfileContextActions.avatarMenu(isOwn: true, hasPhoto: false)
        XCTAssertTrue(avatarEmpty.contains { $0.id == "change-photo" })
        XCTAssertFalse(avatarEmpty.contains { $0.id == "remove-photo" })

        let coverOwn = ProfileContextActions.coverMenu(isOwn: true, hasCover: true)
        XCTAssertTrue(coverOwn.contains { $0.id == "change-cover" })
        XCTAssertTrue(coverOwn.contains { $0.id == "reposition-cover" })
        XCTAssertTrue(coverOwn.contains { $0.id == "remove-cover" })

        let coverOther = ProfileContextActions.coverMenu(isOwn: false, hasCover: true)
        XCTAssertTrue(coverOther.contains { $0.id == "view-cover" })
        XCTAssertTrue(coverOther.contains { $0.id == "share" })
        XCTAssertFalse(coverOther.contains { $0.id == "reposition-cover" })
        XCTAssertFalse(coverOther.contains { $0.id == "change-cover" })
    }

    func testModulaCodePayloadIsCanonicalAndSecretFree() {
        let profile = ModulaProfile(
            id: "p1",
            handle: "andrei.modula",
            displayName: "Andrei",
            kind: "person",
            avatarURL: nil,
            coverURL: nil,
            coverColour: nil,
            bio: "",
            pronouns: nil,
            location: nil,
            website: nil,
            followerCount: 0,
            followingCount: 0,
            moduleCount: 0,
            postCount: 0,
            joinedAt: nil,
            focusStatus: nil,
            identityClaims: [],
            links: [],
            featuredModuleIds: [],
            isFollowing: false,
            followsViewer: false,
            version: 1,
            visibility: .public
        )
        let payload = ModulaProfileCodeView.qrPayload(for: profile)
        XCTAssertEqual(payload, "https://modula.digital/profile/andrei.modula")
        XCTAssertFalse(payload.lowercased().contains("token"))
        XCTAssertFalse(payload.lowercased().contains("authorization"))
        XCTAssertFalse(payload.lowercased().contains("password"))
        XCTAssertNotNil(ModulaProfileCodeView.qrImage(for: payload))
    }

    func testIdentityCardStartsMinimalAndNeverOffersNonPublicFields() {
        let profile = ModulaProfile(
            id: "p2", handle: "ana.modula", displayName: "Ana", kind: "person",
            avatarURL: URL(string: "https://example.com/a.png"), coverURL: nil,
            coverColour: nil, bio: "Builder", pronouns: nil,
            location: ProfileLocation(label: "Secret town", visibility: .private),
            website: nil, followerCount: 12, followingCount: 0, moduleCount: 0,
            postCount: 3, joinedAt: nil, focusStatus: nil, identityClaims: [],
            links: [
                ProfileLink(id: "l1", label: "Site", url: URL(string: "https://example.com"),
                            domain: "example.com", visibility: .public),
                ProfileLink(id: "l2", label: "Hidden", url: URL(string: "https://hidden.example"),
                            domain: "hidden.example", visibility: .followers),
            ],
            featuredModuleIds: [], isFollowing: false, followsViewer: false,
            version: 1, visibility: .public
        )
        let subject = ModulaCodeSubject(profile: profile)
        XCTAssertEqual(subject.kind, "Identity")
        XCTAssertNil(subject.location)
        XCTAssertEqual(subject.links.count, 1)
        XCTAssertFalse(subject.links[0].contains("hidden"))
        // Privacy defaults: name, handle and code only.
        let minimal = subject.applying(IdentityShareSelection())
        XCTAssertNil(minimal.avatarURL)
        XCTAssertNil(minimal.detail)
        XCTAssertNil(minimal.stats)
        XCTAssertTrue(minimal.links.isEmpty)
        XCTAssertEqual(minimal.url, subject.url)
        var chosen = IdentityShareSelection()
        chosen.bio = true
        chosen.links = true
        let shared = subject.applying(chosen)
        XCTAssertEqual(shared.detail, "Builder")
        XCTAssertEqual(shared.links.count, 1)
        XCTAssertNil(shared.stats)
    }

    func testHapticSemanticsCoverProfileMap() {
        let required: [HapticSemantic] = [
            .selection, .navigation, .lightImpact, .mediumImpact, .confirmation,
            .success, .warning, .failure, .contextOpen, .reactionSelect,
            .dragThreshold, .drop, .followComplete, .saveComplete, .impact
        ]
        XCTAssertEqual(Set(HapticSemantic.allCases), Set(required))
    }

    @MainActor
    func testProfileAccessoryIsToolFocused() {
        let config = ShellAccessoryConfiguration.configuration(
            for: .me(.overview),
            activity: nil,
            signedIn: true
        )
        XCTAssertEqual(config.title, "Tools")
        XCTAssertEqual(Set(config.actions.map(\.id)), Set(["edit", "share"]))
        XCTAssertFalse(config.showsMore)
    }

    /// Motion polish step 3: icon-only mode needs a distinct symbol for every
    /// shelf tab — including the capability-gated Replies/Likes, which the
    /// fixture cannot produce, so the seven-tab set is pinned here.
    func testShelfTabsHaveDistinctSymbolsForIconOnlyMode() {
        let seven = ProfileShelfTab.visible(isOwnProfile: true, repliesAvailable: true, publicLikesAvailable: true)
        XCTAssertEqual(seven.count, 7)
        XCTAssertEqual(seven, [.posts, .replies, .media, .reels, .modules, .liked, .saved])
        let symbols = seven.map(\.symbol)
        XCTAssertTrue(symbols.allSatisfy { !$0.isEmpty }, "Every shelf tab needs a symbol for icon-only mode")
        XCTAssertEqual(Set(symbols).count, symbols.count, "Shelf tab symbols must be distinct")
        XCTAssertEqual(ProfileShelfTab.visible(isOwnProfile: true).count, 5)
    }
}

// MARK: - Modula Code (branded QR)

@MainActor
final class ModulaCodeTests: XCTestCase {
    func testMatrixKeepsFinderPatternsAndOddCentre() throws {
        let matrix = try XCTUnwrap(ModulaQRMatrix.make("https://modula.digital/profile/andrei"))
        let n = matrix.size
        XCTAssertEqual((n - 21) % 4, 0, "QR side must be 21 + 4k modules")
        XCTAssertTrue(matrix[0, 0]); XCTAssertTrue(matrix[0, 6]); XCTAssertFalse(matrix[1, 1]); XCTAssertTrue(matrix[3, 3])
        XCTAssertTrue(matrix[0, n - 1]); XCTAssertTrue(matrix[n - 1, 0]); XCTAssertFalse(matrix[1, n - 2])
        XCTAssertTrue(matrix.isFinder(2, 2)); XCTAssertFalse(matrix.isFinder(n - 1, n - 1))
        XCTAssertEqual(matrix.centerHole.count % 2, 1)
        XCTAssertLessThan(matrix.centerFraction, 0.3)
    }

    func testBrandedCodeStillScansInEveryStyle() throws {
        let url = "https://modula.digital/profile/andrei.modula"
        let matrix = try XCTUnwrap(ModulaQRMatrix.make(url))
        for style in ModulaCodeStyle.allCases {
            let view = ModulaBrandedQRCode(matrix: matrix, style: style, accent: Color(red: 0.21, green: 0.61, blue: 0.67)) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.6))
            }
            .frame(width: 320, height: 320)
            .padding(28)
            .background(Color.white)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(ModulaCodeDecoder.decode(image), url, "style \(style.rawValue) must stay scannable")
        }
    }

    func testScannedCodesOpenModulaInAppAndAskForEverythingElse() {
        let own = URL(string: "https://modula.digital/profile/ana")!
        XCTAssertEqual(ModulaScannedCode.classify(own.absoluteString), .modula(own))
        XCTAssertEqual(ModulaScannedCode.classify(" https://example.com/x "), .web(URL(string: "https://example.com/x")!))
        if case .modula = ModulaScannedCode.classify("https://modula.digital.evil.example/profile/a") { XCTFail("look-alike host") }
        XCTAssertEqual(ModulaScannedCode.classify("javascript:alert(1)"), .text("javascript:alert(1)"))
        XCTAssertEqual(ModulaScannedCode.classify("hello"), .text("hello"))
    }

    func testSubjectFromSharePayloadEncodesOnlyCanonicalURL() {
        let subject = ModulaCodeSubject(payload: .post(id: "p1", authorName: "Ana", excerpt: "Hi there", hasMedia: false))
        XCTAssertEqual(subject.kind, "Post")
        XCTAssertEqual(subject.url.absoluteString, "https://modula.digital/post/p1")
        XCTAssertEqual(subject.subtitle, "Post by Ana")
    }
}

@MainActor
final class ShareSheetTests: XCTestCase {
    func testShareSheetsOpenAtHalfHeightAndPullUp() {
        let link = AppPresentation.universalShare(.link(url: URL(string: "https://modula.digital/docs")!, title: "Docs"))
        XCTAssertEqual(link.sheetSizing, .form)
        XCTAssertEqual(AppPresentation.share(.me(.overview)).sheetSizing, .form)
        XCTAssertEqual(AppPresentation.commandCenter.sheetSizing, .form)
    }

    /// Shared-sheet step 3: the audited sizing table for all 19 central
    /// presentations — measured where content fits, half + pull-up for
    /// scrollable lists, full only for destinations.
    func testCentralPresentationSizing() {
        XCTAssertEqual(AppPresentation.draftRestore.sheetSizing, .card)
        let halfSheets: [AppPresentation] = [
            .share(.me(.overview)),
            .universalShare(.link(url: URL(string: "https://modula.digital/docs")!, title: "Docs")),
            .homeFeeds, .homeFeedTools, .homeSummary, .discoverFilter,
            .activitySummary, .activityFilter,
            .installedModules, .commandCenter, .collectionPicker(postID: "p1"), .createPicker,
        ]
        for presentation in halfSheets {
            XCTAssertEqual(presentation.sheetSizing, .form, "\(presentation) should open at half")
        }
        let fullSheets: [AppPresentation] = [
            .composer(.post),
            .appearancePicker(.root),
            .intelligenceChat, .intelligenceMissions,
        ]
        for presentation in fullSheets {
            XCTAssertEqual(presentation.sheetSizing, .full, "\(presentation) should stay full height")
        }
    }

    func testProfileShareUsesPublicHandleNotMe() {
        let payload = SharePayload.profile(identity: "andrei.modula", displayName: "Andrei", handle: "andrei.modula", avatarURL: nil)
        XCTAssertEqual(payload.canonicalURL.absoluteString, "https://modula.digital/profile/andrei.modula")
        XCTAssertEqual(ModulaCodeSubject(payload: payload).subtitle, "@andrei.modula")
    }
}

final class MessageTimelineTests: XCTestCase {
    private func message(_ id: String, _ date: Date, own: Bool = false) -> Message {
        Message(
            id: id, conversationID: "c1",
            sender: ConversationParticipant(id: own ? "me" : "ana", handle: own ? "me" : "ana", displayName: own ? "Me" : "Ana", avatarURL: nil),
            body: .text("hi"), sentAt: date, delivery: .sent, isOwn: own, localDraft: nil
        )
    }

    func testSeparatorsOnNewDayAndHourGapsOnly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 9))!
        let yesterday = calendar.date(byAdding: .hour, value: -20, to: now)!
        let items = [
            message("1", yesterday),
            message("2", yesterday.addingTimeInterval(120)),
            message("3", now.addingTimeInterval(-30 * 60)),
            message("4", now)
        ]
        XCTAssertEqual(MessageTimeline.separator(at: 0, in: items, calendar: calendar, now: now)?.hasPrefix("Yesterday"), true)
        XCTAssertNil(MessageTimeline.separator(at: 1, in: items, calendar: calendar, now: now))
        XCTAssertEqual(MessageTimeline.separator(at: 2, in: items, calendar: calendar, now: now)?.hasPrefix("Today"), true)
        XCTAssertNil(MessageTimeline.separator(at: 3, in: items, calendar: calendar, now: now))
        XCTAssertNil(MessageTimeline.separator(at: 9, in: items, calendar: calendar, now: now))
    }

    func testStatusWordingIsHonest() {
        XCTAssertEqual(MessageTimeline.status(for: .sending), "Sending…")
        XCTAssertEqual(MessageTimeline.status(for: .delivered), "Delivered")
        XCTAssertNil(MessageTimeline.status(for: .unknown))
        XCTAssertNil(MessageTimeline.status(for: .failed))
    }
}

final class VideoFaults1213Tests: XCTestCase {
    func testIdentityRoutesAreHandleFirstEverywhere() {
        // 2026-12-13 video: a story tap passed the account id where the
        // identity endpoint resolves handles, landing on not found.
        let author = SocialAuthor(id: "account-1", handle: "modula.digital", displayName: "Andrei", avatarURL: nil)
        XCTAssertEqual(author.routeID, "modula.digital")
        XCTAssertEqual(ProfileIdentity.resolving(routeUserID: author.routeID), .handle("modula.digital"))
        XCTAssertEqual(SocialAuthor(id: "a", handle: "", displayName: "A", avatarURL: nil).routeID, "a")
        XCTAssertEqual(ConversationParticipant(id: "account-2", handle: "nicola", displayName: "Nicola", avatarURL: nil).routeID, "nicola")
        XCTAssertEqual(ConversationParticipant(id: "a", handle: "", displayName: "A", avatarURL: nil).routeID, "a")
        XCTAssertEqual(ActivityActor(id: "account-3", handle: "ana", displayName: "Ana", avatarURL: nil).routeID, "ana")
        XCTAssertEqual(ActivitySubject(kind: .profile, id: "account-4", title: nil, handle: "sam").routeID, "sam")
        XCTAssertEqual(ActivitySubject(kind: .profile, id: "account-4", title: nil).routeID, "account-4")
    }

    func testSharePeopleRowReservesLoadedHeight() {
        // One height empty or loaded, growing with type, never shrinking.
        let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxLarge, .xxxLarge, .accessibility1, .accessibility5]
        let heights = sizes.map { ShareSheetLayout.peopleHeight($0) }
        XCTAssertEqual(heights, heights.sorted())
        XCTAssertGreaterThanOrEqual(heights[0], 58 + 6 + 32)
    }

    @MainActor
    func testDockAndTabReservedOnceWithClearance() {
        let policy = ShellChromePolicy.policy(for: .home("following"))
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1] {
            let m = ShellChromeMetrics.resolve(policy: policy, dynamicTypeSize: size, accessoryVisible: true)
            // Tab capsule + offset + dock + gap, exactly once; screens
            // that override the margin add only optical clearance to it.
            XCTAssertEqual(m.reservedBottomHeight,
                           ShellTabBarMetrics.barHeight(for: size) + ShellTabBarMetrics.bottomOffset
                               + ShellTabBarMetrics.accessoryBarHeight(for: size) + ShellTabBarMetrics.accessoryGap)
            XCTAssertEqual(m.contentBottomInset, m.opticalClearance)
            XCTAssertGreaterThan(m.reservedBottomHeight + m.opticalClearance, m.reservedBottomHeight)
        }
        // The old fixed Settings margin was short of the docked chrome.
        let large = ShellChromeMetrics.resolve(policy: policy, accessoryVisible: true)
        XCTAssertGreaterThan(large.reservedBottomHeight + large.opticalClearance, 120)
    }

    func testOneIdentityMenuKeepsEveryRealAction() {
        let other = ProfileMoreMenuLayout(actions: ProfileContextActions.moreMenu(isOwn: false), isOwn: false)
        XCTAssertEqual((other.row + other.sections.flatMap { $0 }).map(\.id),
                       ["share", "copy-link", "mute", "block", "report"])
        XCTAssertTrue((other.row + other.sections.flatMap { $0 }).allSatisfy { !$0.title.contains("Profile") })
    }
}


final class IdentityFlow1214Tests: XCTestCase {
    func testPersonalCountsAlwaysHaveAShelfInPlace() {
        let tabs = ProfileIdentityFlow.tabs(
            content: [.posts, .media, .reels, .modules, .saved],
            isPersonal: true, hasLinks: true)
        XCTAssertEqual(tabs, [.posts, .media, .reels, .modules, .followers,
                              .following, .connections, .links, .saved])
        // A hidden built-in never turns a real count into a dead end.
        let hidden = ProfileIdentityFlow.tabs(content: [.media], isPersonal: true, hasLinks: false)
        XCTAssertTrue([.posts, .modules, .followers, .following].allSatisfy(hidden.contains))
        XCTAssertFalse(hidden.contains(.links), "No links, no links shelf")
        XCTAssertEqual(hidden.count, Set(hidden).count, "No shelf twice")
    }

    func testNonPersonGainsOnlyTheReadItReallyHas() {
        XCTAssertEqual(ProfileIdentityFlow.tabs(content: [.posts, .media], isPersonal: false, hasLinks: true),
                       [.posts, .media, .followers])
        XCTAssertEqual(ProfileIdentityFlow.tabs(content: [.posts], isPersonal: false, hasLinks: false),
                       [.posts, .followers])
    }

    func testRoutesSelectAShelfAndEditStaysATask() {
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .followers), .followers)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .following), .following)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .modules), .modules)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .posts), .posts)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .connections), .connections)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .links), .links)
        XCTAssertNil(ProfileIdentityFlow.shelf(for: .overview))
        XCTAssertNil(ProfileIdentityFlow.shelf(for: .edit))
    }

    func testManagedIdentityIsNeverAStranger() {
        for relationship in [ProfileViewerRelationship.primary, .acting, .owned, .pageRole] {
            XCTAssertTrue(relationship.isManaged)
            XCTAssertFalse(relationship.showsStrangerActions)
        }
        XCTAssertFalse(ProfileViewerRelationship.other.isManaged)
        // The rail used to hard-code a stranger's menu.
        var caps = PostBackendCapabilities.production; caps.reportPost = true
        let own = PostContextActions.railContextActions(isOwn: true, saved: false, capabilities: caps).map(\.id)
        XCTAssertFalse(own.contains("report"))
        XCTAssertFalse(own.contains("spam"))
        let other = PostContextActions.railContextActions(isOwn: false, saved: false, capabilities: caps).map(\.id)
        XCTAssertTrue(other.contains("report"))
    }

    func testCommentsTitleSaidOnce() {
        XCTAssertFalse(PostCommentsTitlePolicy.showsInlineTitle(isSheet: false, hasHostHeader: false))
        XCTAssertTrue(PostCommentsTitlePolicy.showsInlineTitle(isSheet: true, hasHostHeader: false))
        XCTAssertTrue(PostCommentsTitlePolicy.showsInlineTitle(isSheet: false, hasHostHeader: true))
    }

    func testBackToTopLeavesSettledContentAlone() {
        XCTAssertTrue(ModulaBackToTopVisibility.shows(deep: true, settled: false))
        XCTAssertFalse(ModulaBackToTopVisibility.shows(deep: true, settled: true))
        XCTAssertFalse(ModulaBackToTopVisibility.shows(deep: false, settled: false))
        XCTAssertGreaterThan(ModulaBackToTopVisibility.lingerSeconds, 1)
    }
}
