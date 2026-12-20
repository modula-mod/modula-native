import XCTest
@testable import Modula

/// Governed `function.invoke` v1 on device: the exact contract the server
/// validator accepts (server PR #499), re-validated fail-closed per action
/// so an already-installed legacy package keeps rendering with its button
/// disabled, and only a `completed` answer ever applies the one declared
/// outcome.
@MainActor
final class ProductUIFunctionInvokeTests: XCTestCase {
    private let productId = "digital.modula.vault-notes"

    // MARK: - Fixtures

    private func binding(_ target: String, _ source: [String: Any], required: Bool? = nil) -> [String: Any] {
        var entry: [String: Any] = ["target": target, "source": source]
        if let required { entry["required"] = required }
        return entry
    }

    private func invoke(_ overrides: [String: Any] = [:], removing: [String] = []) -> [String: Any] {
        var value: [String: Any] = [
            "contractVersion": "1",
            "functionId": "digital.modula.vault-notes.function.note.create-daily",
            "functionVersion": "1.0.0",
            "inputBindings": [
                binding("date", ["kind": "localDate"]),
                binding("idempotencyKey", ["kind": "idempotencyKey"]),
            ],
            "onSuccess": ["kind": "refresh", "message": "Daily note ready"],
        ]
        for (key, override) in overrides { value[key] = override }
        for key in removing { value[key] = nil }
        return value
    }

    private func action(
        id: String = "openDailyNote", invoke: [String: Any]? = nil,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var value: [String: Any] = [
            "id": id, "family": "function.invoke", "label": "Today's note",
            "functionInvoke": invoke ?? self.invoke(),
        ]
        for (key, override) in extra { value[key] = override }
        return value
    }

    private func document(_ actions: [[String: Any]]) throws -> ProductUIDocument {
        func field(_ id: String, _ type: String, recordType: String? = nil) -> [String: Any] {
            var definition: [String: Any] = ["id": id, "type": type, "label": id]
            if let recordType { definition["recordType"] = recordType }
            return ["type": "field", "field": definition]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "schema": "modula.frontend.1.0", "frontendSchemaVersion": "1.0.0",
            "productId": productId, "releaseVersion": "2.1.0", "entry": "home",
            "accessibility": ["declaration": "host-baseline-with-product-semantics",
                              "screenReader": true, "scalableText": true,
                              "keyboardNavigation": true, "reduceMotion": true],
            "routes": [["path": "/", "viewId": "home"],
                       ["path": "/note/:noteId", "viewId": "detail"],
                       ["path": "/folder/:folderId/note/:noteId", "viewId": "detail"]],
            "views": [
                ["id": "home", "kind": "form",
                 "root": ["type": "section", "children": [
                     field("title", "text"), field("count", "number"),
                     field("pinned", "boolean"), field("document", "richText"),
                     field("tags", "tags"), field("folder", "recordReference", recordType: "folder"),
                 ]]],
                ["id": "detail", "kind": "detail",
                 "bindings": [["id": "note", "source": "record.detail",
                               "recordType": "note", "recordIdParam": "noteId"]],
                 "root": ["type": "section", "children": [["type": "text", "text": "Note"]]]],
            ],
            "actions": actions,
        ] as [String: Any])
        return try ProductUIDocument.parse(data: data, productId: productId, version: "2.1.0")
    }

    private func runtime(_ document: ProductUIDocument, route: String = "/") -> ProductUIRuntime {
        let session = ModuleSession(
            manifest: ModuleManifest(
                id: productId, name: productId, version: "2.1.0", runtime: "declarative",
                entry: "product-ui", permissions: [], minHostVersion: ">=1.0.0",
                minBridgeVersion: "0.1.0", collections: ["note"]),
            environment: ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1))
        return ProductUIRuntime(document: document, session: session, initialPath: route)
    }

    // MARK: - Parsing

    func testValidDailyNoteActionParsesExactly() throws {
        let parsed = try document([action(extra: ["icon": "system.calendar", "confirm": true])])
        let invoke = try XCTUnwrap(parsed.functionInvokes["openDailyNote"])
        XCTAssertEqual(invoke.functionId, "digital.modula.vault-notes.function.note.create-daily")
        XCTAssertEqual(invoke.functionVersion, "1.0.0")
        XCTAssertEqual(invoke.inputBindings.map(\.target), ["date", "idempotencyKey"])
        XCTAssertEqual(invoke.onSuccess, .refresh(message: "Daily note ready"))
        XCTAssertTrue(runtime(parsed).isActionAvailable("openDailyNote"))
    }

    func testLocalIdEmptyBindingsLiteralNullAndRouteOpenParse() throws {
        let parsed = try document([
            action(id: "plain", invoke: invoke([
                "functionId": "ping", "inputBindings": [[String: Any]](),
                "onSuccess": ["kind": "stay"],
            ])),
            action(id: "open", invoke: invoke([
                "functionVersion": "1.0.0+build.5",
                "inputBindings": [
                    binding("templateId", ["kind": "literal", "value": NSNull()]),
                    binding("title", ["kind": "formField", "fieldId": "title"], required: false),
                    binding("folderId", ["kind": "routeParam", "name": "folderId"], required: false),
                ],
                "onSuccess": ["kind": "route.open", "route": "/note/:noteId",
                              "routeParams": [["name": "noteId",
                                               "source": ["kind": "outputField", "field": "id"]]]],
            ])),
        ])
        XCTAssertEqual(Set(parsed.functionInvokes.keys), ["plain", "open"])
    }

    /// An already-installed legacy package keeps parsing and rendering; its
    /// button is simply disabled, and a programmatic call sends nothing.
    func testLegacyFlatActionIsDisabledNotAnErrorScreen() throws {
        let legacy: [String: Any] = [
            "id": "daily", "family": "function.invoke", "label": "Daily",
            "functionId": "digital.modula.vault-notes.function.note.create-daily",
            "input": ["defaults": ["title": "Today"]],
        ]
        let parsed = try document([legacy])
        XCTAssertTrue(parsed.functionInvokes.isEmpty)
        let runtime = self.runtime(parsed)
        XCTAssertFalse(runtime.isActionAvailable("daily"))
        runtime.perform(actionId: "daily")
        XCTAssertNil(runtime.pendingFunctionInvoke)
        XCTAssertFalse(runtime.functionInvokeInProgress)
        XCTAssertNotEqual(runtime.viewState, "error")
    }

    func testEveryContractViolationDisablesOnlyThatAction() throws {
        func bindings(_ entries: [[String: Any]]) -> [String: Any] { invoke(["inputBindings": entries]) }
        func success(_ value: [String: Any]) -> [String: Any] { invoke(["onSuccess": value]) }
        let rejected: [(String, [String: Any])] = [
            ("numeric contract version", action(invoke: invoke(["contractVersion": 1]))),
            ("contract version 2", action(invoke: invoke(["contractVersion": "2"]))),
            ("extra invoke key", action(invoke: invoke(["mutating": true]))),
            ("missing bindings", action(invoke: invoke(removing: ["inputBindings"]))),
            ("missing onSuccess", action(invoke: invoke(removing: ["onSuccess"]))),
            ("other product", action(invoke: invoke(["functionId": "digital.modula.tasks.function.note.create"]))),
            ("uppercase id", action(invoke: invoke(["functionId": "CreateDaily"]))),
            ("one-letter segment", action(invoke: invoke(["functionId": "digital.modula.vault-notes.function.a"]))),
            ("empty segment", action(invoke: invoke(["functionId": "digital.modula.vault-notes.function.note..create"]))),
            ("id too long", action(invoke: invoke(["functionId": String(repeating: "a", count: 201)]))),
            ("latest", action(invoke: invoke(["functionVersion": "latest"]))),
            ("range", action(invoke: invoke(["functionVersion": "^1.0.0"]))),
            ("partial semver", action(invoke: invoke(["functionVersion": "1.0"]))),
            ("semver with newline", action(invoke: invoke(["functionVersion": "1.0.0\n"]))),
            ("25 bindings", action(invoke: bindings((0..<25).map { binding("t\($0)", ["kind": "localDate"]) }))),
            ("duplicate target", action(invoke: bindings([
                binding("date", ["kind": "localDate"]), binding("date", ["kind": "localDate"])]))),
            ("dotted target", action(invoke: bindings([binding("a.b", ["kind": "localDate"])]))),
            ("constructor target", action(invoke: bindings([binding("constructor", ["kind": "localDate"])]))),
            ("prototype target", action(invoke: bindings([binding("prototype", ["kind": "localDate"])]))),
            ("optional literal", action(invoke: bindings([
                binding("x", ["kind": "literal", "value": 1], required: false)]))),
            ("optional local date", action(invoke: bindings([
                binding("x", ["kind": "localDate"], required: false)]))),
            ("unknown field", action(invoke: bindings([
                binding("x", ["kind": "formField", "fieldId": "nope"])]))),
            ("unknown route param", action(invoke: bindings([
                binding("x", ["kind": "routeParam", "name": "nope"])]))),
            ("literal object", action(invoke: bindings([
                binding("x", ["kind": "literal", "value": ["a": 1]])]))),
            ("literal array", action(invoke: bindings([
                binding("x", ["kind": "literal", "value": [1]])]))),
            ("literal too long", action(invoke: bindings([
                binding("x", ["kind": "literal", "value": String(repeating: "x", count: 501)])]))),
            ("source extra key", action(invoke: bindings([
                binding("x", ["kind": "localDate", "format": "yyyy"])]))),
            ("unknown source", action(invoke: bindings([binding("x", ["kind": "settings"])]))),
            ("binding extra key", action(invoke: bindings([
                ["target": "x", "source": ["kind": "localDate"], "default": "today"]]))),
            ("required not a bool", action(invoke: bindings([
                ["target": "x", "source": ["kind": "recordId"], "required": "no"]]))),
            ("legacy flat key beside v1", action(extra: ["functionId": "ping"])),
            ("smuggled capability", action(extra: ["capability": "ai.generate@1"])),
            ("smuggled route", action(extra: ["route": "/note/:noteId"])),
            ("icon url", action(extra: ["icon": "https://example.com/i.png"])),
            ("icon too long", action(extra: ["icon": String(repeating: "i", count: 81)])),
            ("confirm not a bool", action(extra: ["confirm": "yes"])),
            ("unknown success", action(invoke: success(["kind": "reload"]))),
            ("message too long", action(invoke: success([
                "kind": "stay", "message": String(repeating: "m", count: 121)]))),
            ("message control character", action(invoke: success([
                "kind": "stay", "message": "bad\u{0001}message"]))),
            ("refresh with a route", action(invoke: success(["kind": "refresh", "route": "/"]))),
            ("undeclared route", action(invoke: success([
                "kind": "route.open", "route": "/elsewhere", "routeParams": [[String: Any]]()]))),
            ("route params omitted", action(invoke: success([
                "kind": "route.open", "route": "/"]))),
            ("missing route param", action(invoke: success([
                "kind": "route.open", "route": "/note/:noteId", "routeParams": [[String: Any]]()]))),
            ("extra route param", action(invoke: success([
                "kind": "route.open", "route": "/",
                "routeParams": [["name": "noteId", "source": ["kind": "recordId"]]]]))),
            ("duplicated route param", action(invoke: success([
                "kind": "route.open", "route": "/folder/:folderId/note/:noteId",
                "routeParams": [["name": "noteId", "source": ["kind": "recordId"]],
                                ["name": "noteId", "source": ["kind": "recordId"]]]]))),
            ("output path", action(invoke: success([
                "kind": "route.open", "route": "/note/:noteId",
                "routeParams": [["name": "noteId",
                                 "source": ["kind": "outputField", "field": "note.id"]]]]))),
            ("success route param unknown", action(invoke: success([
                "kind": "route.open", "route": "/note/:noteId",
                "routeParams": [["name": "noteId",
                                 "source": ["kind": "routeParam", "name": "nope"]]]]))),
        ]
        for (name, candidate) in rejected {
            let parsed = try document([candidate, action(id: "stillFine")])
            XCTAssertNil(parsed.functionInvokes["openDailyNote"], name)
            XCTAssertNotNil(parsed.functionInvokes["stillFine"], name)
        }
        // One id declared twice is ambiguous, however valid both are.
        XCTAssertTrue(try document([action(), action()]).functionInvokes.isEmpty)
    }

    // MARK: - Input assembly

    private func assembled(
        _ invoke: ProductUIFunctionInvoke, drafts: [String: String] = [:],
        recordId: String? = nil, routeParams: [String: String] = [:]
    ) -> Result<[String: JSONValue], ProductUIFunctionInvokeContract.AssemblyFailure> {
        ProductUIFunctionInvokeContract.assembleInput(
            invoke, moduleId: productId, drafts: drafts, recordId: recordId,
            routeParams: routeParams, mutationId: "mutation-1", localDate: "2026-12-15")
    }

    func testInputComesOnlyFromTheDeclaredBindings() throws {
        let parsed = try document([action(invoke: invoke(["inputBindings": [
            binding("date", ["kind": "localDate"]),
            binding("idempotencyKey", ["kind": "idempotencyKey"]),
            binding("title", ["kind": "formField", "fieldId": "title"]),
            binding("count", ["kind": "formField", "fieldId": "count"]),
            binding("pinned", ["kind": "formField", "fieldId": "pinned"]),
            binding("document", ["kind": "formField", "fieldId": "document"]),
            binding("tags", ["kind": "formField", "fieldId": "tags"]),
            binding("folder", ["kind": "formField", "fieldId": "folder"]),
            binding("noteId", ["kind": "recordId"]),
            binding("folderId", ["kind": "routeParam", "name": "folderId"]),
            binding("templateId", ["kind": "literal", "value": NSNull()]),
            binding("limit", ["kind": "literal", "value": 3]),
        ]]))])
        let invoke = try XCTUnwrap(parsed.functionInvokes["openDailyNote"])
        let input = try assembled(
            invoke,
            drafts: ["title": " Today ", "count": "2.5", "pinned": "true",
                     "document": "Hello", "tags": "a, b", "folder": "f1",
                     "unbound": "never sent"],
            recordId: "n1", routeParams: ["folderId": "f9", "noteId": "n1"]).get()
        XCTAssertEqual(input["date"], .string("2026-12-15"))
        XCTAssertEqual(input["idempotencyKey"], .string("mutation-1"))
        XCTAssertEqual(input["title"], .string(" Today "))
        XCTAssertEqual(input["count"], .number(2.5))
        XCTAssertEqual(input["pinned"], .bool(true))
        XCTAssertEqual(input["document"]?["schemaVersion"], .string("1.0.0"))
        XCTAssertEqual(input["tags"], .array([.string("a"), .string("b")]))
        XCTAssertEqual(input["folder"]?["record"]?["recordId"], .string("f1"))
        XCTAssertEqual(input["folder"]?["record"]?["moduleId"], .string(productId))
        XCTAssertEqual(input["noteId"], .string("n1"))
        XCTAssertEqual(input["folderId"], .string("f9"))
        XCTAssertEqual(input["templateId"], .null)
        XCTAssertEqual(input["limit"], .number(3))
        XCTAssertNil(input["unbound"])
        XCTAssertEqual(input.count, 12)
    }

    func testAbsentRequiredStopsTheCallAndAbsentOptionalIsOmitted() throws {
        let parsed = try document([
            action(id: "required", invoke: invoke(["inputBindings": [
                binding("noteId", ["kind": "recordId"])]])),
            action(id: "optional", invoke: invoke(["inputBindings": [
                binding("noteId", ["kind": "recordId"], required: false),
                binding("title", ["kind": "formField", "fieldId": "title"], required: false),
                binding("folderId", ["kind": "routeParam", "name": "folderId"], required: false),
            ]])),
            action(id: "typed", invoke: invoke(["inputBindings": [
                binding("count", ["kind": "formField", "fieldId": "count"], required: false)]])),
        ])
        let required = try XCTUnwrap(parsed.functionInvokes["required"])
        XCTAssertThrowsError(try assembled(required).get())
        XCTAssertThrowsError(try assembled(required, recordId: "").get())
        let optional = try XCTUnwrap(parsed.functionInvokes["optional"])
        XCTAssertEqual(try assembled(optional, drafts: ["title": ""]).get(), [:])
        // Present but not what the field declares stops the call too, even
        // when the binding is optional: dropping it would be a quiet lie.
        let typed = try XCTUnwrap(parsed.functionInvokes["typed"])
        XCTAssertThrowsError(try assembled(typed, drafts: ["count": "many"]).get())
    }

    func testLocalDateIsTheDeviceCalendarDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let late = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 14, hour: 23, minute: 30)))
        XCTAssertEqual(ProductUIFunctionInvokeContract.localDate(
            late, timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 14 * 3600))), "2026-12-15")
        XCTAssertEqual(ProductUIFunctionInvokeContract.localDate(
            late, timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: -12 * 3600))), "2026-12-14")
    }

    // MARK: - Endpoint, response and success navigation

    func testPathEncodesSegmentsAndBodyIsExactlyInputAndMutationId() throws {
        let parsed = try document([action(invoke: invoke(["functionVersion": "1.0.0+build.5"]))])
        let invoke = try XCTUnwrap(parsed.functionInvokes["openDailyNote"])
        XCTAssertEqual(
            ProductUIFunctionInvokeContract.path(moduleId: productId, invoke: invoke),
            "/v1/modules/digital.modula.vault-notes/functions/digital.modula.vault-notes.function.note.create-daily/1.0.0%2Bbuild.5/invoke")
        XCTAssertNil(ProductUIFunctionInvokeContract.path(moduleId: "../etc", invoke: invoke))
        let request = ProductUIFunctionInvokeRequest(
            actionId: "openDailyNote", invoke: invoke, mutationId: "m1",
            input: ["date": .string("2026-12-15")], recordId: nil, routeParams: [:])
        XCTAssertEqual(request.body, .object([
            "input": .object(["date": .string("2026-12-15")]), "mutationId": .string("m1")]))
    }

    func testOnlyCompletedAppliesSuccess() {
        XCTAssertEqual(
            ProductUIFunctionInvokeContract.outcome(of: .object([
                "status": .string("completed"), "idempotent": .bool(true),
                "output": .object(["id": .string("n1")])])),
            .completed(.object(["id": .string("n1")])))
        XCTAssertEqual(
            ProductUIFunctionInvokeContract.outcome(of: .object([
                "status": .string("completed"), "output": .null])),
            .completed(.null))
        for data in [
            JSONValue.object(["status": .string("dispatched"), "invocationId": .string("i1"),
                              "executorId": .string("e1")]),
            .object(["status": .string("completed")]),
            .object(["status": .string("running"), "output": .object([:])]),
            .object([:]),
        ] {
            guard case .failed = ProductUIFunctionInvokeContract.outcome(of: data) else {
                return XCTFail("expected a failure for \(data)")
            }
        }
    }

    func testRefusalsSayWhichGateSaidNo() {
        let cases: [(APIError, String)] = [
            (.rejected(404, "FUNCTION_NOT_AVAILABLE"), "does not provide"),
            (.rejected(404, "NOT_FOUND"), "not installed"),
            (.rejected(403, "INSTALLATION_DISABLED"), "turned off"),
            (.rejected(403, "UNTRUSTED_RELEASE"), "not trusted"),
            (.rejected(403, "PERMISSION_REVIEW_REQUIRED"), "Review this module's permissions first"),
            (.rejected(403, "MODULE_PERMISSION_DENIED"), "does not have permission"),
            (.rejected(403, "CAPABILITY_DISABLED"), "not available right now"),
            (.rejected(503, "CAPABILITY_UNAVAILABLE"), "not available right now"),
            (.rejected(400, "VALIDATION_FAILED"), "could not accept"),
            (.rejected(409, "MUTATION_REUSE_CONFLICT"), "already used"),
            (.rejected(409, "CONFLICT"), "still running"),
            (.rejected(429, "RATE_LIMITED"), "Too many"),
            (.rejected(413, "PAYLOAD_TOO_LARGE"), "too large"),
            (.rejected(403, "FORBIDDEN"), "not allowed for this account"),
        ]
        for (error, fragment) in cases {
            XCTAssertTrue(
                ProductUIFunctionInvokeContract.failureMessage(for: error).contains(fragment),
                "\(error)")
        }
    }

    func testSuccessRouteFailsClosedOnAnythingButABoundedScalar() {
        let params = [ProductUIFunctionInvoke.RouteParam(name: "noteId", source: .outputField("id"))]
        func path(_ output: JSONValue) -> String? {
            ProductUIFunctionInvokeContract.successPath(
                route: "/note/:noteId", params: params, output: output,
                recordId: "n0", routeParams: [:])
        }
        XCTAssertEqual(path(.object(["id": .string("n1")])), "/note/n1")
        // One segment, always: an id cannot grow a path of its own.
        XCTAssertEqual(path(.object(["id": .string("a/b?c#d")])), "/note/a%2Fb%3Fc%23d")
        XCTAssertEqual(path(.object(["id": .number(42)])), "/note/42")
        XCTAssertEqual(path(.object(["id": .number(1e20)])), "/note/100000000000000000000")
        for output in [
            JSONValue.object([:]), .object(["id": .null]), .object(["id": .bool(true)]),
            .object(["id": .string("")]), .object(["id": .array([.string("n1")])]),
            .object(["id": .object(["value": .string("n1")])]),
            .object(["id": .string(String(repeating: "n", count: 201))]),
            .string("n1"), .null,
        ] {
            XCTAssertNil(path(output), "\(output)")
        }
        XCTAssertEqual(ProductUIFunctionInvokeContract.successPath(
            route: "/folder/:folderId/note/:noteId",
            params: [.init(name: "folderId", source: .routeParam("folderId")),
                     .init(name: "noteId", source: .recordId)],
            output: .object([:]), recordId: "n1", routeParams: ["folderId": "f1"]),
            "/folder/f1/note/n1")
        XCTAssertNil(ProductUIFunctionInvokeContract.successPath(
            route: "/note/:noteId",
            params: [.init(name: "noteId", source: .recordId)],
            output: .object([:]), recordId: nil, routeParams: [:]))
        XCTAssertEqual(ProductUIFunctionInvokeContract.plainNumber(1.5e-7), "0.00000015")
        XCTAssertEqual(ProductUIFunctionInvokeContract.plainNumber(-2.5), "-2.5")
    }

    // MARK: - Runtime attempts

    func testOneTapOneMutationIdAndNoDoubleSubmit() throws {
        let runtime = self.runtime(try document([action()]))
        runtime.online = true
        runtime.perform(actionId: "openDailyNote")
        let first = try XCTUnwrap(runtime.pendingFunctionInvoke)
        XCTAssertTrue(runtime.functionInvokeInProgress)
        XCTAssertFalse(runtime.isActionAvailable("openDailyNote"))
        // The in-input key is the body's mutation id, exactly.
        XCTAssertEqual(first.input["idempotencyKey"], .string(first.mutationId))
        XCTAssertNotNil(first.mutationId.range(
            of: "^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$", options: .regularExpression))
        runtime.perform(actionId: "openDailyNote")
        XCTAssertEqual(runtime.pendingFunctionInvoke, first)
        // The host finished: a new tap is a new attempt with a new id.
        runtime.pendingFunctionInvoke = nil
        runtime.functionInvokeInProgress = false
        runtime.perform(actionId: "openDailyNote")
        XCTAssertNotEqual(runtime.pendingFunctionInvoke?.mutationId, first.mutationId)
    }

    func testOfflineQueuesNothingAndDetailRecordIsTheRecordId() throws {
        let parsed = try document([action(invoke: invoke(["inputBindings": [
            binding("noteId", ["kind": "recordId"])]]))])
        let offline = runtime(parsed)
        offline.online = false
        offline.perform(actionId: "openDailyNote")
        XCTAssertNil(offline.pendingFunctionInvoke)
        XCTAssertTrue(offline.pendingMutations.isEmpty)
        XCTAssertEqual(offline.lastError, "Reconnect to run this. Nothing was queued.")

        let detail = runtime(parsed, route: "/note/n1")
        detail.online = true
        detail.perform(actionId: "openDailyNote")
        XCTAssertNil(detail.pendingFunctionInvoke)
        detail.selected["note"] = ProductUIRecord(id: "n1", revision: 1, data: [:], deleted: false)
        detail.perform(actionId: "openDailyNote")
        XCTAssertEqual(detail.pendingFunctionInvoke?.input["noteId"], .string("n1"))
        XCTAssertEqual(detail.pendingFunctionInvoke?.recordId, "n1")
    }

    /// Service, extension and module invokes have no host executor and stay
    /// gated; `capability.invoke` keeps its real broker path.
    func testOtherInvokeFamiliesStayGatedHonestly() throws {
        let parsed = try document([
            ["id": "svc", "family": "service.invoke", "label": "Send", "serviceId": "mail"],
            ["id": "ext", "family": "extension.invoke", "label": "Extend"],
            ["id": "mod", "family": "module.invoke", "label": "Other",
             "targetModuleId": "digital.modula.tasks", "targetActionId": "create"],
            ["id": "cap", "family": "capability.invoke", "label": "Canvas",
             "capability": "ui.canvas@1"],
        ])
        let runtime = self.runtime(parsed)
        runtime.online = false
        for id in ["svc", "ext", "mod"] {
            XCTAssertFalse(runtime.isActionAvailable(id), id)
            runtime.perform(actionId: id)
            XCTAssertNotNil(runtime.lastError, id)
        }
        XCTAssertTrue(runtime.pendingMutations.isEmpty)
        XCTAssertTrue(runtime.isActionAvailable("cap"))
        XCTAssertFalse(runtime.isActionAvailable("missing"))
        XCTAssertFalse(runtime.isActionAvailable(nil))
    }
}
