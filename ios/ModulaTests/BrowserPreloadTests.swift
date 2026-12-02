import XCTest
import WebKit
@testable import Modula

/// Browser speed (speculative preload): at most one preload at a time, discarded
/// on timeout / scroll-away / failure / a tap for another link, and handed to the
/// browser on a tap for the same link. The tests never touch the network verdict:
/// the safety check is injected, and the gates/delay are overridden so the
/// state machine — not the network — is under test.
@MainActor
final class BrowserPreloadTests: XCTestCase {
    private let urlA = URL(string: "https://example.com/a")!
    private let urlB = URL(string: "https://example.com/b")!

    override func setUp() async throws {
        try await super.setUp()
        ModulaBrowserPreload.testStartDelay = 0
        ModulaBrowserPreload.testGatesAllow = true
    }

    override func tearDown() async throws {
        ModulaBrowserPreload.resetForTests()
        try await super.tearDown()
    }

    /// Let the preload's start task run (safety check + zero delay + gates).
    private func settle(milliseconds: UInt64 = 300) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    func testSecondRequestReplacesFirst() async {
        ModulaBrowserPreload.request(urlA) { true }
        ModulaBrowserPreload.request(urlB) { true }
        await settle()
        XCTAssertEqual(ModulaBrowserPreload.currentURL, urlB)
    }

    func testSameURLRequestDoesNotRestart() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        XCTAssertEqual(ModulaBrowserPreload.currentURL, urlA)
        // A repeat request for the same link keeps the running preload.
        ModulaBrowserPreload.request(urlA) { true }
        await settle(milliseconds: 100)
        XCTAssertEqual(ModulaBrowserPreload.currentURL, urlA)
        XCTAssertNotNil(ModulaBrowserPreload.currentState)
    }

    func testBlockedSafetyVerdictNeverPreloads() async {
        ModulaBrowserPreload.request(urlA) { false }
        await settle()
        XCTAssertNil(ModulaBrowserPreload.currentURL)
        XCTAssertNil(ModulaBrowserPreload.currentState)
    }

    func testTakeHandsOverMatchingURLAndSecondTakeIsNil() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        XCTAssertTrue(ModulaBrowserPreload.currentState == .loading || ModulaBrowserPreload.currentState == .ready)
        let view = ModulaBrowserPreload.take(for: urlA)
        XCTAssertNotNil(view)
        // The handed-over view runs in the shared pool + current store.
        XCTAssertTrue(view?.configuration.processPool === ModulaBrowserWarmup.sharedProcessPool)
        XCTAssertTrue(view?.configuration.websiteDataStore === ModulaBrowserWarmup.sharedStore)
        XCTAssertNil(ModulaBrowserPreload.currentURL)
        XCTAssertNil(ModulaBrowserPreload.take(for: urlA))
    }

    func testTakeForOtherURLDiscardsAndReturnsNil() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        XCTAssertNil(ModulaBrowserPreload.take(for: urlB))
        // The held preload for A was discarded by the tap for B.
        XCTAssertNil(ModulaBrowserPreload.currentURL)
    }

    func testTakeForFragmentVariantMatches() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        let withFragment = URL(string: "https://example.com/a#section")!
        XCTAssertNotNil(ModulaBrowserPreload.take(for: withFragment))
    }

    func testStalePreloadIsDiscarded() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        XCTAssertNotNil(ModulaBrowserPreload.currentURL)
        // Past both the ready TTL (90 s) and the max load time (120 s).
        ModulaBrowserPreload.discardIfStale(now: Date().addingTimeInterval(300))
        XCTAssertNil(ModulaBrowserPreload.currentURL)
    }

    func testFreshPreloadIsNotStale() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        ModulaBrowserPreload.discardIfStale(now: Date())
        XCTAssertEqual(ModulaBrowserPreload.currentURL, urlA)
    }

    func testCancelDiscardsOnlyMatchingURL() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        ModulaBrowserPreload.cancel(for: urlB)
        XCTAssertEqual(ModulaBrowserPreload.currentURL, urlA)
        ModulaBrowserPreload.cancel(for: urlA)
        XCTAssertNil(ModulaBrowserPreload.currentURL)
    }

    func testDiscardDropsThePreload() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        XCTAssertNotNil(ModulaBrowserPreload.currentURL)
        ModulaBrowserPreload.discard()
        XCTAssertNil(ModulaBrowserPreload.currentURL)
        XCTAssertNil(ModulaBrowserPreload.currentState)
    }
}
