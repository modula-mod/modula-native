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
        guard case .valid(let parsed) = ProductUIGovernedMedia.queryExtension(
            of: binding, governedArtifact: true
        ) else { return XCTFail("extension refused") }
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
        func parse(_ text: String, governed: Bool = true) throws -> ProductUIGovernedMedia.QueryParse {
            ProductUIGovernedMedia.queryExtension(of: try json(text), governedArtifact: governed)
        }
        let invalid = [
            #"{"id":"a","source":"record.query","query":{"mediaRoles":["a","b","c","d","e"]}}"#,
            #"{"id":"a","source":"record.query","query":{"mediaRoles":["poster","poster"]}}"#,
            #"{"id":"a","source":"record.query","query":{"limit":101}}"#,
            #"{"id":"a","source":"record.query","query":{"limit":1.5}}"#,
            #"{"id":"a","source":"record.query","query":{"direction":"sideways"}}"#,
            #"{"id":"a","source":"record.query","query":{"sort":"episode.number"}}"#,
            #"{"id":"a","source":"record.query","query":{"continueWatching":"yes"}}"#,
            #"{"id":"a","source":"record.query","query":{"continueWatching":true}}"#,
            #"{"id":"a","source":"record.query","query":{"continueWatching":true,"mediaRoles":["video"],"sort":"episode"}}"#,
            #"{"id":"a","source":"record.detail","query":{"sort":"episode"}}"#,
            #"{"id":"a","source":"record.media","query":{"mediaRoles":["poster"]}}"#,
            #"{"id":"a","source":"record.query","query":{"mediaRoles":["poster"],"filters":{"story":{"routeParam":"id","fallback":"all"}}}}"#,
            #"{"id":"a","source":"record.query","query":{"mediaRoles":["poster"],"filters":{"a":1,"b":2,"c":3,"d":4,"e":5,"f":6,"g":7}}}"#,
        ]
        for text in invalid { XCTAssertEqual(try parse(text), .invalid, text) }
        // Legacy client-side filters are not an extension outside a
        // governed artifact, and a plain binding stays plain.
        XCTAssertEqual(
            try parse(#"{"id":"a","source":"record.query","query":{"filters":{"pinned":true}}}"#, governed: false),
            .none
        )
        XCTAssertEqual(try parse(#"{"id":"a","source":"record.query"}"#), .none)
        guard case .valid(let watching) = try parse(
            #"{"id":"a","source":"record.query","query":{"continueWatching":true,"mediaRoles":["poster","video"]}}"#
        ) else { return XCTFail("continue watching refused") }
        XCTAssertTrue(watching.continueWatching)
    }

    func testServerFilteredRecordsAreNotRefilteredOnDevice() throws {
        let record = ProductUIRecord(
            id: "1", revision: 1, data: ["state": .string("draft")], deleted: false
        )
        let governed = try json(
            #"{"id":"a","source":"record.query","query":{"mediaRoles":["poster"],"filters":{"state":"published"}}}"#
        )
        XCTAssertEqual(
            ProductUIRecords.visibleRecords([record], binding: governed, governedArtifact: true).count, 1
        )
        let legacy = try json(#"{"id":"a","source":"record.query","query":{"filters":{"state":"published"}}}"#)
        XCTAssertEqual(ProductUIRecords.visibleRecords([record], binding: legacy).count, 0)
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
