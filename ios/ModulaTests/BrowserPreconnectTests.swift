import XCTest
@testable import Modula

/// Browser speed (preconnect on link visibility): DNS + TLS only, no fetch —
/// cheap, capped, cancellable, and never double-connecting when a preload is
/// already live for the same host. The state machine is tested with held
/// (non-)connections so cap / cancel / dedup are deterministic; one test
/// performs a real handshake to prove the transport mechanism completes.
@MainActor
final class BrowserPreconnectTests: XCTestCase {
    private let urlA = URL(string: "https://example.com/a")!
    private let urlB = URL(string: "https://example.org/b")!
    private let urlC = URL(string: "https://example.net/c")!

    override func setUp() async throws {
        try await super.setUp()
        ModulaBrowserPreconnect.testGatesAllow = true
        ModulaBrowserPreconnect.testHoldConnections = true
        ModulaBrowserPreload.testStartDelay = 0
        ModulaBrowserPreload.testGatesAllow = true
    }

    override func tearDown() async throws {
        ModulaBrowserPreconnect.resetForTests()
        ModulaBrowserPreload.resetForTests()
        try await super.tearDown()
    }

    private func settle(milliseconds: UInt64 = 200) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    func testRequestRegistersActiveHost() {
        ModulaBrowserPreconnect.request(urlA)
        XCTAssertEqual(ModulaBrowserPreconnect.activeHosts, ["example.com"])
    }

    func testSameHostRequestIsDeduped() {
        ModulaBrowserPreconnect.request(urlA)
        ModulaBrowserPreconnect.request(URL(string: "https://example.com/other")!)
        XCTAssertEqual(ModulaBrowserPreconnect.activeHosts.count, 1)
    }

    func testCapDropsThirdHost() {
        ModulaBrowserPreconnect.request(urlA)
        ModulaBrowserPreconnect.request(urlB)
        ModulaBrowserPreconnect.request(urlC)
        XCTAssertEqual(Set(ModulaBrowserPreconnect.activeHosts), ["example.com", "example.org"])
    }

    func testCancelRemovesOnlyThatHost() {
        ModulaBrowserPreconnect.request(urlA)
        ModulaBrowserPreconnect.request(urlB)
        ModulaBrowserPreconnect.cancel(for: urlA)
        XCTAssertEqual(ModulaBrowserPreconnect.activeHosts, ["example.org"])
    }

    func testCancelForOtherHostIsNoop() {
        ModulaBrowserPreconnect.request(urlA)
        ModulaBrowserPreconnect.cancel(for: urlB)
        XCTAssertEqual(ModulaBrowserPreconnect.activeHosts, ["example.com"])
    }

    func testCancelAllDropsEverything() {
        ModulaBrowserPreconnect.request(urlA)
        ModulaBrowserPreconnect.request(urlB)
        ModulaBrowserPreconnect.cancelAll()
        XCTAssertTrue(ModulaBrowserPreconnect.activeHosts.isEmpty)
    }

    func testNonHTTPURLIsIgnored() {
        ModulaBrowserPreconnect.request(URL(string: "modula://post/123")!)
        XCTAssertTrue(ModulaBrowserPreconnect.activeHosts.isEmpty)
    }

    func testGatesOffMeansNoPreconnect() {
        ModulaBrowserPreconnect.testGatesAllow = false
        ModulaBrowserPreconnect.request(urlA)
        XCTAssertTrue(ModulaBrowserPreconnect.activeHosts.isEmpty)
    }

    /// The PR #345 follow-up: no double-connect while a preload is loading
    /// for the same host — but a different host is unaffected.
    func testSkippedWhenPreloadLoadingForSameHost() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle(milliseconds: 300)
        XCTAssertTrue(ModulaBrowserPreload.currentState == .loading || ModulaBrowserPreload.currentState == .ready)
        ModulaBrowserPreconnect.request(URL(string: "https://example.com/other")!)
        XCTAssertTrue(ModulaBrowserPreconnect.activeHosts.isEmpty)
        ModulaBrowserPreconnect.request(urlB)
        XCTAssertEqual(ModulaBrowserPreconnect.activeHosts, ["example.org"])
    }

    /// A merely `.waiting` preload has not connected to anything yet, so it
    /// must not block a preconnect for its host.
    func testWaitingPreloadDoesNotBlockPreconnect() async {
        ModulaBrowserPreload.testStartDelay = 60
        ModulaBrowserPreload.request(urlA) { true }
        await settle(milliseconds: 100)
        XCTAssertEqual(ModulaBrowserPreload.currentState, .waiting)
        ModulaBrowserPreconnect.request(urlA)
        XCTAssertEqual(ModulaBrowserPreconnect.activeHosts, ["example.com"])
    }

    /// The mechanism itself: a real DNS + TLS handshake to a live host
    /// completes, and the host is then remembered so a repeat request inside
    /// the recent window is a no-op instead of a second handshake.
    func testRealHandshakeCompletesAndRecentHostIsNotRepeated() async {
        ModulaBrowserPreconnect.testHoldConnections = false
        ModulaBrowserPreconnect.request(urlA)
        var completed = false
        for _ in 0..<50 {
            if ModulaBrowserPreconnect.recentHosts.contains("example.com") { completed = true; break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(completed, "expected the handshake to example.com to complete")
        XCTAssertTrue(ModulaBrowserPreconnect.activeHosts.isEmpty)
        ModulaBrowserPreconnect.request(urlA)
        await settle(milliseconds: 100)
        XCTAssertTrue(ModulaBrowserPreconnect.activeHosts.isEmpty, "recent host must not preconnect again")
    }
}
