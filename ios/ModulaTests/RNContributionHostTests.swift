import XCTest
@testable import Modula

/// Downloaded RN host core: the store gate, bundle verification, the
/// circuit breaker, revocation epochs and bridge v1 parsing. Hostile JS
/// behaviour of the prelude itself is tested against the exact bundled
/// bytes in runtime/tests/rn-contribution-prelude.test.ts.
@MainActor
final class RNContributionHostTests: XCTestCase {
    private func manifest(permissions: [String] = []) -> ModuleManifest {
        ModuleManifest(id: "digital.modula.example", name: "Example", version: "1.0.0",
                       runtime: "react-native", entry: "index", permissions: permissions,
                       minHostVersion: "0.1.0", minBridgeVersion: "0.1.0",
                       collections: ["note", "chapter"])
    }
    private var environment: ModuleEnvironment {
        ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)
    }
    private func descriptor(releaseID: String, version: String = "1.0.0",
                            frontend: String?) -> ModuleInstallDescriptor {
        func make(_ sha: String) -> ModuleInstallDescriptor {
            var body: [String: JSONValue] = [
                "descriptorVersion": .string("1.0.0"),
                "moduleId": .string("digital.modula.example"),
                "version": .string(version),
                "registryReleaseId": .string(releaseID),
                "descriptorSha256": .string(sha),
                "trust": .object(["revoked": .bool(false), "quarantined": .bool(false)]),
                "permissions": .object(["granted": .array([])]),
            ]
            if let frontend { body["frontend"] = .object(["sha256": .string(frontend)]) }
            return ModuleInstallDescriptor(json: .object(body))!
        }
        return make(make("placeholder").computedSha256!)
    }
    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("rn-host-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: - Store gate

    func testDownloadedCodeIsFailClosed() {
        XCTAssertFalse(RNContributionPolicy.appleDownloadedCodePermission)
        // Release: nothing downloaded runs, local included.
        for distribution in [RNContributionDistribution.localDevelopment, .firstPartyDownloaded, .thirdPartyDownloaded] {
            XCTAssertFalse(RNContributionPolicy.allows(distribution, isDebug: false, applePermission: false),
                           "\(distribution) must not run in a release build")
        }
        // Debug: the developer's own and first-party proof lanes only.
        XCTAssertTrue(RNContributionPolicy.allows(.localDevelopment, isDebug: true, applePermission: false))
        XCTAssertTrue(RNContributionPolicy.allows(.firstPartyDownloaded, isDebug: true, applePermission: false))
        XCTAssertFalse(RNContributionPolicy.allows(.thirdPartyDownloaded, isDebug: true, applePermission: false))
        XCTAssertTrue(RNContributionPolicy.allows(.thirdPartyDownloaded, isDebug: false, applePermission: true))
    }

    // MARK: - Bundle preparation

    func testPreludeIsPrependedToVerifiedBytesOnly() throws {
        let bundle = Data("AppRegistry.registerComponent('ModulaContributionRoot', () => Root);".utf8)
        let prelude = Data("(function(){})();\n".utf8)
        let package = try RNContributionPreparer.prepare(
            data: bundle, moduleID: "../../escape", releaseID: "local:1", version: "1.0.0",
            sha256: RNContributionPreparer.digest(bundle), distribution: .localDevelopment,
            prelude: prelude, cacheRoot: temporaryRoot())
        XCTAssertEqual(try Data(contentsOf: package.preparedBundleURL), prelude + bundle)
        // No package string is a path component.
        XCTAssertFalse(package.preparedBundleURL.path.contains("escape"))
        XCTAssertEqual(package.realmKey, "../../escape@local:1")
    }

    func testHostileBundlesAreRefused() {
        let prelude = Data(";\n".utf8)
        func prepare(_ data: Data, sha: String? = nil) throws -> RNContributionPackage {
            try RNContributionPreparer.prepare(
                data: data, moduleID: "a.mod", releaseID: "local:1", version: "1.0.0",
                sha256: sha ?? RNContributionPreparer.digest(data),
                distribution: .localDevelopment, prelude: prelude, cacheRoot: temporaryRoot())
        }
        XCTAssertThrowsError(try prepare(Data("evil();".utf8), sha: String(repeating: "0", count: 64))) {
            XCTAssertEqual($0 as? RNContributionError, .digestMismatch)
        }
        let bytecode = Data([0xC6, 0x1F, 0xBC, 0x03, 0xC1, 0x03, 0x19, 0x1F, 0x01, 0x02])
        XCTAssertThrowsError(try prepare(bytecode)) {
            XCTAssertEqual($0 as? RNContributionError, .notPlainJavaScript)
        }
        XCTAssertThrowsError(try prepare(Data([0x61, 0x00, 0x62]))) {
            XCTAssertEqual($0 as? RNContributionError, .notPlainJavaScript)
        }
        XCTAssertThrowsError(try prepare(Data())) {
            XCTAssertEqual($0 as? RNContributionError, .empty)
        }
        let huge = Data(repeating: 0x61, count: RNContributionPackage.maximumBundleBytes + 1)
        XCTAssertThrowsError(try prepare(huge)) {
            XCTAssertEqual($0 as? RNContributionError, .tooLarge)
        }
    }

    func testBundledPreludeExists() {
        let prelude = RNContributionPreparer.bundledPrelude()
        XCTAssertNotNil(prelude, "RNContributionPrelude.js must ship in the app bundle")
        XCTAssertTrue(String(data: prelude ?? Data(), encoding: .utf8)?.contains("__turboModuleProxy") == true)
    }

    // MARK: - Breaker, revocation, settings

    func testCircuitBreakerOpensAndRecovers() {
        let breaker = RNContributionCircuitBreaker()
        let start = Date()
        for offset in 0..<3 { breaker.recordFailure("a@1", now: start.addingTimeInterval(Double(offset))) }
        XCTAssertTrue(breaker.isOpen("a@1", now: start.addingTimeInterval(10)))
        XCTAssertFalse(breaker.isOpen("b@1", now: start.addingTimeInterval(10)), "one contribution, not all")
        XCTAssertFalse(breaker.isOpen("a@1", now: start.addingTimeInterval(400)))
    }

    func testRevocationEpochEndsAnOpenSession() {
        let runtime = ModuleRuntimeController(manifests: [manifest()])
        let session = runtime.prepare(moduleID: "digital.modula.example", environment: environment)!
        XCTAssertTrue(runtime.authorize(session))
        runtime.bumpRevocationEpoch(moduleID: "digital.modula.example", releaseID: "bundled")
        XCTAssertFalse(session.isValid)
        XCTAssertFalse(runtime.authorize(session), "a renewed session must not outrun revocation")
        XCTAssertNil(runtime.session(forToken: session.surfaceToken, moduleID: "digital.modula.example"))
    }

    func testRevocationCannotBeUndoneByReopening() {
        let runtime = ModuleRuntimeController(manifests: [manifest()])
        _ = runtime.prepare(moduleID: "digital.modula.example", environment: environment)!
        runtime.bumpRevocationEpoch(moduleID: "digital.modula.example", releaseID: "bundled")
        // A fresh prepare used to copy the new epoch and open happily.
        let reopened = runtime.prepare(moduleID: "digital.modula.example", environment: environment)!
        XCTAssertFalse(reopened.isValid)
        XCTAssertEqual(reopened.state, .unavailable)
        XCTAssertTrue(reopened.error?.contains("withdrawn") == true)
        XCTAssertFalse(runtime.authorize(reopened))
        XCTAssertFalse(reopened.canMountReactNative)
        XCTAssertNil(runtime.sessions[reopened.id], "a revoked session is never registered")
    }

    func testWatchdogFailureStopsAContributionInEveryPlacement() throws {
        let runtime = ModuleRuntimeController(manifests: [manifest()])
        let session = runtime.prepare(moduleID: "digital.modula.example", environment: environment)!
        let bundle = Data("AppRegistry.registerComponent('ModulaContributionRoot', () => Root);".utf8)
        session.rnPackage = try RNContributionPreparer.prepare(
            data: bundle, moduleID: "digital.modula.example", releaseID: "local:1",
            version: "1.0.0", sha256: RNContributionPreparer.digest(bundle),
            distribution: .localDevelopment, placement: .panel,
            prelude: Data(";\n".utf8), cacheRoot: temporaryRoot())
        session.runtimeKind = .downloadedReactNative
        session.placement = .panel
        session.state = .loadingModule
        XCTAssertTrue(session.canMountReactNative)
        runtime.fail(session, message: "The contribution did not become ready. Try again.",
                     countTowardsBreaker: true)
        XCTAssertEqual(session.state, .failed)
        XCTAssertFalse(session.isValid, "failed is stopped, not merely labelled")
        XCTAssertFalse(session.canMountReactNative, "the tab/panel host unmounts it too")
        XCTAssertNil(runtime.sessions[session.id])
        XCTAssertNil(runtime.session(forToken: session.surfaceToken, moduleID: "digital.modula.example"))
    }

    func testDescriptorBindsExactCachedRelease() {
        let digest = String(repeating: "a", count: 64)
        let release = ModuleCachedRelease(
            moduleId: "digital.modula.example", version: "1.0.0", releaseId: "release-1",
            accountID: "one", frontendSha256: digest,
            frontendMediaType: RNContributionPackage.mediaType,
            gameSha256: nil, runtimeSha256: nil, modulePackageSha256: nil,
            hostManifest: manifest(), descriptor: nil, slot: .active,
            directory: temporaryRoot())
        func verify(_ descriptor: ModuleInstallDescriptor) -> ModuleReleaseVerifier.Failure? {
            ModuleReleaseVerifier.verify(moduleID: "digital.modula.example", bundledManifest: nil,
                                         descriptor: descriptor, cachedRelease: release)
        }
        XCTAssertNil(verify(descriptor(releaseID: "release-1", frontend: digest)))
        XCTAssertEqual(verify(descriptor(releaseID: "release-2", frontend: digest)), .releaseBinding)
        XCTAssertEqual(verify(descriptor(releaseID: "release-1", version: "2.0.0", frontend: digest)),
                       .releaseBinding)
        XCTAssertEqual(verify(descriptor(releaseID: "release-1",
                                         frontend: String(repeating: "b", count: 64))),
                       .releaseBinding)
        XCTAssertEqual(verify(descriptor(releaseID: "release-1", frontend: nil)), .releaseBinding,
                       "a descriptor with no frontend digest authorises no code")
    }

    func testGateDescriptorNotCachedCopyDecidesPreparation() throws {
        guard RNContributionPolicy.isDebugBuild else { return }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: temporaryRoot()))
        let bundle = Data("AppRegistry.registerComponent('ModulaContributionRoot', () => Root);".utf8)
        let release = try controller.installLocalPackage(
            accountID: "one", moduleId: "digital.modula.example", version: "1.0.0",
            releaseId: "local:1", frontend: bundle, hostManifest: manifest(),
            mediaType: RNContributionPackage.mediaType)
        XCTAssertThrowsError(try RNContributionPreparer.prepare(
            release: release, store: controller.store,
            descriptor: descriptor(releaseID: "someone-else", frontend: release.frontendSha256),
            prelude: Data(";\n".utf8), cacheRoot: temporaryRoot())) {
            XCTAssertEqual($0 as? RNContributionError, .descriptorMismatch)
        }
        let package = try RNContributionPreparer.prepare(
            release: release, store: controller.store,
            descriptor: descriptor(releaseID: "local:1", frontend: release.frontendSha256),
            prelude: Data(";\n".utf8), cacheRoot: temporaryRoot())
        XCTAssertEqual(package.releaseID, "local:1")
        // An archive pinned onto a cached RN release is re-refused at open.
        var tampered = release
        tampered.gameSha256 = String(repeating: "c", count: 64)
        XCTAssertThrowsError(try RNContributionPreparer.prepare(
            release: tampered, store: controller.store,
            prelude: Data(";\n".utf8), cacheRoot: temporaryRoot())) {
            XCTAssertEqual($0 as? RNContributionError, .incompatibleRelease)
        }
    }

    func testProductionMetroBundlesOnly() throws {
        // metro 0.87.0 getPreludeCode, verbatim first statement.
        let head = "var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__="
        let development = Data((head + "true,process=globalThis.process||{},__METRO_GLOBAL_PREFIX__='';__d(function(){});").utf8)
        XCTAssertThrowsError(try RNContributionPreparer.validateBundle(
            data: development, sha256: RNContributionPreparer.digest(development))) {
            XCTAssertEqual($0 as? RNContributionError, .developmentBundle)
        }
        var production = head + "false,process=globalThis.process||{},__METRO_GLOBAL_PREFIX__='';"
        production += String(repeating: " ", count: 1_200)
        // The development marker as later module text is not a false positive.
        production += "var s='__BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=true,';"
        let data = Data(production.utf8)
        try RNContributionPreparer.validateBundle(data: data, sha256: RNContributionPreparer.digest(data))
    }

    func testShareAndLogHaveTheirOwnCaps() {
        let tracker = ModuleBridgeQuotaTracker()
        let start = Date()
        for _ in 0..<3 {
            XCTAssertTrue(tracker.admit(sessionID: "a", needsSlot: false, action: "share.host", now: start))
        }
        XCTAssertFalse(tracker.admit(sessionID: "a", needsSlot: false, action: "share.host", now: start),
                       "240 data requests is not a share-sheet budget")
        XCTAssertTrue(tracker.admit(sessionID: "a", needsSlot: false, action: "settings.own", now: start),
                      "the share cap does not block other actions")
        for _ in 0..<30 {
            XCTAssertTrue(tracker.admit(sessionID: "b", needsSlot: false, action: "diagnostics.log", now: start))
        }
        XCTAssertFalse(tracker.admit(sessionID: "b", needsSlot: false, action: "diagnostics.log", now: start))
        XCTAssertTrue(tracker.admit(sessionID: "a", needsSlot: false, action: "share.host",
                                    now: start.addingTimeInterval(11)), "caps are per window")
    }

    func testSettingsAreNamespacedAndCapped() {
        let root = temporaryRoot()
        XCTAssertNotNil(RNContributionSettingsStore.write(
            ["sort": .string("title")], accountID: "one", moduleID: "a.mod", root: root))
        XCTAssertEqual(RNContributionSettingsStore.read(accountID: "one", moduleID: "a.mod", root: root),
                       ["sort": .string("title")])
        XCTAssertTrue(RNContributionSettingsStore.read(accountID: "two", moduleID: "a.mod", root: root).isEmpty)
        XCTAssertTrue(RNContributionSettingsStore.read(accountID: "one", moduleID: "b.mod", root: root).isEmpty)
        let huge = ["value": JSONValue.string(String(repeating: "x", count: 70_000))]
        XCTAssertNil(RNContributionSettingsStore.write(huge, accountID: "one", moduleID: "a.mod", root: root),
                     "an oversize write is refused whole, never truncated")
        XCTAssertEqual(RNContributionSettingsStore.read(accountID: "one", moduleID: "a.mod", root: root),
                       ["sort": .string("title")])
        RNContributionSettingsStore.purgeAccount("one", root: root)
        XCTAssertTrue(RNContributionSettingsStore.read(accountID: "one", moduleID: "a.mod", root: root).isEmpty)
    }

    // MARK: - Vocabulary and bridge v1

    func testVocabulariesAreSplit() {
        XCTAssertTrue(ModuleCapabilityBroker.rnBridgeActions.isDisjoint(
            with: ModuleCapabilityBroker.declarativeSupported))
        XCTAssertTrue(ModuleCapabilityBroker.rnBridgeActions.contains("records.query"))
        XCTAssertFalse(ModuleCapabilityBroker.rnBridgeActions.contains("ui.graph@1"))
        XCTAssertFalse(ModuleCapabilityBroker.rnBridgeActions.contains("media.recordImage@1"),
                       "no Fabric host component exists, so no RN media action is advertised")
        XCTAssertTrue(ModuleCapabilityBroker.supported.isSuperset(of: ModuleCapabilityBroker.rnBridgeActions))
    }

    func testRecordsQueryReusesGovernedContract() {
        let request = RNBridgeV1.recordsQueryRequest(params: [
            "collection": "chapter", "limit": 20, "sort": "episode", "direction": "asc",
            "filters": ["storyId": "story-1", "published": true], "mediaRoles": ["poster"],
        ], manifest: manifest())
        XCTAssertEqual(request?.method, "GET")
        XCTAssertTrue(request?.path.hasPrefix("/v1/modules/digital.modula.example/records/chapter?") == true)
        XCTAssertTrue(request?.path.contains("sort=episode") == true)
        XCTAssertTrue(request?.path.contains("mediaRoles=poster") == true)
        XCTAssertTrue(request?.path.contains("filter.storyId=") == true)
        // Filters alone still take the governed path, never a wider legacy list.
        let filtered = RNBridgeV1.recordsQueryRequest(
            params: ["collection": "note", "filters": ["pinned": true]], manifest: manifest())
        XCTAssertTrue(filtered?.path.contains("filter.pinned=true") == true)
        for hostile: [String: Any] in [
            ["collection": "secret"],
            ["collection": "note", "url": "https://example.com"],
            ["collection": "note", "filters": ["x": ["routeParam": "id"]]],
            ["collection": "note", "mediaRoles": ["a", "b", "c", "d", "e"]],
            ["collection": "note", "limit": 10_000],
            ["collection": "note", "sort": "a.b"],
            ["collection": "note", "recordState": "all"],
            ["collection": "note", "cursor": "../1"],
        ] {
            XCTAssertNil(RNBridgeV1.recordsQueryRequest(params: hostile, manifest: manifest()), "\(hostile)")
        }
    }

    func testFunctionInvokeIsOwnReleaseOnly() {
        let request = RNBridgeV1.functionInvokeRequest(params: [
            "functionId": "digital.modula.example.function.note.create-daily",
            "functionVersion": "1.0.0", "input": ["date": "2026-12-15"],
        ], manifest: manifest(), mutationID: "host-mutation")
        XCTAssertEqual(request?.method, "POST")
        XCTAssertTrue(request?.path.contains("/functions/") == true)
        XCTAssertEqual(request?.body?["mutationId"]?.string, "host-mutation")
        for hostile: [String: Any] in [
            ["functionId": "digital.modula.other.function.steal", "functionVersion": "1.0.0", "input": [String: Any]()],
            ["functionId": "create-daily", "functionVersion": "latest", "input": [String: Any]()],
            ["functionId": "create-daily", "functionVersion": "1.0.0", "input": [String: Any](), "url": "https://x"],
            ["functionId": "create-daily", "functionVersion": "1.0.0", "input": ["a.b": 1]],
        ] {
            XCTAssertNil(RNBridgeV1.functionInvokeRequest(params: hostile, manifest: manifest()), "\(hostile)")
        }
    }

    func testMediaIdsNeverReachJavaScript() {
        let reply = JSONValue.object(["items": .array([.object([
            "id": .string("r1"),
            "media": .array([.object([
                "assetId": .string("asset-1"), "bindingId": .string("bind-1"),
                "url": .string("https://example.com/x"), "role": .string("poster"),
                "kind": .string("image"), "width": .number(100),
            ])]),
        ])])])
        let clean = RNBridgeV1.sanitizedForJavaScript(reply)
        let media = clean["items"]?.array?.first?["media"]?.array?.first
        XCTAssertNil(media?["assetId"]); XCTAssertNil(media?["bindingId"]); XCTAssertNil(media?["url"])
        XCTAssertEqual(media?["role"]?.string, "poster")
    }

    func testHostLocalActionsAreExact() {
        XCTAssertEqual(RNBridgeV1.settingsOperation(params: ["operation": "get"]), .get)
        XCTAssertNil(RNBridgeV1.settingsOperation(params: ["operation": "get", "moduleID": "b.mod"]))
        XCTAssertNil(RNBridgeV1.shareText(params: ["text": "hi", "url": "https://example.com"]))
        XCTAssertNotNil(RNBridgeV1.shareText(params: ["text": "A note"]))
        XCTAssertNil(RNBridgeV1.logEntry(params: ["level": "info", "code": "user wrote a secret"]))
        XCTAssertNotNil(RNBridgeV1.logEntry(params: ["level": "warning", "code": "cache.miss"]))
        XCTAssertNil(RNBridgeV1.resizeHeight(params: ["height": true]))
        XCTAssertEqual(RNBridgeV1.resizeHeight(params: ["height": 320]), 320)
    }

    // MARK: - The one bundle contract

    func testBundleContractConstants() {
        XCTAssertEqual(RNContributionPackage.mediaType,
                       "application/vnd.modula.react-native+javascript")
        XCTAssertEqual(RNContributionPackage.componentName, "ModulaContributionRoot")
        XCTAssertEqual(RNContributionPackage.nativeModuleName, "NativeModulaHost")
        XCTAssertEqual(RNContributionPackage.platform, "ios")
        XCTAssertEqual(RNContributionPackage.reactVersion, "19.2.3")
        XCTAssertEqual(RNContributionPackage.reactNativeVersion, "0.87.1")
        XCTAssertEqual(RNContributionPackage.reactNativeWebVersion, "0.22.0")
        // A real full Metro Debug plain-JS bundle measured 4,449,923
        // bytes; the bound must hold a whole React/RN runtime, not an
        // externals-era fragment.
        XCTAssertGreaterThan(RNContributionPackage.maximumBundleBytes, 4_449_923)
        XCTAssertEqual(RNContributionSettingsStore.maximumBytes, 65_536)
        XCTAssertEqual(RNContributionSettingsStore.maximumKeys, 64)
        XCTAssertTrue(RNContributionPackage.productionBundleOnly)
    }

    func testFullMetroBundleStagesAndActivates() throws {
        let controller = ModuleActivationController(
            store: ModuleArtifactStore(root: temporaryRoot()))
        // Metro module maps are full of relative paths; that is code,
        // not traversal, and the host writes one host-owned filename.
        let bundle = Data(("""
            var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=false,process=globalThis.process||{},__METRO_GLOBAL_PREFIX__='';__d(function(g,r){r("../react/index.js");            r("../../react-native/Libraries/Core/InitializeCore.js");            g.AppRegistry.registerComponent("ModulaContributionRoot",function(){return Root;});});
            """).utf8)
        let release = try controller.installLocalPackage(
            accountID: "one", moduleId: "digital.modula.example", version: "1.0.0",
            releaseId: "local:digital.modula.example@1.0.0", frontend: bundle,
            hostManifest: manifest(), mediaType: RNContributionPackage.mediaType)
        XCTAssertEqual(release.frontendMediaType, RNContributionPackage.mediaType)
        XCTAssertEqual(release.hostManifest.runtime, "react-native")
        XCTAssertEqual(release.hostManifest.collections, ["note", "chapter"],
                       "the manifest, not the bundle, declares collections")
        XCTAssertEqual(try controller.store.frontendData(for: release), bundle)
    }

    func testRNStagingRefusesWrongManifestAndUnknownMedia() {
        let controller = ModuleActivationController(
            store: ModuleArtifactStore(root: temporaryRoot()))
        let bundle = Data("AppRegistry.registerComponent('ModulaContributionRoot', () => Root);".utf8)
        let declarative = ModuleManifest(
            id: "digital.modula.example", name: "Example", version: "1.0.0",
            runtime: "declarative", entry: "product-ui", permissions: [],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: ["item"])
        XCTAssertThrowsError(try controller.installLocalPackage(
            accountID: "one", moduleId: "digital.modula.example", version: "1.0.0",
            releaseId: "local:1", frontend: bundle, hostManifest: declarative,
            mediaType: RNContributionPackage.mediaType))
        XCTAssertThrowsError(try controller.installLocalPackage(
            accountID: "one", moduleId: "digital.modula.example", version: "1.0.0",
            releaseId: "local:1", frontend: bundle, hostManifest: manifest(),
            mediaType: "application/javascript"),
            "a media type is never guessed from bytes")
        XCTAssertThrowsError(try controller.installLocalPackage(
            accountID: "one", moduleId: "digital.modula.example", version: "1.0.0",
            releaseId: "local:1", frontend: bundle, hostManifest: manifest(),
            mediaType: "application/vnd.modula.react-native-web+javascript"),
            "the react-native-web bundle is a different artifact; this host refuses its media type")
        let bytecode = Data([0xC6, 0x1F, 0xBC, 0x03, 0xC1, 0x03, 0x19, 0x1F, 0x01])
        XCTAssertThrowsError(try controller.installLocalPackage(
            accountID: "one", moduleId: "digital.modula.example", version: "1.0.0",
            releaseId: "local:1", frontend: bytecode, hostManifest: manifest(),
            mediaType: RNContributionPackage.mediaType))
    }

    func testSettingsExactOperationsAndCaps() {
        XCTAssertEqual(RNBridgeV1.settingsOperation(params: ["operation": "clear"]), .clear)
        XCTAssertNil(RNBridgeV1.settingsOperation(params: ["operation": "clear", "values": [String: Any]()]))
        XCTAssertNil(RNBridgeV1.settingsOperation(params: ["operation": "set"]))
        XCTAssertEqual(RNBridgeV1.settingsOperation(
            params: ["operation": "set", "values": ["sort": "title"]]),
            .set(["sort": .string("title")]))
        let root = temporaryRoot()
        let atCap = Dictionary(uniqueKeysWithValues: (0..<64).map { ("k\($0)", JSONValue.number(Double($0))) })
        XCTAssertNotNil(RNContributionSettingsStore.write(atCap, accountID: "one", moduleID: "a.mod", root: root))
        var overCap = atCap; overCap["k64"] = .number(64)
        XCTAssertNil(RNContributionSettingsStore.write(overCap, accountID: "one", moduleID: "a.mod", root: root),
                     "65 keys refused whole")
        RNContributionSettingsStore.remove(accountID: "one", moduleID: "a.mod", root: root)
        XCTAssertTrue(RNContributionSettingsStore.read(accountID: "one", moduleID: "a.mod", root: root).isEmpty)
    }

    func testRegistryGrantsForDataActions() {
        XCTAssertTrue(ModulePolicy.registryAllows("records.query", granted: ["records:note:read"]))
        XCTAssertFalse(ModulePolicy.registryAllows("records.query", granted: ["records:note:write"]))
        XCTAssertTrue(ModulePolicy.registryAllows("function.invoke", granted: ["functions:register"]))
        XCTAssertFalse(ModulePolicy.registryAllows("function.invoke", granted: ["storage:records"]))
    }
}
