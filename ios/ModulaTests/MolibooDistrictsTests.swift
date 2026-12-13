import XCTest
@testable import Modula

/// Citizens and districts v1: the bundled registry is the only canon.
/// Seven districts open with 115 citizens to meet, Series 2 stays named
/// and not yet open, the Personal is unnumbered, and no district value
/// can become the resident.
final class MolibooDistrictsTests: XCTestCase {

    private func registry() throws -> MolibooCharacterRegistry {
        try XCTUnwrap(MolibooRegistryStore.bundled, "moliboo_registry.json must ship in the app bundle")
    }

    func testSeventeenDistrictsSevenOpenAndEveryCitizenPlacedOnce() throws {
        let registry = try registry()
        let districts = MolibooDistricts.all(registry: registry)

        XCTAssertEqual(districts.count, 17)
        XCTAssertEqual(districts.filter(\.isOpen).map(\.id),
                       ["originals", "angels", "underground", "enchanted", "stardust", "dreamers", "legends"])
        XCTAssertEqual(districts.filter { !$0.isOpen }.count, 10)
        XCTAssertEqual(districts.map { $0.citizens.count },
                       [25, 15, 15, 15, 15, 15, 15] + Array(repeating: 10, count: 10))
        XCTAssertEqual(districts.reduce(0) { $0 + $1.citizens.count }, 215)
        XCTAssertEqual(districts.reduce(0) { $0 + $1.visibleCitizens.count }, 115)
        XCTAssertEqual(MolibooDistricts.validate(districts, registry: registry), [])
    }

    func testOpenCitizensAllHaveRealBuiltInArtAndLegendsWearTheirOwnLook() throws {
        let districts = MolibooDistricts.all(registry: try registry())
        for district in districts.filter(\.isOpen) {
            XCTAssertEqual(district.visibleCitizens.count, district.citizens.count, district.id)
            XCTAssertTrue(district.visibleCitizens.allSatisfy { $0.kind != nil }, district.id)
        }
        let legends = try XCTUnwrap(districts.first { $0.id == "legends" })
        XCTAssertTrue(legends.citizens.allSatisfy { !$0.wearable })
        XCTAssertEqual(legends.title, "The Mythic Wilds")
    }

    func testDraftAndUnknownDistrictsFailClosed() throws {
        let registry = try registry()
        let districts = MolibooDistricts.all(registry: registry)
        for district in districts.filter({ !$0.isOpen }) {
            XCTAssertEqual(district.family.availability, "draft", district.id)
            XCTAssertTrue(district.visibleCitizens.isEmpty, district.id)
            XCTAssertTrue(district.previewCitizens.isEmpty, district.id)
        }
        XCTAssertNil(MolibooDistricts.district(id: "no-such-place", registry: registry))

        // Anything the registry does not call released is not open,
        // whatever a future data change might write.
        var strange = try XCTUnwrap(districts.first { $0.id == "stardust" })
        strange.family.availability = "soon"
        XCTAssertFalse(strange.isOpen)
        XCTAssertTrue(strange.visibleCitizens.isEmpty)
    }

    func testRegistryNamesStandUntilAndreiDecidesLabels() throws {
        let districts = MolibooDistricts.all(registry: try registry())
        let originals = try XCTUnwrap(districts.first { $0.id == "originals" })
        XCTAssertEqual(originals.title, "The Originals")
        XCTAssertEqual(originals.subtitle, "Home")
        XCTAssertEqual(originals.rangeLabel, "#001–025")

        let stardust = try XCTUnwrap(districts.first { $0.id == "stardust" })
        XCTAssertEqual(stardust.title, "The Stardust Reach")
        XCTAssertEqual(stardust.rangeLabel, "#071–085")
        // Nebbi is a citizen everyone can meet, in registry order.
        XCTAssertEqual(stardust.visibleCitizens.first { $0.number == 72 }?.name, "Nebbi")
        XCTAssertEqual(stardust.previewCitizens.map(\.number), [71, 72, 73])

        // The 041–070 label call is Andrei's; v1 shows the registry.
        XCTAssertEqual(districts.first { $0.id == "underground" }?.title, "The Underground")
        XCTAssertEqual(districts.first { $0.id == "enchanted" }?.title, "The Luminous Wilds")
    }

    func testSearchMeetsOpenCitizensOnly() throws {
        let districts = MolibooDistricts.all(registry: try registry())
        XCTAssertEqual(MolibooDistricts.search("Nebbi", in: districts).map(\.citizen.number), [72])
        XCTAssertEqual(MolibooDistricts.search("#072", in: districts).map(\.district.id), ["stardust"])
        XCTAssertEqual(MolibooDistricts.search("72", in: districts).map(\.citizen.number), [72])
        // Series 2 is not open: no number or name finds a draft citizen.
        XCTAssertTrue(MolibooDistricts.search("116", in: districts).isEmpty)
        XCTAssertTrue(MolibooDistricts.search("#215", in: districts).isEmpty)
        XCTAssertTrue(MolibooDistricts.search("  ", in: districts).isEmpty)
    }

    func testPersonalIsPinnedUnnumberedAndDistrictsCannotBeTheResident() throws {
        // Even a payload carrying a catalogue number cannot put one on
        // a district surface.
        let companion = MolibooGenesisCompanion(
            registryID: "MLB-GEN-DISTRICTS", instanceId: nil, characterID: "moliboo.072",
            characterNumber: 72, characterKey: "nebbi", characterName: nil, familyID: nil,
            familyLabel: nil, name: "Luna", bornAt: nil, origin: nil, bond: nil,
            transferable: false, status: nil, dna: nil, embeddedCertificate: nil, revealIsNew: nil)
        let personal = MolibooPinnedPersonal(companion: companion)
        XCTAssertEqual(personal.name, "Luna")
        XCTAssertNil(personal.number)
        XCTAssertNil(personal.characterKey)
        XCTAssertEqual(personal.stateLabel, "Yours · bonded")

        for district in MolibooDistricts.all(registry: try registry()) {
            XCTAssertNil(district.careID, district.id)
            XCTAssertNil(district.personalMemoryID, district.id)
            XCTAssertFalse(district.canDressResident, district.id)
        }
    }
    func testNeighboursAreTheNearestCitizensInTheSameOpenDistrict() throws {
        let districts = MolibooDistricts.all(registry: try registry())
        let stardust = try XCTUnwrap(districts.first { $0.id == "stardust" })
        let nebbi = try XCTUnwrap(stardust.visibleCitizens.first { $0.number == 72 })
        let near = MolibooDistricts.neighbours(of: nebbi, in: districts)
        XCTAssertEqual(near.map(\.number), [71, 73, 74, 75, 76, 77])
        XCTAssertTrue(near.allSatisfy { $0.familyId == "stardust" && $0.availability == "released" })

        // A draft citizen has no neighbours to show, and no limit
        // trick opens their district.
        let draft = try XCTUnwrap(districts.first { !$0.isOpen }?.citizens.first)
        XCTAssertTrue(MolibooDistricts.neighbours(of: draft, in: districts).isEmpty)
        XCTAssertTrue(MolibooDistricts.neighbours(of: nebbi, in: districts, limit: 0).isEmpty)
    }

    func testWardrobeCatalogueFailsClosedAndDropsAnythingNotFreeOrEarnable() {
        func item(access: String, state: String, schema: String = MolibooWardrobeCatalogue.itemSchemaVersion) -> MolibooWardrobeCatalogueItem {
            MolibooWardrobeCatalogueItem(
                schema: schema, catalogueId: "modula:moliboo:wardrobe:\(access)-\(state)",
                itemId: "\(access)-\(state)", name: "Piece", slot: "headwear", family: nil,
                setId: nil, iconKey: "icon", palette: ["#FFD45C"], access: access, state: state,
                unlockQuestId: access == "earnable" ? "quest-1" : nil,
                metadataHash: "abc", metadataHashAlgorithm: "sha256")
        }
        let catalogue = MolibooWardrobeCatalogue(
            schema: MolibooWardrobeCatalogue.schemaVersion,
            items: [item(access: "free", state: "free"),
                    item(access: "earnable", state: "earnable"),
                    item(access: "earnable", state: "owned"),
                    item(access: "premium", state: "owned"),
                    item(access: "free", state: "for-sale"),
                    item(access: "free", state: "free", schema: "other.v9")])
        XCTAssertEqual(catalogue.sanitisedItems?.map(\.state), ["free", "earnable", "owned"])
        XCTAssertNil(MolibooWardrobeCatalogue(schema: "other.v9", items: []).sanitisedItems)
    }

    func testGoalsSummaryFocusIsEarliestDeadlineThenProgress() {
        func goal(_ id: String, _ title: String, percent: Int, deadline: String? = nil,
                  status: GoalStatus = .active) -> GoalDto {
            GoalDto(id: id, idempotencyKey: nil, title: title, unit: "times",
                    targetAmount: 10, currentAmount: Double(percent) / 10,
                    progressPercent: percent, progressUpdatedAt: nil, deadlineAt: deadline,
                    status: status, completedAt: nil, streakCurrentDays: 0,
                    version: 1, createdAt: "", updatedAt: "")
        }
        XCTAssertNil(MolibooGoalsSummary.focus([]))
        XCTAssertNil(MolibooGoalsSummary.focus([goal("a", "Done", percent: 100, status: .completed)]))
        // A deadline beats progress; the earlier deadline wins.
        XCTAssertEqual(MolibooGoalsSummary.focus([
            goal("a", "Nearly there", percent: 90),
            goal("b", "Later", percent: 10, deadline: "2027-02-01T00:00:00.000Z"),
            goal("c", "Sooner", percent: 5, deadline: "2027-01-01T00:00:00.000Z"),
        ])?.id, "c")
        XCTAssertEqual(MolibooGoalsSummary.focus([
            goal("a", "Started", percent: 10), goal("b", "Further", percent: 60),
        ])?.id, "b")
        XCTAssertEqual(MolibooGoalsSummary.countLine(active: 1, hasMore: false), "1 active goal")
        XCTAssertEqual(MolibooGoalsSummary.countLine(active: 50, hasMore: true), "50+ active goals")
    }

    func testResidentStickerCaptionsClaimNoFaceTheArtLacks() {
        XCTAssertEqual(MolibooStickerSheet.caption(.curious), "Hmm?")
        XCTAssertEqual(MolibooStickerSheet.caption(.sleepy), "zzz")
        XCTAssertFalse(MolibooEmotion.allCases.contains { MolibooStickerSheet.caption($0).isEmpty })
    }
}
