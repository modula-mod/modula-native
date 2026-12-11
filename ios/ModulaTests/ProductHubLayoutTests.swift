import XCTest
@testable import Modula

final class ProductHubLayoutTests: XCTestCase {
    func testFeaturedPrefersAnInstallableModuleYouDoNotHave() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", installable: true)
        let echo = product("digital.modula.basic-echo", name: "Basic Echo", installable: true)
        let featured = ProductHubCatalogue.featured(in: [notes, echo], installed: [notes.id])
        XCTAssertEqual(featured?.moduleId, echo.moduleId)
    }

    func testFeaturedFallsBackToVaultNotesWhenEverythingInstallableIsInstalled() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", installable: true)
        let echo = product("digital.modula.basic-echo", name: "Basic Echo", installable: false)
        let featured = ProductHubCatalogue.featured(in: [echo, notes], installed: [notes.id])
        XCTAssertEqual(featured?.moduleId, notes.moduleId)
    }

    func testUpdatesRequireBothVersionsAndANewerRegistryRelease() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", installable: true, version: "2.0.2")
        let same = product("digital.modula.basic-echo", name: "Basic Echo", installable: true, version: "1.0.0")
        let unknown = product("digital.modula.browser", name: "Browser", installable: true, version: nil)
        let installations = [
            notes.id: ModuleInstallation(moduleId: notes.id, status: "enabled", version: "2.0.0"),
            same.id: ModuleInstallation(moduleId: same.id, status: "enabled", version: "1.0.0"),
            unknown.id: ModuleInstallation(moduleId: unknown.id, status: "enabled", version: nil),
        ]
        let updates = ProductHubCatalogue.updates(products: [notes, same, unknown], installations: installations)
        XCTAssertEqual(updates.map(\.moduleId), [notes.moduleId])
    }

    func testPurposesComeOnlyFromCatalogueKinds() {
        let products = [
            product("a", name: "A", kind: "module"),
            product("b", name: "B", kind: "module"),
            product("c", name: "C", kind: "game"),
        ]
        let purposes = ProductHubCatalogue.purposes(in: products)
        XCTAssertEqual(purposes.map(\.kind), ["module", "game"])
        XCTAssertEqual(purposes.map(\.count), [2, 1])
        XCTAssertFalse(purposes.contains { $0.title == "Entertainment" })
    }

    func testComingSoonIsOnlyNotInstallable() {
        let ready = product("a", name: "A", installable: true)
        let later = product("b", name: "B", installable: false)
        XCTAssertEqual(ProductHubCatalogue.comingSoon([ready, later]).map(\.id), [later.id])
    }

    func testPlaceholdersAreNotBrowsableRecommendedOrCollected() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", installable: true)
        let crm = product("crm", name: "CRM", installable: false)
        let tasks = product("tasks", name: "Tasks", installable: false)
        let installedLater = product("old", name: "Old", installable: false)
        let all = [crm, notes, tasks, installedLater]
        XCTAssertEqual(ProductHubCatalogue.browsable(all, installed: [installedLater.id]).map(\.id), [notes.id, installedLater.id])
        XCTAssertEqual(ProductHubCatalogue.discoverable(all, installed: [installedLater.id]).map(\.id), [notes.id])
        XCTAssertEqual(ProductHubCatalogue.featured(in: [crm, tasks], installed: [])?.id, nil)
        XCTAssertFalse(ProductHubCollections.make(all).contains { $0.id == "soon" })
        // Still reachable where the label is honest.
        XCTAssertEqual(ProductHubCatalogue.comingSoon(all).map(\.id), [crm.id, tasks.id, installedLater.id])
    }

    func testQueryMatchesNameAndIgnoresOtherKinds() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", kind: "module")
        let game = product("digital.modula.game", name: "Vault Game", kind: "game")
        let matched = ProductHubCatalogue.matching([notes, game], query: "vault", kind: "module")
        XCTAssertEqual(matched.map(\.id), [notes.id])
    }

    private func product(_ id: String, name: String, kind: String = "module", installable: Bool = true, version: String? = "1.0.0") -> CatalogueProduct {
        CatalogueProduct(
            moduleId: id,
            productKind: kind,
            name: name,
            description: "\(name) description",
            publisherId: "modula",
            publisherName: "Modula",
            latestVersion: version,
            status: "published",
            installable: installable,
            platforms: ["ios"],
            betaClassification: nil,
            installability: nil
        )
    }
}


@MainActor
final class ProductHubAccountIsolationTests: XCTestCase {
    /// Seed account data through the local-development path (the pattern
    /// ModuleHostEcosystemTests uses), then verify an account change drops
    /// every account-derived field and re-arms the load flags.
    func testResetForAccountChangeClearsSeededAccountData() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("devmodules-\(UUID().uuidString)", isDirectory: true)
        let v1 = workspace.appendingPathComponent("digital.modula.basic/0.1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: v1, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.0").write(to: v1.appendingPathComponent("frontend.manifest.json"))
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        store.localDevRoots = [workspace]
        store.accountID = "acct-a"
        store.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        store.mergeLocalDevModules()
        let installed = await store.install("digital.modula.basic", permissions: ["settings:register"])
        XCTAssertTrue(installed)
        XCTAssertFalse(store.products.isEmpty)
        XCTAssertFalse(store.installations.isEmpty)
        XCTAssertFalse(store.localDevVersions.isEmpty)
        XCTAssertFalse(store.reviewedGrants.isEmpty)
        store.error = "seeded error"
        store.lifecycleErrors["digital.modula.basic"] = "seeded"

        store.resetForAccountChange()

        XCTAssertTrue(store.products.isEmpty)
        XCTAssertTrue(store.installations.isEmpty)
        XCTAssertTrue(store.listings.isEmpty)
        XCTAssertTrue(store.operations.isEmpty)
        XCTAssertTrue(store.versionLists.isEmpty)
        XCTAssertTrue(store.verifiedDescriptors.isEmpty)
        XCTAssertTrue(store.localDevVersions.isEmpty)
        XCTAssertTrue(store.reviewedGrants.isEmpty)
        XCTAssertTrue(store.lifecycleErrors.isEmpty)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.loaded)
        XCTAssertFalse(store.loading)
    }

    /// A direct switch assigns the new account id first: that assignment alone
    /// must clear the previous account's data and delete its grants file.
    func testAssigningNewAccountClearsPreviousAccountData() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("devmodules-\(UUID().uuidString)", isDirectory: true)
        let v1 = workspace.appendingPathComponent("digital.modula.basic/0.1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: v1, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.0").write(to: v1.appendingPathComponent("frontend.manifest.json"))
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        store.localDevRoots = [workspace]
        store.accountID = "acct-a"
        store.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        store.mergeLocalDevModules()
        let installed = await store.install("digital.modula.basic", permissions: ["settings:register"])
        XCTAssertTrue(installed)
        XCTAssertFalse(store.installations.isEmpty)

        store.accountID = "acct-b"

        XCTAssertEqual(store.accountID, "acct-b")
        XCTAssertTrue(store.products.isEmpty)
        XCTAssertTrue(store.installations.isEmpty)
        XCTAssertTrue(store.reviewedGrants.isEmpty)
        XCTAssertFalse(store.loaded)
    }

    private static func frontend(title: String, productId: String = "digital.modula.basic", version: String = "0.1.0") -> Data {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(productId)","releaseVersion":"\(version)","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"\(title)","bindings":[{"id":"items","source":"record.query","recordType":"item"}],"root":{"type":"section","children":[{"type":"text","text":"\(title)"},{"type":"search","text":"Search"},{"type":"recordList","binding":"items","action":"openRecord","children":[{"type":"recordRow","binding":"items","children":[{"type":"text","binding":"items","valuePath":"title"}]}]},{"type":"button","text":"New","action":"createRecord"}]},"states":{"loading":{"type":"loadingState","text":"Loading"},"empty":{"type":"emptyState","text":"Empty"},"error":{"type":"errorState","text":"Error"}}}],"actions":[{"id":"openRecord","family":"route.open","label":"Open","route":"/"},{"id":"createRecord","family":"record.create","label":"Create","recordType":"item"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        return Data(json.utf8)
    }
}

@MainActor
final class ModulaViewerPositionsAccountIsolationTests: XCTestCase {
    func testResetClearsSavedPositions() {
        let url = URL(string: "https://example.invalid/video.mp4")!
        ModulaViewerPositions.save(42, duration: 120, for: url)
        XCTAssertEqual(ModulaViewerPositions.position(for: url), 42)
        ModulaViewerPositions.reset()
        XCTAssertNil(ModulaViewerPositions.position(for: url))
    }
}
