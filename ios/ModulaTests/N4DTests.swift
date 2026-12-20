import Foundation
import SwiftUI
import XCTest
@testable import Modula

/// URLSession hands a URLProtocol the entity on `httpBodyStream` and clears `httpBody`.
/// `GreenfieldClient.send` still assigns `httpBody`. Empty streams stay nil so body-less deletes do too.
func urlProtocolJSONBody(_ request: URLRequest) -> JSONValue? {
    var data = request.httpBody
    if data == nil, let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&chunk, maxLength: chunk.count)
            if count <= 0 { break }
            buffer.append(chunk, count: count)
        }
        if !buffer.isEmpty { data = buffer }
    }
    return data.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
}

final class N4DRouteTests: XCTestCase {
    func testCommandSavedCollectionsDraftsRoutes() throws {
        let paths = [
            "/command",
            "/saved",
            "/saved/posts",
            "/saved/modules",
            "/saved/links",
            "/collections",
            "/collections/design-1",
            "/drafts",
            "/drafts/posts",
            "/drafts/in-mail",
            "/drafts/stories"
        ]
        for path in paths {
            let route = try XCTUnwrap(RouteParser.parse(path), path)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route, path)
        }
        XCTAssertEqual(RouteParser.parse("/command"), .command)
        XCTAssertNil(RouteParser.parse("/command/extra"))
        XCTAssertEqual(RouteParser.parse("/collections/"), .collections(.root))
        XCTAssertEqual(RouteSerializer.serialize(.saved(.root)), "/saved")
        XCTAssertEqual(RouteSerializer.serialize(.drafts(.inMail)), "/drafts/in-mail")
    }

    func testFiveRootTabsUnchanged() {
        XCTAssertEqual(AppTab.defaultBar.map(\.rawValue), ["home", "discover", "modules", "accessories", "activity"])
        XCTAssertNil(AppRoute.command.tab)
        XCTAssertEqual(AppRoute.saved(.root).tab, .profile)
    }

    func testSidebarDestinationsStayOffTheTabBar() {
        let tabRoots: Set<AppRoute> = [
            .home("following"),
            .discover(.trending),
            .productHub(.featured),
            .activity(.all),
            .me(.overview)
        ]
        for destination in ShellSidebarDestination.allCases {
            XCTAssertFalse(tabRoots.contains(destination.route), destination.rawValue)
        }
        XCTAssertEqual(ShellSidebarDestination.saved.route, .saved(.root))
        XCTAssertEqual(ShellSidebarDestination.community.route, .community(.hub))
        XCTAssertEqual(ShellSidebarDestination.settings.route, .settings(.root))
        XCTAssertTrue(ShellSidebarDestination.saved.requiresSignIn)
        XCTAssertFalse(ShellSidebarDestination.community.requiresSignIn)
        XCTAssertFalse(ShellSidebarDestination.settings.requiresSignIn)
    }
}

private final class CollectionsDraftsContractProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var captured: [(method: String, path: String, query: String?, body: JSONValue?, authorization: String?)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let method = request.httpMethod ?? ""
        let path = request.url?.path ?? ""
        let query = request.url?.query
        let body = urlProtocolJSONBody(request)
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        let responseBody: String

        switch (method, path) {
        case ("POST", "/v1/sessions"):
            let future = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3_600))
            responseBody = #"{"ok":true,"data":{"accessToken":"access","refreshToken":"refresh","sessionId":"session","accessExpiresAt":"\#(future)","refreshExpiresAt":"\#(future)"}}"#
        case ("GET", "/v1/accounts/me"):
            responseBody = #"{"ok":true,"data":{"accountId":"account","primaryHandle":"me","status":"active"}}"#
        case ("POST", "/v1/me/collections"):
            Self.capture(method, path, query, body, authorization)
            responseBody = Self.collection(name: "Research", version: 1)
        case ("PATCH", "/v1/me/collections/11111111-1111-4111-8111-111111111111"):
            Self.capture(method, path, query, body, authorization)
            responseBody = Self.collection(name: "Field Notes", version: 2)
        case ("POST", "/v1/posts/22222222-2222-4222-8222-222222222222/save"):
            Self.capture(method, path, query, body, authorization)
            responseBody = #"{"ok":true,"data":{"saved":true}}"#
        case ("POST", "/v1/me/collections/11111111-1111-4111-8111-111111111111/items"):
            Self.capture(method, path, query, body, authorization)
            responseBody = #"{"ok":true,"data":{"item":{"id":"33333333-3333-4333-8333-333333333333","collectionId":"11111111-1111-4111-8111-111111111111","postId":"22222222-2222-4222-8222-222222222222","position":0,"available":true,"post":null,"version":1,"addedAt":"2026-11-03T10:00:00.000Z","updatedAt":"2026-11-03T10:00:00.000Z"}}}"#
        case ("DELETE", "/v1/me/collections/11111111-1111-4111-8111-111111111111/items/33333333-3333-4333-8333-333333333333"),
             ("DELETE", "/v1/me/collections/11111111-1111-4111-8111-111111111111"):
            Self.capture(method, path, query, body, authorization)
            responseBody = #"{"ok":true,"data":{"deleted":true}}"#
        case ("POST", "/v1/me/drafts"):
            Self.capture(method, path, query, body, authorization)
            responseBody = Self.draft(text: "Offline words", state: "editing", version: 1, publishedPostID: nil)
        case ("PATCH", "/v1/me/drafts/44444444-4444-4444-8444-444444444444"):
            Self.capture(method, path, query, body, authorization)
            responseBody = Self.draft(text: "Revised words", state: "editing", version: 2, publishedPostID: nil)
        case ("POST", "/v1/me/drafts/44444444-4444-4444-8444-444444444444/publish"):
            Self.capture(method, path, query, body, authorization)
            let draft = Self.draftObject(text: "Revised words", state: "published", version: 3,
                                         publishedPostID: "66666666-6666-4666-8666-666666666666")
            responseBody = #"{"ok":true,"data":{"draft":\#(draft),"postId":"66666666-6666-4666-8666-666666666666","created":true}}"#
        case ("GET", "/v1/posts/66666666-6666-4666-8666-666666666666"):
            Self.capture(method, path, query, body, authorization)
            responseBody = #"{"ok":true,"data":{"post":{"id":"66666666-6666-4666-8666-666666666666","createdAt":"2026-11-03T10:00:00.000Z","text":"Revised words","kind":"text","audience":"public","media":[]}}}"#
        case ("DELETE", "/v1/me/drafts/44444444-4444-4444-8444-444444444444"):
            Self.capture(method, path, query, body, authorization)
            responseBody = #"{"ok":true,"data":{"deleted":true}}"#
        default:
            responseBody = #"{"ok":false,"error":{"code":"NOT_FOUND"}}"#
        }

        let status = responseBody.contains(#""ok":true"#) ? 200 : 404
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(responseBody.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func capture(_ method: String, _ path: String, _ query: String?, _ body: JSONValue?, _ authorization: String?) {
        captured.append((method, path, query, body, authorization))
    }

    private static func collection(name: String, version: Int) -> String {
        #"{"ok":true,"data":{"collection":{"id":"11111111-1111-4111-8111-111111111111","name":"\#(name)","itemCount":0,"version":\#(version),"createdAt":"2026-11-03T10:00:00.000Z","updatedAt":"2026-11-03T10:00:00.000Z"}}}"#
    }

    private static func draft(text: String, state: String, version: Int, publishedPostID: String?) -> String {
        #"{"ok":true,"data":{"draft":\#(draftObject(text: text, state: state, version: version, publishedPostID: publishedPostID))}}"#
    }

    private static func draftObject(text: String, state: String, version: Int, publishedPostID: String?) -> String {
        let published = publishedPostID.map { #""\#($0)""# } ?? "null"
        return #"{"id":"44444444-4444-4444-8444-444444444444","idempotencyKey":"draft-idempotency","text":"\#(text)","feed":"following","audience":"public","replyPermission":"followers","content":[{"type":"image","attachmentId":"55555555-5555-4555-8555-555555555555","caption":"Evidence"}],"publishToAtproto":false,"state":"\#(state)","publishedPostId":\#(published),"version":\#(version),"createdAt":"2026-11-03T10:00:00.000Z","updatedAt":"2026-11-03T10:00:00.000Z"}"#
    }
}

final class CollectionsDraftsRepositoryContractTests: XCTestCase {
    func testCollectionsUseExactAtlasPathsBodiesVersionsAndAuthentication() async throws {
        CollectionsDraftsContractProtocol.captured = []
        let client = try await signedInClient()
        let repository = GreenfieldCollectionRepository(client: client)
        let collectionID = "11111111-1111-4111-8111-111111111111"
        let postID = "22222222-2222-4222-8222-222222222222"
        let itemID = "33333333-3333-4333-8333-333333333333"

        let created = try await repository.create(name: "Research")
        let renamed = try await repository.rename(id: collectionID, name: "Field Notes", expectedVersion: 1)
        let item = try await repository.add(collectionID: collectionID, postID: postID)
        try await repository.remove(collectionID: collectionID, itemID: itemID)
        try await repository.delete(id: collectionID, expectedVersion: 2)

        XCTAssertEqual(created.version, 1)
        XCTAssertEqual(renamed.name, "Field Notes")
        XCTAssertEqual(item.postID, postID)
        let requests = CollectionsDraftsContractProtocol.captured
        XCTAssertEqual(requests.map(\.path), [
            "/v1/me/collections",
            "/v1/me/collections/\(collectionID)",
            "/v1/posts/\(postID)/save",
            "/v1/me/collections/\(collectionID)/items",
            "/v1/me/collections/\(collectionID)/items/\(itemID)",
            "/v1/me/collections/\(collectionID)",
        ])
        XCTAssertEqual(requests[0].body, .object(["name": .string("Research")]))
        XCTAssertEqual(requests[1].body, .object(["name": .string("Field Notes"), "expectedVersion": .number(1)]))
        XCTAssertEqual(requests[2].body, .object([:]))
        XCTAssertEqual(requests[3].body, .object(["postId": .string(postID)]))
        XCTAssertNil(requests[4].body)
        XCTAssertEqual(requests[5].query, "expectedVersion=2")
        XCTAssertTrue(requests.allSatisfy { $0.authorization == "Bearer access" })
    }

    func testDraftsUseExactAtlasPayloadAndExactlyOncePublishContract() async throws {
        CollectionsDraftsContractProtocol.captured = []
        let client = try await signedInClient()
        let repository = GreenfieldDraftRepository(client: client)
        let draftID = "44444444-4444-4444-8444-444444444444"
        let attachmentID = "55555555-5555-4555-8555-555555555555"
        let media = CreationMedia(
            id: "local-image", kind: .image, filename: "image.jpg", altText: "Evidence",
            pixelWidth: 1200, pixelHeight: 900, byteCount: 1024, duration: nil, sensitive: false,
            remoteAttachmentID: attachmentID, uploadState: .ready
        )
        let local = PostDraft(
            id: "local-draft", accountID: "account", text: " Offline words ",
            mediaReferences: [media.id], media: [media], audience: "public", lastEdited: Date(),
            idempotencyKey: "draft-idempotency", feed: "following", replyPermission: "followers"
        )
        let created = try await repository.create(local)
        var update = local
        update.text = "Revised words"
        update.serverID = draftID
        update.serverVersion = 1
        let revised = try await repository.update(update)
        let outcome = try await repository.publish(id: draftID, expectedVersion: 2)
        let post = try await repository.post(id: outcome.postID)
        try await repository.delete(id: draftID, expectedVersion: 3)

        XCTAssertEqual(created.version, 1)
        XCTAssertEqual(revised.version, 2)
        XCTAssertEqual(outcome.draft.state, "published")
        XCTAssertEqual(post.id, outcome.postID)
        let requests = CollectionsDraftsContractProtocol.captured
        XCTAssertEqual(requests.map(\.path), [
            "/v1/me/drafts",
            "/v1/me/drafts/\(draftID)",
            "/v1/me/drafts/\(draftID)/publish",
            "/v1/posts/\(outcome.postID)",
            "/v1/me/drafts/\(draftID)",
        ])
        XCTAssertEqual(requests[0].body, .object([
            "idempotencyKey": .string("draft-idempotency"),
            "text": .string("Offline words"),
            "feed": .string("following"),
            "audience": .string("public"),
            "replyPermission": .string("followers"),
            "content": .array([.object([
                "type": .string("image"), "attachmentId": .string(attachmentID), "caption": .string("Evidence"),
            ])]),
            "publishToAtproto": .bool(false),
        ]))
        guard case .object(let updateBody)? = requests[1].body else { return XCTFail("Expected update object") }
        XCTAssertEqual(updateBody["expectedVersion"], .number(1))
        XCTAssertNil(updateBody["idempotencyKey"])
        XCTAssertEqual(requests[2].body, .object(["expectedVersion": .number(2)]))
        XCTAssertEqual(requests[4].query, "expectedVersion=3")
        XCTAssertTrue(requests.allSatisfy { $0.authorization == "Bearer access" })
    }

    func testLegacyLocalRecordsDecodeWithoutServerMetadata() throws {
        let collection = try JSONDecoder().decode(ModulaCollection.self, from: Data(#"{"id":"old","name":"Local","storage":"local","itemIDs":["post"],"createdAt":0,"updatedAt":0,"isDefault":false}"#.utf8))
        XCTAssertEqual(collection.syncState, .localOnly)
        XCTAssertNil(collection.version)

        let draft = try JSONDecoder().decode(PostDraft.self, from: Data(#"{"id":"old","text":"Safe","mediaReferences":[],"lastEdited":0}"#.utf8))
        XCTAssertEqual(draft.syncState, .localOnly)
        XCTAssertNil(draft.serverID)
        XCTAssertEqual(draft.feed, "following")
    }

    private func signedInClient() async throws -> GreenfieldClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CollectionsDraftsContractProtocol.self]
        let client = GreenfieldClient(
            baseURL: URL(string: "https://collections-drafts-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: configuration)
        )
        _ = try await client.signIn(email: "sync@example.com", password: "test-only")
        return client
    }
}

@MainActor
final class CollectionsDraftsConflictTests: XCTestCase {
    func testKeepBothPreservesStaleLocalEditAndServerRevision() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateFileStore(domain: .drafts, rootURL: root)
        let media = DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
        let server = GreenfieldPostDraft(
            id: "44444444-4444-4444-8444-444444444444", idempotencyKey: "server-key",
            text: "Edited on client B", feed: "following", audience: "public",
            replyPermission: "everyone", content: [], publishToATProto: false,
            state: "editing", publishedPostID: nil, version: 2,
            createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 2)
        )
        let local = PostDraft(
            id: "local-a", accountID: nil, text: "Stale edit from client A", mediaReferences: [],
            lastEdited: Date(timeIntervalSince1970: 3), idempotencyKey: "local-key",
            serverID: server.id, serverVersion: 1, syncState: .conflict,
            syncConflict: DraftSyncConflict(server: server, detectedAt: Date(timeIntervalSince1970: 4))
        )
        let index = DraftIndex(posts: [local], inMails: [], stories: [])
        try files.saveData(try JSONEncoder().encode(index), filename: "draft-index.json")
        let store = DraftStore(fileStore: files, mediaStore: media)

        store.resolveConflictKeepingLocal(id: local.id)

        XCTAssertEqual(store.posts.count, 2)
        let preserved = try XCTUnwrap(store.posts.first(where: { $0.id == local.id }))
        XCTAssertEqual(preserved.text, "Stale edit from client A")
        XCTAssertNil(preserved.serverID)
        XCTAssertEqual(preserved.syncState, .pending)
        let serverCopy = try XCTUnwrap(store.posts.first(where: { $0.serverID == server.id }))
        XCTAssertEqual(serverCopy.text, "Edited on client B")
        XCTAssertEqual(serverCopy.serverVersion, 2)
        XCTAssertEqual(serverCopy.syncState, .synced)
    }
}

final class CommandRegistryTests: XCTestCase {
    func testUniqueIDsAndCategories() {
        let caps = CommandCapabilitySnapshot(
            signedIn: true,
            developerMode: true,
            storyCreate: false,
            messagingSend: false,
            inMailCompose: false,
            installedModuleIDs: ["digital.modula.vault-notes"]
        )
        let commands = CommandRegistry.commands(capabilities: caps)
        let ids = commands.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Command IDs must be unique")
        XCTAssertTrue(commands.contains { $0.id.rawValue == "create.post" })
        XCTAssertTrue(commands.contains { $0.id.rawValue == "module.vault-notes.open" })
        XCTAssertTrue(commands.contains { $0.category == .navigate })
        XCTAssertTrue(commands.contains { $0.category == .developer })
    }

    func testVaultAliasRanksAboveUnrelated() {
        let caps = CommandCapabilitySnapshot(
            signedIn: true,
            installedModuleIDs: ["digital.modula.vault-notes"]
        )
        let commands = CommandRegistry.visible(capabilities: caps)
        let matches = CommandMatcher.match(query: "vault", in: commands)
        XCTAssertFalse(matches.isEmpty)
        XCTAssertEqual(matches.first?.command.id.rawValue, "module.vault-notes.open")
    }

    func testAppearanceAliases() {
        let caps = CommandCapabilitySnapshot(signedIn: true)
        let commands = CommandRegistry.visible(capabilities: caps)
        let matches = CommandMatcher.match(query: "dark", in: commands)
        XCTAssertTrue(matches.contains { $0.command.id.rawValue.contains("appearance") || $0.command.title.lowercased().contains("dark") })
    }

    func testExperimentalNodusCommandIdentity() {
        let commands = CommandRegistry.visible(capabilities: CommandCapabilitySnapshot(signedIn: true))
        let command = commands.first { $0.id.rawValue == "open.intelligence.chat" }
        XCTAssertEqual(command?.title, "Nodus")
        XCTAssertTrue(command?.aliases.contains("nodus") == true)
        XCTAssertEqual(command?.action, .presentIntelligenceChat)
    }

    func testCreateStoryUnavailableWhenCapabilityOff() {
        let caps = CommandCapabilitySnapshot(signedIn: true, storyCreate: false)
        let visible = CommandRegistry.visible(capabilities: caps)
        XCTAssertFalse(visible.contains { $0.id.rawValue == "create.story" })
        let all = CommandRegistry.commands(capabilities: caps)
        if let story = all.first(where: { $0.id.rawValue == "create.story" }) {
            XCTAssertEqual(story.availability, .unavailable)
        }
    }

    func testModuleOpenActionIsTyped() {
        let caps = CommandCapabilitySnapshot(
            signedIn: true,
            installedModuleIDs: ["digital.modula.vault-notes"]
        )
        let command = CommandRegistry.visible(capabilities: caps)
            .first { $0.id.rawValue == "module.vault-notes.open" }
        guard case .moduleOpen(let id, let path)? = command?.action else {
            return XCTFail("Expected moduleOpen")
        }
        XCTAssertEqual(id, "digital.modula.vault-notes")
        XCTAssertNil(path)
    }
}

@MainActor
final class CommandExecutionTests: XCTestCase {
    func testRouteOpenComposeSearchSettings() {
        let navigation = NavigationCoordinator()
        var presented: AppPresentation?
        let present: (AppPresentation) -> Void = { presented = $0 }

        XCTAssertEqual(
            CommandExecutor.perform(.routeOpen(.home("following")), navigation: navigation, present: present),
            .executed
        )
        XCTAssertEqual(navigation.selectedTab, .home)

        XCTAssertEqual(
            CommandExecutor.perform(.composeStart(.post), navigation: navigation, present: present),
            .executed
        )
        XCTAssertEqual(presented, .composer(.post))

        navigation.spatialEnabledOverride = true
        XCTAssertEqual(
            CommandExecutor.perform(.searchStart(query: "andrei"), navigation: navigation, present: present),
            .executed
        )
        // Search opens the full-body panel over the current route with
        // the query handed off; it never pushes (doctrine).
        XCTAssertTrue(navigation.spatial.isSearchOpen)
        XCTAssertEqual(navigation.spatialSearchRoute, .root("andrei"))
        XCTAssertEqual(navigation.currentRoute, .home("following"))
        navigation.close()

        XCTAssertEqual(
            CommandExecutor.perform(.settingsOpen(.appearance(.root)), navigation: navigation, present: present),
            .executed
        )

        XCTAssertEqual(
            CommandExecutor.perform(.presentIntelligenceChat, navigation: navigation, present: present),
            .executed
        )
        XCTAssertEqual(presented, .intelligenceChat)

        XCTAssertEqual(
            CommandExecutor.perform(.functionInvoke(name: "x", parameters: [:]), navigation: navigation, present: present),
            .unsupported
        )
    }

    func testRoutesFromTheCreatePickerWaitForTheSheetToDismiss() {
        // Story/In-Mail/Message, module, settings and collections all
        // pushed underneath the picker before this: each must queue,
        // clear the sheet, and open only from onDismiss.
        func check(_ action: CommandAction, _ expected: AppRoute) {
            let navigation = NavigationCoordinator()
            navigation.spatialEnabledOverride = false
            navigation.presented = .createPicker
            navigation.presentationDidAppear()
            XCTAssertEqual(
                CommandExecutor.perform(action, navigation: navigation) { navigation.present($0) },
                .executed
            )
            XCTAssertNil(navigation.presented)
            XCTAssertNotEqual(navigation.currentRoute, expected, "Nothing opens under the sheet")
            navigation.presentationDidDismiss()
            XCTAssertEqual(navigation.currentRoute, expected)
        }
        check(.routeOpen(.post("p1", .root)), .post("p1", .root))
        check(.settingsOpen(.root), .settings(.root))
        check(.moduleOpen(moduleID: "digital.modula.vault-notes", localPath: nil),
              .module("digital.modula.vault-notes", localPath: nil))
        check(.collectionOpen(collectionID: nil), .collections(.root))
    }

    func testComposeFromTheCreatePickerPresentsAfterDismissal() {
        let navigation = NavigationCoordinator()
        navigation.presented = .createPicker
        navigation.presentationDidAppear()
        XCTAssertEqual(
            CommandExecutor.perform(.composeStart(.post), navigation: navigation) { navigation.present($0) },
            .executed
        )
        XCTAssertNil(navigation.presented, "Queued, not swapped in place")
        navigation.presentationDidDismiss()
        XCTAssertEqual(navigation.presented, .composer(.post))
    }

    func testWithoutASheetCommandsOpenImmediately() {
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        XCTAssertEqual(
            CommandExecutor.perform(.routeOpen(.post("p1", .root)), navigation: navigation) { navigation.present($0) },
            .executed
        )
        XCTAssertEqual(navigation.currentRoute, .post("p1", .root))
        XCTAssertEqual(
            CommandExecutor.perform(.composeStart(.post), navigation: navigation) { navigation.present($0) },
            .executed
        )
        XCTAssertEqual(navigation.presented, .composer(.post))
    }

    func testPushedCommandRouteIsReplacedByItsDestinationNotPoppedAfter() {
        // Review 6353715559: the pushed Command Centre opened the
        // destination and only then dismissed itself, so the pop could
        // remove the destination just opened. A route removes the
        // command route first; a presentation leaves it underneath.
        let navigation = NavigationCoordinator()
        navigation.spatialEnabledOverride = false
        navigation.open(.post("under", .root))
        navigation.open(.command)
        XCTAssertEqual(navigation.path(for: .home), [.post("under", .root), .command])
        XCTAssertEqual(
            CommandExecutor.perform(
                .routeOpen(.post("p1", .root)),
                navigation: navigation,
                beforeOpeningRoute: { navigation.removePushedCommandRoute() }
            ) { navigation.present($0) },
            .executed
        )
        XCTAssertEqual(navigation.path(for: .home), [.post("under", .root), .post("p1", .root)],
                       "Command replaced by the destination, Back keeps the screen underneath")

        navigation.open(.command)
        XCTAssertEqual(
            CommandExecutor.perform(
                .composeStart(.post),
                navigation: navigation,
                beforeOpeningRoute: { navigation.removePushedCommandRoute() }
            ) { navigation.present($0) },
            .executed
        )
        XCTAssertEqual(navigation.presented, .composer(.post))
        XCTAssertEqual(navigation.path(for: .home).last, .command,
                       "A presentation never pops the pushed screen under it")

        // The removal itself can only ever take Command Centre off.
        let other = NavigationCoordinator()
        other.spatialEnabledOverride = false
        other.open(.post("p1", .root))
        other.removePushedCommandRoute()
        XCTAssertEqual(other.path(for: .home), [.post("p1", .root)])
    }

    func testUnavailableCommandDoesNotExecute() {
        let navigation = NavigationCoordinator()
        let command = ModulaCommand(
            id: "create.story",
            title: "Create Story",
            icon: .init("circle.dashed"),
            category: .create,
            availability: .unavailable,
            action: .routeOpen(.stories(.create))
        )
        let outcome = CommandExecutor.execute(command, navigation: navigation, signedIn: true) { _ in }
        XCTAssertEqual(outcome, .unavailable)
    }
}

@MainActor
final class CommandRecentsTests: XCTestCase {
    func testDedupBoundedAndPrivacy() {
        let store = CommandRecentsStore(limit: 3, store: PrivateFileStore(domain: .commands))
        store.clear()
        let a = ModulaCommand(id: "a", title: "Open Home", icon: .init("house"), category: .navigate, action: .routeOpen(.home("following")))
        let b = ModulaCommand(id: "b", title: "Open Discover", icon: .init("safari"), category: .navigate, action: .routeOpen(.discover(.trending)))
        let c = ModulaCommand(id: "c", title: "Open Activity", icon: .init("bell"), category: .navigate, action: .routeOpen(.activity(.all)))
        let d = ModulaCommand(id: "d", title: "Open Settings", icon: .init("gearshape"), category: .manage, action: .settingsOpen(.root))
        let bad = ModulaCommand(
            id: "bad",
            title: "Send message to Sophia: \"my bank…\"",
            icon: .init("bubble.left"),
            category: .create,
            action: .shareStart(.post("x"))
        )
        store.record(a); store.record(b); store.record(a); store.record(c); store.record(d); store.record(bad)
        XCTAssertEqual(store.recentIDs.count, 3)
        XCTAssertEqual(store.recentIDs.first?.rawValue, "d")
        XCTAssertFalse(store.recentIDs.contains(where: { $0.rawValue == "bad" }))
        XCTAssertFalse(CommandRecentsStore.isSafeForRecents(bad))
        store.clear()
    }
}

@MainActor
final class CollectionsDraftsShareTests: XCTestCase {
    func testStoryPhotoAndAudienceSurviveReloadAndPostDraftCleanup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateFileStore(domain: .drafts, rootURL: root)
        let media = DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
        let store = DraftStore(fileStore: files, mediaStore: media)
        store.setAccountID("story-owner")
        let photo = try media.importJPEG(Data([0xff, 0xd8, 0xff]), accountID: "story-owner", width: 1, height: 1)
        store.upsertStory(StoryDraft(id: "story-primary", mediaAssetIDs: [photo.id], caption: "A moment",
            lastEdited: Date(), media: photo, visibility: "followers"), debounce: false)
        store.upsertPost(PostDraft(id: "temporary-post", text: "Discard", mediaReferences: [], lastEdited: Date()), debounce: false)
        store.discardPost(id: "temporary-post")
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.fileURL(photo).path))
        let reloaded = DraftStore(fileStore: files, mediaStore: media)
        reloaded.setAccountID("story-owner")
        XCTAssertEqual(reloaded.stories.first?.media, photo)
        XCTAssertEqual(reloaded.stories.first?.visibility, "followers")
        reloaded.discardStory(id: "story-primary")
        // Slice C: a discarded draft is recoverable for 30 days, so its
        // media is kept with it; deleting forever is what removes it.
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.fileURL(photo).path))
        let deleted = try XCTUnwrap(reloaded.deletedDrafts.first)
        reloaded.deleteForever(id: deleted.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.fileURL(photo).path))
    }

    func testComposerCloseCannotResavePublishedOrDiscardedDraft() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateFileStore(domain: .drafts, rootURL: root)
        let store = DraftStore(fileStore: files)
        var draft = CreationDraft.fresh(kind: .post, accountID: "acceptance", audience: .everyone)
        draft.text = "Finished"
        for terminalState in [CreationState.published, .discarded] {
            draft.state = terminalState
            store.upsertCreation(draft, debounce: false)
            XCTAssertTrue(store.flush())
            XCTAssertTrue(DraftStore(fileStore: files).posts.isEmpty)
        }
    }

    func testFlushPersistsEveryDraftKindBeforeDebounce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateFileStore(domain: .drafts, rootURL: root)
        let store = DraftStore(fileStore: files, autosaveMilliseconds: 60_000)
        store.upsertPost(PostDraft(id: "p", text: "Post", mediaReferences: [], lastEdited: Date()))
        store.upsertInMail(InMailDraft(toHandle: "reader", subject: "Subject", body: "Mail"))
        store.upsertStory(StoryDraft(id: "s", mediaAssetIDs: [], caption: "Story", lastEdited: Date()))
        XCTAssertTrue(store.flush())
        let reloaded = DraftStore(fileStore: files)
        XCTAssertEqual(reloaded.posts.first?.text, "Post")
        XCTAssertEqual(reloaded.inMailDraft()?.body, "Mail")
        XCTAssertEqual(reloaded.stories.first?.caption, "Story")
    }

    func testDiscardCancelsPendingAutosaveForEveryKind() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateFileStore(domain: .drafts, rootURL: root)
        let store = DraftStore(fileStore: files, autosaveMilliseconds: 10)
        store.upsertPost(PostDraft(id: "p", text: "Post", mediaReferences: [], lastEdited: Date()))
        store.upsertInMail(InMailDraft(toHandle: "reader", subject: "Subject", body: "Mail"))
        store.upsertStory(StoryDraft(id: "s", mediaAssetIDs: [], caption: "Story", lastEdited: Date()))
        store.discardPost(id: "p")
        store.discardInMail()
        store.discardStory(id: "s")
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.flush())
        XCTAssertTrue(DraftStore(fileStore: files).allPreviews.isEmpty)
        XCTAssertTrue(DraftStore(fileStore: files).libraryItems.isEmpty)
    }

    func testDraftAudienceTitleIgnoresUnknownValues() {
        XCTAssertEqual(DraftLibraryItem.audienceTitle(for: "public"), "Everyone")
        XCTAssertEqual(DraftLibraryItem.audienceTitle(for: "followers"), "Followers")
        XCTAssertEqual(DraftLibraryItem.audienceTitle(for: "private"), "Only Me")
        XCTAssertNil(DraftLibraryItem.audienceTitle(for: nil))
        XCTAssertNil(DraftLibraryItem.audienceTitle(for: "close_friends"))
    }

    func testDiskFailureNeverReportsSavedAndCanRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // A regular file where a directory is required deterministically fails writes.
        try Data("blocked".utf8).write(to: root)
        let store = DraftStore(fileStore: PrivateFileStore(domain: .drafts, rootURL: root))
        store.upsertPost(PostDraft(id: "p", text: "Keep me", mediaReferences: [], lastEdited: Date()), debounce: false)
        XCTAssertFalse(store.showSavedIndicator)
        XCTAssertNotNil(store.saveError)
        XCTAssertFalse(store.flush())
        XCTAssertEqual(store.postDraft(id: "p")?.text, "Keep me")
        let collections = CollectionStore(fileStore: PrivateFileStore(domain: .collections, rootURL: root))
        XCTAssertNil(collections.create(name: "Must not claim success"))
        XCTAssertNotNil(collections.error)
        XCTAssertTrue(collections.userCollections.isEmpty)
        try FileManager.default.removeItem(at: root)
        XCTAssertTrue(store.flush())
        XCTAssertNil(store.saveError)
        XCTAssertEqual(DraftStore(fileStore: PrivateFileStore(domain: .drafts, rootURL: root)).posts.first?.text, "Keep me")
    }

    func testLocalCollectionsCRUD() {
        let store = CollectionStore(
            fileStore: PrivateFileStore(domain: .collections)
        )
        // Isolate from any prior device state by renaming/deleting created items only.
        let created = store.create(name: "Design inspiration")
        XCTAssertNotNil(created)
        guard let id = created?.id else { return }
        store.add(postID: "post-1", to: id)
        store.add(postID: "post-1", to: id)
        XCTAssertEqual(store.collections.first { $0.id == id }?.itemCount, 1)
        store.rename(id: id, name: "Read later")
        XCTAssertEqual(store.collections.first { $0.id == id }?.name, "Read later")
        store.remove(postID: "post-1", from: id)
        XCTAssertEqual(store.collections.first { $0.id == id }?.itemCount, 0)
        store.delete(id: id)
        XCTAssertNil(store.collections.first { $0.id == id })
        XCTAssertNotNil(store.defaultSaved)
        XCTAssertTrue(store.defaultSaved?.isDefault == true)
    }

    func testDraftAutosaveRestoreDiscardPrivacyCounts() async throws {
        let drafts = DraftStore(
            fileStore: PrivateFileStore(domain: .drafts),
            autosaveMilliseconds: 10
        )
        drafts.discardPost()
        drafts.upsertPost(PostDraft(
            id: "post-primary",
            text: "Profile should become the social OS home",
            mediaReferences: [],
            lastEdited: Date()
        ), debounce: false)
        XCTAssertEqual(drafts.postDraft()?.preview.contains("Profile"), true)
        XCTAssertEqual(drafts.countsByKind[.post], 1)
        drafts.upsertInMail(InMailDraft(toHandle: "sophia", subject: "Partnership idea", body: "Hello"), debounce: false)
        XCTAssertEqual(drafts.countsByKind[.inMail], 1)
        drafts.discardPost()
        XCTAssertNil(drafts.postDraft())
    }

    func testShareCanonicalPayloads() {
        XCTAssertEqual(
            SharePayload.profile(identity: "andrei", displayName: "Andrei", handle: "andrei", avatarURL: nil).canonicalURL.absoluteString,
            "https://modula.digital/profile/andrei"
        )
        XCTAssertEqual(
            SharePayload.post(id: "p1", authorName: "A", excerpt: "Hi", hasMedia: false).canonicalURL.absoluteString,
            "https://modula.digital/post/p1"
        )
        XCTAssertEqual(
            SharePayload.module(id: "digital.modula.vault-notes", name: "Vault", publisher: nil).canonicalURL.absoluteString,
            "https://modula.digital/product-hub/module/digital.modula.vault-notes"
        )
        let link = SharePayload.link(url: URL(string: "https://modula.digital/docs")!, title: "Docs")
        XCTAssertEqual(ShareCoordinator.copyLink(link), "https://modula.digital/docs")
        let destinations = ShareDestinationRegistry.destinations(
            for: .post(id: "p1", authorName: nil, excerpt: nil, hasMedia: false),
            messagingSend: false,
            inMailCompose: false,
            collectionsAvailable: true,
            access: .link
        )
        XCTAssertTrue(destinations.contains { $0.kind == .systemShare })
        XCTAssertTrue(destinations.contains { $0.kind == .copyLink })
        XCTAssertFalse(destinations.contains { $0.kind == .messages })
        XCTAssertTrue(destinations.contains { $0.kind == .saveToCollection })
    }

    func testShareOutboundMessageKeepsTheCanonicalLink() {
        let post = SharePayload.post(id: "p1", authorName: "A", excerpt: "Hi", hasMedia: true)
        XCTAssertEqual(ShareOutboundMessage.text(note: "  ", payload: post), "https://modula.digital/post/p1")
        XCTAssertEqual(ShareOutboundMessage.text(note: "Look at this", payload: post), "Look at this\nhttps://modula.digital/post/p1")
    }

    func testShareAudienceUsesExistingDirectChatsAndSkipsEveryoneElse() {
        let group = Conversation(
            id: "group-1",
            kind: .group,
            participants: [MessagingFixtures.alex],
            lastMessage: nil,
            unreadCount: 0,
            updatedAt: Date(),
            titleOverride: "Group"
        )
        let request = Conversation(
            id: "req-1",
            kind: .request,
            participants: [MessagingFixtures.alex],
            lastMessage: nil,
            unreadCount: 0,
            updatedAt: Date(),
            titleOverride: nil
        )
        let people = ShareAudience.recipients(
            conversations: [MessagingFixtures.unreadConversation, MessagingFixtures.readConversation, group, request],
            suggestions: [
                person(id: "user-sophia", handle: "sophia.chen", name: "Sophia Chen"),
                person(id: "user-ada", handle: "ada", name: "Ada"),
                person(id: "user-me", handle: "me", name: "You"),
                person(id: "fixture", handle: "vps-checked-demo", name: "Fixture")
            ],
            ownID: "user-me",
            ownHandle: "me"
        )
        XCTAssertEqual(people.map(\.key), ["sophia.chen", "marcus", "ada"])
        XCTAssertEqual(people[0].conversationID, "convo-sophia")
        XCTAssertEqual(people[1].conversationID, "convo-marcus")
        XCTAssertNil(people[2].conversationID)
        XCTAssertFalse(people[2].hasDirectChat)
        XCTAssertEqual(people[2].subtitle, "@ada · Start a chat")
        XCTAssertEqual(
            ShareAudience.directConversationID(matching: "@Sophia.Chen", in: [MessagingFixtures.unreadConversation]),
            "convo-sophia"
        )
        XCTAssertNil(ShareAudience.directConversationID(matching: "ada", in: [MessagingFixtures.unreadConversation]))
        XCTAssertNil(ShareAudience.directConversationID(matching: "alex", in: [group, request]))
    }

    private func person(id: String, handle: String, name: String, avatarURL: URL? = nil) -> DiscoverPerson {
        DiscoverPerson(
            id: id,
            handle: handle,
            displayName: name,
            kind: nil,
            bio: nil,
            avatarURL: avatarURL,
            followerCount: nil,
            followingCount: nil,
            postCount: nil,
            isFollowing: false,
            followsViewer: false,
            isVerified: false,
            joinedAt: nil
        )
    }

    func testSharingFailsClosedUntilAudienceIsEstablished() {
        let post = SharePayload.post(id: "p1", authorName: nil, excerpt: nil, hasMedia: false)
        XCTAssertEqual(post.access, .checking)
        XCTAssertTrue(ShareDestinationRegistry.destinations(
            for: post, messagingSend: true, inMailCompose: true, collectionsAvailable: true).isEmpty)
        let restricted = ShareDestinationRegistry.destinations(
            for: post, messagingSend: true, inMailCompose: true, collectionsAvailable: true,
            access: .restricted("Followers only"))
        XCTAssertEqual(restricted.map(\.kind), [.saveToCollection])
        let story = SharePayload.content(.init(
            kind: .story, title: "Story", url: ModulaShareLink.story("s1"),
            access: .restricted("Smaller audience")))
        XCTAssertTrue(ShareDestinationRegistry.destinations(
            for: story, messagingSend: true, inMailCompose: true, collectionsAvailable: true).isEmpty)
    }

    func testSharingKindsAndRoutesAreHonest() {
        XCTAssertEqual(SharePayload.profile(identity: "a", displayName: nil, handle: nil, avatarURL: nil).title, "Identity")
        XCTAssertEqual(SharePayload.profile(identity: "a", displayName: nil, handle: nil, avatarURL: nil).kind, .identity)
        for kind in [ShareKind.game, .panel, .theme, .moliboo, .feed, .starterPack, .event, .media, .plugin] {
            let payload = SharePayload.content(.init(kind: kind, title: "T", url: ModulaShareLink.base))
            XCTAssertEqual(payload.kind, kind)
            XCTAssertFalse(kind.title.isEmpty)
        }
        XCTAssertFalse(SharePayload.route(.messages(.inbox)).access.allowsLink)
        XCTAssertFalse(SharePayload.route(.board).access.allowsLink)
        XCTAssertFalse(SharePayload.event(title: "E", subtitle: nil).access.allowsLink)
    }

    func testShareAudienceKeepsTheRealPhotoFromDiscover() {
        let photo = URL(string: "https://modula.digital/a.jpg")!
        let people = ShareAudience.recipients(
            conversations: [MessagingFixtures.unreadConversation],
            suggestions: [person(id: "user-sophia", handle: "sophia.chen", name: "Sophia Chen", avatarURL: photo)],
            ownID: "user-me", ownHandle: "me")
        XCTAssertEqual(people.count, 1)
        XCTAssertEqual(people[0].avatarURL, photo)
        XCTAssertEqual(people[0].conversationID, "convo-sophia")
    }

    func testShareSheetLayoutGrowsInsteadOfClipping() {
        XCTAssertLessThan(ShareSheetLayout.peopleHeight(.large), ShareSheetLayout.peopleHeight(.xxxLarge))
        XCTAssertLessThan(ShareSheetLayout.peopleHeight(.xxxLarge), ShareSheetLayout.peopleHeight(.accessibility3))
        XCTAssertFalse(ShareSheetLayout.actionsAreRows(.large))
        XCTAssertTrue(ShareSheetLayout.actionsAreRows(.accessibility1))
    }

    func testSharingDefaultAndFailedCheckOfferNothing() {
        let forgotten = SharePayload.content(.init(kind: .link, title: "T", url: ModulaShareLink.base))
        XCTAssertFalse(forgotten.access.allowsLink)
        XCTAssertTrue(ShareDestinationRegistry.destinations(
            for: forgotten, messagingSend: true, inMailCompose: true, collectionsAvailable: true).isEmpty)
        let post = SharePayload.post(id: "p1", authorName: nil, excerpt: nil, hasMedia: false)
        XCTAssertTrue(ShareDestinationRegistry.destinations(
            for: post, messagingSend: true, inMailCompose: true, collectionsAvailable: true,
            access: .unavailable("Check failed")).isEmpty,
            "a failed check does not even offer a save for an unestablished id")
    }

    func testPostGateOnlyPublicServerCopyIsALink() {
        func server(_ visibility: PostVisibility) -> SocialPost {
            SocialPost(id: "p1", author: nil, createdAt: Date(), editedAt: nil, feed: nil,
                       text: "Hi", kind: .text, visibility: visibility, audience: nil,
                       media: [], link: nil, module: nil, glowColour: nil,
                       engagement: PostEngagement(liked: false, saved: false, reposted: false,
                           viewerReaction: nil, likeCount: 0, replyCount: 0, repostCount: 0,
                           quoteCount: 0, reactionCount: 0))
        }
        XCTAssertEqual(PostSharing.access(serverPost: server(.public)), .link)
        XCTAssertTrue(PostSharing.access(serverPost: server(.followers)).isKnownRestriction)
        XCTAssertTrue(PostSharing.access(serverPost: server(.private)).isKnownRestriction)
        XCTAssertFalse(PostSharing.access(serverPost: server(.unknown)).allowsLink)
        XCTAssertFalse(PostSharing.access(serverPost: server(.unknown)).isKnownRestriction)
        XCTAssertFalse(PostSharing.access(serverPost: nil).allowsLink)
    }

    /// The merged-cache trap: the store keeps an earlier public when a
    /// fresh payload omits the audience, so the gate must decide on
    /// the raw server copy (`loadServerPost`), never the merged one.
    func testShareGateNeverTrustsCachedVisibility() {
        func post(_ visibility: PostVisibility, audience: String?) -> SocialPost {
            SocialPost(id: "p1", author: nil, createdAt: Date(), editedAt: nil, feed: nil,
                       text: "Hi", kind: .text, visibility: visibility, audience: audience,
                       media: [], link: nil, module: nil, glowColour: nil,
                       engagement: PostEngagement(liked: false, saved: false, reposted: false,
                           viewerReaction: nil, likeCount: 0, replyCount: 0, repostCount: 0,
                           quoteCount: 0, reactionCount: 0))
        }
        let store = PostStateStore()
        store.upsert(post(.public, audience: "public"))
        // A fresh server payload with no audience at all.
        let raw = post(PostVisibility(parsing: nil), audience: nil)
        store.upsert(raw)
        XCTAssertEqual(store.post(id: "p1")?.visibility, .public,
                       "display merge keeps what an earlier payload proved")
        XCTAssertFalse(PostSharing.access(serverPost: raw).allowsLink,
                       "but the raw copy the gate decides on establishes nothing")
        XCTAssertFalse(PostSharing.access(serverPost: raw).isKnownRestriction)
        // A present private audience wins over the cached public too.
        let nowPrivate = post(.private, audience: "private")
        store.upsert(nowPrivate)
        XCTAssertTrue(PostSharing.access(serverPost: nowPrivate).isKnownRestriction)
        XCTAssertEqual(store.post(id: "p1")?.visibility, .private)
    }

    func testPreviewModulaNumberExportsNothing() {
        XCTAssertFalse(ModulaNumberSheet.canExport(isPreview: true),
                       "no Copy, no Share, no QR, no temporary copy")
        XCTAssertTrue(ModulaNumberSheet.canExport(isPreview: false))
    }

    func testMyIdentityIsRealOrNothing() {
        XCTAssertFalse(SharePayload.route(.me(.overview)).access.allowsLink)
        XCTAssertFalse(SharePayload.from(.profile("me")).access.allowsLink)
        XCTAssertFalse(SharePayload.myIdentity(handle: "@me", displayName: nil, avatarURL: nil).access.allowsLink)
        XCTAssertFalse(SharePayload.myIdentity(handle: " ", displayName: nil, avatarURL: nil).access.allowsLink)
        let own = SharePayload.myIdentity(handle: "@andrei", displayName: "Andrei", avatarURL: nil)
        XCTAssertEqual(SharePayload.route(.me(.overview), ownIdentity: own).canonicalURL.absoluteString,
                       "https://modula.digital/profile/andrei")
        XCTAssertEqual(SharePayload.from(.profile("me"), ownIdentity: own).title, "Andrei")
        let bad = SharePayload.from(.link("not a link"))
        XCTAssertFalse(bad.access.allowsLink)
        XCTAssertTrue(ShareDestinationRegistry.destinations(
            for: bad, messagingSend: true, inMailCompose: true, collectionsAvailable: true).isEmpty)
        XCTAssertFalse(SharePayload.webLink(URL(string: "modula://post/1")!).access.allowsLink)
    }

    func testUnknownStoryFailsClosed() {
        for raw in [nil, "", "everyone", "something-new"] as [String?] {
            XCTAssertEqual(StoryAudience(parsing: raw), .unknown)
            XCTAssertFalse(StoryAudience(parsing: raw).shareAccess.allowsLink)
        }
        XCTAssertEqual(StoryAudience(parsing: "public").shareAccess, .link)
        XCTAssertTrue(StoryAudience(parsing: "followers").shareAccess.isKnownRestriction)
        XCTAssertTrue(StoryAudience(parsing: "close").shareAccess.isKnownRestriction)
        XCTAssertFalse(StoryPublishAudience.known.contains("unknown"))
    }

    func testProductShareOnlyPublishedRecordsKindTrue() {
        func product(kind: String = "plugin", version: String? = "1.0.0",
                     status: String = "published", beta: String? = nil,
                     name: String = "Real", id: String = "real.id") -> CatalogueProduct {
            CatalogueProduct(moduleId: id, productKind: kind, name: name, description: "",
                             publisherId: "p", publisherName: "Pub", latestVersion: version,
                             status: status, installable: true, platforms: [],
                             betaClassification: beta, installability: nil)
        }
        XCTAssertNil(ProductShare.payload(nil))
        XCTAssertNil(ProductShare.payload(product(version: nil)))
        XCTAssertNil(ProductShare.payload(product(version: " ")))
        XCTAssertNil(ProductShare.payload(product(beta: "local-development")))
        XCTAssertNil(ProductShare.payload(product(status: "planned")))
        XCTAssertNil(ProductShare.payload(product(status: "coming-soon")))
        XCTAssertNil(ProductShare.payload(product(name: "")))
        XCTAssertNil(ProductShare.payload(product(id: "")))
        XCTAssertEqual(ProductShare.payload(product())?.kind, .plugin)
        XCTAssertEqual(ProductShare.payload(product(kind: "browser-extension"))?.kind, .browserExtension)
        XCTAssertEqual(ProductShare.payload(product(kind: "browser-extension"))?.kindTitle, "Browser extension")
        XCTAssertEqual(ProductShare.payload(product(kind: "power-up"))?.kindTitle, "Power-Up")
        XCTAssertEqual(ProductShare.payload(product(kind: "widgets"))?.kind, .widget)
        XCTAssertEqual(ProductShare.payload(product(kind: "connector"))?.kind, .connector)
        XCTAssertEqual(ProductShare.payload(product(kind: "games"))?.kind, .game)
        XCTAssertEqual(ProductShare.payload(product(kind: "sound-pack"))?.kindTitle, "Sound Pack")
        XCTAssertFalse(SharePayload.route(.productHub(.module("x", .overview))).access.allowsLink)
    }

    func testShareSheetAXFitScrollsInsteadOfClipping() {
        let full = ShareSheetLayout.Content(postPillCount: 2, linkActionCount: 4)
        // Normal text hugs its content on ordinary phones: no scroll, no void.
        XCTAssertNil(ShareSheetLayout.scrollViewport(.large, full, screenHeight: 852))
        XCTAssertNil(ShareSheetLayout.scrollViewport(.large, full, screenHeight: 667))
        // Large accessibility text on a small phone scrolls in bounds.
        let viewport = ShareSheetLayout.scrollViewport(.accessibility5, full, screenHeight: 667)
        XCTAssertNotNil(viewport)
        XCTAssertLessThanOrEqual(viewport ?? 0, ShareSheetLayout.maximumViewport(screenHeight: 667))
        // Every size on every phone: fits, or a bounded viewport exists.
        for size in DynamicTypeSize.allCases {
            for screen in [667.0, 852.0, 932.0] {
                let estimated = ShareSheetLayout.estimatedHeight(size, full)
                let maximum = ShareSheetLayout.maximumViewport(screenHeight: screen)
                if estimated <= maximum {
                    XCTAssertNil(ShareSheetLayout.scrollViewport(size, full, screenHeight: screen))
                } else {
                    XCTAssertEqual(ShareSheetLayout.scrollViewport(size, full, screenHeight: screen), maximum)
                }
            }
        }
        let rails = [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3,
                     .accessibility4, .accessibility5].map(ShareSheetLayout.peopleHeight)
        XCTAssertEqual(rails, rails.sorted())
        XCTAssertLessThan(rails.first ?? 0, rails.last ?? 0)
        // The send bar estimate follows the note and the error line.
        let one = ShareSheetLayout.Content(linkActionCount: 0, showsSendBar: true)
        var three = one; three.noteLineCount = 3
        var failed = three; failed.showsSendError = true
        XCTAssertLessThan(ShareSheetLayout.estimatedHeight(.accessibility5, one),
                          ShareSheetLayout.estimatedHeight(.accessibility5, three))
        XCTAssertLessThan(ShareSheetLayout.estimatedHeight(.accessibility5, three),
                          ShareSheetLayout.estimatedHeight(.accessibility5, failed))
        XCTAssertEqual(ShareSheetLayout.noteLines("", .large), 1)
        XCTAssertEqual(ShareSheetLayout.noteLines("a\nb\nc\nd", .large), 3)
        XCTAssertEqual(ShareSheetLayout.noteLines(String(repeating: "x", count: 200), .accessibility5), 3)
        XCTAssertEqual(ShareSheetLayout.noteLines(String(repeating: "x", count: 40), .large), 2)
        XCTAssertEqual(ShareSheetLayout.noteLines(String(repeating: "x", count: 40), .accessibility5), 3)
    }

    func testPeoplePickerSelectionSemantics() {
        let people = [
            PeoplePickerPerson(id: "1", displayName: "Sophia", handle: "sophia"),
            PeoplePickerPerson(id: "2", displayName: "Marcus", handle: "marcus")
        ]
        XCTAssertEqual(people.count, 2)
        PeopleRecentsStore.record(ids: ["1", "2", "1"])
        let recents = PeopleRecentsStore.load()
        XCTAssertEqual(recents.first, "1")
        XCTAssertLessThanOrEqual(recents.count, 12)
    }

    func testQuickActionMapping() {
        XCTAssertEqual(
            QuickActionMapper.commandID(forShortcutType: QuickActionID.createPost.rawValue)?.rawValue,
            "create.post"
        )
        XCTAssertNil(QuickActionMapper.commandID(forShortcutType: "unknown.shortcut"))
        let items = QuickActionMapper.shortcutItems(
            capabilities: CommandCapabilitySnapshot(
                messagingInbox: true,
                installedModuleIDs: ["digital.modula.vault-notes"]
            )
        )
        XCTAssertTrue(items.contains { $0.type == QuickActionID.vaultNotes.rawValue })
        XCTAssertTrue(items.contains { $0.type == QuickActionID.command.rawValue })
    }

    func testAppIntentRouteMapping() {
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "create.post", parameter: nil), .compose(.post))
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "search.modula", parameter: "vault"), .search(.root("vault")))
        XCTAssertEqual(
            ModulaAppIntentBridge.route(for: "open.module", parameter: "digital.modula.vault-notes"),
            .module("digital.modula.vault-notes", localPath: nil)
        )
        XCTAssertNil(ModulaAppIntentBridge.route(for: "open.module", parameter: "../evil"))
        XCTAssertFalse(ModulaAppIntentBridge.canOpenModule(id: "digital.modula.vault-notes", installed: [], signedIn: true))
        XCTAssertTrue(ModulaAppIntentBridge.canOpenModule(
            id: "digital.modula.vault-notes",
            installed: ["digital.modula.vault-notes"],
            signedIn: true
        ))
    }

    func testCreateActionRegistryGatesMessaging() {
        let caps = CommandCapabilitySnapshot(signedIn: true, storyCreate: false, messagingSend: false, inMailCompose: false)
        let actions = CreateActionRegistry.actions(capabilities: caps)
        XCTAssertTrue(actions.contains { $0.id == "post" && $0.availability == .available })
        XCTAssertFalse(actions.contains { $0.id == "message" && $0.availability == .available })
    }

    func testSavedListCapabilityOpenByDefault() {
        XCTAssertTrue(SavedBackendCapabilities.production.listSavedPosts)
        XCTAssertTrue(SavedBackendCapabilities.production.toggleSave)
        XCTAssertEqual(SavedBackendCapabilities.Paths.savedPosts(cursor: nil), "/v1/saves?limit=30")
        XCTAssertTrue(SavedBackendCapabilities.Paths.savedPosts(cursor: "a|b").contains("cursor=a%7Cb"))
        XCTAssertTrue(SavedBackendCapabilities.production.pagination)
    }

    func testIntelligenceChatReplyUsesRealTextOnly() {
        XCTAssertEqual(IntelligenceChatIdentity.title, "Nodus")
        XCTAssertTrue(IntelligenceChatIdentity.aliases.contains("nodus"))
        XCTAssertEqual(IntelligenceChatView.activeProviderID, NodusIntelligenceProvider.providerID)
        XCTAssertFalse(NodusChatPresentation.accessorySheet.showsDeveloperDiagnostics)
        XCTAssertTrue(NodusChatPresentation.developerWorkspace.showsDeveloperDiagnostics)
        XCTAssertEqual(IntelligenceChatView.replyText(from: .string(" Hello ")), "Hello")
        XCTAssertEqual(
            IntelligenceChatView.replyText(from: .object(["text": .string("On device")])),
            "On device"
        )
        XCTAssertNil(IntelligenceChatView.replyText(from: .object(["source": .string(DeterministicLocalProvider.providerID)])))
        XCTAssertEqual(
            IntelligenceChatView.userMessage(for: .localProviderUnavailable),
            "On-device intelligence isn’t available right now."
        )
    }

    func testPullDestinationResolvesFromHorizontal() {
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 0), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: -20), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 20), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: -52), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 52), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: -80), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 80), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: -88), .command)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 88), .search)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 167), .search)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 168), .ai)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 220), .ai)
        XCTAssertEqual(ModulaPullDestination.allCases.map(\.title), ["Command", "Refresh", "Search", "AI Mode"])
    }

    func testPullToSearchOffRemovesOnlyTheSearchSlot() {
        // The slide that would open Search refreshes instead; Command and
        // AI Mode keep their thresholds, and the chooser shows no Search.
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 88, includeSearch: false), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 167, includeSearch: false), .refresh)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: 168, includeSearch: false), .ai)
        XCTAssertEqual(ModulaPullDestination.resolve(horizontal: -88, includeSearch: false), .command)
        XCTAssertEqual(ModulaPullDestination.shown(includeSearch: false).map(\.title),
                       ["Command", "Refresh", "AI Mode"])
        XCTAssertEqual(ModulaPullDestination.shown(includeSearch: true), ModulaPullDestination.allCases)
    }
}

/// Audit 15: share retry idempotency. The server dedupes a plaintext send
/// on (conversation, sender, clientMessageId) without comparing text, so
/// these pin exactly when an id is reused, rotated and forgotten.
final class ShareAttemptLedgerTests: XCTestCase {
    /// Deterministic mint: attempt-1, attempt-2, ... in mint order.
    private final class Minter {
        private var count = 0
        func next() -> String {
            count += 1
            return "attempt-\(count)"
        }
    }

    func testRetryOfSameRecipientAndTextReusesTheAttemptID() {
        var ledger = ShareAttemptLedger()
        let minter = Minter()
        let first = ledger.attemptID(recipientKey: "ada", text: "Look\nhttps://modula.digital/post/p1", mint: minter.next)
        // A lost response, then Send again: the same id, so the server
        // answers with the original message instead of a duplicate.
        let retry = ledger.attemptID(recipientKey: "ada", text: "Look\nhttps://modula.digital/post/p1", mint: minter.next)
        XCTAssertEqual(first, "attempt-1")
        XCTAssertEqual(retry, first)
    }

    func testChangedTextRotatesAndEditingBackReusesTheEarlierAttempt() {
        var ledger = ShareAttemptLedger()
        let minter = Minter()
        let original = ledger.attemptID(recipientKey: "ada", text: "One\nhttps://modula.digital/post/p1", mint: minter.next)
        // The server never compares text, so an edit under the old id would
        // be silently answered with the earlier message.
        let edited = ledger.attemptID(recipientKey: "ada", text: "Two\nhttps://modula.digital/post/p1", mint: minter.next)
        XCTAssertNotEqual(edited, original)
        // Editing back: that earlier send may have committed unseen.
        XCTAssertEqual(
            ledger.attemptID(recipientKey: "ada", text: "One\nhttps://modula.digital/post/p1", mint: minter.next),
            original
        )
        XCTAssertEqual(
            ledger.attemptID(recipientKey: "ada", text: "Two\nhttps://modula.digital/post/p1", mint: minter.next),
            edited
        )
    }

    func testRecipientsNeverShareAnAttemptID() {
        var ledger = ShareAttemptLedger()
        let minter = Minter()
        let text = "https://modula.digital/post/p1"
        let ada = ledger.attemptID(recipientKey: "ada", text: text, mint: minter.next)
        let marcus = ledger.attemptID(recipientKey: "marcus", text: text, mint: minter.next)
        XCTAssertNotEqual(ada, marcus)
        // One failing and the other succeeding leaves the failure retryable
        // under its own id.
        ledger.forget(recipientKey: "marcus", text: text)
        XCTAssertEqual(ledger.attemptID(recipientKey: "ada", text: text, mint: minter.next), ada)
    }

    func testConfirmedSuccessForgetsSoADeliberateReshareSendsForReal() {
        var ledger = ShareAttemptLedger()
        let minter = Minter()
        let text = "https://modula.digital/post/p1"
        let first = ledger.attemptID(recipientKey: "ada", text: text, mint: minter.next)
        ledger.forget(recipientKey: "ada", text: text)
        // Server dedupe has no expiry: keeping the id would swallow this.
        XCTAssertNotEqual(ledger.attemptID(recipientKey: "ada", text: text, mint: minter.next), first)
    }

    func testAttemptIDIsKeyedByRecipientNotConversation() {
        // New chat, then rediscovery: the id is taken before any
        // conversation exists, and the conversation turning up between
        // attempts cannot change it, because no conversation is an input.
        var ledger = ShareAttemptLedger()
        let minter = Minter()
        let text = ShareOutboundMessage.text(
            note: "For you",
            payload: .post(id: "p1", authorName: nil, excerpt: nil, hasMedia: false)
        )
        let beforeChatExisted = ledger.attemptID(recipientKey: "ada", text: text, mint: minter.next)
        let afterRediscovery = ledger.attemptID(recipientKey: "ada", text: text, mint: minter.next)
        XCTAssertEqual(afterRediscovery, beforeChatExisted)
    }

    func testWhitespaceOnlyDifferenceIsTheSameWireMessage() {
        var ledger = ShareAttemptLedger()
        let minter = Minter()
        let first = ledger.attemptID(recipientKey: "ada", text: "https://modula.digital/post/p1", mint: minter.next)
        // MessagingStore trims before sending, so this is not a new attempt.
        XCTAssertEqual(
            ledger.attemptID(recipientKey: "ada", text: "  https://modula.digital/post/p1\n", mint: minter.next),
            first
        )
    }

    func testProductionAttemptIDFitsTheServerClientMessageIDRule() {
        var ledger = ShareAttemptLedger()
        let id = ledger.attemptID(recipientKey: "ada", text: "https://modula.digital/post/p1")
        // Server: 8-64 of [A-Za-z0-9._:-]; the repository drops anything
        // outside 8...64, which would silently lose the dedupe.
        XCTAssertTrue((8...64).contains(id.count))
        XCTAssertTrue(id.allSatisfy { $0.isLetter || $0.isNumber || "._:-".contains($0) })
        let body = GreenfieldMessagingRepository.sendBody(
            MessageDraft(conversationID: "c1", text: "https://modula.digital/post/p1", clientMessageId: id)
        )
        XCTAssertEqual(body["clientMessageId"], .string(id))
        // A retry builds the identical body.
        let retryID = ledger.attemptID(recipientKey: "ada", text: "https://modula.digital/post/p1")
        XCTAssertEqual(
            GreenfieldMessagingRepository.sendBody(
                MessageDraft(conversationID: "c1", text: "https://modula.digital/post/p1", clientMessageId: retryID)
            ),
            body
        )
    }
}

// MARK: - Command Centre enhancement (2026-12-17): fuzzy, usage, pins

final class CommandMatcherEnhancementTests: XCTestCase {
    private func command(_ id: String, _ title: String, aliases: [String] = []) -> ModulaCommand {
        ModulaCommand(id: CommandID(rawValue: id), title: title, icon: .init("star"), category: .navigate,
                      action: .routeOpen(.home("following")), aliases: aliases)
    }

    func testSubsequenceFuzzyFindsCreatePost() {
        // "crpst" is not a substring of anything; the old single-gap
        // fuzzy refused it. Subsequence matching must find Create Post.
        let create = command("create.post", "Create Post")
        XCTAssertGreaterThan(CommandMatcher.score(command: create, query: "crpst"), 0)
        let matches = CommandMatcher.match(query: "crpst", in: [create])
        XCTAssertEqual(matches.first?.command.id.rawValue, "create.post")
    }

    func testMultiWordQueryMatchesWordByWord() {
        let settings = command("open.notifications.settings", "Notification Settings")
        XCTAssertGreaterThan(CommandMatcher.score(command: settings, query: "notif settings"), 0)
        // A word that hits nothing sinks the whole query.
        XCTAssertEqual(CommandMatcher.score(command: settings, query: "notif zzz"), 0)
    }

    func testFuzzyRanksBelowSubstring() {
        let exact = command("a", "Post")
        let fuzzyOnly = command("b", "Create Post")
        let substring = CommandMatcher.score(command: exact, query: "post")
        let fuzzy = CommandMatcher.score(command: fuzzyOnly, query: "pst")
        XCTAssertGreaterThan(fuzzy, 0)
        XCTAssertGreaterThan(substring, fuzzy)
    }
}

@MainActor
final class CommandUsageAndPinsTests: XCTestCase {
    private func command(_ id: String) -> ModulaCommand {
        ModulaCommand(id: CommandID(rawValue: id), title: "Command \(id)", icon: .init("star"),
                      category: .navigate, action: .routeOpen(.home("following")))
    }

    func testUseCountsAndFrequentOrder() {
        let store = CommandRecentsStore(limit: 16, store: PrivateFileStore(domain: .commands))
        store.clear()
        let a = command("use.a")
        let b = command("use.b")
        store.record(a); store.record(b); store.record(b); store.record(b)
        XCTAssertEqual(store.useCount(for: a.id), 1)
        XCTAssertEqual(store.useCount(for: b.id), 3)
        XCTAssertEqual(store.frequentIDs().first, b.id)
        store.clear()
        XCTAssertTrue(store.frequentIDs().isEmpty)
        XCTAssertEqual(store.useCount(for: b.id), 0)
    }

    func testPinsPersistAndClearRecentsKeepsThem() {
        let fileStore = PrivateFileStore(domain: .commands)
        let store = CommandRecentsStore(limit: 16, store: fileStore)
        store.clear()
        let a = command("pin.a")
        store.record(a)
        store.pin(a)
        XCTAssertTrue(store.isPinned(a.id))
        let reloaded = CommandRecentsStore(limit: 16, store: fileStore)
        XCTAssertEqual(reloaded.pinnedIDs, [a.id])
        XCTAssertEqual(reloaded.useCount(for: a.id), 1)
        reloaded.clearRecents()
        XCTAssertTrue(reloaded.recentIDs.isEmpty)
        XCTAssertTrue(reloaded.isPinned(a.id), "Clearing history must not unpin deliberate favourites")
        reloaded.clear()
        XCTAssertFalse(reloaded.isPinned(a.id), "The account-change wipe takes pins too")
    }

    func testPinLimitAndPrivacyFilter() {
        let store = CommandRecentsStore(limit: 16, store: PrivateFileStore(domain: .commands))
        store.clear()
        for i in 0..<10 { store.pin(command("pin.\(i)")) }
        XCTAssertEqual(store.pinnedIDs.count, 8, "The strip is capped at eight pins")
        store.unpin(store.pinnedIDs[0])
        let bad = ModulaCommand(
            id: "pin.bad",
            title: "Send message: \"secret\"",
            icon: .init("bubble.left"),
            category: .create,
            action: .shareStart(.post("x"))
        )
        store.pin(bad)
        XCTAssertFalse(store.isPinned(bad.id), "Commands that must not be remembered must not be pinnable")
        store.clear()
    }
}
