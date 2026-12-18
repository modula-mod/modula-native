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
        // Slimmed 2026-12-18: Edit is the toolbar pencil, the modula
        // Code is the toolbar QR button, Share is the hero pill and
        // the dashboard is its own row on the page -- the dropdown
        // no longer repeats them.
        XCTAssertFalse(own.contains { $0.id == "edit" })
        XCTAssertFalse(own.contains { $0.id == "modula-code" })
        XCTAssertFalse(own.contains { $0.id == "share" })
        XCTAssertFalse(own.contains { $0.id == "dashboard" })
        // Saved and Drafts are sidebar items (Andrei, 2026-12-18).
        XCTAssertFalse(own.contains { $0.id == "saved" })
        XCTAssertFalse(own.contains { $0.id == "drafts" })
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
        // 2026-12-13 decision in RootView.sheetSizing: the sharing
        // sheet hugs its measured content (one detent, no clipped
        // half, no void to pull up into); command centre stays .form.
        let link = AppPresentation.universalShare(.link(url: URL(string: "https://modula.digital/docs")!, title: "Docs"))
        XCTAssertEqual(link.sheetSizing, .content())
        XCTAssertEqual(AppPresentation.share(.me(.overview)).sheetSizing, .content())
        XCTAssertEqual(AppPresentation.commandCenter.sheetSizing, .form)
    }

    /// Shared-sheet step 3: the audited sizing table for the central
    /// presentations covered here — measured where content fits, half +
    /// pull-up for scrollable lists, full for destinations and for the
    /// feeds sheets, which outgrew the half detent (2026-12-15).
    func testCentralPresentationSizing() {
        XCTAssertEqual(AppPresentation.draftRestore.sheetSizing, .card)
        XCTAssertEqual(AppPresentation.share(.me(.overview)).sheetSizing, .content())
        XCTAssertEqual(AppPresentation.universalShare(.link(url: URL(string: "https://modula.digital/docs")!, title: "Docs")).sheetSizing, .content())
        let halfSheets: [AppPresentation] = [
            .homeSummary, .discoverFilter,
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
            .homeFeeds, .homeFeedTools,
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
        XCTAssertEqual(other.allActions.map(\.id),
                       ["share", "copy-link", "about-identity", "mute", "block", "report"])
        XCTAssertTrue(other.allActions.allSatisfy { !$0.title.contains("Profile") })
    }
}


final class IdentityFlow1214Tests: XCTestCase {
    private func set(_ content: [ProfileShelfTab], personal: Bool = true, links: Bool = false,
                     owner: Bool = false, modules: Bool = false,
                     following: Int = 0) -> ProfileShelfSet {
        ProfileIdentityFlow.shelfSet(content: content, isPersonal: personal, hasLinks: links,
                                     isOwner: owner, hasRealModules: modules,
                                     followingCount: following)
    }

    // MARK: Shelf set and hidden built-ins

    func testChosenBarStandsAndPeopleShelvesJoinBeforeSaved() {
        let owner = set([.posts, .media, .reels, .modules, .saved],
                        links: true, owner: true, modules: true)
        XCTAssertEqual(owner.bar, [.posts, .media, .reels, .modules, .followers,
                                   .following, .connections, .links, .saved])
        XCTAssertEqual(owner.bar.count, Set(owner.bar).count, "No shelf twice")
        // The identity's own order is never rearranged.
        XCTAssertEqual(set([.modules, .posts], modules: true).bar,
                       [.modules, .posts, .followers, .following, .connections])
    }

    func testHiddenBuiltInsNeverReturnForAVisitor() {
        // The server sent Media alone: Posts and Modules were hidden
        // and never arrived. Real counts do not un-hide them.
        let visitor = set([.media], modules: true)
        XCTAssertEqual(visitor.bar, [.media, .followers, .following, .connections])
        XCTAssertFalse(visitor.canOpen(.posts), "A hidden built-in is a plain number, not a door")
        XCTAssertFalse(visitor.canOpen(.modules))
        XCTAssertFalse(visitor.canOpen(.saved))
        XCTAssertFalse(visitor.bar.contains(.links), "No links, no links shelf")
        // Every built-in hidden is a choice, not an empty field.
        XCTAssertEqual(set([]).bar, [.followers, .following, .connections])
        // People counts always open in place.
        XCTAssertTrue(visitor.canOpen(.followers))
        XCTAssertTrue(visitor.canOpen(.following))
        XCTAssertTrue(visitor.canOpen(.connections))
    }

    func testOwnerReachesTheirOwnHiddenBuiltInWithoutItRejoiningTheBar() {
        let owner = set([.media], owner: true, modules: true)
        XCTAssertFalse(owner.bar.contains(.posts))
        XCTAssertFalse(owner.bar.contains(.modules))
        XCTAssertTrue(owner.canOpen(.posts), "Their own count still works, transiently")
        XCTAssertTrue(owner.canOpen(.modules))
        // No real modules, no transient modules door either.
        XCTAssertFalse(set([.media], owner: true).canOpen(.modules))
        // Saved is never transient: hidden means hidden.
        XCTAssertFalse(owner.canOpen(.saved))
    }

    func testNoEmptyModulesShelfIsInvented() {
        // A visible Modules built-in with no real modules shows no
        // empty shelf to a visitor; the owner's chosen bar stands.
        XCTAssertFalse(set([.posts, .modules]).bar.contains(.modules))
        XCTAssertTrue(set([.posts, .modules], owner: true).bar.contains(.modules))
        XCTAssertTrue(set([.posts, .modules], modules: true).bar.contains(.modules))
        XCTAssertFalse(set([.posts]).bar.contains(.modules))
    }

    func testSavedIsThePrimarysAlone() {
        XCTAssertFalse(set([.posts, .saved]).bar.contains(.saved),
                       "Even if a payload carried it, a visitor gets no Saved")
        XCTAssertTrue(set([.posts, .saved], owner: true).bar.contains(.saved))
        XCTAssertFalse(set([.posts, .saved], personal: false).bar.contains(.saved))
    }

    func testNonPersonGainsOnlyTheReadItReallyHas() {
        // No write path fills a secondary's following, so its count is
        // structurally zero and zero is no shelf; a real count, if one
        // ever arrives, carries the actor-keyed read it points at.
        // Modules join only from featured ids in the content set.
        XCTAssertEqual(set([.posts, .media], personal: false, links: true, modules: true).bar,
                       [.posts, .media, .followers])
        XCTAssertEqual(set([.posts], personal: false).bar, [.posts, .followers])
        XCTAssertEqual(set([.posts, .media, .modules], personal: false, modules: true).bar,
                       [.posts, .media, .modules, .followers])
        XCTAssertEqual(set([.posts, .media], personal: false, following: 3).bar,
                       [.posts, .media, .followers, .following])
        XCTAssertFalse(set([.posts, .following], personal: false).bar.contains(.following),
                       "Even if a payload carried it, a zero following is no shelf")
        // A person's Following is theirs at zero too.
        XCTAssertTrue(set([.posts]).bar.contains(.following))
        let page = set([.posts, .media], personal: false, links: true)
        XCTAssertFalse(page.canOpen(.following))
        XCTAssertTrue(set([.posts, .media], personal: false, following: 3).canOpen(.following))
        XCTAssertFalse(page.canOpen(.modules))
        XCTAssertFalse(page.canOpen(.connections))
        XCTAssertTrue(page.canOpen(.posts))
        XCTAssertTrue(page.canOpen(.followers))
    }

    // MARK: Routes and the initial landing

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

    func testRoutedOpeningLandsOnItsShelf() {
        let person = set([.posts, .modules], links: true, modules: true)
        let routes: [(ProfileSection, ProfileShelfTab)] = [(.posts, .posts),
                                 (.modules, .modules), (.followers, .followers),
                                 (.following, .following), (.connections, .connections),
                                 (.links, .links)]
        for (section, shelf) in routes {
            XCTAssertEqual(ProfileIdentityFlow.initialLanding(
                section: section, set: person, loadState: .loaded, hasProfile: true), shelf,
                "A route opened as \(section.rawValue) lands there, not at the cover")
        }
        XCTAssertNil(ProfileIdentityFlow.initialLanding(
            section: .overview, set: person, loadState: .loaded, hasProfile: true))
        // A kind surface lands on its followers and invents no
        // following at a structural zero; a real count lands there.
        let page = set([.posts, .media], personal: false)
        XCTAssertEqual(ProfileIdentityFlow.initialLanding(
            section: .followers, set: page, loadState: .loaded, hasProfile: true), .followers)
        XCTAssertNil(ProfileIdentityFlow.initialLanding(
            section: .following, set: page, loadState: .loaded, hasProfile: true))
        XCTAssertEqual(ProfileIdentityFlow.initialLanding(
            section: .following, set: set([.posts, .media], personal: false, following: 3),
            loadState: .loaded, hasProfile: true), .following)
        // A hidden built-in's route un-hides nothing for a visitor;
        // the owner lands on it transiently.
        XCTAssertNil(ProfileIdentityFlow.initialLanding(
            section: .posts, set: set([.media]), loadState: .loaded, hasProfile: true))
        XCTAssertEqual(ProfileIdentityFlow.initialLanding(
            section: .posts, set: set([.media], owner: true),
            loadState: .loaded, hasProfile: true), .posts)
    }

    func testUnavailableAndNotFoundIdentitiesHaveNoShelfToLandOn() {
        let person = set([.posts], links: true)
        for state in [ProfileLoadState.unavailable, .notFound] {
            XCTAssertNil(ProfileIdentityFlow.initialLanding(
                section: .followers, set: person, loadState: state, hasProfile: true))
            XCTAssertNil(ProfileIdentityFlow.initialLanding(
                section: .followers, set: person, loadState: state, hasProfile: false))
        }
        for state in [ProfileLoadState.idle, .loading, .failed("down")] {
            XCTAssertNil(ProfileIdentityFlow.initialLanding(
                section: .followers, set: person, loadState: state, hasProfile: false),
                "Nothing loaded, nothing to land on")
        }
    }

    // MARK: Landing geometry

    func testShelfLandsAtThePinLineWithTheFirstRowBelowTheFloatingBar() {
        // A person whose custom-tab row made the bar 90, not 54.
        let landing = ProfileShelfLanding(safeAreaTop: 59, shelfBarHeight: 90)
        XCTAssertEqual(landing.anchorY, 103, "Safe area plus the navigation bar")
        XCTAssertEqual(landing.floatingBarBottom, 193)
        XCTAssertEqual(landing.firstContentY, 201)
        XCTAssertGreaterThan(landing.firstContentY, landing.floatingBarBottom,
                             "The first row is fully below the floating shelf")
        // The nominal bar lands by the same rule.
        XCTAssertEqual(ProfileShelfLanding(safeAreaTop: 59, shelfBarHeight: 54).firstContentY, 165)
        // A kind surface has no pinned copy: the bar itself stands at
        // the pin line, below the header rather than under it.
        XCTAssertGreaterThan(landing.anchorY, 59)
    }

    func testLandingFractionIsMeasuredInsideTheInsetScrollRect() {
        let landing = ProfileShelfLanding(safeAreaTop: 59, shelfBarHeight: 54)
        // In a tab RootView reserves the chrome as a bottom margin.
        let tab = ProfileShelfViewport(containerHeight: 800, contentInsetTop: 0, contentInsetBottom: 90)
        let point = landing.unitPoint(viewport: tab)
        XCTAssertEqual(point.y, 103.0 / 710.0, accuracy: 0.0001)
        XCTAssertEqual(tab.contentInsetTop + point.y * 710, 103, accuracy: 0.001,
                       "Reconstructed, the anchor stands at the pin line")
        // The panel reserves nothing, and a top inset is honoured.
        let panel = ProfileShelfViewport(containerHeight: 800, contentInsetTop: 0, contentInsetBottom: 0)
        XCTAssertEqual(landing.unitPoint(viewport: panel).y, 103.0 / 800.0, accuracy: 0.0001)
        let inset = ProfileShelfViewport(containerHeight: 800, contentInsetTop: 20, contentInsetBottom: 0)
        XCTAssertEqual(20 + landing.unitPoint(viewport: inset).y * 780, 103, accuracy: 0.001)
        // Unmeasured yet: the old top alignment, never a wild fraction.
        XCTAssertEqual(landing.unitPoint(viewport: ProfileShelfViewport()), .top)
        XCTAssertLessThanOrEqual(landing.unitPoint(
            viewport: ProfileShelfViewport(containerHeight: 80)).y, 1)
    }

    // MARK: Post ownership and the live menu

    private func author(_ handle: String, actorID: String? = nil, id: String = "profile-x") -> SocialAuthor {
        var author = SocialAuthor(id: id, handle: handle, displayName: handle, avatarURL: nil)
        author.actorID = actorID
        return author
    }

    private func ownership(_ author: SocialAuthor?) -> PostOwnership {
        PostOwnership.resolve(
            author: author, accountID: "account-1", primaryHandle: "Andrei",
            actingActorID: "actor-acting", actingHandle: "acting.page",
            owned: [(actorID: "actor-owned", handle: "owned.co")],
            pages: [(actorID: "actor-editor", handle: "editor.page"),
                    (actorID: "actor-owned", handle: "owned.co")])
    }

    func testOwnershipResolvesEveryStandingFromTheRealLists() {
        XCTAssertEqual(ownership(author("andrei")), .primary, "Handles are case-insensitive")
        XCTAssertEqual(ownership(author("renamed", id: "account-1")), .primary)
        XCTAssertEqual(ownership(author("acting.page", actorID: "actor-acting")), .acting)
        XCTAssertEqual(ownership(author("owned.co", actorID: "actor-owned")), .owned,
                       "Owned wins over the pages list it also appears in")
        XCTAssertEqual(ownership(author("editor.page", actorID: "actor-editor")), .pageRole)
        // No actor id on an older payload: the handle still proves it.
        XCTAssertEqual(ownership(author("Editor.Page")), .pageRole)
        XCTAssertEqual(ownership(author("owned.co")), .owned)
        XCTAssertEqual(ownership(author("stranger", actorID: "actor-other")), .other)
        XCTAssertEqual(ownership(nil), .other, "Nothing proves an authorless post yours")
    }

    private func post(_ author: SocialAuthor?) -> SocialPost {
        SocialPost(id: "post-1", author: author, createdAt: Date(), editedAt: nil,
                   feed: nil, text: "Hello", kind: .text, visibility: .public,
                   audience: "public", media: [], link: nil, module: nil, glowColour: nil,
                   engagement: PostEngagement(liked: false, saved: false, reposted: false,
                                              viewerReaction: nil, likeCount: 0, replyCount: 0,
                                              repostCount: 0, quoteCount: 0, reactionCount: 0))
    }

    func testLiveMenuRowsNeverReportAManagedPostAndNeverOfferARefusedEdit() {
        var caps = PostBackendCapabilities.production
        caps.reportPost = true
        caps.deleteOwnPost = true
        for standing in [PostOwnership.acting, .owned, .pageRole] {
            // The live request every host opens, and the rail's own.
            let request = PostMenuRequest(
                post: post(author("editor.page", actorID: "actor-editor")),
                ownership: standing, anchor: .zero,
                hooks: PostMenuHooks(onSave: {}, onShare: {}))
            let rows = request.ownership.menuRows(capabilities: caps)
            XCTAssertFalse(rows.report, "\(standing) is never a stranger")
            XCTAssertFalse(rows.authorActions)
            XCTAssertFalse(rows.feedback)
            XCTAssertFalse(rows.edit, "No edit path accepts \(standing) yet")
            XCTAssertFalse(rows.delete, "Nor delete, whatever the flag does later")
            XCTAssertTrue(rows.interactions)
            let ids = PostContextActions.menu(ownership: standing, saved: false, capabilities: caps).map(\.id)
            XCTAssertFalse(ids.contains("report"))
            XCTAssertFalse(ids.contains("spam"))
            XCTAssertFalse(ids.contains("edit-post"))
            XCTAssertFalse(ids.contains("delete"))
            XCTAssertFalse(ids.contains("mute-author"))
        }
        let primary = PostOwnership.primary.menuRows(capabilities: caps)
        XCTAssertTrue(primary.edit)
        XCTAssertTrue(primary.delete)
        XCTAssertFalse(primary.report)
        let stranger = PostOwnership.other.menuRows(capabilities: caps)
        XCTAssertTrue(stranger.report, "A true stranger keeps Report")
        XCTAssertTrue(stranger.authorActions)
        XCTAssertFalse(stranger.edit)
        let strangerIDs = PostContextActions.menu(ownership: .other, saved: false, capabilities: caps).map(\.id)
        XCTAssertTrue(strangerIDs.contains("report"))
        XCTAssertTrue(strangerIDs.contains("spam"))
    }

    @MainActor
    func testRailLiveRequestCarriesTheResolvedStanding() {
        var caps = PostBackendCapabilities.production
        caps.reportPost = true
        caps.deleteOwnPost = true
        let rail = PostActionRail(
            post: post(author("editor.page", actorID: "actor-editor")),
            onLike: {}, onComment: {}, onSave: {}, onShare: {},
            glass: true, ownership: .pageRole)
        let request = rail.menuRequest(anchor: .zero)
        XCTAssertEqual(request.ownership, .pageRole)
        XCTAssertTrue(request.isOwn)
        XCTAssertFalse(request.ownership.menuRows(capabilities: caps).report)
        XCTAssertFalse(request.ownership.menuRows(capabilities: caps).edit)
    }

    // MARK: Modules failure

    func testModulesFailureNeedsFeaturedIdsAndACatalogueFailure() {
        XCTAssertNotNil(ProfileModulesLoadPolicy.failure(
            featuredIDs: ["a"], resolvedCount: 0, catalogueError: "unavailable"))
        XCTAssertNil(ProfileModulesLoadPolicy.failure(
            featuredIDs: [], resolvedCount: 0, catalogueError: "unavailable"),
            "No featured ids is a real empty")
        XCTAssertNil(ProfileModulesLoadPolicy.failure(
            featuredIDs: ["a"], resolvedCount: 0, catalogueError: nil),
            "Ids a loaded catalogue no longer carries are not a retryable failure")
        XCTAssertNil(ProfileModulesLoadPolicy.failure(
            featuredIDs: ["a"], resolvedCount: 1, catalogueError: "unavailable"))
    }

    @MainActor
    func testModulesShelfFailsHonestlyThenTheRetryResolves() async {
        let store = ProfileStore(client: GreenfieldClient(baseURL: nil))
        await store.loadModulesIfNeeded(
            .handle("ada"), handle: "ada", featuredIDs: ["digital.modula.vault-notes"],
            catalogue: [], catalogueError: "Product catalogue is unavailable. Pull to refresh.")
        let failed = store.session(for: .handle("ada"), handleHint: "ada")
        XCTAssertEqual(failed.modules.loadState, .failed("Unable to load modules."))
        XCTAssertEqual(failed.modules.lastError, "Unable to load modules.")
        XCTAssertTrue(failed.modules.items.isEmpty)

        // The retry reloads the catalogue first, then this resolution.
        let product = CatalogueProduct(
            moduleId: "digital.modula.vault-notes", productKind: "module", name: "Vault Notes",
            description: "Notes", publisherId: "modula", publisherName: "Modula",
            latestVersion: "1.7.0", status: "published", installable: true, platforms: ["ios"],
            betaClassification: nil,
            installability: .init(status: "available", reasonCode: nil, reason: nil))
        await store.loadModulesIfNeeded(
            .handle("ada"), handle: "ada", featuredIDs: ["digital.modula.vault-notes"],
            catalogue: [product], catalogueError: nil)
        let loaded = store.session(for: .handle("ada"), handleHint: "ada")
        XCTAssertEqual(loaded.modules.loadState, .loaded)
        XCTAssertNil(loaded.modules.lastError)
        XCTAssertEqual(loaded.modules.items.map(\.moduleId), ["digital.modula.vault-notes"])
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

// Finds 399, 400, 409 and 410: identity shelf views, the renamed
// tab, the light/dark identity look. Known-first ordering itself is
// a server query, tested there; here the route and choice truth.
final class IdentityShelfViewTests: XCTestCase {
    private func post(_ id: String, kind: SocialPostKind = .text, media: [String] = [],
                      likes: Int = 0, at seconds: TimeInterval = 0, pinned: Bool = false) -> SocialPost {
        var post = SocialPost(
            id: id, author: nil, createdAt: Date(timeIntervalSince1970: seconds), editedAt: nil,
            feed: nil, text: id, kind: kind, visibility: .public, audience: "public",
            media: media.enumerated().map { index, kind in
                SocialPostMedia(id: "\(id)-\(index)", url: nil, altText: nil, kind: kind, aspectRatio: nil)
            },
            link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(liked: false, saved: false, reposted: false,
                                       viewerReaction: nil, likeCount: likes, replyCount: 0,
                                       repostCount: 0, quoteCount: 0, reactionCount: 0))
        post.isPinned = pinned
        return post
    }

    func testAViewNeverShowsAPostOutsideIt() {
        // An older server answering unfiltered must not make Photos lie.
        let posts = [post("text"), post("photo", kind: .media, media: ["image"]),
                     post("video", kind: .media, media: ["video"]),
                     post("both", kind: .media, media: ["image", "video"]),
                     post("long", kind: .longPost), post("link", kind: .link)]
        func ids(_ view: IdentityPostView) -> [String] {
            IdentityPostQuery(view: view, sort: .recent).items(posts).map(\.id)
        }
        XCTAssertEqual(ids(.text), ["text", "long"])
        XCTAssertEqual(ids(.photos), ["photo", "both"])
        XCTAssertEqual(ids(.videos), ["video", "both"])
        XCTAssertEqual(ids(.media), ["photo", "video", "both"])
        XCTAssertEqual(ids(.all).count, 6)
    }

    func testMostLikedIsTheNamedOrderAndPinnedNeverJumpsIt() {
        let posts = [post("pinned", likes: 1, at: 30, pinned: true),
                     post("newer-tie", likes: 5, at: 20),
                     post("older-tie", likes: 5, at: 10),
                     post("top", likes: 9, at: 0)]
        let liked = IdentityPostQuery(view: .all, sort: .mostLiked).items(posts).map(\.id)
        XCTAssertEqual(liked, ["top", "newer-tie", "older-tie", "pinned"])
        let recent = IdentityPostQuery(view: .all, sort: .recent).items(posts).map(\.id)
        XCTAssertEqual(recent.first, "pinned", "Recent keeps the standing pinned-first shelf")
        // A repeated page row never duplicates a tile.
        XCTAssertEqual(IdentityPostQuery(view: .all, sort: .recent).items(posts + posts).count, 4)
    }

    func testTheDropdownRenamesTheTabAndTheFilterIsInTheAddress() {
        XCTAssertEqual(IdentityPostView.photos.tabTitle, "Photos")
        XCTAssertEqual(IdentityPostView.text.tabTitle, "Text")
        for view in IdentityPostView.allCases {
            let route = AppRoute.profile("ada", view.section)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route)
        }
        XCTAssertEqual(RouteParser.parse("https://modula.digital/profile/ada/photos"),
                       .profile("ada", .photos))
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .photos), .media)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .videos), .media)
        XCTAssertEqual(ProfileIdentityFlow.shelf(for: .textPosts), .posts)
        var choice = IdentityShelfChoice()
        choice.apply(section: .videos)
        XCTAssertEqual(choice.media, .videos)
        choice.apply(section: .overview)
        XCTAssertEqual(choice.media, .videos, "A plain opening never resets the choice")
    }

    func testOnlyPostsAndMediaCarryAChevronAndOnlyRealViewsStandInIt() {
        // Andrei, 2026-12-16: the dropdown stands on the tab
        // itself. Media renames to Photos or Videos, all media
        // stays reachable, and Reels is its own tab, never a
        // second Videos.
        XCTAssertEqual(IdentityTabDropdownPolicy.views(for: .media), [.media, .photos, .videos])
        XCTAssertEqual(IdentityTabDropdownPolicy.views(for: .media).map(\.menuTitle),
                       ["All media", "Photos", "Videos"])
        XCTAssertEqual(IdentityTabDropdownPolicy.views(for: .posts), [.all, .text],
                       "No Highlights and no Replies: nothing real stands behind them yet")
        for shelf in [ProfileShelfTab.reels, .modules, .followers, .following,
                      .connections, .links, .saved, .liked, .replies] {
            XCTAssertTrue(IdentityTabDropdownPolicy.views(for: shelf).isEmpty,
                          "\(shelf.title) has no views, so it gets no chevron")
        }
        // Every offered view is a query its own shelf can carry:
        // the choice the chevron writes is the page the shelf asks
        // the server for, never a label over another shelf's posts.
        var choice = IdentityShelfChoice()
        for view in IdentityTabDropdownPolicy.views(for: .media) {
            choice.media = view
            XCTAssertEqual(choice.query(for: .media)?.view, view)
        }
        for view in IdentityTabDropdownPolicy.views(for: .posts) {
            choice.posts = view
            XCTAssertEqual(choice.query(for: .posts)?.view, view)
        }
        XCTAssertEqual(IdentityShelfChoice().query(for: .reels),
                       IdentityPostQuery(view: .videos, sort: .recent),
                       "Reels keeps its own recent videos page whatever Media chose")
    }

    func testMediaDropdownCarriesTheSharedSortItApplies() {
        // The one shared sort orders Posts and Media alike, so
        // both chevrons offer it: Most liked picked on Posts can
        // leave Photos honestly unavailable until the server
        // confirms that order, and the Media dropdown itself must
        // carry the way back to Recent first.
        XCTAssertEqual(IdentityTabDropdownPolicy.sorts(for: .posts), [.recent, .mostLiked])
        XCTAssertEqual(IdentityTabDropdownPolicy.sorts(for: .media), [.recent, .mostLiked])
        XCTAssertEqual(IdentityTabDropdownPolicy.sorts(for: .media).map(\.title),
                       ["Recent first", "Most liked"])
        for shelf in [ProfileShelfTab.reels, .modules, .followers, .following,
                      .connections, .links, .saved, .liked, .replies] {
            XCTAssertTrue(IdentityTabDropdownPolicy.sorts(for: shelf).isEmpty,
                          "\(shelf.title) has no dropdown, so it gets no sort")
        }
        var choice = IdentityShelfChoice()
        choice.media = .photos
        choice.sort = .mostLiked
        XCTAssertEqual(choice.query(for: .media),
                       IdentityPostQuery(view: .photos, sort: .mostLiked),
                       "Media really applies the sort its dropdown now names")
        XCTAssertEqual(choice.query(for: .reels),
                       IdentityPostQuery(view: .videos, sort: .recent),
                       "Reels stays recent whatever the shared sort says")
        choice.sort = .recent
        XCTAssertEqual(choice.query(for: .media),
                       IdentityPostQuery(view: .photos, sort: .recent),
                       "Recent first in the Media dropdown is the way back")
    }

    func testSubmenuCustomisationGuardsVisibilityAndDefault() {
        var media = IdentityTabSubmenuCustomisation(shelf: .media)
        XCTAssertEqual(media.visibleViews, [.media, .photos, .videos])
        XCTAssertEqual(media.defaultView, .media)
        media.makeDefault(view: .photos)
        media.setViewVisible(.photos, false)
        XCTAssertEqual(media.defaultView, .media,
                       "Hiding the default moves it to the first item still on show")
        media.makeDefault(view: .photos)
        XCTAssertEqual(media.defaultView, .media, "A hidden item never becomes the default")
        media.setViewVisible(.media, false)
        media.setViewVisible(.videos, false)
        XCTAssertEqual(media.visibleViews, [.videos],
                       "The last visible item in a section can never be hidden")
        XCTAssertEqual(media.defaultView, .videos)
        var posts = IdentityTabSubmenuCustomisation(shelf: .posts)
        posts.setSortVisible(.recent, false)
        posts.setSortVisible(.mostLiked, false)
        XCTAssertEqual(posts.visibleSorts, [.mostLiked])
        XCTAssertEqual(posts.defaultSort, .mostLiked)
        // Tabs without a real dropdown carry no items to arrange.
        for shelf in [ProfileShelfTab.reels, .modules, .saved, .pictures] {
            let none = IdentityTabSubmenuCustomisation(shelf: shelf)
            XCTAssertTrue(none.viewOrder.isEmpty && none.sortOrder.isEmpty)
        }
    }

    func testSharedSortReconcilesAgainstTheTabOnShowWithOppositeHiddenSorts() {
        // Posts shows only Most liked, Media only Recent first.
        // Checking Posts and then Media let Media, out of sight,
        // overwrite the Posts tab on show with a sort its own
        // dropdown hides and no sort item selected.
        var posts = IdentityTabSubmenuCustomisation(shelf: .posts)
        posts.setSortVisible(.recent, false)
        posts.setViewVisible(.text, false)
        var media = IdentityTabSubmenuCustomisation(shelf: .media)
        media.setSortVisible(.mostLiked, false)
        media.setViewVisible(.photos, false)
        var choice = IdentityShelfChoice()
        choice.posts = .text
        choice.media = .photos
        choice.sort = .recent
        let onPosts = choice.reconciled(posts: posts, media: media, active: .posts)
        XCTAssertEqual(onPosts.sort, .mostLiked,
                       "The Posts tab on show keeps a sort its dropdown names")
        XCTAssertTrue(posts.visibleSorts.contains(onPosts.sort))
        XCTAssertEqual(onPosts.posts, .all, "A hidden view still falls back to its default")
        XCTAssertEqual(onPosts.media, .media, "The independent views reconcile on both tabs")
        choice.sort = .mostLiked
        let onMedia = choice.reconciled(posts: posts, media: media, active: .media)
        XCTAssertEqual(onMedia.sort, .recent,
                       "The Media tab on show keeps a sort its dropdown names")
        XCTAssertTrue(media.visibleSorts.contains(onMedia.sort))

        // The same trap swapped: Posts only Recent first, Media
        // only Most liked, in both directions again.
        posts = IdentityTabSubmenuCustomisation(shelf: .posts)
        posts.setSortVisible(.mostLiked, false)
        media = IdentityTabSubmenuCustomisation(shelf: .media)
        media.setSortVisible(.recent, false)
        choice = IdentityShelfChoice()
        choice.sort = .mostLiked
        XCTAssertEqual(choice.reconciled(posts: posts, media: media, active: .posts).sort,
                       .recent)
        choice.sort = .recent
        XCTAssertEqual(choice.reconciled(posts: posts, media: media, active: .media).sort,
                       .mostLiked)
        XCTAssertEqual(choice.reconciled(posts: posts, media: media, active: .posts).sort,
                       .recent, "A sort the tab on show names is never moved")
        XCTAssertEqual(choice.reconciled(posts: posts, media: media, active: .followers).sort,
                       .recent,
                       "A shelf with no shared sort leaves it; landing on a tab reconciles it")
    }

    func testSubmenuOrderAndChoicesArePerAccountIdentityAndTab() {
        let defaults = UserDefaults(suiteName: "identity-tab-submenu-tests")!
        defaults.removePersistentDomain(forName: "identity-tab-submenu-tests")
        var media = IdentityTabSubmenuCustomisation(shelf: .media)
        media.moveViews(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        media.setViewVisible(.photos, false)
        media.makeDefault(view: .videos)
        media.moveSorts(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        IdentityTabSubmenuStore.save(media, account: "Me", handle: "Ada", defaults: defaults)
        let loaded = IdentityTabSubmenuStore.load(
            account: "me", handle: "ada", shelf: .media, defaults: defaults)
        XCTAssertEqual(loaded, media)
        XCTAssertEqual(loaded.visibleViews, [.videos, .media])
        XCTAssertEqual(loaded.defaultView, .videos)
        XCTAssertEqual(loaded.visibleSorts, [.mostLiked, .recent])
        // Another identity, another account and the other tab all
        // keep the standing menu.
        XCTAssertEqual(IdentityTabSubmenuStore.load(account: "me", handle: "bea",
                                                    shelf: .media, defaults: defaults),
                       IdentityTabSubmenuCustomisation(shelf: .media))
        XCTAssertEqual(IdentityTabSubmenuStore.load(account: "you", handle: "ada",
                                                    shelf: .media, defaults: defaults),
                       IdentityTabSubmenuCustomisation(shelf: .media))
        XCTAssertEqual(IdentityTabSubmenuStore.load(account: "me", handle: "ada",
                                                    shelf: .posts, defaults: defaults),
                       IdentityTabSubmenuCustomisation(shelf: .posts))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes
            .contains("identity.tab-submenu.v1."))
        // A saved choice naming items that no longer stand, or
        // hiding everything, decodes to a menu that still works.
        let broken = IdentityTabSubmenuCustomisation(
            shelf: .media, encoded: "gone,photos|media,photos,videos|gone|recent|recent,most-liked|gone")
        XCTAssertEqual(broken.viewOrder, [.photos, .media, .videos])
        XCTAssertFalse(broken.visibleViews.isEmpty)
        XCTAssertFalse(broken.visibleSorts.isEmpty)
        XCTAssertTrue(broken.visibleViews.contains(broken.defaultView))
    }

    func testChoiceIsRememberedPerAccountAndIdentityOnly() {
        let defaults = UserDefaults(suiteName: "identity-shelf-choice-tests")!
        defaults.removePersistentDomain(forName: "identity-shelf-choice-tests")
        var choice = IdentityShelfChoice()
        choice.posts = .text
        choice.media = .videos
        choice.sort = .mostLiked
        IdentityShelfChoiceStore.save(choice, account: "Me", handle: "Ada", defaults: defaults)
        XCTAssertEqual(IdentityShelfChoiceStore.load(account: "me", handle: "ada", defaults: defaults), choice)
        XCTAssertEqual(IdentityShelfChoiceStore.load(account: "me", handle: "bo", defaults: defaults),
                       IdentityShelfChoice(), "One identity's videos never hide another's photos")
        XCTAssertEqual(IdentityShelfChoiceStore.load(account: "other", handle: "ada", defaults: defaults),
                       IdentityShelfChoice(), "No choice crosses accounts")
        XCTAssertEqual(IdentityShelfChoice(encoded: "videos|text|popular"), IdentityShelfChoice(),
                       "A view in the wrong slot, or an unnamed sort, is no choice at all")
        XCTAssertEqual(choice.query(for: .reels),
                       IdentityPostQuery(view: .videos, sort: .recent))
        XCTAssertNil(choice.query(for: .followers))
    }

    func testIdentityLookClearsTheFloorInBothSchemesAndStaysItself() {
        for accent in ProfileAccent.allCases {
            let colour = IdentityLookColour(hex: accent.hex)!
            XCTAssertGreaterThanOrEqual(
                IdentityLook.variant(colour, dark: false).contrast(against: IdentityLook.lightGround),
                IdentityLook.contrastFloor, accent.title)
            XCTAssertGreaterThanOrEqual(
                IdentityLook.variant(colour, dark: true).contrast(against: IdentityLook.darkGround),
                IdentityLook.contrastFloor, accent.title)
        }
        // Near-white on light and near-black on dark are moved; a
        // colour already readable is exact, never restyled.
        let pale = IdentityLookColour(hex: "#FAFAFA")!
        XCTAssertNotEqual(IdentityLook.variant(pale, dark: false), pale)
        XCTAssertEqual(IdentityLook.variant(pale, dark: true), pale)
        let deep = IdentityLookColour(hex: "#101018")!
        XCTAssertNotEqual(IdentityLook.variant(deep, dark: true), deep)
        XCTAssertNil(IdentityLookColour(hex: "violet"))
        XCTAssertNil(IdentityLookColour(hex: "#12345"))
        XCTAssertNil(IdentityLook.color(hex: nil, scheme: .dark))
    }

    func testIdentityColourSavesAndClearsThroughTheRealPayload() {
        var original = ProfileEditDraft(displayName: "Ada", bio: "", headline: "",
                                        visibility: .public, expectedVersion: 3,
                                        accent: nil, featuredModuleIDs: [], links: [])
        var draft = original
        draft.coverColour = "#7656D6"
        XCTAssertEqual(draft.changedFields(from: original), [.look])
        XCTAssertEqual(ProfileEditPayload.make(draft: draft, original: original)["coverColour"],
                       .string("#7656D6"))
        original.coverColour = "#7656D6"
        draft.coverColour = nil
        XCTAssertEqual(ProfileEditPayload.make(draft: draft, original: original)["coverColour"], .null)
        XCTAssertNil(ProfileEditPayload.make(draft: original, original: original)["coverColour"],
                     "An unchanged colour is never rewritten")
    }

    func testShelfChoicesArePurgedWithTheAccount() {
        let name = "identity-shelf-purge-tests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        var choice = IdentityShelfChoice()
        choice.media = .videos
        IdentityShelfChoiceStore.save(choice, account: "me", handle: "ada", defaults: defaults)
        IdentityShelfChoiceStore.save(choice, account: "me", handle: "bo", defaults: defaults)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains {
            IdentityShelfChoiceStore.key(account: "me", handle: "ada").hasPrefix($0)
        }, "The purge family must cover the real key, not a copy of it")
        AccountScopedDefaultsPurge.purge(
            defaults: defaults, widgetDefaults: nil, diskDirectories: [],
            temporaryDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString),
            spotlightPurge: {}, dimonWalletPurge: {})
        XCTAssertEqual(IdentityShelfChoiceStore.load(account: "me", handle: "ada", defaults: defaults),
                       IdentityShelfChoice(),
                       "No visited identity or choice outlives the account")
        XCTAssertEqual(IdentityShelfChoiceStore.load(account: "me", handle: "bo", defaults: defaults),
                       IdentityShelfChoice())
    }

    func testMostLikedStandsOnlyOnTheServerEcho() {
        let liked = IdentityPostQuery(view: .photos, sort: .mostLiked)
        // An older server: no echo at all, however many posts it sent.
        let older = ProfilePayloadDecoder.postPage(from: .object([
            "items": .array([]), "hasMore": .bool(true), "nextCursor": .string("c")]))
        XCTAssertNil(older.appliedSort)
        XCTAssertFalse(liked.isConfirmed(by: older),
                       "A recent subset must never stand under Most liked")
        let wrong = ProfilePayloadDecoder.postPage(from: .object([
            "items": .array([]),
            "applied": .object(["view": .string("all"), "sort": .string("most-liked")])]))
        XCTAssertFalse(liked.isConfirmed(by: wrong), "The view must match too")
        let exact = ProfilePayloadDecoder.postPage(from: .object([
            "items": .array([]),
            "applied": .object(["view": .string("photos"), "sort": .string("most-liked")])]))
        XCTAssertTrue(liked.isConfirmed(by: exact))
        // Recent views are checked post by post on the phone, so an
        // older server can still answer them honestly.
        XCTAssertTrue(IdentityPostQuery(view: .photos, sort: .recent).isConfirmed(by: older))
        // Known-first is the same gate: no echo, no headings.
        XCTAssertNil(ProfilePayloadDecoder.peoplePage(from: .object([
            "items": .array([])])).appliedOrder)
        XCTAssertEqual(ProfilePayloadDecoder.peoplePage(from: .object([
            "items": .array([]),
            "applied": .object(["order": .string("known-first")])])).appliedOrder,
            "known-first")
    }

    func testACancelledShelfRetriesInsteadOfClaimingEmpty() {
        XCTAssertTrue(ProfileShelfLoadPolicy.shouldLoad(nil))
        var collection = ProfileCollectionState<SocialPost>()
        XCTAssertTrue(ProfileShelfLoadPolicy.shouldLoad(collection),
                      "Idle is a cancelled load, not an empty shelf")
        collection.loadState = .failed("Unable to load posts.")
        XCTAssertTrue(ProfileShelfLoadPolicy.shouldLoad(collection))
        collection.loadState = .unavailable
        XCTAssertTrue(ProfileShelfLoadPolicy.shouldLoad(collection),
                      "A deployed server is picked up on the next opening")
        collection.loadState = .loaded
        XCTAssertFalse(ProfileShelfLoadPolicy.shouldLoad(collection),
                       "A loaded empty is a real empty")
        collection.loadState = .loading
        XCTAssertFalse(ProfileShelfLoadPolicy.shouldLoad(collection))
        collection.items = [post("one")]
        collection.loadState = .failed("Unable to load posts.")
        XCTAssertFalse(ProfileShelfLoadPolicy.shouldLoad(collection),
                       "Rows already on screen are not reloaded away")
    }
}

// Identity text tabs (2026-12-15): one row of words, shelves then
// the real custom tabs, one selection, and a posts layout that
// belongs to one account, one identity and one tab.
final class IdentityTextTabTests: XCTestCase {
    private func custom(_ id: String, kind: String = "collection", title: String? = nil) -> ProfileTabDto {
        ProfileTabDto(id: id, kind: kind, builtinKey: nil, title: title ?? id, icon: nil,
                      target: ProfileTabTarget(), position: 0, hidden: false,
                      version: 1, createdAt: nil, updatedAt: nil)
    }

    func testOneRowShelvesThenRealCustomsAlwaysNamed() {
        let entries = IdentityTextTabs.entries(
            shelves: [.posts, .media, .saved, .posts],
            shelfTitle: { $0 == .media ? "Photos" : $0.title },
            customs: [custom("notes", kind: "module", title: "Notes"),
                      custom("site", kind: "link", title: "Site"),
                      custom("notes", kind: "module", title: "Notes again")])
        XCTAssertEqual(entries.map(\.title), ["Posts", "Photos", "Saved", "Notes", "Site"],
                       "Shelves as the policy sent them (the view's name kept), customs in DTO order, no repeat, nothing hardcoded")
        XCTAssertEqual(entries.map(\.accessibilityIdentifier),
                       ["profile.tab.posts", "profile.tab.media", "profile.tab.saved",
                        "profile.tab.custom.notes", "profile.tab.custom.site"])
        XCTAssertEqual(entries.map(\.isLink), [false, false, false, false, true])
        XCTAssertTrue(IdentityTextTabs.entries(shelves: [], shelfTitle: \.title, customs: []).isEmpty)
    }

    func testSameNamedCustomCarriesItsTargetAndNothingIsDropped() {
        let saved = ProfileTabDto(id: "hello", kind: "collection", builtinKey: nil,
                                  title: "Saved", icon: nil,
                                  target: ProfileTabTarget(collectionId: "c1", collectionName: "Hello"),
                                  position: 0, hidden: false, version: 1,
                                  createdAt: nil, updatedAt: nil)
        let entries = IdentityTextTabs.entries(
            shelves: [.posts, .saved], shelfTitle: \.title, customs: [saved])
        XCTAssertEqual(entries.map(\.title), ["Posts", "Saved", "Saved \u{00B7} Hello"],
                       "A different destination is never deduped away; it is told apart")
        let video = ProfileTabDto(id: "v", kind: "builtin", builtinKey: "video",
                                  title: "Video", icon: nil, target: ProfileTabTarget(),
                                  position: 0, hidden: false, version: 1,
                                  createdAt: nil, updatedAt: nil)
        XCTAssertEqual(video.identityDisplayTitle, "Reels",
                       "The editor names the shelf the row shows")
    }

    func testExactlyOneSelectionAndTheHiddenTransientIsNone() {
        let shelves: [ProfileShelfTab] = [.posts, .media]
        let customs = [custom("notes")]
        XCTAssertEqual(IdentityTextTabs.selected(shelf: .posts, shelves: shelves,
                                                 customID: "notes", customs: customs),
                       .custom("notes"),
                       "A custom tab on show deselects the shelf under it")
        XCTAssertEqual(IdentityTextTabs.selected(shelf: .media, shelves: shelves,
                                                 customID: "gone", customs: customs),
                       .shelf(.media),
                       "A deleted or hidden custom tab selects nothing of its own")
        XCTAssertNil(IdentityTextTabs.selected(shelf: .modules, shelves: shelves,
                                               customID: nil, customs: customs),
                     "The owner's hidden built-in never rejoins the bar")
    }

    func testLayoutIsPerAccountIdentityAndTabWithTheGlobalOnlyAsAStart() {
        let name = "identity-tab-layout-tests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "me", handle: "ada", tab: .posts,
                                                   defaults: defaults), .grid)
        // A legacy circles experiment never becomes an unchosen
        // slot's opening canvas (2026-12-15 video)...
        defaults.set(ProfilePostLayout.circles.rawValue, forKey: IdentityTabLayoutStore.legacyKey)
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "me", handle: "ada", tab: .posts,
                                                   defaults: defaults), .grid)
        // ...and choosing writes the scoped slot alone.
        IdentityTabLayoutStore.save(.list, account: "Me", handle: "Ada", tab: .posts, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: IdentityTabLayoutStore.legacyKey),
                       ProfilePostLayout.circles.rawValue, "The global is never rewritten")
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "me", handle: "ada", tab: .posts,
                                                   defaults: defaults), .list)
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "me", handle: "bo", tab: .posts,
                                                   defaults: defaults), .grid,
                       "One identity's list never rearranges another")
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "other", handle: "ada", tab: .posts,
                                                   defaults: defaults), .grid,
                       "No layout crosses accounts")
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "me", handle: "ada", tab: .media,
                                                   defaults: defaults), .grid,
                       "The slot is the tab's own")
        // Circles chosen for this tab itself still stand.
        IdentityTabLayoutStore.save(.circles, account: "me", handle: "ada", tab: .media, defaults: defaults)
        XCTAssertEqual(IdentityTabLayoutStore.load(account: "me", handle: "ada", tab: .media,
                                                   defaults: defaults), .circles)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains {
            IdentityTabLayoutStore.key(account: "me", handle: "ada", tab: .posts).hasPrefix($0)
        }, "The purge family must cover the real key, not a copy of it")
    }
}

/// Identity picture/cover (2026-12-16): the production-safe editor's
/// pure facts, and the server-#558 contract decoded whole or not at
/// all. No network: the gate itself is capability plus a succeeded
/// list, and these pin what a succeeded list may contain.
final class IdentityMediaTests: XCTestCase {
    private func itemJSON(
        _ overrides: [String: JSONValue] = [:], removing: [String] = []
    ) -> JSONValue {
        var object: [String: JSONValue] = [
            "id": .string("11111111-1111-4111-8111-111111111111"),
            "profileId": .string("profile-ada"),
            "kind": .string("avatar"),
            "attachmentId": .string("22222222-2222-4222-8222-222222222222"),
            "mediaKind": .string("image"),
            "mimeType": .string("image/gif"),
            "url": .string("https://api.example/v1/attachments/a/content"),
            "previewUrl": .string("https://api.example/v1/attachments/a/preview"),
            "altText": .string("Ada waving"),
            "isCurrent": .bool(true),
            "createdAt": .string("2026-12-16T10:00:00.000Z"),
            "reactionCount": .number(3),
            "commentCount": .number(2),
            "viewerReaction": .string("funny"),
            "viewerSaved": .bool(true),
            "canComment": .bool(true),
        ]
        for (key, value) in overrides { object[key] = value }
        for key in removing { object.removeValue(forKey: key) }
        return .object(object)
    }

    func testIdentityMediaItemDecodesWhole() {
        let item = IdentityMediaItem.from(itemJSON())
        XCTAssertEqual(item?.kind, .avatar)
        XCTAssertEqual(item?.viewerReaction, .funny)
        XCTAssertEqual(item?.reactionCount, 3)
        XCTAssertEqual(item?.commentCount, 2)
        XCTAssertEqual(item?.altText, "Ada waving")
        XCTAssertEqual(item?.isGIF, true)
        XCTAssertEqual(item?.stillURL?.path.hasSuffix("/preview"), true,
                       "Motion off shows the server still, never the animation")
    }

    func testIdentityMediaItemRefusesAPartialContract() {
        XCTAssertNil(IdentityMediaItem.from(itemJSON(removing: ["reactionCount"])),
                     "A missing count is never rounded down to zero")
        XCTAssertNil(IdentityMediaItem.from(itemJSON(removing: ["commentCount"])))
        XCTAssertNil(IdentityMediaItem.from(itemJSON(["viewerReaction": .string("fire")])),
                     "The post vocabulary is not this route's")
        XCTAssertNil(IdentityMediaItem.from(itemJSON(["kind": .string("banner")])))
        XCTAssertNil(IdentityMediaItem.from(itemJSON(["url": .string("http://api.example/a")])))
        XCTAssertNil(IdentityMediaItem.from(itemJSON(["reactionCount": .number(-1)])))
    }

    func testVideoWithoutADerivativeHasNoStill() {
        let item = IdentityMediaItem.from(itemJSON(
            ["mediaKind": .string("video"), "mimeType": .string("video/mp4"),
             "durationSeconds": .number(9), "viewerReaction": .null],
            removing: ["previewUrl"]))
        XCTAssertEqual(item?.isVideo, true)
        XCTAssertNil(item?.stillURL, "A clip is never handed to an image decoder")
        XCTAssertNil(item?.viewerReaction)
    }

    func testReactionVocabularyIsTheServersSix() {
        XCTAssertEqual(IdentityMediaReaction.allCases.map(\.rawValue),
                       ["like", "love", "celebrate", "insightful", "support", "funny"])
    }

    func testMotionStopsForReduceMotionLowPowerAndDataSaver() {
        XCTAssertTrue(IdentityMediaMotion.allowsMotion(
            reduceMotion: false, lowPower: false, dataSaver: false))
        XCTAssertFalse(IdentityMediaMotion.allowsMotion(
            reduceMotion: true, lowPower: false, dataSaver: false))
        XCTAssertFalse(IdentityMediaMotion.allowsMotion(
            reduceMotion: false, lowPower: true, dataSaver: false))
        XCTAssertFalse(IdentityMediaMotion.allowsMotion(
            reduceMotion: false, lowPower: false, dataSaver: true))
    }

    func testAdjustmentsIdentityAndPicturesNeverInTheCanonicalFallback() {
        XCTAssertTrue(IdentityPhotoAdjustments().isIdentity)
        XCTAssertFalse(IdentityPhotoAdjustments(quarterTurns: 1).isIdentity)
        XCTAssertFalse(IdentityPhotoAdjustments(filter: .mono).isIdentity)
        XCTAssertFalse(ModulaProfile.canonicalTabs.contains { $0.builtinKey == "pictures" },
                       "An older server must never grow a Pictures tab")
        XCTAssertFalse(ProfileShelfTab.visible(isOwnProfile: true).contains(.pictures))
    }

    func testCommentDecodesWholeOrNotAtAll() {
        let json: JSONValue = .object([
            "id": .string("33333333-3333-4333-8333-333333333333"),
            "itemId": .string("11111111-1111-4111-8111-111111111111"),
            "author": .object([
                "id": .string("profile-bo"), "handle": .string("bo"),
                "displayName": .string("Bo"),
            ]),
            "text": .string("Lovely."),
            "createdAt": .string("2026-12-16T11:00:00.000Z"),
            "canDelete": .bool(false),
        ])
        XCTAssertEqual(IdentityMediaComment.from(json)?.authorHandle, "bo")
        XCTAssertNil(IdentityMediaComment.from(.object(["id": .string("x")])))
    }
}

/// Andrei's 2026-12-17 identity video: the pure rules behind the
/// lone-post card, the brand-correct Focus default and the capped
/// post-swipe travel.
final class IdentityVideo1217Tests: XCTestCase {
    func testLonePostAloneLeavesTheGrid() {
        XCTAssertTrue(IdentityPostShelfPolicy.lonePostUsesFullWidthCard(postCount: 1))
        XCTAssertFalse(IdentityPostShelfPolicy.lonePostUsesFullWidthCard(postCount: 0))
        XCTAssertFalse(IdentityPostShelfPolicy.lonePostUsesFullWidthCard(postCount: 2))
        XCTAssertFalse(IdentityPostShelfPolicy.lonePostUsesFullWidthCard(postCount: 30))
    }

    func testOnlyTheServerFocusDefaultIsReworded() {
        XCTAssertEqual(IdentityFocusDisplay.text("Ready in Modula"), "Ready in modula")
        // A person's own words stand exactly as sent.
        XCTAssertEqual(IdentityFocusDisplay.text("Ready in Modula!"), "Ready in Modula!")
        XCTAssertEqual(IdentityFocusDisplay.text("Building something"), "Building something")
        XCTAssertEqual(IdentityFocusDisplay.text(""), "")
    }

    func testSwipeTravelIsWholeThenResistedThenCapped() {
        let threshold = PostGestureThresholds.swipeCommitDistance
        XCTAssertEqual(PostGestureThresholds.swipeRenderedOffset(translationX: 0), 0)
        XCTAssertEqual(PostGestureThresholds.swipeRenderedOffset(translationX: 40), 40)
        XCTAssertEqual(PostGestureThresholds.swipeRenderedOffset(translationX: -threshold), -threshold)
        // A finger dragged across the whole phone cannot take the
        // post with it, either way.
        let cap = threshold + PostGestureThresholds.swipeMaximumOvershoot
        XCTAssertEqual(PostGestureThresholds.swipeRenderedOffset(translationX: 400), cap)
        XCTAssertEqual(PostGestureThresholds.swipeRenderedOffset(translationX: -400), -cap)
        // Just past the threshold the card still answers, at a third.
        XCTAssertEqual(
            PostGestureThresholds.swipeRenderedOffset(translationX: threshold + 30),
            threshold + 9, accuracy: 0.001)
    }
}
