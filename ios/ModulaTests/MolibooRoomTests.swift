import XCTest
@testable import Modula

/// The Moliboo Room (2026-12-17): the free starter catalogue, the
/// sanitised selection, the device-local account-keyed store, the
/// real-time light words and the tap answers. Pure rules only; the
/// painted scene is checked by compiling it and by Andrei's phone,
/// never claimed from here.
final class MolibooRoomTests: XCTestCase {

    // MARK: Finding it

    func testTheRoomIsANamedSectionBesideHome() {
        // 5410bd30: the room existed and Andrei could not see it,
        // because its only door sat below the whole care section and
        // the section switcher never named it. Room is now a section
        // of its own, second only to Home, and the door itself sits
        // directly under At home. A future tidy that drops the
        // section, or buries it behind the others, fails here.
        XCTAssertEqual(MolibooWorldView.Section.allCases.map(\.rawValue),
                       ["home", "room", "studio", "inventory", "stickers"])
        XCTAssertEqual(MolibooWorldView.Section.room.title, "Room")
        XCTAssertEqual(MolibooWorldView.Section.room.symbol, "sofa")
        XCTAssertTrue(MolibooWorldView.Section.room.accessibilityHint
            .lowercased().contains("room"))
    }

    // MARK: Catalogue

    func testEveryCategoryHasARealChoice() {
        for category in MolibooRoomCategory.allCases {
            XCTAssertGreaterThanOrEqual(
                MolibooRoomCatalogue.items(in: category).count, 4,
                "\(category.title) must offer a real choice, not one piece and a promise")
        }
    }

    func testItemIDsAreUniqueAndNameTheirCategory() {
        let ids = MolibooRoomCatalogue.items.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        for item in MolibooRoomCatalogue.items {
            XCTAssertTrue(item.id.hasPrefix(item.category.rawValue + "."),
                          "\(item.id) must name the category it belongs to")
            XCTAssertFalse(item.name.isEmpty)
            XCTAssertFalse(item.line.isEmpty)
            XCTAssertFalse(item.motif.isEmpty)
        }
    }

    func testNoPieceSpeaksOfMoneyLocksOrRarity() {
        // The starter set is free for everyone. A name or line that
        // started talking about paying would be the first fake shop.
        let forbidden = ["£", "$", "€", "coins", "gems", "premium", "locked",
                         "unlock", "rare", "rarity", "buy", "price", "dimon", "nft"]
        for item in MolibooRoomCatalogue.items {
            let words = (item.name + " " + item.line).lowercased()
            for word in forbidden {
                XCTAssertFalse(words.contains(word),
                               "\(item.id) must never mention \(word)")
            }
        }
    }

    // MARK: Selection

    func testAnUntouchedRoomIsTheStarterRoom() {
        let room = MolibooRoomSelection.starter
        for category in MolibooRoomCategory.allCases {
            XCTAssertEqual(room.item(category).id,
                           MolibooRoomCatalogue.starter(category).id)
        }
        XCTAssertEqual(room.sanitised, .starter)
    }

    func testChoosingAPieceChangesOnlyItsCategory() {
        var room = MolibooRoomSelection.starter
        let quilt = MolibooRoomCatalogue.item(id: "bed.star-quilt")
        XCTAssertNotNil(quilt)
        room.choose(quilt!)
        XCTAssertEqual(room.item(.bed).id, "bed.star-quilt")
        XCTAssertEqual(room.item(.wall).id, MolibooRoomCatalogue.starter(.wall).id)
        XCTAssertEqual(room.sanitised.choices, ["bed": "bed.star-quilt"])
    }

    func testChoosingTheStarterAgainLeavesNoRecord() {
        var room = MolibooRoomSelection.starter
        room.choose(MolibooRoomCatalogue.item(id: "lamp.arc")!)
        room.choose(MolibooRoomCatalogue.starter(.lamp))
        XCTAssertEqual(room.sanitised, .starter,
                       "a room back at the starter set is the starter record")
    }

    func testUnknownAndWrongCategoryIDsFallBackInsteadOfBreaking() {
        let stale = MolibooRoomSelection(choices: [
            "bed": "bed.from-a-future-build",
            "wall": "bed.nest",
            "nonsense": "lamp.arc",
            "lamp": "lamp.lantern",
        ])
        XCTAssertEqual(stale.item(.bed).id, MolibooRoomCatalogue.starter(.bed).id)
        XCTAssertEqual(stale.item(.wall).id, MolibooRoomCatalogue.starter(.wall).id)
        XCTAssertEqual(stale.item(.lamp).id, "lamp.lantern")
        XCTAssertEqual(stale.sanitised.choices, ["lamp": "lamp.lantern"])
    }

    func testBareFloorAndNoLampAreRealChoices() {
        var room = MolibooRoomSelection.starter
        room.choose(MolibooRoomCatalogue.item(id: "rug.none")!)
        room.choose(MolibooRoomCatalogue.item(id: "lamp.none")!)
        XCTAssertEqual(room.item(.rug).motif, "none")
        XCTAssertFalse(MolibooRoomLight.lampLit(period: .night, lamp: room.item(.lamp)),
                       "a room with no lamp cannot be lamp-lit")
    }

    // MARK: Store

    @MainActor
    private func freshDefaults(_ name: String) -> UserDefaults {
        let suite = "moliboo.room.tests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @MainActor
    func testTheRoomSurvivesAReopenForTheSameAccountAndBeing() {
        let defaults = freshDefaults("reopen")
        var room = MolibooRoomSelection.starter
        room.choose(MolibooRoomCatalogue.item(id: "wall.twilight")!)
        room.choose(MolibooRoomCatalogue.item(id: "seat.sofa")!)
        let store = MolibooRoomStore(accountID: "account-a", registryID: "MLB-1",
                                     defaults: defaults)
        XCTAssertTrue(store.save(room))
        let reopened = MolibooRoomStore(accountID: "account-a", registryID: "MLB-1",
                                        defaults: defaults)
        XCTAssertEqual(reopened.saved.item(.wall).id, "wall.twilight")
        XCTAssertEqual(reopened.saved.item(.seat).id, "seat.sofa")
    }

    @MainActor
    func testAnotherAccountOrBeingNeverInheritsTheRoom() {
        let defaults = freshDefaults("isolation")
        var room = MolibooRoomSelection.starter
        room.choose(MolibooRoomCatalogue.item(id: "floor.walnut")!)
        MolibooRoomStore(accountID: "account-a", registryID: "MLB-1",
                         defaults: defaults).save(room)
        XCTAssertEqual(
            MolibooRoomStore(accountID: "account-b", registryID: "MLB-1",
                             defaults: defaults).saved,
            .starter, "one identity per phone: the next account starts their own room")
        XCTAssertEqual(
            MolibooRoomStore(accountID: "account-a", registryID: "MLB-2",
                             defaults: defaults).saved,
            .starter, "a record naming another being is never this being's room")
    }

    @MainActor
    func testNoAccountMeansNoSaveItCannotHonour() {
        let defaults = freshDefaults("no-account")
        for accountID in [nil, ""] as [String?] {
            let store = MolibooRoomStore(accountID: accountID, registryID: "MLB-1",
                                         defaults: defaults)
            XCTAssertFalse(store.canSave)
            XCTAssertFalse(store.save(.starter))
        }
        XCTAssertTrue(defaults.dictionaryRepresentation().keys
            .allSatisfy { !$0.hasPrefix(MolibooRoomStore.keyPrefix) })
    }

    func testTheAccountPurgeTakesTheRoomKeyFamily() {
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes
            .contains(MolibooRoomStore.keyPrefix),
            "account-keying alone is not a purge; the family must be listed")
    }

    // MARK: Light and taps

    func testTheLampLightsOnlyEveningAndNight() {
        let lamp = MolibooRoomCatalogue.starter(.lamp)
        XCTAssertFalse(MolibooRoomLight.lampLit(period: .morning, lamp: lamp))
        XCTAssertFalse(MolibooRoomLight.lampLit(period: .afternoon, lamp: lamp))
        XCTAssertTrue(MolibooRoomLight.lampLit(period: .evening, lamp: lamp))
        XCTAssertTrue(MolibooRoomLight.lampLit(period: .night, lamp: lamp))
        for period in MolibooTimeOfDay.allCases {
            XCTAssertFalse(MolibooRoomLight.line(period: period, lamp: lamp).isEmpty)
            XCTAssertFalse(MolibooRoomLight.symbol(period: period).isEmpty)
        }
    }

    func testALampFreeRoomIsNeverToldItsLampIsOn() {
        // The words, not only lampLit: the chip and its accessibility
        // label read this line, so night plus lamp.none must not
        // claim a lamp that is not in the room.
        let none = MolibooRoomCatalogue.item(id: "lamp.none")!
        XCTAssertEqual(MolibooRoomLight.line(period: .night, lamp: none),
                       "Night — no lamp")
        XCTAssertEqual(MolibooRoomLight.line(period: .evening, lamp: none),
                       "Evening — no lamp")
        for period in MolibooTimeOfDay.allCases {
            XCTAssertFalse(
                MolibooRoomLight.line(period: period, lamp: none).contains("lamp is on"),
                "a lamp-free room must never read as lamp-lit")
        }
        XCTAssertFalse(MolibooRoomLight.note(lamp: none).contains("the lamp lights"))
        XCTAssertTrue(MolibooRoomLight.note(lamp: none).contains("no lamp"))
        // And a room with a lamp still says so, both places.
        let lamp = MolibooRoomCatalogue.starter(.lamp)
        XCTAssertEqual(MolibooRoomLight.line(period: .night, lamp: lamp),
                       "Night — the lamp is on")
        XCTAssertTrue(MolibooRoomLight.note(lamp: lamp).contains("the lamp lights"))
    }

    func testTapAnswersWithAHopThenAsksKindlyForABreather() {
        let first = MolibooRoomReaction.answer(burstCount: 1, totalTaps: 0)
        XCTAssertTrue(first.hops)
        XCTAssertEqual(first.line, MolibooRoomReaction.lines[0])
        // Lines cycle, never run off the end.
        XCTAssertEqual(
            MolibooRoomReaction.answer(burstCount: 1,
                                       totalTaps: MolibooRoomReaction.lines.count).line,
            MolibooRoomReaction.lines[0])
        let enough = MolibooRoomReaction.answer(burstCount: 4, totalTaps: 3)
        XCTAssertFalse(enough.hops, "the breather answer is still, never louder")
        XCTAssertEqual(enough.line, MolibooRoomReaction.enoughLine)
    }

    // MARK: The fuller catalogue (2026-12-18)

    func testEveryCategoryGrewBeyondTheFirstSet() {
        // The first set was four or five a category; the room Andrei
        // asked to be "much better" offers at least six everywhere,
        // so each kind is a real shelf, not a token row.
        for category in MolibooRoomCategory.allCases {
            XCTAssertGreaterThanOrEqual(
                MolibooRoomCatalogue.items(in: category).count, 6,
                "\(category.title) must offer the fuller choice")
        }
    }

    func testTheNewPiecesAreRealChoicesInTheRoom() {
        // Every second-set piece must be choosable and readable
        // back, in its own category only -- a card the room cannot
        // paint or save would be a fake piece.
        let newIDs = ["wall.petal", "wall.horizon",
                      "floor.herringbone", "floor.riverstone",
                      "rug.cloud", "rug.picnic",
                      "bed.hammock", "bed.loft",
                      "seat.rocker", "seat.bench",
                      "lamp.mushroom", "lamp.firefly",
                      "corner.globe", "corner.telescope"]
        var room = MolibooRoomSelection.starter
        for id in newIDs {
            let item = MolibooRoomCatalogue.item(id: id)
            XCTAssertNotNil(item, "\(id) must be in the catalogue")
            room.choose(item!)
            XCTAssertEqual(room.item(item!.category).id, id,
                           "\(id) must be the piece in the room once chosen")
        }
    }

    func testTheNewLampsStillLightTheRoomHonestly() {
        for id in ["lamp.mushroom", "lamp.firefly"] {
            let lamp = MolibooRoomCatalogue.item(id: id)!
            XCTAssertTrue(MolibooRoomLight.lampLit(period: .night, lamp: lamp),
                          "\(id) is a lamp, so the night room is lamp-lit")
            XCTAssertEqual(MolibooRoomLight.line(period: .night, lamp: lamp),
                           "Night — the lamp is on")
        }
    }

    // MARK: The catalogue panel's resting heights

    func testPanelDetentsRiseInOrder() {
        let fractions = MolibooRoomPanelDetent.allCases.map(\.fraction)
        XCTAssertEqual(fractions, fractions.sorted())
        XCTAssertEqual(Set(fractions).count, fractions.count)
        for fraction in fractions {
            XCTAssertTrue((0...1).contains(fraction))
        }
    }

    func testPanelSnapsToTheNearestRestingHeight() {
        XCTAssertEqual(MolibooRoomPanelDetent.snapped(fraction: 0.10), .low)
        XCTAssertEqual(MolibooRoomPanelDetent.snapped(fraction: 0.42), .low)
        XCTAssertEqual(MolibooRoomPanelDetent.snapped(fraction: 0.60), .mid)
        XCTAssertEqual(MolibooRoomPanelDetent.snapped(fraction: 0.66), .mid)
        XCTAssertEqual(MolibooRoomPanelDetent.snapped(fraction: 0.85), .high)
        XCTAssertEqual(MolibooRoomPanelDetent.snapped(fraction: 1.0), .high)
        // The midpoint between two rests settles on one of them,
        // never in between -- a panel left floating mid-air would
        // cover the room at a height nobody chose.
        let mid = MolibooRoomPanelDetent.snapped(fraction: 0.54)
        XCTAssertTrue(mid == .low || mid == .mid)
    }

    // MARK: The scene's proportions (2026-12-18)

    func testTheSceneKeepsItsDesignAspectInAnyCanvas() {
        // Andrei's phone verdict on the full-bleed room: poured
        // into the tall screen's frame, the scene stretched
        // vertically -- tall narrow window, elongated shelf and
        // lamp -- while the door card, the same scene at its design
        // aspect, looked right. The fitted rect is the one mapping
        // both surfaces share, so its aspect is the design aspect
        // whatever the canvas, and it never spills out of it.
        let canvases: [CGRect] = [
            CGRect(x: 0, y: 0, width: 440, height: 707),   // the room's frame on his phone
            CGRect(x: 0, y: 0, width: 371, height: 190),   // the door card itself
            CGRect(x: 0, y: 0, width: 300, height: 300),   // square
            CGRect(x: 0, y: 0, width: 900, height: 400),   // landscape, height-limited
            CGRect(x: 20, y: 40, width: 120, height: 90),  // small and offset
        ]
        for canvas in canvases {
            let rect = MolibooRoomSceneLayout.fittedRect(in: canvas)
            XCTAssertEqual(rect.width / rect.height,
                           MolibooRoomSceneLayout.designAspect,
                           accuracy: 0.001,
                           "the scene must never scale non-uniformly in \(canvas)")
            XCTAssertTrue(canvas.contains(rect),
                          "the fitted scene must stay inside its canvas \(canvas)")
            XCTAssertEqual(rect.maxY, canvas.maxY,
                           "the room anchors to the bottom, where its floor is")
            XCTAssertEqual(rect.midX, canvas.midX,
                           "the room stays centred in its canvas")
        }
    }

    func testSceneHeightForWidthIsTheDesignAspect() {
        XCTAssertEqual(MolibooRoomSceneLayout.height(forWidth: 390),
                       390 / MolibooRoomSceneLayout.designAspect,
                       accuracy: 0.001)
        // The card the proportions were taken from: at this
        // column's usual 371 pt wide it stands 190 pt tall, the
        // height the door card has always used.
        XCTAssertEqual(MolibooRoomSceneLayout.height(forWidth: 371),
                       190, accuracy: 1.5)
    }
}
