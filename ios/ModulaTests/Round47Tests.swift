import XCTest
@testable import Modula

@MainActor
final class Round47Tests: XCTestCase {
    private func scratch() -> UserDefaults {
        let name = "round47.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testUnwrittenAndDefaultValuedKeysAreNotChanged() {
        let d = scratch()
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
        d.set(false, forKey: ModulaPreferences.Key.batteryDataSaver) // same as default
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
    }

    func testChangedAndReset() {
        let d = scratch()
        d.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        d.set("for-you", forKey: ModulaPreferences.Key.feedDefaultMode)
        XCTAssertEqual(Set(SettingsChangedDefaults.changed(in: d).map(\.key)),
                       [ModulaPreferences.Key.batteryDataSaver, ModulaPreferences.Key.feedDefaultMode])
        SettingsChangedDefaults.resetAll(in: d)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
        XCTAssertNil(d.object(forKey: ModulaPreferences.Key.batteryDataSaver))
    }

    func testKeysAreUniqueAndDescribed() {
        let keys = SettingsChangedDefaults.entries.map(\.key)
        XCTAssertEqual(keys.count, Set(keys).count)
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("for-you")), "For You")
        XCTAssertEqual(SettingsChangedDefaults.describe(.bool(true)), "On")
    }

    func testRecentRemove() {
        let saved = SettingsRecentSearches.all
        defer { UserDefaults.standard.set(saved, forKey: SettingsRecentSearches.key) }
        SettingsRecentSearches.add("privacy")
        SettingsRecentSearches.remove("PRIVACY")
        XCTAssertFalse(SettingsRecentSearches.all.contains("privacy"))
    }

    // MARK: S07 anchors + M05 landing (written on the VPS, unexecuted)

    func testBatteryWordsChooseTheControlNotLowPower() {
        func a(_ q: String) -> String? { SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: q) }
        XCTAssertEqual(a("data saver"), "battery.dataSaver")
        XCTAssertEqual(a("low power"), "battery.lowPower")
        XCTAssertEqual(a("autoplay on cellular"), "network.autoplayCellular")
        XCTAssertEqual(a("extra motion"), "settings.battery.reduceMotionExtra")
        XCTAssertNil(a("battery"), "a plain search lands at the top, never a guessed control")
    }

    func testNetworkWordsAndRegisteredFallback() {
        func a(_ q: String) -> String? { SettingsAnchorResolver.anchor(for: .network(.root), registered: "battery.network", query: q) }
        XCTAssertEqual(a("preload"), "settings.network.preloadMedia")
        XCTAssertEqual(a("wifi uploads"), "settings.network.preferWiFiUploads")
        XCTAssertEqual(a("network"), "battery.network")
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .privacy(.appLock), registered: "privacy.appLock", query: "anything"), "privacy.appLock")
        XCTAssertNil(SettingsAnchorResolver.anchor(for: .account(.username), registered: nil, query: "username"))
    }

    func testEverySharedPageRouteCarriesAnAnchor() {
        let shared: [SettingsRoute] = [
            .appearance(.theme), .appearance(.darkStyle), .appearance(.accent), .appearance(.typography),
            .appearance(.fontFamily), .appearance(.textSize), .appearance(.density), .appearance(.motion),
            .appearance(.haptics), .appearance(.contrastTransparency), .appearance(.iconStyle),
            .appearance(.interfaceShape), .appearance(.moduleBranding),
            .gestures(.root), .finder(.root), .sharing(.root), .keyboard(.root), .photos(.root), .focus(.root),
            .privacy(.privacy), .privacy(.appLock), .privacy(.biometrics), .network(.root),
        ]
        for route in shared {
            XCTAssertNotNil(SettingsRegistry.destination(for: route)?.anchor, "shared page without an anchor: \(route)")
        }
        // Dedicated pages and page tops stay anchor-free.
        XCTAssertNil(SettingsRegistry.destination(for: .account(.username))?.anchor)
        XCTAssertNil(SettingsRegistry.destination(for: .privacy(.root))?.anchor)
        XCTAssertNil(SettingsRegistry.destination(for: .battery(.root))?.anchor)
        // Appearance sub-routes land on distinct controls, except Dark Style,
        // whose choices only render in dark and so lands on Theme.
        let appearance = shared.prefix(13).compactMap { SettingsRegistry.destination(for: $0)?.anchor }
        XCTAssertEqual(Set(appearance).count, 12)
    }

    func testChangedEntriesNameTheControlAndItsRealPage() {
        let byKey = Dictionary(uniqueKeysWithValues: SettingsChangedDefaults.entries.map { ($0.key, $0) })
        XCTAssertEqual(SettingsChangedDefaults.entries.count, 72)
        for entry in SettingsChangedDefaults.entries {
            XCTAssertFalse(entry.anchor.isEmpty, entry.key)
        }
        XCTAssertEqual(byKey[ModulaPreferences.Key.batteryDataSaver]?.anchor, "battery.dataSaver")
        XCTAssertEqual(byKey[ModulaPreferences.Key.mediaVideoQuality]?.route, .media(.video))
        XCTAssertEqual(byKey[ModulaPreferences.Key.chatsLinkPreviews]?.route, .chats(.previews))
        XCTAssertEqual(byKey[ModulaPreferences.Key.chatsReadReceiptsDisplay]?.route, .chats(.privacy))
        XCTAssertEqual(byKey[ModulaPreferences.Key.cameraGrid]?.route, .camera(.capture))
        XCTAssertEqual(byKey[ModulaPreferences.Key.creatorDefaultAudience]?.route, .creator(.studio))
        XCTAssertEqual(byKey[ModulaPreferences.Key.audioVoicePlaybackSpeed]?.anchor, ModulaPreferences.Key.audioVoicePlaybackSpeed)
        // Anchors are unique, so no two changed controls fight over one id.
        let anchors = SettingsChangedDefaults.entries.map(\.anchor)
        XCTAssertEqual(anchors.count, Set(anchors).count)
    }

    // MARK: S08 changed-settings scope + reset never widens privacy (written on the VPS, unexecuted)

    private func entry(_ key: String) -> SettingsChangedDefaults.Entry {
        SettingsChangedDefaults.entries.first { $0.key == key }!
    }

    /// Every stored audience that is not an explicit Everyone survives an
    /// individual reset and Reset All, and the composer reader never makes
    /// it Everyone either.
    func testResetNeverWidensTheDefaultAudience() {
        let key = ModulaPreferences.Key.creatorDefaultAudience
        let matrix: [(String, AudienceSelection)] = [
            ("followers", .followers), ("private", .onlyMe),
            ("close", .onlyMe), ("onlyMe", .onlyMe), ("only-me", .onlyMe),
            ("", .onlyMe), ("unrecognised", .onlyMe), ("PUBLIC", .onlyMe),
        ]
        for (raw, expected) in matrix {
            let d = scratch()
            let previous = ModulaPreferences.store
            ModulaPreferences.store = d
            defer { ModulaPreferences.store = previous }
            d.set(raw, forKey: key)
            d.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
            XCTAssertTrue(SettingsChangedDefaults.isKeptFromReset(entry(key), in: d), raw)
            XCTAssertFalse(SettingsChangedDefaults.reset(entry(key), in: d), raw)
            XCTAssertEqual(SettingsChangedDefaults.resetAll(in: d).map(\.key), [key], raw)
            XCTAssertEqual(d.string(forKey: key), raw, "reset rewrote the audience: \(raw)")
            XCTAssertNil(d.object(forKey: ModulaPreferences.Key.batteryDataSaver), raw)
            XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, expected, raw)
            XCTAssertNotEqual(ModulaPreferences.creatorDefaultAudience, .everyone, raw)
        }
    }

    func testWronglyTypedAudienceIsListedKeptAndOnlyMe() {
        let key = ModulaPreferences.Key.creatorDefaultAudience
        let d = scratch()
        let previous = ModulaPreferences.store
        ModulaPreferences.store = d
        defer { ModulaPreferences.store = previous }
        d.set(42, forKey: key)
        XCTAssertEqual(SettingsChangedDefaults.changed(in: d).map(\.key), [key])
        XCTAssertEqual(SettingsChangedDefaults.resetAll(in: d).map(\.key), [key])
        XCTAssertNotNil(d.object(forKey: key))
        XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, .onlyMe)
    }

    func testAbsentAndExplicitEveryoneAreTheShippedDefault() {
        let key = ModulaPreferences.Key.creatorDefaultAudience
        let d = scratch()
        let previous = ModulaPreferences.store
        ModulaPreferences.store = d
        defer { ModulaPreferences.store = previous }
        XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, .everyone)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
        d.set("public", forKey: key)
        XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, .everyone)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty, "the default is not a change")
        XCTAssertFalse(SettingsChangedDefaults.isKeptFromReset(entry(key), in: d))
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("public")), "Everyone")
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("private")), "Only Me")
    }

    /// Direction-aware: narrower than the default is kept, wider is reset
    /// back to the safer default, ordinary preferences reset as before.
    func testResetAllKeepsNarrowerChoicesAndResetsTheRest() {
        let d = scratch()
        let keptKeys = [ModulaPreferences.Key.creatorDefaultAudience, ModulaPreferences.Key.chatsLinkPreviews,
                        ModulaPreferences.Key.chatsReadReceiptsDisplay, ModulaPreferences.Key.sharingIncludeHandle]
        d.set("private", forKey: ModulaPreferences.Key.creatorDefaultAudience)
        d.set(false, forKey: ModulaPreferences.Key.chatsLinkPreviews)
        d.set(false, forKey: ModulaPreferences.Key.chatsReadReceiptsDisplay)
        d.set(false, forKey: ModulaPreferences.Key.sharingIncludeHandle)
        // Wider than shipped: resetting stops photo metadata leaving the device.
        d.set(true, forKey: ModulaPreferences.Key.mediaSaveOriginals)
        d.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        d.set("for-you", forKey: ModulaPreferences.Key.feedDefaultMode)
        XCTAssertEqual(Set(SettingsChangedDefaults.kept(in: d).map(\.key)), Set(keptKeys))
        XCTAssertEqual(SettingsChangedDefaults.resettable(in: d).count, 3)
        XCTAssertEqual(Set(SettingsChangedDefaults.resetAll(in: d).map(\.key)), Set(keptKeys))
        XCTAssertEqual(Set(SettingsChangedDefaults.changed(in: d).map(\.key)), Set(keptKeys))
        XCTAssertEqual(d.string(forKey: ModulaPreferences.Key.creatorDefaultAudience), "private")
        for key in keptKeys.dropFirst() { XCTAssertEqual(d.object(forKey: key) as? Bool, false, key) }
        XCTAssertNil(d.object(forKey: ModulaPreferences.Key.mediaSaveOriginals))
        // A second Reset All has nothing to do and still keeps them.
        XCTAssertTrue(SettingsChangedDefaults.resettable(in: d).isEmpty)
        XCTAssertEqual(Set(SettingsChangedDefaults.resetAll(in: d).map(\.key)), Set(keptKeys))
    }

    func testCoverageCopyNamesWhatIsMissingAndCountsTheList() {
        let note = SettingsChangedDefaults.coverageNote
        XCTAssertTrue(note.contains("\(SettingsChangedDefaults.entries.count) device preferences"), note)
        XCTAssertTrue(note.contains("does not cover everything in Settings"), note)
        for missing in ["appearance", "browser data", "digests", "Nodus backup", "Gesture Navigation", "server settings"] {
            XCTAssertTrue(note.contains(missing), missing)
        }
        XCTAssertFalse(note.contains("Everything is on its default"))
        XCTAssertTrue(SettingsChangedDefaults.keptNote.contains("never widens your default audience"))
    }

    /// The boundary the device export already drew (#545) is the one reset
    /// respects: none of these may travel in an export file either.
    func testKeptKeysStayOutOfTheExportAllowlist() {
        let exported = Set(DeviceSettingsBackup.fields.map(\.key))
        for key in [ModulaPreferences.Key.creatorDefaultAudience, ModulaPreferences.Key.chatsLinkPreviews,
                    ModulaPreferences.Key.sharingIncludeHandle, ModulaPreferences.Key.mediaSaveOriginals] {
            XCTAssertFalse(exported.contains(key), key)
        }
    }

    func testWronglyTypedOrdinaryPreferenceIsListedAndResettable() {
        let d = scratch()
        d.set("yes", forKey: ModulaPreferences.Key.batteryDataSaver)
        XCTAssertEqual(SettingsChangedDefaults.changed(in: d).map(\.key),
                       [ModulaPreferences.Key.batteryDataSaver])
        XCTAssertTrue(SettingsChangedDefaults.resetAll(in: d).isEmpty)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
    }

    // MARK: Audience fail closed (PR 568 review follow-up, written on the VPS, unexecuted)

    /// One parser, two answers: display keeps unknown unknown, a choice
    /// or a publish narrows it to Only Me. The server post enum is
    /// exactly public, followers, private, so close is unknown here and
    /// is never widened to Followers.
    func testAudienceMatrixDisplayUnknownPublishOnlyMe() {
        let known: [(String, AudienceSelection, String)] = [
            ("public", .everyone, "Everyone"),
            ("followers", .followers, "Followers"),
            ("private", .onlyMe, "Only Me"),
            ("only-me", .onlyMe, "Only Me"),
            ("only_me", .onlyMe, "Only Me"),
        ]
        for (raw, expected, title) in known {
            XCTAssertEqual(AudienceSelection.known(greenfield: raw), expected, raw)
            XCTAssertEqual(AudienceSelection(greenfield: raw), expected, raw)
            XCTAssertEqual(DraftLibraryItem.audienceTitle(for: raw), title, raw)
        }
        XCTAssertEqual(PostVisibility(parsing: "public"), .public)
        XCTAssertEqual(PostVisibility(parsing: "followers"), .followers)
        XCTAssertEqual(PostVisibility(parsing: "private"), .private)

        let unknown: [String?] = [nil, "", "close", "close_friends", "unavailable",
                                  "PUBLIC", "Public", " public", "everyone", "onlyMe", "mystery"]
        for raw in unknown {
            let label = raw ?? "nil"
            XCTAssertNil(AudienceSelection.known(greenfield: raw), label)
            XCTAssertEqual(AudienceSelection(greenfield: raw), .onlyMe, label)
            XCTAssertNil(DraftLibraryItem.audienceTitle(for: raw), label)
            XCTAssertEqual(PostVisibility(parsing: raw), .unknown, label)
        }
    }

    func testRememberedAudienceNeverChosenVersusCorrupt() {
        let creatorKey = ModulaPreferences.Key.creatorDefaultAudience
        let previousCreator = UserDefaults.standard.object(forKey: creatorKey)
        let previousStore = ModulaPreferences.store
        ModulaPreferences.store = .standard
        UserDefaults.standard.removeObject(forKey: creatorKey)
        defer {
            ModulaPreferences.store = previousStore
            if let previousCreator { UserDefaults.standard.set(previousCreator, forKey: creatorKey) }
            else { UserDefaults.standard.removeObject(forKey: creatorKey) }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let d = scratch()
        let store = DraftStore(capabilities: DraftBackendCapabilities(),
                               fileStore: PrivateFileStore(domain: .drafts, rootURL: root), defaults: d)
        store.setAccountID("acct")
        let key = "modula.creation.lastAudience.acct"
        XCTAssertEqual(store.lastAudience(), .everyone, "never chosen is the shipped default")
        for (raw, expected) in [("public", AudienceSelection.everyone), ("followers", .followers),
                                ("private", .onlyMe), ("close", .onlyMe), ("PUBLIC", .onlyMe), ("", .onlyMe)] {
            d.set(raw, forKey: key)
            XCTAssertEqual(store.lastAudience(), expected, raw)
        }
        d.set(42, forKey: key)
        XCTAssertEqual(store.lastAudience(), .onlyMe, "wrong type is corrupt, not never chosen")
        d.set("public", forKey: key)
        UserDefaults.standard.set("private", forKey: creatorKey)
        XCTAssertEqual(store.lastAudience(), .onlyMe, "the creator default still wins")
    }

    func testDamagedDraftAudienceIsUnlabelledAndPublishesPrivate() throws {
        func decode(_ audienceField: String) throws -> PostDraft {
            let json = "{\"id\":\"d\",\"text\":\"hi\",\"lastEdited\":0\(audienceField)}"
            return try JSONDecoder().decode(PostDraft.self, from: Data(json.utf8))
        }
        for field in ["", ",\"audience\":42", ",\"audience\":null",
                      ",\"audience\":\"close\"", ",\"audience\":\"PUBLIC\""] {
            let draft = try decode(field)
            XCTAssertNil(DraftLibraryItem.audienceTitle(for: draft.audience), field)
            XCTAssertEqual(draft.asCreationDraft(fallbackAccount: "acct").audience, .onlyMe, field)
            XCTAssertEqual(GreenfieldDraftRepository.bodyObject(draft)["audience"], .string("private"), field)
        }
        let followers = try decode(",\"audience\":\"followers\"")
        XCTAssertEqual(followers.asCreationDraft(fallbackAccount: "acct").audience, .followers)
        XCTAssertEqual(GreenfieldDraftRepository.bodyObject(followers)["audience"], .string("followers"))
        let unchosen = PostDraft(id: "d", text: "hi", mediaReferences: [], lastEdited: Date())
        XCTAssertEqual(unchosen.asCreationDraft(fallbackAccount: "acct").audience, .onlyMe,
                       "a draft built without an audience is not public")
    }

    func testArticleUnknownAudiencePickerPreviewAndDefaults() {
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        func store(_ raw: String) -> ArticleEditorStore {
            var draft = SocialArticleDraft.fresh(mode: .article, audience: raw)
            draft.title = "T"
            return ArticleEditorStore(draft: draft, client: client, capabilities: PostBackendCapabilities())
        }
        XCTAssertEqual(store("close").audience, .onlyMe, "the publish body sends this picker value")
        XCTAssertEqual(store("close").previewPost.visibility, .unknown)
        XCTAssertEqual(store("private").previewPost.visibility, .private, "not hardcoded public")
        XCTAssertEqual(store("followers").previewPost.visibility, .followers)
        XCTAssertEqual(store("public").previewPost.visibility, .public)

        // Missing or wrongly typed, the saved article is refused whole
        // rather than revived public.
        let base = "{\"id\":\"a\",\"mode\":\"article\",\"longPostText\":\"\",\"title\":\"T\",\"subtitle\":\"\",\"blocks\":[],\"updatedAt\":0"
        XCTAssertThrowsError(try JSONDecoder().decode(SocialArticleDraft.self, from: Data((base + "}").utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(SocialArticleDraft.self, from: Data((base + ",\"audience\":42}").utf8)))

        let d = scratch()
        let previous = ModulaPreferences.store
        ModulaPreferences.store = d
        defer { ModulaPreferences.store = previous }
        d.set("private", forKey: ModulaPreferences.Key.creatorDefaultAudience)
        XCTAssertEqual(SocialArticleDraft.fresh(mode: .article).audience, "private")
        XCTAssertEqual(CreationDraft.fromShare(text: "hi", url: nil, imageIDs: [], accountID: "acct").audience, .onlyMe)
    }

    func testPostRenderingAndHomeNeverGuessPublic() {
        func post(_ id: String, _ audience: String?) -> SocialPost {
            SocialPost(id: id, author: nil, createdAt: Date(), editedAt: nil, feed: nil, text: id,
                       kind: .text, visibility: PostVisibility(parsing: audience), audience: audience,
                       media: [], link: nil, module: nil, glowColour: nil,
                       engagement: .init(liked: false, saved: false, reposted: false, viewerReaction: nil,
                                         likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0,
                                         reactionCount: 0))
        }
        let posts = PostStateStore()
        posts.upsert(post("p", "public"))
        posts.upsert(post("p", nil))
        XCTAssertEqual(posts.post(id: "p")?.visibility, .public, "omitted keeps what was proved")
        posts.upsert(post("p", "close"))
        XCTAssertEqual(posts.post(id: "p")?.visibility, .unknown, "present unknown beats stale public")
        XCTAssertEqual(posts.post(id: "p")?.audience, "close")

        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        let homePosts = PostStateStore()
        let home = HomeStore(client: client, posts: homePosts,
                             postActions: PostActionController(client: client, state: homePosts))
        for (id, raw) in [("missing", nil), ("close", "close"), ("caps", "PUBLIC"),
                          ("followers", "followers"), ("private", "private")] as [(String, String?)] {
            home.ingestPublished(post(id, raw))
            XCTAssertTrue(home.state(for: .following).items.isEmpty, id)
        }
        home.ingestPublished(post("public", "public"))
        XCTAssertEqual(home.state(for: .following).items.map(\.id), ["public"])
    }

    // MARK: - Find 226: article reader images + trust context

    private func find226Article(imageUrls: String?) throws -> SocialArticle {
        let map = imageUrls.map { ",\"imageUrls\":\($0)" } ?? ""
        let json = """
        {"title":"Pictures","headerImageUrl":"https://api.modula.digital/h.png",
         "excerpt":"x","readingTimeMinutes":1,"wordCount":3\(map),
         "body":[{"type":"paragraph","spans":[{"text":"Before."}]},
                 {"type":"image","attachmentId":"att-1","altText":"Uploaded","caption":"Mine"},
                 {"type":"image","url":"https://example.com/external.png","altText":"External"}]}
        """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try XCTUnwrap(SocialArticle(json: value))
    }

    private func find226Images(_ article: SocialArticle) -> [SocialPostMedia] {
        article.blocks.compactMap { if case .image(let media, _) = $0 { media } else { nil } }
    }

    func testFind226ImageUrlsMapResolvesAttachmentBlocksOnly() throws {
        let article = try find226Article(
            imageUrls: "{\"att-1\":\"https://api.modula.digital/v1/attachments/att-1/content\",\"head-1\":\"https://api.modula.digital/h.png\"}"
        )
        let images = find226Images(article)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0].id, "att-1")
        XCTAssertEqual(images[0].url?.absoluteString, "https://api.modula.digital/v1/attachments/att-1/content")
        XCTAssertEqual(images[1].url?.absoluteString, "https://example.com/external.png", "external blocks untouched")

        // An explicit block URL always wins over the map.
        let both = try XCTUnwrap(SocialArticleBlock(
            json: .object(["type": .string("image"), "attachmentId": .string("att-1"),
                           "url": .string("https://example.com/wins.png")]),
            imageUrls: ["att-1": "https://api.modula.digital/loses.png"]
        ))
        if case .image(let media, _) = both {
            XCTAssertEqual(media.url?.absoluteString, "https://example.com/wins.png")
        } else { XCTFail("expected image block") }
    }

    func testFind226AbsentMapKeepsHonestPlaceholderAndEncoderSendsAttachmentOnly() throws {
        let old = try find226Article(imageUrls: nil)
        XCTAssertNil(find226Images(old)[0].url, "older server: no URL invented")
        XCTAssertEqual(find226Images(old)[1].url?.absoluteString, "https://example.com/external.png")

        // A resolved block re-encodes as attachmentId only — never both,
        // which the server's attachmentId XOR url input would refuse.
        let resolved = try find226Article(imageUrls: "{\"att-1\":\"https://api.modula.digital/a.png\"}")
        let encoded = resolved.blocks[1].jsonValue()
        XCTAssertEqual(encoded["attachmentId"]?.string, "att-1")
        XCTAssertNil(encoded["url"])
    }

    func testFind226TrustContextComesOnlyFromThePostDTO() {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        func post(author: SocialAuthor?, edited: Bool, note: CommunityNote?) -> SocialPost {
            var post = SocialPost(
                id: "p226", author: author, createdAt: created,
                editedAt: edited ? created.addingTimeInterval(3_600) : nil,
                feed: nil, text: "x", kind: .article, visibility: .public, audience: "public",
                media: [], link: nil, module: nil, glowColour: nil,
                engagement: .init(liked: false, saved: false, reposted: false, viewerReaction: nil,
                                  likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0,
                                  reactionCount: 0))
            post.communityNote = note
            return post
        }
        let author = SocialAuthor(
            id: "a1", handle: "writer", displayName: "Writer", avatarURL: nil, isVerified: true,
            affiliations: [AffiliationByline(pageActorId: "pg1", pageHandle: "paper",
                                             pageDisplayName: "The Paper", title: "Editor")],
            page: ProfilePageBlock(category: "media", about: nil, links: [],
                                   verifiedOrganisation: true, teamCount: 1))
        let full = ArticleReaderTrustContext(post: post(
            author: author, edited: true,
            note: CommunityNote(id: "n1", text: "Context.", shown: true)))
        XCTAssertEqual(full.displayName, "Writer"); XCTAssertEqual(full.handle, "writer")
        XCTAssertTrue(full.showsVerificationBadge); XCTAssertEqual(full.affiliationCount, 1)
        XCTAssertTrue(full.isPage); XCTAssertTrue(full.isEdited); XCTAssertTrue(full.showsCommunityNote)

        // Nothing in the DTO, nothing in the header; an unshown note and an
        // unverified person stay exactly that.
        let bare = ArticleReaderTrustContext(post: post(author: nil, edited: false, note: nil))
        XCTAssertNil(bare.displayName); XCTAssertNil(bare.handle)
        XCTAssertFalse(bare.showsVerificationBadge); XCTAssertEqual(bare.affiliationCount, 0)
        XCTAssertFalse(bare.isPage); XCTAssertFalse(bare.isEdited); XCTAssertFalse(bare.showsCommunityNote)
        let unshown = ArticleReaderTrustContext(post: post(
            author: SocialAuthor(id: "a2", handle: "", displayName: "Plain", avatarURL: nil),
            edited: false, note: CommunityNote(id: "n2", text: "Pending.", shown: false)))
        XCTAssertNil(unshown.handle, "empty handle renders no @")
        XCTAssertFalse(unshown.showsVerificationBadge)
        XCTAssertFalse(unshown.showsCommunityNote, "server decides shown, never the reader")
    }

    func testFind226RememberedTextScaleValidates() {
        for choice in ArticleReaderTextScale.choices {
            XCTAssertEqual(ArticleReaderTextScale.validated(Double(choice)), choice)
        }
        XCTAssertEqual(ArticleReaderTextScale.validated(0), 1.0)
        XCTAssertEqual(ArticleReaderTextScale.validated(4.2), 1.0)
        XCTAssertEqual(ArticleReaderTextScale.validated(-1), 1.0)
    }
}

// MARK: - A-N1 edit round-trip fixes (PR #994 review)

/// Pins the three correctness findings from the #994 review: the
/// editor round-trip must not lose bold+italic or reinterpret literal
/// markup, preserved blocks must stay next to their original
/// neighbours under insertion/deletion, and a URL-only image block
/// must keep its URL identity instead of a fabricated attachment id.
final class ArticleN1EditRoundTripTests: XCTestCase {

    private func paragraph(_ text: String) -> SocialArticleBlock {
        .paragraph(spans: [SocialArticleSpan(text: text)])
    }

    private func article(blocksJSON: String) throws -> SocialArticle {
        let json = "{\"title\":\"T\",\"body\":[\(blocksJSON)]}"
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try XCTUnwrap(SocialArticle(json: value))
    }

    // MARK: Finding 1 — spans

    func testBoldItalicSpanSurvivesTheEditorRoundTrip() {
        let spans = [
            SocialArticleSpan(text: "plain "),
            SocialArticleSpan(text: "both", bold: true, italic: true),
            SocialArticleSpan(text: " end")
        ]
        XCTAssertTrue(spans.isEditorRepresentable)
        XCTAssertEqual(spans.editorMarkup, "plain ***both*** end")
        XCTAssertEqual(SocialArticleSpan.parse(markup: spans.editorMarkup), spans)
    }

    func testParseReadsTheCombinedBoldItalicMarker() {
        XCTAssertEqual(
            SocialArticleSpan.parse(markup: "***both***"),
            [SocialArticleSpan(text: "both", bold: true, italic: true)]
        )
        XCTAssertEqual(
            SocialArticleSpan.parse(markup: "**b** and _i_"),
            [SocialArticleSpan(text: "b", bold: true),
             SocialArticleSpan(text: " and "),
             SocialArticleSpan(text: "i", italic: true)]
        )
    }

    func testLiteralMarkupCharactersAreNotEditorRepresentable() {
        // Paired underscores in literal text would come back italic.
        let snake = [SocialArticleSpan(text: "use snake_case and file_name_here")]
        XCTAssertFalse(snake.isEditorRepresentable)
        // Paired ** in literal text would come back bold.
        let stars = [SocialArticleSpan(text: "2 ** 3 ** 4")]
        XCTAssertFalse(stars.isEditorRepresentable)
        // Unmatched markers stay literal, so they round-trip fine.
        let unmatched = [SocialArticleSpan(text: "a * b")]
        XCTAssertTrue(unmatched.isEditorRepresentable)
        // Formatting the markup cannot express stays unrepresentable.
        XCTAssertFalse([SocialArticleSpan(text: "u", underline: true)].isEditorRepresentable)
        XCTAssertFalse([SocialArticleSpan(text: "l", link: "https://example.com")].isEditorRepresentable)
    }

    // MARK: Findings 1+2 — the builder

    func testBuilderKeepsBoldItalicEditableAndAnchorsPreservedBlocks() throws {
        let article = try article(blocksJSON: """
            {"type":"paragraph","spans":[{"text":"A"}]},
            {"type":"list","ordered":false,"items":[[{"text":"one"}]]},
            {"type":"paragraph","spans":[{"text":"both","bold":true,"italic":true}]},
            {"type":"paragraph","spans":[{"text":"B"}]}
            """)
        let conversion = ArticleEditDraftBuilder.convert(article: article, audience: "public")
        XCTAssertEqual(conversion.draft.blocks.count, 3)
        XCTAssertEqual(conversion.draft.blocks[1].text, "***both***")
        XCTAssertEqual(conversion.preservedBlocks.count, 1)
        XCTAssertEqual(
            conversion.preservedBlocks[0].precedingEditableIDs,
            [conversion.draft.blocks[0].id]
        )
    }

    func testBuilderPreservesLiteralMarkupParagraphVerbatim() throws {
        let article = try article(blocksJSON: """
            {"type":"paragraph","spans":[{"text":"use snake_case and file_name_here"}]}
            """)
        let conversion = ArticleEditDraftBuilder.convert(article: article, audience: "public")
        XCTAssertEqual(conversion.preservedBlocks.count, 1)
        XCTAssertEqual(conversion.preservedBlocks[0].block.plainText, "use snake_case and file_name_here")
        XCTAssertTrue(conversion.preservedBlocks[0].precedingEditableIDs.isEmpty)
    }

    // MARK: Finding 2 — the merge

    private func merged(edited: [(String, SocialArticleBlock)],
                        preserved: [ArticleEditDraftBuilder.PreservedBlock]) -> [JSONValue] {
        ArticleBodyMerger.mergedBodyJSON(
            edited: edited.map { (id: $0.0, block: $0.1) },
            preserved: preserved
        )
    }

    func testMergeWithoutEditsReproducesTheOriginalOrder() {
        let list = SocialArticleBlock.list(ordered: false, items: [[SocialArticleSpan(text: "one")]])
        let result = merged(
            edited: [("a", paragraph("A")), ("b", paragraph("B"))],
            preserved: [.init(block: list, precedingEditableIDs: ["a"])]
        )
        XCTAssertEqual(result, [paragraph("A"), list, paragraph("B")].map { $0.jsonValue() })
    }

    func testMergeDeletingTheParagraphAboveAPreservedBlockKeepsItBeforeTheNext() {
        // The review's example: original A, preserved, B; delete A and
        // the preserved block must end up BEFORE B, not after it.
        let list = SocialArticleBlock.list(ordered: false, items: [[SocialArticleSpan(text: "one")]])
        let result = merged(
            edited: [("b", paragraph("B"))],
            preserved: [.init(block: list, precedingEditableIDs: ["a"])]
        )
        XCTAssertEqual(result, [list, paragraph("B")].map { $0.jsonValue() })
    }

    func testMergeDeletingTheFollowingParagraphKeepsThePreservedBlockAfterItsAnchor() {
        let list = SocialArticleBlock.list(ordered: false, items: [[SocialArticleSpan(text: "one")]])
        let result = merged(
            edited: [("a", paragraph("A"))],
            preserved: [.init(block: list, precedingEditableIDs: ["a"])]
        )
        XCTAssertEqual(result, [paragraph("A"), list].map { $0.jsonValue() })
    }

    func testMergeFallsBackPastADeletedAnchorToTheSurvivingPredecessor() {
        let list = SocialArticleBlock.list(ordered: false, items: [[SocialArticleSpan(text: "one")]])
        let code = SocialArticleBlock.code(text: "let x = 1", language: nil)
        // Original: A, B, list, C, code. Delete B: the list falls back
        // to A; the code block stays after C.
        let result = merged(
            edited: [("a", paragraph("A")), ("c", paragraph("C"))],
            preserved: [
                .init(block: list, precedingEditableIDs: ["a", "b"]),
                .init(block: code, precedingEditableIDs: ["a", "b", "c"])
            ]
        )
        XCTAssertEqual(
            result,
            [paragraph("A"), list, paragraph("C"), code].map { $0.jsonValue() }
        )
    }

    func testMergeKeepsHeadPreservedBlocksAtTheHead() {
        let code = SocialArticleBlock.code(text: "let x = 1", language: nil)
        let result = merged(
            edited: [("a", paragraph("A"))],
            preserved: [.init(block: code, precedingEditableIDs: [])]
        )
        XCTAssertEqual(result, [code, paragraph("A")].map { $0.jsonValue() })
    }

    // MARK: Finding 3 — URL-only image blocks

    func testURLOnlyImageBlockRoundTripsItsURLNotAFabricatedAttachmentID() throws {
        let block = try XCTUnwrap(SocialArticleBlock(
            json: .object(["type": .string("image"),
                           "url": .string("https://example.com/external.png"),
                           "altText": .string("External")])
        ))
        guard case .image(let media, _) = block else { return XCTFail("expected image block") }
        XCTAssertEqual(media.id, "", "a URL-only block has no attachment identity")
        XCTAssertEqual(media.url?.absoluteString, "https://example.com/external.png")
        let encoded = block.jsonValue()
        XCTAssertEqual(encoded["url"]?.string, "https://example.com/external.png")
        XCTAssertNil(encoded["attachmentId"])
    }

    func testAttachmentImageBlockStillRoundTripsItsAttachmentID() throws {
        let block = try XCTUnwrap(SocialArticleBlock(
            json: .object(["type": .string("image"), "attachmentId": .string("att-9")]),
            imageUrls: ["att-9": "https://api.modula.digital/att-9.png"]
        ))
        let encoded = block.jsonValue()
        XCTAssertEqual(encoded["attachmentId"]?.string, "att-9")
        XCTAssertNil(encoded["url"])
    }

    // MARK: Conflict predicate

    func testVersionConflictPredicate() {
        XCTAssertTrue(ArticlePublishIdentity.isArticleVersionConflict(APIError.rejected(409, "")))
        XCTAssertTrue(ArticlePublishIdentity.isArticleVersionConflict(APIError.rejected(400, "CONFLICT")))
        XCTAssertFalse(ArticlePublishIdentity.isArticleVersionConflict(APIError.rejected(500, "")))
        XCTAssertFalse(ArticlePublishIdentity.isArticleVersionConflict(APIError.rejected(404, "NOT_FOUND")))
        XCTAssertFalse(ArticlePublishIdentity.isArticleVersionConflict(NSError(domain: "test", code: 409)))
    }
}

/// A-N3 (reader share/QR, follow-author, reactions + comments): the
/// deep-link format the QR encodes, the QR round-trip, and the pure
/// gates that decide what the reader offers.
final class ArticlesN3ReaderTests: XCTestCase {
    private func post(author: SocialAuthor?) -> SocialPost {
        SocialPost(
            id: "a-n3-post", author: author, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            editedAt: nil, feed: nil, text: "", kind: .article, visibility: .public, audience: "public",
            media: [], link: nil, module: nil, glowColour: nil,
            engagement: .init(liked: false, saved: false, reposted: false, viewerReaction: nil,
                              likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0,
                              reactionCount: 0))
    }

    private var writer: SocialAuthor {
        SocialAuthor(id: "a1", handle: "writer", displayName: "Writer", avatarURL: nil)
    }

    /// The exact link PostSharing produces for a post — the article
    /// deep link is the post link; there is no separate article format.
    func testArticleShareLinkIsThePostLink() {
        XCTAssertEqual(ModulaShareLink.post("a-n3-post").absoluteString,
                       "https://modula.digital/post/a-n3-post")
        XCTAssertEqual(post(author: writer).shareURL.absoluteString,
                       "https://modula.digital/post/a-n3-post")
    }

    /// The QR the reader shows must decode back to that exact link.
    func testArticleQRCodeRoundTripsTheShareLink() {
        let payload = post(author: writer).shareURL.absoluteString
        XCTAssertNotNil(ModulaQRMatrix.make(payload))
        let image = ModulaProfileCodeView.qrImage(for: payload)
        XCTAssertNotNil(image)
        XCTAssertEqual(image.flatMap(ModulaCodeDecoder.decode), payload)
    }

    /// Engagement is live only for a real published post: the editor
    /// preview stub (author nil) and any preview carrying local images
    /// stay inert, exactly as the reader's own fetch gate treats them.
    func testEngagementGate() {
        XCTAssertTrue(ArticleReaderActions.engagementOffered(
            post: post(author: writer), hasLocalPreviewImages: false))
        XCTAssertFalse(ArticleReaderActions.engagementOffered(
            post: post(author: writer), hasLocalPreviewImages: true))
        XCTAssertFalse(ArticleReaderActions.engagementOffered(
            post: post(author: nil), hasLocalPreviewImages: false))
        XCTAssertFalse(ArticleReaderActions.engagementOffered(
            post: post(author: nil), hasLocalPreviewImages: true))
    }

    /// Follow-the-author: only a signed-in reader, only someone else's
    /// article, only an author with a handle.
    func testFollowGate() {
        let strangers = post(author: writer)
        XCTAssertTrue(ArticleReaderActions.followOffered(
            post: strangers, ownership: .other, signedIn: true))
        XCTAssertFalse(ArticleReaderActions.followOffered(
            post: strangers, ownership: .other, signedIn: false))
        for own in [PostOwnership.primary, .acting, .owned, .pageRole] {
            XCTAssertFalse(ArticleReaderActions.followOffered(
                post: strangers, ownership: own, signedIn: true),
                "own article (\(own)) never offers follow")
        }
        XCTAssertFalse(ArticleReaderActions.followOffered(
            post: post(author: nil), ownership: .other, signedIn: true))
        XCTAssertFalse(ArticleReaderActions.followOffered(
            post: post(author: SocialAuthor(id: "a2", handle: "", displayName: "Plain", avatarURL: nil)),
            ownership: .other, signedIn: true))
    }
}
