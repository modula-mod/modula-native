import XCTest
@testable import Modula

/// Governed Record Media v1 on device: the exact contract the server
/// validator accepts, re-validated fail-closed so a package that never
/// passed ingest gets no softer host, and a package that predates the
/// contract is untouched. The authenticated byte path itself has no token
/// seam a unit test can drive honestly, so what is tested here is every
/// pure decision around it — range answers, the custom-scheme identity,
/// content types, coalescing — and the stream keeps its device proof owed.
@MainActor
final class ProductUIGovernedMediaTests: XCTestCase {
    private let productId = "digital.modula.story-loom"
    private let assetId = "11111111-1111-4111-8111-111111111111"
    private let otherAssetId = "22222222-2222-4222-8222-222222222222"

    // MARK: - Fixtures

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func posterNode(_ overrides: [String: Any] = [:], removing: [String] = []) -> [String: Any] {
        var media: [String: Any] = [
            "contractVersion": "1", "binding": "stories", "role": "poster",
            "variant": "preview", "aspect": "portrait", "altField": "title",
        ]
        for (key, value) in overrides { media[key] = value }
        for key in removing { media[key] = nil }
        return ["type": "image", "capability": "media.recordImage@1", "recordMedia": media]
    }

    private func playerNode(_ overrides: [String: Any] = [:], removing: [String] = []) -> [String: Any] {
        var media: [String: Any] = [
            "contractVersion": "1", "binding": "chapter", "role": "video",
            "posterRole": "poster", "presentation": "inline", "autoplay": "never",
            "loop": false, "miniPlayer": true, "pictureInPicture": true,
            "progress": "account", "titleField": "title",
        ]
        for (key, value) in overrides { media[key] = value }
        for key in removing { media[key] = nil }
        return ["type": "media", "capability": "media.playback@1", "recordMedia": media]
    }

    private func homeView(children: [[String: Any]]? = nil, query: [String: Any]? = nil) -> [String: Any] {
        [
            "id": "home", "kind": "collection",
            "bindings": [[
                "id": "stories", "source": "record.query", "recordType": "story",
                "query": query ?? ["mediaRoles": ["poster"]],
            ]],
            "root": ["type": "recordList", "binding": "stories",
                     "children": children ?? [posterNode()]],
        ]
    }

    private func chapterView(children: [[String: Any]]? = nil, query: [String: Any]? = nil) -> [String: Any] {
        [
            "id": "chapter", "kind": "detail",
            "bindings": [[
                "id": "chapter", "source": "record.detail", "recordType": "chapter",
                "recordIdParam": "chapterId",
                "query": query ?? ["mediaRoles": ["poster", "video"]],
            ]],
            "root": ["type": "section", "children": children ?? [playerNode()]],
        ]
    }

    private func document(
        views: [[String: Any]]? = nil, actions: [[String: Any]] = [],
        required: [String] = ["media.recordImage@1", "media.playback@1"],
        optional: [String] = []
    ) throws -> ProductUIDocument {
        let data = try JSONSerialization.data(withJSONObject: [
            "schema": "modula.frontend.1.0", "frontendSchemaVersion": "1.0.0",
            "productId": productId, "releaseVersion": "1.0.0", "entry": "home",
            "accessibility": ["declaration": "host-baseline-with-product-semantics",
                              "screenReader": true, "scalableText": true,
                              "keyboardNavigation": true, "reduceMotion": true],
            "capabilities": ["required": required, "optional": optional],
            "routes": [["path": "/", "viewId": "home"],
                       ["path": "/chapter/:chapterId", "viewId": "chapter"]],
            "views": views ?? [homeView(), chapterView()],
            "actions": actions,
        ] as [String: Any])
        return try ProductUIDocument.parse(data: data, productId: productId, version: "1.0.0")
    }

    private func assertRefused(
        _ make: () throws -> ProductUIDocument, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try make(), file: file, line: line) { error in
            XCTAssertEqual(
                error as? ProductUIDocument.ParseError, .invalidGovernedMedia,
                file: file, line: line
            )
        }
    }

    // MARK: - The contract parses

    func testPosterPlayerAndAttachParseExactly() throws {
        let parsed = try document(actions: [[
            "id": "attachVideo", "family": "media.attach", "label": "Add video",
            "recordType": "chapter",
            "mediaAttach": ["contractVersion": "1", "role": "video", "accept": "video",
                            "cardinality": "one", "source": "photosOrFiles"],
        ]])
        XCTAssertTrue(parsed.declaresGovernedMedia)
        let node = try XCTUnwrap(ProductUIGovernedMedia.node(
            from: try json(#"{"type":"media","capability":"media.playback@1","recordMedia":{"contractVersion":"1","binding":"chapter","role":"video","posterRole":"poster","presentation":"inline","autoplay":"muted","loop":true,"miniPlayer":false,"pictureInPicture":true,"progress":"device","titleField":"title"}}"#)
        ))
        guard case .playback(let player) = node else { return XCTFail("not a player") }
        XCTAssertEqual(player.autoplay, .muted)
        XCTAssertEqual(player.progress, .device)
        XCTAssertEqual(node.roles, ["video", "poster"])
    }

    func testCapabilitiesAreCompatibilityNeverAGrant() {
        for capability in ["media.recordImage@1", "media.playback@1"] {
            XCTAssertTrue(ModuleCapabilityBroker.hostSupports(capability))
            XCTAssertFalse(ModuleCapabilityBroker.inertDeclarativeUI.contains(capability))
            XCTAssertFalse(ModuleCapabilityBroker.brokerExecutable.contains(capability))
        }
    }

    func testOptionalCapabilityMayCarryAFallback() throws {
        var node = posterNode()
        node["fallback"] = ["type": "text", "text": "Poster unavailable"]
        _ = try document(
            views: [homeView(children: [node])],
            required: [], optional: ["media.recordImage@1"]
        )
    }

    // MARK: - Fail closed

    func testMalformedNodesRefuseTheFrontend() {
        let bad: [[String: Any]] = [
            posterNode(["contractVersion": "2"]),
            posterNode(["variant": "content"]),
            posterNode(["role": "Poster"]),
            posterNode(["altField": "title.text"]),
            posterNode(["width": 320]),
            posterNode(removing: ["aspect"]),
            playerNode(["presentation": "fullscreen", "autoplay": "muted"]),
            playerNode(["progress": "everywhere"]),
            playerNode(["loop": "yes"]),
        ]
        for node in bad {
            let isPlayer = node["type"] as? String == "media"
            assertRefused {
                try document(views: [isPlayer ? chapterView(children: [node]) : homeView(children: [node])])
            }
        }
        // A URL, a resource or children beside the governed object, and a
        // capability that does not match the type.
        for extra in ["url", "resource", "valuePath"] {
            var node = posterNode()
            node[extra] = "https://example.invalid/poster.jpg"
            assertRefused { try document(views: [homeView(children: [node])]) }
        }
        var wrong = posterNode()
        wrong["capability"] = "media.playback@1"
        assertRefused { try document(views: [homeView(children: [wrong])]) }
        var required = posterNode()
        required["fallback"] = ["type": "text", "text": "No"]
        assertRefused { try document(views: [homeView(children: [required])]) }
    }

    func testBindingRoleAndPlayerRules() {
        // Undeclared capability.
        assertRefused { try document(required: ["media.playback@1"]) }
        // Roles the binding never asked the server to join.
        assertRefused { try document(views: [homeView(query: ["mediaRoles": ["cover"]])]) }
        assertRefused { try document(views: [chapterView(query: ["mediaRoles": ["video"]])]) }
        // A binding that is not in the view.
        assertRefused {
            try document(views: [homeView(children: [posterNode(["binding": "elsewhere"])])])
        }
        // Two players in one view, and a player as a per-record template.
        assertRefused {
            try document(views: [chapterView(children: [playerNode(), playerNode()])])
        }
        var template = chapterView()
        template["root"] = ["type": "recordList", "binding": "chapter", "children": [playerNode()]]
        assertRefused { try document(views: [template]) }
        // record.media is for galleries, not for a player.
        var gallery = chapterView()
        gallery["bindings"] = [[
            "id": "chapter", "source": "record.media", "recordType": "chapter",
            "recordIdParam": "chapterId", "query": ["mediaRoles": ["poster", "video"]],
        ]]
        assertRefused { try document(views: [gallery]) }
    }

    func testGovernedArtifactNeverMixesArbitraryFetching() throws {
        for node: [String: Any] in [
            ["type": "image", "url": "https://example.invalid/a.jpg"],
            ["type": "image", "binding": "stories", "valuePath": "coverUrl"],
            ["type": "media", "capability": "media.playback@1"],
        ] {
            assertRefused { try document(views: [homeView(children: [posterNode(), node])]) }
        }
        // A verified package resource stays legal beside governed media.
        _ = try document(views: [homeView(children: [
            posterNode(), ["type": "image", "resource": "logo"],
        ])])
    }

    /// Nothing installed is cut off by this contract: a package with no
    /// governed capability and none of the new keys parses as it always did.
    func testLegacyPackageIsUntouched() throws {
        let legacy = try document(
            views: [[
                "id": "home", "kind": "collection",
                "bindings": [[
                    "id": "notes", "source": "record.query", "recordType": "note",
                    "query": ["filters": ["pinned": true]],
                ]],
                "root": ["type": "recordList", "binding": "notes", "children": [
                    ["type": "image", "url": "https://example.invalid/a.jpg"],
                ]],
            ]],
            actions: [[
                "id": "attach", "family": "media.attach", "label": "Attach",
                "recordType": "note", "recordIdBinding": "notes",
            ]],
            required: []
        )
        XCTAssertFalse(legacy.declaresGovernedMedia)
    }

    func testAttachRules() {
        func action(_ attach: [String: Any], extra: [String: Any] = [:]) -> [String: Any] {
            var value: [String: Any] = [
                "id": "attachVideo", "family": "media.attach", "label": "Add",
                "recordType": "chapter", "mediaAttach": attach,
            ]
            for (key, item) in extra { value[key] = item }
            return value
        }
        let valid: [String: Any] = [
            "contractVersion": "1", "role": "video", "accept": "video",
            "cardinality": "one", "source": "photosOrFiles",
        ]
        var audio = valid; audio["accept"] = "audio"
        assertRefused { try document(actions: [action(audio)]) }
        var extra = valid; extra["maximumBytes"] = 5
        assertRefused { try document(actions: [action(extra)]) }
        assertRefused { try document(actions: [action(valid, extra: ["role": "video"])]) }
        assertRefused { try document(actions: [action(valid, extra: ["family": "media.open"])]) }
    }

    // MARK: - Query extension

    func testChapterQueryExtensionAndWireItems() throws {
        let binding = try json(#"""
        {"id":"chapters","source":"record.query","recordType":"chapter","query":{
          "mediaRoles":["poster","video"],"sort":"episode","direction":"asc","limit":50,
          "filters":{"story":{"routeParam":"storyId"},"state":"published"}}}
        """#)
        guard case .valid(let parsed) = ProductUIGovernedMedia.queryExtension(of: binding)
        else { return XCTFail("extension refused") }
        XCTAssertEqual(parsed.sort, "episode")
        XCTAssertEqual(parsed.direction, "asc")
        XCTAssertEqual(parsed.limit, 50)
        let items = try XCTUnwrap(ProductUIGovernedMedia.queryItems(
            parsed, routeParams: ["storyId": "story-1"]
        ))
        XCTAssertEqual(items.first?.0, "mediaRoles")
        XCTAssertEqual(items.first?.1, "poster,video")
        XCTAssertTrue(items.contains { $0.0 == "filter.story" && $0.1 == "\"story-1\"" })
        XCTAssertTrue(items.contains { $0.0 == "filter.state" && $0.1 == "\"published\"" })
        // A route parameter the open route does not carry is no query at
        // all, never a wider one.
        XCTAssertNil(ProductUIGovernedMedia.queryItems(parsed, routeParams: [:]))
    }

    func testQueryExtensionBounds() throws {
        func parse(_ text: String) throws -> ProductUIGovernedMedia.QueryParse {
            ProductUIGovernedMedia.queryExtension(of: try json(text))
        }
        let invalid = [
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["a","b","c","d","e"]}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster","poster"]}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"limit":101}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"limit":1.5}}"#,
            #"{"id":"a","source":"record.query","query":{"mediaRoles":["poster"]}}"#,
            #"{"id":"a","source":"record.query","recordType":"../story","query":{"mediaRoles":["poster"]}}"#,
            #"{"id":"a","source":"record.query","recordType":"Story","query":{"mediaRoles":["poster"]}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"recordState":"active&limit=1"}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"recordState":"archived"}}"#,
            #"{"id":"a","source":"record.detail","recordType":"story/../note","query":{"mediaRoles":["poster"]}}"#,
            #"{"id":"a","source":"record.detail","recordType":"story","query":{"mediaRoles":["poster"],"filters":{"state":"published"}}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"direction":"sideways"}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"sort":"episode.number"}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"continueWatching":"yes"}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"continueWatching":true}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"continueWatching":true,"mediaRoles":["video"],"sort":"episode"}}"#,
            #"{"id":"a","source":"record.detail","recordType":"story","query":{"sort":"episode"}}"#,
            #"{"id":"a","source":"record.media","recordType":"story","query":{"mediaRoles":["poster"]}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"filters":{"story":{"routeParam":"id","fallback":"all"}}}}"#,
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"filters":{"a":1,"b":2,"c":3,"d":4,"e":5,"f":6,"g":7}}}"#,
        ]
        for text in invalid { XCTAssertEqual(try parse(text), .invalid, text) }
        // A limit, plain filters and a state are not an extension, in
        // any artifact and on any source, and a plain binding stays
        // plain. Sort and direction are triggers: no stored frontend
        // carries either in a query.
        for text in [
            #"{"id":"a","source":"record.query","recordType":"note","query":{"filters":{"archived":false,"pinned":true},"limit":20,"recordState":"active","sortParam":"sort"}}"#,
            #"{"id":"a","source":"record.revisions","recordType":"note","query":{"limit":100}}"#,
            #"{"id":"a","source":"record.query","recordType":"task","query":{"limit":50,"recordState":"deleted"}}"#,
            #"{"id":"a","source":"record.detail","recordType":"note","query":{"limit":1}}"#,
        ] { XCTAssertEqual(try parse(text), .none, text) }
        for text in [
            #"{"id":"a","source":"record.query","recordType":"chapter","query":{"sort":"episode"}}"#,
            #"{"id":"a","source":"record.query","recordType":"chapter","query":{"direction":"asc"}}"#,
        ] {
            guard case .valid = try parse(text) else { return XCTFail(text) }
        }
        XCTAssertEqual(try parse(#"{"id":"a","source":"record.query"}"#), .none)
        guard case .valid(let watching) = try parse(
            #"{"id":"a","source":"record.query","recordType":"story","query":{"continueWatching":true,"mediaRoles":["poster","video"]}}"#
        ) else { return XCTFail("continue watching refused") }
        XCTAssertTrue(watching.continueWatching)
    }

    func testServerFilteredRecordsAreNotRefilteredOnDevice() throws {
        let record = ProductUIRecord(
            id: "1", revision: 1, data: ["state": .string("draft")], deleted: false
        )
        let governed = try json(
            #"{"id":"a","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"filters":{"state":"published"}}}"#
        )
        XCTAssertEqual(
            ProductUIRecords.visibleRecords([record], binding: governed).count, 1
        )
        let legacy = try json(#"{"id":"a","source":"record.query","recordType":"story","query":{"limit":20,"filters":{"state":"published"}}}"#)
        XCTAssertEqual(ProductUIRecords.visibleRecords([record], binding: legacy).count, 0)
    }

    /// The real stored frontends, not a paraphrase: Vault's revisions
    /// limit, its limit-plus-client-filters shelves and Tasks' 50 all
    /// parse, and not one binding in any of them is a governed query —
    /// which is also the sort/direction re-check, since a query carrying
    /// either would be one.
    func testStoredVaultAndTasksFrontendsParseWithNoGovernedQuery() throws {
        let fixtures = [
            ("digital.modula.vault-notes-2.1.0-rc.6.frontend.json", "digital.modula.vault-notes", "2.1.0-rc.6"),
            ("digital.modula.vault-notes-2.0.0-rc.2.frontend.json", "digital.modula.vault-notes", "2.0.0-rc.2"),
            ("digital.modula.tasks-0.1.0-beta.1.frontend.json", "digital.modula.tasks", "0.1.0-beta.1"),
            ("digital.modula.basic-0.1.0.frontend.json", "digital.modula.basic", "0.1.0"),
        ]
        for (name, product, version) in fixtures {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .appendingPathComponent("Fixtures")
                .appendingPathComponent(name)
            let parsed = try ProductUIDocument.parse(
                data: try Data(contentsOf: url), productId: product, version: version
            )
            XCTAssertFalse(parsed.declaresGovernedMedia, name)
            for view in parsed.views {
                for binding in view["bindings"]?.array ?? [] {
                    XCTAssertEqual(
                        ProductUIGovernedMedia.queryExtension(of: binding), .none,
                        "\(name) \(view["id"]?.string ?? "") \(binding["id"]?.string ?? "")"
                    )
                }
            }
        }
    }

    func testHostBuiltPathsEncodeAndHonourOnlyGovernedLimits() throws {
        let legacy = try json(
            #"{"id":"notes","source":"record.query","recordType":"note","query":{"filters":{"archived":false,"pinned":true},"limit":20,"recordState":"active","sortParam":"sort"}}"#
        )
        // The stored 20 never shrinks the load, and the client-side
        // filters never reach the server.
        XCTAssertEqual(
            ProductUIGovernedMedia.recordListPath(
                moduleId: "digital.modula.vault-notes", type: "note", state: "active",
                binding: legacy, routeParams: [:], search: "", sortPicker: "updatedAt"
            ),
            "/v1/modules/digital.modula.vault-notes/records/note?limit=100&recordState=active&sort=updatedAt&direction=desc"
        )
        let governed = try json(
            #"{"id":"stories","source":"record.query","recordType":"story","query":{"mediaRoles":["poster"],"limit":20,"sort":"episode","direction":"asc","filters":{"state":"published"}}}"#
        )
        XCTAssertEqual(
            ProductUIGovernedMedia.recordListPath(
                moduleId: productId, type: "story", state: "active",
                binding: governed, routeParams: [:], search: "", sortPicker: "updatedAt"
            ),
            "/v1/modules/\(productId)/records/story?limit=20&recordState=active&sort=episode&direction=asc&mediaRoles=poster&filter.state=%22published%22"
        )
        // A package-shaped state is one encoded value, never a parameter.
        XCTAssertEqual(
            ProductUIGovernedMedia.recordListPath(
                moduleId: productId, type: "story", state: "active&limit=1",
                binding: nil, routeParams: [:], search: "", sortPicker: "updatedAt"
            ),
            "/v1/modules/\(productId)/records/story?limit=100&recordState=active%26limit%3D1&sort=updatedAt&direction=desc"
        )
        XCTAssertEqual(
            ProductUIGovernedMedia.detailPath(
                moduleId: productId, type: "chapter", recordId: "a/b?c#d",
                mediaRoles: ["poster", "video"]
            ),
            "/v1/modules/\(productId)/records/chapter/a%2Fb%3Fc%23d?mediaRoles=poster,video"
        )
        XCTAssertEqual(
            ProductUIGovernedMedia.progressPath(
                moduleId: productId, type: "chapter", recordId: "c1", bindingId: "b/1"
            ),
            "/v1/modules/\(productId)/records/chapter/c1/media/b%2F1/progress"
        )
        for type in ["../chapter", "Chapter", "chapter/note", ""] {
            XCTAssertNil(ProductUIGovernedMedia.detailPath(
                moduleId: productId, type: type, recordId: "c1"
            ), type)
            XCTAssertNil(ProductUIGovernedMedia.recordListPath(
                moduleId: productId, type: type, state: "active", binding: nil,
                routeParams: [:], search: "", sortPicker: "updatedAt"
            ), type)
        }
    }

    private func makeRuntime(_ document: ProductUIDocument, path: String) -> ProductUIRuntime {
        ProductUIRuntime(
            document: document,
            session: ModuleSession(
                manifest: ModuleManifest(
                    id: productId, name: productId, version: "1.0.0", runtime: "declarative",
                    entry: "product-ui", permissions: [], minHostVersion: ">=1.0.0",
                    minBridgeVersion: "0.1.0", collections: ["story", "chapter"]
                ),
                environment: ModuleEnvironment(
                    colorScheme: "light", oled: false, reduceMotion: false, textScale: 1
                )
            ),
            initialPath: path
        )
    }

    /// Continue watching beside all stories: one type, one state, two
    /// loads, two caches, two answers — and the shared list is neither.
    func testGovernedShelvesLoadAndCachePerBinding() throws {
        let view: [String: Any] = [
            "id": "home", "kind": "collection",
            "bindings": [
                ["id": "watching", "source": "record.query", "recordType": "story",
                 "query": ["continueWatching": true, "mediaRoles": ["poster", "video"]]],
                ["id": "stories", "source": "record.query", "recordType": "story",
                 "query": ["mediaRoles": ["poster"], "filters": ["state": "published"]]],
            ],
            "root": ["type": "section", "children": [
                ["type": "recordList", "binding": "watching",
                 "children": [posterNode(["binding": "watching"])]],
                ["type": "recordList", "binding": "stories", "children": [posterNode()]],
            ]],
        ]
        let runtime = makeRuntime(try document(views: [view]), path: "/")
        let bindings = try XCTUnwrap(runtime.currentView?["bindings"]?.array)
        let keys = try bindings.map { try XCTUnwrap(runtime.governedCacheKey(for: $0)) }
        XCTAssertEqual(Set(keys).count, 2)
        XCTAssertNotEqual(
            ProductUIGovernedMedia.governedCacheKey(
                binding: bindings[0], viewId: "home", route: "/other"
            ),
            keys[0]
        )
        // A legacy binding and a referenced picker type keep their shared
        // loads beside the governed ones.
        let legacy = try json(
            #"{"id":"plain","source":"record.query","recordType":"story","query":{"limit":20}}"#
        )
        let loads = ProductUIGovernedMedia.queryLoads(
            bindings: bindings + [legacy], referencedTypes: ["story", "folder"],
            viewId: "home", route: "/"
        )
        XCTAssertEqual(loads.map(\.key), keys + ["story|active", "folder|active"])
        XCTAssertEqual(loads.map { $0.binding?["id"]?.string }, ["watching", "stories", "plain", nil])
        let paths = loads.prefix(2).map {
            ProductUIGovernedMedia.recordListPath(
                moduleId: productId, type: $0.type, state: $0.state, binding: $0.binding,
                routeParams: [:], search: "", sortPicker: "updatedAt"
            )
        }
        XCTAssertTrue(paths[0]?.contains("continueWatching=true") == true)
        XCTAssertFalse(paths[0]?.contains("sort=") == true)
        XCTAssertTrue(paths[1]?.contains("filter.state=") == true)

        runtime.serverRecords[keys[0]] = [
            ProductUIRecord(id: "w", revision: 1, data: ["title": .string("Watching")], deleted: false)
        ]
        runtime.serverRecords[keys[1]] = [
            ProductUIRecord(id: "s", revision: 1, data: ["title": .string("Story")], deleted: false)
        ]
        runtime.serverRecords["story|active"] = [
            ProductUIRecord(id: "wrong", revision: 1, data: [:], deleted: false)
        ]
        runtime.refresh()
        XCTAssertEqual(runtime.records["watching"]?.map(\.id), ["w"])
        XCTAssertEqual(runtime.records["stories"]?.map(\.id), ["s"])
    }

    func testGovernedDetailKeepsItsOwnAnswer() throws {
        var view = chapterView()
        view["bindings"] = [
            ["id": "chapter", "source": "record.detail", "recordType": "chapter",
             "recordIdParam": "chapterId", "query": ["mediaRoles": ["poster", "video"]]],
            ["id": "chapters", "source": "record.query", "recordType": "chapter",
             "query": ["mediaRoles": ["poster"], "sort": "episode", "direction": "asc"]],
        ]
        let runtime = makeRuntime(try document(views: [homeView(), view]), path: "/chapter/c1")
        let bindings = try XCTUnwrap(runtime.currentView?["bindings"]?.array)
        let keys = try bindings.map { try XCTUnwrap(runtime.governedCacheKey(for: $0)) }
        XCTAssertEqual(Set(keys).count, 2)
        runtime.serverRecords[keys[0]] = [
            ProductUIRecord(id: "c1", revision: 1, data: ["title": .string("Detail")], deleted: false)
        ]
        runtime.serverRecords[keys[1]] = [
            ProductUIRecord(id: "c2", revision: 1, data: ["title": .string("Shelf")], deleted: false)
        ]
        runtime.serverRecords["chapter|active"] = [
            ProductUIRecord(id: "c1", revision: 1, data: ["title": .string("Wrong")], deleted: false)
        ]
        runtime.refresh()
        XCTAssertEqual(runtime.selected["chapter"]?.value("title"), "Detail")
        XCTAssertEqual(runtime.records["chapters"]?.map(\.id), ["c2"])
    }

    func testTemplateBindingMustBeTheNodesOwn() {
        var view = homeView(children: [posterNode(["binding": "watching"])])
        view["bindings"] = [
            ["id": "stories", "source": "record.query", "recordType": "story",
             "query": ["mediaRoles": ["poster"]]],
            ["id": "watching", "source": "record.query", "recordType": "story",
             "query": ["mediaRoles": ["poster"]]],
        ]
        assertRefused { try document(views: [view]) }
        // A duplicated governed id is ambiguous even with no node on it.
        var duplicated = homeView()
        duplicated["bindings"] = [
            ["id": "stories", "source": "record.query", "recordType": "story",
             "query": ["mediaRoles": ["poster"]]],
            ["id": "stories", "source": "record.query", "recordType": "story",
             "query": ["mediaRoles": ["cover"]]],
        ]
        assertRefused { try document(views: [duplicated]) }

        let row = ProductUIRecord(id: "r", revision: 1, data: [:], deleted: false)
        let selected = ProductUIRecord(id: "s", revision: 1, data: [:], deleted: false)
        XCTAssertEqual(
            ProductUIGovernedMedia.resolvedRecord(
                binding: "stories", row: row, rowBinding: "stories", selected: selected
            )?.id,
            "r"
        )
        XCTAssertNil(ProductUIGovernedMedia.resolvedRecord(
            binding: "stories", row: row, rowBinding: "watching", selected: selected
        ))
        XCTAssertNil(ProductUIGovernedMedia.resolvedRecord(
            binding: "stories", row: row, rowBinding: nil, selected: selected
        ))
        XCTAssertEqual(
            ProductUIGovernedMedia.resolvedRecord(
                binding: "stories", row: nil, rowBinding: nil, selected: selected
            )?.id,
            "s"
        )
    }

    /// The dock/PiP/source identity decision: the exact account and epoch
    /// survive, everything else closes, and URL playback is not governed.
    func testPlaybackIdentityIsBoundToAccountEpoch() {
        let mine = GreenfieldClient.AccountBinding(accountID: "acct-a", epoch: 3)
        let identity = AuthenticatedMediaPlaybackIdentity(assetId: assetId, account: mine)
        XCTAssertNotEqual(
            identity.sourceKey,
            AuthenticatedMediaPlaybackIdentity(
                assetId: assetId,
                account: GreenfieldClient.AccountBinding(accountID: "acct-a", epoch: 4)
            ).sourceKey
        )
        XCTAssertNotEqual(
            identity.sourceKey,
            AuthenticatedMediaPlaybackIdentity(
                assetId: assetId,
                account: GreenfieldClient.AccountBinding(accountID: "acct-b", epoch: 3)
            ).sourceKey
        )
        XCTAssertTrue(identity.survives(mine))
        XCTAssertFalse(AuthenticatedMediaPlaybackIdentity.shouldClose(identity, current: mine))
        XCTAssertTrue(AuthenticatedMediaPlaybackIdentity.shouldClose(identity, current: nil))
        XCTAssertTrue(AuthenticatedMediaPlaybackIdentity.shouldClose(
            identity,
            current: GreenfieldClient.AccountBinding(accountID: "acct-a", epoch: 4)
        ))
        XCTAssertTrue(AuthenticatedMediaPlaybackIdentity.shouldClose(
            identity,
            current: GreenfieldClient.AccountBinding(accountID: "acct-b", epoch: 3)
        ))
        XCTAssertFalse(AuthenticatedMediaPlaybackIdentity.shouldClose(nil, current: nil))
    }

    // MARK: - DTO and role resolution

    func testMediaDTODropsAnythingUnusable() throws {
        let item = try json(#"""
        {"recordId":"r1","revision":2,"data":{"title":"One"},"media":[
          {"bindingId":"b2","assetId":"\#(otherAssetId)","role":"video","order":2,"kind":"video",
           "contentType":"video/mp4","size":123,"width":1080,"height":1920,"durationSeconds":94.5,
           "hasThumbnail":true,"hasPreview":true,
           "progress":{"positionSeconds":31.2,"completed":false,"updatedAt":"2026-12-15T00:00:00Z"}},
          {"bindingId":"b1","assetId":"\#(assetId)","role":"video","order":1,"kind":"image"},
          {"bindingId":"b3","assetId":"https://example.invalid/v.mp4","role":"video","order":0,"kind":"video"},
          {"bindingId":"../b4","assetId":"\#(assetId)","role":"video","order":0,"kind":"video"}]}
        """#)
        let records = ProductUIRuntime.records(from: .object(["items": .array([item])]))
        let media = try XCTUnwrap(records.first?.media)
        XCTAssertEqual(media.map(\.bindingId), ["b2", "b1"])
        // The right kind at the lowest order, never the wrong asset.
        XCTAssertEqual(
            ProductUIGovernedMedia.resolve(role: "video", kind: "video", in: media)?.bindingId, "b2"
        )
        XCTAssertNil(ProductUIGovernedMedia.resolve(role: "poster", kind: "image", in: media))
        XCTAssertEqual(media.first?.progress?.positionSeconds, 31.2)
        XCTAssertEqual(media.first?.durationSeconds, 94.5)
    }

    // MARK: - Progress

    func testProgressCoalescing() {
        var coalescer = ProductUIGovernedMedia.ProgressCoalescer()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(coalescer.shouldSend(position: 4, completed: false, event: .tick, now: start))
        XCTAssertTrue(coalescer.shouldSend(position: 12, completed: false, event: .tick, now: start))
        XCTAssertFalse(coalescer.shouldSend(
            position: 18, completed: false, event: .tick, now: start.addingTimeInterval(6)
        ))
        XCTAssertTrue(coalescer.shouldSend(
            position: 23, completed: false, event: .tick, now: start.addingTimeInterval(11)
        ))
        // Pause and seek end report at once; the same answer twice does not.
        XCTAssertTrue(coalescer.shouldSend(
            position: 24, completed: false, event: .pause, now: start.addingTimeInterval(12)
        ))
        XCTAssertFalse(coalescer.shouldSend(
            position: 24.2, completed: false, event: .disappear, now: start.addingTimeInterval(13)
        ))
        XCTAssertTrue(coalescer.shouldSend(
            position: 80, completed: false, event: .seekEnd, now: start.addingTimeInterval(14)
        ))
        XCTAssertTrue(coalescer.shouldSend(
            position: 80, completed: true, event: .ended, now: start.addingTimeInterval(15)
        ))
        XCTAssertEqual(ProductUIGovernedMedia.boundedPosition(-3, duration: 90), 0)
        XCTAssertEqual(ProductUIGovernedMedia.boundedPosition(400, duration: 90), 95)
        XCTAssertEqual(ProductUIGovernedMedia.boundedPosition(400, duration: nil), 400)
    }

    // MARK: - The authenticated source's pure decisions

    func testContentRangeAnswersAreStrict() {
        let parsed = GreenfieldClient.parseContentRange("bytes 0-2047/1048576")
        XCTAssertEqual(parsed?.start, 0)
        XCTAssertEqual(parsed?.end, 2_047)
        XCTAssertEqual(parsed?.total, 1_048_576)
        XCTAssertNil(GreenfieldClient.parseContentRange("bytes 0-2047/2047"))
        XCTAssertNil(GreenfieldClient.parseContentRange("bytes */1048576"))
        XCTAssertNil(GreenfieldClient.parseContentRange("items 0-1/2"))
        XCTAssertNil(GreenfieldClient.parseContentRange(nil))
        XCTAssertEqual(GreenfieldClient.parseContentRange("bytes 5-9/*")?.total, nil)
    }

    func testLoaderURLNamesOnlyTheAsset() throws {
        let url = try XCTUnwrap(URL(string: "modula-governed-media://attachment/\(assetId)"))
        XCTAssertTrue(AuthenticatedMediaAssetSource.names(url, assetId: assetId))
        for text in [
            "https://api.example.invalid/v1/attachments/\(assetId)/content",
            "modula-governed-media://attachment/\(otherAssetId)",
            "modula-governed-media://attachment/\(assetId)?token=secret",
            "modula-governed-media://user@attachment/\(assetId)",
        ] {
            XCTAssertFalse(
                AuthenticatedMediaAssetSource.names(try XCTUnwrap(URL(string: text)), assetId: assetId),
                text
            )
        }
        XCTAssertNotNil(AuthenticatedMediaAssetSource.typeIdentifier(forMIMEType: "video/mp4"))
        XCTAssertNotNil(AuthenticatedMediaAssetSource.typeIdentifier(forMIMEType: "video/quicktime"))
        XCTAssertNil(AuthenticatedMediaAssetSource.typeIdentifier(forMIMEType: "video/webm"))
        XCTAssertNil(AuthenticatedMediaAssetSource.typeIdentifier(forMIMEType: "text/html"))
    }
}
