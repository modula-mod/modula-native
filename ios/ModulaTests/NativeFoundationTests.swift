import SwiftUI
import UIKit
import XCTest
@testable import Modula

@MainActor
final class NativeFoundationTests: XCTestCase {
    func testNativeRoutingWithoutRuntime() {
        let coordinator = NavigationCoordinator()
        // Classic tab routing (the Gesture Navigation profile sheet is covered in SpatialNavigationTests).
        coordinator.spatialEnabledOverride = false
        coordinator.open(.productHub(.featured))
        coordinator.open(.productHub(.module("digital.modula.vault-notes", .overview)))
        XCTAssertEqual(coordinator.selectedTab, .modules)
        XCTAssertEqual(coordinator.path(for: .modules), [.productHub(.module("digital.modula.vault-notes", .overview))])
        coordinator.close()
        XCTAssertTrue(coordinator.path(for: .modules).isEmpty)
        coordinator.open(.profile("user-1", .overview))
        // Profile is no longer a bottom-bar tab: it pushes on the current (Modules) stack.
        XCTAssertEqual(coordinator.selectedTab, .modules)
        XCTAssertEqual(coordinator.path(for: .modules).last, .profile("user-1", .overview))
        coordinator.home()
        coordinator.close()
        XCTAssertEqual(coordinator.currentRoute, .home("following"))
    }

    func testIslandBannerMetricsPreferIslandSeedOnTallSafeArea() {
        let island = IslandBannerMetrics.resolve(safeAreaTop: 59, containerWidth: 430)
        XCTAssertEqual(island.style, .island)
        // The true hardware cutout (Andrei's researched
        // dimensions, 2026-12-19): ~125 × 37, not the 168 pt
        // Minimal Live Activity footprint the seed used before.
        XCTAssertEqual(island.seedWidth, 125)
        XCTAssertEqual(island.seedHeight, 37)
        XCTAssertEqual(island.topPadding, 11)
        // The settled body rests at the researched anchor:
        // safe-area top + 8 (RESEARCH-POSITION.md, 2026-12-19).
        XCTAssertEqual(island.settledBodyTop, 67)
        XCTAssertLessThan(island.seedWidth, island.expandedWidth)

        let notch = IslandBannerMetrics.resolve(safeAreaTop: 47, containerWidth: 390)
        XCTAssertEqual(notch.style, .notch)

        let bar = IslandBannerMetrics.resolve(safeAreaTop: 20, containerWidth: 375)
        XCTAssertEqual(bar.style, .bar)
        XCTAssertLessThan(bar.seedHeight, bar.expandedHeight)
    }

    func testIslandGooeyLayoutDripsFromIslandMidMorph() {
        let metrics = IslandBannerMetrics.resolve(safeAreaTop: 59, containerWidth: 430)
        let seed = IslandGooeyLayout.resolve(metrics: metrics, morph: 0, containerWidth: 430)
        XCTAssertFalse(seed.dripVisible)
        XCTAssertFalse(seed.bodyVisible)
        XCTAssertEqual(seed.islandRect.width, 125, accuracy: 0.5)

        let drip = IslandGooeyLayout.resolve(metrics: metrics, morph: 0.22, containerWidth: 430)
        XCTAssertTrue(drip.dripVisible)
        XCTAssertTrue(drip.isConnectedDrip)
        XCTAssertGreaterThan(drip.dripRect.maxY, drip.islandRect.maxY)
        XCTAssertEqual(drip.dripRect.midX, 215, accuracy: 1)
        XCTAssertTrue(drip.neckVisible)

        let expanded = IslandGooeyLayout.resolve(metrics: metrics, morph: 1, containerWidth: 430)
        XCTAssertTrue(expanded.bodyVisible)
        XCTAssertGreaterThan(expanded.bodyWidth, expanded.islandRect.width)
        XCTAssertGreaterThan(expanded.bodyRect.maxY, expanded.islandRect.maxY)
        // Settled, the body rests below the navigation header
        // (the metrics' settledBodyTop, in canvas coordinates) --
        // never in the header band it used to cover -- and the
        // neck still spans from inside the island to inside the
        // body, so the longer drop never detaches it. Every part
        // stays on the cutout's centre axis.
        XCTAssertEqual(expanded.bodyRect.minY, metrics.settledBodyTop - metrics.topPadding, accuracy: 0.5)
        XCTAssertTrue(expanded.neckVisible)
        XCTAssertLessThan(expanded.neckRect.minY, expanded.islandRect.maxY)
        XCTAssertGreaterThan(expanded.neckRect.maxY, expanded.bodyRect.minY)
        XCTAssertEqual(expanded.neckRect.midX, 215, accuracy: 1)
        XCTAssertEqual(expanded.bodyRect.midX, 215, accuracy: 1)
        XCTAssertEqual(expanded.islandRect.midX, 215, accuracy: 1)
    }

    func testIslandGooeyMidMorphSnapshotRendersConnectedDrip() throws {
        let metrics = IslandBannerMetrics.resolve(safeAreaTop: 59, containerWidth: 430)
        let layout = IslandGooeyLayout.resolve(metrics: metrics, morph: 0.28, containerWidth: 430)
        let view = IslandGooeyCanvas(layout: layout)
            .frame(width: 430, height: layout.canvasHeight)
            .background(Color(white: 0.94))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("island-gooey-mid-morph.png")
        try XCTUnwrap(image.pngData()).write(to: url)
        // Prove the drip silhouette exists below the island seed.
        XCTAssertGreaterThan(layout.dripRect.maxY, layout.islandRect.maxY + 4)
        XCTAssertNotNil(
            MetaballBridge.path(
                c1: CGPoint(x: layout.islandRect.midX, y: layout.islandRect.maxY - 8),
                r1: 14,
                c2: CGPoint(x: layout.dripRect.midX, y: layout.dripRect.midY),
                r2: layout.dripRect.width * 0.5
            )
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path)
        print("Island gooey mid-morph snapshot: \(url.path)")
    }

    func testDeviceAppearancePersistence() {
        let name = "modula-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.appearance, .system)
        store.appearance = .oled
        store.flushPendingSave() // writes debounce 200 ms
        XCTAssertEqual(SettingsStore(defaults: defaults).appearance, .oled)
    }

    func testAppearanceV2PersistsAndResetsWithoutOtherDefaults() {
        let name = "modula-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("keep", forKey: "unrelated")
        let store = AppearanceStore(defaults: defaults)
        store.theme = .dark; store.darkStyle = .dim; store.accent = .violet; store.fontFamily = .editorial
        store.textSize = .large; store.density = .comfortable; store.motion = .expressive; store.haptics = .light
        store.contrastTransparency = .higherContrast; store.iconStyle = .filled; store.interfaceShape = .soft; store.moduleBranding = .preferUserAccent
        store.flushPendingSave() // writes debounce 200 ms
        let restored = AppearanceStore(defaults: defaults)
        XCTAssertEqual(restored.darkStyle, .dim); XCTAssertEqual(restored.accent, .violet); XCTAssertEqual(restored.fontFamily, .editorial)
        XCTAssertEqual(restored.textSize, .large); XCTAssertEqual(restored.density, .comfortable); XCTAssertEqual(restored.motion, .expressive)
        XCTAssertEqual(restored.haptics, .light); XCTAssertEqual(restored.contrastTransparency, .higherContrast); XCTAssertEqual(restored.iconStyle, .filled)
        XCTAssertEqual(restored.interfaceShape, .soft); XCTAssertEqual(restored.moduleBranding, .preferUserAccent)
        restored.reset()
        XCTAssertEqual(restored.theme, .system); XCTAssertEqual(restored.accent, .modulaTeal); XCTAssertEqual(defaults.string(forKey: "unrelated"), "keep")
    }

    func testCanonicalRouteRoundTripsAndDefaults() throws {
        let cases = [
            "/home/for-you",
            "/profile/123/modules",
            "/product-hub/module/digital.modula.vault-notes/permissions",
            "/settings/appearance/typography/font-family",
            "/settings/intelligence/models",
            "/settings/personalisation/recommendations",
            "/settings/feed",
            "/settings/safety/reporting",
            "/settings/media/video",
            "/settings/monetisation/plans",
            "/module/digital.modula.vault-notes/note/123"
        ]
        for path in cases {
            let route = try XCTUnwrap(RouteParser.parse(path), path)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route, path)
        }
        XCTAssertEqual(RouteSerializer.serialize(try XCTUnwrap(RouteParser.parse("/home"))), "/home/following")
        XCTAssertEqual(RouteSerializer.serialize(try XCTUnwrap(RouteParser.parse("/discover"))), "/discover/trending")
        XCTAssertEqual(RouteSerializer.serialize(try XCTUnwrap(RouteParser.parse("/activity"))), "/activity/all")
        XCTAssertEqual(RouteSerializer.serialize(try XCTUnwrap(RouteParser.parse("/profile/user-1"))), "/profile/user-1/overview")
        XCTAssertEqual(RouteSerializer.serialize(try XCTUnwrap(RouteParser.parse("/product-hub"))), "/product-hub/featured")
        XCTAssertEqual(RouteSerializer.serialize(try XCTUnwrap(RouteParser.parse("/messages"))), "/messages/inbox")
        XCTAssertEqual(RouteParser.parse("/messages/inbox"), .messages(.inbox))
        XCTAssertEqual(RouteParser.parse("/stories/create"), .stories(.create))
        XCTAssertEqual(RouteParser.parse("/reels"), .reels(.feed))
        XCTAssertEqual(RouteParser.parse("/messages/in-mail/"), .messages(.inMail(.inbox)))
    }

    func testDeepLinksAndModuleLocalPaths() {
        XCTAssertEqual(RouteParser.parse("modula://profile/user-1/modules"), .profile("user-1", .modules))
        XCTAssertEqual(RouteParser.parse("https://modula.digital/module/digital.modula.vault-notes/note/123"), .module("digital.modula.vault-notes", localPath: "/note/123"))
        XCTAssertNil(RouteParser.parse("https://evil.example/module/digital.modula.vault-notes"))
        XCTAssertNil(RouteParser.parse("/module/digital.modula.vault-notes/../settings"))
        XCTAssertNil(RouteParser.parse("/product-hub/module/%2Fetc"))
        XCTAssertNil(RouteParser.parse(String(repeating: "a", count: 2_049)))
    }

    func testRepresentativeGlobalRouteRegistry() throws {
        let routes: [AppRoute] = [
            .auth(.forgotPassword), .discover(.modules), .search(.section(.topics, "swift ui")), .post("post-1", .comments),
            .compose(.carousel), .notification("notification-1"), .profile("user-1", .connections), .me(.links),
            .productHub(.collection(.comingSoon)), .productHub(.category("productivity")), .productHub(.publisher("modula")),
            .productHub(.search("vault")), .productHub(.module("digital.modula.vault-notes", .versionHistory)),
            .settings(.account(.sessions)), .settings(.appearance(.textSize)), .settings(.notifications(.quietHours)),
            .settings(.privacy(.biometrics)), .settings(.modules(.module("digital.modula.vault-notes", .diagnostics))),
            .settings(.dataStorage(.export)), .settings(.accessibility(.motion)), .settings(.features(.experimental)),
            .settings(.updates(.unstable)), .settings(.developer(.featureFlags)), .settings(.about(.licenses)),
            .settings(.intelligence(.models)), .settings(.intelligence(.knowledge)), .settings(.intelligence(.privacy)),
            .settings(.intelligence(.tools)), .settings(.personalisation(.recommendations)), .settings(.chats(.composer)),
            .settings(.audio(.voice)), .settings(.connectors(.root)), .settings(.integrations(.root)),
            .settings(.monetisation(.plans)), .settings(.language(.root)), .settings(.media(.video)),
            .settings(.feed(.root)), .settings(.battery(.root)), .settings(.safety(.reporting)),
            .settings(.camera(.capture)), .settings(.gestures(.root)), .settings(.finder(.root)),
            .settings(.sharing(.root)), .settings(.location(.map)), .settings(.widgets(.gallery)),
            .settings(.labs(.root)), .settings(.photos(.root)), .settings(.network(.root)),
            .settings(.digests(.root)), .settings(.help(.guides)), .settings(.whatsNew(.root)),
            .settings(.creator(.studio)), .settings(.focus(.root)), .settings(.passkeys(.root)),
            .settings(.translate(.root)), .settings(.qrCode(.root)), .settings(.family(.root)),
            .settings(.timeUnits(.root)), .settings(.keyboard(.root)),
            .messages(.new), .messages(.conversation("conversation-1")), .messages(.inbox), .messages(.requests),
            .messages(.inMail(.inbox)), .messages(.inMail(.compose)), .messages(.inMail(.thread("thread-1"))),
            .stories(.root), .stories(.create), .stories(.story("story-1")),
            .reels(.feed), .reels(.reel("reel-1")),
            .developer(.bridge),
            .command, .saved(.root), .saved(.posts), .collections(.root), .collections(.collection("design-1")),
            .drafts(.root), .drafts(.inMail)
        ]
        for route in routes {
            let path = RouteSerializer.serialize(route)
            XCTAssertEqual(RouteParser.parse(path), route, path)
        }
        for invalid in ["/home/unknown", "/settings/appearance/surface", "/settings/appearance/color-family", "/teams", "/teams/create", "/teams/team-1/members", "/auth/nope", "/post//comments"] {
            XCTAssertNil(RouteParser.parse(invalid), invalid)
        }
    }

    func testSanitizedBarDropsStoredTeamsTab() {
        // E-D1: a stored bar still decodes with the legacy teams tab, but
        // sanitizing must drop it — teams is not in barCandidates.
        XCTAssertEqual(AppTab(rawValue: "teams"), .teams)
        let sanitized = AppTab.sanitizedBar([.home, .teams, .discover, .activity])
        XCTAssertFalse(sanitized.contains(.teams))
        XCTAssertEqual(sanitized, [.home, .discover, .activity])
    }

    func testShellChromeAndIndependentTabState() {
        let coordinator = NavigationCoordinator()
        coordinator.open(.post("home-post", .root))
        coordinator.select(.modules)
        coordinator.open(.productHub(.module("digital.modula.vault-notes", .overview)))
        coordinator.select(.home)
        XCTAssertEqual(coordinator.path(for: .home), [.post("home-post", .root)])
        XCTAssertEqual(coordinator.path(for: .modules), [.productHub(.module("digital.modula.vault-notes", .overview))])
        XCTAssertFalse(ShellChromePolicy.policy(for: .module("digital.modula.vault-notes", localPath: nil)).bottomBarVisible)
        XCTAssertTrue(ShellChromePolicy.policy(for: .home("following")).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .auth(.login)).bottomBarVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .settings(.account(.root))).bottomBarVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .settings(.account(.root))).shellAccessoryVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .activity(.all)).shellAccessoryVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .discover(.trending)).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .search(.root(nil))).shellAccessoryVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .messages(.inbox)).bottomBarVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .messages(.inbox)).contextRailVisible)
        XCTAssertFalse(ShellChromePolicy.policy(for: .messages(.inbox)).shellAccessoryVisible)
        XCTAssertTrue(ShellChromePolicy.policy(for: .stories(.story("s1"))).immersive)
        XCTAssertFalse(ShellChromePolicy.policy(for: .reels(.feed)).shellAccessoryVisible)
    }

    func testContextRailLoopShapeStaysEdgeDockedAcrossMorph() {
        let rect = CGRect(x: 0, y: 0, width: 54, height: 236)
        for progress in [CGFloat(0), CGFloat(0.5), CGFloat(1)] {
            let bounds = ModulaRailShape(revealProgress: progress).path(in: rect).boundingRect
            XCTAssertGreaterThanOrEqual(bounds.minX, rect.minX)
            XCTAssertLessThanOrEqual(bounds.maxX, rect.maxX)
            XCTAssertEqual(bounds.minY, rect.minY, accuracy: 0.001)
            XCTAssertEqual(bounds.maxY, rect.maxY, accuracy: 0.001)
        }
    }

    func testInstalledProductStateUsesGreenfieldResponseNotBundlePresence() {
        let response: JSONValue = .array([
            .object(["moduleId": .string("digital.modula.vault-notes"), "status": .string("enabled")]),
            .object(["module_id": .string("digital.modula.tasks"), "status": .string("disabled")])
        ])
        XCTAssertEqual(GreenfieldClient.installedIDs(from: response), ["digital.modula.vault-notes", "digital.modula.tasks"])
        XCTAssertFalse(GreenfieldClient.installedIDs(from: response).contains("modula.runtime-diagnostic"))
    }
}

@MainActor
final class HostBoundaryTests: XCTestCase {
    func testUnknownAndMalformedNavigationRejected() {
        XCTAssertNil(ModulaBridge.route(["route": "execute", "command": "anything"]))
        XCTAssertNil(ModulaBridge.route(["route": "profile", "userId": "../../account"]))
        XCTAssertNil(ModulaBridge.route(["route": "profile", "userId": ""]))
        XCTAssertEqual(ModulaBridge.route(["route": "profile", "userId": "account-1"]), .profile("account-1", .overview))
    }
    func testPreparingAndRevokingDoesNotInitializeReact() {
        let runtime = ModuleRuntimeController()
        let environment = ModuleEnvironment(colorScheme: "dark", oled: true, reduceMotion: true, textScale: 1.3)
        let session = runtime.prepare(moduleID: "modula.runtime-diagnostic", environment: environment)
        XCTAssertNotNil(session)
        XCTAssertEqual(runtime.initializationCount, 0)
        if let session {
            runtime.unmount(session)
            XCTAssertFalse(session.isValid)
            XCTAssertNil(runtime.sessions[session.id])
        }
        XCTAssertEqual(runtime.initializationCount, 0)
    }
    func testMissingSessionAndUnversionedRequestsDenied() {
        ModulaBridge.shared.request("{}") { result in
            XCTAssertTrue(result.contains("REQUEST_DENIED"))
        }
    }
}

@MainActor
final class ModuleAuthorizationTests: XCTestCase {
    func testIdentityExpiryUnmountAndLogoutRejectHostRequests() async throws {
        let runtime = ModuleRuntimeController()
        let bridge = ModulaBridge()
        bridge.runtime = runtime
        let navigation = NavigationCoordinator()
        bridge.navigation = navigation
        let session = try XCTUnwrap(runtime.prepare(moduleID: "modula.runtime-diagnostic", environment: ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)))
        func request(moduleID: String? = nil, params: [String: Any] = [:]) -> String {
            let wire: [String: Any] = ["version": "0.1.0", "surfaceToken": session.surfaceToken, "moduleID": moduleID ?? session.manifest.id, "action": "haptics.selection", "params": params]
            var response = ""
            bridge.request(String(data: try! JSONSerialization.data(withJSONObject: wire), encoding: .utf8)!) { response = $0 }
            return response
        }
        XCTAssertTrue(request(moduleID: "digital.modula.vault-notes").contains("REQUEST_DENIED"))
        XCTAssertTrue(request(params: ["unexpected": true]).contains("INVALID_PAYLOAD"))
        session.expiresAt = .distantPast
        XCTAssertTrue(request().contains("SESSION_EXPIRED"))
        XCTAssertEqual(session.state, .expired)
        session.expiresAt = .distantFuture
        runtime.unmount(session)
        XCTAssertTrue(request().contains("REQUEST_DENIED"))
        runtime.setAccount("fixture-account")
        let signedIn = try XCTUnwrap(runtime.prepare(moduleID: "modula.runtime-diagnostic", environment: session.environment))
        XCTAssertTrue(runtime.authorize(signedIn))
        runtime.setAccount(nil)
        XCTAssertFalse(runtime.authorize(signedIn))
        XCTAssertEqual(runtime.initializationCount, 0)
    }
    func testBackendRejectsURLInjectionCrossCollectionAndBadRevision() {
        let manifest = ModuleManifest(id: "digital.modula.vault-notes", name: "Vault", version: "1.7.0", runtime: "react-native", entry: "vault", permissions: [], minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: ["note"])
        XCTAssertNil(ModuleBackendRequest.parse(action: "backend.records.list", params: ["collection": "note", "url": "https://example.com"], manifest: manifest))
        XCTAssertNil(ModuleBackendRequest.parse(action: "backend.records.list", params: ["collection": "account"], manifest: manifest))
        for revision: Any in [true, -1, 1.5, "1"] {
            XCTAssertNil(ModuleBackendRequest.parse(action: "backend.records.delete", params: ["collection": "note", "recordID": "note-1", "expectedRevision": revision], manifest: manifest))
        }
        XCTAssertEqual(ModuleBackendRequest.parse(action: "backend.records.list", params: ["collection": "note"], manifest: manifest)?.method, "GET")
    }

    func testRecordListAcceptsSearchAndSortFromAClosedVocabulary() throws {
        let manifest = ModuleManifest(id: "digital.modula.vault-notes", name: "Vault", version: "1.7.0", runtime: "react-native", entry: "vault", permissions: [], minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: ["note"])
        func path(_ params: [String: Any]) -> String? {
            ModuleBackendRequest.parse(action: "backend.records.list", params: params, manifest: manifest)?.path
        }
        let base = "/v1/modules/digital.modula.vault-notes/records/note"
        XCTAssertEqual(path(["collection": "note"]), "\(base)?limit=50&recordState=active&sort=updatedAt&direction=desc")
        XCTAssertEqual(path(["collection": "note", "sort": "title"]), "\(base)?limit=50&recordState=active&sort=title&direction=asc")
        XCTAssertEqual(path(["collection": "note", "sort": "createdAt", "direction": "asc", "cursor": "50"]),
                       "\(base)?limit=50&recordState=active&sort=createdAt&direction=asc&cursor=50")
        // Search text can't smuggle extra query parameters.
        XCTAssertEqual(path(["collection": "note", "query": " a&recordState=deleted+é "]),
                       "\(base)?limit=50&recordState=active&sort=updatedAt&direction=desc&q=a%26recordState%3Ddeleted%2B%C3%A9")
        XCTAssertEqual(path(["collection": "note", "query": "  "]), "\(base)?limit=50&recordState=active&sort=updatedAt&direction=desc")
        XCTAssertNil(path(["collection": "note", "sort": "data.secret"]))
        XCTAssertNil(path(["collection": "note", "direction": "sideways"]))
        XCTAssertNil(path(["collection": "note", "query": String(repeating: "x", count: 201)]))
        XCTAssertNil(path(["collection": "note", "query": "a\nb"]))
        XCTAssertNil(path(["collection": "note", "query": 3]))
        XCTAssertNil(path(["collection": "note", "limit": "500"]))
    }

    func testJavaScriptInitialPropertiesContainNoCredential() throws {
        let runtime = ModuleRuntimeController()
        runtime.setAccount("account-identifier")
        let session = try XCTUnwrap(runtime.prepare(
            moduleID: "digital.modula.vault-notes",
            environment: ModuleEnvironment(colorScheme: "dark", oled: true, reduceMotion: true, textScale: 1.2)
        ))
        let properties = runtime.initialProperties(for: session)
        XCTAssertEqual(Set(properties.keys), ["surfaceToken", "moduleID", "bridgeVersion", "environment", "userID", "signedIn", "initialPath", "placement", "lifecycle", "eventSequence"])
        XCTAssertTrue(properties["userID"] is NSNull, "userID requires the identity.userID capability")
        XCTAssertNil(properties["sessionID"], "the native session ID never reaches JavaScript")
        let wire = String(data: try JSONSerialization.data(withJSONObject: properties), encoding: .utf8)!.lowercased()
        for forbidden in ["password", "accesstoken", "refreshtoken", "authorization", "bearer", "cookie", "keychain"] {
            XCTAssertFalse(wire.contains(forbidden), "Initial module properties contained forbidden credential material")
        }
    }

    func testUnknownModuleAndReduceMotionEnvironmentAreSafe() {
        let runtime = ModuleRuntimeController()
        XCTAssertNil(runtime.prepare(moduleID: "digital.modula.unknown", environment: ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)))
        let session = runtime.prepare(moduleID: "digital.modula.vault-notes", environment: ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1))
        XCTAssertNotNil(session)
        if let session {
            runtime.update(ModuleEnvironment(colorScheme: "dark", oled: true, reduceMotion: true, textScale: 1.3), session: session)
            XCTAssertTrue(session.environment.reduceMotion)
            XCTAssertEqual(session.environment.colorScheme, "dark")
            XCTAssertTrue(session.environment.oled)
        }
        XCTAssertEqual(runtime.initializationCount, 0)
    }
}

@MainActor
final class GreenfieldBridgeIntegrationTests: XCTestCase {
    private struct Fixture: Decodable {
        let apiURL: String
        let email: String
        let password: String
    }
    private struct BridgeEnvelope: Decodable {
        let ok: Bool
        let data: JSONValue?
        let error: BridgeError?
        struct BridgeError: Decodable { let code: String }
    }

    func testRealVaultCRUDThroughAuthenticatedSwiftBridge() async throws {
        let secretPath = try XCTUnwrap(
            ProcessInfo.processInfo.environment["N1_SECRET_FILE"]
                ?? Bundle.main.object(forInfoDictionaryKey: "N1SecretFilePath") as? String
                ?? "/Users/msjoy/Developer/modula-native/.env.n1.local"
        )
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: secretPath)))
        // Prefer the Cloudflare N1 edge when the fixture points at the local TLS tunnel:
        // simulator unit tests do not install the development CA by default.
        let preferredURL: URL = {
            if let local = URL(string: fixture.apiURL),
               let host = local.host,
               host == "localhost" || host == "127.0.0.1",
               let edge = URL(string: "https://native-n1.modula.digital") {
                return edge
            }
            return URL(string: fixture.apiURL) ?? URL(string: "https://native-n1.modula.digital")!
        }()
        let client = GreenfieldClient(baseURL: preferredURL)
        let account: GreenfieldAccount
        do {
            account = try await client.signIn(email: fixture.email, password: fixture.password)
        } catch {
            throw XCTSkip("N1 fixture unreachable for bridge integration: \(error.localizedDescription)")
        }

        let runtime = ModuleRuntimeController()
        runtime.setAccount(account.accountId)
        let navigation = NavigationCoordinator()
        let bridge = ModulaBridge()
        bridge.runtime = runtime
        bridge.navigation = navigation
        bridge.client = client
        let session = try XCTUnwrap(runtime.prepare(
            moduleID: "digital.modula.vault-notes",
            environment: ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)
        ))

        let initial = try await call(bridge, session, action: "backend.records.list", params: ["collection": "note"])
        let initialItems = try items(initial)
        XCTAssertGreaterThanOrEqual(initialItems.filter { $0["data"]?["title"]?.string?.hasPrefix("N1 Fixture ") == true }.count, 4)

        let invalid = await rawCall(bridge, session, action: "backend.records.get", params: ["collection": "note", "recordID": "missing-note"])
        XCTAssertFalse(invalid.ok)
        XCTAssertEqual(invalid.error?.code, "BACKEND_NOT_FOUND", "a missing record maps to a stable code, never backend text")
        let recoveredList = try await call(bridge, session, action: "backend.records.list", params: ["collection": "note"])
        XCTAssertNotNil(recoveredList["items"])

        let title = "N1 Swift Bridge \(UUID().uuidString.prefix(8))"
        let created = try await call(bridge, session, action: "backend.records.create", params: [
            "collection": "note",
            "data": note(title: title, text: "Created through the authenticated Swift host bridge.")
        ])
        let recordID = try XCTUnwrap(created["record_id"]?.string)
        let revision = try integer(created["revision"])

        let read = try await call(bridge, session, action: "backend.records.get", params: ["collection": "note", "recordID": recordID])
        XCTAssertEqual(read["data"]?["title"]?.string, title)

        let editedTitle = "\(title) edited"
        let updated = try await call(bridge, session, action: "backend.records.update", params: [
            "collection": "note", "recordID": recordID, "expectedRevision": revision,
            "data": note(title: editedTitle, text: "The persisted edit also travelled through Swift.")
        ])
        let updatedRevision = try integer(updated["revision"])
        let reloaded = try await call(bridge, session, action: "backend.records.get", params: ["collection": "note", "recordID": recordID])
        XCTAssertEqual(reloaded["data"]?["title"]?.string, editedTitle)

        _ = try await call(bridge, session, action: "backend.records.delete", params: [
            "collection": "note", "recordID": recordID, "expectedRevision": updatedRevision
        ])
        let final = try await call(bridge, session, action: "backend.records.list", params: ["collection": "note"])
        XCTAssertFalse(try items(final).contains { $0["record_id"]?.string == recordID })

        runtime.unmount(session)
        let rejected = await rawCall(bridge, session, action: "backend.records.list", params: ["collection": "note"])
        XCTAssertFalse(rejected.ok)
        XCTAssertEqual(rejected.error?.code, "REQUEST_DENIED")
        // Keep the valid Keychain session for the RN UI acceptance that follows.
    }

    private func call(_ bridge: ModulaBridge, _ session: ModuleSession, action: String, params: [String: Any]) async throws -> JSONValue {
        let result = await rawCall(bridge, session, action: action, params: params)
        guard result.ok, let data = result.data else {
            XCTFail("Bridge request rejected with \(result.error?.code ?? "missing error")")
            throw APIError.invalidResponse
        }
        return data
    }

    private func rawCall(_ bridge: ModulaBridge, _ session: ModuleSession, action: String, params: [String: Any]) async -> BridgeEnvelope {
        let request: [String: Any] = [
            "version": ModuleRuntimeController.bridgeVersion,
            "moduleID": session.manifest.id,
            "surfaceToken": session.surfaceToken,
            "action": action,
            "params": params
        ]
        let wire = String(data: try! JSONSerialization.data(withJSONObject: request), encoding: .utf8)!
        return await withCheckedContinuation { continuation in
            bridge.request(wire) { response in
                continuation.resume(returning: try! JSONDecoder().decode(BridgeEnvelope.self, from: Data(response.utf8)))
            }
        }
    }

    private func note(title: String, text: String) -> [String: Any] {
        [
            "title": title,
            "document": ["schemaVersion": "1.0.0", "blocks": [["id": "block-1", "type": "paragraph", "text": text]]],
            "plainTextProjection": text,
            "tagIds": [], "pinned": false, "favourite": false, "archived": false,
            "dataSchemaVersion": "1.0.0"
        ]
    }

    private func items(_ value: JSONValue) throws -> [[String: JSONValue]] {
        guard case .array(let values) = value["items"] else { throw APIError.invalidResponse }
        return try values.map {
            guard case .object(let object) = $0 else { throw APIError.invalidResponse }
            return object
        }
    }

    private func integer(_ value: JSONValue?) throws -> Int {
        guard case .number(let number) = value, number.rounded() == number else { throw APIError.invalidResponse }
        return Int(number)
    }
}

/// Finds 314 + 317 + 333. Lives in this file because the Xcode project file
/// is owned by several open pull requests, so this slice adds no new file.
/// Ratios were computed independently with the WCAG relative-luminance
/// formula before being written here.
@MainActor
final class AppearanceCustomisationTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "appearance.customisation.\(UUID().uuidString)")!
    }

    private func seed(_ defaults: UserDefaults, extra: String = "") {
        let blob = """
        {"theme":"dark","darkStyle":"oled","accent":"coral","fontFamily":"system","textSize":"standard","appIcon":"default","density":"standard","motion":"standard","haptics":"standard","contrastTransparency":"standard","iconStyle":"balanced","interfaceShape":"balanced","moduleBranding":"blend"\(extra)}
        """
        defaults.set(blob.data(using: .utf8)!, forKey: "modula.native.appearance.v2")
    }

    func testContrastRatioMatchesKnownValues() {
        XCTAssertEqual(AppearanceStore.contrastRatio("#000000", "#FFFFFF") ?? 0, 21, accuracy: 0.001)
        XCTAssertEqual(AppearanceStore.contrastRatio("#FFFF00", "#FFFFFF") ?? 0, 1.074, accuracy: 0.01)
        XCTAssertEqual(AppearanceStore.contrastRatio("#000000", "#1C1F24") ?? 0, 1.271, accuracy: 0.01)
        XCTAssertNil(AppearanceStore.contrastRatio("nope", "#FFFFFF"))
        // Every named swatch the app ships clears the floor on both canvases,
        // so the check can never refuse Modula's own palette.
        for accent in AppearanceStore.Accent.allCases {
            XCTAssertTrue(AppearanceStore.isReadableAccent(hex: accent.hex), accent.rawValue)
        }
    }

    func testUnreadableWheelColourIsRefusedAndLiveAccentUnchanged() {
        let store = AppearanceStore(defaults: makeDefaults())
        for hex in ["#FFFF00", "#FFFFFF", "#000000", "#101216", "nope"] {
            XCTAssertFalse(store.selectCustomAccent(hex: hex), hex)
            XCTAssertNil(store.customAccentHex, hex)
            XCTAssertEqual(store.liveAccentHex, AppearanceStore.Accent.modulaTeal.hex)
        }
        XCTAssertTrue(store.selectCustomAccent(hex: "2e7d6b"))
        XCTAssertEqual(store.customAccentHex, "#2E7D6B")
        // The module-environment bug: the one live value is the wheel colour,
        // not the named swatch underneath it.
        XCTAssertEqual(store.liveAccentHex, "#2E7D6B")
        XCTAssertFalse(store.selectCustomAccent(hex: "#FFFF00"))
        XCTAssertEqual(store.liveAccentHex, "#2E7D6B", "a refusal keeps the last good colour")
        store.selectNamedAccent(.violet)
        XCTAssertEqual(store.liveAccentHex, AppearanceStore.Accent.violet.hex)
    }

    func testStoredColourFromBeforeTheFloorIsNotSilentlyRewritten() {
        let defaults = makeDefaults()
        seed(defaults, extra: ",\"customAccentHex\":\"#FFFF00\"")
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.customAccentHex, "#FFFF00")
        XCTAssertEqual(store.liveAccentHex, "#FFFF00")
    }

    func testProgressAndWritingPersistAndResetWithAppearance() {
        let defaults = makeDefaults()
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.progressStyle, .plain)
        XCTAssertEqual(store.writingSurface, .standard)
        store.progressStyle = .threads
        store.writingSurface = .typewriter
        store.flushPendingSave()
        let restored = AppearanceStore(defaults: defaults)
        XCTAssertEqual(restored.progressStyle, .threads)
        XCTAssertEqual(restored.writingSurface, .typewriter)
        restored.reset()
        XCTAssertEqual(restored.progressStyle, .plain)
        XCTAssertEqual(restored.writingSurface, .standard)
        XCTAssertEqual(AppearanceStore(defaults: defaults).progressStyle, .plain)
    }

    func testOlderAndFutureBlobsFallBackWithoutLosingAppearance() {
        let older = makeDefaults()
        seed(older)
        let olderStore = AppearanceStore(defaults: older)
        XCTAssertEqual(olderStore.progressStyle, .plain)
        XCTAssertEqual(olderStore.writingSurface, .standard)
        XCTAssertEqual(olderStore.accent, .coral)

        // A value this build does not know must cost that one dial, never the
        // whole snapshot — downgrading is a right, not a reset.
        let future = makeDefaults()
        seed(future, extra: ",\"progressStyle\":\"liquid\",\"writingSurface\":\"chalk\"")
        let futureStore = AppearanceStore(defaults: future)
        XCTAssertEqual(futureStore.progressStyle, .plain)
        XCTAssertEqual(futureStore.writingSurface, .standard)
        XCTAssertEqual(futureStore.theme, .dark)
        XCTAssertEqual(futureStore.accent, .coral)
    }

    func testProgressFractionIsClampedAndNeverInvented() {
        XCTAssertEqual(AppearanceProgressView.clamped(0.6), 0.6)
        XCTAssertEqual(AppearanceProgressView.clamped(-0.5), 0)
        XCTAssertEqual(AppearanceProgressView.clamped(1.5), 1)
        XCTAssertEqual(AppearanceProgressView.clamped(.nan), 0)
        XCTAssertEqual(AppearanceProgressView.clamped(.infinity), 0)
    }

    func testWritingSurfacesNameTheirOwnDesignAndStayReadable() {
        XCTAssertEqual(AppearanceStore.WritingSurface.standard.fontDesign(appDesign: .rounded), .rounded)
        XCTAssertEqual(AppearanceStore.WritingSurface.paper.fontDesign(appDesign: .rounded), .serif)
        XCTAssertEqual(AppearanceStore.WritingSurface.typewriter.fontDesign(appDesign: .rounded), .monospaced)
        XCTAssertNil(AppearanceStore.WritingSurface.standard.background(scheme: .light))
        XCTAssertNotEqual(
            AppearanceStore.WritingSurface.paper.background(scheme: .light),
            AppearanceStore.WritingSurface.paper.background(scheme: .dark),
            "cream paper under white dark-mode text would be unreadable"
        )
        XCTAssertGreaterThan(AppearanceStore.contrastRatio("#000000", "#F7F0E1") ?? 0, 14)
        XCTAssertGreaterThan(AppearanceStore.contrastRatio("#FFFFFF", "#2A251D") ?? 0, 14)
    }
}

// MARK: - Toast Undo, reachable and held (council session 2)
//
// The presenters themselves need a phone and VoiceOver; what is pinned
// here is every decision underneath them -- which toasts are timed, which
// are held, and what a held toast does to the ones behind it.

@MainActor
final class ModulaToastAccessibilityTests: XCTestCase {
    private func toast(_ message: String, action: Bool = false) -> ModulaToast {
        let undo: (@MainActor () -> Void)?; if action { undo = {} } else { undo = nil }
        return ModulaToast(message: message, symbol: "eye.slash", tone: .info,
                           actionTitle: action ? "Undo" : nil, action: undo)
    }

    func testActionToastIsHeldUntimedWhileAssistiveTechRuns() {
        XCTAssertNil(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: true, voiceOverRunning: true, switchControlRunning: false))
        XCTAssertNil(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: true, voiceOverRunning: false, switchControlRunning: true))
        XCTAssertNil(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: true, voiceOverRunning: true, switchControlRunning: true))
    }

    func testTimersAreUnchangedOtherwise() {
        // Sighted timings, and plain confirmations under assistive tech:
        // their announcement already carried them, so they still leave.
        XCTAssertEqual(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: true, voiceOverRunning: false, switchControlRunning: false), 4.0)
        XCTAssertEqual(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: false, voiceOverRunning: false, switchControlRunning: false), 2.0)
        XCTAssertEqual(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: false, voiceOverRunning: true, switchControlRunning: false), 2.0)
        XCTAssertEqual(ModulaToastPolicy.autoDismissDelay(
            hasReachableAction: false, voiceOverRunning: false, switchControlRunning: true), 2.0)
    }

    func testOnlyARenderedButtonCountsAsAnAction() {
        // A closure no presenter can draw must never hold a toast.
        XCTAssertTrue(toast("Post hidden", action: true).hasReachableAction)
        XCTAssertFalse(toast("Post hidden").hasReachableAction)
        XCTAssertFalse(ModulaToast(message: "Post hidden", symbol: "eye.slash", tone: .info,
                                   actionTitle: nil, action: {}).hasReachableAction)
        XCTAssertFalse(ModulaToast(message: "Post hidden", symbol: "eye.slash", tone: .info,
                                   actionTitle: "  ", action: {}).hasReachableAction)
        XCTAssertFalse(ModulaToast(message: "Post hidden", symbol: "eye.slash", tone: .info,
                                   actionTitle: "Undo", action: nil).hasReachableAction)
    }

    func testHeldActionToastsNeverCoalesceIntoOneAnother() {
        let hidden = toast("Post hidden", action: true)
        let hiddenAgain = toast("Post hidden", action: true)
        // The old coalesce replaced the Undo closure: the first recovery
        // would have been lost without a word.
        XCTAssertFalse(ModulaToastPolicy.shouldCoalesce(
            current: hidden, incoming: hiddenAgain, assistiveTechRunning: true))
        // Nor may an action be buried in a plain confirmation, or a plain
        // confirmation absorbed into a held Undo.
        XCTAssertFalse(ModulaToastPolicy.shouldCoalesce(
            current: toast("Post hidden"), incoming: hidden, assistiveTechRunning: true))
        XCTAssertFalse(ModulaToastPolicy.shouldCoalesce(
            current: hidden, incoming: toast("Post hidden"), assistiveTechRunning: true))
        // Plain repeats still coalesce, and sighted behaviour is untouched.
        XCTAssertTrue(ModulaToastPolicy.shouldCoalesce(
            current: toast("Saved"), incoming: toast("Saved"), assistiveTechRunning: true))
        XCTAssertTrue(ModulaToastPolicy.shouldCoalesce(
            current: hidden, incoming: hiddenAgain, assistiveTechRunning: false))
        XCTAssertFalse(ModulaToastPolicy.shouldCoalesce(
            current: hidden, incoming: toast("Chat archived", action: true), assistiveTechRunning: true))
    }

    func testHeldToastSwallowsNoActionBehindIt() {
        // Five recoveries behind a held toast, three of them worded the
        // same: every one waits its turn, in order, duplicates included.
        var queue: [ModulaToast] = []
        let waiting = [toast("Post hidden", action: true),
                       toast("Chat archived", action: true),
                       toast("Post hidden", action: true),
                       toast("Removed from Saved", action: true),
                       toast("Post hidden", action: true)]
        for next in waiting {
            queue = ModulaToastPolicy.enqueue(next, into: queue, assistiveTechRunning: true)
        }
        XCTAssertEqual(queue.map(\.id), waiting.map(\.id))
    }

    func testPlainConfirmationsStayBoundedAndNeverEvictAnAction() {
        let undo = toast("Post hidden", action: true)
        var queue = [undo]
        for message in ["One", "Two", "Three", "Four", "Five"] {
            queue = ModulaToastPolicy.enqueue(toast(message), into: queue, assistiveTechRunning: true)
        }
        // At most three plain confirmations, oldest first out; the Undo
        // they arrived behind is still first in line.
        XCTAssertEqual(queue.map(\.message), ["Post hidden", "Three", "Four", "Five"])
        // A repeat of one already waiting adds nothing.
        queue = ModulaToastPolicy.enqueue(toast("Five"), into: queue, assistiveTechRunning: true)
        XCTAssertEqual(queue.map(\.message), ["Post hidden", "Three", "Four", "Five"])
    }

    func testSightedQueueIsExactlyWhatItWas() {
        var queue: [ModulaToast] = []
        for message in ["One", "Two", "Three", "Four"] {
            queue = ModulaToastPolicy.enqueue(toast(message, action: true), into: queue,
                                              assistiveTechRunning: false)
        }
        XCTAssertEqual(queue.map(\.message), ["Two", "Three", "Four"])
        queue = ModulaToastPolicy.enqueue(toast("Four", action: true), into: queue,
                                          assistiveTechRunning: false)
        XCTAssertEqual(queue.map(\.message), ["Two", "Three", "Four"])
    }
}

/// Find 352, local Named Looks. Written, not run in this slice.
@MainActor
final class NamedLooksTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "appearance.looks.\(UUID().uuidString)")!
    }

    func testSaveApplyRoundTripRestoresBundledDialsAndNoExcludedOne() {
        let defaults = makeDefaults()
        let store = AppearanceStore(defaults: defaults)
        store.theme = .dark; store.darkStyle = .plum; store.lightStyle = .paper
        store.selectNamedAccent(.violet); store.fontFamily = .editorial
        store.textSize = .large; store.density = .comfortable; store.motion = .calm
        store.haptics = .light; store.contrastTransparency = .higherContrast
        store.iconStyle = .filled; store.interfaceShape = .precise
        store.moduleBranding = .preferUserAccent; store.brandWordmark = .moliboos
        store.progressStyle = .dots; store.writingSurface = .typewriter
        XCTAssertNil(store.saveCurrentLook(named: "  Night  "))
        XCTAssertEqual(store.namedLooks.map(\.name), ["Night"])
        XCTAssertTrue(store.matchesCurrent(store.namedLooks[0]))

        store.reset()
        // Looks survive Restore defaults, and the reset dials no longer match.
        XCTAssertEqual(store.namedLooks.count, 1)
        XCTAssertFalse(store.matchesCurrent(store.namedLooks[0]))
        let navigationBefore = store.tabBar
        let edgeBefore = store.edgePicker
        XCTAssertNil(store.applyLook(named: "night"))
        XCTAssertEqual(store.theme, .dark); XCTAssertEqual(store.darkStyle, .plum)
        XCTAssertEqual(store.lightStyle, .paper); XCTAssertEqual(store.accent, .violet)
        XCTAssertNil(store.customAccentHex); XCTAssertEqual(store.fontFamily, .editorial)
        XCTAssertEqual(store.textSize, .large); XCTAssertEqual(store.density, .comfortable)
        XCTAssertEqual(store.motion, .calm); XCTAssertEqual(store.haptics, .light)
        XCTAssertEqual(store.contrastTransparency, .higherContrast)
        XCTAssertEqual(store.iconStyle, .filled); XCTAssertEqual(store.interfaceShape, .precise)
        XCTAssertEqual(store.moduleBranding, .preferUserAccent)
        XCTAssertEqual(store.brandWordmark, .moliboos)
        XCTAssertEqual(store.progressStyle, .dots); XCTAssertEqual(store.writingSurface, .typewriter)
        XCTAssertEqual(store.tabBar, navigationBefore, "navigation is not in a look")
        XCTAssertEqual(store.edgePicker, edgeBefore, "the Edge Picker is not in a look")
        XCTAssertTrue(store.matchesCurrent(store.namedLooks[0]))
        // Persisted, not just in memory.
        XCTAssertEqual(AppearanceStore(defaults: defaults).namedLooks.map(\.name), ["Night"])
    }

    func testSameNameReplacesAndBadNamesAndCapAreRefusedInWords() {
        let store = AppearanceStore(defaults: makeDefaults())
        XCTAssertNotNil(store.saveCurrentLook(named: "   "))
        XCTAssertNotNil(store.saveCurrentLook(named: String(repeating: "a", count: 41)))
        XCTAssertTrue(store.namedLooks.isEmpty)
        XCTAssertNil(store.saveCurrentLook(named: "Calm"))
        store.motion = .expressive
        XCTAssertNil(store.saveCurrentLook(named: "CALM"))
        XCTAssertEqual(store.namedLooks.count, 1)
        XCTAssertEqual(store.namedLooks[0].motion, .expressive)
        for index in 1..<AppearanceStore.namedLookLimit {
            XCTAssertNil(store.saveCurrentLook(named: "Look \(index)"))
        }
        XCTAssertNotNil(store.saveCurrentLook(named: "One too many"))
        XCTAssertNotNil(store.duplicateLook(named: "Calm"))
        XCTAssertNil(store.saveCurrentLook(named: "Calm"), "replacing is allowed at the cap")
    }

    func testDuplicateRenameDeleteAndCopyNamesStayUniqueAndBounded() {
        let store = AppearanceStore(defaults: makeDefaults())
        XCTAssertNil(store.saveCurrentLook(named: "Calm"))
        XCTAssertNil(store.duplicateLook(named: "Calm"))
        XCTAssertNil(store.duplicateLook(named: "Calm"))
        XCTAssertEqual(store.namedLooks.map(\.name), ["Calm", "Calm copy 2", "Calm copy"])
        XCTAssertNotNil(store.renameLook(named: "Calm copy", to: "calm"))
        XCTAssertNotNil(store.renameLook(named: "Calm copy", to: " "))
        XCTAssertNil(store.renameLook(named: "Calm copy", to: "Evening"))
        store.deleteLook(named: "EVENING")
        XCTAssertEqual(store.namedLooks.map(\.name), ["Calm", "Calm copy 2"])
        XCTAssertNotNil(store.applyLook(named: "Evening"))
        let long = String(repeating: "b", count: 40)
        let copy = AppearanceStore.uniqueCopyName(for: long, existing: [long])
        XCTAssertLessThanOrEqual(copy.count, AppearanceStore.namedLookNameLimit)
        XCTAssertTrue(copy.hasSuffix(" copy"))
    }

    func testAccountChangeClearsLookNamesAndFutureDialCostsOneDialOnly() {
        let defaults = makeDefaults()
        let blob = """
        [{"name":"Future","theme":"dark","darkStyle":"aurora","accent":"coral","density":"compact"}]
        """
        defaults.set(blob.data(using: .utf8)!, forKey: AppearanceStore.namedLooksKey)
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.namedLooks.count, 1)
        XCTAssertEqual(store.namedLooks[0].darkStyle, .standard)
        XCTAssertEqual(store.namedLooks[0].accent, .coral)
        XCTAssertEqual(store.namedLooks[0].density, .compact)
        store.clearDownloadedThemesForAccountChange()
        XCTAssertTrue(store.namedLooks.isEmpty)
        XCTAssertNil(defaults.data(forKey: AppearanceStore.namedLooksKey))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains(AppearanceStore.namedLooksKey))
    }
}

// MARK: - Every modula link stays in the app (2026-12-16)

@MainActor
private final class LinkFetchCounter {
    var count = 0
}

@MainActor
final class ModulaInAppLinkTests: XCTestCase {
    private func classify(_ value: String) -> ModulaIncomingLink {
        ModulaIncomingLink.classify(URL(string: value)!)
    }

    func testTheDMPostLinkAndEveryNativeShapeRouteNatively() {
        // The exact shape from Andrei's video.
        XCTAssertEqual(classify("https://modula.digital/post/d42b743e-a22e-469a-b314-0ec1ff81e37f"),
                       .route(.post("d42b743e-a22e-469a-b314-0ec1ff81e37f", .root)))
        let cases: [(String, AppRoute)] = [
            ("https://modula.digital/post/p1/comments", .post("p1", .comments)),
            ("https://app.modula.digital/post/p1", .post("p1", .root)),
            ("https://modula.digital/profile/andrei.modula", .profile("andrei.modula", .overview)),
            ("https://modula.digital/@andrei.modula", .profile("andrei.modula", .overview)),
            ("https://modula.digital/messages/c1", .messages(.conversation("c1"))),
            ("https://modula.digital/messages/in-mail/t1", .messages(.inMail(.thread("t1")))),
            ("https://modula.digital/stories/s1", .stories(.story("s1"))),
            ("https://modula.digital/reels/r1", .reels(.reel("r1"))),
            ("https://modula.digital/feeds/f1", .feeds(.feed("f1"))),
            ("https://modula.digital/starter-packs/sp1", .starterPack(.detail("sp1"))),
            ("https://api.modula.digital/v1/starter-packs/sp1", .starterPack(.detail("sp1"))),
            ("https://modula.digital/product-hub/module/digital.modula.vault-notes", .productHub(.module("digital.modula.vault-notes", .overview))),
            ("https://modula.digital/module/digital.modula.crm/deals", .module("digital.modula.crm", localPath: "/deals")),
            ("https://modula.digital/products/gubic", .productHub(.gubic)),
            ("https://modula.digital/products/moliboo", .settings(.moliboo)),
            ("https://modula.digital/products/vault-notes", .productHub(.module("digital.modula.vault-notes", .overview))),
            ("https://modula.digital/builders", .community(.builders)),
            ("https://modula.digital/channels/ch1", .channel(.channel("ch1"))),
            ("https://modula.digital/settings", .settings(.root)),
            ("https://modula.digital/settings/account", .settings(.account(.root))),
            ("https://modula.digital/settings/security", .settings(.privacy(.security))),
            ("https://modula.digital/settings/account/modula-mail", .messages(.inMail(.preferences))),
            ("https://modula.digital/settings/verification", .settings(.verification)),
            ("https://modula.digital/developer/studio", .developer(.studio)),
            ("https://modula.digital/sign-in", .auth(.login)),
            ("https://modula.digital/notifications/n1", .notification("n1")),
            ("modula://post/p1/comments", .post("p1", .comments)),
            ("modula://messages/c1", .messages(.conversation("c1"))),
            ("modula://profile/alice", .profile("alice", .overview)),
            ("modula://stories/s1", .stories(.story("s1"))),
            ("modula://notifications/n1", .notification("n1")),
            ("modula://activity/requests", .activity(.requests)),
            ("modula://module/digital.modula.crm/deals", .module("digital.modula.crm", localPath: "/deals")),
            ("modula://board", .board),
            ("https://app.modula.digital/#post/p1", .post("p1", .root)),
            ("https://app.modula.digital/#identity/alice", .profile("alice", .overview)),
            ("https://app.modula.digital/#chats/c1", .messages(.conversation("c1"))),
            ("https://app.modula.digital/#reels/r1", .reels(.reel("r1"))),
            ("https://app.modula.digital/#stories/s1", .stories(.story("s1"))),
            ("https://app.modula.digital/#feeds/f1", .feeds(.feed("f1"))),
            ("https://app.modula.digital/#packs/sp1", .starterPack(.detail("sp1"))),
            ("https://app.modula.digital/#channels/ch1", .channel(.channel("ch1"))),
            ("https://app.modula.digital/#in-mail/t1", .messages(.inMail(.thread("t1")))),
            ("https://app.modula.digital/#hashtag/swift", .hashtag("swift")),
        ]
        for (value, route) in cases {
            XCTAssertEqual(classify(value), .route(route), value)
        }
    }

    func testUnknownModulaShapesAreUnavailableNeverBrowser() {
        for value in [
            "https://modula.digital/docs",
            "https://modula.digital/n/12345678",
            "https://modula.digital/post/p1/extra/deep",
            "https://modula.digital/unknown/thing",
            "modula://live/stream-1",
            "modula://acct1/app.modula.post/rec1",
            "https://app.modula.digital/#communities/c1",
        ] {
            XCTAssertEqual(classify(value), .unavailable, value)
            XCTAssertFalse(ModulaIncomingLink.isExternalWeb(URL(string: value)!), value)
        }
    }

    func testForeignLookalikeAndReservedStayOutOfTheRouter() {
        for value in [
            "https://evil.example/post/p1",
            "https://modula.digital.evil.example/post/p1",
            "https://modula.digital@evil.example/post/p1",
            "https://user@modula.digital/post/p1",
            "https://modula.digital:8443/post/p1",
            "https://api.modula.digital/v1/posts/p1",
            "tel:+441234567890",
            "mailto:someone@example.com",
        ] {
            XCTAssertEqual(classify(value), .external, value)
        }
        // Existing flows keep their own handling; the router never
        // reinterprets, stores or speculatively fetches them.
        XCTAssertEqual(classify("https://modula.digital/reset-password"), .reserved)
        XCTAssertEqual(classify("https://modula.digital/verify-email"), .reserved)
        XCTAssertEqual(classify("modula://oauth/atproto"), .reserved)
        XCTAssertEqual(classify("modula://stripe-redirect"), .reserved)
        XCTAssertEqual(classify("modula://miniapp/app1"), .reserved)
        XCTAssertFalse(ModulaIncomingLink.isExternalWeb(URL(string: "https://modula.digital/reset-password")!))
        XCTAssertTrue(ModulaIncomingLink.isExternalWeb(URL(string: "https://example.com/page")!))
    }

    func testCanonicalBuilderRoundTrips() {
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.post("p1")), .route(.post("p1", .root)))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.profile("alice")), .route(.profile("alice", .overview)))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.story("s1")), .route(.stories(.story("s1"))))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.reel("r1")), .route(.reels(.reel("r1"))))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.feed("f1")), .route(.feeds(.feed("f1"))))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.starterPack("sp1")), .route(.starterPack(.detail("sp1"))))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.module("digital.modula.crm")),
                       .route(.productHub(.module("digital.modula.crm", .overview))))
        XCTAssertEqual(ModulaIncomingLink.classify(ModulaShareLink.route(.settings(.verification))),
                       .route(.settings(.verification)))
    }

    func testSignedOutDestinationSurvivesButAccountExitClearsIt() {
        let gate = AppGate()
        gate.clearPendingDestination()
        gate.enqueue(.messages(.conversation("c1")))
        gate.apply(signedIn: false, accountID: nil, appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertEqual(gate.pendingDestination?.route, .messages(.conversation("c1")))
        XCTAssertNil(gate.takePendingDestination())
        // The exit path calls this, so the next account never inherits it.
        gate.clearPendingDestination()
        XCTAssertNil(gate.pendingDestination)
        gate.completeFirstRun(accountID: "links-next-account")
        gate.apply(signedIn: true, accountID: "links-next-account", appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertNil(gate.takePendingDestination())
    }

    func testNonExternalLinksNeverReachTheLinkPreviewFetcher() async {
        // B1: the rich card in posts, comments and profiles goes
        // through this store, so a route, an unavailable address or a
        // token-carrying reserved link appearing on screen must not be
        // sent to the unfurl endpoint at all.
        let store = ModulaLinkPreviewStore()
        let fetches = LinkFetchCounter()
        for value in ["https://modula.digital/post/p1",
                      "https://app.modula.digital/#post/p1",
                      "https://api.modula.digital/v1/starter-packs/sp1",
                      "https://modula.digital/docs",
                      "https://modula.digital/n/12345678",
                      "https://modula.digital/reset-password?token=test",
                      "https://modula.digital/verify-email?token=test",
                      "modula://post/p1",
                      "modula://oauth/atproto",
                      "tel:+441234567890"] {
            let url = URL(string: value)!
            let result = await store.preview(for: url) {
                fetches.count += 1
                return ModulaLinkPreviewData(url: url, canonicalURL: url, domain: "example.com",
                                             title: "Fetched", description: nil, imageURL: nil, siteName: nil)
            }
            XCTAssertNil(result, value)
        }
        XCTAssertEqual(fetches.count, 0, "non-external links must never reach the fetcher")
        let external = URL(string: "https://example.com/page")!
        let preview = await store.preview(for: external) {
            fetches.count += 1
            return ModulaLinkPreviewData(url: external, canonicalURL: external, domain: "example.com",
                                         title: "Fetched", description: nil, imageURL: nil, siteName: nil)
        }
        XCTAssertEqual(preview?.title, "Fetched")
        XCTAssertEqual(fetches.count, 1)
    }

    func testNonExternalLinksAreNeverRecordedInBrowserHistory() {
        // B2: a tapped reserved link loads in the browser, but its
        // full address (token query included) is not persisted.
        ModulaBrowserHistory.clear()
        UserDefaults.standard.set(true, forKey: ModulaBrowserRetention.defaultsKey)
        defer {
            ModulaBrowserHistory.clear()
            UserDefaults.standard.removeObject(forKey: ModulaBrowserRetention.defaultsKey)
        }
        for value in ["https://modula.digital/reset-password?token=test",
                      "https://modula.digital/verify-email?token=test",
                      "https://modula.digital/post/p1",
                      "https://modula.digital/docs",
                      "modula://post/p1"] {
            ModulaBrowserHistory.record(URL(string: value)!, title: "modula")
        }
        XCTAssertTrue(ModulaBrowserHistory.load().isEmpty)
        XCTAssertNil(UserDefaults.standard.object(forKey: "browser.history.v1"),
                     "nothing non-external may be written to defaults")
        let external = URL(string: "https://example.com/page")!
        ModulaBrowserHistory.record(external, title: "Example")
        XCTAssertEqual(ModulaBrowserHistory.load().map(\.url), [external])
    }

    func testNonExternalLinksNeverPersistAReadingPositionAndOldOnesArePurged() throws {
        // B2a: close() saves the reading position, and the page key
        // includes the query, so a reserved page scrolled past the
        // minimum must write nothing -- and a position an older
        // build stored for one must be rewritten away on load.
        let defaults = UserDefaults(suiteName: "links.reading.\(UUID().uuidString)")!
        defaults.set(true, forKey: ModulaBrowserRetention.defaultsKey)
        let reserved = ["https://modula.digital/reset-password?token=dummy-token-123",
                        "https://modula.digital/verify-email?token=dummy-token-123",
                        "https://modula.digital/oauth/callback?code=dummy-code&state=dummy-state",
                        "https://app.modula.digital/reset-password?token=dummy-token-123",
                        "https://modula.digital/post/p1",
                        "https://modula.digital/docs",
                        "https://api.modula.digital/v1/starter-packs/sp1"]
        for value in reserved {
            let url = URL(string: value)!
            ModulaBrowserReadingPosition.save(url, offset: 2_400, contentHeight: 8_000, defaults)
            XCTAssertNil(ModulaBrowserReadingPosition.entry(for: url, defaults), value)
        }
        XCTAssertNil(defaults.object(forKey: ModulaBrowserReadingPosition.key),
                     "nothing non-external may be written to defaults")
        // Stored keys are host plus path plus query, no scheme.
        let external = ModulaBrowserReadingPosition.Entry(page: "example.com/long-read?page=2", offset: 2_400, fraction: 0.3)
        defaults.set(try JSONEncoder().encode([
            ModulaBrowserReadingPosition.Entry(page: "modula.digital/reset-password?token=dummy-token-123", offset: 2_400, fraction: 0.3),
            external,
            ModulaBrowserReadingPosition.Entry(page: "app.modula.digital/verify-email?token=dummy-token-123", offset: 900, fraction: 0.2),
            ModulaBrowserReadingPosition.Entry(page: "api.modula.digital/v1/starter-packs/sp1", offset: 900, fraction: 0.2),
            ModulaBrowserReadingPosition.Entry(page: "modula.digital/docs", offset: 900, fraction: 0.2),
        ]), forKey: ModulaBrowserReadingPosition.key)
        XCTAssertEqual(ModulaBrowserReadingPosition.load(defaults), [external])
        let rewritten = try XCTUnwrap(defaults.data(forKey: ModulaBrowserReadingPosition.key))
        XCTAssertFalse(String(decoding: rewritten, as: UTF8.self).contains("dummy-token-123"),
                       "the purge rewrites defaults, it does not just filter in memory")
        // An external page still resumes.
        let page = URL(string: "https://example.com/other")!
        ModulaBrowserReadingPosition.save(page, offset: 1_200, contentHeight: 4_000, defaults)
        XCTAssertEqual(ModulaBrowserReadingPosition.entry(for: page, defaults)?.offset, 1_200)
        // The hashed Reader position is external-only too.
        ModulaReaderExactPosition.clearAll(defaults)
        let reset = URL(string: "https://modula.digital/reset-password?token=dummy-token-123")!
        ModulaReaderExactPosition.save(1_234, for: reset, defaults)
        XCTAssertNil(ModulaReaderExactPosition.offset(for: reset, defaults))
        XCTAssertNil(defaults.object(forKey: ModulaReaderExactPosition.key))
        ModulaReaderExactPosition.save(1_234, for: page, defaults)
        XCTAssertEqual(ModulaReaderExactPosition.offset(for: page, defaults), 1_234)
        ModulaReaderExactPosition.clearAll(defaults)
    }

    func testNonExternalLinksNeverReachTheLinkSafetyFetcher() async {
        // B2b: the browser checks safety on open and the preload
        // checks it before loading, both through this seam, so a
        // tapped reserved link is never duplicated into a
        // link-safety request URL.
        let fetches = LinkFetchCounter()
        for value in ["https://modula.digital/reset-password?token=dummy-token-123",
                      "https://modula.digital/verify-email?token=dummy-token-123",
                      "https://modula.digital/oauth/callback?code=dummy-code&state=dummy-state",
                      "https://modula.digital/post/p1",
                      "https://modula.digital/docs",
                      "https://api.modula.digital/v1/starter-packs/sp1",
                      "modula://post/p1",
                      "tel:+441234567890"] {
            let verdict = await ModulaLinkSafety.verdict(for: URL(string: value)!, fallbackDomain: "modula.digital") { _ in
                fetches.count += 1
                return .object(["level": .string("ok")])
            }
            XCTAssertNil(verdict, value)
        }
        XCTAssertEqual(fetches.count, 0, "non-external links must never reach the fetcher")
        var requestedPath = ""
        let verdict = await ModulaLinkSafety.verdict(for: URL(string: "https://example.com/page")!, fallbackDomain: "example.com") { path in
            fetches.count += 1
            requestedPath = path
            return .object(["level": .string("warning"), "domain": .string("example.com")])
        }
        XCTAssertEqual(verdict?.level, .warning)
        XCTAssertEqual(fetches.count, 1)
        XCTAssertTrue(requestedPath.hasPrefix("/v1/link-safety?url="), requestedPath)
        // No verdict on a failed check, so the preload stays off.
        let failed = await ModulaLinkSafety.verdict(for: URL(string: "https://example.com/page")!, fallbackDomain: "example.com") { _ in nil }
        XCTAssertNil(failed)
    }

    func testStalePendingDestinationExpiresInMemoryToo() {
        let gate = AppGate()
        gate.clearPendingDestination()
        gate.completeFirstRun(accountID: "links-expiry-account")
        gate.apply(signedIn: true, accountID: "links-expiry-account", appLockEnabled: false, appLockRequiresUnlock: false)
        gate.enqueue(.post("p1", .root))
        XCTAssertNil(gate.takePendingDestination(now: Date().addingTimeInterval(AppGate.pendingLifetime + 1)))
        XCTAssertNil(gate.pendingDestination)
        gate.enqueue(.post("p1", .root))
        XCTAssertEqual(gate.takePendingDestination(), .post("p1", .root))
    }

    func testScannedModulaCodesStayInApp() {
        XCTAssertEqual(ModulaScannedCode.classify("https://modula.digital/post/p1"),
                       .modula(URL(string: "https://modula.digital/post/p1")!))
        XCTAssertEqual(ModulaScannedCode.classify("https://modula.digital/docs"),
                       .modula(URL(string: "https://modula.digital/docs")!))
    }
}

/// Dynamic Island notifications (2026-12-16): lanes, sessions, held
/// errors, bursts, resets -- the decisions under the presenters.
@MainActor
final class ModulaIslandNotificationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.set(true, forKey: ModulaToastCenter.inAppBannersKey)
    }

    func testNotificationPreemptsConfirmationAndConfirmationResumes() async throws {
        let center = ModulaToastCenter()
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        center.notify(title: "Ada", body: "hello", dedupeKey: "chat.1", onTap: {})
        XCTAssertEqual(center.visible?.lane, .notification)
        XCTAssertEqual(center.visible?.title, "Ada")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(center.visible?.message, "Saved", "preempted, never dropped")
    }

    func testHeldErrorHasNoTimerDedupesAndDismissalClearsOwnerOnce() {
        let center = ModulaToastCenter()
        var cleared = 0
        center.showHeldError(key: "error.home", message: "Could not like") { cleared += 1 }
        center.showHeldError(key: "error.home", message: "Could not follow") { cleared += 1 }
        XCTAssertEqual(center.visible?.message, "Could not follow", "same key updates in place")
        XCTAssertNil(ModulaToastPolicy.autoDismissDelay(
            for: center.visible!, voiceOverRunning: false, switchControlRunning: false))
        center.dismiss()
        XCTAssertEqual(cleared, 1)
        XCTAssertNil(center.visible)
    }

    func testClearHeldErrorDoesNotRunDismissal() {
        let center = ModulaToastCenter()
        var cleared = 0
        center.showHeldError(key: "error.home", message: "Nope") { cleared += 1 }
        center.clearHeldError(key: "error.home")
        XCTAssertEqual(cleared, 0, "leaving a screen is not the person's tap")
        XCTAssertNil(center.visible)
    }

    func testBurstCoalescesWithRealCountAndSameEventShowsOnce() {
        let center = ModulaToastCenter()
        center.notify(title: "Ada", body: "one", dedupeKey: "chat.1", eventID: "m1", onTap: {})
        center.notify(title: "Ada", body: "one", dedupeKey: "chat.1", eventID: "m1", onTap: {})
        XCTAssertEqual(center.visible?.count, 1, "socket plus push is one message")
        center.notify(title: "Ada", body: "two", dedupeKey: "chat.1", eventID: "m2", onTap: {})
        XCTAssertEqual(center.visible?.count, 2)
        XCTAssertEqual(center.visible?.body, "two", "latest words")
    }

    func testSessionShowsUnderHigherLanesAndResumes() async throws {
        let center = ModulaToastCenter()
        let token = center.beginSession(id: "refresh", title: "Refreshing")
        XCTAssertEqual(center.visible?.lane, .session)
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        XCTAssertEqual(center.visible?.message, "Saved")
        center.dismiss()
        XCTAssertEqual(center.visible?.lane, .session, "the refresh was still running")
        center.endSession(id: "refresh", token: token)
        XCTAssertNil(center.visible)
    }

    func testRapidRefreshCoalescesAndStaleTokenEndsNothing() {
        var sessions: [ModulaIslandSession] = []
        let first = ModulaToastPolicy.beginSession(id: "refresh", title: "Refreshing",
                                                    symbol: "arrow.clockwise", generation: 0, in: sessions)
        sessions = first.sessions
        let second = ModulaToastPolicy.beginSession(id: "refresh", title: "Refreshing",
                                                     symbol: "arrow.clockwise", generation: 0, in: sessions)
        sessions = second.sessions
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(first.token, second.token)
        sessions = ModulaToastPolicy.endSession(id: "refresh", token: first.token, in: sessions)
        XCTAssertEqual(sessions.count, 1, "the second holder still runs")
        sessions = ModulaToastPolicy.endSession(id: "refresh", token: UUID(), in: sessions)
        XCTAssertEqual(sessions.count, 1, "a stale token ends nothing")
        sessions = ModulaToastPolicy.endSession(id: "refresh", token: first.token, in: sessions)
        XCTAssertTrue(sessions.isEmpty)
    }

    func testRefreshSessionIsUpOnlyWhileWorkRuns() async {
        let center = ModulaToastCenter()
        var seen: ModulaIslandLane?
        await center.runRefresh(minimumPresentation: 0) { seen = center.visible?.lane }
        XCTAssertEqual(seen, .session)
        XCTAssertNil(center.visible, "ends neutrally, no unproved Updated")
    }

    func testFastRefreshStillFinishesArriving() async {
        // 2026-12-17 phone verdict: a fast refresh ended before the
        // morph arrived, so nothing changed on screen. The work
        // returns at once; the presentation holds its floor.
        let center = ModulaToastCenter()
        await center.runRefresh(minimumPresentation: 0.25) {}
        XCTAssertEqual(center.visible?.lane, .session, "still arriving after fast work")
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(center.visible, "then melts back, neutrally")
    }

    func testOfflineIsTheFloorAndSwipeRestsIt() {
        let center = ModulaToastCenter()
        center.setOffline(true)
        XCTAssertEqual(center.visible?.lane, .offline)
        let token = center.beginSession(id: "refresh", title: "Refreshing")
        XCTAssertEqual(center.visible?.lane, .session)
        center.endSession(id: "refresh", token: token)
        XCTAssertEqual(center.visible?.lane, .offline)
        center.dismiss()
        XCTAssertNil(center.visible)
        center.setOffline(false)
        center.setOffline(true)
        XCTAssertEqual(center.visible?.lane, .offline, "a new episode shows again")
    }

    func testAccountAndIdentityResetsDropEverything() {
        let center = ModulaToastCenter()
        center.setIdentityKey(nil)
        center.notify(title: "Ada", body: "hi", dedupeKey: "chat.1", onTap: {})
        _ = center.beginSession(id: "refresh", title: "Refreshing")
        center.setIdentityKey("page-1")
        XCTAssertNil(center.visible, "nothing composed under one identity survives another")
        center.showHeldError(key: "error.home", message: "Nope")
        center.resetForAccountChange()
        XCTAssertNil(center.visible)
    }

    func testStaleLowPriorityExpiresButHeldAndActionsNever() {
        let now = Date()
        var plain = ModulaToast(message: "Old", symbol: "checkmark.circle", tone: .success)
        plain.enqueuedAt = now.addingTimeInterval(-120)
        var held = ModulaToast(message: "Error", symbol: "exclamationmark.triangle", tone: .error,
                               lane: .heldError, held: true)
        held.enqueuedAt = now.addingTimeInterval(-3_600)
        var undo = ModulaToast(message: "Hidden", symbol: "eye.slash", tone: .info,
                               actionTitle: "Undo", action: {})
        undo.enqueuedAt = now.addingTimeInterval(-3_600)
        XCTAssertEqual(ModulaToastPolicy.pruneStale([plain, held, undo], now: now).map(\.message),
                       ["Error", "Hidden"])
    }

    func testNotificationTimerAndAssistiveHold() {
        let note = ModulaToast(message: "Ada. hi", symbol: "paperplane.fill", tone: .info,
                               title: "Ada", body: "hi", onTap: {}, lane: .notification)
        XCTAssertEqual(ModulaToastPolicy.autoDismissDelay(
            for: note, voiceOverRunning: false, switchControlRunning: false), 5.0)
        XCTAssertNil(ModulaToastPolicy.autoDismissDelay(
            for: note, voiceOverRunning: true, switchControlRunning: false),
            "an openable notification is not timed under VoiceOver")
    }

    func testAssistiveRecoveryIsNeverPreempted() {
        let undo = ModulaToast(message: "Hidden", symbol: "eye.slash", tone: .info,
                               actionTitle: "Undo", action: {})
        let note = ModulaToast(message: "Ada", symbol: "paperplane.fill", tone: .info,
                               lane: .notification)
        XCTAssertFalse(ModulaToastPolicy.shouldPreempt(
            current: undo, incoming: note, assistiveTechRunning: true))
        XCTAssertTrue(ModulaToastPolicy.shouldPreempt(
            current: undo, incoming: note, assistiveTechRunning: false))
    }

    /// Review 6382509642, the exact queue: an assistive-held Undo is
    /// current (so nothing preempts it), a held store error and two
    /// notifications wait behind it, then a plain confirmation arrives.
    /// The assistive cap used to count every item without a reachable
    /// action and evict the held error; it must bound plain
    /// confirmations alone, and the error's store clearing must survive
    /// with it.
    func testAssistiveCapNeverEvictsHeldErrorOrNotifications() {
        var cleared = 0
        let undo = ModulaToast(message: "Hidden", symbol: "eye.slash", tone: .info,
                               actionTitle: "Undo", action: {})
        let held = ModulaToast(message: "Could not follow",
                               symbol: "exclamationmark.triangle", tone: .error,
                               dedupeKey: "error.home",
                               onDismiss: { cleared += 1 },
                               lane: .heldError, held: true)
        XCTAssertFalse(ModulaToastPolicy.shouldPreempt(
            current: undo, incoming: held, assistiveTechRunning: true),
            "the held Undo keeps the island, so the error really queues")
        var queue: [ModulaToast] = []
        queue = ModulaToastPolicy.enqueue(held, into: queue, assistiveTechRunning: true)
        for chat in ["chat.1", "chat.2"] {
            queue = ModulaToastPolicy.enqueue(
                ModulaToast(message: "Ada. hi", symbol: "paperplane.fill", tone: .info,
                            title: "Ada", body: "hi", dedupeKey: chat,
                            onTap: {}, lane: .notification),
                into: queue, assistiveTechRunning: true)
        }
        queue = ModulaToastPolicy.enqueue(
            ModulaToast(message: "Saved", symbol: "checkmark.circle", tone: .success),
            into: queue, assistiveTechRunning: true)
        XCTAssertEqual(queue.map(\.lane),
                       [.heldError, .notification, .notification, .confirmation],
                       "one confirmation evicts nothing")
        // Even a tail of confirmations bounds only itself.
        for index in 0..<5 {
            queue = ModulaToastPolicy.enqueue(
                ModulaToast(message: "Done \(index)", symbol: "checkmark.circle", tone: .success),
                into: queue, assistiveTechRunning: true)
        }
        XCTAssertEqual(queue.filter { $0.lane == .confirmation }.count, 3)
        XCTAssertEqual(queue.first?.dedupeKey, "error.home", "the held error is still first")
        XCTAssertEqual(queue.filter { $0.lane == .notification }.count, 2)
        queue.first?.onDismiss?()
        XCTAssertEqual(cleared, 1, "its store clearing was never lost with it")
    }

    /// Leaving the owning screen inside advance()'s 260 ms gap cancels
    /// the captured held error instead of presenting it afterwards,
    /// and the queue moves on to what was behind it.
    func testClearHeldErrorInAdvanceGapCancelsPendingItem() async throws {
        let center = ModulaToastCenter()
        var cleared = 0
        center.showHeldError(key: "error.home", message: "First")
        center.showHeldError(key: "error.channels", message: "Leaving") { cleared += 1 }
        center.notify(title: "Ada", body: "hi", dedupeKey: "chat.1", onTap: {})
        center.dismiss()
        // The advance has removed the held error from the queue and is
        // sleeping; the screen leaves now.
        center.clearHeldError(key: "error.channels")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.lane, .notification,
                       "the cleared error never presented; the notification did")
        XCTAssertEqual(cleared, 0, "a programmatic clear is not the person's tap")
    }

    /// Review 6382664191, the exact sequence: dismiss with a held
    /// error and a notification queued, admit a confirmation inside
    /// advance()'s 260 ms gap, then dismiss again before the gap ends.
    /// The confirmation used to present because `current` was nil, the
    /// second dismissal overwrote the single pending slot with the
    /// notification, and the held error vanished without its dismissal
    /// ever running. The gap belongs to the pending item: the
    /// confirmation queues, the error presents, and everything behind
    /// it is retained in lane order.
    func testAdmitInAdvanceGapThenDismissAgainKeepsHeldError() async throws {
        let center = ModulaToastCenter()
        var cleared = 0
        center.showHeldError(key: "error.home", message: "First")
        center.showHeldError(key: "error.channels", message: "Could not follow") { cleared += 1 }
        center.notify(title: "Ada", body: "hi", dedupeKey: "chat.1", onTap: {})
        center.dismiss()
        // The held error is captured by the sleeping advance and the
        // notification is behind it; a confirmation arrives in the gap.
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        XCTAssertNil(center.visible,
                     "a confirmation cannot take the gap from a pending held error")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Could not follow",
                       "the held error still presents")
        XCTAssertEqual(cleared, 0, "and was never dismissed behind the scenes")
        center.dismiss()
        XCTAssertEqual(cleared, 1, "its store clearing runs exactly once, by the person")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.lane, .notification,
                       "the item behind the error was retained")
        XCTAssertEqual(center.visible?.title, "Ada")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Saved",
                       "the gap arrival was queued, not dropped")
    }

    /// The other direction of the same gap: a held error arriving while
    /// a plain confirmation is pending takes the island at once, and
    /// the confirmation it displaced -- and what was behind that --
    /// still follow.
    func testHeldErrorInAdvanceGapPreemptsPendingConfirmation() async throws {
        let center = ModulaToastCenter()
        var cleared = 0
        center.showHeldError(key: "error.home", message: "First")
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        center.show("Done", symbol: "checkmark.circle", tone: .success)
        center.dismiss()
        center.showHeldError(key: "error.channels", message: "Could not follow") { cleared += 1 }
        XCTAssertEqual(center.visible?.message, "Could not follow",
                       "a higher lane in the gap is not made to wait, or lost")
        center.dismiss()
        XCTAssertEqual(cleared, 1)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Saved",
                       "the displaced pending item kept its place at the head")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Done", "and the item behind it too")
    }

    /// A paused island is not preempted in the gap either: the pending
    /// confirmation presents first and the held error behind it is
    /// retained, exactly as if the confirmation had been shown.
    func testHeldErrorInPausedAdvanceGapQueuesBehindPending() async throws {
        let center = ModulaToastCenter()
        center.showHeldError(key: "error.home", message: "First")
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        center.setPaused(true)
        center.dismiss()
        center.showHeldError(key: "error.channels", message: "Could not follow")
        XCTAssertNil(center.visible, "paused: nothing preempts the pending item")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Saved")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Could not follow",
                       "the held error queued behind it, never lost")
    }

    /// A burst continuing into the gap coalesces into the pending item
    /// rather than queueing a second copy of the same chat behind it.
    func testBurstInAdvanceGapCoalescesIntoPendingItem() async throws {
        let center = ModulaToastCenter()
        center.showHeldError(key: "error.home", message: "First")
        center.notify(title: "Ada", body: "one", dedupeKey: "chat.1", onTap: {})
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        center.dismiss()
        center.notify(title: "Ada", body: "two", dedupeKey: "chat.1", onTap: {})
        XCTAssertNil(center.visible)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.count, 2, "one item, the real count")
        XCTAssertEqual(center.visible?.body, "two", "the latest words")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Saved",
                       "no duplicate chat was queued ahead of it")
    }

    /// Review 6383334654, the exact sequence: a plain confirmation
    /// is paused by the long-press, so a chat's first message queues
    /// instead of preempting; the person releases and the second
    /// message preempts. The preempt path used to present it with
    /// count 1 and leave the first message queued behind the
    /// confirmation, replaying the stale words afterwards. One item,
    /// the real count, the latest words, and no replay.
    func testPreemptAfterPausedConfirmationAbsorbsQueuedBurst() async throws {
        let center = ModulaToastCenter()
        center.show("Saved", symbol: "checkmark.circle", tone: .success)
        center.setPaused(true)
        center.notify(title: "Ada", body: "one", dedupeKey: "chat.1", onTap: {})
        XCTAssertEqual(center.visible?.message, "Saved",
                       "paused: the first message queues, it does not preempt")
        center.setPaused(false)
        center.notify(title: "Ada", body: "two", dedupeKey: "chat.1", onTap: {})
        XCTAssertEqual(center.visible?.lane, .notification)
        XCTAssertEqual(center.visible?.count, 2, "the queued message is in the real count")
        XCTAssertEqual(center.visible?.body, "two", "the latest words")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Saved",
                       "the preempted confirmation still resumes")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(center.visible, "no stale first message replays behind it")
    }

    /// The same shape in advance()'s gap: the chat's first message is
    /// queued behind a pending recovery (a notification never jumps
    /// a reachable Undo in the queue), and the second message
    /// preempts that pending item. It must absorb the queued burst
    /// the same way, and the recovery must still follow.
    func testPreemptInAdvanceGapAbsorbsBurstQueuedBehindRecovery() async throws {
        try XCTSkipIf(UIAccessibility.isVoiceOverRunning
                        || UIAccessibility.isSwitchControlRunning,
                      "an assistive-held recovery is never preempted at all")
        let center = ModulaToastCenter()
        center.showHeldError(key: "error.home", message: "First")
        center.show("Hidden", symbol: "eye.slash", tone: .info, actionTitle: "Undo") {}
        center.notify(title: "Ada", body: "one", dedupeKey: "chat.1", onTap: {})
        center.dismiss()
        // The recovery is captured by the sleeping advance and the
        // chat's first message is queued behind it; the second
        // message arrives inside the 260 ms gap and preempts.
        center.notify(title: "Ada", body: "two", dedupeKey: "chat.1", onTap: {})
        XCTAssertEqual(center.visible?.lane, .notification)
        XCTAssertEqual(center.visible?.count, 2, "one item, the real count")
        XCTAssertEqual(center.visible?.body, "two", "the latest words")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(center.visible?.message, "Hidden",
                       "the displaced pending recovery kept its place")
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(center.visible, "no stale first message replays behind it")
    }

    /// Channels list/detail and InMail inbox/thread share one key and
    /// store: the held item belongs to every live instance and leaves
    /// only with the last, whatever order SwiftUI appears/disappears in.
    func testSharedHeldErrorKeySurvivesOneOwnerLeaving() {
        let center = ModulaToastCenter()
        let list = UUID()
        let detail = UUID()
        var cleared = 0
        center.showHeldError(key: "error.channels.banner", message: "Nope",
                             owner: list) { cleared += 1 }
        center.showHeldError(key: "error.channels.banner", message: "Nope",
                             owner: detail) { cleared += 1 }
        center.clearHeldError(key: "error.channels.banner", owner: list)
        XCTAssertEqual(center.visible?.message, "Nope",
                       "the disappearing list cannot clear the detail's item")
        center.clearHeldError(key: "error.channels.banner", owner: UUID())
        XCTAssertEqual(center.visible?.message, "Nope",
                       "a stale token removes nothing another owner holds")
        center.clearHeldError(key: "error.channels.banner", owner: detail)
        XCTAssertNil(center.visible, "the last owner leaving drops it")
        XCTAssertEqual(cleared, 0)
    }

    /// A foreground push the centre drops must report it, so no sound
    /// plays over nothing.
    func testNotifyReportsBannersOffAndDuplicateDrops() {
        let center = ModulaToastCenter()
        XCTAssertTrue(center.notify(title: "Ada", body: "one", dedupeKey: "chat.1",
                                    eventID: "m1", onTap: {}))
        XCTAssertFalse(center.notify(title: "Ada", body: "one", dedupeKey: "chat.1",
                                     eventID: "m1", onTap: {}),
                       "already seen: dropped, and says so")
        UserDefaults.standard.set(false, forKey: ModulaToastCenter.inAppBannersKey)
        XCTAssertFalse(center.notify(title: "Ada", body: "two", dedupeKey: "chat.2",
                                     eventID: "m2", onTap: {}),
                       "banners off: dropped, and says so")
    }
}

/// The incoming-message suppression matrix, pure.
@MainActor
final class IncomingMessageNotificationTests: XCTestCase {
    private var sender: ConversationParticipant {
        ConversationParticipant(id: "ada", handle: "ada", displayName: "Ada Lovelace", avatarURL: nil)
    }

    private func conversation(kind: ConversationKind = .direct, level: String? = nil) -> Conversation {
        Conversation(id: "c1", kind: kind, participants: [sender], lastMessage: nil,
                     unreadCount: 1, updatedAt: Date(), titleOverride: kind == .group ? "Builders" : nil,
                     notificationLevel: level)
    }

    private func context(gate: Bool = true, open: Bool = false, quiet: Bool = false,
                         own: Bool = false, muted: Bool = false, hidden: Bool = false,
                         blocked: Bool = false, pending: Bool = false,
                         mentions: Bool = false, encrypted: Bool = false,
                         ownKnown: Bool = true,
                         preview: NotificationPreviewSetting = .full)
        -> IncomingMessageNotificationPolicy.Context {
        .init(host: .init(gateReady: gate, isOpenConversation: open, quiet: quiet),
              isOwn: own, ownIdentityKnown: ownKnown,
              isMuted: muted, isHidden: hidden, isBlockedDirect: blocked,
              isPendingRequest: pending, mentionsMe: mentions,
              encrypted: encrypted, preview: preview)
    }

    private func compose(_ context: IncomingMessageNotificationPolicy.Context,
                         kind: ConversationKind = .direct, level: String? = nil,
                         text: String = "hello there") -> IncomingMessageNotification? {
        IncomingMessageNotificationPolicy.compose(
            conversation: conversation(kind: kind, level: level),
            sender: sender, text: text, context: context)
    }

    func testFullDirectAndGroup() {
        XCTAssertEqual(compose(context())?.title, "Ada Lovelace")
        XCTAssertEqual(compose(context())?.body, "hello there")
        XCTAssertEqual(compose(context(), kind: .group)?.title, "Builders")
        XCTAssertEqual(compose(context(), kind: .group)?.body, "Ada Lovelace: hello there")
    }

    func testSuppressionMatrix() {
        XCTAssertNil(compose(context(own: true)))
        XCTAssertNil(compose(context(open: true)))
        XCTAssertNil(compose(context(muted: true)))
        XCTAssertNil(compose(context(hidden: true)))
        XCTAssertNil(compose(context(blocked: true)))
        XCTAssertNil(compose(context(pending: true)))
        XCTAssertNil(compose(context(gate: false)), "locked or gate not ready")
        XCTAssertNil(compose(context(quiet: true)))
        XCTAssertNil(compose(context(), level: "none"))
        XCTAssertNil(compose(context(), level: "mentions"))
        XCTAssertNotNil(compose(context(mentions: true), level: "mentions"))
    }

    func testPreviewAndEncryptionNeverLeak() {
        XCTAssertEqual(compose(context(preview: .nameOnly))?.body, "New message")
        for note in [compose(context(preview: .none)),
                     compose(context(encrypted: true)),
                     compose(context(), level: "generic")] {
            XCTAssertEqual(note?.title, "New message")
            XCTAssertNil(note?.body)
            XCTAssertNil(note?.avatarURL)
            XCTAssertNil(note?.avatarInitials)
        }
    }

    /// Review 6382509642: an inbox preview has no isOwn, and the
    /// own-actor set starts (and can stay) empty. Empty is unknown, and
    /// unknown suppresses the preview outright -- never a full preview,
    /// and not a generic island either, of a message the person may
    /// have sent themselves from another device.
    func testEmptyOwnActorSetSuppressesPreviewPath() {
        let known = IncomingMessageNotificationPolicy.previewOwnIdentityKnown
        XCTAssertFalse(known([]))
        XCTAssertTrue(known(["me"]))
        XCTAssertNil(compose(context(ownKnown: known([]))))
        XCTAssertNil(compose(context(ownKnown: known([]), preview: .none)),
                     "suppressed, not made generic")
        XCTAssertNotNil(compose(context(ownKnown: known(["me"]))),
                        "once the set is known the same preview shows")
        XCTAssertNil(compose(context(), level: "some-future-level"),
                     "an unknown level fails closed, never as all")
    }
}
