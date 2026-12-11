import SwiftUI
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

    func testSectionHeaderBlurCoversTheTextRowAndFadesBelow() {
        // The header text row is ~30 pt: the solid hold must cover it, with ~20 pt of fade below.
        let height = ModulaEmojiGrid.sectionHeaderBlurHeight
        let solid = ModulaEmojiGrid.sectionHeaderBlurSolid
        XCTAssertEqual(solid * height, 30, accuracy: 0.001)
        XCTAssertEqual(height - solid * height, 20, accuracy: 0.001)
        XCTAssertGreaterThan(height, 30)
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
}
