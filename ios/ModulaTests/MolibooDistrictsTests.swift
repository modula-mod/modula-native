import UIKit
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

    @MainActor
    func testGamePanelsRejectDepartedSessionsBeforeLoadingOrWriting() async {
        let client = GreenfieldClient(baseURL: nil)
        let api = MolibooGameAPI(client: client, binding: .init(accountID: "previous", epoch: 0))
        let store = MolibooGameStore(nativeCharacterID: "somna", api: api)
        await store.loadAll()
        XCTAssertFalse(store.busy)
        XCTAssertNil(store.state)
        XCTAssertNil(store.inventory)
        XCTAssertEqual(store.loadProblem, MolibooGameStore.loadFailure(APIError.accountChanged))
        do {
            try await api.completeActivity(.bubblePop, characterId: store.characterId)
            XCTFail("An activity cannot outlive its account")
        } catch {
            XCTAssertEqual(error as? APIError, .accountChanged)
        }
    }

    @MainActor
    func testGamePanelsDistinguishMissingServiceFromInvalidContent() {
        let unavailable = MolibooGameStore.loadFailure(APIError.routeNotFound)
        let invalid = MolibooGameStore.loadFailure(APIError.invalidResponse)
        let signedOut = MolibooGameStore.loadFailure(APIError.unauthenticated)
        XCTAssertEqual(Set([unavailable, invalid, signedOut]).count, 3)
        XCTAssertFalse(MolibooLivingStudioView.Panel.visible(gameSystems: false).contains(.care))
        XCTAssertTrue(MolibooLivingStudioView.Panel.visible(gameSystems: true).contains(.outfits))
        XCTAssertTrue(MolibooLivingStudioView.Panel.visible(gameSystems: false).contains(.certificates))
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

    /// Record progress from Home (council 2026-12-14, record alone):
    /// the action exists only for the focus goal when the latest
    /// load succeeded. This drives the same LoadState transitions
    /// the card makes, including the one review 6341517586 caught:
    /// a successful load followed by a failed reload keeps the
    /// stale page for display but must offer no record action.
    /// Loading, a failed read, an empty list and a list with
    /// nothing active offer nothing to record on either.
    func testGoalsRecordTargetIsTheFocusGoalAndOnlyFromALoadedPage() {
        func goal(_ id: String, _ title: String, percent: Int, deadline: String? = nil,
                  status: GoalStatus = .active) -> GoalDto {
            GoalDto(id: id, idempotencyKey: nil, title: title, unit: "times",
                    targetAmount: 10, currentAmount: Double(percent) / 10,
                    progressPercent: percent, progressUpdatedAt: nil, deadlineAt: deadline,
                    status: status, completedAt: nil, streakCurrentDays: 0,
                    version: 1, createdAt: "", updatedAt: "")
        }
        func page(_ items: [GoalDto]) -> GoalPage {
            GoalPage(items: items, nextCursor: nil, hasMore: false)
        }
        let sooner = goal("c", "Sooner", percent: 5, deadline: "2027-01-01T00:00:00.000Z")
        let loaded = page([goal("a", "Nearly there", percent: 90),
                           goal("b", "Later", percent: 10, deadline: "2027-02-01T00:00:00.000Z"),
                           sooner])
        var load = MolibooGoalsSummary.LoadState()
        // Before any load finishes, and after a failed first read:
        // no page, no action, and only the failure says so.
        XCTAssertNil(load.recordTarget)
        XCTAssertFalse(load.showsFailure)
        load.started()
        load.failed()
        XCTAssertNil(load.page)
        XCTAssertNil(load.recordTarget)
        XCTAssertTrue(load.showsFailure)
        // A load that really succeeded. The goal recorded on is the
        // focus goal shown, whole -- not a neighbour, and not a
        // rebuilt copy with guessed fields.
        load.started()
        load.succeeded(with: loaded)
        XCTAssertEqual(load.recordTarget, sooner)
        XCTAssertEqual(load.recordTarget, MolibooGoalsSummary.focus(loaded.items))
        XCTAssertFalse(load.showsFailure)
        // The review blocker, reached the way the card reaches it:
        // recording enough from Home to complete the focus goal,
        // then the reload on dismiss. While that reload is in
        // flight the page on screen is no longer known current, and
        // when it fails the stale page still shows the now-completed
        // goal as active with its old percent -- display keeps it,
        // as it always has, but no record action may ride on it.
        load.started()
        XCTAssertEqual(load.page, loaded)
        XCTAssertNil(load.recordTarget)
        load.failed()
        XCTAssertEqual(load.page, loaded)
        XCTAssertFalse(load.showsFailure)
        XCTAssertNil(load.recordTarget)
        // A later successful reload is what reopens the gate, and
        // only onto what that reload actually returned: empty, and
        // nothing active, still offer nothing, so a completed goal
        // is never a record target and Home cannot re-record or
        // re-celebrate what the S6 detector owns.
        load.started()
        load.succeeded(with: page([goal("d", "Next", percent: 20)]))
        XCTAssertEqual(load.recordTarget?.id, "d")
        load.started()
        load.succeeded(with: page([]))
        XCTAssertNil(load.recordTarget)
        load.started()
        load.succeeded(with: page([goal("a", "Done", percent: 100, status: .completed),
                                   goal("b", "Put away", percent: 40, status: .archived)]))
        XCTAssertNil(load.recordTarget)
    }

    /// The idempotency seam Home reuses, at the level a unit test can
    /// honestly reach without a server: beginning an intent twice
    /// keeps the one pending key (so reopening the record sheet, or
    /// retrying from the Goals sheet through the shared store,
    /// replays the same entry), and abandoning it clears the way
    /// for a fresh intent. That a failed network record keeps the
    /// key is the store's existing recordProgress behaviour and is
    /// not re-proved here.
    @MainActor
    func testGoalsRecordIntentKeepsOneKeyUntilAbandoned() throws {
        let store = GoalsStore(client: GreenfieldClient(baseURL: URL(string: "https://example.invalid")))
        XCTAssertNil(store.pendingProgressKey)
        store.beginProgressIntent()
        let key = try XCTUnwrap(store.pendingProgressKey)
        store.beginProgressIntent()
        XCTAssertEqual(store.pendingProgressKey, key)
        store.abandonProgressIntent()
        XCTAssertNil(store.pendingProgressKey)
        store.beginProgressIntent()
        XCTAssertNotEqual(store.pendingProgressKey, key)
    }

}

/// 2026-12-13 video polish: the server wardrobe's browse rules, the
/// twelve sticker poses on either body, and the home's insets.
final class MolibooInventoryStickersPolishTests: XCTestCase {
    private func item(_ id: String, _ name: String, slot: String, state: String,
                      family: String? = nil) -> MolibooWardrobeCatalogueItem {
        MolibooWardrobeCatalogueItem(
            schema: MolibooWardrobeCatalogue.itemSchemaVersion,
            catalogueId: "modula:moliboo:wardrobe:\(id)", itemId: id, name: name,
            slot: slot, family: family, setId: nil, iconKey: "item_\(id)",
            palette: ["#FFD45C"], access: state == "free" ? "free" : "earnable",
            state: state, unlockQuestId: state == "earnable" ? "q1" : nil,
            metadataHash: "abc", metadataHashAlgorithm: "sha256")
    }
    private var pieces: [MolibooWardrobeCatalogueItem] {
        [item("halo_ring", "Halo Ring", slot: "headwear", state: "free", family: "angels"),
         item("moon_boots", "Moon Boots", slot: "footwear", state: "free", family: "stardust"),
         item("dream_lantern", "Dream Lantern", slot: "handheld", state: "earnable", family: "dreamers"),
         item("leaf_cap", "Leaf Cap", slot: "headwear", state: "owned", family: "enchanted")]
    }

    func testServerWardrobeSearchFiltersAndSort() {
        let all = pieces
        func shown(q: String = "", state: String = "All", slot: MolibooWearableSlot? = nil,
                   sort: MolibooServerWardrobeBrowse.Sort = .catalogue) -> [String] {
            MolibooServerWardrobeBrowse.shown(all, query: q, state: state, slot: slot, sort: sort).map(\.name)
        }
        XCTAssertEqual(shown(), ["Halo Ring", "Moon Boots", "Dream Lantern", "Leaf Cap"])
        XCTAssertEqual(shown(q: "moon"), ["Moon Boots"])
        XCTAssertEqual(shown(q: "angels"), ["Halo Ring"], "family is searchable")
        XCTAssertEqual(shown(q: "hats"), ["Halo Ring", "Leaf Cap"], "kind is searchable")
        XCTAssertEqual(shown(state: "Earnable"), ["Dream Lantern"])
        XCTAssertEqual(shown(state: "Owned"), ["Leaf Cap"])
        XCTAssertEqual(shown(slot: .headwear), ["Halo Ring", "Leaf Cap"])
        XCTAssertEqual(shown(state: "Free", slot: .headwear), ["Halo Ring"], "filters compose")
        XCTAssertEqual(shown(q: "nothing"), [])
        XCTAssertEqual(shown(sort: .name), ["Dream Lantern", "Halo Ring", "Leaf Cap", "Moon Boots"])
        XCTAssertEqual(shown(sort: .kind), ["Halo Ring", "Leaf Cap", "Moon Boots", "Dream Lantern"])
        XCTAssertEqual(MolibooServerWardrobeBrowse.slots(all), [.headwear, .footwear, .handheld])
        XCTAssertEqual(MolibooServerWardrobeBrowse.slots([]), [])
    }

    func testEveryLiveServerPieceHasItsOwnBundledArt() {
        // Migration 083's free + earnable rows, the 63 the catalogue
        // serves: each exact icon key must ship, so no black generic
        // symbol can stand in for a live piece again.
        let slugs = ["halo_ring","cloud_curls","pearl_tunic","feather_wings","soft_glow",
            "sunray_crown","golden_sweep","dawn_cape_top","little_trumpet","sunbeam_aura",
            "neon_cap","spiky_tuft","glow_hoodie","light_up_kicks","mini_board",
            "studio_headphones","pixel_fringe","bass_tee","visor_shades","sound_rings",
            "leaf_cap","leaf_fringe","fern_vest","acorn_pack","twig_wand","bramble_beret",
            "berry_buns","petal_blouse","reed_flute","petal_drift","star_headband",
            "star_parting","cadet_jumpsuit","moon_boots","mini_jetpack","explorer_helmet",
            "nebula_tuft","star_map_poncho","pocket_telescope","star_trail","starry_nightcap",
            "fluffy_tuft","cloud_pyjamas","bunny_slippers","plush_star","moon_bonnet",
            "wavy_fringe","quilt_cape","dream_lantern","lullaby_notes","heart_cheeks",
            "cloud_sandals","spray_can_pack","cargo_shorts","mushroom_boots","leaf_skirt",
            "star_glasses","orbit_shorts","pillow_backpack","cosy_leggings","party_cone",
            "knit_beanie","round_glasses"]
        XCTAssertEqual(slugs.count, 63)
        for slug in slugs {
            XCTAssertNotNil(UIImage(named: "item_\(slug)"), slug)
        }
        // And none is dressed onto the resident under a neighbour's
        // art: no server id is a fitted sprite or resident piece.
        for slug in slugs {
            XCTAssertNil(MolibooSpriteOutfit.wearable(id: "moliboo.item.\(slug)"), slug)
            XCTAssertNil(MolibooSpriteOutfit.wearable(id: slug.replacingOccurrences(of: "_", with: "-")), slug)
        }
    }

    func testTwelveStickersOnEitherBodyFromRealClipsOnly() {
        let sprite = MolibooStickerCatalogue.sprite
        XCTAssertEqual(sprite.count, 12)
        XCTAssertEqual(Set(sprite.map(\.id)).count, 12)
        XCTAssertTrue(sprite.allSatisfy { $0.state != nil })

        let rig = MolibooStickerCatalogue.rig(words: .grounded)
        XCTAssertEqual(rig.count, 12)
        XCTAssertEqual(Set(rig.map(\.id)).count, 12)
        XCTAssertEqual(Set(rig.map(\.title)).count, 12)
        // Only clips every bundled rig carries, in the behaviour
        // vocabulary the family mapping answers.
        let real: Set<String> = ["idle","walk","run","jump","smile","grin","laugh","tease","shy","sleepy"]
        for pose in rig {
            XCTAssertFalse(pose.clips.isEmpty, pose.id)
            XCTAssertTrue(pose.clips.allSatisfy { real.contains($0.clip) }, pose.id)
        }
        // No two stickers are the same drawing.
        XCTAssertEqual(Set(rig.map { "\($0.clips)|\($0.gaze.map { "\($0.x),\($0.y)" } ?? "")" }).count, 12)
        // A wisp glides, never walks.
        let wisp = MolibooStickerCatalogue.rig(words: .init(
            slowVerb: "Glide", fastVerb: "Glide fast", hopVerb: "Bounce",
            slow: "Gliding", fast: "Gliding fast", hop: "Bouncing"))
        XCTAssertTrue(wisp.contains { $0.title == "Gliding" })
        XCTAssertFalse(wisp.contains { $0.title == "Walking" || $0.title == "Running" })
    }

    func testHomeInsetsClearChromeAndNotch() {
        // The composer is docked by the container inset, so the
        // margin is the shell's chrome plus breathing room only --
        // the old sum also counted the composer, which would leave a
        // dead band of scroll space now the inset reserves the real
        // thing.
        XCTAssertEqual(MolibooHomeInsets.bottomContentMargin(shellReserved: 90), 106)
        XCTAssertEqual(MolibooHomeInsets.bottomContentMargin(shellReserved: 0), 16)
        XCTAssertGreaterThan(MolibooHomeInsets.bottomContentMargin(shellReserved: 90),
                             MolibooHomeInsets.bottomContentMargin(shellReserved: 0))
        XCTAssertEqual(MolibooHomeInsets.contentReservation(notchBuilt: false), 0)
        // The reservation is the picker's own awake depth plus the
        // gap, read from the picker's metrics so the two never drift.
        XCTAssertEqual(MolibooHomeInsets.contentReservation(notchBuilt: true),
                       ProductHubDistricts.notchAwakeDepth + MolibooHomeInsets.notchGap)
    }
}
