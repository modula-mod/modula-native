import CoreImage
import UIKit
import XCTest
@testable import Modula

/// P9 Stage 1: the effect SDK, spec renderer, registry decoding and
/// store. No network, no camera — specs, pixels and the local
/// repository. The seeded Golden Hour spec below is copied from the
/// server migration 147, step for step.
final class CameraEffectTests: XCTestCase {

    // MARK: - SDK validation (mirrors the server's validateEffectSpec)

    func testSDKExampleSpecIsValid() throws {
        let spec = try CameraEffectSDK.decode(Data(CameraEffectSDK.exampleSpecJSON.utf8))
        XCTAssertEqual(spec.version, 1)
        XCTAssertEqual(spec.steps.count, 4)
        XCTAssertTrue(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKRejectsUnknownOp() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .brightness, value: CameraEffectSpecValue(0.2)),
        ])
        // An unknown op cannot be constructed through the enum; decode
        // rejects it instead.
        let json = "{\"version\":1,\"steps\":[{\"op\":\"warp\",\"value\":0.5}]}"
        XCTAssertThrowsError(try CameraEffectSDK.decode(Data(json.utf8)))
        XCTAssertTrue(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKRejectsOutOfRangeValue() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(2)),
        ])
        XCTAssertFalse(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKRejectsBlurAboveRange() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .blur, value: CameraEffectSpecValue(25)),
        ])
        XCTAssertFalse(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKRejectsBadVersionAndEmptySteps() {
        let badVersion = CameraEffectSpec(version: 2, steps: [
            CameraEffectSpecStep(op: .fade, value: CameraEffectSpecValue(0.5)),
        ])
        XCTAssertTrue(CameraEffectSDK.validate(badVersion).contains { $0.field == "version" })
        let noSteps = CameraEffectSpec(steps: [])
        XCTAssertTrue(CameraEffectSDK.validate(noSteps).contains { $0.field == "steps" })
    }

    func testSDKRejectsTooManySteps() {
        let steps = Array(repeating: CameraEffectSpecStep(op: .fade, value: CameraEffectSpecValue(0.1)), count: 13)
        XCTAssertFalse(CameraEffectSDK.validate(CameraEffectSpec(steps: steps)).isEmpty)
    }

    func testSDKRejectsUndeclaredParameter() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(param: "warmth")),
        ])
        XCTAssertTrue(CameraEffectSDK.validate(spec).contains { $0.field.contains("value") })
    }

    func testSDKRejectsUnreferencedParameter() {
        let spec = CameraEffectSpec(
            steps: [CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(0.2))],
            parameters: [CameraEffectSpecParameter(id: "warmth", label: "Warmth", min: -1, max: 1, defaultValue: 0.2)]
        )
        XCTAssertTrue(CameraEffectSDK.validate(spec).contains { $0.field == "parameters" })
    }

    func testSDKAcceptsParameterReference() throws {
        let spec = CameraEffectSpec(
            steps: [CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(param: "warmth"))],
            parameters: [CameraEffectSpecParameter(id: "warmth", label: "Warmth", min: -1, max: 1, defaultValue: 0.35)]
        )
        XCTAssertTrue(CameraEffectSDK.validate(spec).isEmpty)
        XCTAssertEqual(spec.resolvedValue(for: spec.steps[0]), 0.35, accuracy: 0.001)
        let decoded = try CameraEffectSDK.decode(JSONEncoder().encode(spec))
        XCTAssertEqual(decoded, spec)
    }

    func testSDKRejectsTooManyAssetSteps() {
        let overlay = CameraEffectSpecStep(op: .overlay, assetUrl: "https://example.com/dust.png")
        let steps = Array(repeating: overlay, count: 5)
        XCTAssertFalse(CameraEffectSDK.validate(CameraEffectSpec(steps: steps)).isEmpty)
    }

    func testSDKRejectsNonHTTPSAssetURL() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .lut, assetUrl: "http://example.com/grade.cube"),
        ])
        XCTAssertFalse(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKAcceptsAssetSteps() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .lut, assetUrl: "https://example.com/grade.cube", intensity: CameraEffectSpecValue(0.8)),
            CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(0.1)),
        ])
        XCTAssertTrue(CameraEffectSDK.validate(spec).isEmpty)
        XCTAssertTrue(spec.hasAssetSteps)
        XCTAssertTrue(spec.hasRenderableSteps)
    }

    func testSDKDecodeThrowsOnBadJSON() {
        XCTAssertThrowsError(try CameraEffectSDK.decode(Data("not json".utf8)))
    }

    // MARK: - Spec rendering

    private func solidImage(red: CGFloat, green: CGFloat, blue: CGFloat, size: CGFloat = 64) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { context in
            UIColor(red: red, green: green, blue: blue, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
    }

    private func ciImage(of image: UIImage) throws -> CIImage {
        try XCTUnwrap(image.cgImage.map { CIImage(cgImage: $0) })
    }

    func testRendererPreservesExtent() throws {
        let image = solidImage(red: 0.2, green: 0.4, blue: 0.8)
        let ci = try ciImage(of: image)
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(0.5)),
            CameraEffectSpecStep(op: .blur, value: CameraEffectSpecValue(2)),
            CameraEffectSpecStep(op: .grain, value: CameraEffectSpecValue(0.2)),
        ])
        XCTAssertEqual(CameraEffectSpecRenderer.apply(spec, to: ci).extent, ci.extent)
    }

    func testRendererSaturationMinusOneIsMono() async throws {
        let image = solidImage(red: 0.2, green: 0.4, blue: 0.8)
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(-1)),
        ])
        let effect = CameraEffect(
            id: "test-mono", title: "Test Mono", kind: .filter, category: .mono,
            source: .forge, systemImage: "wand.and.stars", spec: spec
        )
        let result = await CameraEffectPipeline.apply(effect, intensity: 1, to: image)
        let rgb = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(result.cgImage)))
        XCTAssertEqual(rgb.0, rgb.1, accuracy: 0.03)
        XCTAssertEqual(rgb.1, rgb.2, accuracy: 0.03)
    }

    func testRendererTemperatureWarms() async throws {
        let image = solidImage(red: 0.5, green: 0.5, blue: 0.5)
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(1)),
        ])
        let effect = CameraEffect(
            id: "test-warm", title: "Test Warm", kind: .filter, category: .colour,
            source: .forge, systemImage: "wand.and.stars", spec: spec
        )
        let result = await CameraEffectPipeline.apply(effect, intensity: 1, to: image)
        let rgb = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(result.cgImage)))
        XCTAssertGreaterThan(rgb.0, rgb.2, "full warm temperature lifts red over blue")
    }

    func testRendererGrainChangesPixels() async throws {
        let image = solidImage(red: 0.5, green: 0.5, blue: 0.5)
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .grain, value: CameraEffectSpecValue(1)),
        ])
        let effect = CameraEffect(
            id: "test-grain", title: "Test Grain", kind: .filter, category: .mono,
            source: .forge, systemImage: "wand.and.stars", spec: spec
        )
        let result = await CameraEffectPipeline.apply(effect, intensity: 1, to: image)
        XCTAssertEqual(result.size, image.size)
        // Grain is noise, so the average moves a little rather than a lot.
        let before = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(image.cgImage)))
        let after = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(result.cgImage)))
        XCTAssertLessThan(abs(after.0 - before.0), 0.1)
    }

    func testPipelineIntensityZeroReturnsOriginal() async throws {
        let image = solidImage(red: 0.2, green: 0.4, blue: 0.8)
        let effect = CameraEffect.builtInPack().first { $0.filterID == "sepia" } ?? .none
        let result = await CameraEffectPipeline.apply(effect, intensity: 0, to: image)
        let before = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(image.cgImage)))
        let after = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(result.cgImage)))
        XCTAssertEqual(after.0, before.0, accuracy: 0.02)
        XCTAssertEqual(after.1, before.1, accuracy: 0.02)
        XCTAssertEqual(after.2, before.2, accuracy: 0.02)
    }

    func testPipelineSeededGoldenHourRenders() async throws {
        let image = solidImage(red: 0.4, green: 0.5, blue: 0.6)
        let spec = try CameraEffectSDK.decode(Data(CameraEffectSDK.exampleSpecJSON.utf8))
        let effect = CameraEffect(
            id: "golden-hour", title: "Golden Hour", kind: .filter, category: .colour,
            source: .builtIn, systemImage: "wand.and.stars", spec: spec
        )
        let result = await CameraEffectPipeline.apply(effect, intensity: 1, to: image)
        let before = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(image.cgImage)))
        let after = try XCTUnwrap(ModulaImageTint.averageRGB(XCTUnwrap(result.cgImage)))
        XCTAssertGreaterThan(after.0, before.0, "golden hour warms the frame")
        XCTAssertEqual(result.size, image.size)
    }

    // MARK: - Built-in pack invariants

    func testBuiltInPackInvariants() {
        let pack = CameraEffect.builtInPack()
        XCTAssertFalse(pack.isEmpty)
        XCTAssertEqual(Set(pack.map(\.id)).count, pack.count, "effect ids must be unique")
        XCTAssertTrue(pack.contains { $0.isOriginal })
        let filterIDs = Set(StoryFilter.catalog.map(\.id))
        for effect in pack where effect.kind == .filter && !effect.isOriginal {
            XCTAssertTrue(
                (effect.filterID.map { filterIDs.contains($0) } ?? false) || effect.spec != nil,
                "\(effect.id) has neither a known filter id nor a spec"
            )
        }
        for effect in pack where effect.kind == .face {
            XCTAssertTrue(effect.glyph != nil || effect.cameraEffect != nil, "\(effect.id) has no face rendering")
        }
        XCTAssertTrue(CameraEffectSpec.builtInLooks.allSatisfy { CameraEffectSDK.validate($0.spec).isEmpty })
        // The stand-ins mirror the seeded server specs, so offline and
        // online renders match.
        let goldenHour = CameraEffectSpec.builtInLooks.first { $0.name == "Golden Hour" }
        XCTAssertEqual(goldenHour?.spec.steps.map(\.op), [.temperature, .saturation, .vignette, .fade])
    }

    // MARK: - Server envelope decoding (real EffectDto shape)

    private func decodeEnvelope(_ json: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    func testServerEnvelopeDecoding() throws {
        let value = try decodeEnvelope("""
            {"items":[
              {"effectId":"a2370fda-a6db-4ad2-a0bb-9c3e1c449d79","slug":"golden-hour",
               "title":"Golden Hour","description":"Warm late-afternoon light.",
               "category":"colour","kind":"filter",
               "spec":{"version":1,"steps":[
                 {"op":"temperature","value":0.35},
                 {"op":"saturation","value":0.12},
                 {"op":"vignette","value":0.15},
                 {"op":"fade","value":0.05}]},
               "previewAssetUrl":null,"surfaces":["stories","reels","camera"],
               "authorHandle":null,"source":"modula","sourceModuleId":"modula",
               "status":"approved","featured":true,"useCount":0,"favouriteCount":0,
               "favourited":null,"createdAt":"2026-12-04T00:00:00.000Z",
               "updatedAt":"2026-12-04T00:00:00.000Z"},
              {"effectId":"bad-spec","slug":"bad-spec","title":"Bad Spec",
               "description":"x","category":"colour","kind":"filter",
               "spec":{"version":99,"steps":[]},"status":"approved"},
              {"effectId":"withdrawn-one","slug":"withdrawn-one","title":"Withdrawn",
               "description":"x","category":"colour","kind":"filter",
               "spec":{"version":1,"steps":[{"op":"fade","value":0.5}]},
               "status":"withdrawn"},
              {"effectId":"no-title","slug":"no-title",
               "description":"x","category":"colour","kind":"filter",
               "spec":{"version":1,"steps":[{"op":"fade","value":0.5}]},
               "status":"approved"},
              {"effectId":"lut-one","slug":"lut-one","title":"Film LUT",
               "description":"x","category":"vintage","kind":"lut",
               "spec":{"version":1,"steps":[
                 {"op":"lut","assetUrl":"https://example.com/grade.cube","intensity":0.8},
                 {"op":"saturation","value":0.1}]},
               "status":"approved"}
            ]}
            """)
        let items = (value["items"]?.array ?? []).compactMap(GreenfieldEffectsRepository.decodeEffect)
        XCTAssertEqual(items.map(\.id), ["a2370fda-a6db-4ad2-a0bb-9c3e1c449d79", "lut-one"])
        let goldenHour = try XCTUnwrap(items.first)
        XCTAssertEqual(goldenHour.slug, "golden-hour")
        XCTAssertEqual(goldenHour.category, .colour)
        XCTAssertEqual(goldenHour.spec?.steps.count, 4)
        XCTAssertEqual(goldenHour.source, .builtIn)
        XCTAssertTrue(goldenHour.featured)
        XCTAssertTrue(goldenHour.isServerEffect)
        let lut = try XCTUnwrap(items.last)
        XCTAssertEqual(lut.serverKind, "lut")
        XCTAssertEqual(lut.category, .colour, "vintage maps onto colour")
        XCTAssertTrue(lut.spec?.hasAssetSteps ?? false)
        XCTAssertTrue(lut.spec?.hasRenderableSteps ?? false)
    }

    func testServerCategoryMapping() {
        XCTAssertEqual(CameraEffectCategory.fromServer("portrait"), .face)
        XCTAssertEqual(CameraEffectCategory.fromServer("seasonal"), .fun)
        XCTAssertEqual(CameraEffectCategory.fromServer("mood"), .colour)
        XCTAssertEqual(CameraEffectCategory.fromServer("bogus"), .colour)
        XCTAssertEqual(CameraEffectCategory.fromServer(nil), .colour)
    }

    func testAssetOnlySpecHasNoRenderableSteps() {
        let spec = CameraEffectSpec(steps: [
            CameraEffectSpecStep(op: .lut, assetUrl: "https://example.com/grade.cube"),
        ])
        XCTAssertFalse(spec.hasRenderableSteps)
        XCTAssertTrue(spec.hasAssetSteps)
        let effect = CameraEffect(
            id: "lut-only", title: "LUT Only", kind: .filter, category: .colour,
            source: .forge, systemImage: "square.3.layers.3d", spec: spec, serverKind: "lut"
        )
        XCTAssertTrue(effect.showsGlyphTile)
    }

    // MARK: - Store (local repository, no network)

    @MainActor
    func testStoreMergeServerLeadsAndDedupesTitle() async throws {
        let serverGoldenHour = CameraEffect(
            id: "a2370fda-a6db-4ad2-a0bb-9c3e1c449d79",
            title: "Golden Hour", kind: .filter, category: .colour,
            source: .forge, systemImage: "wand.and.stars",
            spec: try CameraEffectSDK.decode(Data(CameraEffectSDK.exampleSpecJSON.utf8)),
            serverID: "a2370fda-a6db-4ad2-a0bb-9c3e1c449d79",
            slug: "golden-hour", serverKind: "filter", featured: true
        )
        let store = CameraEffectStore(repository: FakeServerRepository(serverEffects: [serverGoldenHour]))
        defer {
            UserDefaults.standard.removeObject(forKey: "modula.cameraEffects.favourites.v1")
            UserDefaults.standard.removeObject(forKey: "modula.cameraEffects.recent.v1")
        }
        await store.refresh()
        XCTAssertEqual(store.state, .loaded)
        // The server effect leads (featured first), the built-in
        // stand-in of the same title steps aside, the other local
        // looks stay.
        XCTAssertEqual(store.effects.first?.id, serverGoldenHour.id)
        XCTAssertFalse(store.effects.contains { $0.id == "local-golden-hour" })
        XCTAssertTrue(store.effects.contains { $0.id == "local-midnight" })
        XCTAssertTrue(store.hasServerEffects)
        XCTAssertEqual(store.forgeEffects.map(\.id), [serverGoldenHour.id])
    }

    @MainActor
    func testStoreSearchAndCategory() async throws {
        let store = CameraEffectStore(repository: LocalEffectsRepository())
        defer {
            UserDefaults.standard.removeObject(forKey: "modula.cameraEffects.favourites.v1")
            UserDefaults.standard.removeObject(forKey: "modula.cameraEffects.recent.v1")
        }
        await store.refresh()
        XCTAssertEqual(store.state, .loaded)
        XCTAssertFalse(store.effects.isEmpty)

        store.searchText = "frost"
        XCTAssertEqual(store.visibleEffects.map(\.id), ["local-frost"])

        store.searchText = ""
        store.selectedCategory = .mono
        XCTAssertFalse(store.visibleEffects.isEmpty)
        XCTAssertTrue(store.visibleEffects.allSatisfy { $0.category == .mono })

        store.selectedCategory = nil
        let first = try XCTUnwrap(store.effects.first { $0.id == "local-frost" })
        store.toggleFavourite(first)
        XCTAssertTrue(store.isFavourite(first))
        store.recordUse(first)
        XCTAssertEqual(store.recentEffects.first?.id, "local-frost")
    }
}

/// A repository that returns a fixed server list, for merge tests.
private struct FakeServerRepository: EffectsRepository {
    var serverEffects: [CameraEffect]

    func listEffects(cursor: String?) async throws -> EffectListPage {
        EffectListPage(items: serverEffects, nextCursor: nil)
    }

    func effect(id: String) async throws -> CameraEffect? {
        serverEffects.first { $0.id == id }
    }

    func listFavouriteIDs() async throws -> [String] { [] }

    func setFavourite(id: String, favourite: Bool) async throws {}

    func recordUse(id: String) async {}
}
