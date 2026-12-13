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
}
