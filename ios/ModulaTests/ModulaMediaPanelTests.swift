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
