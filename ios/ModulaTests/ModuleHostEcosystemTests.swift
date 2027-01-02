import XCTest
@testable import Modula

@MainActor
final class ModuleHostEcosystemTests: XCTestCase {
    private var environment: ModuleEnvironment {
        ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)
    }

    func testParsesDeclarativeFrontendAndRejectsExecutableFields() throws {
        let document = try ProductUIDocument.parse(data: Self.frontend(title: "Basic"), productId: "digital.modula.basic", version: "0.1.0")
        XCTAssertEqual(document.entry, "home")
        XCTAssertEqual(document.sha256.count, 64)
        XCTAssertThrowsError(try ProductUIDocument.parse(data: Self.frontend(title: "X", extra: ["script": "alert(1)"]), productId: "digital.modula.basic", version: "0.1.0")) { error in
            XCTAssertEqual(error as? ProductUIDocument.ParseError, .forbiddenField("script"))
        }
    }

    func testProductUIDocumentParsesResourcesAndRuntimeResolvesThem() throws {
        let sha = String(repeating: "a", count: 64)
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.basic","releaseVersion":"0.1.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"Basic","root":{"type":"section","children":[{"type":"image","resource":"cover"}]}}],"actions":[],"resources":[{"id":"cover","path":"assets/cover.png","sha256":"\(sha)","alt":"Cover art"},{"id":"broken","path":"assets/broken.png"}]}
        """.data(using: .utf8)!
        let document = try ProductUIDocument.parse(data: json, productId: "digital.modula.basic", version: "0.1.0")
        // Only the fully declared resource survives parsing.
        XCTAssertEqual(document.resources.count, 1)
        XCTAssertEqual(document.resource(id: "cover")?.path, "assets/cover.png")
        XCTAssertEqual(document.resource(id: "cover")?.alt, "Cover art")
        XCTAssertNil(document.resource(id: "broken"))

        let session = ModuleSession(manifest: Self.manifest("digital.modula.basic", "0.1.0"), environment: environment)
        let runtime = ProductUIRuntime(document: document, session: session, initialPath: "/")
        let node = try JSONDecoder().decode(JSONValue.self, from: Data("{\"type\":\"image\",\"resource\":\"cover\"}".utf8))
        // No resolver (no verified package): nothing is served.
        XCTAssertNil(runtime.resourceImageData(for: node))
        runtime.resourceResolver = { resource in resource.id == "cover" ? Data([1, 2, 3]) : nil }
        XCTAssertEqual(runtime.resourceImageData(for: node), Data([1, 2, 3]))
        XCTAssertEqual(runtime.resourceAlt(for: node), "Cover art")
    }

    func testBindingRecordsOpenFilterExcludesCompleted() throws {
        let document = try ProductUIDocument.parse(data: Self.frontend(title: "Tasks", productId: "digital.modula.tasks"), productId: "digital.modula.tasks", version: "0.1.0")
        let session = ModuleSession(manifest: Self.manifest("digital.modula.tasks", "0.1.0"), environment: environment)
        let runtime = ProductUIRuntime(document: document, session: session, initialPath: "/")
        runtime.recordSource = { _, _ in
            [
                ProductUIRecord(id: "1", revision: 1, data: ["title": .string("Open"), "status": .string("open")], deleted: false),
                ProductUIRecord(id: "2", revision: 1, data: ["title": .string("Completed"), "status": .string("completed")], deleted: false),
            ]
        }
        runtime.refresh()
        runtime.filter = "open"
        XCTAssertEqual(runtime.bindingRecords("items").map(\.id), ["1"])
        runtime.filter = "done"
        XCTAssertEqual(runtime.bindingRecords("items").map(\.id), ["2"])
    }

    func testIdentityMismatchAndOversizedFrontendFailClosed() {
        XCTAssertThrowsError(try ProductUIDocument.parse(data: Self.frontend(title: "Basic"), productId: "other.module", version: "0.1.0"))
        let huge = Data(repeating: 0x61, count: ProductUIDocument.maxBytes + 1)
        XCTAssertThrowsError(try ProductUIDocument.parse(data: huge, productId: "digital.modula.basic", version: "0.1.0")) { error in
            XCTAssertEqual(error as? ProductUIDocument.ParseError, .oversized)
        }
    }

    func testCacheSlotsActivateAndRollbackWithoutTouchingPermissions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-cache-\(UUID().uuidString)", isDirectory: true)
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let account = "acct-1"
        let v1 = try controller.installLocalPackage(
            accountID: account, moduleId: "digital.modula.basic", version: "0.1.0", releaseId: "r1",
            frontend: Self.frontend(title: "Basic 0.1.0"), hostManifest: Self.manifest("digital.modula.basic", "0.1.0")
        )
        XCTAssertEqual(v1.version, "0.1.0")
        XCTAssertEqual(controller.store.index(accountID: account, moduleId: "digital.modula.basic").activeReleaseId, "r1")

        let v2bytes = Self.frontend(title: "Basic 0.1.1", version: "0.1.1")
        _ = try controller.installLocalPackage(
            accountID: account, moduleId: "digital.modula.basic", version: "0.1.1", releaseId: "r2",
            frontend: v2bytes, hostManifest: Self.manifest("digital.modula.basic", "0.1.1")
        )
        XCTAssertEqual(controller.active(accountID: account, moduleId: "digital.modula.basic")?.version, "0.1.1")
        XCTAssertEqual(controller.store.release(in: .previousGood, accountID: account, moduleId: "digital.modula.basic")?.version, "0.1.0")

        let restored = try controller.rollback(accountID: account, moduleId: "digital.modula.basic", reason: "health")
        XCTAssertEqual(restored?.version, "0.1.0")
        XCTAssertEqual(controller.lastRollbackReason, "health")
    }

    func testFailedActivationKeepsBothGoodSlots() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let account = "one"
        let id = "digital.modula.basic"
        func install(_ version: String, activate: Bool = true) throws {
            _ = try controller.installLocalPackage(
                accountID: account, moduleId: id, version: version, releaseId: version,
                frontend: Self.frontend(title: version, version: version),
                hostManifest: Self.manifest(id, version), activate: activate
            )
        }
        func checkSlots(_ active: String?, _ previous: String?) {
            XCTAssertEqual(controller.active(accountID: account, moduleId: id)?.releaseId, active)
            XCTAssertEqual(controller.store.release(in: .previousGood, accountID: account, moduleId: id)?.releaseId, previous)
            let index = controller.store.index(accountID: account, moduleId: id)
            XCTAssertEqual(index.activeReleaseId, active)
            XCTAssertEqual(index.previousGoodReleaseId, previous)
        }
        controller.failNextActivationHealth = true
        XCTAssertThrowsError(try install("0.1.0"))
        checkSlots(nil, nil)
        try install("0.1.0")
        try install("0.1.1")
        XCTAssertThrowsError(try controller.activate(accountID: account, moduleId: id))
        checkSlots("0.1.1", "0.1.0")
        controller.failNextActivationHealth = true
        XCTAssertThrowsError(try install("0.1.2"))
        checkSlots("0.1.1", "0.1.0")
        try install("0.1.2", activate: false)
        let staged = controller.store.slotURL(accountID: account, moduleId: id, slot: .staged)
        try Data("incomplete".utf8).write(to: staged.appendingPathComponent("release.json"))
        XCTAssertThrowsError(try controller.activate(accountID: account, moduleId: id))
        checkSlots("0.1.1", "0.1.0")
    }

    func testRepairKeepsVerifiedFallbackAndRefusesMismatchedMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let id = "digital.modula.basic"
        func install(_ version: String) throws {
            _ = try controller.installLocalPackage(
                accountID: "one", moduleId: id, version: version, releaseId: version,
                frontend: Self.frontend(title: version, version: version), hostManifest: Self.manifest(id, version))
        }
        try install("0.1.0")
        try install("0.1.1")
        let active = controller.store.slotURL(accountID: "one", moduleId: id, slot: .active)
        try Data("damaged".utf8).write(to: active.appendingPathComponent("frontend.manifest.json"))
        try install("0.1.2")
        XCTAssertEqual(controller.store.index(accountID: "one", moduleId: id).previousGoodReleaseId, "0.1.0")
        let previous = controller.store.slotURL(accountID: "one", moduleId: id, slot: .previousGood)
        let meta = previous.appendingPathComponent("release.json")
        let original = try Data(contentsOf: meta)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        record["moduleId"] = "digital.modula.other"
        try JSONSerialization.data(withJSONObject: record).write(to: meta)
        XCTAssertThrowsError(try controller.rollback(accountID: "one", moduleId: id, reason: "mismatch"))
        XCTAssertEqual(controller.active(accountID: "one", moduleId: id)?.releaseId, "0.1.2")
        try original.write(to: meta)
        XCTAssertEqual(try controller.rollback(accountID: "one", moduleId: id, reason: "restore")?.releaseId, "0.1.0")
    }

    func testRestoreRejectsDamagedPreviousAndPreservesCurrent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let id = "digital.modula.basic"
        for version in ["0.1.0", "0.1.1"] {
            _ = try controller.installLocalPackage(
                accountID: "one", moduleId: id, version: version, releaseId: version,
                frontend: Self.frontend(title: version, version: version), hostManifest: Self.manifest(id, version))
            if version == "0.1.0" {
                XCTAssertNil(try controller.rollback(accountID: "one", moduleId: id, reason: "missing"))
            }
        }
        let old = controller.store.slotURL(accountID: "one", moduleId: id, slot: .previousGood)
        for file in ["frontend.manifest.json", "release.json"] {
            try Data("incomplete".utf8).write(to: old.appendingPathComponent(file))
            XCTAssertThrowsError(try controller.rollback(accountID: "one", moduleId: id, reason: "damaged"))
            XCTAssertEqual(controller.active(accountID: "one", moduleId: id)?.version, "0.1.1")
            XCTAssertEqual(controller.store.index(accountID: "one", moduleId: id).activeReleaseId, "0.1.1")
        }
    }

    func testIncompleteScopesCannotRemoveAnAccountOrSharedRuntime() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = ModuleArtifactStore(root: root)
        let cache = store.moduleRoot(accountID: "one", moduleId: "digital.modula.basic")
        let shared = root.appendingPathComponent("SharedWebRuntimes")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        for missing in ["", " ", ".", "..", "one/other"] {
            XCTAssertThrowsError(try store.purgeAccount(missing))
            XCTAssertThrowsError(try store.removeModule(accountID: "one", moduleId: missing))
            XCTAssertTrue(store.cachedModuleIDs(accountID: missing).isEmpty)
        }
        XCTAssertThrowsError(try store.purgeAccount("sharedwebruntimes"))
        XCTAssertThrowsError(try store.purgeAccount("SharedWebRuntimes"))
        XCTAssertTrue(fm.fileExists(atPath: cache.path))
        XCTAssertTrue(fm.fileExists(atPath: shared.path))
    }

    func testInterruptedInstallAndRestoreRecoverOnFirstRead() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let id = "digital.modula.basic"
        for restoring in [false, true] {
            let count = restoring ? 2 : 3
            // Stop before any move, after each move and after the index commit.
            for step in 0...(count + 1) {
                let account = "\(restoring)-\(step)"
                let store = ModuleArtifactStore(root: root)
                let controller = ModuleActivationController(store: store)
                for version in ["0.1.0", "0.1.1", "0.1.2"] {
                    _ = try controller.installLocalPackage(
                        accountID: account, moduleId: id, version: version, releaseId: version,
                        frontend: Self.frontend(title: version, version: version), hostManifest: Self.manifest(id, version),
                        activate: version != "0.1.2")
                }
                let base = store.moduleRoot(accountID: account, moduleId: id)
                let token = UUID()
                let marker = base.appendingPathComponent("promotion.json")
                let plan: [String: Any] = [
                    "id": token.uuidString, "candidate": restoring ? "PREVIOUS_GOOD" : "STAGED",
                    "hadActive": true, "keepActive": !restoring, "displacedPrevious": !restoring
                ]
                var index = store.index(accountID: account, moduleId: id)
                try JSONSerialization.data(withJSONObject: plan).write(to: marker)
                let tmp = "DISPLACED-" + token.uuidString
                let moves = restoring
                    ? [("ACTIVE", tmp), ("PREVIOUS_GOOD", "ACTIVE")]
                    : [("PREVIOUS_GOOD", tmp), ("ACTIVE", "PREVIOUS_GOOD"), ("STAGED", "ACTIVE")]
                for (from, to) in moves.prefix(step) {
                    try fm.moveItem(at: base.appendingPathComponent(from), to: base.appendingPathComponent(to))
                }
                let committed = step > count
                if committed {
                    index.promotionID = token
                    index.activeReleaseId = restoring ? "0.1.0" : "0.1.2"
                    index.previousGoodReleaseId = restoring ? nil : "0.1.1"
                    if !restoring { index.stagedReleaseId = nil }
                    try JSONEncoder().encode(index).write(to: base.appendingPathComponent("index.json"), options: .atomic)
                }
                let reopened = ModuleArtifactStore(root: root)
                for slot in [ModuleCacheSlot.active, .previousGood, .staged] {
                    let actual = reopened.release(in: slot, accountID: account, moduleId: id)
                    let expected = slot == .active ? index.activeReleaseId
                        : (slot == .previousGood ? index.previousGoodReleaseId : index.stagedReleaseId)
                    XCTAssertEqual(actual?.releaseId, expected, "\(account) / \(slot)")
                    if let actual { XCTAssertNoThrow(try reopened.frontendData(for: actual)) }
                }
                XCTAssertEqual(reopened.index(accountID: account, moduleId: id), index)
                XCTAssertFalse(fm.fileExists(atPath: marker.path))
                XCTAssertFalse(fm.fileExists(atPath: base.appendingPathComponent(tmp).path))
            }
        }
    }

    func testIndexWriteFailureUnwindsActivationMoves() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let id = "digital.modula.basic"
        for version in ["0.1.0", "0.1.1", "0.1.2"] {
            _ = try controller.installLocalPackage(
                accountID: "one", moduleId: id, version: version, releaseId: version,
                frontend: Self.frontend(title: version, version: version), hostManifest: Self.manifest(id, version),
                activate: version != "0.1.2")
        }
        let directory = controller.store.moduleRoot(accountID: "one", moduleId: id)
        try withExtendedLifetime(WebGameSessionPin(directory)) {
            XCTAssertThrowsError(try controller.activate(accountID: "one", moduleId: id)) {
                XCTAssertEqual($0 as? ModuleActivationError, .activeSession)
            }
            XCTAssertThrowsError(try controller.rollback(accountID: "one", moduleId: id, reason: "busy")) {
                XCTAssertEqual($0 as? ModuleActivationError, .activeSession)
            }
        }
        let index = directory.appendingPathComponent("index.json")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        XCTAssertThrowsError(try controller.activate(accountID: "one", moduleId: id))
        XCTAssertEqual(controller.active(accountID: "one", moduleId: id)?.version, "0.1.1")
        XCTAssertEqual(controller.store.release(in: .previousGood, accountID: "one", moduleId: id)?.version, "0.1.0")
        XCTAssertEqual(controller.store.release(in: .staged, accountID: "one", moduleId: id)?.version, "0.1.2")
    }


    func testBadStagedReleaseKeepsActive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-cache-\(UUID().uuidString)", isDirectory: true)
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.basic", version: "0.1.0", releaseId: "r1",
            frontend: Self.frontend(title: "Basic 0.1.0"), hostManifest: Self.manifest("digital.modula.basic", "0.1.0")
        )
        XCTAssertThrowsError(try controller.stageVerified(
            accountID: "acct-1", moduleId: "digital.modula.basic", version: "0.1.1", releaseId: "r-bad",
            frontend: Self.frontend(title: "Broken", version: "0.1.1"), frontendSha256: String(repeating: "ab", count: 32),
            mediaType: ProductUIDocument.mediaType, hostManifest: Self.manifest("digital.modula.basic", "0.1.1"),
            descriptor: nil
        ))
        XCTAssertEqual(controller.active(accountID: "acct-1", moduleId: "digital.modula.basic")?.version, "0.1.0")
    }

    func testActivationHealthFailureRestoresPreviousGood() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-cache-\(UUID().uuidString)", isDirectory: true)
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.tasks", version: "0.1.0-beta.1", releaseId: "t1",
            frontend: Self.frontend(title: "Tasks", productId: "digital.modula.tasks", version: "0.1.0-beta.1"),
            hostManifest: Self.manifest("digital.modula.tasks", "0.1.0-beta.1")
        )
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.tasks", version: "0.1.1-beta.1", releaseId: "t2",
            frontend: Self.frontend(title: "Tasks 0.1.1", productId: "digital.modula.tasks", version: "0.1.1-beta.1"),
            hostManifest: Self.manifest("digital.modula.tasks", "0.1.1-beta.1"),
            activate: false
        )
        controller.failNextActivationHealth = true
        XCTAssertThrowsError(try controller.activate(accountID: "acct-1", moduleId: "digital.modula.tasks"))
        XCTAssertEqual(controller.active(accountID: "acct-1", moduleId: "digital.modula.tasks")?.version, "0.1.0-beta.1")
        XCTAssertEqual(controller.lastRollbackReason, "activation-health")
    }

    func testDeclarativePrepareDoesNotUseBundledReactRegistry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-cache-\(UUID().uuidString)", isDirectory: true)
        let activation = ModuleActivationController(store: ModuleArtifactStore(root: root))
        _ = try activation.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.basic", version: "0.1.0", releaseId: "r1",
            frontend: Self.frontend(title: "Hello Basic"), hostManifest: Self.manifest("digital.modula.basic", "0.1.0")
        )
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.setAccount("acct-1")
        runtime.activation = activation
        runtime.installationGate = { _ in .runnable(descriptor: nil) }
        let session = runtime.prepare(moduleID: "digital.modula.basic", environment: environment)
        XCTAssertEqual(session?.runtimeKind, .declarativeProductUI)
        XCTAssertEqual(session?.state, .ready)
        XCTAssertEqual(session?.productUI?.entry, "home")
        XCTAssertNil(session?.productUI?.raw["script"])
        XCTAssertNotEqual(session?.manifest.id, "digital.modula.vault-notes")
    }

    func testNoModuleIdSpecialCaseForVaultOrTasks() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Modula/ModuleRuntime/ProductUIRenderer.swift"))
        XCTAssertFalse(source.contains("digital.modula.vault-notes"))
        XCTAssertFalse(source.contains("digital.modula.tasks"))
        let host = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Modula/ModuleRuntime/ProductUIDocument.swift"))
        XCTAssertFalse(host.contains("digital.modula.vault-notes"))
    }

    func testHostAdvertisesBothLegacyAndProductUIContracts() {
        XCTAssertEqual(ModulaHost.version, "1.1.0", "Registry install plans must see the current Product UI host contract")
        let vault2 = ModuleManifest(
            id: "digital.modula.vault-notes", name: "Vault Notes", version: "2.0.0-rc.2",
            runtime: "declarative", entry: "product-ui", permissions: [],
            minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: ["note"]
        )
        let bundled = ModuleManifest(
            id: "digital.modula.vault-notes", name: "Vault Notes", version: "1.7.0",
            runtime: "react-native", entry: "vault", permissions: [],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: ["note"]
        )
        XCTAssertEqual(
            ModuleCompatibility.evaluate(vault2, hostVersions: ModuleCompatibility.advertisedHostVersions, bridgeVersion: "0.1.0"),
            .compatible
        )
        XCTAssertEqual(
            ModuleCompatibility.evaluate(bundled, hostVersions: ModuleCompatibility.advertisedHostVersions, bridgeVersion: "0.1.0"),
            .compatible
        )
        XCTAssertEqual(
            ModuleCompatibility.evaluate(ModuleManifest(
                id: "digital.modula.generic-notes", name: "Notes", version: "2.1.0-rc.1",
                runtime: "declarative", entry: "product-ui", permissions: [],
                minHostVersion: ">=1.1.0", minBridgeVersion: "0.1.0", collections: ["note"]
            ), hostVersions: ModuleCompatibility.advertisedHostVersions, bridgeVersion: "0.1.0"),
            .compatible
        )
    }

    func testPermissionReviewDoesNotCarryForwardNewCapabilities() {
        let store = ModulePermissionReviewStore()
        store.record(ModulePermissionReview(
            moduleId: "digital.modula.tasks", releaseId: "t1", descriptorRevision: "1",
            granted: ["storage:records"], denied: [], reviewedAt: Date()
        ))
        XCTAssertTrue(store.allows(moduleId: "digital.modula.tasks", releaseId: "t1", requested: ["storage:records"]))
        XCTAssertFalse(store.allows(moduleId: "digital.modula.tasks", releaseId: "t2", requested: ["storage:records", "mediaPicker"]))
        store.record(ModulePermissionReview(
            moduleId: "digital.modula.tasks", releaseId: "t1", descriptorRevision: "2",
            granted: ["storage:records", "mediaPicker"], denied: ["mediaPicker"], reviewedAt: Date()
        ))
        XCTAssertFalse(store.allows(moduleId: "digital.modula.tasks", releaseId: "t1", requested: ["mediaPicker"]))
        store.clear(moduleId: "digital.modula.tasks")
        XCTAssertNil(store.review(moduleId: "digital.modula.tasks", releaseId: "t1"))
        XCTAssertEqual(ModuleHostPermissions.purpose(for: "settings:register"),
                       "Register settings screens. This does not allow reading or writing settings values.")
    }

    func testLocalOnlyIntelligenceNeverInvented() {
        let manifest = Self.manifest("digital.modula.intel", "0.1.0")
        let granted = ModuleSession(manifest: manifest, environment: environment,
                                    granted: ["localIntelligence"])
        XCTAssertEqual(ModuleCapabilityBroker.invoke("localIntelligence", session: granted, localOnly: true),
                       "CAPABILITY_UNAVAILABLE")
        XCTAssertEqual(ModuleCapabilityBroker.invoke("localIntelligence", session: granted, localOnly: false),
                       "CAPABILITY_UNAVAILABLE")
        let ungranted = ModuleSession(manifest: manifest, environment: environment)
        XCTAssertEqual(ModuleCapabilityBroker.invoke("localIntelligence", session: ungranted, localOnly: true),
                       "PERMISSION_DENIED")
    }

    func testAccountIsolationOfArtifactCache() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-cache-\(UUID().uuidString)", isDirectory: true)
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        _ = try controller.installLocalPackage(
            accountID: "acct-a", moduleId: "digital.modula.basic", version: "0.1.0", releaseId: "r1",
            frontend: Self.frontend(title: "A"), hostManifest: Self.manifest("digital.modula.basic", "0.1.0")
        )
        XCTAssertNil(controller.active(accountID: "acct-b", moduleId: "digital.modula.basic"))
        XCTAssertNotNil(controller.active(accountID: "acct-a", moduleId: "digital.modula.basic"))
    }

    func testGeneratedFrontendsParseAndActivateWithoutModuleIdBranch() throws {
        let basic = try Self.fixture("digital.modula.basic-0.1.0.frontend.json")
        let tasks = try Self.fixture("digital.modula.tasks-0.1.0-beta.1.frontend.json")
        let vault = try Self.fixture("digital.modula.vault-notes-2.0.0-rc.2.frontend.json")
        let basicDoc = try ProductUIDocument.parse(data: basic, productId: "digital.modula.basic", version: "0.1.0")
        let tasksDoc = try ProductUIDocument.parse(data: tasks, productId: "digital.modula.tasks", version: "0.1.0-beta.1")
        let vaultDoc = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.0.0-rc.2")
        XCTAssertEqual(basicDoc.entry, "home")
        XCTAssertGreaterThanOrEqual(tasksDoc.views.count, 4)
        XCTAssertGreaterThanOrEqual(vaultDoc.views.count, 10)
        XCTAssertGreaterThanOrEqual(vaultDoc.actions.count, 20)
        XCTAssertNil(vaultDoc.raw["script"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-real-\(UUID().uuidString)", isDirectory: true)
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.basic", version: "0.1.0", releaseId: "b1",
            frontend: basic, hostManifest: Self.manifest("digital.modula.basic", "0.1.0")
        )
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.tasks", version: "0.1.0-beta.1", releaseId: "t1",
            frontend: tasks, hostManifest: Self.manifest("digital.modula.tasks", "0.1.0-beta.1")
        )
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.vault-notes", version: "2.0.0-rc.2", releaseId: "v2",
            frontend: vault, hostManifest: Self.manifest("digital.modula.vault-notes", "2.0.0-rc.2")
        )
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.setAccount("acct-1")
        runtime.activation = controller
        runtime.installationGate = { _ in .runnable(descriptor: nil) }
        for id in ["digital.modula.basic", "digital.modula.tasks", "digital.modula.vault-notes"] {
            let session = runtime.prepare(moduleID: id, environment: environment)
            XCTAssertEqual(session?.runtimeKind, .declarativeProductUI, id)
            XCTAssertEqual(session?.state, .ready, id)
        }
    }

    func testLocalDevModulesInstallAndUpdateWithoutRegistry() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("devmodules-\(UUID().uuidString)", isDirectory: true)
        let v1 = workspace.appendingPathComponent("digital.modula.basic/0.1.0", isDirectory: true)
        let v2 = workspace.appendingPathComponent("digital.modula.basic/0.1.1", isDirectory: true)
        try FileManager.default.createDirectory(at: v1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: v2, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.0").write(to: v1.appendingPathComponent("frontend.manifest.json"))
        try Self.frontend(title: "Basic 0.1.1 updated", version: "0.1.1").write(to: v2.appendingPathComponent("frontend.manifest.json"))

        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        store.localDevRoots = [workspace]
        store.accountID = "acct-1"
        store.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        store.mergeLocalDevModules()
        XCTAssertEqual(store.product("digital.modula.basic")?.latestVersion, "0.1.1")
        let installed = await store.install("digital.modula.basic", permissions: ["settings:register"])
        XCTAssertEqual(installed, true)
        XCTAssertEqual(store.activation?.active(accountID: "acct-1", moduleId: "digital.modula.basic")?.version, "0.1.1")
        if case .runnable = store.installGate(for: "digital.modula.basic") {} else {
            XCTFail("local install should be runnable")
        }
    }

    func testLocalDevelopmentInstallationSurvivesRelaunchAndOffersUpdate() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("devmodules-\(UUID().uuidString)", isDirectory: true)
        let v1 = workspace.appendingPathComponent("digital.modula.basic/0.1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: v1, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.0").write(to: v1.appendingPathComponent("frontend.manifest.json"))
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        let first = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        first.localDevRoots = [workspace]
        first.accountID = "acct-1"
        first.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        first.mergeLocalDevModules()
        let installed = await first.install("digital.modula.basic", permissions: ["settings:read"])
        XCTAssertEqual(installed, true)
        XCTAssertEqual(first.installations["digital.modula.basic"]?.version, "0.1.0")

        let v2 = workspace.appendingPathComponent("digital.modula.basic/0.1.1", isDirectory: true)
        try FileManager.default.createDirectory(at: v2, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.1 updated", version: "0.1.1").write(to: v2.appendingPathComponent("frontend.manifest.json"))
        let relaunched = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        relaunched.localDevRoots = [workspace]
        relaunched.accountID = "acct-1"
        relaunched.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        await relaunched.load()
        XCTAssertEqual(relaunched.product("digital.modula.basic")?.latestVersion, "0.1.1")
        XCTAssertEqual(relaunched.installations["digital.modula.basic"]?.version, "0.1.0")
        let presentation = ModuleDetailPresentation(
            product: try XCTUnwrap(relaunched.product("digital.modula.basic")),
            installation: relaunched.installations["digital.modula.basic"],
            operation: nil, bundled: false, bundledVersion: nil, signedIn: true
        )
        XCTAssertEqual(presentation.primaryAction, .update)
        relaunched.dropAccountScope()
        XCTAssertNil(relaunched.installations["digital.modula.basic"])
    }

    func testVaultToTasksGovernedActionIsTargetOwnedAndIdempotent() throws {
        let broker = ModuleActionBroker.Session()
        let request = ModuleActionBroker.Request(
            requestId: "req-1",
            idempotencyKey: "vault-note-42-task",
            sourceModuleId: "digital.modula.vault-notes",
            sourceReleaseId: "v2",
            targetModuleId: "digital.modula.tasks",
            targetActionId: "createRecord",
            payload: ["title": "From note"]
        )
        var applied = 0
        let apply: (ModuleActionBroker.Request) throws -> ModuleActionBroker.Result = { req in
            applied += 1
            return ModuleActionBroker.Result(
                requestId: req.requestId, status: "applied",
                targetRecordId: "task-1", mutationId: "mut-1", error: nil
            )
        }
        let first = try broker.invoke(
            request, sourceInstalled: true, targetInstalled: true,
            granted: ["actions:invoke"],
            targetActions: [.object(["id": .string("createRecord"), "family": .string("record.create")])],
            apply: apply
        )
        let second = try broker.invoke(
            request, sourceInstalled: true, targetInstalled: true,
            granted: ["actions:invoke"],
            targetActions: [.object(["id": .string("createRecord"), "family": .string("record.create")])],
            apply: apply
        )
        XCTAssertEqual(first.targetRecordId, "task-1")
        XCTAssertEqual(second.mutationId, first.mutationId)
        XCTAssertEqual(applied, 1)
        XCTAssertThrowsError(try broker.invoke(
            ModuleActionBroker.Request(
                requestId: "req-2", idempotencyKey: "other",
                sourceModuleId: "digital.modula.vault-notes", sourceReleaseId: "v2",
                targetModuleId: "digital.modula.tasks", targetActionId: "createRecord",
                payload: ["title": "X"]
            ),
            sourceInstalled: true, targetInstalled: false, granted: ["actions:invoke"],
            targetActions: [.object(["id": .string("createRecord")])], apply: apply
        ))
    }

    func testProductUIRuntimeSearchAndOfflineQueue() throws {
        let document = try ProductUIDocument.parse(data: Self.frontend(title: "Tasks", productId: "digital.modula.tasks"), productId: "digital.modula.tasks", version: "0.1.0")
        let session = ModuleSession(manifest: Self.manifest("digital.modula.tasks", "0.1.0"), environment: environment)
        let runtime = ProductUIRuntime(document: document, session: session, initialPath: "/")
        runtime.recordSource = { _, _ in
            [
                ProductUIRecord(id: "1", revision: 1, data: ["title": .string("Write report"), "status": .string("open")], deleted: false),
                ProductUIRecord(id: "2", revision: 1, data: ["title": .string("Buy milk"), "status": .string("done")], deleted: false),
            ]
        }
        runtime.refresh()
        runtime.query = "milk"
        XCTAssertEqual(runtime.bindingRecords("items").map(\.id), ["2"])
        runtime.online = false
        runtime.drafts["title"] = "Queued"
        runtime.perform(actionId: "createRecord")
        XCTAssertFalse(runtime.pendingMutations.isEmpty)
        XCTAssertTrue(runtime.pendingMutations[0].queuedOffline)
        XCTAssertEqual(runtime.viewState, "populated")
    }

    func testFrontendScreenStaysPopulatedWhenCapabilityBindingsAreEmpty() throws {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.0.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"Vault Notes","bindings":[{"id":"notes","source":"record.query","recordType":"note"},{"id":"tableCapability","source":"capability","capability":"ui.table@1"}],"root":{"type":"section","children":[{"type":"search","text":"Search"},{"type":"button","text":"New note","action":"newNote"},{"type":"recordList","binding":"notes"}]},"states":{"empty":{"type":"emptyState","text":"Your vault is ready for its first note","children":[{"type":"button","text":"Create your first note","action":"newNote"}]}}}],"actions":[{"id":"newNote","family":"route.open","route":"/new"}]}
        """.data(using: .utf8)!
        let document = try ProductUIDocument.parse(data: json, productId: "digital.modula.vault-notes", version: "2.0.0")
        let session = ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.0"), environment: environment)
        let waiting = ProductUIRuntime(document: document, session: session, initialPath: "/")
        waiting.refresh()
        XCTAssertEqual(waiting.viewState, "loading")
        let runtime = ProductUIRuntime(document: document, session: session, initialPath: "/")
        runtime.recordSource = { _, _ in [
            ProductUIRecord(id: "note-1", revision: 2, data: ["title": .string("Welcome")], deleted: false)
        ] }
        runtime.refresh()
        XCTAssertEqual(runtime.viewState, "populated")
        XCTAssertEqual(runtime.bindingRecords("notes").map(\.id), ["note-1"])
        let decoded = ProductUIRuntime.records(from: .object([
            "items": .array([.object([
                "record_id": .string("note-9"),
                "revision": .number(3),
                "data": .object(["title": .string("Saved")])
            ])])
        ]))
        XCTAssertEqual(decoded.map(\.id), ["note-9"])
        XCTAssertEqual(decoded.first?.value("title"), "Saved")
        XCTAssertTrue(ProductUILayout.scrollsHorizontally(childCount: 12, declared: nil))
        XCTAssertFalse(ProductUILayout.scrollsHorizontally(childCount: 2, declared: nil))
        XCTAssertTrue(ProductUILayout.isQuietCopy(String(repeating: "a", count: 91)))
        XCTAssertFalse(ProductUILayout.showsBadge("false"))
        XCTAssertTrue(ProductUILayout.showsBadge("Local only"))
        XCTAssertTrue(ModuleCapabilityBroker.hostSupports("media.picker@1"))
        XCTAssertEqual(ModuleCapabilityBroker.canonical("ui.property-editor@1"), "ui.propertyEditor@1")
        XCTAssertEqual(
            ModulePolicy.hostCapabilities(coveredBy: ["media:module.digital.modula.vault-notes.note:write"]),
            ["mediaPicker"]
        )
        // Supported is not granted: this session holds only record actions.
        let pickerSession = ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.0"), environment: environment)
        XCTAssertEqual(ModuleCapabilityBroker.invoke("media.picker@1", session: pickerSession, localOnly: false),
                       "PERMISSION_DENIED")
        pickerSession.grantedCapabilities.insert("mediaPicker")
        XCTAssertEqual(ModuleCapabilityBroker.invoke("media.picker@1", session: pickerSession, localOnly: false), "ok")
    }

    func testAccountNoteWriteUsesTheSignedInRecordAPI() throws {
        let action: JSONValue = .object([
            "id": .string("createNote"),
            "family": .string("record.create"),
            "recordType": .string("note"),
            "input": .object([
                "defaults": .object([
                    "archived": .bool(false),
                    "contentFormat": .string("blocks-v1"),
                    "dataSchemaVersion": .string("1.0.0"),
                    "document": .object(["schemaVersion": .string("1.0.0"), "blocks": .array([])]),
                    "favourite": .bool(false),
                    "pinned": .bool(false),
                    "tagIds": .array([]),
                ]),
                "transforms": .array([.object([
                    "source": .string("document"),
                    "target": .string("plainTextProjection"),
                    "transform": .string("richText.plainText@1"),
                ])]),
            ]),
        ])
        let fields: [JSONValue] = [
            .object(["id": .string("title"), "type": .string("text"), "required": .bool(true)]),
            .object(["id": .string("document"), "type": .string("richText")]),
            .object(["id": .string("pinned"), "type": .string("boolean")]),
            .object(["id": .string("folderId"), "type": .string("recordReference"), "recordType": .string("folder")]),
        ]
        let mutation = ProductUIMutation(
            id: "ios-note-1", actionId: "createNote", family: "record.create", recordType: "note",
            recordId: nil, expectedRevision: nil,
            payload: ["title": "  Grocery  ", "document": "Milk", "pinned": "true", "folderId": ""],
            queuedOffline: false
        )
        let request = try ProductUIRecords.prepare(
            moduleId: "digital.modula.vault-notes", mutation: mutation, action: action, fields: fields, existing: nil
        ).get()
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1/modules/digital.modula.vault-notes/records/note")
        XCTAssertEqual(request.body["data"]?["title"]?.string, "Grocery")
        XCTAssertEqual(request.body["data"]?["plainTextProjection"]?.string, "Milk")
        XCTAssertEqual(request.body["data"]?["pinned"]?.bool, true)
        XCTAssertEqual(request.body["data"]?["document"]?["blocks"]?.array?.first?["text"]?.string, "Milk")
        XCTAssertNil(request.body["data"]?["folderId"])
        XCTAssertEqual(request.body["mutationId"]?.string, "ios-note-1")

        let rich = #"{"schemaVersion":"1.0.0","blocks":[{"id":"h1","type":"heading","level":2,"text":"Hhh"},{"id":"x1","type":"future-block","payload":{"keep":true}}]}"#
        var richMutation = mutation
        richMutation.payload["document"] = rich
        let richRequest = try ProductUIRecords.prepare(
            moduleId: "digital.modula.vault-notes", mutation: richMutation, action: action, fields: fields, existing: nil
        ).get()
        XCTAssertEqual(richRequest.body["data"]?["document"]?["blocks"]?.array?.first?["type"]?.string, "heading")
        XCTAssertEqual(richRequest.body["data"]?["document"]?["blocks"]?.array?.last?["payload"]?["keep"]?.bool, true)
        XCTAssertEqual(richRequest.body["data"]?["plainTextProjection"]?.string, "Hhh")

        let labelAction: JSONValue = .object([
            "id": .string("createLabel"), "family": .string("record.create"), "recordType": .string("label"),
            "input": .object(["transforms": .array([.object([
                "source": .string("name"), "target": .string("normalizedName"), "transform": .string("text.slug@1"),
            ])])]),
        ])
        let labelMutation = ProductUIMutation(id: "label-1", actionId: "createLabel", family: "record.create",
            recordType: "label", recordId: nil, expectedRevision: nil, payload: ["name": "  Project Ideas  "], queuedOffline: false)
        let labelRequest = try ProductUIRecords.prepare(moduleId: "digital.modula.labels", mutation: labelMutation,
            action: labelAction, fields: [.object(["id": .string("name"), "type": .string("text"), "required": .bool(true)])], existing: nil).get()
        XCTAssertEqual(labelRequest.body["data"]?["normalizedName"]?.string, "project-ideas")

        let legacy = ProductUIRecord(id: "older-note", revision: 2,
            data: ["title": .string("Before"), "folderId": .string("legacy-folder")], deleted: false)
        let legacyEdit = ProductUIMutation(id: "legacy-note-edit", actionId: "updateNote", family: "record.update",
            recordType: "note", recordId: legacy.id, expectedRevision: legacy.revision,
            payload: ["title": "After", "folderId": "legacy-folder"], queuedOffline: false)
        let legacyRequest = try ProductUIRecords.prepare(moduleId: "digital.modula.vault-notes", mutation: legacyEdit,
            action: .object(["family": .string("record.update"), "recordType": .string("note")]),
            fields: fields, existing: legacy).get()
        XCTAssertNil(legacyRequest.body["data"]?["folderId"])
        XCTAssertEqual(legacyRequest.body["data"]?["title"]?.string, "After")
        var removedFolder = legacyEdit
        removedFolder.payload["folderId"] = ""
        let removedFolderRequest = try ProductUIRecords.prepare(moduleId: "digital.modula.vault-notes",
            mutation: removedFolder, action: .object(["family": .string("record.update"), "recordType": .string("note")]),
            fields: fields, existing: legacy).get()
        XCTAssertEqual(removedFolderRequest.body["data"]?["folderId"], .null)

        let direct: JSONValue = .object([
            "record_id": .string("server-note"), "revision": .number(3),
            "updated_at": .string("2026-10-17T12:00:00.000Z"),
            "data": .object(["title": .string("From direct lookup")]),
        ])
        XCTAssertEqual(ProductUIRuntime.records(from: direct).first?.id, "server-note")
        XCTAssertEqual(ProductUIRuntime.records(from: direct).first?.value("updatedAt"), "2026-10-17T12:00:00.000Z")

        let untitled = ProductUIMutation(
            id: "ios-note-2", actionId: "createNote", family: "record.create", recordType: "note",
            recordId: nil, expectedRevision: nil, payload: ["document": "No title"], queuedOffline: false
        )
        XCTAssertThrowsError(try ProductUIRecords.prepare(
            moduleId: "digital.modula.vault-notes", mutation: untitled, action: action, fields: fields, existing: nil
        ).get())

        let notes = [
            ProductUIRecord(id: "a", revision: 1, data: ["title": .string("Hello"), "archived": .bool(false)], deleted: false),
            ProductUIRecord(id: "b", revision: 1, data: ["title": .string("Old"), "archived": .bool(true)], deleted: false),
        ]
        let home: JSONValue = .object([
            "source": .string("record.query"),
            "query": .object(["filters": .object(["archived": .bool(false)]), "filterParam": .string("filter")]),
        ])
        XCTAssertEqual(ProductUIRecords.visibleRecords(notes, binding: home).map(\.id), ["a"])
        let backlinks: JSONValue = .object([
            "source": .string("record.query"),
            "query": .object(["filterParam": .string("references")]),
        ])
        XCTAssertTrue(ProductUIRecords.visibleRecords(notes, binding: backlinks).isEmpty)
        XCTAssertTrue(ProductUILayout.isContractCopy("Backlinks require a generic reverse-reference query with account and installation scoping."))
    }

    func testEditorSeedsTheOpenNote() throws {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.0.2","mode":"declarative","entry":"editor","hostRuntime":{"versionRange":">=1.0.0"},"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true},"routes":[{"path":"/note/:noteId/edit","viewId":"editor"}],"views":[{"id":"editor","kind":"form","title":"Edit Note","bindings":[{"id":"note","source":"record.detail","recordType":"note","recordIdParam":"noteId"}],"root":{"type":"section","children":[{"type":"field","field":{"id":"title","type":"text","required":true}},{"type":"field","field":{"id":"document","type":"richText"}},{"type":"field","field":{"id":"pinned","type":"boolean"}}]}}],"actions":[{"id":"updateNote","family":"record.update","recordType":"note","recordIdBinding":"note"}]}
        """.data(using: .utf8)!
        let document = try ProductUIDocument.parse(data: json, productId: "digital.modula.vault-notes", version: "2.0.2")
        let runtime = ProductUIRuntime(document: document, session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.2"), environment: environment), initialPath: "/note/note-1/edit")
        runtime.serverRecords["note|active"] = [
            ProductUIRecord(id: "note-1", revision: 4, data: [
                "title": .string("Hello"),
                "plainTextProjection": .string("Hi"),
                "pinned": .bool(true),
            ], deleted: false)
        ]
        runtime.refresh()
        XCTAssertEqual(runtime.drafts["title"], "Hello")
        XCTAssertEqual(runtime.drafts["document"], "Hi")
        XCTAssertEqual(runtime.drafts["pinned"], "true")
        runtime.online = true
        runtime.perform(actionId: "updateNote")
        XCTAssertEqual(runtime.serverMutation?.recordId, "note-1")
        XCTAssertEqual(runtime.serverMutation?.expectedRevision, 4)
        XCTAssertTrue(runtime.pendingMutations.isEmpty)
    }

    func testGenericRevisionPresentationAndAuditedRestoreRequest() throws {
        let list: JSONValue = .object(["revisions": .array([
            .object(["revision": .number(3), "operation": .string("update"), "changedAt": .string("2026-10-18T09:00:00Z")]),
        ])])
        XCTAssertEqual(ProductUIRuntime.revisions(from: list).first?.id, "3")
        XCTAssertEqual(ProductUIRuntime.revisions(from: list).first?.value("changeSource"), "update")
        let detail: JSONValue = .object([
            "revision": .number(2), "operation": .string("create"), "changedAt": .string("2026-10-17T09:00:00Z"),
            "data": .object(["title": .string("Original"), "document": .object([
                "schemaVersion": .string("1.0.0"), "blocks": .array([.object([
                    "id": .string("p1"), "type": .string("paragraph"), "text": .string("Original body"),
                ])]),
            ])]),
        ])
        let prior = try XCTUnwrap(ProductUIRuntime.revisions(from: detail).first)
        XCTAssertEqual(prior.value("snapshot.title"), "Original")
        XCTAssertEqual(prior.value("snapshot.document"), "Original body")

        let mutation = ProductUIMutation(
            id: "restore-2", actionId: "restoreItem", family: "record.restore", recordType: "item",
            recordId: "item-1", expectedRevision: 4, payload: ["sourceRevision": "2"], queuedOffline: false
        )
        let action: JSONValue = .object(["id": .string("restoreItem"), "family": .string("record.restore"), "recordType": .string("item")])
        let request = try ProductUIRecords.prepare(moduleId: "digital.modula.tasks", mutation: mutation,
            action: action, fields: [], existing: nil).get()
        XCTAssertEqual(request.path, "/v1/modules/digital.modula.tasks/records/item/item-1/restore")
        XCTAssertEqual(request.body["expectedRevision"]?.number, 4)
        XCTAssertEqual(request.body["sourceRevision"]?.number, 2)
        let trashRestore = ProductUIMutation(
            id: "restore-trash", actionId: "restoreItem", family: "record.restore", recordType: "item",
            recordId: "item-1", expectedRevision: 4, payload: [:], queuedOffline: false
        )
        let trashRequest = try ProductUIRecords.prepare(moduleId: "digital.modula.tasks", mutation: trashRestore,
            action: action, fields: [], existing: nil).get()
        XCTAssertEqual(trashRequest.body["sourceRevision"]?.number, 4)

        let frontend = #"{"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.tasks","releaseVersion":"0.1.0","mode":"declarative","entry":"history","hostRuntime":{"versionRange":">=1.0.0"},"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true},"routes":[{"path":"/task/:taskId/history","viewId":"history"},{"path":"/task/:taskId/history/:revisionId","viewId":"prior"}],"views":[{"id":"history","kind":"collection","title":"History","bindings":[{"id":"versions","source":"record.revisions","recordType":"item","recordIdParam":"taskId"}],"root":{"type":"recordList","binding":"versions","action":"openPrior"}},{"id":"prior","kind":"detail","title":"Prior","root":{"type":"text","text":"Prior"}}],"actions":[{"id":"openPrior","family":"route.open","label":"Open prior","route":"/task/:taskId/history/:revisionId","recordParam":"revisionId"}]}"#
        let document = try ProductUIDocument.parse(data: Data(frontend.utf8), productId: "digital.modula.tasks", version: "0.1.0")
        let runtime = ProductUIRuntime(document: document,
            session: ModuleSession(manifest: Self.manifest("digital.modula.tasks", "0.1.0"), environment: environment),
            initialPath: "/task/task-1/history")
        runtime.serverRecords["item|revisions|task-1"] = [prior]
        runtime.refresh()
        runtime.perform(actionId: "openPrior", record: prior)
        XCTAssertEqual(runtime.route, "/task/task-1/history/2")
    }

    func testGenericMediaBindingAndAttachmentAction() throws {
        let response: JSONValue = .object(["bindings": .array([
            .object(["bindingId": .string("bind-1"), "assetId": .string("asset-1"),
                     "filename": .string("drawing.pdf"), "contentType": .string("application/pdf"),
                     "createdAt": .string("2026-10-18T09:00:00Z")]),
        ])])
        let media = ProductUIRuntime.media(from: response)
        XCTAssertEqual(media.first?.id, "bind-1")
        XCTAssertEqual(media.first?.value("filename"), "drawing.pdf")
        XCTAssertEqual(media.first?.value("assetId"), "asset-1")

        let frontend = #"{"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.tasks","releaseVersion":"0.1.0","mode":"declarative","entry":"detail","hostRuntime":{"versionRange":">=1.0.0"},"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true},"routes":[{"path":"/task/:taskId","viewId":"detail"}],"views":[{"id":"detail","kind":"detail","title":"Task","bindings":[{"id":"task","source":"record.detail","recordType":"item","recordIdParam":"taskId"},{"id":"media","source":"record.media","recordType":"item","recordIdParam":"taskId"}],"root":{"type":"button","action":"attach","label":"Attach"}}],"actions":[{"id":"attach","family":"media.attach","label":"Attach","recordType":"item","recordIdBinding":"task","capability":"ui.mediaAttach@1"},{"id":"openMedia","family":"media.open","label":"Open","capability":"ui.mediaOpen@1"},{"id":"detach","family":"media.detach","label":"Remove","recordType":"item","recordIdBinding":"task","confirm":true}]}"#
        let document = try ProductUIDocument.parse(data: Data(frontend.utf8), productId: "digital.modula.tasks", version: "0.1.0")
        let runtime = ProductUIRuntime(document: document,
            session: ModuleSession(manifest: Self.manifest("digital.modula.tasks", "0.1.0"), environment: environment),
            initialPath: "/task/task-1")
        runtime.serverRecords["item|active"] = [ProductUIRecord(id: "task-1", revision: 1, data: [:], deleted: false)]
        runtime.serverRecords["item|media|task-1"] = media
        runtime.refresh()
        XCTAssertEqual(runtime.bindingRecords("media").first?.value("filename"), "drawing.pdf")
        runtime.perform(actionId: "attach")
        XCTAssertEqual(runtime.pendingMediaAttachment?.recordId, "task-1")
        XCTAssertEqual(runtime.pendingMediaAttachment?.recordType, "item")
        XCTAssertEqual(runtime.filePickToken, 1)
        runtime.perform(actionId: "openMedia", record: media[0])
        XCTAssertEqual(runtime.pendingMediaOpen?.assetId, "asset-1")
        runtime.perform(actionId: "detach", record: media[0])
        XCTAssertEqual(runtime.pendingMediaDetachment?.recordId, "task-1")
        XCTAssertEqual(runtime.pendingMediaDetachment?.bindingId, "bind-1")
    }

    func testProductUIFilterProgressAndImageUseRealBoundData() throws {
        let document = try ProductUIDocument.parse(data: Self.frontend(title: "Tasks", productId: "digital.modula.tasks"), productId: "digital.modula.tasks", version: "0.1.0")
        let session = ModuleSession(manifest: Self.manifest("digital.modula.tasks", "0.1.0"), environment: environment)
        let runtime = ProductUIRuntime(document: document, session: session, initialPath: "/")
        runtime.recordSource = { _, _ in
            [
                ProductUIRecord(id: "1", revision: 1, data: ["title": .string("Write report"), "status": .string("open"), "progress": .number(0.25)], deleted: false),
                ProductUIRecord(id: "2", revision: 1, data: ["title": .string("Buy milk"), "status": .string("done"), "progress": .number(75)], deleted: false),
            ]
        }
        runtime.refresh()
        // The filter control writes runtime.filter; bindingRecords honours it.
        runtime.filter = "done"
        XCTAssertEqual(runtime.bindingRecords("items").map(\.id), ["2"])
        runtime.filter = "open"
        XCTAssertEqual(runtime.bindingRecords("items").map(\.id), ["1"])
        runtime.filter = ""
        XCTAssertEqual(runtime.bindingRecords("items").count, 2)

        // Progress reads the bound number, never a constant.
        let progressNode: JSONValue = .object(["type": .string("progress"), "binding": .string("items"), "valuePath": .string("progress")])
        XCTAssertEqual(ProductUILayout.progressValue(node: progressNode, record: nil, runtime: runtime), 0.25)
        let second = runtime.bindingRecords("items").first { $0.id == "2" }
        XCTAssertEqual(ProductUILayout.progressValue(node: progressNode, record: second, runtime: runtime), 0.75)
        XCTAssertEqual(ProductUILayout.progressValue(node: .object(["type": .string("progress"), "value": .number(0.5)]), record: nil, runtime: runtime), 0.5)
        XCTAssertNil(ProductUILayout.progressValue(node: .object(["type": .string("progress"), "binding": .string("items"), "valuePath": .string("missing")]), record: nil, runtime: runtime))

        // Filter options default to the runtime's status values; a node may declare its own.
        XCTAssertEqual(ProductUILayout.filterOptions(.object(["type": .string("filter")])).map(\.value), ["", "open", "done"])
        let declared = ProductUILayout.filterOptions(.object(["options": .array([.object(["value": .string("open"), "label": .string("Open only")])])]))
        XCTAssertEqual(declared.map(\.value), ["open"])
        XCTAssertEqual(declared.map(\.label), ["Open only"])

        // Declared values the runtime does not honour must never reach the
        // Picker: they would bind a tag bindingRecords silently ignores,
        // leaving the list unfiltered. Honoured values survive in order.
        let mixed = ProductUILayout.filterOptions(.object(["options": .array([
            .object(["value": .string("archived"), "label": .string("Archived")]),
            .object(["value": .string("complete"), "label": .string("Complete")]),
            .string("active"),
        ])]))
        XCTAssertEqual(mixed.map(\.value), ["complete"])
        XCTAssertEqual(mixed.map(\.label), ["Complete"])
        // When no declared option survives, fall back to the default options.
        let unsupportedOnly = ProductUILayout.filterOptions(.object(["options": .array([.string("archived")])]))
        XCTAssertEqual(unsupportedOnly.map(\.value), ["", "open", "done"])

        // Images resolve only from real http(s) URLs in the bound data.
        let cover = ProductUIRecord(id: "3", revision: 1, data: ["coverUrl": .string("https://example.com/cover.png")], deleted: false)
        XCTAssertEqual(ProductUILayout.imageURL(node: .object(["type": .string("image")]), record: cover, runtime: runtime)?.absoluteString, "https://example.com/cover.png")
        XCTAssertNil(ProductUILayout.imageURL(node: .object(["type": .string("image")]), record: second, runtime: runtime))
    }

    func testGenericBooleanTogglePatchesOnlyOneFieldWithRevision() throws {
        let mutation = ProductUIMutation(
            id: "toggle-1", actionId: "toggleDone", family: "record.toggle", recordType: "task",
            recordId: "task-1", expectedRevision: 6, payload: [:], queuedOffline: false
        )
        let action: JSONValue = .object([
            "id": .string("toggleDone"), "family": .string("record.toggle"),
            "recordType": .string("task"), "recordField": .string("done"),
        ])
        let existing = ProductUIRecord(id: "task-1", revision: 6, data: [
            "done": .bool(false), "title": .string("Keep this title"),
        ], deleted: false)
        let request = try ProductUIRecords.prepare(
            moduleId: "digital.modula.tasks", mutation: mutation, action: action,
            fields: [], existing: existing
        ).get()
        XCTAssertEqual(request.method, "PATCH")
        XCTAssertEqual(request.body["expectedRevision"]?.number, 6)
        XCTAssertEqual(request.body["data"]?["done"]?.bool, true)
        XCTAssertNil(request.body["data"]?["title"])
    }

    func testEditorDraftRequiresDiscardAndDoesNotLeakIntoAnotherRecord() throws {
        let frontend = #"{"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.tasks","releaseVersion":"0.1.0","mode":"declarative","entry":"detail","hostRuntime":{"versionRange":">=1.0.0"},"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true},"routes":[{"path":"/task/:taskId","viewId":"detail"},{"path":"/task/:taskId/edit","viewId":"editor"}],"views":[{"id":"detail","kind":"detail","title":"Task","root":{"type":"text","text":"Read"}},{"id":"editor","kind":"form","title":"Edit","bindings":[{"id":"task","source":"record.detail","recordType":"task","recordIdParam":"taskId"}],"root":{"type":"field","field":{"id":"title","type":"text","label":"Title"}}}],"actions":[]}"#
        let document = try ProductUIDocument.parse(data: Data(frontend.utf8), productId: "digital.modula.tasks", version: "0.1.0")
        let runtime = ProductUIRuntime(document: document,
            session: ModuleSession(manifest: Self.manifest("digital.modula.tasks", "0.1.0"), environment: environment),
            initialPath: "/task/task-1")
        runtime.serverRecords["task|active"] = [
            ProductUIRecord(id: "task-1", revision: 1, data: ["title": .string("First")], deleted: false),
            ProductUIRecord(id: "task-2", revision: 1, data: ["title": .string("Second")], deleted: false),
        ]
        runtime.open("/task/task-1/edit")
        XCTAssertEqual(runtime.drafts["title"], "First")
        runtime.drafts["title"] = "Uncommitted"
        runtime.goBack()
        XCTAssertEqual(runtime.route, "/task/task-1/edit")
        XCTAssertTrue(runtime.showsUnsavedChanges)
        runtime.discardAndLeave()
        XCTAssertEqual(runtime.route, "/task/task-1")
        runtime.open("/task/task-2/edit")
        XCTAssertEqual(runtime.drafts["title"], "Second")
    }

    // MARK: Developer Studio local projects

    private func studioRuntime(directory: URL? = nil, account: String = "alice",
                               preview: Bool = false, version: String = "0.1.1",
                               omit: String? = nil, legacyEditor: Bool = false) throws -> ProductUIRuntime {
        var draft = DeveloperModuleDraft.new(name: "Tasks", template: "records")
        draft.version = version
        draft.fields.append(DeveloperField(id: "done", label: "Done", kind: "boolean"))
        draft.fields.append(DeveloperField(id: "labels", label: "Labels", kind: "tags"))
        let generated = ModuleProjectGenerator.generate(draft)
        var frontend = generated.frontend
        if legacyEditor {
            // Previous Studio versions sent both create and edit to the
            // same form, whose only button called the create action.
            var raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: frontend) as? [String: Any])
            var routes = try XCTUnwrap(raw["routes"] as? [[String: Any]])
            let edit = try XCTUnwrap(routes.firstIndex { ($0["path"] as? String)?.hasSuffix("/edit") == true })
            routes[edit]["viewId"] = "editor"
            raw["routes"] = routes
            var views = try XCTUnwrap(raw["views"] as? [[String: Any]])
            let editor = try XCTUnwrap(views.firstIndex { $0["id"] as? String == "editor" })
            let original = try XCTUnwrap(views.first { $0["id"] as? String == "editItem" })
            views[editor]["bindings"] = original["bindings"]
            raw["views"] = views.filter { $0["id"] as? String != "editItem" }
            frontend = try JSONSerialization.data(withJSONObject: raw)
        }
        let document = try ProductUIDocument.parse(data: frontend, productId: draft.moduleId, version: version)
        let manifest = ModuleManifest(
            id: draft.moduleId, name: draft.name, version: version, runtime: "declarative",
            entry: "product-ui", permissions: ModuleProjectGenerator.permissions(draft).map(\.id).filter { $0 != omit },
            minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: ["task"])
        let session = ModuleSession(manifest: manifest, environment: environment, accountID: account)
        session.state = .ready
        session.runtimeKind = .declarativeProductUI
        if let directory {
            let slot = directory.appendingPathComponent("ACTIVE")
            try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
            session.cachedRelease = ModuleCachedRelease(
                moduleId: draft.moduleId, version: version, releaseId: "local:\(draft.moduleId)@\(version)",
                accountID: account, frontendSha256: document.sha256,
                frontendMediaType: ProductUIDocument.mediaType, gameSha256: nil, runtimeSha256: nil,
                modulePackageSha256: nil, hostManifest: manifest, descriptor: nil, slot: .active, directory: slot)
        }
        let runtime = ProductUIRuntime(document: document, session: session, initialPath: "/", studioPreview: preview)
        runtime.online = false
        runtime.reloadStudioData()
        return runtime
    }

    func testStudioPreviewIsTemporaryAndDoesNotSubmit() throws {
        let runtime = try studioRuntime(preview: true)
        XCTAssertEqual(runtime.viewState, "empty")
        runtime.perform(actionId: "createOpen")
        runtime.drafts["title"] = "Temporary task"
        runtime.perform(actionId: "createRecord")
        XCTAssertNil(runtime.serverMutation)
        XCTAssertTrue(runtime.pendingMutations.isEmpty)
        XCTAssertEqual(runtime.bindingRecords("items").first?.value("title"), "Temporary task")
        XCTAssertTrue(try studioRuntime(preview: true).bindingRecords("items").isEmpty)
        let ordinary = try studioRuntime()
        XCTAssertNil(ordinary.studioData)
        ordinary.online = true
        ordinary.perform(actionId: "createOpen")
        ordinary.drafts["title"] = "Online task"
        ordinary.perform(actionId: "createRecord")
        XCTAssertNotNil(ordinary.serverMutation)
    }

    func testStudioTemplateCopyAndConflictingDraftWrites() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let builds = root.appendingPathComponent("builds")
        let projects = root.appendingPathComponent("projects")
        defer { try? FileManager.default.removeItem(at: root) }
        var original = DeveloperModuleDraft.new(name: "Tasks", template: "records")
        original.version = "0.1.1"
        original.fields.append(DeveloperField(id: "done", label: "Done", kind: "boolean"))
        original.paragraphs = ["Pick one task."]
        let saved = try DeveloperModuleStore.save(original, replacing: nil, projects: projects, builds: builds)
        var copy = original.asTemplate(named: "Errands")
        XCTAssertEqual(copy.homeTitle, "Errands")
        XCTAssertEqual(copy.version, "0.1.0")
        XCTAssertEqual(copy.fields, original.fields)
        XCTAssertEqual(copy.paragraphs, original.paragraphs)
        XCTAssertNotEqual(copy.moduleId, original.moduleId)
        XCTAssertFalse(ModuleProjectGenerator.permissions(copy).contains { $0.id.contains(original.moduleId) })
        let built = try DeveloperModuleStore.save(copy, replacing: nil, projects: projects, builds: builds)
        XCTAssertNotEqual(saved.frontendSha256, built.frontendSha256)

        let before = copy
        copy.intro = "Before you leave"
        XCTAssertThrowsError(try DeveloperModuleStore.save(copy, replacing: nil, projects: projects, builds: builds))
        XCTAssertThrowsError(try DeveloperModuleStore.save(copy, replacing: original, projects: projects, builds: builds))
        let updated = try DeveloperModuleStore.save(copy, replacing: before, projects: projects, builds: builds)
        XCTAssertThrowsError(try DeveloperModuleStore.save(before, replacing: before, projects: projects, builds: builds))
        let path = builds.appendingPathComponent("\(copy.moduleId)/\(copy.version)/frontend.manifest.json")
        XCTAssertEqual(try Data(contentsOf: path), updated.frontend)
        let originalFile = projects.appendingPathComponent("\(original.moduleId).json")
        XCTAssertEqual(try JSONDecoder().decode(DeveloperModuleDraft.self, from: Data(contentsOf: originalFile)), original)
    }

    func testStudioRestoreChecksTheExactCopyAndUpdatesProductHub() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        let account = UUID().uuidString
        let id = "digital.modula.basic"
        store.accountID = account
        let dev = root.appendingPathComponent("projects")
        store.localDevRoots = [dev]
        let activation = ModuleActivationController(store: ModuleArtifactStore(root: root.appendingPathComponent("cache")))
        store.activation = activation
        func install(_ version: String) async throws {
            let folder = dev.appendingPathComponent(id).appendingPathComponent(version)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.frontend(title: version, version: version).write(to: folder.appendingPathComponent("frontend.manifest.json"))
            store.mergeLocalDevModules()
            let success = await store.install(id, permissions: ["settings:read"])
            XCTAssertTrue(success)
        }
        try await install("0.1.0")
        XCTAssertNil(store.previousStudioBuild(id, account: account))
        try await install("0.1.1")
        let choice = try XCTUnwrap(store.previousStudioBuild(id, account: account))
        XCTAssertEqual(choice.version, "0.1.0")
        try await install("0.1.1")
        XCTAssertEqual(store.previousStudioBuild(id, account: account), choice)
        XCTAssertNil(store.previousStudioBuild(id, account: "another"))
        try await install("0.1.2")
        XCTAssertThrowsError(try store.restoreStudioBuild(choice))
        let current = try XCTUnwrap(store.previousStudioBuild(id, account: account))
        XCTAssertEqual(current.version, "0.1.1")
        try store.restoreStudioBuild(current)
        XCTAssertEqual(store.installations[id]?.version, "0.1.1")
        XCTAssertEqual(activation.active(accountID: account, moduleId: id)?.version, "0.1.1")
        XCTAssertNil(store.previousStudioBuild(id, account: account))
        XCTAssertThrowsError(try store.restoreStudioBuild(current))
        XCTAssertEqual(store.reviewedGrants[id], ["settings:read"])

        // Do not sacrifice another install's incomplete slot to a Studio update.
        let staged = activation.store.slotURL(accountID: account, moduleId: id, slot: .staged)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        let success = await store.install(id, permissions: ["settings:read"])
        XCTAssertFalse(success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertEqual(activation.active(accountID: account, moduleId: id)?.version, "0.1.1")
        XCTAssertEqual(store.installations[id]?.version, "0.1.1")
    }

    func testStudioRestoreRefusesAdditionalPermissionsOrDamagedBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        let account = UUID().uuidString
        let id = "digital.modula.basic"
        let dev = root.appendingPathComponent("projects")
        let activation = ModuleActivationController(store: ModuleArtifactStore(root: root.appendingPathComponent("cache")))
        store.accountID = account
        store.activation = activation
        store.localDevRoots = [dev]
        for version in ["0.1.0", "0.1.1", "0.1.2"] {
            let folder = dev.appendingPathComponent(id).appendingPathComponent(version)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.frontend(title: version, version: version).write(to: folder.appendingPathComponent("frontend.manifest.json"))
            store.mergeLocalDevModules()
            let ok = await store.install(id, permissions: version == "0.1.0" ? ["settings:read"] : [])
            XCTAssertTrue(ok)
            if version == "0.1.1" {
                let choice = try XCTUnwrap(store.previousStudioBuild(id, account: account))
                XCTAssertThrowsError(try store.restoreStudioBuild(choice)) {
                    XCTAssertEqual($0 as? ModuleActivationError, .permissionReviewRequired)
                }
            }
        }
        let choice = try XCTUnwrap(store.previousStudioBuild(id, account: account))
        let previous = activation.store.slotURL(accountID: account, moduleId: id, slot: .previousGood)
        try Data("damaged".utf8).write(to: previous.appendingPathComponent("frontend.manifest.json"))
        XCTAssertThrowsError(try store.restoreStudioBuild(choice))
        XCTAssertEqual(activation.active(accountID: account, moduleId: id)?.version, "0.1.2")
        XCTAssertEqual(store.installations[id]?.version, "0.1.2")
    }

    func testStudioTasksLocalLifecycleAndUpdate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try studioRuntime(directory: root)
        XCTAssertEqual(runtime.viewState, "empty")
        runtime.perform(actionId: "createOpen")
        XCTAssertEqual(runtime.route, "/new")
        runtime.drafts = ["title": "Pick up milk", "done": "true", "labels": "home, errands"]
        runtime.perform(actionId: "createRecord")
        XCTAssertEqual(runtime.route, "/")
        let record = try XCTUnwrap(runtime.bindingRecords("items").first)
        XCTAssertEqual(record.data["done"], .bool(true))
        XCTAssertEqual(record.data["labels"], .array([.string("home"), .string("errands")]))
        runtime.perform(actionId: "openRecord", record: record)
        runtime.perform(actionId: "editOpen")
        XCTAssertEqual(runtime.drafts["title"], "Pick up milk")
        XCTAssertEqual(runtime.currentView?["root"]?["children"]?.array?.last?["action"]?.string, "updateRecord")
        runtime.drafts["title"] = "Pick up bread"
        runtime.perform(actionId: "updateRecord")
        XCTAssertNil(runtime.lastError)
        let updated = try studioRuntime(directory: root, version: "0.1.2")
        XCTAssertEqual(updated.bindingRecords("items").count, 1)
        let revised = try XCTUnwrap(updated.bindingRecords("items").first)
        XCTAssertEqual(revised.id, record.id)
        XCTAssertEqual(revised.revision, 2)
        XCTAssertEqual(revised.value("title"), "Pick up bread")
        updated.perform(actionId: "openRecord", record: revised)
        updated.perform(actionId: "deleteRecord")
        XCTAssertTrue(updated.bindingRecords("items").isEmpty)
        updated.perform(actionId: "openHistory")
        let deleted = try XCTUnwrap(updated.bindingRecords("history").first)
        XCTAssertTrue(deleted.deleted)
        updated.perform(actionId: "restoreRecord", record: deleted)
        updated.open("/")
        XCTAssertEqual(updated.bindingRecords("items").first?.id, record.id)
        updated.perform(actionId: "openSettings")
        updated.reloadStudioData()
        updated.drafts["compactHome"] = "true"
        updated.perform(actionId: "saveSettings")
        XCTAssertNil(updated.pendingSettingsPatch)
        XCTAssertEqual(try studioRuntime(directory: root).studioData?.settings()["compactHome"], .bool(true))
        XCTAssertNil(updated.serverMutation)
        try FileManager.default.removeItem(at: root)
        XCTAssertThrowsError(try updated.studioData?.saveSettings(["compactHome": .bool(false)]))
        XCTAssertEqual(try studioRuntime(directory: root).viewState, "empty")
    }

    func testStudioDataRejectsOtherAccountsStaleEditorsAndMissingGrants() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try studioRuntime(directory: root)
        runtime.perform(actionId: "createOpen")
        runtime.drafts["title"] = "Mine"
        runtime.perform(actionId: "createRecord")
        let row = try XCTUnwrap(runtime.bindingRecords("items").first)
        let user = try studioRuntime(directory: root, account: "bob")
        XCTAssertEqual(user.viewState, "error")
        XCTAssertTrue(user.bindingRecords("items").isEmpty)
        let other = try studioRuntime(directory: root, omit: "records:module.digital.modula.tasks.task:read")
        XCTAssertEqual(other.viewState, "error")
        let reader = try studioRuntime(directory: root, omit: "records:module.digital.modula.tasks.task:write")
        reader.perform(actionId: "deleteRecord", record: row)
        XCTAssertNotNil(reader.lastError)
        XCTAssertNil(reader.serverMutation)
        runtime.perform(actionId: "deleteRecord", record: row)
        let stale = try XCTUnwrap(runtime.studioData)
        XCTAssertThrowsError(try stale.apply(type: "task", family: "record.update", id: row.id,
                                             revision: 1, body: .object(["data": .object([:])])))
        XCTAssertThrowsError(try stale.rows(type: "other"))
        runtime.session.isValid = false
        runtime.reloadStudioData()
        XCTAssertEqual(runtime.viewState, "error")
        XCTAssertTrue(runtime.serverRecords.isEmpty)
        let file = root.appendingPathComponent("studio-data-v1.json")
        let corrupt = Data("invalid".utf8)
        try corrupt.write(to: file)
        let invalid = try studioRuntime(directory: root)
        XCTAssertEqual(invalid.viewState, "error")
        XCTAssertThrowsError(try invalid.studioData?.saveSettings(["compactHome": .bool(false)]))
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }


    func testStudioExistingTasksBuildEditsWithoutDuplicating() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try studioRuntime(directory: root, legacyEditor: true)
        runtime.perform(actionId: "createOpen")
        runtime.drafts["title"] = "Test"
        runtime.perform(actionId: "createRecord")
        let first = try XCTUnwrap(runtime.bindingRecords("items").first)
        runtime.perform(actionId: "openRecord", record: first)
        runtime.perform(actionId: "editOpen")
        runtime.drafts["title"] = "Test again"
        runtime.perform(actionId: "createRecord")
        let reopened = try studioRuntime(directory: root, legacyEditor: true)
        XCTAssertEqual(reopened.bindingRecords("items").map(\.id), [first.id])
        XCTAssertEqual(reopened.bindingRecords("items").first?.value("title"), "Test again")
        XCTAssertNil(runtime.serverMutation)
    }

    func testInAppTemplatesGenerateHostParsableFrontends() throws {
        for template in DeveloperModuleDraft.templates {
            var draft = DeveloperModuleDraft.new(name: "Sample", template: template)
            draft.moduleId = "digital.modula.\(template)"
            draft.version = "0.1.0"
            let generated = ModuleProjectGenerator.generate(draft)
            XCTAssertTrue(generated.issues.isEmpty, "\(template): \(generated.issues.joined(separator: " "))")
            let document = try ProductUIDocument.parse(data: generated.frontend, productId: draft.moduleId, version: draft.version)
            XCTAssertEqual(document.entry, "home", template)
            XCTAssertFalse(document.views.isEmpty, template)
        }
        var edited = DeveloperModuleDraft.new(name: "Tasks", template: "records")
        edited.moduleId = "digital.modula.tasks"
        edited.intro = "Tasks before"
        let before = ModuleProjectGenerator.generate(edited)
        edited.intro = "Tasks after edit"
        edited.version = edited.bumpedVersion()
        let after = ModuleProjectGenerator.generate(edited)
        XCTAssertNotEqual(before.frontendSha256, after.frontendSha256)
        XCTAssertTrue(String(decoding: after.frontend, as: UTF8.self).contains("Tasks after edit"))
        let parsed = try ProductUIDocument.parse(data: after.frontend, productId: "digital.modula.tasks", version: "0.1.1")
        XCTAssertEqual(parsed.releaseVersion, "0.1.1")
        var invalid = edited
        invalid.moduleId = "../evil"
        XCTAssertFalse(ModuleProjectGenerator.validate(invalid).isEmpty)
    }

    func testBrokerDeniesSupportedButUngrantedAndNeverFakesPlaceholders() {
        let manifest = Self.manifest("digital.modula.basic", "0.1.0")
        let none = ModuleSession(manifest: manifest, environment: environment, granted: [])
        for capability in ModuleCapabilityBroker.supported {
            XCTAssertEqual(ModuleCapabilityBroker.invoke(capability, session: none, localOnly: false),
                           "PERMISSION_DENIED", capability)
        }
        XCTAssertEqual(ModuleCapabilityBroker.invoke("unknown.thing", session: none, localOnly: false),
                       "PERMISSION_DENIED")
        // Granted placeholders and other executors' actions: unavailable.
        let all = ModuleSession(manifest: manifest, environment: environment,
                                granted: ModuleCapabilityBroker.supported)
        for capability in ["share", "share.native@1", "biometrics", "secureStorage", "backgroundTask",
                           "localIntelligence", "ui.canvas@1", "ai.generate@1", "backend.records.list",
                           "navigation.open", "identity.userID", "ui.referencePicker@1",
                           "ui.propertyEditor@1", "ui.mediaAttach@1", "haptics.selection"] {
            XCTAssertEqual(ModuleCapabilityBroker.invoke(capability, session: all, localOnly: false),
                           "CAPABILITY_UNAVAILABLE", capability)
        }
        // The two real dispatches, alias-aware in both directions.
        XCTAssertEqual(ModuleCapabilityBroker.invoke("media.picker@1", session: all, localOnly: false), "ok")
        XCTAssertEqual(ModuleCapabilityBroker.invoke("ui.richText.commands@1", session: all, localOnly: false), "ok")
        let alias = ModuleSession(manifest: manifest, environment: environment, granted: ["media.picker@1"])
        XCTAssertEqual(ModuleCapabilityBroker.invoke("mediaPicker", session: alias, localOnly: false), "ok")
        all.isValid = false
        XCTAssertEqual(ModuleCapabilityBroker.invoke("mediaPicker", session: all, localOnly: false),
                       "REQUEST_DENIED")
    }

    func testDeclaredInertUIKeepsVaultFormattingWithoutGrantingSensitive() throws {
        XCTAssertEqual(
            ModuleCapabilityBroker.declaredInertUI(
                required: ["ui.richText@1", "ui.mediaAttach@1"],
                optional: ["ui.richText.commands@1", "ui.reference-picker@1", "media.picker@1",
                           "share.native@1", "ui.canvas@1", "ai.generate@1", "backend.records.list"]),
            ["ui.richText@1", "ui.richText.commands@1", "ui.referencePicker@1"])
        // Through the real runtime init, with a session registry grants left
        // without any ui.* id (the installed Vault shape).
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.1.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"capabilities":{"required":["ui.richText@1"],"optional":["ui.richText.commands@1","media.picker@1","ui.local-intelligence@1"]},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"Vault","root":{"type":"section","children":[]},"states":{}}],"actions":[],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        let document = try ProductUIDocument.parse(data: Data(json.utf8),
                                                   productId: "digital.modula.vault-notes", version: "2.1.0")
        let session = ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.1.0"),
                                    environment: environment, granted: ["backend.records.list"])
        _ = ProductUIRuntime(document: document, session: session, initialPath: "/")
        XCTAssertEqual(ModuleCapabilityBroker.invoke("ui.richText.commands@1", session: session, localOnly: false), "ok")
        // Declared in the frontend is not a picker or intelligence grant.
        XCTAssertEqual(ModuleCapabilityBroker.invoke("media.picker@1", session: session, localOnly: false),
                       "PERMISSION_DENIED")
        XCTAssertEqual(ModuleCapabilityBroker.invoke("ui.local-intelligence@1", session: session, localOnly: true),
                       "PERMISSION_DENIED")
    }

    func testGeneratedProductDeclaresNoLicenceThePublisherNeverChose() throws {
        for template in DeveloperModuleDraft.templates {
            var draft = DeveloperModuleDraft.new(name: "Sample", template: template)
            draft.moduleId = "digital.modula.\(template)"
            let generated = ModuleProjectGenerator.generate(draft)
            XCTAssertTrue(generated.issues.isEmpty, template)
            let product = try JSONDecoder().decode(JSONValue.self, from: generated.product)
            XCTAssertNil(product["licence"], template)
            let text = String(decoding: generated.product, as: UTF8.self)
            XCTAssertFalse(text.contains("declaredByPublisher"), template)
            XCTAssertFalse(text.contains("\"MIT\""), template)
            XCTAssertFalse(text.contains("LICENSE"), template)
        }
    }

    func testShareActionPreparesNativeShareSheet() throws {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.0.2","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"Vault Notes","bindings":[{"id":"note","source":"record.detail","recordType":"note","recordIdParam":"noteId"}],"root":{"type":"section","children":[{"type":"button","text":"Share","action":"shareNote"}]},"states":{}}],"actions":[{"id":"shareNote","family":"share","label":"Share","recordIdBinding":"note"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        let document = try ProductUIDocument.parse(data: Data(json.utf8), productId: "digital.modula.vault-notes", version: "2.0.2")
        let runtime = ProductUIRuntime(document: document, session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.2"), environment: environment), initialPath: "/")
        let record = ProductUIRecord(id: "n1", revision: 2, data: ["title": .string("Hello"), "plainTextProjection": .string("Body text")], deleted: false)
        runtime.serverRecords["note|active"] = [record]
        runtime.selected["note"] = record
        runtime.perform(actionId: "shareNote")
        XCTAssertEqual(runtime.pendingShare?.title, "Hello")
        XCTAssertEqual(runtime.pendingShare?.text, "Body text")
        XCTAssertNil(runtime.lastError)
    }

    func testShareActionWithoutRecordExplainsItself() throws {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.0.2","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"Vault Notes","bindings":[],"root":{"type":"section","children":[{"type":"button","text":"Share","action":"shareNote"}]},"states":{}}],"actions":[{"id":"shareNote","family":"share","label":"Share","recordIdBinding":"note"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        let document = try ProductUIDocument.parse(data: Data(json.utf8), productId: "digital.modula.vault-notes", version: "2.0.2")
        let runtime = ProductUIRuntime(document: document, session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.2"), environment: environment), initialPath: "/")
        runtime.perform(actionId: "shareNote")
        XCTAssertNil(runtime.pendingShare)
        XCTAssertNotNil(runtime.lastError)
    }

    func testSettingsDraftsSeedFromLoadedValues() throws {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.0.2","mode":"declarative","entry":"settings","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/settings","viewId":"settings"}],"views":[{"id":"settings","kind":"settings","title":"Settings","bindings":[{"id":"preferences","source":"settings","settingsKey":"vaultNotes.preferences"}],"root":{"type":"section","children":[{"type":"field","field":{"id":"showWordCount","type":"boolean"}},{"type":"field","field":{"id":"defaultSort","type":"singleSelect"}},{"type":"field","field":{"id":"defaultFolderId","type":"recordReference"}}]},"states":{}}],"actions":[{"id":"saveSettings","family":"settings.update","label":"Save settings","settingsKey":"vaultNotes.preferences"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        let document = try ProductUIDocument.parse(data: Data(json.utf8), productId: "digital.modula.vault-notes", version: "2.0.2")
        let runtime = ProductUIRuntime(document: document, session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.2"), environment: environment), initialPath: "/settings")
        runtime.settingsValues = ["showWordCount": .bool(true), "defaultSort": .string("title")]
        runtime.settingsDefaults = ["showWordCount": .bool(false), "defaultSort": .string("updatedAt"), "defaultFolderId": .string("")]
        runtime.refresh()
        XCTAssertEqual(runtime.drafts["showWordCount"], "true")
        XCTAssertEqual(runtime.drafts["defaultSort"], "title")
        XCTAssertEqual(runtime.drafts["defaultFolderId"], "")
    }

    func testSettingsPatchCoercesBySchemaDefaults() {
        let values = ProductUIRecords.settingsPatch(
            drafts: ["showWordCount": "true", "defaultSort": "title", "autosaveDelayMs": "1200", "unknownKey": "x"],
            fieldIds: ["showWordCount", "defaultSort", "autosaveDelayMs"],
            defaults: ["showWordCount": .bool(false), "defaultSort": .string("updatedAt"), "autosaveDelayMs": .number(500)]
        )
        XCTAssertEqual(values["showWordCount"], .bool(true))
        XCTAssertEqual(values["defaultSort"], .string("title"))
        XCTAssertEqual(values["autosaveDelayMs"], .number(1200))
        XCTAssertNil(values["unknownKey"])
    }

    func testSettingsUpdateQueuesTypedPatchAndErrorsOffline() throws {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","productId":"digital.modula.vault-notes","releaseVersion":"2.0.2","mode":"declarative","entry":"settings","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/settings","viewId":"settings"}],"views":[{"id":"settings","kind":"settings","title":"Settings","bindings":[{"id":"preferences","source":"settings","settingsKey":"vaultNotes.preferences"}],"root":{"type":"section","children":[{"type":"field","field":{"id":"showWordCount","type":"boolean"}}]},"states":{}}],"actions":[{"id":"saveSettings","family":"settings.update","label":"Save settings","settingsKey":"vaultNotes.preferences"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        let document = try ProductUIDocument.parse(data: Data(json.utf8), productId: "digital.modula.vault-notes", version: "2.0.2")
        let runtime = ProductUIRuntime(document: document, session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.0.2"), environment: environment), initialPath: "/settings")
        runtime.settingsDefaults = ["showWordCount": .bool(false)]
        runtime.drafts["showWordCount"] = "true"
        runtime.perform(actionId: "saveSettings")
        XCTAssertEqual(runtime.pendingSettingsPatch, ["showWordCount": .bool(true)])
        XCTAssertNil(runtime.lastError)
        runtime.pendingSettingsPatch = nil
        runtime.online = false
        runtime.perform(actionId: "saveSettings")
        XCTAssertNil(runtime.pendingSettingsPatch)
        XCTAssertNotNil(runtime.lastError)
    }

    func testVaultNotesRC6FixtureParsesAndSatisfiesHost() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let document = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.1.0-rc.6")
        XCTAssertEqual(document.entry, "home")
        XCTAssertEqual(document.views.count, 26)
        XCTAssertEqual(document.actions.count, 71)
        XCTAssertEqual(document.hostRuntimeRange, ">=1.1.0 <2.0.0")
        XCTAssertTrue(SemverRange.satisfies(ModuleRuntimeController.productUIHostVersion, range: document.hostRuntimeRange))
        XCTAssertEqual(
            Set(document.requiredCapabilities),
            ["ui.richText@1", "ui.textTransform@1", "ui.recordRevisions@1", "ui.mediaAttach@1", "ui.mediaOpen@1"]
        )
        XCTAssertTrue(document.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports))
        XCTAssertNotNil(document.view(id: "daily"))
        XCTAssertNotNil(document.view(id: "history"))
        XCTAssertNotNil(document.view(id: "revision"))
        XCTAssertNotNil(document.action(id: "createDailyNote"))
        XCTAssertNotNil(document.action(id: "togglePin"))
        XCTAssertNotNil(document.action(id: "restoreRevision"))
    }

    func testVaultNotesRC6PreparesDeclarativeSession() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modula-vault-rc6-\(UUID().uuidString)", isDirectory: true)
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        _ = try controller.installLocalPackage(
            accountID: "acct-1", moduleId: "digital.modula.vault-notes", version: "2.1.0-rc.6", releaseId: "v-rc6",
            frontend: vault, hostManifest: Self.manifest("digital.modula.vault-notes", "2.1.0-rc.6")
        )
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.setAccount("acct-1")
        runtime.activation = controller
        runtime.installationGate = { _ in .runnable(descriptor: nil) }
        let session = runtime.prepare(moduleID: "digital.modula.vault-notes", environment: environment)
        XCTAssertEqual(session?.runtimeKind, .declarativeProductUI)
        XCTAssertEqual(session?.state, .ready)
    }

    func testVaultNotesRC6TogglePinPreparesPatch() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let document = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.1.0-rc.6")
        let action = try XCTUnwrap(document.action(id: "togglePin"))
        let existing = ProductUIRecord(id: "n1", revision: 3, data: ["pinned": .bool(false)], deleted: false)
        let mutation = ProductUIMutation(
            id: UUID().uuidString, actionId: "togglePin", family: "record.toggle",
            recordType: "note", recordId: "n1", expectedRevision: 3, payload: [:], queuedOffline: false
        )
        let request = try ProductUIRecords.prepare(
            moduleId: "digital.modula.vault-notes", mutation: mutation, action: action, fields: [], existing: existing
        ).get()
        XCTAssertEqual(request.method, "PATCH")
        XCTAssertEqual(request.path, "/v1/modules/digital.modula.vault-notes/records/note/n1")
        XCTAssertEqual(request.body["data"]?["pinned"], .bool(true))
        XCTAssertEqual(request.body["expectedRevision"], .number(3))
    }

    func testVaultNotesRC6CreateTagAppliesSlugTransform() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let document = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.1.0-rc.6")
        let action = try XCTUnwrap(document.action(id: "createTag"))
        let fields = [JSONValue.object(["id": .string("name"), "type": .string("text")])]
        let mutation = ProductUIMutation(
            id: UUID().uuidString, actionId: "createTag", family: "record.create",
            recordType: "tag", recordId: nil, expectedRevision: nil, payload: ["name": "Hello World"], queuedOffline: false
        )
        let request = try ProductUIRecords.prepare(
            moduleId: "digital.modula.vault-notes", mutation: mutation, action: action, fields: fields, existing: nil
        ).get()
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1/modules/digital.modula.vault-notes/records/tag")
        XCTAssertEqual(request.body["data"]?["name"], .string("Hello World"))
        XCTAssertEqual(request.body["data"]?["normalizedName"], .string("hello-world"))
    }

    func testVaultNotesRC6RestoreRevisionPreparesRestore() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let document = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.1.0-rc.6")
        let action = try XCTUnwrap(document.action(id: "restoreRevision"))
        let existing = ProductUIRecord(id: "n1", revision: 5, data: [:], deleted: false)
        let mutation = ProductUIMutation(
            id: UUID().uuidString, actionId: "restoreRevision", family: "record.restore",
            recordType: "note", recordId: "n1", expectedRevision: 5, payload: ["sourceRevision": "3"], queuedOffline: false
        )
        let request = try ProductUIRecords.prepare(
            moduleId: "digital.modula.vault-notes", mutation: mutation, action: action, fields: [], existing: existing
        ).get()
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1/modules/digital.modula.vault-notes/records/note/n1/restore")
        XCTAssertEqual(request.body["expectedRevision"], .number(5))
        XCTAssertEqual(request.body["sourceRevision"], .number(3))
    }

    func testVaultNotesRC6MediaAndRevisionBindingsLoad() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let document = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.1.0-rc.6")
        let history = ProductUIRuntime(
            document: document,
            session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.1.0-rc.6"), environment: environment),
            initialPath: "/note/n1/history"
        )
        history.serverRecords["note|revisions|n1"] = [
            ProductUIRecord(id: "2", revision: 2, data: ["changeSource": .string("update")], deleted: false)
        ]
        history.refresh()
        XCTAssertEqual(history.viewState, "populated")
        XCTAssertEqual(history.records["revisions"]?.count, 1)

        let detail = ProductUIRuntime(
            document: document,
            session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.1.0-rc.6"), environment: environment),
            initialPath: "/note/n1"
        )
        detail.serverRecords["note|active"] = [
            ProductUIRecord(id: "n1", revision: 4, data: ["title": .string("T")], deleted: false)
        ]
        detail.serverRecords["note|media|n1"] = [
            ProductUIRecord(id: "b1", revision: 1, data: ["assetId": .string("a1"), "filename": .string("f.pdf")], deleted: false)
        ]
        detail.refresh()
        XCTAssertEqual(detail.viewState, "populated")
        XCTAssertEqual(detail.records["noteMedia"]?.count, 1)
        XCTAssertEqual(detail.selected["note"]?.id, "n1")
    }

    func testVaultNotesRC6FunctionInvokeDocumentsUnsupportedGap() throws {
        let vault = try Self.fixture("digital.modula.vault-notes-2.1.0-rc.6.frontend.json")
        let document = try ProductUIDocument.parse(data: vault, productId: "digital.modula.vault-notes", version: "2.1.0-rc.6")
        let runtime = ProductUIRuntime(
            document: document,
            session: ModuleSession(manifest: Self.manifest("digital.modula.vault-notes", "2.1.0-rc.6"), environment: environment),
            initialPath: "/daily"
        )
        runtime.perform(actionId: "createDailyNote")
        XCTAssertEqual(runtime.lastError, "This module function is not available on this host.")
        runtime.perform(actionId: "createFromTemplate")
        XCTAssertEqual(runtime.lastError, "This module function is not available on this host.")
    }

    private static func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent(name)
        return try Data(contentsOf: url)
    }

    private static func manifest(_ id: String, _ version: String) -> ModuleManifest {
        ModuleManifest(
            id: id, name: id, version: version, runtime: "declarative", entry: "product-ui",
            permissions: ["backend.records.list", "backend.records.create"],
            minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: ["item"]
        )
    }

    private static func frontend(title: String, productId: String = "digital.modula.basic", version: String = "0.1.0", extra: [String: String] = [:]) -> Data {
        var extraJSON = ""
        for (key, value) in extra { extraJSON += ",\"\(key)\":\"\(value)\"" }
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(productId)","releaseVersion":"\(version)","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"\(title)","bindings":[{"id":"items","source":"record.query","recordType":"item"}],"root":{"type":"section","children":[{"type":"text","text":"\(title)"},{"type":"search","text":"Search"},{"type":"recordList","binding":"items","action":"openRecord","children":[{"type":"recordRow","binding":"items","children":[{"type":"text","binding":"items","valuePath":"title"}]}]},{"type":"button","text":"New","action":"createRecord"}]},"states":{"loading":{"type":"loadingState","text":"Loading"},"empty":{"type":"emptyState","text":"Empty"},"error":{"type":"errorState","text":"Error"}}}],"actions":[{"id":"openRecord","family":"route.open","label":"Open","route":"/"},{"id":"createRecord","family":"record.create","label":"Create","recordType":"item"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}\(extraJSON)}
        """
        return Data(json.utf8)
    }
}
