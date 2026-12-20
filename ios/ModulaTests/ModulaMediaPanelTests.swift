import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Modula

/// Registry + PanelTab persistence for the composer media panel extensions (item 12).
/// @MainActor: the registry is main-actor-isolated, and the extension values carry a
/// non-Sendable content closure, so the tests run on the main actor too.
@MainActor
final class ModulaMediaPanelTests: XCTestCase {
    private func makeExtension(id: String = "test.more-gifs", title: String = "More GIFs") -> ModulaMediaPanelExtension {
        ModulaMediaPanelExtension(id: id, title: title, systemImage: "play.square.stack") {
            AnyView(Text("Test"))
        }
    }

    func testTrayIndicatorEmphasisIsExactAndShared() {
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 0, index: 0), 1)
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 0, index: 1), 0)
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 0.5, index: 0), 0.5)
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 0.5, index: 1), 0.5)
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 2, index: 0), 0)
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 2, index: 2), 1)
        // Bounce is already clamped by the foundation progress; even an
        // unclamped value can never light a capsule past full or below none.
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: -0.4, index: 0), 0.6, accuracy: 0.0001)
        XCTAssertEqual(ComposerTrayIndicatorMath.emphasis(progress: 9, index: 2), 0)
    }

    func testTrayIndicatorPageClampingAndProgressEdges() {
        XCTAssertEqual(ComposerTrayIndicatorMath.clampedPage(-1, count: 3), 0)
        XCTAssertEqual(ComposerTrayIndicatorMath.clampedPage(3, count: 3), 2)
        XCTAssertEqual(ComposerTrayIndicatorMath.clampedPage(1, count: 3), 1)
        XCTAssertEqual(ComposerTrayIndicatorMath.clampedPage(5, count: 0), 0)
        // The tray reuses the foundation progress: bounce, last page, zero width.
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: -80, pageWidth: 320, count: 3), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 9_999, pageWidth: 320, count: 3), 2)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 100, pageWidth: 0, count: 3), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 320, pageWidth: 320, count: 3), 1)
    }

    func testRegisterAddsAndUnregisterRemoves() {
        let ext = makeExtension()
        ModulaMediaPanelExtensionRegistry.register(ext)
        XCTAssertTrue(ModulaMediaPanelExtensionRegistry.extensions.contains(ext))
        ModulaMediaPanelExtensionRegistry.unregister(id: ext.id)
        XCTAssertFalse(ModulaMediaPanelExtensionRegistry.extensions.contains(ext))
    }

    func testRegisterSameIdReplaces() {
        let first = makeExtension(title: "First")
        let second = makeExtension(title: "Second")
        ModulaMediaPanelExtensionRegistry.register(first)
        ModulaMediaPanelExtensionRegistry.register(second)
        let registered = ModulaMediaPanelExtensionRegistry.extensions
        XCTAssertEqual(registered.count, 1, "Same id registered twice must replace, not duplicate")
        XCTAssertEqual(registered.map(\.title), ["Second"])
        ModulaMediaPanelExtensionRegistry.unregister(id: first.id)
    }

    func testPanelTabPersistedRoundTrip() {
        let ext = makeExtension()
        let available: [ModulaComposerMediaPanel.PanelTab] = [
            .builtIn(.emoji), .builtIn(.stickers), .extensionTab(ext),
        ]
        // Built-ins persist as their raw value, so the composer's one-shot tab request
        // (which writes the raw value) keeps working.
        XCTAssertEqual(ModulaComposerMediaPanel.PanelTab.builtIn(.stickers).persistedValue, "Stickers")
        XCTAssertEqual(
            ModulaComposerMediaPanel.PanelTab.fromPersisted("Stickers", available: available),
            .builtIn(.stickers)
        )
        // Extension tabs persist namespaced, so they can never collide with a built-in.
        XCTAssertEqual(ModulaComposerMediaPanel.PanelTab.extensionTab(ext).persistedValue, "ext.test.more-gifs")
        XCTAssertEqual(
            ModulaComposerMediaPanel.PanelTab.fromPersisted("ext.test.more-gifs", available: available),
            .extensionTab(ext)
        )
        XCTAssertNil(ModulaComposerMediaPanel.PanelTab.fromPersisted("ext.unknown", available: available))
        XCTAssertNil(ModulaComposerMediaPanel.PanelTab.fromPersisted("Nope", available: available))
    }

    func testPanelTabEqualityIsById() {
        // Same id, different title/image: one tab, so a re-registration does not
        // lose the selection.
        let a = ModulaComposerMediaPanel.PanelTab.extensionTab(makeExtension(title: "A"))
        let b = ModulaComposerMediaPanel.PanelTab.extensionTab(makeExtension(title: "B"))
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
    }

    func testReconciledSelectionFailsClosedWhenRefreshRemovesTheTab() {
        typealias PanelTab = ModulaComposerMediaPanel.PanelTab
        let ext = makeExtension()
        let withExt: [PanelTab] = [.builtIn(.emoji), .builtIn(.kaomoji), .extensionTab(ext)]
        let withoutExt: [PanelTab] = [.builtIn(.emoji), .builtIn(.kaomoji)]
        // Still offered: the selection stands.
        XCTAssertEqual(PanelTab.reconciled(.extensionTab(ext), available: withExt), .extensionTab(ext))
        // Disabled, quarantined, toggled off or removed by a refresh: the
        // stale tab can never render or insert; a built-in takes over.
        XCTAssertEqual(PanelTab.reconciled(.extensionTab(ext), available: withoutExt), .builtIn(.emoji))
        // Same id, fresh registration: the fresh tab wins, not the held
        // copy with its stale items.
        let fresh = PanelTab.reconciled(.extensionTab(makeExtension(title: "Old")),
                                        available: [.builtIn(.emoji), .extensionTab(makeExtension(title: "New"))])
        XCTAssertEqual(fresh.title, "New")
        // A built-in this surface no longer offers fails closed too, and
        // an empty list never invents an extension tab.
        XCTAssertEqual(PanelTab.reconciled(.builtIn(.gifs), available: withoutExt), .builtIn(.emoji))
        XCTAssertEqual(PanelTab.reconciled(.extensionTab(ext), available: []), .builtIn(.emoji))
        XCTAssertEqual(PanelTab.reconciled(.builtIn(.kaomoji), available: withoutExt), .builtIn(.kaomoji))
    }

    func testSegmentedControlDefaultsToGlassTrack() {
        let control = ModulaSegmentedControl("Tabs", selection: .constant("a"), segments: [("a", "A"), ("b", "B")])
        XCTAssertTrue(control.showsTrack, "The glass track is the default for every existing caller")
    }

    func testTracklessRemovesTheGlassTrack() {
        let control = ModulaSegmentedControl("Tabs", selection: .constant("a"), segments: [("a", "A"), ("b", "B")]).trackless()
        XCTAssertFalse(control.showsTrack)
    }

    func testTracklessKeepsSegmentsSelectionAndCompact() {
        let control = ModulaSegmentedControl("Tabs", selection: .constant("a"), segments: [("a", "A"), ("b", "B")], compact: true).trackless()
        XCTAssertEqual(control.segments.map(\.id), ["a", "b"])
        XCTAssertEqual(control.selection, "a")
        XCTAssertTrue(control.compact)
    }

    func testFullWidthIconBarIsOptInAndKeepsTheTracklessRow() {
        // Andrei, 2026-12-14: the emoji categories share the panel width.
        // Every existing caller keeps the layout it had.
        let plain = ModulaSegmentedControl("Tabs", selection: .constant("a"), segments: [("a", "A"), ("b", "B")], compact: true)
        XCTAssertFalse(plain.fillsWidth)
        let bar = plain.trackless().fullWidthIconBar()
        XCTAssertTrue(bar.fillsWidth)
        XCTAssertFalse(bar.showsTrack, "No pill or opaque track behind the category row")
        XCTAssertTrue(bar.compact, "Icon-only: the titles stay the VoiceOver labels")
        XCTAssertEqual(bar.segments.map(\.id), ["a", "b"])
        XCTAssertEqual(bar.selection, "a")
    }

    func testFullWidthIconBarTargetHeightIs44() {
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: true, accessibilitySize: false, fillsWidth: true), 44)
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: true, accessibilitySize: true, fillsWidth: true), 44)
        // The compact chrome rows that did not opt in are untouched.
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: true, accessibilitySize: false), 32)
    }

    func testCommentComposerHeadroomOnlyWhileMolibooPerches() {
        // At rest with the mascot shown: his perch. Keyboard, tray or panel
        // up (composing), the media stage up, or the mascot off: no empty
        // band above the field.
        XCTAssertEqual(PostCommentsView.composerHeadroom(mascotShown: true, composing: false, mediaStageExpanded: false), 48)
        XCTAssertEqual(PostCommentsView.composerHeadroom(mascotShown: true, composing: true, mediaStageExpanded: false), 6)
        XCTAssertEqual(PostCommentsView.composerHeadroom(mascotShown: true, composing: false, mediaStageExpanded: true), 6)
        XCTAssertEqual(PostCommentsView.composerHeadroom(mascotShown: false, composing: false, mediaStageExpanded: false), 6)
    }
}



/// Panel-extension feed mapping (server rows → registry extensions).
/// Pure mapping only — no network: `apply(_:)` takes decoded rows.
@MainActor
final class PanelExtensionFeedTests: XCTestCase {
    private func row(_ overrides: [String: JSONValue] = [:]) -> ModuleContribution {
        var base: [String: JSONValue] = [
            "moduleId": .string("com.example.polls"),
            "version": .string("1.0.0"),
            "type": .string("composerPanel"),
            "id": .string("polls"),
            "manifest": .object([
                "title": .string("Polls"),
                "systemImage": .string("chart.bar"),
                "surface": .string("chat"),
                "capabilities": .array([.string("composer.insertText")]),
                "items": .array([.object([
                    "id": .string("yes"),
                    "title": .string("Yes"),
                    "kind": .string("text"),
                    "text": .string("Yes"),
                ])]),
            ]),
            "available": .bool(true),
            "installationStatus": .string("enabled"),
        ]
        for (key, value) in overrides { base[key] = value }
        return ModuleContribution(json: .object(base))!
    }

    private func commentsRow() -> ModuleContribution {
        row([
            "id": .string("comment-polls"),
            "manifest": .object([
                "title": .string("Comments Poll"),
                "systemImage": .string("chart.bar"),
                "surface": .string("comments"),
                "capabilities": .array([.string("composer.insertText")]),
                "items": .array([.object([
                    "id": .string("yes"), "title": .string("Yes"),
                    "kind": .string("text"), "text": .string("Yes"),
                ])]),
            ]),
        ])
    }

    func testValidRowMapsToExtension() {
        let ext = PanelExtensionFeedStore.panelExtension(from: row())
        XCTAssertNotNil(ext)
        XCTAssertEqual(ext?.id, "com.example.polls.polls")
        XCTAssertEqual(ext?.title, "Polls")
        XCTAssertEqual(ext?.systemImage, "chart.bar")
        XCTAssertEqual(ext?.surfaces, [.chat])
        XCTAssertEqual(ext?.capabilities, ["composer.insertText"])
        XCTAssertEqual(ext?.items.count, 1)
        XCTAssertEqual(ext?.moduleID, "com.example.polls")
        XCTAssertEqual(ext?.moduleVersion, "1.0.0")
    }

    func testNonPanelOrUnavailableRowsAreSkipped() {
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row(["type": .string("widget")])))
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row(["available": .bool(false)])))
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row(["installationStatus": .string("disabled"), "available": .bool(false)])))
        // The real server shape for a disabled module: composerPanel rows are
        // stored with execution_required = false, so contribution-service
        // reports available = true (and no disabledReason) while the
        // installation is disabled. The tab must still stay out.
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row([
            "installationStatus": .string("disabled"), "available": .bool(true), "enabled": .bool(true),
        ])))
        // Fail closed on every other server status and on a missing one.
        for status in ["installedDisabled", "quarantined", "failed", "uninstalling", "updating", "removed", "notInstalled"] {
            XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row([
                "installationStatus": .string(status), "available": .bool(true), "enabled": .bool(true),
            ])), status)
        }
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row([
            "installationStatus": .null, "available": .bool(true), "enabled": .bool(true),
        ])))
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row(["enabled": .bool(false)])))
        XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row(["manifest": .object([
            "systemImage": .string("chart.bar"),
            "surface": .string("chat"),
            "capabilities": .array([]),
            "items": .array([]),
        ])])))
    }

    func testUnsupportedCapabilitySkipsTheWholeContribution() {
        let ext = PanelExtensionFeedStore.panelExtension(from: row(["manifest": .object([
            "title": .string("Snoop"),
            "surface": .string("chat"),
            "capabilities": .array([.string("composer.readText")]),
            "items": .array([]),
        ])]))
        XCTAssertNil(ext)
    }

    func testInvalidItemsAreSkippedNotGuessed() {
        let ext = PanelExtensionFeedStore.panelExtension(from: row(["manifest": .object([
            "title": .string("Mixed"),
            "surface": .string("chat"),
            "capabilities": .array([.string("composer.insertText")]),
            "items": .array([
                .object(["id": .string("ok"), "title": .string("OK"), "kind": .string("text"), "text": .string("OK")]),
                .object(["id": .string("bad"), "title": .string("Bad"), "kind": .string("text")]),
                .object(["id": .string("http"), "title": .string("HTTP"), "kind": .string("media"), "imageURL": .string("http://example.com/x.png")]),
            ]),
        ])]))
        XCTAssertEqual(ext?.items.map(\.id), ["ok"])
    }

    func testApplyReplacesOnlyFedRowsAndFiltersBySurface() {
        let store = PanelExtensionFeedStore()
        let hand = ModulaMediaPanelExtension(id: "hand.made", title: "Hand", systemImage: "star") {
            AnyView(Text("Hand"))
        }
        ModulaMediaPanelExtensionRegistry.register(hand)
        store.apply([row(), commentsRow()])
        XCTAssertEqual(Set(ModulaMediaPanelExtensionRegistry.extensions(for: .chat).map(\.id)),
                       ["com.example.polls.polls", "hand.made"])
        XCTAssertEqual(ModulaMediaPanelExtensionRegistry.extensions(for: .comments).map(\.id),
                       ["com.example.polls.comment-polls"])
        // Re-applying with only the chat row unregisters the comments tab
        // and leaves the hand-registered extension alone.
        store.apply([row()])
        XCTAssertEqual(ModulaMediaPanelExtensionRegistry.extensions(for: .comments).map(\.id), [])
        XCTAssertTrue(ModulaMediaPanelExtensionRegistry.extensions.contains(hand))
        // Applying nothing clears fed rows only.
        store.apply([])
        XCTAssertEqual(ModulaMediaPanelExtensionRegistry.extensions.map(\.id), ["hand.made"])
        ModulaMediaPanelExtensionRegistry.unregister(id: hand.id)
        XCTAssertTrue(ModulaMediaPanelExtensionRegistry.extensions.isEmpty)
    }

    func testNonInsertCapabilityInvalidSurfaceAndEmptyItemsAreRefused() {
        for manifest: [String: JSONValue] in [
            ["title": .string("X"), "surface": .string("chat"),
             "capabilities": .array([.string("composer.insertText"), .string("secureStorage")]),
             "items": .array([.object(["id": .string("a"), "title": .string("A"), "kind": .string("text"), "text": .string("A")])])],
            ["title": .string("X"), "surface": .string("everywhere"),
             "capabilities": .array([.string("composer.insertText")]),
             "items": .array([.object(["id": .string("a"), "title": .string("A"), "kind": .string("text"), "text": .string("A")])])],
            ["title": .string("X"), "surface": .string("chat"),
             "capabilities": .array([.string("composer.insertText")]), "items": .array([])],
        ] {
            XCTAssertNil(PanelExtensionFeedStore.panelExtension(from: row(["manifest": .object(manifest)])))
        }
    }

    func testItemsNeedTheirMatchingInsertCapability() {
        let ext = PanelExtensionFeedStore.panelExtension(from: row(["manifest": .object([
            "title": .string("Mixed"), "surface": .string("chat"),
            "capabilities": .array([.string("composer.insertText")]),
            "items": .array([
                .object(["id": .string("t"), "title": .string("T"), "kind": .string("text"), "text": .string("T")]),
                .object(["id": .string("m"), "title": .string("M"), "kind": .string("media"),
                         "imageURL": .string("https://example.com/x.png")]),
            ]),
        ])]))
        XCTAssertEqual(ext?.items.map(\.id), ["t"])
    }

    /// A refresh in flight across an account reset applies nothing and does
    /// not stamp the throttle, so the next panel open really refetches for
    /// the new account instead of keeping the previous account's tabs.
    func testResetDuringRefreshDropsThePreviousAccountsRows() async throws {
        let store = PanelExtensionFeedStore()
        let held = HeldPanelFetch()
        let task = Task { try await store.refresh { try await held.fetch() } }
        while !held.started { await Task.yield() }
        store.resetForAccountChange()
        held.release([row()])
        try await task.value
        XCTAssertTrue(store.contributions.isEmpty)
        XCTAssertTrue(ModulaMediaPanelExtensionRegistry.extensions(for: .chat).isEmpty)
        // The dropped refresh left no throttle stamp: refreshIfNeeded fetches.
        await store.refreshIfNeeded { [self.commentsRow()] }
        XCTAssertEqual(store.contributions.map(\.id), ["comment-polls"])
        store.resetForAccountChange()
    }

    /// Concurrent refreshes resolve newest-wins: an older response landing
    /// last cannot resurrect what the newer one removed.
    func testConcurrentRefreshesResolveNewestWins() async throws {
        let store = PanelExtensionFeedStore()
        let held = HeldPanelFetch()
        let stale = Task { try await store.refresh { try await held.fetch() } }
        while !held.started { await Task.yield() }
        try await store.refresh { [self.commentsRow()] }
        held.release([row()])
        try await stale.value
        XCTAssertEqual(store.contributions.map(\.id), ["comment-polls"])
        XCTAssertTrue(ModulaMediaPanelExtensionRegistry.extensions(for: .chat).isEmpty)
        XCTAssertEqual(ModulaMediaPanelExtensionRegistry.extensions(for: .comments).map(\.id),
                       ["com.example.polls.comment-polls"])
        store.resetForAccountChange()
    }


    /// Install/uninstall must not wait out the minute throttle: a local
    /// installation change makes the next panel open refetch, so a new
    /// composer panel appears and a removed one goes away.
    func testInstallationChangeBypassesPanelThrottle() async throws {
        let store = PanelExtensionFeedStore()
        store.apply([row()])
        await store.refreshIfNeeded { [self.commentsRow()] }
        XCTAssertEqual(store.contributions.map(\.id), ["polls"], "throttle still holds without a change")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("panel-change-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        // The real uninstall seam, including a module with no cached bytes.
        try ModuleArtifactStore(root: root).removeModule(accountID: "a", moduleId: "com.example.polls")
        await store.refreshIfNeeded { [self.commentsRow()] }
        XCTAssertEqual(store.contributions.map(\.id), ["comment-polls"])
        ModuleInstallationChanges.shared.record()
        await store.refreshIfNeeded { [] }
        XCTAssertTrue(store.contributions.isEmpty)
        store.resetForAccountChange()
    }

    /// The + sheet and the tab row read the same filter: a declarative
    /// stories tab with no pick handler is offered by neither, while a
    /// hand-registered tab (its own content) stays.
    func testDeclarativeTabNeedsAPickHandlerOnEverySurface() {
        let store = PanelExtensionFeedStore()
        store.apply([row(["manifest": .object([
            "title": .string("Story Polls"), "surface": .string("stories"),
            "capabilities": .array([.string("composer.insertText")]),
            "items": .array([.object(["id": .string("a"), "title": .string("A"), "kind": .string("text"), "text": .string("A")])]),
        ])])])
        let hand = ModulaMediaPanelExtension(id: "hand.stories", title: "Hand", systemImage: "star",
                                             content: { AnyView(Text("Hand")) }, surfaces: [.stories])
        ModulaMediaPanelExtensionRegistry.register(hand)
        XCTAssertEqual(ModulaMediaPanelExtensionRegistry.extensions(for: .stories, canPickDeclarative: false).map(\.id),
                       ["hand.stories"])
        XCTAssertEqual(Set(ModulaMediaPanelExtensionRegistry.extensions(for: .stories, canPickDeclarative: true).map(\.id)),
                       ["hand.stories", "com.example.polls.polls"])
        ModulaMediaPanelExtensionRegistry.unregister(id: hand.id)
        store.resetForAccountChange()
    }
}

/// A fetch the test holds open, so a refresh can be reset or superseded
/// while it is genuinely in flight.
@MainActor
private final class HeldPanelFetch {
    private(set) var started = false
    private var continuation: CheckedContinuation<[ModuleContribution], Error>?

    func fetch() async throws -> [ModuleContribution] {
        started = true
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func release(_ rows: [ModuleContribution]) {
        continuation?.resume(returning: rows)
        continuation = nil
    }
}

/// The bounded download behind a creation media pick from a module's panel
/// tab. A URLProtocol stub serves the bytes; no network is touched.
final class PanelExtensionMediaDownloadTests: XCTestCase {
    override func setUp() {
        super.setUp()
        PanelMediaStubProtocol.status = 200
        PanelMediaStubProtocol.contentType = "image/png"
        PanelMediaStubProtocol.body = Data()
    }

    private func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PanelMediaStubProtocol.self]
        return configuration
    }

    private func png() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in
            UIColor.red.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData()!
    }

    private func expect(_ expected: PanelExtensionMediaDownload.Failure,
                        _ operation: () async throws -> URL) async {
        do {
            _ = try await operation()
            XCTFail("expected \(expected)")
        } catch {
            XCTAssertEqual(error as? PanelExtensionMediaDownload.Failure, expected)
        }
    }

    func testValidImageLandsUnderAGeneratedName() async throws {
        PanelMediaStubProtocol.body = png()
        // Scheme, slashes and a query in the declared URL contribute nothing
        // to the filename.
        let file = try await PanelExtensionMediaDownload.download(
            URL(string: "https://example.com/deep/path/image.png?token=abc&x=1")!,
            configuration: configuration())
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(file.lastPathComponent.hasPrefix("panel-extension-"))
        XCTAssertEqual(file.pathExtension, "png")
        XCTAssertFalse(file.lastPathComponent.contains("example"))
        XCTAssertEqual(try Data(contentsOf: file), PanelMediaStubProtocol.body)
    }

    func testInsecureAndCredentialedURLsAreRefusedBeforeAnyRequest() async {
        await expect(.insecureURL) {
            try await PanelExtensionMediaDownload.download(URL(string: "http://example.com/x.png")!,
                                                           configuration: self.configuration())
        }
        await expect(.insecureURL) {
            try await PanelExtensionMediaDownload.download(URL(string: "https://user:secret@example.com/x.png")!,
                                                           configuration: self.configuration())
        }
    }

    func testFinalResponseGate() throws {
        func response(_ url: String, status: Int = 200, type: String = "image/png",
                      extra: [String: String] = [:]) -> HTTPURLResponse {
            var headers = ["Content-Type": type]
            for (key, value) in extra { headers[key] = value }
            return HTTPURLResponse(url: URL(string: url)!, statusCode: status,
                                   httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        // A redirect that lands on http (the delegate also refuses each hop).
        XCTAssertThrowsError(try PanelExtensionMediaDownload.validate(response: response("http://example.com/x.png"))) {
            XCTAssertEqual($0 as? PanelExtensionMediaDownload.Failure, .insecureURL)
        }
        XCTAssertThrowsError(try PanelExtensionMediaDownload.validate(response: response("https://example.com/x.png", status: 404))) {
            XCTAssertEqual($0 as? PanelExtensionMediaDownload.Failure, .badResponse)
        }
        XCTAssertThrowsError(try PanelExtensionMediaDownload.validate(response: response("https://example.com/x.gif", type: "image/gif"))) {
            XCTAssertEqual($0 as? PanelExtensionMediaDownload.Failure, .unsupportedType)
        }
        XCTAssertThrowsError(try PanelExtensionMediaDownload.validate(
            response: response("https://example.com/x.png", extra: ["Content-Length": "999999999"]))) {
            XCTAssertEqual($0 as? PanelExtensionMediaDownload.Failure, .tooLarge)
        }
        let ok = try PanelExtensionMediaDownload.validate(response: response("https://example.com/x.png", type: "image/png; charset=binary"))
        XCTAssertEqual(ok.mimeType, "image/png")
        XCTAssertEqual(ok.maximumBytes, CreationAttachmentPolicy.maximumBytes(for: "image/png"))
    }

    func testStreamingCapCancelsAnUndeclaredOversizeBody() async {
        // No Content-Length: the cap must trip on the bytes as they arrive.
        PanelMediaStubProtocol.body = Data(repeating: 1, count: 4_096)
        await expect(.tooLarge) {
            try await PanelExtensionMediaDownload.download(URL(string: "https://example.com/x.png")!,
                                                           configuration: self.configuration(),
                                                           maximumBytes: 1_024)
        }
    }

    func testBytesMustReallyBeTheDeclaredImage() async {
        PanelMediaStubProtocol.body = Data("not an image".utf8)
        await expect(.notAnImage) {
            try await PanelExtensionMediaDownload.download(URL(string: "https://example.com/x.png")!,
                                                           configuration: self.configuration())
        }
        // Real PNG bytes under a JPEG header are refused too.
        PanelMediaStubProtocol.body = png()
        PanelMediaStubProtocol.contentType = "image/jpeg"
        await expect(.notAnImage) {
            try await PanelExtensionMediaDownload.download(URL(string: "https://example.com/x.jpg")!,
                                                           configuration: self.configuration())
        }
        PanelMediaStubProtocol.contentType = "text/html"
        await expect(.unsupportedType) {
            try await PanelExtensionMediaDownload.download(URL(string: "https://example.com/x.png")!,
                                                           configuration: self.configuration())
        }
        PanelMediaStubProtocol.contentType = "image/png"
        PanelMediaStubProtocol.status = 500
        await expect(.badResponse) {
            try await PanelExtensionMediaDownload.download(URL(string: "https://example.com/x.png")!,
                                                           configuration: self.configuration())
        }
    }
}

/// A comments media pick from a module tab: bounded download, then the
/// normal comment attachment upload. The server accepts a gif item only
/// from a Giphy host with a short id, so the staged payload must be a
/// real attachment, never the module URL dressed up as a Giphy item.
@MainActor
final class CommentPanelMediaTests: XCTestCase {
    @MainActor
    private final class Capture {
        var uploaded: [PreparedMedia] = []
        var binding: GreenfieldClient.AccountBinding? =
            GreenfieldClient.AccountBinding(accountID: "acct-a", epoch: 1)
        var tempFile: URL?
    }

    private func makeStore(_ capture: Capture,
                           tempWriteOverride: (@MainActor (Data, URL) async -> Bool)? = nil) -> PostCommentsStore {
        PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: "post-\(UUID().uuidString)",
            uploadOverride: { media in
                capture.uploaded.append(media)
                return "attachment-1"
            },
            tempWriteOverride: tempWriteOverride,
            accountBindingOverride: { capture.binding }
        )
    }

    func testModuleMediaStagesARealAttachmentNotAFakeGiphyItem() async throws {
        let capture = Capture()
        let store = makeStore(capture)
        await store.addPanelMedia(URL(string: "https://modules.example.com/deep/path/cat.png?x=1")!) { _ in
            // What the bounded download returns: a generated name whose
            // extension is the validated type.
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("panel-extension-\(UUID().uuidString).png")
            try Data([1, 2, 3]).write(to: file)
            return file
        }
        XCTAssertEqual(capture.uploaded.count, 1)
        XCTAssertEqual(capture.uploaded.first?.mimeType, "image/png")
        XCTAssertEqual(capture.uploaded.first?.kind, .image)
        XCTAssertTrue(capture.uploaded.first?.filename.hasPrefix("panel-extension-") == true)
        XCTAssertFalse(capture.uploaded.first?.filename.contains("example") == true)
        XCTAssertEqual(store.pendingMedia.count, 1)
        XCTAssertEqual(store.pendingMedia.first?.kind, .image)
        XCTAssertNil(store.pendingMedia.first?.gif)
        XCTAssertTrue(store.pendingMedia.first?.isReady == true)
        XCTAssertEqual(store.pendingMedia.first?.payload,
                       .object(["type": .string("attachment"), "attachmentId": .string("attachment-1")]))
        XCTAssertNil(store.composerError)
    }

    func testFailedModuleMediaDownloadReleasesTheSlotAndSaysWhy() async {
        let capture = Capture()
        let store = makeStore(capture)
        await store.addPanelMedia(URL(string: "https://modules.example.com/huge.png")!) { _ in
            throw PanelExtensionMediaDownload.Failure.tooLarge
        }
        XCTAssertTrue(store.pendingMedia.isEmpty, "no dead row is left staged")
        XCTAssertTrue(capture.uploaded.isEmpty, "nothing uploads for a refused download")
        XCTAssertEqual(store.composerError, "That extension image is too large to add.")
        await store.addPanelMedia(URL(string: "https://modules.example.com/anim.gif")!) { _ in
            throw PanelExtensionMediaDownload.Failure.unsupportedType
        }
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertEqual(store.composerError, "That extension image isn’t a supported image.")
    }

    /// The download is a long unauthenticated wait in front of an
    /// authenticated upload, and this store is not reset on an
    /// account change: a switch during it must upload nothing.
    func testAccountChangeDuringTheDownloadUploadsNothing() async throws {
        let capture = Capture()
        let store = makeStore(capture)
        var downloaded: URL?
        await store.addPanelMedia(URL(string: "https://modules.example.com/cat.png")!) { _ in
            capture.binding = GreenfieldClient.AccountBinding(accountID: "acct-b", epoch: 2)
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("panel-extension-\(UUID().uuidString).png")
            try Data([1, 2, 3]).write(to: file)
            downloaded = file
            return file
        }
        XCTAssertTrue(capture.uploaded.isEmpty, "the previous account's pick never uploads under the new one")
        XCTAssertTrue(store.pendingMedia.isEmpty, "the slot is released, not left failed")
        XCTAssertNil(store.composerError, "silently: the sheet it belonged to is gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(downloaded).path))
    }

    /// Not only a post-download check: the temp-file write awaits
    /// too, so a change during it is still before the upload.
    func testAccountChangeDuringTheTempWriteUploadsNothing() async throws {
        let capture = Capture()
        let store = makeStore(capture, tempWriteOverride: { data, url in
            capture.binding = nil
            capture.tempFile = url
            return (try? data.write(to: url, options: .atomic)) != nil
        })
        await store.addPanelMedia(URL(string: "https://modules.example.com/cat.png")!) { _ in
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("panel-extension-\(UUID().uuidString).png")
            try Data([1, 2, 3]).write(to: file)
            return file
        }
        XCTAssertTrue(capture.uploaded.isEmpty)
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertNil(store.composerError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(capture.tempFile).path),
                       "the temp copy goes with the slot")
    }

    /// The same account signing out and back in is a different
    /// session epoch, and the pick belonged to the old one.
    func testSameAccountNewEpochUploadsNothing() async {
        let capture = Capture()
        let store = makeStore(capture)
        await store.addPanelMedia(URL(string: "https://modules.example.com/cat.png")!) { _ in
            capture.binding = GreenfieldClient.AccountBinding(accountID: "acct-a", epoch: 3)
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("panel-extension-\(UUID().uuidString).png")
            try Data([1, 2, 3]).write(to: file)
            return file
        }
        XCTAssertTrue(capture.uploaded.isEmpty)
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertNil(store.composerError)
    }

    /// The binding is enforced by the client itself, on its actor,
    /// at upload-session creation and at the content PUT — a store
    /// check alone would leave a change between check and request.
    func testClientRefusesABoundUploadForAnotherSession() async {
        let client = GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        let stale = GreenfieldClient.AccountBinding(accountID: "acct-a", epoch: 1)
        do {
            _ = try await client.authenticatedJSON(
                "POST", path: "/v1/attachments/uploads", body: .object([:]), expectedAccount: stale)
            XCTFail("a stale binding must not create an upload session")
        } catch {
            XCTAssertEqual(error as? APIError, .accountChanged)
        }
        do {
            _ = try await client.authenticatedUpload(
                path: "/v1/attachments/uploads/upload-1/content",
                fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("panel.png"),
                expectedAccount: stale, progress: { _ in })
            XCTFail("a stale binding must not PUT content")
        } catch {
            XCTAssertEqual(error as? APIError, .accountChanged)
        }
    }

    /// Creation, same class: a draft held across an account change
    /// cannot land in the new account's store, where sync would
    /// push it, nor in the signed-out legacy store.
    func testDraftStoreRefusesAnotherAccountsDraft() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root),
            autosaveMilliseconds: 1
        )
        let previous = PostDraft(id: "panel-draft", accountID: "acct-a",
                                 text: "Previous account draft", mediaReferences: [], lastEdited: Date())
        store.setAccountID("acct-b")
        store.upsertPost(previous, debounce: false)
        XCTAssertTrue(store.posts.isEmpty)
        XCTAssertNil(store.postDraft(id: "panel-draft"))
        store.setAccountID(nil)
        store.upsertPost(previous, debounce: false)
        XCTAssertTrue(store.posts.isEmpty, "nor the legacy store the next sign-in migrates")
        // The current account's own draft still lands.
        store.setAccountID("acct-a")
        store.upsertPost(previous, debounce: false)
        XCTAssertEqual(store.postDraft(id: "panel-draft")?.text, "Previous account draft")
    }
}

/// Find 305A: picker first, grid by choice. The status mapping and the
/// picker's video rules are pure; that no prompt appears until the library
/// door is tapped, across all four iOS states, is Andrei's phone check.
final class PhotoLibrarySurfaceTests: XCTestCase {

    func testNotDeterminedIsAChoiceNeverAPromptOrAnEmptyGrid() {
        XCTAssertEqual(ModulaPhotoLibrarySurface.resolve(.notDetermined), .choice)
    }

    func testGrantedAccessKeepsTheGrid() {
        XCTAssertEqual(ModulaPhotoLibrarySurface.resolve(.authorized), .grid)
        XCTAssertEqual(ModulaPhotoLibrarySurface.resolve(.limited), .grid,
                       "limited is real access to a subset, not a refusal")
    }

    func testDeniedAndRestrictedGetThePickerNotADeadEnd() {
        XCTAssertEqual(ModulaPhotoLibrarySurface.resolve(.denied), .pickerAndSettings)
        XCTAssertEqual(ModulaPhotoLibrarySurface.resolve(.restricted), .pickerAndSettings)
    }

    func testSystemPickerVideosFollowTheGridRulesExactly() {
        XCTAssertTrue(ModulaPhotoPickerRules.includesVideos(
            modelIncludesVideos: true, allowsVideo: true, hasVideoHandler: true))
        // Each gate on its own closes the video door: a photos-only model,
        // a destination that blocks video, and a caller with no real video
        // handler must never be offered a video it would drop.
        XCTAssertFalse(ModulaPhotoPickerRules.includesVideos(
            modelIncludesVideos: false, allowsVideo: true, hasVideoHandler: true))
        XCTAssertFalse(ModulaPhotoPickerRules.includesVideos(
            modelIncludesVideos: true, allowsVideo: false, hasVideoHandler: true))
        XCTAssertFalse(ModulaPhotoPickerRules.includesVideos(
            modelIncludesVideos: true, allowsVideo: true, hasVideoHandler: false))
        XCTAssertFalse(ModulaPhotoPickerRules.includesVideos(
            modelIncludesVideos: false, allowsVideo: false, hasVideoHandler: false))
    }

    func testLivePhotoStaysAPhotoAndARealVideoIsAVideo() {
        XCTAssertTrue(ModulaPhotoPickerRules.isVideo([.mpeg4Movie, .movie]))
        XCTAssertTrue(ModulaPhotoPickerRules.isVideo([.quickTimeMovie]))
        XCTAssertFalse(ModulaPhotoPickerRules.isVideo([.heic, .image]))
        XCTAssertFalse(ModulaPhotoPickerRules.isVideo([.heic, .image, .quickTimeMovie]),
                       "image and movie types together is a Live Photo, not a video")
        XCTAssertFalse(ModulaPhotoPickerRules.isVideo([]))
        XCTAssertFalse(ModulaPhotoPickerRules.isVideo([.gif]))
    }

    /// #677 metadata contract: the two nil exceptions are deliberate,
    /// and a still that cannot be re-encoded throws so callers fail
    /// closed instead of uploading the original.
    func testPreparePhotoForUploadExceptionsAndFailure() async {
        do {
            let gif = try await CreationStudioStore.preparePhotoForUpload(
                Data([0x47, 0x49, 0x46]), type: .gif, keepOriginal: false, highResolution: true)
            XCTAssertNil(gif, "GIFs are a named exception")
            let kept = try await CreationStudioStore.preparePhotoForUpload(
                Data([0xFF, 0xD8]), type: .jpeg, keepOriginal: true, highResolution: true)
            XCTAssertNil(kept, "kept originals with high resolution on are a named exception")
        } catch {
            XCTFail("the named exceptions must not throw: \(error)")
        }
        do {
            _ = try await CreationStudioStore.preparePhotoForUpload(
                Data("not an image".utf8), type: .jpeg, keepOriginal: false, highResolution: true)
            XCTFail("an unencodable still must throw, never fall back to the original")
        } catch {
            // Expected: the caller drops the photo.
        }
        do {
            _ = try await CreationStudioStore.preparePhotoForUpload(
                Data("not an image".utf8), type: .jpeg, keepOriginal: true, highResolution: false)
            XCTFail("keep-original without high resolution still re-encodes, and failure throws")
        } catch {
            // Expected.
        }
    }
}

private final class PanelMediaStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var contentType = "image/png"
    nonisolated(unsafe) static var body = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        // Deliberately no Content-Length, and the body arrives in chunks, so
        // the streaming cap is what has to stop an oversize download.
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": Self.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = Self.body
        let middle = body.count / 2
        client?.urlProtocol(self, didLoad: body.prefix(middle))
        client?.urlProtocol(self, didLoad: body.suffix(body.count - middle))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Composer + Library overhaul (2026-12-14): measured tray and library
/// geometry, and the real PhotoKit filter predicates.
final class ComposerLibraryOverhaulTests: XCTestCase {
    func testTrayIsExactlyAsTallAsItsRows() {
        XCTAssertEqual(ComposerTrayLayout.rows(optionCount: 0), 0)
        XCTAssertEqual(ComposerTrayLayout.rows(optionCount: 3), 1)
        XCTAssertEqual(ComposerTrayLayout.rows(optionCount: 4), 1)
        XCTAssertEqual(ComposerTrayLayout.rows(optionCount: 5), 2)
        XCTAssertEqual(ComposerTrayLayout.rows(optionCount: 17), 2, "pages hold eight; a tray never grows a third row")
        XCTAssertEqual(ComposerTrayLayout.height(optionCount: 0), 0)
        XCTAssertLessThan(ComposerTrayLayout.height(optionCount: 3),
                          ComposerTrayLayout.height(optionCount: 6),
                          "three actions must not sit in a two-row tray")
        XCTAssertGreaterThan(ComposerTrayLayout.height(optionCount: 6, accessibilitySize: true),
                             ComposerTrayLayout.height(optionCount: 6),
                             "accessibility text gets taller rows, not clipped labels")
    }

    func testLibraryTilesStayReadable() {
        XCTAssertEqual(ModulaPhotoGridLayout.columns(width: 350), 3, "a phone dock gets three readable tiles")
        XCTAssertEqual(ModulaPhotoGridLayout.columns(width: 0), 3)
        XCTAssertEqual(ModulaPhotoGridLayout.columns(width: 900), 6)
        XCTAssertEqual(ModulaPhotoGridLayout.columns(width: 350, explicit: 4), 4)
        let side = ModulaPhotoGridLayout.tileSide(width: 350, columns: 3)
        XCTAssertGreaterThan(side, 100)
        XCTAssertEqual(side * 3 + ModulaPhotoGridLayout.spacing * 2, 350, accuracy: 0.001)
    }

    func testDockedLibraryIsMeasuredAndBounded() {
        XCTAssertEqual(ModulaPhotoGridLayout.dockedHeight(available: 0), 380)
        XCTAssertEqual(ModulaPhotoGridLayout.dockedHeight(available: 400), 320, "never a short slab")
        XCTAssertEqual(ModulaPhotoGridLayout.dockedHeight(available: 2_000), 560, "never the whole screen")
        let phone = ModulaPhotoGridLayout.dockedHeight(available: 760)
        XCTAssertGreaterThan(phone, 380)
        XCTAssertLessThan(phone, 760 * 0.65, "the words being written stay visible")
    }

    func testMediaFilterPredicatesAreReal() {
        let all = ModulaPhotoLibraryModel.predicate(includeVideos: true, filter: .all).predicateFormat
        let photos = ModulaPhotoLibraryModel.predicate(includeVideos: true, filter: .photos).predicateFormat
        let videos = ModulaPhotoLibraryModel.predicate(includeVideos: true, filter: .videos).predicateFormat
        XCTAssertTrue(all.contains("OR") || all.contains("||"), all)
        XCTAssertNotEqual(photos, videos)
        XCTAssertTrue(photos.contains("\(PHAssetMediaType.image.rawValue)"), photos)
        XCTAssertTrue(videos.contains("\(PHAssetMediaType.video.rawValue)"), videos)
        // A destination without videos can never fetch them, whatever it asks.
        XCTAssertEqual(ModulaPhotoLibraryModel.predicate(includeVideos: false, filter: .videos).predicateFormat, photos)
        XCTAssertEqual(ModulaPhotoMediaFilter.available(includeVideos: false), [.all])
        XCTAssertEqual(ModulaPhotoMediaFilter.available(includeVideos: true), [.all, .photos, .videos])
    }

    func testDockStillHoldsOneThingAtATime() {
        var state = ComposerDockState(focused: true, attachTrayOpen: false, mediaPanelOpen: false)
        state = state.togglingAttachTray()
        XCTAssertTrue(state.attachTrayOpen)
        XCTAssertFalse(state.focused, "opening the tray turns the keyboard off")
        XCTAssertFalse(state.mediaPanelOpen)
    }
}

// MARK: - Full-screen video player logic (2026-12-15)

/// Pure arithmetic only: no AVFoundation, no network asset, and no result
/// here is device proof.
final class ModulaVideoPlayerLogicTests: XCTestCase {
    func testClockHoursZeroAndIndefinite() {
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(0), "0:00")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(7), "0:07")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(83), "1:23")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(3661), "1:01:01")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(-5), "0:00")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(.infinity), "0:00")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(.nan), "0:00")
        XCTAssertEqual(ModulaPlaybackPositions.clock(3661), "1:01:01")
    }

    /// The 2026-12-16 phone screenshot: a finished three-second clip
    /// reading "0:03" beside "0:00". The right-hand label is the total
    /// now, elapsed floors, and the end snaps to that total.
    func testElapsedBesideATotalNeverReadsAsBroken() {
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: 0, duration: 3), "0:00")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: 3, duration: 3), "0:03")
        XCTAssertEqual(ModulaVideoPlayerLogic.clock(3), "0:03")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: 2.9, duration: 10), "0:02",
                       "elapsed never rounds up into a second that has not played")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: 3.6, duration: 3.6), "0:04",
                       "a finished clip matches its own total")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: 9, duration: 3), "0:03")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: -2, duration: 3), "0:00")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: .nan, duration: 3), "0:00")
        XCTAssertEqual(ModulaVideoPlayerLogic.elapsedClock(elapsed: 3661, duration: 7200), "1:01:01")
    }

    func testPrimaryActionAndEndedTolerance() {
        // The engine ticks every 0.25 s, so a finished clip can publish
        // progress a tick short of 1 and still be over.
        XCTAssertTrue(ModulaVideoPlayerLogic.isEnded(progress: 0.92, duration: 3, wantsPlayback: false))
        XCTAssertFalse(ModulaVideoPlayerLogic.isEnded(progress: 0.97, duration: 600, wantsPlayback: false),
                       "eighteen seconds left is not the end")
        XCTAssertFalse(ModulaVideoPlayerLogic.isEnded(progress: .nan, duration: 3, wantsPlayback: false))
        XCTAssertFalse(ModulaVideoPlayerLogic.isEnded(progress: 1, duration: 0, wantsPlayback: false))
        XCTAssertEqual(ModulaVideoPlayerLogic.primaryAction(progress: 1, duration: 3, wantsPlayback: false), .replay)
        XCTAssertEqual(ModulaVideoPlayerLogic.primaryAction(progress: 0.5, duration: 3, wantsPlayback: false), .play)
        XCTAssertEqual(ModulaVideoPlayerLogic.primaryAction(progress: 0.5, duration: 3, wantsPlayback: true), .pause)
        XCTAssertEqual(ModulaVideoPlayerLogic.primaryAction(progress: 0, duration: 0, wantsPlayback: false), .play,
                       "an unknown length still gets a clear play")
    }

    func testSlimTrackAndControlRowWrapping() {
        XCTAssertEqual(ModulaVideoPlayerLogic.timelineTrackHeight(scrubbing: false), 4)
        XCTAssertEqual(ModulaVideoPlayerLogic.timelineTrackHeight(scrubbing: true), 7)
        // Six 44 pt controls: one row on a 390 pt phone, wrapped on a
        // 320 pt one and at accessibility sizes, never squeezed.
        XCTAssertFalse(ModulaVideoPlayerLogic.controlRowWraps(
            panelWidth: ModulaVideoPlayerLogic.panelWidth(available: 390),
            controlCount: 6, accessibilitySize: false))
        XCTAssertTrue(ModulaVideoPlayerLogic.controlRowWraps(
            panelWidth: ModulaVideoPlayerLogic.panelWidth(available: 320),
            controlCount: 6, accessibilitySize: false))
        XCTAssertFalse(ModulaVideoPlayerLogic.controlRowWraps(
            panelWidth: ModulaVideoPlayerLogic.panelWidth(available: 320),
            controlCount: 5, accessibilitySize: false))
        XCTAssertTrue(ModulaVideoPlayerLogic.controlRowWraps(
            panelWidth: 640, controlCount: 4, accessibilitySize: true))
        XCTAssertFalse(ModulaVideoPlayerLogic.controlRowWraps(
            panelWidth: 640, controlCount: 0, accessibilitySize: true))
    }

    func testShortClipAndTimelineThresholds() {
        XCTAssertFalse(ModulaVideoPlayerLogic.showsSkip(duration: 3))
        XCTAssertFalse(ModulaVideoPlayerLogic.showsSkip(duration: 15))
        XCTAssertTrue(ModulaVideoPlayerLogic.showsSkip(duration: 16))
        XCTAssertFalse(ModulaVideoPlayerLogic.hasTimeline(duration: 0))
        XCTAssertFalse(ModulaVideoPlayerLogic.hasTimeline(duration: .infinity))
        XCTAssertTrue(ModulaVideoPlayerLogic.hasTimeline(duration: 3))
        XCTAssertTrue(ModulaVideoPlayerLogic.isEnded(progress: 1, duration: 3, wantsPlayback: false))
        XCTAssertFalse(ModulaVideoPlayerLogic.isEnded(progress: 1, duration: 3, wantsPlayback: true))
    }

    func testAutoHideOnlyWhilePlayingAndUnneeded() {
        func can(_ state: MediaPlaybackState, scrubbing: Bool = false, panel: Bool = false,
                 voiceOver: Bool = false, switchControl: Bool = false) -> Bool {
            ModulaVideoPlayerLogic.canAutoHide(state: state, scrubbing: scrubbing, panelOpen: panel,
                                               voiceOver: voiceOver, switchControl: switchControl)
        }
        XCTAssertTrue(can(.playing))
        for state in [MediaPlaybackState.idle, .preparing, .ready, .paused, .stalled, .failed] {
            XCTAssertFalse(can(state), "\(state)")
        }
        XCTAssertFalse(can(.playing, scrubbing: true))
        XCTAssertFalse(can(.playing, panel: true))
        XCTAssertFalse(can(.playing, voiceOver: true))
        XCTAssertFalse(can(.playing, switchControl: true))
    }

    func testAspectFitAndFitFillAvailability() {
        let bounds = CGSize(width: 400, height: 800)
        XCTAssertEqual(ModulaVideoPlayerLogic.fitSize(video: CGSize(width: 1920, height: 1080), in: bounds),
                       CGSize(width: 400, height: 225))
        XCTAssertEqual(ModulaVideoPlayerLogic.fitSize(video: nil, in: bounds), bounds)
        XCTAssertEqual(ModulaVideoPlayerLogic.fitSize(video: .zero, in: bounds), bounds)
        XCTAssertTrue(ModulaVideoPlayerLogic.showsFitFill(video: CGSize(width: 1920, height: 1080), in: bounds))
        XCTAssertFalse(ModulaVideoPlayerLogic.showsFitFill(video: CGSize(width: 400, height: 800), in: bounds))
        XCTAssertFalse(ModulaVideoPlayerLogic.showsFitFill(video: nil, in: bounds))
    }

    func testBufferedRangesKeepGapsAndClamp() {
        let ranges = ModulaVideoPlayerLogic.normalizedRanges(
            [(start: 50, duration: 10), (start: -5, duration: 15), (start: 90, duration: 40),
             (start: 20, duration: 0)], duration: 100)
        XCTAssertEqual(ranges, [0...0.1, 0.5...0.6, 0.9...1])
        XCTAssertEqual(ModulaVideoPlayerLogic.normalizedRanges([(start: 0, duration: 1)], duration: 0), [])
    }

    func testPanelWidthAndRatesAndSteps() {
        XCTAssertEqual(ModulaVideoPlayerLogic.panelWidth(available: 320), 288)
        XCTAssertEqual(ModulaVideoPlayerLogic.panelWidth(available: 430), 398)
        XCTAssertEqual(ModulaVideoPlayerLogic.panelWidth(available: 1180), 640)
        XCTAssertEqual(ModulaVideoPlayerLogic.rates, [0.5, 0.75, 1, 1.25, 1.5, 2])
        XCTAssertEqual(ModulaVideoPlayerLogic.validatedRate(0.75), 0.75)
        XCTAssertEqual(ModulaVideoPlayerLogic.validatedRate(3), 1)
        XCTAssertEqual(ModulaVideoPlayerLogic.validatedRate(.nan), 1)
        XCTAssertEqual(ModulaVideoPlayerLogic.adjustableStep(duration: 600), 10)
        XCTAssertEqual(ModulaVideoPlayerLogic.adjustableStep(duration: 30), 3)
        XCTAssertEqual(ModulaVideoPlayerLogic.adjustableStep(duration: 0), 0)
    }

    func testCaptionsAndQualityGatesStayHonest() {
        XCTAssertFalse(ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: nil))
        XCTAssertFalse(ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: false))
        XCTAssertTrue(ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: true))
        XCTAssertFalse(ModulaVideoStreamLogic.isAdaptiveStream(URL(string: "https://example.com/a.mov")))
        XCTAssertTrue(ModulaVideoStreamLogic.isAdaptiveStream(URL(string: "https://example.com/a.m3u8")))
    }
}
