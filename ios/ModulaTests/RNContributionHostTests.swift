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
    /// A bundle that passes the production rule: the exact Metro
    /// dev=false prelude at byte zero, then module text.
    private func productionBundle(
        _ body: String = "AppRegistry.registerComponent('ModulaContributionRoot', () => Root);"
    ) -> Data {
        Data(("var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=false,process=globalThis.process||{},__METRO_GLOBAL_PREFIX__='';"
              + body).utf8)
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
        let bundle = productionBundle()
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
        let bundle = productionBundle()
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
        let bundle = productionBundle()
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
        production += "AppRegistry.registerComponent('ModulaContributionRoot', () => Root);"
        let data = Data(production.utf8)
        try RNContributionPreparer.validateBundle(data: data, sha256: RNContributionPreparer.digest(data))
    }

    func testArbitraryJavaScriptIsNotAProductionMetroBundle() {
        // Refusing a dev bundle never proved a production one: a
        // hand-written fragment, a banner in front of the prelude and a
        // prelude buried in later text are all refused by name.
        let prelude = "var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=false,"
        for hostile in [
            "AppRegistry.registerComponent('ModulaContributionRoot', () => Root);",
            "// licence banner\n" + prelude + "process={};",
            "var x=1;" + prelude + "process={};",
            prelude.replacingOccurrences(of: "__DEV__=false", with: "__DEV__=0") + "process={};",
        ] {
            let data = Data(hostile.utf8)
            XCTAssertThrowsError(try RNContributionPreparer.validateBundle(
                data: data, sha256: RNContributionPreparer.digest(data)), hostile) {
                XCTAssertEqual($0 as? RNContributionError, .notProductionMetroBundle)
            }
        }
    }

    func testBundleThatNeverNamesTheRootIsRefusedByName() {
        // A real production Metro shape for some other app: it cannot
        // mount the one surface this host asks for, so it is refused at
        // validation instead of blank until the watchdog. Naming the
        // root is necessary, not sufficient; mounting is device proof.
        let other = productionBundle("AppRegistry.registerComponent('SomeOtherApp', () => Root);")
        XCTAssertThrowsError(try RNContributionPreparer.validateBundle(
            data: other, sha256: RNContributionPreparer.digest(other))) {
            XCTAssertEqual($0 as? RNContributionError, .missingContributionRoot)
        }
        XCTAssertTrue(RNContributionPreparer.namesContributionRoot(productionBundle()))
    }

    func testAnotherSurfacesTokenResolvesToNothing() {
        let other = ModuleManifest(
            id: "digital.modula.other", name: "Other", version: "1.0.0",
            runtime: "react-native", entry: "index", permissions: [],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: [])
        let runtime = ModuleRuntimeController(manifests: [manifest(), other])
        let session = runtime.prepare(moduleID: "digital.modula.example", environment: environment)!
        _ = runtime.prepare(moduleID: "digital.modula.other", environment: environment)
        XCTAssertTrue(runtime.session(forToken: session.surfaceToken,
                                      moduleID: "digital.modula.example") === session)
        XCTAssertNil(runtime.session(forToken: session.surfaceToken,
                                     moduleID: "digital.modula.other"),
                     "one contribution cannot speak as another")
        XCTAssertNil(runtime.session(forToken: session.id, moduleID: "digital.modula.example"),
                     "the native session id is never a token")
        XCTAssertNil(runtime.session(forToken: "invented", moduleID: "digital.modula.example"))
    }

    func testSurfaceAsksAndThePlacementDecides() {
        let runtime = ModuleRuntimeController(manifests: [manifest()])
        let session = runtime.prepare(moduleID: "digital.modula.example", environment: environment)!
        // No placement handler: close and resize are refused, not faked.
        XCTAssertFalse(runtime.requestSurfaceClose(session))
        XCTAssertNil(runtime.requestSurfaceResize(session, height: 320))
        var closed = false
        runtime.registerSurfaceHandlers(
            session, close: { closed = true },
            resize: { requested in min(max(requested, 180), 720) })
        XCTAssertEqual(runtime.requestSurfaceResize(session, height: 1_200), 720,
                       "the host clamp, whatever JavaScript asked for")
        XCTAssertTrue(runtime.requestSurfaceClose(session))
        XCTAssertTrue(closed)
    }

    func testTamperedSettingsFileReadsAsNothing() throws {
        let root = temporaryRoot()
        let file = RNContributionSettingsStore.file(accountID: "one", moduleID: "a.mod", root: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let overCap = Dictionary(uniqueKeysWithValues: (0..<65).map { ("k\($0)", JSONValue.number(Double($0))) })
        try JSONEncoder().encode(JSONValue.object(overCap)).write(to: file)
        XCTAssertTrue(RNContributionSettingsStore.read(accountID: "one", moduleID: "a.mod", root: root).isEmpty,
                      "65 keys on disk is not a settings object the bridge stored")
        try JSONEncoder().encode(JSONValue.object(["__proto__": .string("x")])).write(to: file)
        XCTAssertTrue(RNContributionSettingsStore.read(accountID: "one", moduleID: "a.mod", root: root).isEmpty)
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
        let bundle = productionBundle()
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

    // MARK: - records.own@1 governed expansion

    func testRecordsOwnCapabilityIsSupportedButNeverAnAction() {
        XCTAssertTrue(ModuleCapabilityBroker.supported.contains(RecordsOwn.capability))
        XCTAssertFalse(ModuleCapabilityBroker.rnBridgeActions.contains(RecordsOwn.capability),
                       "records.own@1 is a capability, not a bridge action JS can call")
        XCTAssertEqual(RecordsOwn.actions, [
            "backend.records.list", "records.query", "backend.records.get",
            "backend.records.create", "backend.records.update", "backend.records.delete",
        ])
    }

    func testRecordsOwnExpansionIsExactPerCollection() {
        let product = "digital.modula.example"
        let grants = RecordsOwn.expansion(
            productId: product, declaredCollections: ["note", "chapter"],
            grantedPermissions: [
                RecordsOwn.permission(productId: product, collection: "note", access: .read),
                RecordsOwn.permission(productId: product, collection: "chapter", access: .write),
                RecordsOwn.permission(productId: product, collection: "chapter", access: .delete),
                // None of these may expand: loose forms, the legacy
                // storage grant, another product, an undeclared
                // collection, an unreviewed access.
                "records:note:read", "storage:records", "records:*",
                "records:module.digital.modula.other.note:read",
                "records:module.digital.modula.example.secret:read",
                "records:module.digital.modula.example.note:restore",
                "records:module.digital.modula.example.note.extra:read",
            ])
        XCTAssertEqual(grants["note"], ["backend.records.list", "records.query", "backend.records.get"],
                       "read expands to list/query/get only -- no create, update or delete")
        XCTAssertEqual(grants["chapter"], ["backend.records.create", "backend.records.update",
                                           "backend.records.delete"],
                       "write and delete are separate reviewed permissions, neither implies read")
        XCTAssertNil(grants["secret"])
        XCTAssertTrue(RecordsOwn.allows(action: "backend.records.get", collection: "note", grants: grants))
        XCTAssertFalse(RecordsOwn.allows(action: "backend.records.delete", collection: "note", grants: grants),
                       "a read-only collection cannot delete through the capability")
        XCTAssertFalse(RecordsOwn.allows(action: "backend.records.list", collection: "chapter", grants: grants),
                       "write does not imply list")
        XCTAssertFalse(RecordsOwn.allows(action: "backend.records.list", collection: nil, grants: grants))
    }

    func testRecordsOwnPermissionParsingIsClosed() {
        let product = "digital.modula.example"
        XCTAssertEqual(
            RecordsOwn.parsePermission("records:module.digital.modula.example.note:read",
                                       productId: product)?.collection, "note")
        for hostile in [
            "records:module.digital.modula.example.note:read:extra",
            "records:module.digital.modula.example.NOTE:read",
            "records:module.digital.modula.example.note_book:read",
            "records:module.digital.modula.example.:read",
            "records:module.digital.modula.example.note:READ",
            "records:module.digital.modula.example.note:*",
            "records:module.digital.modula.example.note:purge",
            "records:digital.modula.example.note:read",
        ] {
            XCTAssertNil(RecordsOwn.parsePermission(hostile, productId: product), hostile)
        }
        XCTAssertEqual(RecordsOwn.permission(productId: product, collection: "note", access: .delete),
                       "records:module.digital.modula.example.note:delete")
    }

    func testRecordsOwnQueryRefusesMediaRolesAndContinueWatching() {
        let grants = RecordsOwn.expansion(
            productId: "digital.modula.example", declaredCollections: ["note", "chapter"],
            grantedPermissions: ["records:module.digital.modula.example.note:read"])
        let plain = RecordsOwn.queryRequest(
            params: ["collection": "note", "limit": 10], manifest: manifest(), grants: grants)
        XCTAssertEqual(plain?.method, "GET")
        for refused: [String: Any] in [
            ["collection": "note", "mediaRoles": ["poster"]],
            ["collection": "note", "continueWatching": true],
            ["collection": "chapter"],
            ["collection": "note", "recordState": "deleted"],
        ] {
            XCTAssertNil(RecordsOwn.queryRequest(params: refused, manifest: manifest(), grants: grants),
                         "\(refused)")
        }
    }

    func testRecordsOwnCanonicalNormalisation() {
        let row = JSONValue.object([
            "record_id": .string("rec-1"), "collection": .string("note"),
            "schema_ref": .string("digital.modula.example/note@1.0.0"),
            "revision": .number(3), "data": .object(["title": .string("Hi")]),
            "created_at": .string("2026-12-17T10:00:00Z"),
            "updated_at": .string("2026-12-17T11:00:00Z"), "deleted_at": .null,
            "account_id": .string("never-forwarded"), "search_text": .string("hi"),
        ])
        let record = RecordsOwn.normalizedRecord(row, collection: "note")
        XCTAssertEqual(record?["id"]?.string, "rec-1")
        XCTAssertEqual(record?["collection"]?.string, "note")
        XCTAssertEqual(record?["schemaVersion"]?.string, "1.0.0")
        XCTAssertEqual(record?["revision"]?.number, 3)
        XCTAssertEqual(record?["data"]?["title"]?.string, "Hi")
        XCTAssertEqual(record?["createdAt"]?.string, "2026-12-17T10:00:00Z")
        XCTAssertEqual(record?["updatedAt"]?.string, "2026-12-17T11:00:00Z")
        XCTAssertEqual(record?["deletedAt"], .null)
        XCTAssertNil(record?["account_id"], "server-internal row fields never reach JavaScript")
        XCTAssertNil(record?["search_text"])
        // A row for another collection, or one missing an essential
        // field, fails closed instead of being partially rewritten.
        XCTAssertNil(RecordsOwn.normalizedRecord(row, collection: "chapter"))
        var broken = row
        if case .object(var fields) = broken { fields.removeValue(forKey: "revision"); broken = .object(fields) }
        XCTAssertNil(RecordsOwn.normalizedRecord(broken, collection: "note"))

        let page = RecordsOwn.normalizedReply(action: RecordsOwn.list, collection: "note",
            value: .object(["items": .array([row]), "nextCursor": .string("50"), "limit": .number(50)]))
        XCTAssertEqual(page?["items"]?.array?.count, 1)
        XCTAssertEqual(page?["items"]?.array?.first?["id"]?.string, "rec-1")
        XCTAssertEqual(page?["nextCursor"]?.string, "50")
        XCTAssertEqual(page?["limit"]?.number, 50)

        let ack = RecordsOwn.normalizedReply(action: RecordsOwn.delete, collection: "note",
            value: .object(["deleted": .bool(true), "recordId": .string("rec-1"), "revision": .number(4)]))
        XCTAssertEqual(ack?["id"]?.string, "rec-1")
        XCTAssertEqual(ack?["deleted"]?.bool, true)
        XCTAssertNil(ack?["deletedAt"], "the delete ack never fabricates a deletion timestamp")
    }

    func testRecordsOwnAbsentCapabilityGrantsNothing() {
        // No records.own@1 declaration: the session carries no
        // expansion at all, an expansion from no reviewed permissions
        // is empty, and no records action is allowed through it.
        let plain = manifest(permissions: ["diagnostics.ready"])
        let session = ModuleSession(manifest: plain, environment: environment,
                                    granted: ["diagnostics.ready"])
        XCTAssertFalse(session.declaresRecordsOwn)
        XCTAssertTrue(session.recordsOwnGrants.isEmpty)
        XCTAssertTrue(RecordsOwn.expansion(
            productId: plain.id, declaredCollections: plain.collections ?? [],
            grantedPermissions: []).isEmpty)
        XCTAssertFalse(RecordsOwn.allows(action: "backend.records.list", collection: "note",
                                         grants: session.recordsOwnGrants))
    }

    func testRecordsOwnGrantKeepsCapabilityAndExpandsActions() {
        let ownManifest = ModuleManifest(
            id: "digital.modula.example", name: "Example", version: "1.0.0",
            runtime: "react-native", entry: "index",
            permissions: [RecordsOwn.capability,
                          "records:module.digital.modula.example.note:read"],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: ["note", "chapter"])
        let grant = ModulePolicy.grant(manifest: ownManifest, descriptor: nil,
                                       supported: ModuleCapabilityBroker.supported)
        XCTAssertTrue(grant.granted.contains(RecordsOwn.capability),
                      "the capability itself is host-supported; the expansion is the grant")
        let session = ModuleSession(manifest: ownManifest, environment: environment, granted: grant.granted)
        XCTAssertTrue(session.declaresRecordsOwn)
        session.recordsOwnGrants = RecordsOwn.expansion(
            productId: ownManifest.id, declaredCollections: ownManifest.collections ?? [],
            grantedPermissions: ownManifest.permissions)
        XCTAssertTrue(RecordsOwn.allows(action: "records.query", collection: "note",
                                        grants: session.recordsOwnGrants))
        XCTAssertFalse(RecordsOwn.allows(action: "records.query", collection: "chapter",
                                         grants: session.recordsOwnGrants))
    }
}

#if DEBUG
/// The Debug-only local import harness: exact descriptor, digest-exact
/// production bundle, closed permissions, per-account cache, the ordinary
/// runtime gates at open, and clean uninstall / identity purge. Nothing
/// here mounts JS -- that is device proof, still owed.
@MainActor
final class RNLocalImportHarnessTests: XCTestCase {
    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("rn-local-import-\(UUID().uuidString)", isDirectory: true)
    }
    private func activation() -> ModuleActivationController {
        ModuleActivationController(store: ModuleArtifactStore(root: temporaryRoot()))
    }
    private var bundle: Data {
        Data("var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=false,process=globalThis.process||{};AppRegistry.registerComponent('ModulaContributionRoot', () => Root);".utf8)
    }
    private func descriptor(
        id: String = "digital.modula.string-book", sha256: String? = nil,
        permissions: [String] = ["diagnostics.ready", "settings.own", "backend.records.list"],
        collections: [String] = ["racket", "string-job"],
        mutate: (inout [String: JSONValue]) -> Void = { _ in }
    ) throws -> Data {
        var fields: [String: JSONValue] = [
            "contract": .string("modula.rn-local-import"),
            "contractVersion": .string("1"),
            "id": .string(id),
            "name": .string("String Book"),
            "version": .string("0.1.0"),
            "platform": .string("ios"),
            "bundleSha256": .string(sha256 ?? RNContributionPreparer.digest(bundle)),
            "bridgeVersion": .string("0.1.0"),
            "permissions": .array(permissions.map(JSONValue.string)),
            "collections": .array(collections.map(JSONValue.string)),
        ]
        mutate(&fields)
        return try JSONEncoder().encode(JSONValue.object(fields))
    }
    @discardableResult
    private func importBundle(
        _ controller: ModuleActivationController, accountID: String = "one",
        descriptorData: Data? = nil, bundleData: Data? = nil,
        bundledIDs: Set<String> = ["digital.modula.vault-notes"]
    ) throws -> ModuleCachedRelease {
        try RNLocalImportHarness.importBundle(
            descriptorData: try descriptorData ?? descriptor(),
            bundleData: bundleData ?? bundle, accountID: accountID,
            bundledIDs: bundledIDs, activation: controller)
    }

    func testImportEntersTheVerifiedCacheDigestExact() throws {
        let controller = activation()
        let release = try importBundle(controller)
        XCTAssertEqual(release.releaseId, "local:rn:\(RNContributionPreparer.digest(bundle))")
        XCTAssertEqual(release.frontendMediaType, RNContributionPackage.mediaType)
        XCTAssertEqual(release.hostManifest.runtime, "react-native")
        XCTAssertEqual(release.hostManifest.collections, ["racket", "string-job"])
        XCTAssertNil(release.descriptor, "a local import has no registry provenance")
        XCTAssertEqual(try controller.store.frontendData(for: release), bundle)
        XCTAssertEqual(RNLocalImportHarness.imports(accountID: "one", store: controller.store).map(\.moduleId),
                       ["digital.modula.string-book"])
        XCTAssertTrue(RNLocalImportHarness.imports(accountID: "two", store: controller.store).isEmpty,
                      "another identity sees nothing of it")
    }

    func testHostileDescriptorsAndBundlesAreRefused() throws {
        let controller = activation()
        func refused(_ descriptorData: Data, _ bundleData: Data? = nil,
                     bundledIDs: Set<String> = ["digital.modula.vault-notes"]) {
            XCTAssertThrowsError(try importBundle(controller, descriptorData: descriptorData,
                                                  bundleData: bundleData, bundledIDs: bundledIDs))
        }
        // Digest, development bundle, Hermes bytecode.
        refused(try descriptor(sha256: String(repeating: "0", count: 64)))
        let development = Data("var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=true,process={};".utf8)
        refused(try descriptor(sha256: RNContributionPreparer.digest(development)), development)
        let bytecode = Data([0xC6, 0x1F, 0xBC, 0x03, 0xC1, 0x03, 0x19, 0x1F, 0x01])
        refused(try descriptor(sha256: RNContributionPreparer.digest(bytecode)), bytecode)
        // Exact keys, platform, bridge, id shape, version.
        refused(try descriptor { $0["extra"] = .string("x") })
        refused(try descriptor { $0["platform"] = .string("android") })
        refused(try descriptor { $0["bridgeVersion"] = .string("0.2.0") })
        refused(try descriptor(id: "../escape"))
        refused(try descriptor(id: "Digital.Modula.Book"))
        refused(try descriptor { $0["version"] = .string("1.0") })
        refused(try descriptor { $0["name"] = .string(String(repeating: "x", count: 81)) })
        refused(try descriptor(collections: ["../records"]))
        // Closed permissions: Finance, declarative, device services, invented.
        for permission in ["finance.overview", "haptics.confirmation", "ui.richText@1",
                           "mediaPicker", "biometrics", "secureStorage", "backgroundTask",
                           "network.fetch"] {
            XCTAssertThrowsError(
                try importBundle(controller, descriptorData: try descriptor(permissions: [permission]))
            ) { XCTAssertEqual($0 as? RNLocalImportError, .permissionNotAllowed(permission)) }
        }
        // Arbitrary JavaScript is not a production Metro bundle.
        let fragment = Data("AppRegistry.registerComponent('ModulaContributionRoot', () => Root);".utf8)
        XCTAssertThrowsError(try importBundle(
            controller,
            descriptorData: try descriptor(sha256: RNContributionPreparer.digest(fragment)),
            bundleData: fragment))
        // No diagnostics.ready: the surface could never become ready.
        XCTAssertThrowsError(try importBundle(
            controller, descriptorData: try descriptor(permissions: ["settings.own"]))) {
            guard case RNLocalImportError.descriptorInvalid(let field) = $0 else {
                return XCTFail("expected descriptorInvalid, got \($0)")
            }
            XCTAssertTrue(field.contains("diagnostics.ready"))
        }
        // A bundled id and Finance itself can never be shadowed.
        XCTAssertThrowsError(try importBundle(
            controller, descriptorData: try descriptor(id: "digital.modula.vault-notes"))) {
            XCTAssertEqual($0 as? RNLocalImportError, .bundledModuleID("digital.modula.vault-notes"))
        }
        XCTAssertThrowsError(try importBundle(
            controller, descriptorData: try descriptor(id: FinanceBridge.moduleID)))
        XCTAssertThrowsError(try RNLocalImportDescriptor.parse(
            Data(repeating: 0x20, count: RNLocalImportHarness.maximumDescriptorBytes + 1))) {
            XCTAssertEqual($0 as? RNLocalImportError, .descriptorTooLarge)
        }
        XCTAssertTrue(RNLocalImportHarness.imports(accountID: "one", store: controller.store).isEmpty,
                      "a refusal writes nothing")
    }

    func testImportNeverOverwritesARegistryReleaseAndIsBounded() throws {
        let controller = activation()
        let manifest = ModuleManifest(
            id: "digital.modula.string-book", name: "String Book", version: "0.1.0",
            runtime: "react-native", entry: "index", permissions: [],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: [])
        _ = try controller.installLocalPackage(
            accountID: "one", moduleId: manifest.id, version: "0.1.0",
            releaseId: "registry-release-1", frontend: bundle, hostManifest: manifest,
            mediaType: RNContributionPackage.mediaType)
        XCTAssertThrowsError(try importBundle(controller)) {
            XCTAssertEqual($0 as? RNLocalImportError,
                           .existingReleaseNotLocal("digital.modula.string-book"))
        }
        XCTAssertThrowsError(try RNLocalImportHarness.remove(
            moduleID: manifest.id, accountID: "one", activation: controller),
            "the harness never uninstalls a registry release")

        let bounded = activation()
        for index in 0..<RNLocalImportHarness.maximumImports {
            try importBundle(bounded, descriptorData: try descriptor(id: "digital.example.book-\(index)"))
        }
        XCTAssertThrowsError(try importBundle(
            bounded, descriptorData: try descriptor(id: "digital.example.one-more"))) {
            XCTAssertEqual($0 as? RNLocalImportError, .tooManyImports)
        }
        // Re-importing one already here is a replacement, not a ninth module.
        try importBundle(bounded, descriptorData: try descriptor(id: "digital.example.book-0"))
    }

    func testUnreadableSlotBlocksReplacementAndRemovalWithoutLosingActiveImport() throws {
        let controller = activation()
        let current = try importBundle(controller)
        let staged = controller.store.slotURL(accountID: "one", moduleId: current.moduleId, slot: .staged)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        let metadata = staged.appendingPathComponent("release.json")
        let damaged = Data("incomplete".utf8)
        try damaged.write(to: metadata)
        XCTAssertThrowsError(try importBundle(controller)) {
            XCTAssertEqual($0 as? RNLocalImportError, .existingReleaseNotLocal(current.moduleId))
        }
        XCTAssertThrowsError(try RNLocalImportHarness.remove(
            moduleID: current.moduleId, accountID: "one", activation: controller))
        XCTAssertEqual(try Data(contentsOf: metadata), damaged)
        XCTAssertEqual(controller.active(accountID: "one", moduleId: current.moduleId)?.frontendSha256,
                       current.frontendSha256)
    }

    func testBundlePairReviewIsReadOnlyAndRejectsMismatchedFiles() throws {
        let root = temporaryRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let js = root.appendingPathComponent("ios.jsbundle")
        let json = root.appendingPathComponent("ios-local-import.json")
        let data = try descriptor(permissions: ["diagnostics.ready"], collections: [])
        try data.write(to: json)
        try bundle.write(to: js)
        let copy = try StudioLocalCopy.readPair([json, js], placement: .panel)
        XCTAssertEqual(copy.placement, "panel")
        XCTAssertEqual(copy.bundle, bundle)
        XCTAssertEqual(try RNLocalImportDescriptor.parse(copy.descriptor).permissions, ["diagnostics.ready"])
        let zip = root.appendingPathComponent("kit.ZIP")
        XCTAssertThrowsError(try StudioLocalCopy.readPair([zip], placement: .module)) {
            XCTAssertTrue($0.localizedDescription.contains("Unzip"))
        }
        XCTAssertThrowsError(try StudioLocalCopy.readPair([json], placement: .module))
        XCTAssertThrowsError(try StudioLocalCopy.readPair([js, js], placement: .module))
        let changed = bundle + Data("// changed".utf8)
        try changed.write(to: js)
        XCTAssertEqual(try StudioPackage.bytes(js, limit: changed.count), changed)
        XCTAssertThrowsError(try StudioPackage.bytes(js, limit: changed.count - 1))
        XCTAssertThrowsError(try StudioLocalCopy.readPair([js, json], placement: .module)) {
            XCTAssertEqual($0 as? RNLocalImportError,
                .bundleRefused(RNLocalImportHarness.describe(.digestMismatch)), "Unexpected error: \(String(describing: $0))")
        }
        try bundle.write(to: js)
        XCTAssertEqual(try StudioLocalCopy.readPair([js, json], placement: .panel), copy)
        try Data(repeating: 0, count: RNLocalImportHarness.maximumDescriptorBytes + 1).write(to: json)
        XCTAssertThrowsError(try StudioLocalCopy.readPair([js, json], placement: .module))
        XCTAssertEqual(copy.bundle, bundle)
    }

    func testRepeatImportKeepsPreviousBuildAndDetectsPermissionChanges() throws {
        let controller = activation()
        let old = try importBundle(controller)
        let bytes = bundle + Data("// second build".utf8)
        let digest = RNContributionPreparer.digest(bytes)
        let next = try descriptor(sha256: digest, permissions: ["diagnostics.ready"], collections: [])
        let current = try importBundle(controller, descriptorData: next, bundleData: bytes)
        let selected = RNLocalImportActions.Target(release: current)
        let repeated = try importBundle(controller, descriptorData: next, bundleData: bytes)
        XCTAssertEqual(repeated.frontendSha256, digest)
        XCTAssertEqual(controller.store.release(in: .previousGood, accountID: "one",
                                                moduleId: old.moduleId)?.frontendSha256, old.frontendSha256)
        XCTAssertTrue(selected.isCurrent(accountID: "one", activation: controller))
        let changed = try descriptor(sha256: digest, permissions: ["diagnostics.ready", "settings.own"], collections: [])
        _ = try importBundle(controller, descriptorData: changed, bundleData: bytes)
        XCTAssertFalse(selected.isCurrent(accountID: "one", activation: controller))
    }

    func testOpeningLocalImportCannotAlsoUninstallIt() throws {
        let controller = activation()
        let release = try importBundle(controller, descriptorData: try descriptor(
            id: "digital.modula.open-test", permissions: ["diagnostics.ready", "settings.own"], collections: []))
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.activation = controller
        runtime.setAccount("one")
        runtime.installationGate = { _ in .notInstalled }
        let environment = ModuleEnvironment(colorScheme: "light", oled: false,
                                            reduceMotion: false, textScale: 1)
        var actions = RNLocalImportActions()
        for placement in [RNContributionPlacement.module, .panel, .tab, .module] {
            actions.open(release)
            // Even if a List row dispatches both closures, the second loses.
            actions.requestRemoval(release)
            XCTAssertNil(actions.pendingRemoval)
            let target = try XCTUnwrap(actions.opening)
            XCTAssertTrue(target.isCurrent(accountID: runtime.accountID, activation: controller))
            let session = try XCTUnwrap(runtime.prepare(moduleID: target.id, environment: environment,
                                                        placement: placement))
            XCTAssertTrue(session.canMountReactNative)
            XCTAssertEqual(session.rnPackage?.distribution, .localDevelopment)
            XCTAssertEqual(session.placement, placement)
            runtime.unmount(session)
            actions.opening = nil
            let active = try XCTUnwrap(controller.active(accountID: "one", moduleId: release.moduleId))
            XCTAssertEqual(try controller.store.frontendData(for: active), bundle)
        }
        try RNLocalImportHarness.remove(moduleID: release.moduleId, accountID: "one", activation: controller)
        XCTAssertNil(controller.active(accountID: "one", moduleId: release.moduleId))
    }

    func testLocalRemovalCanBeCancelledAndCannotFollowAnAccountOrReleaseChange() throws {
        let controller = activation()
        let release = try importBundle(controller)
        var actions = RNLocalImportActions()
        actions.requestRemoval(release)
        actions.open(release)
        XCTAssertNil(actions.opening)
        let target = try XCTUnwrap(actions.pendingRemoval)
        XCTAssertTrue(target.isCurrent(accountID: "one", activation: controller))
        XCTAssertFalse(target.isCurrent(accountID: nil, activation: controller))
        XCTAssertFalse(target.isCurrent(accountID: "two", activation: controller))
        actions.pendingRemoval = nil
        actions.open(release)
        XCTAssertEqual(actions.opening?.id, release.moduleId)
        XCTAssertEqual(try controller.store.frontendData(for: release), bundle)
        let replacement = bundle + Data("// update".utf8)
        let current = try importBundle(controller, descriptorData: try descriptor(
            sha256: RNContributionPreparer.digest(replacement)), bundleData: replacement)
        XCTAssertFalse(target.isCurrent(accountID: "one", activation: controller))
        XCTAssertEqual(try controller.store.frontendData(for: current), replacement)
    }

    func testLocalImportOpensThroughTheOrdinaryGatesWithoutACatalogueInstallation() throws {
        let controller = activation()
        try importBundle(controller, descriptorData: try descriptor(
            permissions: ["diagnostics.ready", "settings.own", "identity.userID"]))
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.activation = controller
        runtime.setAccount("one")
        runtime.installationGate = { _ in .notInstalled }
        let environment = ModuleEnvironment(colorScheme: "light", oled: false,
                                            reduceMotion: false, textScale: 1)
        let session = try XCTUnwrap(runtime.prepare(
            moduleID: "digital.modula.string-book", environment: environment, placement: .panel))
        XCTAssertEqual(session.runtimeKind, .downloadedReactNative)
        XCTAssertEqual(session.placement, .panel)
        XCTAssertEqual(session.rnPackage?.distribution, .localDevelopment)
        XCTAssertEqual(session.grantedCapabilities,
                       ["diagnostics.ready", "settings.own", "identity.userID"])
        XCTAssertTrue(session.canMountReactNative)
        let prepared = try XCTUnwrap(session.rnPackage?.preparedBundleURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.path))
        XCTAssertFalse(prepared.lastPathComponent == "main.jsbundle",
                       "a separate bundle, never compiled into the app bundle")

        // Settings, then uninstall: releases, settings and prepared code go.
        RNContributionSettingsStore.write(["sort": .string("title")], accountID: "one",
                                          moduleID: "digital.modula.string-book")
        runtime.unmount(session)
        try RNLocalImportHarness.remove(moduleID: "digital.modula.string-book",
                                        accountID: "one", activation: controller)
        XCTAssertTrue(RNLocalImportHarness.imports(accountID: "one", store: controller.store).isEmpty)
        XCTAssertTrue(RNContributionSettingsStore.read(
            accountID: "one", moduleID: "digital.modula.string-book").isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.path))
        XCTAssertNil(runtime.prepare(moduleID: "digital.modula.string-book",
                                     environment: environment),
                     "nothing of it can be prepared after uninstall")
    }

    func testReplacementImportKeepsSettingsAndStagedBytesCount() throws {
        let controller = activation()
        try importBundle(controller)
        RNContributionSettingsStore.write(["sort": .string("title")], accountID: "one",
                                          moduleID: "digital.modula.string-book")
        // A different production bundle for the same module: the release
        // is replaced through the ordinary path and settings.own, which
        // is the relaunch-persistence surface, is not wiped with it.
        var replacement = bundle
        replacement.append(Data("// second build".utf8))
        let release = try importBundle(
            controller,
            descriptorData: try descriptor(sha256: RNContributionPreparer.digest(replacement)),
            bundleData: replacement)
        XCTAssertEqual(release.releaseId, "local:rn:\(RNContributionPreparer.digest(replacement))")
        XCTAssertEqual(RNContributionSettingsStore.read(
            accountID: "one", moduleID: "digital.modula.string-book"),
            ["sort": .string("title")])
        try RNLocalImportHarness.remove(moduleID: "digital.modula.string-book",
                                        accountID: "one", activation: controller)

        // Seven active imports plus one staged-only local release is the
        // bound: staged bytes are still bytes on the device.
        let bounded = activation()
        for index in 0..<(RNLocalImportHarness.maximumImports - 1) {
            try importBundle(bounded, descriptorData: try descriptor(id: "digital.example.book-\(index)"))
        }
        let stagedManifest = ModuleManifest(
            id: "digital.example.staged", name: "Staged", version: "0.1.0",
            runtime: "react-native", entry: "index", permissions: [],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: [])
        _ = try bounded.installLocalPackage(
            accountID: "one", moduleId: stagedManifest.id, version: "0.1.0",
            releaseId: "local:rn:staged", frontend: bundle, hostManifest: stagedManifest,
            mediaType: RNContributionPackage.mediaType, activate: false)
        XCTAssertThrowsError(try importBundle(
            bounded, descriptorData: try descriptor(id: "digital.example.one-more"))) {
            XCTAssertEqual($0 as? RNLocalImportError, .tooManyImports)
        }
    }

    func testIdentityPurgeLeavesNoLocalImportBehind() throws {
        let controller = activation()
        try importBundle(controller)
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.activation = controller
        runtime.setAccount("one")
        runtime.installationGate = { _ in .notInstalled }
        let session = try XCTUnwrap(runtime.prepare(
            moduleID: "digital.modula.string-book",
            environment: ModuleEnvironment(colorScheme: "light", oled: false,
                                           reduceMotion: false, textScale: 1)))
        let prepared = try XCTUnwrap(session.rnPackage?.preparedBundleURL)
        RNContributionSettingsStore.write(["sort": .string("title")], accountID: "one",
                                          moduleID: "digital.modula.string-book")
        // The account-change route: sessions revoked, then every account's
        // module files purged.
        runtime.setAccount("two")
        XCTAssertFalse(session.isValid)
        try controller.store.purgeAllAccounts()
        XCTAssertTrue(RNLocalImportHarness.imports(accountID: "one", store: controller.store).isEmpty)
        XCTAssertTrue(RNLocalImportHarness.imports(accountID: "two", store: controller.store).isEmpty)
        XCTAssertTrue(RNContributionSettingsStore.read(
            accountID: "one", moduleID: "digital.modula.string-book").isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.path),
                       "prepared code does not survive into the next identity")
    }

    func testDownloadedRNGrantsNeverCarryAnotherRuntimesCapabilities() throws {
        // A cached RN manifest written by hand, not through the harness:
        // the runtime still narrows the grant to the bridge vocabulary.
        let controller = activation()
        let manifest = ModuleManifest(
            id: "digital.example.greedy", name: "Greedy", version: "0.1.0",
            runtime: "react-native", entry: "index",
            permissions: ["settings.own", "mediaPicker", "biometrics", "ui.richText@1",
                          "secureStorage", "finance.overview"],
            minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: [])
        _ = try controller.installLocalPackage(
            accountID: "one", moduleId: manifest.id, version: "0.1.0",
            releaseId: "local:rn:greedy", frontend: bundle, hostManifest: manifest,
            mediaType: RNContributionPackage.mediaType)
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.activation = controller
        runtime.setAccount("one")
        runtime.installationGate = { _ in .notInstalled }
        let session = try XCTUnwrap(runtime.prepare(
            moduleID: manifest.id,
            environment: ModuleEnvironment(colorScheme: "light", oled: false,
                                           reduceMotion: false, textScale: 1)))
        XCTAssertEqual(session.grantedCapabilities, ["settings.own"])
        XCTAssertTrue(Set(["mediaPicker", "biometrics", "secureStorage", "finance.overview"])
            .isSubset(of: Set(session.deniedCapabilities)))
    }
}
#endif
