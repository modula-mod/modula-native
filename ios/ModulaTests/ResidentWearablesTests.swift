import SwiftUI
import XCTest
@testable import Modula

/// Wearables V2A: fit truth against the real rigs, outfit bounds, anchor
/// maths and the account-keyed store. No snapshot is proof of beauty;
/// contact sheets and Andrei's phone are separate gates.
@MainActor
final class ResidentWearablesTests: XCTestCase {
    private func repoFile(_ path: String) throws -> Data {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: repo.appending(path: path))
    }
    private func loadRig(_ name: String) throws -> MolibooRig {
        try MolibooRig.decode(repoFile("Tools/moliboo/rig/examples/\(name).rig.json"))
    }
    private func rigs() throws -> [MolibooRig] {
        try ["floating-blob", "sprite-winged", "wisp-drop", "cub"].map(loadRig)
    }
    private func fullOutfit(_ family: String) -> ResidentOutfit {
        var items: [ResidentWearableSlot: String] = [:]
        for item in ResidentWearablesCatalogue.items(family: family) where items[item.slot] == nil {
            items[item.slot] = item.id
        }
        return ResidentOutfit(items: items)
    }

    func testTenFreeItemsAndFamilyTruth() throws {
        XCTAssertEqual(ResidentWearablesCatalogue.items.count, 10)
        XCTAssertEqual(Set(ResidentWearablesCatalogue.items.map(\.id)).count, 10)
        XCTAssertEqual(ResidentWardrobeCategory.allCases.count, 8)
        for rig in try rigs() {
            let anchors = Set((rig.anchors ?? []).map(\.id))
            let bones = Set(rig.bones.map(\.id))
            for item in ResidentWearablesCatalogue.items(family: rig.family) {
                for layer in item.layers {
                    if layer.anchor.hasPrefix("bone:") {
                        XCTAssertTrue(bones.contains(String(layer.anchor.dropFirst(5))),
                                      "\(item.id) on \(rig.family)")
                    } else {
                        XCTAssertTrue(anchors.contains(layer.anchor), "\(item.id) \(layer.anchor) on \(rig.family)")
                    }
                }
            }
            // Nobody gets an empty wardrobe.
            for slot in [ResidentWearableSlot.head, .face, .aura] {
                XCTAssertTrue(ResidentWearablesCatalogue.items(family: rig.family).contains { $0.slot == slot },
                              "\(rig.family) \(slot)")
            }
        }
        let wisp = ResidentWearablesCatalogue.items(family: "wispDrop")
        XCTAssertTrue(wisp.allSatisfy { [.head, .face, .aura].contains($0.slot) }, "wisp stays legless and armless")
        XCTAssertFalse(ResidentWearablesCatalogue.items(family: "floatingBlob").contains { $0.slot == .feet })
        XCTAssertFalse(ResidentWearablesCatalogue.items(family: "spriteWinged").contains { $0.id == "starlight-cape" },
                       "no cape over wings")
        let boots = try XCTUnwrap(ResidentWearablesCatalogue.item(id: "cub-explorer-boots"))
        XCTAssertEqual(boots.fits, ["cub"])
        XCTAssertEqual(Set(boots.layers.map(\.anchor)), ["bone:footL", "bone:footR"],
                       "boots ride the moving feet, never the single landmark")
        // Two-pass pieces are first class.
        for id in ["teal-explorer-scarf", "starlight-cape", "compass-satchel", "firefly-aura"] {
            XCTAssertEqual(ResidentWearablesCatalogue.item(id: id)?.layers.count, 2, id)
        }
    }

    func testSanitiseRefusesLies() {
        let lying = ResidentOutfit(items: [
            .feet: "cub-explorer-boots", .hand: "warm-hand-lantern",
            .head: "no-such-item", .face: "teal-explorer-scarf",
            .aura: "firefly-aura"])
        XCTAssertEqual(lying.sanitised(family: "wispDrop").items, [.aura: "firefly-aura"])
        let full = fullOutfit("cub")
        XCTAssertEqual(full.sanitised(family: "cub"), full)
    }

    func testDrawOrderTable() throws {
        func order(_ id: String, _ ref: String) throws -> Double {
            try XCTUnwrap(ResidentWearablesCatalogue.item(id: id)?.layers.first { $0.ref == ref }).drawOrder
        }
        XCTAssertLessThan(try order("firefly-aura", "auraBack"), try order("starlight-cape", "cape"))
        XCTAssertLessThan(try order("starlight-cape", "cape"), -18, "cape behind the cub tail")
        XCTAssertLessThan(try order("teal-explorer-scarf", "scarfTail"), 0)
        XCTAssertTrue((-10...0).contains(try order("cub-explorer-boots", "boot")))
        XCTAssertLessThan(try order("compass-satchel", "strap"), 10, "strap under arms")
        XCTAssertLessThan(try order("teal-explorer-scarf", "scarf"), 20, "scarf can never cover the mouth")
        XCTAssertGreaterThan(try order("round-brass-glasses", "glasses"), 21)
        XCTAssertLessThan(try order("warm-hand-lantern", "lantern"), try order("mosslight-flower-crown", "crown"))
    }

    func testAnchorMathsAndSilhouette() throws {
        let rig = try loadRig("floating-blob")
        let frame = MolibooRigEvaluator.evaluate(rig)
        var style = AliveMolibooFigureStyle(); style.scaleX = 1.08; style.scaleY = 0.94
        let head = try XCTUnwrap(ResidentWearableAnchors.world("headTop", rig: rig, frame: frame, style: style))
        let body = try XCTUnwrap(frame.world["body"])
        XCTAssertEqual(head.y, body.y - 0.42 * 0.94 * body.scaleY, accuracy: 1e-9)
        XCTAssertNil(ResidentWearableAnchors.world("bone:footL", rig: rig, frame: frame, style: style),
                     "a floater has no foot bone to draw on")
        XCTAssertNotNil(ResidentWearableAnchors.world("handR", rig: rig, frame: frame, style: style))
        XCTAssertNotNil(ResidentWearableAnchors.world("waist", rig: rig, frame: frame, style: style))
        let wisp = try loadRig("wisp-drop")
        XCTAssertFalse((wisp.anchors ?? []).contains { $0.id.hasPrefix("hand") })
    }

    func testOutfitBoundsAndFitScale() throws {
        for rig in try rigs() {
            for size in [CGSize(width: 248, height: 248), CGSize(width: 360, height: 248),
                         CGSize(width: 180, height: 180), CGSize(width: 512, height: 512)] {
                for outfit in [ResidentOutfit.bare, fullOutfit(rig.family)]
                    + ResidentWearablesCatalogue.items(family: rig.family)
                        .map({ ResidentOutfit(items: [$0.slot: $0.id]) }) {
                    let s = AliveMolibooRigRenderer.fitScale(
                        in: size, largeFigure: true, outfit: outfit, family: rig.family)
                    XCTAssertTrue((0.85...1).contains(s), "\(rig.family) \(size) \(s)")
                    let b = AliveMolibooRigRenderer.figureBounds(
                        in: size, largeFigure: true, outfit: outfit, family: rig.family)
                    XCTAssertGreaterThanOrEqual(b.minX, -0.5, "\(rig.family) \(size) \(outfit.items)")
                    XCTAssertLessThanOrEqual(b.maxX, size.width + 0.5, "\(rig.family) \(size)")
                    XCTAssertGreaterThanOrEqual(b.minY, -0.5, "\(rig.family) \(size)")
                    XCTAssertLessThanOrEqual(b.maxY, size.height + 0.5, "\(rig.family) \(size)")
                }
            }
        }
        // Bare sizing is exactly what it was.
        let size = CGSize(width: 248, height: 248)
        XCTAssertEqual(AliveMolibooRigRenderer.effectiveFigureSize(
            in: size, largeFigure: true, outfit: .bare, family: "cub"),
            AliveMolibooRigRenderer.figureSize(in: size, largeFigure: true))
    }

    func testStoreToggleSceneAndAccountIsolation() throws {
        let suite = "wearables-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MolibooResidentWardrobeStore(defaults: defaults)
        let scarf = try XCTUnwrap(ResidentWearablesCatalogue.item(id: "teal-explorer-scarf"))
        store.toggle(item: scarf, registryID: "MLB-1", family: "floatingBlob")
        XCTAssertTrue(store.outfit(registryID: "MLB-1", family: "floatingBlob").isBare,
                      "no account, no write")
        store.activate(accountID: "a")
        store.toggle(item: scarf, registryID: "MLB-1", family: "floatingBlob")
        store.setScene(.meadow, registryID: "MLB-1")
        XCTAssertEqual(store.outfit(registryID: "MLB-1", family: "floatingBlob").items,
                       [.neck: "teal-explorer-scarf"])
        XCTAssertTrue(store.outfit(registryID: "MLB-2", family: "floatingBlob").isBare,
                      "a changed resident never inherits clothes")
        let fresh = MolibooResidentWardrobeStore(defaults: defaults)
        fresh.activate(accountID: "a")
        XCTAssertEqual(fresh.scene(registryID: "MLB-1"), .meadow)
        fresh.clearItems(registryID: "MLB-1")
        XCTAssertTrue(fresh.outfit(registryID: "MLB-1", family: "floatingBlob").isBare)
        XCTAssertEqual(fresh.scene(registryID: "MLB-1"), .meadow, "natural keeps the scene")
        fresh.resetForAccountChange()
        fresh.toggle(item: scarf, registryID: "MLB-1", family: "floatingBlob")
        let after = MolibooResidentWardrobeStore(defaults: defaults)
        after.activate(accountID: "b")
        XCTAssertTrue(after.outfit(registryID: "MLB-1", family: "floatingBlob").isBare)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes
            .contains("moliboo.resident.wearables.v1."))
    }

    func testAmbientFenceAndStillMotion() {
        var fences = AliveMolibooAmbientFences(
            compact: true, signal: .none, focusOrDND: false, dozing: false,
            reduceMotion: false, lowPower: false, teasing: .gentle,
            restingExpression: .smile, sceneActive: true, words: .grounded)
        let allowed = fences.allowsAmbient
        fences.ambientLife = false
        XCTAssertFalse(fences.allowsAmbient)
        _ = allowed
        XCTAssertEqual(WearableMotion(time: 999, animated: false).t, 0)
    }

    /// Studio browse: search and sort over fitting pieces only, and
    /// looks that never invent a body part.
    func testWardrobeBrowseAndLooksStayHonest() {
        let wisp = ResidentWearablesCatalogue.items(family: "wispDrop")
        XCTAssertTrue(MolibooWardrobeBrowse.shown(
            wisp, query: "boots", sort: .catalogue, wornIDs: []).isEmpty,
            "search cannot surface what the fit table refused")
        XCTAssertEqual(MolibooWardrobeBrowse.shown(
            wisp, query: "moon", sort: .catalogue, wornIDs: []).map(\.id),
            ["lantern-moon-circlet"])
        let worn = MolibooWardrobeBrowse.shown(
            wisp, query: "", sort: .wornFirst, wornIDs: ["firefly-aura"])
        XCTAssertEqual(worn.first?.id, "firefly-aura")
        XCTAssertEqual(worn.count, wisp.count)
        let byName = MolibooWardrobeBrowse.shown(wisp, query: "", sort: .name, wornIDs: [])
        XCTAssertEqual(byName.map(\.name), byName.map(\.name).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })

        for family in ["floatingBlob", "spriteWinged", "wispDrop", "cub"] {
            for look in MolibooWardrobeBrowse.looks(family: family) {
                XCTAssertGreaterThanOrEqual(look.outfit.items.count, 2, "\(family) \(look.id)")
                XCTAssertEqual(look.outfit, look.outfit.sanitised(family: family),
                               "\(family) \(look.id) is fitting by construction")
            }
        }
        XCTAssertFalse(MolibooWardrobeBrowse.looks(family: "wispDrop")
            .contains { $0.id == "explorer" }, "no scarf, satchel or lantern for a wisp")
        XCTAssertTrue(MolibooWardrobeBrowse.looks(family: "cub")
            .first { $0.id == "explorer" }?.outfit.items[.feet] == "cub-explorer-boots")
        XCTAssertTrue(MolibooWardrobeBrowse.looks(family: "unknown").isEmpty)

        // The words are the outfit (review 6321090676): a look's line
        // is built from its sanitised pieces, so no body is offered
        // a piece in copy that the fit table refused it in fact.
        let wispGarden = MolibooWardrobeBrowse.looks(family: "wispDrop")
            .first { $0.id == "garden" }
        XCTAssertEqual(wispGarden?.line, "Flowers and fireflies",
                       "the cream capelet is bodied-only; a wisp never reads about it")
        XCTAssertEqual(wispGarden?.outfit.items,
                       [.head: "mosslight-flower-crown", .aura: "firefly-aura"])
        XCTAssertEqual(MolibooWardrobeBrowse.looks(family: "spriteWinged")
            .first { $0.id == "starlight" }?.line, "A moon circlet and fireflies",
                       "wings stay uncovered, in the line as on the body")
        XCTAssertEqual(MolibooWardrobeBrowse.looks(family: "cub")
            .first { $0.id == "garden" }?.line,
                       "Flowers, a cream capelet and fireflies")
        XCTAssertEqual(MolibooWardrobeBrowse.looks(family: "floatingBlob")
            .first { $0.id == "explorer" }?.line,
                       "A scarf, a satchel and a warm light",
                       "boots are a cub's; a floater is not promised feet")
        for family in ["floatingBlob", "spriteWinged", "wispDrop", "cub"] {
            for look in MolibooWardrobeBrowse.looks(family: family) {
                XCTAssertFalse(look.line.isEmpty, "\(family) \(look.id)")
                if look.outfit.items[.body] == nil {
                    XCTAssertFalse(look.line.contains("capelet"), "\(family) \(look.id)")
                }
                if look.outfit.items[.feet] == nil {
                    XCTAssertFalse(look.line.contains("boots"), "\(family) \(look.id)")
                }
            }
        }
    }

    /// Accepted policy (2026-12-13): district sets free/earnable
    /// in P0, citizen signature pieces earnable through World.
    /// Wearing a server piece is not connected, so Studio fails
    /// closed: only the ten resident pieces, by real body truth,
    /// and the store refuses a district or signature piece outright
    /// rather than inventing ownership or a free-for-all.
    func testWardrobeFailsClosedToResidentPieces() throws {
        let resident = Set(ResidentWearablesCatalogue.items.map(\.id))
        XCTAssertEqual(resident.count, 10)
        for family in ["cub", "puff", "orb", "wisp", "sprite"] {
            let pieces = MolibooResidentWardrobeOffering.pieces(rigFamily: "cub", spriteFamily: family)
            XCTAssertTrue(Set(pieces.map(\.id)).isSubset(of: resident), family)
            XCTAssertEqual(Set(pieces.map(\.id)).count, pieces.count, "\(family) duplicates")
            for piece in pieces {
                XCTAssertNotNil(MolibooSpriteOutfit.resolve(
                    ResidentOutfit(items: [piece.slot: piece.id]), family: family),
                    "\(family) \(piece.id) must really draw")
            }
            for look in MolibooResidentWardrobeOffering.looks(rigFamily: "cub", spriteFamily: family) {
                XCTAssertGreaterThanOrEqual(look.outfit.items.count, 2)
                XCTAssertTrue(Set(look.outfit.items.values).isSubset(of: resident))
                XCTAssertEqual(look.outfit, MolibooResidentWardrobeOffering.sanitised(
                    look.outfit, rigFamily: "cub", spriteFamily: family))
                XCTAssertFalse(look.line.isEmpty)
            }
        }
        let orb = MolibooResidentWardrobeOffering.pieces(rigFamily: "floatingBlob", spriteFamily: "orb")
        XCTAssertFalse(orb.contains { $0.id == "warm-hand-lantern" }, "fins, not paws")

        let suite = "wearables-policy-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MolibooResidentWardrobeStore(defaults: defaults)
        store.activate(accountID: "a")
        for id in ["storybook-tin-helm", "tideborn-coral-crown", "angels-halo"] {
            store.toggle(piece: MolibooWardrobePiece(id: id, name: id, slot: .head, line: ""),
                         registryID: "MLB-1", family: "cub", spriteFamily: "cub")
            XCTAssertTrue(store.outfit(registryID: "MLB-1", family: "cub", spriteFamily: "cub").isBare,
                          "\(id) is not wearable until server ownership is connected")
        }
        let crown = try XCTUnwrap(MolibooResidentWardrobeOffering.pieces(rigFamily: "cub", spriteFamily: "cub")
            .first { $0.id == "mosslight-flower-crown" })
        store.toggle(piece: crown, registryID: "MLB-1", family: "cub", spriteFamily: "cub")
        XCTAssertEqual(store.outfit(registryID: "MLB-1", family: "cub", spriteFamily: "cub").items,
                       [.head: "mosslight-flower-crown"])

        // A look saved by an earlier development build: the piece
        // this screen may not offer is never worn or claimed, and
        // the resident piece beside it survives the read.
        let oldSuite = "wearables-saved-test-\(UUID().uuidString)"
        let oldDefaults = try XCTUnwrap(UserDefaults(suiteName: oldSuite))
        defer { oldDefaults.removePersistentDomain(forName: oldSuite) }
        oldDefaults.set(Data(#"{"registryID":"MLB-1","items":{"head":"storybook-tin-helm","aura":"firefly-aura"}}"#.utf8),
                        forKey: MolibooResidentWardrobeStore.keyPrefix + "a")
        let oldStore = MolibooResidentWardrobeStore(defaults: oldDefaults)
        oldStore.activate(accountID: "a")
        XCTAssertEqual(oldStore.outfit(registryID: "MLB-1", family: "cub", spriteFamily: "cub").items,
                       [.aura: "firefly-aura"])
    }
}
