import SwiftUI
import WebKit
import XCTest
@testable import Modula

private final class GubicRecordingSchemeTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    var response: URLResponse?
    var body = Data()
    var finished = false
    var failure: Error?
    init(_ url: URL, method: String = "GET", headers: [String: String] = [:]) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        self.request = request
    }
    func didReceive(_ response: URLResponse) { self.response = response }
    func didReceive(_ data: Data) { body.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: Error) { failure = error }
}

final class GubicBridgeTests: XCTestCase {
    private let caps: Set<String> = ["lifecycle", "score", "achievements"]

    func testParsesAllowedMessages() {
        XCTAssertEqual(GubicBridgeMessage.parse(["type": "ready"], capabilities: caps), .ready)
        XCTAssertEqual(GubicBridgeMessage.parse(["type": "score", "value": 42], capabilities: caps), .score(42))
        XCTAssertEqual(GubicBridgeMessage.parse(["type": "achievement", "key": "first-star"], capabilities: caps), .achievement("first-star"))
        XCTAssertEqual(GubicBridgeMessage.parse(["type": "gameOver", "score": 7], capabilities: caps), .gameOver(7))
    }

    func testDropsUnknownMalformedAndUndeclared() {
        XCTAssertNil(GubicBridgeMessage.parse("ready", capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "wallet.credit", "amount": 100], capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "score", "value": -1], capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "score", "value": "lots"], capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "achievement", "key": "Bad Key!"], capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "achievement", "key": "first-star"], capabilities: ["lifecycle"]))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "score", "value": 1, "pad": String(repeating: "x", count: 5000)], capabilities: caps))
    }

    func testRateLimiterCapsPerType() {
        var limiter = GubicBridgeRateLimiter()
        let now = Date()
        for _ in 0..<4 { XCTAssertTrue(limiter.allow("score", now: now)) }
        XCTAssertFalse(limiter.allow("score", now: now))
        XCTAssertTrue(limiter.allow("achievement", now: now))
        XCTAssertTrue(limiter.allow("score", now: now.addingTimeInterval(1.1)))
    }

    func testSchemeHandlerOnlyServesListedFilesOnItsOwnOrigin() {
        let handler = GubicSchemeHandler(files: GubicSampleGame.files)
        XCTAssertTrue(handler.allows(handler.entryURL))
        XCTAssertTrue(handler.allows(URL(string: "gubic://\(handler.origin)/game.js")!))
        XCTAssertFalse(handler.allows(URL(string: "gubic://\(handler.origin)/secret.js")!))
        XCTAssertFalse(handler.allows(URL(string: "gubic://other/index.html")!))
        XCTAssertFalse(handler.allows(URL(string: "gubic://\(handler.origin)/index.html?x=1")!))
        XCTAssertFalse(handler.allows(URL(string: "https://example.com/index.html")!))
        handler.close()
        XCTAssertFalse(handler.allows(handler.entryURL))
    }

    @MainActor
    func testTopNavigationIsAllowedOnlyToTheEntryDocument() throws {
        let handler = GubicSchemeHandler(files: GubicSampleGame.files.merging(
            ["art.svg": Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8),
             "other.html": Data("<p>other</p>".utf8)]) { $1 })
        XCTAssertTrue(handler.allowsNavigation(to: handler.entryURL, isMainFrame: true))
        XCTAssertFalse(handler.allowsNavigation(to: handler.entryURL, isMainFrame: false), "subframes are refused")
        for path in ["game.js", "art.svg", "other.html"] {
            let listed = try XCTUnwrap(URL(string: "gubic://\(handler.origin)/\(path)"))
            XCTAssertTrue(handler.allows(listed), "fixture must list \(path)")
            XCTAssertFalse(handler.allowsNavigation(to: listed, isMainFrame: true), "top navigation to \(path)")
        }
        for hostile in ["https://example.com/", "gubic://other/index.html", "gubic://\(handler.origin)/index.html?x=1"] {
            XCTAssertFalse(handler.allowsNavigation(to: try XCTUnwrap(URL(string: hostile)), isMainFrame: true), hostile)
        }
        handler.close()
        XCTAssertFalse(handler.allowsNavigation(to: handler.entryURL, isMainFrame: true))
    }

    @MainActor
    func testEveryGubicResponseCarriesAContentSecurityPolicy() throws {
        let handler = GubicSchemeHandler(files: GubicSampleGame.files.merging(
            ["art.svg": Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><script>1</script></svg>".utf8),
             "style.css": Data("body{}".utf8)]) { $1 })
        defer { handler.close() }
        for path in ["index.html", "game.js", "art.svg", "style.css"] {
            let task = GubicRecordingSchemeTask(try XCTUnwrap(URL(string: "gubic://\(handler.origin)/\(path)")))
            handler.serve(task)
            XCTAssertTrue(task.finished, path)
            let response = try XCTUnwrap(task.response as? HTTPURLResponse, path)
            let csp = try XCTUnwrap(response.value(forHTTPHeaderField: "Content-Security-Policy"), "\(path) has no CSP")
            XCTAssertEqual(response.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff", path)
            XCTAssertEqual(csp, WebGamePackageServe.headerContentSecurityPolicy, path)
            XCTAssertEqual(response.value(forHTTPHeaderField: "Cross-Origin-Resource-Policy"), "same-origin", path)
            XCTAssertNil(response.value(forHTTPHeaderField: "Set-Cookie"), path)
            if path == "index.html" {
                XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), "text/html; charset=utf-8", path)
            } else if path == "game.js" {
                XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), "text/javascript; charset=utf-8", path)
            } else if path == "style.css" {
                XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), "text/css; charset=utf-8", path)
            }
        }
    }

    func testSameOriginGetOfListedFilesIsAllowedAndPostOrUnlistedIsRejected() throws {
        let listed = Data("{\"ok\":true}".utf8)
        let handler = GubicSchemeHandler(files: GubicSampleGame.files.merging(
            ["level.json": listed]) { $1 })
        defer { handler.close() }
        let file = try XCTUnwrap(URL(string: "gubic://\(handler.origin)/level.json"))
        let missing = try XCTUnwrap(URL(string: "gubic://\(handler.origin)/missing.json"))

        let get = GubicRecordingSchemeTask(file)
        handler.serve(get)
        XCTAssertTrue(get.finished)
        XCTAssertNil(get.failure)
        let getResponse = try XCTUnwrap(get.response as? HTTPURLResponse)
        XCTAssertEqual(getResponse.statusCode, 200)
        XCTAssertEqual(get.body, listed)
        XCTAssertNil(getResponse.value(forHTTPHeaderField: "Set-Cookie"))
        XCTAssertNil(getResponse.value(forHTTPHeaderField: "Access-Control-Allow-Credentials"))

        let notFound = GubicRecordingSchemeTask(missing)
        handler.serve(notFound)
        XCTAssertTrue(notFound.finished)
        XCTAssertNil(notFound.failure)
        XCTAssertEqual((notFound.response as? HTTPURLResponse)?.statusCode, 404)

        let posted = GubicRecordingSchemeTask(file, method: "POST")
        handler.serve(posted)
        XCTAssertTrue(posted.finished)
        XCTAssertNil(posted.failure)
        let postResponse = try XCTUnwrap(posted.response as? HTTPURLResponse)
        XCTAssertEqual(postResponse.statusCode, 404)
        XCTAssertNil(postResponse.value(forHTTPHeaderField: "Allow"))
        XCTAssertNil(postResponse.value(forHTTPHeaderField: "Set-Cookie"))

        for method in ["HEAD", "OPTIONS"] {
            let task = GubicRecordingSchemeTask(file, method: method)
            handler.serve(task)
            XCTAssertTrue(task.finished, method)
            XCTAssertEqual((task.response as? HTTPURLResponse)?.statusCode, 404, method)
            XCTAssertNil((task.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Allow"), method)
        }

        var queried = URLComponents(url: file, resolvingAgainstBaseURL: false)
        queried?.query = "cache=1"
        let query = GubicRecordingSchemeTask(try XCTUnwrap(queried?.url))
        handler.serve(query)
        XCTAssertEqual((query.response as? HTTPURLResponse)?.statusCode, 404)

        var root = URLComponents()
        root.scheme = "gubic"
        root.host = handler.origin
        root.path = "/"
        let bare = GubicRecordingSchemeTask(try XCTUnwrap(root.url))
        handler.serve(bare)
        XCTAssertEqual((bare.response as? HTTPURLResponse)?.statusCode, 404)

        let inventory = GubicRecordingSchemeTask(try XCTUnwrap(URL(string: "gubic://\(handler.origin)/game.files.json")))
        handler.serve(inventory)
        XCTAssertEqual((inventory.response as? HTTPURLResponse)?.statusCode, 404)

        let cookie = GubicRecordingSchemeTask(file, headers: ["Cookie": "session=secret"])
        handler.serve(cookie)
        XCTAssertEqual((cookie.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertNil((cookie.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Set-Cookie"))
        XCTAssertEqual(cookie.body, listed)

        let payload = Data("abcdefgh".utf8)
        let rangedHandler = GubicSchemeHandler(files: ["index.html": Data("<p></p>".utf8), "clip.bin": payload])
        defer { rangedHandler.close() }
        let clip = try XCTUnwrap(URL(string: "gubic://\(rangedHandler.origin)/clip.bin"))
        let partial = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=0-3"])
        rangedHandler.serve(partial)
        let partialResponse = try XCTUnwrap(partial.response as? HTTPURLResponse)
        XCTAssertEqual(partialResponse.statusCode, 206)
        XCTAssertEqual(partialResponse.value(forHTTPHeaderField: "Content-Range"), "bytes 0-3/8")
        XCTAssertEqual(partial.body, Data("abcd".utf8))
        let multi = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=0-1,2-3"])
        rangedHandler.serve(multi)
        XCTAssertEqual((multi.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(multi.body, payload)
        let unsat = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=100-101"])
        rangedHandler.serve(unsat)
        XCTAssertEqual((unsat.response as? HTTPURLResponse)?.statusCode, 416)
        XCTAssertEqual((unsat.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"), "bytes */8")
        XCTAssertEqual((unsat.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8")
        XCTAssertTrue(unsat.body.isEmpty)

        let suffix = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=-3"])
        rangedHandler.serve(suffix)
        let suffixResponse = try XCTUnwrap(suffix.response as? HTTPURLResponse)
        XCTAssertEqual(suffixResponse.statusCode, 206)
        XCTAssertEqual(suffixResponse.value(forHTTPHeaderField: "Content-Range"), "bytes 5-7/8")
        XCTAssertEqual(suffix.body, Data("fgh".utf8))

        let openEnd = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=0-"])
        rangedHandler.serve(openEnd)
        XCTAssertEqual((openEnd.response as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual((openEnd.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"), "bytes 0-7/8")
        XCTAssertEqual(openEnd.body, payload)

        let minusZero = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=-0"])
        rangedHandler.serve(minusZero)
        XCTAssertEqual((minusZero.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(minusZero.body, payload)

        let inverted = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=5-3"])
        rangedHandler.serve(inverted)
        XCTAssertEqual((inverted.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(inverted.body, payload)

        let overflow = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=99999999999999999999-"])
        rangedHandler.serve(overflow)
        XCTAssertEqual((overflow.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(overflow.body, payload)

        let plus = GubicRecordingSchemeTask(clip, headers: ["Range": "bytes=+0-3"])
        rangedHandler.serve(plus)
        XCTAssertEqual((plus.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(plus.body, payload)

        let emptyFiles = GubicSchemeHandler(files: ["index.html": Data("<p></p>".utf8), "empty.bin": Data()])
        defer { emptyFiles.close() }
        let emptyURL = try XCTUnwrap(URL(string: "gubic://\(emptyFiles.origin)/empty.bin"))
        for range in ["bytes=0-", "bytes=-5", "bytes=0-1"] {
            let empty = GubicRecordingSchemeTask(emptyURL, headers: ["Range": range])
            emptyFiles.serve(empty)
            let emptyResponse = try XCTUnwrap(empty.response as? HTTPURLResponse, range)
            XCTAssertEqual(emptyResponse.statusCode, 416, range)
            XCTAssertEqual(emptyResponse.value(forHTTPHeaderField: "Content-Range"), "bytes */0", range)
            XCTAssertEqual(emptyResponse.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8", range)
            XCTAssertTrue(empty.body.isEmpty, range)
        }

        let named = Data("ok".utf8)
        let nested = Data("nested".utf8)
        let names = GubicSchemeHandler(files: [
            "index.html": Data("<p></p>".utf8),
            "a b.png": named,
            "café.png": named,
            "dir/file.png": nested,
        ])
        defer { names.close() }
        func namedURL(_ path: String) throws -> URL {
            var components = URLComponents()
            components.scheme = "gubic"
            components.host = names.origin
            components.path = path.hasPrefix("/") ? path : "/" + path
            return try XCTUnwrap(components.url)
        }
        let space = GubicRecordingSchemeTask(try namedURL("a b.png"))
        names.serve(space)
        XCTAssertEqual((space.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(space.body, named)
        let accent = GubicRecordingSchemeTask(try namedURL("café.png"))
        names.serve(accent)
        XCTAssertEqual((accent.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(accent.body, named)
        let encodedSlash = try XCTUnwrap(URL(string: "gubic://\(names.origin)/dir%2Ffile.png"))
        XCTAssertFalse(names.allows(encodedSlash))
        let slash = GubicRecordingSchemeTask(encodedSlash)
        names.serve(slash)
        XCTAssertEqual((slash.response as? HTTPURLResponse)?.statusCode, 404)
        let nestedOK = GubicRecordingSchemeTask(try namedURL("dir/file.png"))
        names.serve(nestedOK)
        XCTAssertEqual((nestedOK.response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(nestedOK.body, nested)
    }

    func testSampleGameDeclaresAStrictCSPAndUsesTheBridge() throws {
        let html = try XCTUnwrap(String(data: XCTUnwrap(GubicSampleGame.files["index.html"]), encoding: .utf8))
        XCTAssertTrue(html.contains("connect-src 'none'"))
        XCTAssertTrue(html.contains("script-src 'self'"))
        XCTAssertTrue(html.contains("worker-src 'none'"))
        let js = try XCTUnwrap(String(data: XCTUnwrap(GubicSampleGame.files["game.js"]), encoding: .utf8))
        XCTAssertTrue(js.contains("bridge.unlockAchievement"))
        XCTAssertEqual(Set(GubicSampleGame.achievements.map(\.key)), ["first-star", "ten-stars", "orbit-master"])
    }

    func testCapabilitiesFailClosedUntilLoaded() {
        XCTAssertFalse(GubicCapabilities().allows("gubic_play"))
        let loaded = GubicCapabilities(json: .object([
            "tier": .string("core"),
            "capabilities": .array([
                .object(["id": .string("gubic_play"), "available": .bool(true)]),
                .object(["id": .string("gubic_creator_monetisation"), "available": .bool(false)]),
                .object(["id": .string("gubic_lobby_size"), "available": .bool(true), "value": .number(8)]),
            ]),
        ]))
        XCTAssertTrue(loaded.allows("gubic_play"))
        XCTAssertFalse(loaded.allows("gubic_creator_monetisation"))
        XCTAssertEqual(loaded.lobbySize, 8)
    }
}

final class WebGameHostBridgeTests: XCTestCase {
    func testKnownCapabilitiesAreTheBridgeV1SetOnly() {
        XCTAssertEqual(WebGameHostBridge.knownCapabilities,
                       ["lifecycle", "score", "achievements", "player.profile", "storage.namespaced"])
    }

    func testServerCapabilitiesAreStrippedToTheKnownSetAndAbsentMeansLifecycle() {
        let granted = GubicGame(json: .object([
            "gameId": .string("g"), "title": .string("G"),
            "bridge": .object(["capabilities": .array([
                .string("score"), .string("wallet.credit"), .string("secureStorage")])]),
        ]))
        XCTAssertEqual(granted?.bridgeCapabilities, ["score"])
        let absent = GubicGame(json: .object(["gameId": .string("g"), "title": .string("G")]))
        XCTAssertEqual(absent?.bridgeCapabilities, ["lifecycle"])
        let empty = GubicGame(json: .object([
            "gameId": .string("g"), "title": .string("G"),
            "bridge": .object(["capabilities": .array([])]),
        ]))
        XCTAssertEqual(empty?.bridgeCapabilities, [])
    }

    func testHelloExposesTheHandleOnlyWhenPlayerProfileWasGranted() {
        let granted = WebGameHostBridge.hello(reduceMotion: false,
                                              capabilities: ["lifecycle", "player.profile"],
                                              playerHandle: "someone")
        XCTAssertEqual((granted["player"] as? [String: String])?["handle"], "someone")
        let ungranted = WebGameHostBridge.hello(reduceMotion: false,
                                                capabilities: ["lifecycle", "score"],
                                                playerHandle: "someone")
        XCTAssertTrue(ungranted["player"] is NSNull)
    }

    func testHelloDefaultsToLifecycleOnlyAndNoPlayer() {
        let hello = WebGameHostBridge.hello(reduceMotion: true, locale: "en-GB")
        XCTAssertEqual(hello["bridgeVersion"] as? Int, 1)
        XCTAssertEqual(hello["reduceMotion"] as? Bool, true)
        XCTAssertEqual(hello["locale"] as? String, "en-GB")
        XCTAssertEqual(hello["capabilities"] as? [String], ["lifecycle"])
        XCTAssertTrue(hello["player"] is NSNull)
    }

    func testPauseEventsCoverBothBridgeAndLegacyNames() {
        XCTAssertEqual(WebGameHostBridge.pauseEvents(resumed: false), ["gubic:pause", "modula:pause"])
        XCTAssertEqual(WebGameHostBridge.pauseEvents(resumed: true), ["gubic:resume", "modula:resume"])
    }

    func testBootstrapScriptExposesFrozenGubicAPI() {
        let script = GubicBridgeMessage.bootstrapScript(hello: WebGameHostBridge.hello(reduceMotion: false))
        XCTAssertTrue(script.contains("window.webkit.messageHandlers.gubic.postMessage"))
        XCTAssertTrue(script.contains("Object.defineProperty(window, 'gubic'"))
        XCTAssertTrue(script.contains("gubic:hello"))
        XCTAssertTrue(script.contains("version: 1"))
    }

    func testOrbitArenaAchievementsParseUnderHostCapabilities() {
        for key in ["first-orb", "arena-50", "arena-100"] {
            XCTAssertEqual(
                GubicBridgeMessage.parse(["type": "achievement", "key": key], capabilities: ["lifecycle", "score", "achievements"]),
                .achievement(key))
        }
        XCTAssertEqual(
            GubicBridgeMessage.parse(["type": "score", "value": 10], capabilities: ["lifecycle", "score", "achievements"]),
            .score(10))
    }
}

/// Product Hub overhaul B: one taxonomy, each game once, no raw noise.
final class ProductHubOverhaulBTests: XCTestCase {
    func testBundledIsNeverInstalledAndInstalledWins() {
        let products = ["vault", "finance", "other"]
        XCTAssertEqual(ModuleLibraryTaxonomy.installedIDs(productIDs: products, installed: []), [])
        XCTAssertEqual(ModuleLibraryTaxonomy.includedIDs(productIDs: products, installed: [],
                                                          bundled: ["vault", "finance"]),
                       ["vault", "finance"])
        // Once installed, a bundled product is in exactly one group.
        XCTAssertEqual(ModuleLibraryTaxonomy.installedIDs(productIDs: products, installed: ["vault"]), ["vault"])
        XCTAssertEqual(ModuleLibraryTaxonomy.includedIDs(productIDs: products, installed: ["vault"],
                                                          bundled: ["vault", "finance"]),
                       ["finance"])
    }

    func testLoadingAndFailureAreNeverZero() {
        XCTAssertEqual(ModuleLibraryTaxonomy.countLine(loaded: false, failed: false, count: 0), "Checking…")
        XCTAssertFalse(ModuleLibraryTaxonomy.countLine(loaded: false, failed: true, count: 0).contains("0"))
        XCTAssertEqual(ModuleLibraryTaxonomy.countLine(loaded: true, failed: false, count: 0), "Nothing installed yet")
        XCTAssertEqual(ModuleLibraryTaxonomy.countLine(loaded: true, failed: false, count: 1),
                       "1 installed for this identity")
    }

    func testStateLineKeepsYourVersionAndRealStates() {
        XCTAssertEqual(ModuleLibraryTaxonomy.stateLine(status: "enabled", yourVersion: "2.0.2",
                                                        latestVersion: "2.1.0", updateOffered: true),
                       "Your version 2.0.2 · 2.1.0 is available")
        XCTAssertEqual(ModuleLibraryTaxonomy.stateLine(status: "disabled", yourVersion: "2.0.2",
                                                        latestVersion: "2.1.0", updateOffered: true),
                       "Turned off · your version 2.0.2")
        XCTAssertEqual(ModuleLibraryTaxonomy.stateLine(status: "updating", yourVersion: "2.0.2",
                                                        latestVersion: "2.1.0", updateOffered: true),
                       "Updating…")
        XCTAssertEqual(ModuleLibraryTaxonomy.stateLine(status: "enabled", yourVersion: nil,
                                                        latestVersion: "2.1.0", updateOffered: false),
                       "Version unknown", "latest is never dressed as yours")
    }

    func testGubicShelvesShowEachGameOnce() {
        let shelves = GubicPresentation.shelves(featured: ["a", "ghost"], newReleases: ["a", "b"],
                                                all: ["a", "b", "c"])
        XCTAssertEqual(shelves.map(\.title), ["Featured by Modula", "New releases", "More games"])
        XCTAssertEqual(shelves.flatMap(\.ids), ["a", "b", "c"])
        XCTAssertEqual(GubicPresentation.shelves(featured: [], newReleases: [], all: ["a"]).map(\.title),
                       ["All games"])
        XCTAssertTrue(GubicPresentation.shelves(featured: [], newReleases: [], all: []).isEmpty)
    }

    func testGubicLibraryLineOmitsZeroNoise() {
        XCTAssertEqual(GubicPresentation.libraryLine(playCount: 0, totalPlaySeconds: 0,
                                                      achievements: 0, listed: true),
                       "In your library")
        XCTAssertEqual(GubicPresentation.libraryLine(playCount: 1, totalPlaySeconds: 130,
                                                      achievements: 1, listed: false),
                       "1 play · 2 min played · 1 achievement · no longer listed")
        XCTAssertNil(GubicPresentation.runtimeTitle("some-internal-code"))
        XCTAssertEqual(GubicPresentation.runtimeTitle("html5-javascript"), "Web game")
    }

    func testGubicHomeRowsEarnTheirPlace() {
        XCTAssertEqual(GubicPresentation.homeSections(continueCount: 0, activityCount: 0), [])
        XCTAssertEqual(GubicPresentation.homeSections(continueCount: 2, activityCount: 0),
                       ["Continue playing"])
        XCTAssertEqual(GubicPresentation.homeSections(continueCount: 1, activityCount: 3),
                       ["Continue playing", "Friends"])
        XCTAssertEqual(GubicPresentation.continueLine(sessionActive: true, lastPlayed: "yesterday", playCount: 3),
                       "Session in progress · 3 plays")
        XCTAssertEqual(GubicPresentation.continueLine(sessionActive: false, lastPlayed: "yesterday", playCount: 1),
                       "Last played yesterday · 1 play")
        XCTAssertEqual(GubicPresentation.activityLine(kind: "recentlyPlayed", displayName: "Ana",
                                                      gameTitle: "Orbit Tap", achievementTitle: nil),
                       "Ana played Orbit Tap")
        XCTAssertEqual(GubicPresentation.activityLine(kind: "achievement", displayName: "Ana",
                                                      gameTitle: "Orbit Tap", achievementTitle: "First star"),
                       "Ana earned First star in Orbit Tap")
        // Unknown kinds and title-less achievements are dropped, not rendered.
        XCTAssertNil(GubicPresentation.activityLine(kind: "challengeWon", displayName: "Ana",
                                                    gameTitle: "Orbit Tap", achievementTitle: nil))
        XCTAssertNil(GubicPresentation.activityLine(kind: "achievement", displayName: "Ana",
                                                    gameTitle: "Orbit Tap", achievementTitle: nil))
        XCTAssertNil(GubicPresentation.relative("not a date"))
        XCTAssertNil(GubicActivitySharing(json: nil))
        XCTAssertEqual(GubicActivitySharing(json: .object(["shareRecentlyPlayed": .bool(true),
                                                           "shareAchievements": .bool(false)])),
                       GubicActivitySharing(shareRecentlyPlayed: true, shareAchievements: false))
    }

    func testGubicHomeModelsDropUnbackedRows() {
        let game: JSONValue = .object(["gameId": .string("digital.modula.games.orbit"),
                                       "title": .string("Orbit Tap")])
        XCTAssertNotNil(GubicContinueItem(json: .object([
            "gameId": .string("digital.modula.games.orbit"), "game": game,
            "lastPlayedAt": .string("2026-12-12T00:00:00.000Z"), "playCount": .number(3),
            "totalPlaySeconds": .number(600), "sessionActive": .bool(false)])))
        // A row without its published game is not resumable truth.
        XCTAssertNil(GubicContinueItem(json: .object(["gameId": .string("digital.modula.games.gone")])))
        XCTAssertNil(GubicFriendActivity(json: .object([
            "kind": .string("challengeWon"), "at": .string("2026-12-12T00:00:00.000Z"),
            "identity": .object(["handle": .string("ana"), "displayName": .string("Ana")]),
            "game": game, "achievement": .null])))
        let activity = GubicFriendActivity(json: .object([
            "kind": .string("recentlyPlayed"), "at": .string("2026-12-12T00:00:00.000Z"),
            "identity": .object(["handle": .string("ana"), "displayName": .string("Ana")]),
            "game": game, "achievement": .null]))
        XCTAssertEqual(activity?.line, "Ana played Orbit Tap")
    }

    @MainActor
    func testGubicIdentityChangeClearsAccountScopedRows() {
        let store = GubicStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        let game: JSONValue = .object(["gameId": .string("digital.modula.games.orbit"),
                                       "title": .string("Orbit Tap")])
        store.friendActivity = [GubicFriendActivity(json: .object([
            "kind": .string("recentlyPlayed"), "at": .string("2026-12-12T00:00:00.000Z"),
            "identity": .object(["handle": .string("ana"), "displayName": .string("Ana")]),
            "game": game, "achievement": .null]))!]
        store.continuePlaying = [GubicContinueItem(json: .object([
            "gameId": .string("digital.modula.games.orbit"), "game": game,
            "lastPlayedAt": .string("2026-12-12T00:00:00.000Z"), "playCount": .number(3),
            "totalPlaySeconds": .number(600), "sessionActive": .bool(false)]))!]
        store.activitySharing = GubicActivitySharing(shareRecentlyPlayed: true, shareAchievements: true)
        store.homeState = .loaded
        store.resetForIdentityChange()
        XCTAssertTrue(store.friendActivity.isEmpty)
        XCTAssertTrue(store.continuePlaying.isEmpty)
        XCTAssertTrue(store.library.isEmpty)
        XCTAssertNil(store.activitySharing)
        XCTAssertEqual(store.homeState, .idle)
    }

    func testGubicResultsSortIsStableAndFilteredOnly() {
        func game(_ id: String, _ title: String, _ genre: String) -> GubicGame {
            GubicGame(json: .object(["gameId": .string(id), "title": .string(title),
                                     "genre": .string(genre)]))!
        }
        let games = [game("c", "Orbit Tap", "Puzzle"),
                     game("a", "arena drift", "Racing"),
                     game("b", "Orbit Tap", "Puzzle"),
                     game("d", "Meadow", ""),
                     game("e", "Beacon", "Puzzle")]
        // Catalogue is the unchanged default: exactly the input order.
        XCTAssertEqual(GubicResultsSort.catalogue.apply(games).map(\.id),
                       ["c", "a", "b", "d", "e"])
        // Title, case-insensitively, with the duplicate titles keeping
        // their catalogue order (c before b) on every render.
        XCTAssertEqual(GubicResultsSort.title.apply(games).map(\.id),
                       ["a", "e", "d", "c", "b"])
        // Genre, then title inside a genre, stable ties, and a game with
        // no genre last rather than first under a blank.
        XCTAssertEqual(GubicResultsSort.genre.apply(games).map(\.id),
                       ["e", "c", "b", "a", "d"])
        // Whitespace and newlines are trimmed the same way: a padded
        // genre sorts as that genre, and a newline-only genre is no
        // genre at all, so it goes last.
        let padded = [game("n", "Alpine", "\n \t"),
                      game("p", "Beacon", " \nPuzzle\n "),
                      game("r", "Arena", "Racing")]
        XCTAssertEqual(GubicResultsSort.genre.apply(padded).map(\.id),
                       ["p", "r", "n"])
        // No games in, none invented; one game is itself in every order.
        for sort in GubicResultsSort.allCases {
            XCTAssertTrue(sort.apply([]).isEmpty)
            XCTAssertEqual(sort.apply([games[0]]).map(\.id), ["c"])
        }
        // Only the three real orders exist, and an unknown stored value
        // falls back to catalogue order.
        XCTAssertEqual(GubicResultsSort.allCases.map(\.label),
                       ["Catalogue order", "Title", "Genre"])
        XCTAssertEqual(GubicResultsSort.stored("popularity"), .catalogue)
        XCTAssertEqual(GubicResultsSort.stored(""), .catalogue)
        XCTAssertEqual(GubicResultsSort.stored("genre"), .genre)
        // The Picker selection is the resolved sort's raw value, so an
        // unknown or empty stored value selects the Catalogue order
        // tag that exists, never no tag at all.
        for raw in ["popularity", ""] {
            XCTAssertEqual(GubicResultsSort.stored(raw).rawValue,
                           GubicResultsSort.catalogue.rawValue)
            XCTAssertTrue(GubicResultsSort.allCases.map(\.rawValue)
                .contains(GubicResultsSort.stored(raw).rawValue))
        }
    }

    func testStudioLanguageNeverClaimsPublishing() {
        XCTAssertEqual(DeveloperStudioLanguage.projectLine(template: "records", version: "0.1.0",
                                                             installedHere: false),
                       "Records you can add and edit · version 0.1.0 · local draft")
        XCTAssertTrue(DeveloperStudioLanguage.projectLine(template: "basic", version: "0.2.0",
                                                            installedHere: true)
            .contains("installed on this iPhone"))
    }

    func testReferenceDrawerShowsOnlyRealSuppliedFields() {
        // Find 384: absent and blank fields stay absent; no placeholder,
        // hint or answer-key slot exists in the content at all.
        XCTAssertNil(GubicReferenceContent.summary(bundled: nil, server: nil))
        XCTAssertNil(GubicReferenceContent.summary(bundled: "  \n ", server: nil))
        XCTAssertEqual(GubicReferenceContent.summary(bundled: " Bundled. ", server: nil), "Bundled.")
        XCTAssertTrue(GubicReferenceContent.facts(server: nil).isEmpty)
        let sparse = GubicGame(json: .object(["gameId": .string("g"), "title": .string("Game"),
                                              "genre": .string(" Puzzle ")]))!
        XCTAssertEqual(GubicReferenceContent.facts(server: sparse),
                       [GubicReferenceFact(label: "Genre", value: "Puzzle")])
        // The bundled sample carries its own real summary and achievements.
        XCTAssertEqual(GubicGameSource.sample.bundledSummary, GubicSampleGame.summary)
        XCTAssertFalse(GubicGameSource.sample.localAchievements.isEmpty)
    }

    func testReferenceDrawerResumesOnlyWhatItPaused() {
        XCTAssertTrue(GubicReferenceContent.resumesOnClose(wasPausedBeforeDrawer: false, processFailed: false))
        XCTAssertFalse(GubicReferenceContent.resumesOnClose(wasPausedBeforeDrawer: true, processFailed: false))
        XCTAssertFalse(GubicReferenceContent.resumesOnClose(wasPausedBeforeDrawer: false, processFailed: true))
        XCTAssertFalse(GubicReferenceContent.resumesOnClose(wasPausedBeforeDrawer: true, processFailed: true))
    }

    func testReferenceReadsRetryFailureButKeepLoadedEmpty() throws {
        // Detail and achievements are separate reads: a loaded detail
        // leaves a failed achievements read failed, with no rows invented
        // for it, and the next open or retry reads it again.
        let game = GubicGame(json: .object(["gameId": .string("g"), "title": .string("Game")]))!
        let detail = GubicReferenceRead<GubicGame>.loaded(game)
        var achievements = GubicReferenceRead<[GubicAchievement]>.failed
        XCTAssertFalse(detail.needsRead)
        XCTAssertTrue(achievements.needsRead)
        XCTAssertTrue(achievements.hasFailed)
        XCTAssertNil(achievements.value)
        // An in-flight read is not started twice.
        achievements = .loading
        XCTAssertFalse(achievements.needsRead)
        XCTAssertTrue(achievements.isLoading)
        // A loaded empty list is a real answer, distinct from failure,
        // and is not read again on reopen.
        achievements = .loaded([])
        XCTAssertFalse(achievements.needsRead)
        XCTAssertFalse(achievements.hasFailed)
        XCTAssertEqual(achievements.value, [])
        XCTAssertTrue(GubicReferenceRead<GubicGame>.notLoaded.needsRead)
        XCTAssertTrue(GubicReferenceRead<GubicGame>.failed.needsRead)

        // The wire read fails closed the same way: only a real empty
        // items array means no achievements.
        XCTAssertEqual(try GubicAchievement.list(from: .object(["items": .array([])])), [])
        XCTAssertThrowsError(try GubicAchievement.list(from: .object([:])))
        XCTAssertThrowsError(try GubicAchievement.list(from: .object(["items": .string("none")])))
        XCTAssertThrowsError(try GubicAchievement.list(from: .object([
            "items": .array([.object(["title": .string("No key")])]),
        ])))
        let rows = try GubicAchievement.list(from: .object([
            "items": .array([.object(["key": .string("first"), "title": .string("First")])]),
        ]))
        XCTAssertEqual(rows.map(\.key), ["first"])
    }
}

/// storage.namespaced: a verified game's save survives closing it, updating
/// it and rolling it back, and never leaks to another game or account.
final class GubicGameStorageTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }
    private func module(_ account: String = "a", _ game: String = "digital.modula.games.snake") -> URL {
        root.appendingPathComponent(account).appendingPathComponent(game)
    }

    func testSaveSurvivesCloseAndReopen() {
        let store = GubicGameStorage(moduleDirectory: module())
        XCTAssertTrue(store.apply(.storageSet(key: "snake.best", value: "150")))
        XCTAssertTrue(store.apply(.storageSet(key: "snake.settings", value: "{\"theme\":\"ember\"}")))
        store.flush()
        // A fresh instance is the next launch: same directory, no shared memory.
        XCTAssertEqual(GubicGameStorage(moduleDirectory: module()).snapshot,
                       ["snake.best": "150", "snake.settings": "{\"theme\":\"ember\"}"])
    }

    func testSaveIsKeyedByInstallNotSlotOrDigest() throws {
        // The file sits beside the slots, so replacing ACTIVE with a new
        // digest (update) or restoring PREVIOUS_GOOD cannot orphan it.
        let store = GubicGameStorage(moduleDirectory: module())
        store.apply(.storageSet(key: "best", value: "9")); store.flush()
        XCTAssertEqual(store.fileURL.deletingLastPathComponent().path, module().path)
        for slot in ["ACTIVE", "PREVIOUS_GOOD", "STAGED"] {
            let dir = module().appendingPathComponent(slot)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.removeItem(at: dir)
        }
        XCTAssertEqual(GubicGameStorage(moduleDirectory: module()).snapshot["best"], "9")
    }

    func testNamespacesDoNotLeakAcrossGamesOrAccounts() {
        let mine = GubicGameStorage(moduleDirectory: module())
        mine.apply(.storageSet(key: "best", value: "9")); mine.flush()
        XCTAssertTrue(GubicGameStorage(moduleDirectory: module("a", "digital.modula.games.chess")).snapshot.isEmpty)
        XCTAssertTrue(GubicGameStorage(moduleDirectory: module("b")).snapshot.isEmpty)
    }

    func testUninstallAndAccountPurgeRemoveTheSave() throws {
        let store = ModuleArtifactStore(root: root)
        let save = GubicGameStorage(moduleDirectory: store.moduleRoot(accountID: "a", moduleId: "g"))
        save.apply(.storageSet(key: "best", value: "9")); save.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: save.fileURL.path))
        try store.removeModule(accountID: "a", moduleId: "g")
        XCTAssertFalse(FileManager.default.fileExists(atPath: save.fileURL.path))
        let again = GubicGameStorage(moduleDirectory: store.moduleRoot(accountID: "a", moduleId: "g"))
        again.apply(.storageSet(key: "best", value: "1")); again.flush()
        try store.purgeAllAccounts()
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.fileURL.path))
    }

    func testQuotaIsEnforcedNativelyAndRejectionKeepsTheOldSave() {
        let store = GubicGameStorage(moduleDirectory: module())
        XCTAssertTrue(store.apply(.storageSet(key: "world", value: String(repeating: "a", count: 90_000))))
        XCTAssertFalse(store.apply(.storageSet(key: "world",
                                               value: String(repeating: "a", count: GubicGameStorage.maximumValueBytes + 1))))
        XCTAssertFalse(store.apply(.storageSet(key: String(repeating: "k", count: 257), value: "1")))
        XCTAssertFalse(store.apply(.storageSet(key: "", value: "1")))
        XCTAssertEqual(store.snapshot["world"]?.count, 90_000, "a rejected write never truncates the save")
        let many = GubicGameStorage(moduleDirectory: module("a", "many"))
        for index in 0..<GubicGameStorage.maximumEntries {
            XCTAssertTrue(many.apply(.storageSet(key: "k\(index)", value: "1")))
        }
        XCTAssertFalse(many.apply(.storageSet(key: "one-too-many", value: "1")))
        XCTAssertTrue(many.apply(.storageSet(key: "k0", value: "2")), "updating an existing key still works at the cap")
    }

    func testLegacyMigrationOnlyIntoANamespaceThatNeverHadAFile() {
        let store = GubicGameStorage(moduleDirectory: module())
        XCTAssertTrue(store.canMigrateLegacy)
        XCTAssertTrue(store.apply(.storageMigrate(["word.streak": "7"])))
        XCTAssertFalse(store.canMigrateLegacy)
        XCTAssertFalse(store.apply(.storageMigrate(["word.streak": "999"])), "migration is one-time")
        store.flush()
        XCTAssertEqual(GubicGameStorage(moduleDirectory: module()).snapshot, ["word.streak": "7"])
        // A cleared save stays cleared: the empty envelope blocks resurrection.
        let cleared = GubicGameStorage(moduleDirectory: module())
        cleared.apply(.storageClear); cleared.flush()
        let reopened = GubicGameStorage(moduleDirectory: module())
        XCTAssertTrue(reopened.snapshot.isEmpty)
        XCTAssertFalse(reopened.canMigrateLegacy)
        XCTAssertFalse(reopened.apply(.storageMigrate(["word.streak": "7"])))
    }

    func testCorruptOrNewerFileFailsClosedAndIsNeverOverwritten() throws {
        for bytes in ["not json", "{\"schemaVersion\":99,\"entries\":{\"best\":\"9\"}}"] {
            let dir = module("a", "g\(bytes.count)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent(GubicGameStorage.fileName)
            try Data(bytes.utf8).write(to: file)
            let store = GubicGameStorage(moduleDirectory: dir)
            XCTAssertFalse(store.isUsable)
            XCTAssertFalse(store.apply(.storageSet(key: "best", value: "1")))
            store.flush()
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), bytes)
        }
    }

    func testStorageMessagesNeedTheCapabilityAndEscapeTheControlCap() {
        let caps: Set<String> = ["lifecycle", "storage.namespaced"]
        let world = String(repeating: "a", count: 90_000)
        XCTAssertEqual(GubicBridgeMessage.parse(["type": "storage.set", "key": "world", "value": world], capabilities: caps),
                       .storageSet(key: "world", value: world), "a real save is far over the 4 KB control cap")
        XCTAssertNil(GubicBridgeMessage.parse(["type": "storage.set", "key": "k", "value": "1"], capabilities: ["lifecycle"]))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "storage.set", "key": "k", "value": 1], capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "storage.migrate", "entries": ["k": 1]], capabilities: caps))
        XCTAssertNil(GubicBridgeMessage.parse(["type": "storage.wipeEverything"], capabilities: caps))
        XCTAssertEqual(GubicBridgeMessage.parse(["type": "storage.clear"], capabilities: caps), .storageClear)
        // Control messages keep their small cap.
        XCTAssertNil(GubicBridgeMessage.parse(["type": "score", "value": 1, "pad": world], capabilities: caps.union(["score"])))
    }

    func testLocalStorageIsAHostBaselineNotAServerGrant() {
        XCTAssertEqual(WebGameHostBridge.withLocalStorage(["lifecycle"]), ["lifecycle", "storage.namespaced"])
        XCTAssertEqual(WebGameHostBridge.withLocalStorage([]), ["storage.namespaced"])
    }

    func testBootstrapSeedsTheSaveSynchronouslyOnlyWhenGivenOne() {
        let seeded = GubicBridgeMessage.bootstrapScript(hello: ["bridgeVersion": 1],
                                                        storage: ["snake.best": "150"], migrateLegacyStorage: true)
        XCTAssertTrue(seeded.contains("\"snake.best\":\"150\""))
        XCTAssertTrue(seeded.contains("Object.defineProperty(window, 'localStorage'"))
        XCTAssertTrue(seeded.contains("storage.migrate"))
        let bare = GubicBridgeMessage.bootstrapScript(hello: ["bridgeVersion": 1])
        XCTAssertTrue(bare.contains("const seed = null;"), "no namespace, no shim: the sample stays save-less")
    }
}

/// X find 815: the join code keeps its exact characters and carries the
/// spell-out speech attribute over the whole code.
final class GubicLobbyCodeSpeechTests: XCTestCase {
    func testCodeIsUnchangedAndSpelledOut() {
        let text = GubicLobbyRoomView.spelledOutCode("K7Q2XA")
        XCTAssertEqual(String(text.characters), "K7Q2XA")
        XCTAssertEqual(text.runs.count, 1)
        XCTAssertEqual(text.runs.first?.accessibilitySpeechSpellsOutCharacters, true)
    }
}
