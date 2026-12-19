import AVFoundation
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
        let badVersion = CameraEffectSpec(version: 3, steps: [
            CameraEffectSpecStep(op: .fade, value: CameraEffectSpecValue(0.5)),
        ])
        XCTAssertTrue(CameraEffectSDK.validate(badVersion).contains { $0.field == "version" })
        let noSteps = CameraEffectSpec(steps: [])
        XCTAssertTrue(CameraEffectSDK.validate(noSteps).contains { $0.field == "steps" })
    }

    // MARK: - Stage 2 (spec v2: tracking, capabilities, GLB bytes)

    func testSDKStage2ExampleSpecIsValid() throws {
        let spec = try CameraEffectSDK.decode(Data(CameraEffectSDK.exampleSpecV2JSON.utf8))
        XCTAssertEqual(spec.version, 2)
        XCTAssertEqual(spec.capabilities, [.face])
        XCTAssertTrue(spec.hasAnchors)
        XCTAssertTrue(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKStage2WorldSpecIsValid() throws {
        let json = """
            {"version":2,"steps":[],"tracking":{
              "world":{"planes":["horizontal"],"occlusion":"depth-if-available"},
              "anchors":[{"id":"plant","attach":"world","model":"https://example.com/plant.glb","sizeBytes":2000000}]}}
            """
        let spec = try CameraEffectSDK.decode(Data(json.utf8))
        XCTAssertEqual(spec.capabilities, [.world])
        XCTAssertTrue(spec.hasAnchors)
        XCTAssertTrue(CameraEffectSDK.validate(spec).isEmpty)
    }

    func testSDKStage2RejectsAnchorsWithSegmentation() {
        // Anchors run in the AR session and segmentation runs in the
        // frame pipeline the session replaces, so the combination
        // would be half-applied: it is invalid, for world and face
        // anchors alike.
        let worldJSON = """
            {"version":2,"steps":[],"tracking":{
              "world":{"planes":["horizontal"],"occlusion":"depth-if-available"},
              "anchors":[{"id":"plant","attach":"world","model":"https://example.com/plant.glb","sizeBytes":2000000}],
              "segmentation":{"background":"replace","assetUrl":"https://example.com/beach.png","assetSizeBytes":900000}}}
            """
        XCTAssertThrowsError(try CameraEffectSDK.decode(Data(worldJSON.utf8)))
        let faceSpec = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "hat", attach: .face, model: "https://example.com/hat.glb", sizeBytes: 10, scale: nil)],
            segmentation: CameraEffectTracking.Segmentation(background: .blur, assetUrl: nil, assetSizeBytes: nil)
        ))
        XCTAssertTrue(CameraEffectSDK.validate(faceSpec).contains { $0.field == "tracking.segmentation" })
    }

    func testSDKStage2RejectsTriggerOnWorldAnchor() {
        // Triggers are evaluated only from face-anchor updates, so a
        // trigger on a world anchor could never fire.
        let worldTrigger = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "plant", attach: .world, model: "https://example.com/plant.glb", sizeBytes: 10, scale: nil)],
            triggers: [CameraEffectTrackingTrigger(id: "pop", blendshape: .mouthOpen, threshold: 0.5, anchorId: "plant", mode: .show)]
        ))
        XCTAssertTrue(CameraEffectSDK.validate(worldTrigger).contains { $0.field.contains("anchorId") })
        // The same trigger on a face anchor is the valid shape (the
        // Stage 2 example spec above exercises it end to end).
        let faceTrigger = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "hat", attach: .face, model: "https://example.com/hat.glb", sizeBytes: 10, scale: nil)],
            triggers: [CameraEffectTrackingTrigger(id: "pop", blendshape: .mouthOpen, threshold: 0.5, anchorId: "hat", mode: .show)]
        ))
        XCTAssertTrue(CameraEffectSDK.validate(faceTrigger).isEmpty)
    }

    func testSDKStage2SegmentationOnlySpecNeedsNoSteps() throws {
        let json = "{\"version\":2,\"steps\":[],\"tracking\":{\"segmentation\":{\"background\":\"blur\"}}}"
        let spec = try CameraEffectSDK.decode(Data(json.utf8))
        XCTAssertEqual(spec.capabilities, [.segmentation])
        XCTAssertFalse(spec.hasAnchors)
    }

    func testSDKRejectsTrackingOnVersion1() {
        let json = "{\"version\":1,\"steps\":[{\"op\":\"fade\",\"value\":0.1}],\"tracking\":{\"segmentation\":{\"background\":\"blur\"}}}"
        XCTAssertThrowsError(try CameraEffectSDK.decode(Data(json.utf8)))
    }

    func testSDKStage2RejectsOversizedAndNonGlbModels() {
        let oversized = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "big", attach: .face, model: "https://example.com/big.glb", sizeBytes: CameraEffectSDK.maxModelBytes + 1, scale: nil)]
        ))
        XCTAssertFalse(CameraEffectSDK.validate(oversized).isEmpty)
        let wrongKind = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "mesh", attach: .world, model: "https://example.com/mesh.gltf", sizeBytes: 10, scale: nil)]
        ))
        XCTAssertFalse(CameraEffectSDK.validate(wrongKind).isEmpty)
        let insecure = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "mesh", attach: .world, model: "http://example.com/mesh.glb", sizeBytes: 10, scale: nil)]
        ))
        XCTAssertFalse(CameraEffectSDK.validate(insecure).isEmpty)
    }

    func testSDKStage2RejectsDanglingTriggerAndOverCapTotal() {
        let dangling = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(
            anchors: [CameraEffectTrackingAnchor(id: "hat", attach: .face, model: "https://example.com/hat.glb", sizeBytes: 10, scale: nil)],
            triggers: [CameraEffectTrackingTrigger(id: "pop", blendshape: .mouthOpen, threshold: 0.5, anchorId: "missing", mode: .toggle)]
        ))
        XCTAssertTrue(CameraEffectSDK.validate(dangling).contains { $0.field.contains("anchorId") })
        let four = (1...4).map { index in
            CameraEffectTrackingAnchor(id: "prop-\(index)", attach: .world, model: "https://example.com/p\(index).glb", sizeBytes: CameraEffectSDK.maxModelBytes, scale: nil)
        }
        let overCap = CameraEffectSpec(version: 2, steps: [], tracking: CameraEffectTracking(anchors: four))
        XCTAssertFalse(CameraEffectSDK.validate(overCap).isEmpty)
    }

    /// Build a minimal self-contained GLB in memory (header + JSON
    /// chunk), the Swift mirror of the server test fixture.
    private func glbData(json: String) -> Data {
        let jsonBytes = [UInt8](json.utf8)
        let padded = (jsonBytes.count + 3) / 4 * 4
        var bytes = [UInt8](repeating: 0x20, count: 20 + padded)
        bytes.replaceSubrange(0..<4, with: [0x67, 0x6C, 0x54, 0x46])
        func putU32(_ value: UInt32, at offset: Int) {
            bytes[offset] = UInt8(value & 0xFF)
            bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
            bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
            bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
        }
        putU32(2, at: 4)
        putU32(UInt32(bytes.count), at: 8)
        putU32(UInt32(padded), at: 12)
        bytes.replaceSubrange(16..<20, with: [0x4A, 0x53, 0x4F, 0x4E])
        bytes.replaceSubrange(20..<(20 + jsonBytes.count), with: jsonBytes)
        return Data(bytes)
    }

    func testGlbValidationAcceptsSelfContainedModel() {
        let data = glbData(json: "{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":12}]}")
        XCTAssertTrue(CameraEffectSDK.validateGlbData(data).isEmpty)
    }

    func testGlbValidationRejectsExternalAndEmbeddedReferences() {
        let external = glbData(json: "{\"asset\":{\"version\":\"2.0\"},\"images\":[{\"uri\":\"https://example.com/t.png\"}]}")
        XCTAssertFalse(CameraEffectSDK.validateGlbData(external).isEmpty)
        let embedded = glbData(json: "{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":12,\"uri\":\"data:application/octet-stream;base64,AAAA\"}]}")
        XCTAssertFalse(CameraEffectSDK.validateGlbData(embedded).isEmpty)
        let scripted = glbData(json: "{\"asset\":{\"version\":\"2.0\"},\"extras\":{\"x\":\"<script>alert(1)</script>\"}}")
        XCTAssertFalse(CameraEffectSDK.validateGlbData(scripted).isEmpty)
        XCTAssertFalse(CameraEffectSDK.validateGlbData(Data("not a model at all".utf8)).isEmpty)
    }

    func testCapabilityGatingMatchesDevice() throws {
        // Segmentation runs everywhere the built-in Portrait mode
        // does; face/world follow the ARKit hardware checks.
        let segmentation = try CameraEffectSDK.decode(Data("{\"version\":2,\"steps\":[],\"tracking\":{\"segmentation\":{\"background\":\"blur\"}}}".utf8))
        let segEffect = CameraEffect(
            id: "seg", title: "Seg", kind: .filter, category: .colour,
            source: .forge, systemImage: "wand.and.stars", spec: segmentation
        )
        XCTAssertTrue(CameraDeviceCapabilities.canRun(segEffect))
        let face = try CameraEffectSDK.decode(Data(CameraEffectSDK.exampleSpecV2JSON.utf8))
        let faceEffect = CameraEffect(
            id: "face", title: "Face", kind: .filter, category: .fun,
            source: .forge, systemImage: "wand.and.stars", spec: face
        )
        XCTAssertEqual(CameraDeviceCapabilities.canRun(faceEffect), CameraDeviceCapabilities.supports(.face))
        XCTAssertTrue(faceEffect.usesARSession)
        XCTAssertFalse(segEffect.usesARSession)
        // A v1 effect never requires capabilities.
        XCTAssertTrue(CameraDeviceCapabilities.canRun(.none))
    }

    func testServerEnvelopeDecodingStage2() throws {
        let value = try decodeEnvelope("""
            {"items":[
              {"effectId":"ar-1","slug":"ar-glasses","title":"AR Glasses",
               "description":"x","category":"fun","kind":"filter",
               "spec":{"version":2,"steps":[],"tracking":{
                 "anchors":[{"id":"glasses","attach":"face","model":"https://example.com/g.glb","sizeBytes":1200000}]}},
               "specVersion":2,"capabilities":["face"],
               "previewAssetUrl":null,"surfaces":["camera"],
               "authorHandle":"builder","source":"forge","sourceModuleId":"digital.modula.x",
               "status":"approved","featured":false,"useCount":0,"favouriteCount":0,
               "favourited":null,"createdAt":"2026-12-08T00:00:00.000Z",
               "updatedAt":"2026-12-08T00:00:00.000Z"}
            ]}
            """)
        let items = (value["items"]?.array ?? []).compactMap(GreenfieldEffectsRepository.decodeEffect)
        XCTAssertEqual(items.count, 1)
        let effect = try XCTUnwrap(items.first)
        XCTAssertEqual(effect.specVersion, 2)
        XCTAssertEqual(effect.serverCapabilities, [.face])
        XCTAssertEqual(effect.requiredCapabilities, [.face])
        XCTAssertTrue(effect.usesARSession)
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

/// CM7: pure camera motion, target, permission and preview decisions.
/// No camera, prompt or phone — device behaviour still owes phone QA.
final class StoryCameraPolicyTests: XCTestCase {
    func testReducedMotionHasNoDecorativeAnimationOrTravel() {
        for policy in [
            ModulaMotionPolicy(systemReduceMotion: true, extraMotionReduction: false),
            ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: true),
        ] {
            XCTAssertTrue(policy.isReduced)
            XCTAssertNil(policy.animation(.snappy))
            XCTAssertFalse(policy.allowsDecorativeMotion)
        }
        let full = ModulaMotionPolicy(systemReduceMotion: false, extraMotionReduction: false)
        XCTAssertFalse(full.isReduced)
        XCTAssertNotNil(full.animation(.snappy))
    }

    func testCameraControlsMeetTheMinimumTarget() {
        XCTAssertGreaterThanOrEqual(StoryCameraLayout.minimumControl, 44)
    }

    func testMicrophoneTruthOnlyOnceKnown() {
        XCTAssertFalse(StoryCameraAudioTruth.recordsWithoutSound(status: .notDetermined, inputAdded: false))
        XCTAssertFalse(StoryCameraAudioTruth.recordsWithoutSound(status: .authorized, inputAdded: true))
        XCTAssertTrue(StoryCameraAudioTruth.recordsWithoutSound(status: .denied, inputAdded: false))
        XCTAssertTrue(StoryCameraAudioTruth.recordsWithoutSound(status: .restricted, inputAdded: false))
        // Authorised but the input could not be added is still silent.
        XCTAssertTrue(StoryCameraAudioTruth.recordsWithoutSound(status: .authorized, inputAdded: false))
        XCTAssertTrue(StoryCameraAudioTruth.withoutSoundMessage.contains("without sound"))
    }

    func testRecordActionOnlyForPhotoHoldToRecord() {
        XCTAssertTrue(StoryCameraRecordAction.isAvailable(mode: .photo, canVideo: true, isRecording: false, isReady: true, countingDown: false))
        for mode in [StoryCaptureMode.video, .handsFree, .boomerang, .ar, .text, .layout] {
            XCTAssertFalse(StoryCameraRecordAction.isAvailable(mode: mode, canVideo: true, isRecording: false, isReady: true, countingDown: false), mode.rawValue)
        }
        XCTAssertFalse(StoryCameraRecordAction.isAvailable(mode: .photo, canVideo: false, isRecording: false, isReady: true, countingDown: false))
        XCTAssertFalse(StoryCameraRecordAction.isAvailable(mode: .photo, canVideo: true, isRecording: true, isReady: true, countingDown: false))
        XCTAssertFalse(StoryCameraRecordAction.isAvailable(mode: .photo, canVideo: true, isRecording: false, isReady: false, countingDown: false))
        XCTAssertFalse(StoryCameraRecordAction.isAvailable(mode: .photo, canVideo: true, isRecording: false, isReady: true, countingDown: true))
    }

    func testLoopingPreviewStartsPausedUnderReduceMotion() {
        XCTAssertFalse(StoryLoopingPreviewPolicy.isPlaying(reduceMotion: true, userChoice: nil))
        XCTAssertTrue(StoryLoopingPreviewPolicy.isPlaying(reduceMotion: false, userChoice: nil))
        // The person's explicit choice wins either way.
        XCTAssertTrue(StoryLoopingPreviewPolicy.isPlaying(reduceMotion: true, userChoice: true))
        XCTAssertFalse(StoryLoopingPreviewPolicy.isPlaying(reduceMotion: false, userChoice: false))
    }

    // MARK: Tap to focus conversion
    //
    // The preview is the sample-buffer frame drawn aspect-fill, so
    // these pin the whole conversion the missing preview layer
    // would have done: the crop, the 90-degree connection
    // rotation into the landscape sensor image AVFoundation
    // expects, and the front camera's selfie mirror. Getting any
    // axis backwards crashes nothing and logs nothing; the tap
    // just focuses the wrong corner, which is why the corners
    // are spelled out.

    private func assertPoint(_ point: CGPoint?, _ x: CGFloat, _ y: CGFloat,
                             file: StaticString = #filePath, line: UInt = #line) {
        guard let point else {
            XCTFail("expected a device point", file: file, line: line)
            return
        }
        XCTAssertEqual(point.x, x, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: 0.0001, file: file, line: line)
    }

    func testFocusPointUncroppedBackAndFront() {
        // Preview and frame the same shape: no crop, so the frame
        // point is the tap itself. Tap left-of-centre, low down:
        // frame (0.2, 0.8).
        let preview = CGSize(width: 50, height: 100)
        let frame = CGSize(width: 1080, height: 2160)
        let tap = CGPoint(x: 10, y: 80)
        // Back, 90-degree connection: sensor (y, 1 - x).
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: tap, previewSize: preview, frameSize: frame, position: .back),
                    0.8, 0.8)
        // Front is mirrored before it is shown, so the same finger
        // is the sensor point (y, x). The two must differ: a
        // conversion that forgets the mirror focuses the front
        // camera on the opposite side of the face.
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: tap, previewSize: preview, frameSize: frame, position: .front),
                    0.8, 0.2)
        // Centre is centre on every lens.
        for position in [AVCaptureDevice.Position.back, .front] {
            assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: 25, y: 50), previewSize: preview, frameSize: frame, position: position),
                        0.5, 0.5)
        }
    }

    func testFocusPointUndoesTheAspectFillCrop() {
        // A 1:2 frame covering a square preview overflows top and
        // bottom: only the middle half of the frame height is
        // visible, so the top edge of the screen is a quarter of
        // the way down the frame, never the cropped-away 0.
        let preview = CGSize(width: 100, height: 100)
        let frame = CGSize(width: 50, height: 100)
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: 0, y: 0), previewSize: preview, frameSize: frame, position: .back),
                    0.25, 1)
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: 100, y: 100), previewSize: preview, frameSize: frame, position: .back),
                    0.75, 0)
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: 0, y: 0), previewSize: preview, frameSize: frame, position: .front),
                    0.25, 0)

        // The real shapes: a 1080x1920 frame aspect-filled into a
        // 393x852 phone preview is scaled by height, so the sides
        // are cropped and the left edge of the screen sits inside
        // the frame rather than on its edge.
        let phone = StoryCameraFocusPoint.devicePoint(
            tap: CGPoint(x: 0, y: 426), previewSize: CGSize(width: 393, height: 852),
            frameSize: CGSize(width: 1080, height: 1920), position: .back)
        guard let phone else { return XCTFail("expected a device point") }
        XCTAssertEqual(phone.x, 0.5, accuracy: 0.0001)
        // Sensor y is 1 - frame x; the visible left edge is about
        // 9% into the frame, so this is about 0.91, not 1.
        XCTAssertEqual(phone.y, 0.9101, accuracy: 0.001)
    }

    func testFocusPointClampsAndRejectsEmptyGeometry() {
        let preview = CGSize(width: 50, height: 100)
        let frame = CGSize(width: 1080, height: 2160)
        // A tap reported a hair outside the preview still lands on
        // the edge of the picture, inside the 0...1 the device
        // accepts, instead of throwing on the device.
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: -8, y: 140), previewSize: preview, frameSize: frame, position: .back),
                    1, 1)
        XCTAssertNil(StoryCameraFocusPoint.devicePoint(tap: .zero, previewSize: .zero, frameSize: frame, position: .back))
        XCTAssertNil(StoryCameraFocusPoint.devicePoint(tap: .zero, previewSize: preview, frameSize: .zero, position: .back))
        XCTAssertNil(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: CGFloat.nan, y: 0), previewSize: preview, frameSize: frame, position: .back))
    }

    func testFocusPointUnrotatedLandscapeFrame() {
        // If a connection ever refused the 90-degree rotation the
        // frame arrives landscape, already the sensor image: the
        // back camera maps straight through and the front only
        // un-mirrors.
        let preview = CGSize(width: 100, height: 50)
        let frame = CGSize(width: 1920, height: 960)
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: 20, y: 40), previewSize: preview, frameSize: frame, position: .back),
                    0.2, 0.8)
        assertPoint(StoryCameraFocusPoint.devicePoint(tap: CGPoint(x: 20, y: 40), previewSize: preview, frameSize: frame, position: .front),
                    0.8, 0.8)
    }

    // MARK: - Camera truth (2026-12-17 video pass)

    func testModeRailCentresTheSelectionAtRest() {
        // Every label rests whole in its own bay, and the
        // selected label's centre is the bar's centre, for
        // every position in the row — the highlight names the
        // selection, so the two must agree at rest.
        let slot = StoryCameraModeRail.slotWidth
        for index in 0..<5 {
            let offset = StoryCameraModeRail.restingOffset(selectedIndex: index, viewportWidth: 393)
            XCTAssertEqual(offset + CGFloat(index) * slot + slot / 2, 393 / 2, accuracy: 0.001)
            XCTAssertEqual(StoryCameraModeRail.highlightedIndex(offset: offset, count: 5, viewportWidth: 393), index)
        }
        // Full words, always.
        XCTAssertEqual(StoryCaptureMode.boomerang.rawValue, "Boomerang")
        XCTAssertEqual(StoryCaptureMode.handsFree.rawValue, "Hands-free")
    }

    func testModeRailDragFollowsResistsAndSnaps() {
        // Free travel while there is a mode that way.
        XCTAssertEqual(StoryCameraModeRail.dragOffset(translation: -50, selectedIndex: 1, count: 3), -50)
        // Resistance past either end, so the row never promises
        // a mode that is not there.
        XCTAssertEqual(StoryCameraModeRail.dragOffset(translation: 80, selectedIndex: 0, count: 3), 20)
        XCTAssertEqual(StoryCameraModeRail.dragOffset(translation: -80, selectedIndex: 2, count: 3), -20)
        // A release lands on the label nearest the centre...
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: -20, predicted: -20, selectedIndex: 0, count: 5), 0)
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: -60, predicted: -60, selectedIndex: 0, count: 5), 1)
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: -200, predicted: -200, selectedIndex: 0, count: 5), 2)
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: 60, predicted: 60, selectedIndex: 2, count: 5), 1)
        // ...a flick carries further than the finger travelled...
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: -16, predicted: -200, selectedIndex: 0, count: 5), 2)
        // ...and nothing ever wraps or leaves the row.
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: -900, predicted: -900, selectedIndex: 0, count: 5), 4)
        XCTAssertEqual(StoryCameraModeRail.targetIndex(translation: 900, predicted: 900, selectedIndex: 4, count: 5), 0)
        // Mid-drag, the centre names the label sliding under it.
        let midDrag = StoryCameraModeRail.restingOffset(selectedIndex: 1, viewportWidth: 393) - 60
        XCTAssertEqual(StoryCameraModeRail.highlightedIndex(offset: midDrag, count: 5, viewportWidth: 393), 2)
    }

    func testModeRailOnlyFadesWhenItCanSlide() {
        // Five modes at a bay each overflow a phone-width bar:
        // the ends fade so the slide is discoverable.
        XCTAssertTrue(StoryCameraModeRail.fadesEdges(count: 5, viewportWidth: 373))
        // Two modes fit whole: nothing to hint at.
        XCTAssertFalse(StoryCameraModeRail.fadesEdges(count: 2, viewportWidth: 373))
    }

    // MARK: Focus lock and the sun drag

    func testFocusLockNamesOnlyWhatLocked() {
        XCTAssertEqual(StoryCameraFocusLock.label(focus: true, exposure: true), "AE/AF LOCKED")
        XCTAssertEqual(StoryCameraFocusLock.label(focus: true, exposure: false), "AF LOCKED")
        XCTAssertEqual(StoryCameraFocusLock.label(focus: false, exposure: true), "AE LOCKED")
        XCTAssertNil(StoryCameraFocusLock.label(focus: false, exposure: false))
    }

    func testExposureDragBrightensUpwardAndClampsToTheLens() {
        let range: ClosedRange<Float> = -2...2
        // Up is brighter, down is darker, from where the drag began.
        XCTAssertEqual(StoryCameraExposureDrag.bias(start: 0, translationY: -70, range: range), 1, accuracy: 0.001)
        XCTAssertEqual(StoryCameraExposureDrag.bias(start: 0, translationY: 70, range: range), -1, accuracy: 0.001)
        XCTAssertEqual(StoryCameraExposureDrag.bias(start: 0.5, translationY: -70, range: range), 1.5, accuracy: 0.001)
        // The full travel is two stops; the lens's own range is the wall.
        XCTAssertEqual(StoryCameraExposureDrag.bias(start: 0, translationY: -700, range: range), 2, accuracy: 0.001)
        XCTAssertEqual(StoryCameraExposureDrag.bias(start: 0, translationY: -700, range: -0.8...0.8), 0.8, accuracy: 0.001)
        // Only a slide that begins on the reticle's patch is the sun's;
        // the same slide anywhere else stays the trays' swipe.
        XCTAssertTrue(StoryCameraExposureDrag.claims(start: CGPoint(x: 120, y: 300), reticle: CGPoint(x: 100, y: 320)))
        XCTAssertFalse(StoryCameraExposureDrag.claims(start: CGPoint(x: 300, y: 300), reticle: CGPoint(x: 100, y: 320)))
        XCTAssertFalse(StoryCameraExposureDrag.claims(start: CGPoint(x: 100, y: 600), reticle: CGPoint(x: 100, y: 320)))
        // The readout names a dialled bias and rests at zero.
        XCTAssertEqual(StoryCameraExposureDrag.label(bias: 0.7), "+0.7")
        XCTAssertEqual(StoryCameraExposureDrag.label(bias: -1.2), "-1.2")
        XCTAssertNil(StoryCameraExposureDrag.label(bias: 0))
    }

    func testFiltersAndEffectsOnlyWhereCaptureCarriesThem() {
        XCTAssertTrue(StoryCameraAvailability.offersFiltersAndEffects(mode: .photo))
        for mode in [StoryCaptureMode.video, .boomerang, .handsFree, .ar, .text, .layout] {
            XCTAssertFalse(StoryCameraAvailability.offersFiltersAndEffects(mode: mode), "\(mode)")
        }
        XCTAssertFalse(StoryCameraAvailability.captureReady(mode: .photo, isReady: true, hasFrame: false, usesAREffect: false))
        XCTAssertFalse(StoryCameraAvailability.captureReady(mode: .photo, isReady: false, hasFrame: true, usesAREffect: false))
        XCTAssertTrue(StoryCameraAvailability.captureReady(mode: .photo, isReady: true, hasFrame: true, usesAREffect: false))
    }

    func testFaceEffectSaysWhenNoFaceIsInFrame() {
        XCTAssertNotNil(StoryCameraAvailability.faceHint(effect: .glasses, faceCount: 0))
        XCTAssertNil(StoryCameraAvailability.faceHint(effect: .glasses, faceCount: 1))
        XCTAssertNil(StoryCameraAvailability.faceHint(effect: .portrait, faceCount: 0))
        XCTAssertNil(StoryCameraAvailability.faceHint(effect: .none, faceCount: 0))
        // A Forge face glyph leaves the built-in effect at none and
        // still gets the hint, under its own title.
        let forge = StoryCameraAvailability.faceHint(effect: .none, faceCount: 0,
                                                     forgeFaceTitle: "Crown")
        XCTAssertTrue(forge?.contains("Crown") ?? false)
        XCTAssertNil(StoryCameraAvailability.faceHint(effect: .none, faceCount: 1,
                                                       forgeFaceTitle: "Crown"))
        XCTAssertNil(StoryCameraAvailability.faceHint(effect: .none, faceCount: 0,
                                                       forgeFaceTitle: "  "))
    }

    /// Refused, unavailable or still starting: no capture chrome,
    /// but never a trap — Create and Layout stay reachable beside
    /// the always-present library, inside what the stage allowed.
    func testBlockedCameraKeepsTheNonCameraRoutes() {
        func chrome(denied: Bool = false, unavailable: Bool = false, hasFrame: Bool = false,
                    mode: StoryCaptureMode = .photo, ar: Bool = false,
                    allowed: [StoryCaptureMode]? = nil) -> StoryCameraChrome {
            StoryCameraAvailability.chrome(mode: mode, denied: denied, unavailable: unavailable,
                                           hasFrame: hasFrame, usesAREffect: ar,
                                           allowedModes: allowed)
        }
        XCTAssertEqual(chrome(denied: true), .blocked(nonCameraModes: [.text, .layout]))
        XCTAssertEqual(chrome(unavailable: true), .blocked(nonCameraModes: [.text, .layout]))
        // Still starting: no shutter is offered, the routes are.
        XCTAssertEqual(chrome(), .blocked(nonCameraModes: [.text, .layout]))
        XCTAssertFalse(StoryCameraAvailability.captureReady(
            mode: .photo, isReady: true, hasFrame: false, usesAREffect: false))
        // A real frame brings the whole live chrome back.
        XCTAssertEqual(chrome(hasFrame: true), .live)
        // A restricted stage (the post composer) invents no modes;
        // the library button is drawn regardless of this list.
        XCTAssertEqual(chrome(denied: true, allowed: [.photo, .video]),
                       .blocked(nonCameraModes: []))
        XCTAssertEqual(chrome(denied: true, allowed: [.photo, .text]),
                       .blocked(nonCameraModes: [.text]))
        // The AR sessions own their camera, exactly as before.
        XCTAssertEqual(chrome(denied: true, mode: .ar), .live)
        XCTAssertEqual(chrome(denied: true, ar: true), .live)
    }

    func testOnlyRenderableEffectsAreOffered() {
        XCTAssertTrue(CameraEffect.builtInPack().allSatisfy { $0.rendersInCamera })
        let lutOnly = CameraEffect(
            id: "lut-only-2", title: "LUT", kind: .filter, category: .colour, source: .forge,
            systemImage: "wand.and.stars",
            spec: CameraEffectSpec(steps: [CameraEffectSpecStep(op: .lut, assetUrl: "https://example.com/g.cube")]))
        XCTAssertFalse(lutOnly.rendersInCamera)
        XCTAssertFalse(CameraDeviceCapabilities.canRun(lutOnly))
        let mixed = CameraEffect(
            id: "mixed", title: "Mixed", kind: .filter, category: .colour, source: .forge,
            systemImage: "wand.and.stars",
            spec: CameraEffectSpec(steps: [
                CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(0.2)),
                CameraEffectSpecStep(op: .overlay, assetUrl: "https://example.com/d.png"),
            ]))
        XCTAssertFalse(mixed.rendersInCamera, "a declared overlay with no renderer is still a promise not kept")
        let empty = CameraEffect(
            id: "empty", title: "Empty", kind: .filter, category: .colour, source: .forge,
            systemImage: "wand.and.stars", spec: CameraEffectSpec(steps: []))
        XCTAssertFalse(empty.rendersInCamera)
    }

    func testEmptyLayoutCannotShare() {
        XCTAssertTrue(StoryLayoutSharePolicy.isEmptyLayout(hasLayout: true, imageCount: 0))
        XCTAssertFalse(StoryLayoutSharePolicy.canShare(hasLayout: true, imageCount: 0, hasPrepared: true))
        XCTAssertTrue(StoryLayoutSharePolicy.canShare(hasLayout: true, imageCount: 1, hasPrepared: true))
        XCTAssertFalse(StoryLayoutSharePolicy.canShare(hasLayout: true, imageCount: 1, hasPrepared: false))
        XCTAssertTrue(StoryLayoutSharePolicy.canShare(hasLayout: false, imageCount: 0, hasPrepared: true))
    }

    func testLibrarySingleSelectReplacesItsPick() {
        XCTAssertEqual(ModulaPhotoPickerRules.toggled(selection: [], id: "a", maxSelection: 1), ["a"])
        XCTAssertEqual(ModulaPhotoPickerRules.toggled(selection: ["a"], id: "b", maxSelection: 1), ["b"])
        XCTAssertEqual(ModulaPhotoPickerRules.toggled(selection: ["a"], id: "a", maxSelection: 1), [])
        XCTAssertEqual(ModulaPhotoPickerRules.toggled(selection: ["a"], id: "b", maxSelection: 2), ["a", "b"])
        XCTAssertNil(ModulaPhotoPickerRules.toggled(selection: ["a", "b"], id: "c", maxSelection: 2))
    }

    // MARK: - Liquid Glass camera gestures (2026-12-17 QA slice D)

    /// The carousel steps between capture modes only: Create and
    /// Layout are routes in the side dock, so a swipe can never
    /// eject somebody out of the camera, and a restricted stage
    /// invents no modes.
    func testCarouselHoldsCaptureModesOnly() {
        XCTAssertEqual(StoryCameraModeCarousel.captureModes(from: StoryCaptureMode.allCases),
                       [.photo, .video, .boomerang, .handsFree, .ar])
        XCTAssertEqual(StoryCameraModeCarousel.captureModes(from: [.photo, .video]),
                       [.photo, .video])
        XCTAssertEqual(StoryCameraModeCarousel.captureModes(from: [.photo]), [.photo])
        XCTAssertEqual(StoryCameraModeCarousel.captureModes(from: []), [])
        // Every mode the carousel can draw carries its own glyph.
        for mode in StoryCaptureMode.allCases {
            XCTAssertFalse(mode.systemImage.isEmpty, mode.rawValue)
        }
    }

    func testCarouselStepsOnceAndNeverWraps() {
        let modes: [StoryCaptureMode] = [.photo, .video, .boomerang, .handsFree, .ar]
        XCTAssertEqual(StoryCameraModeCarousel.stepped(modes, from: .photo, by: 1), .video)
        XCTAssertEqual(StoryCameraModeCarousel.stepped(modes, from: .boomerang, by: -1), .video)
        // A big flick is still one mode, never a jump across the bar.
        XCTAssertEqual(StoryCameraModeCarousel.stepped(modes, from: .photo, by: 4), .video)
        XCTAssertNil(StoryCameraModeCarousel.stepped(modes, from: .photo, by: -1))
        XCTAssertNil(StoryCameraModeCarousel.stepped(modes, from: .ar, by: 1))
        XCTAssertNil(StoryCameraModeCarousel.stepped(modes, from: .video, by: 0))
        XCTAssertNil(StoryCameraModeCarousel.stepped(modes, from: .text, by: 1))
    }

    /// The rail's drag has its own test above; what remains
    /// here is the preview swipe's single step, pinned by
    /// testCarouselStepsOnceAndNeverWraps and
    /// testPreviewSwipeMeansOneThingPerMode.

    /// One travelling finger, one meaning: filters where the
    /// photo carries them, modes where a filter would be a lie
    /// over a raw recording, trays vertically — and nothing at
    /// all while recording, pinching or mode-locked.
    func testPreviewSwipeMeansOneThingPerMode() {
        func action(_ translation: CGSize, mode: StoryCaptureMode = .photo,
                    recording: Bool = false, locked: Bool = false,
                    pinching: Bool = false) -> StoryCameraSwipeAction? {
            StoryCameraSwipePolicy.action(translation: translation, mode: mode,
                                          isRecording: recording, modeLocked: locked,
                                          pinching: pinching)
        }
        XCTAssertEqual(action(CGSize(width: -80, height: 6)), .filter(step: 1))
        XCTAssertEqual(action(CGSize(width: 80, height: 6)), .filter(step: -1))
        XCTAssertEqual(action(CGSize(width: -80, height: 6), mode: .video), .mode(step: 1))
        XCTAssertEqual(action(CGSize(width: 80, height: 6), mode: .boomerang), .mode(step: -1))
        XCTAssertEqual(action(CGSize(width: -80, height: 6), mode: .handsFree), .mode(step: 1))
        XCTAssertEqual(action(CGSize(width: 4, height: -90)), .showFilters)
        XCTAssertEqual(action(CGSize(width: 4, height: 90)), .hideTrays)

        // The AR session owns its taps; the routes are not modes.
        for mode in [StoryCaptureMode.ar, .text, .layout] {
            XCTAssertNil(action(CGSize(width: -80, height: 0), mode: mode), mode.rawValue)
        }
        // No tray is promised in a recording mode.
        XCTAssertNil(action(CGSize(width: 0, height: -90), mode: .video))
        // Recording owns the camera, including a photo hold: the
        // preview filter must never change over a raw file.
        XCTAssertNil(action(CGSize(width: -80, height: 0), recording: true))
        XCTAssertNil(action(CGSize(width: -80, height: 0), mode: .video, recording: true))
        // A pinch's travelling finger is not a swipe.
        XCTAssertNil(action(CGSize(width: -80, height: 0), pinching: true))
        // A countdown or recorded clips lock the mode, not the filter.
        XCTAssertNil(action(CGSize(width: -80, height: 0), mode: .video, locked: true))
        XCTAssertEqual(action(CGSize(width: -80, height: 0), locked: true), .filter(step: 1))
        // A tap's wobble and a diagonal are neither gesture, so
        // tap to focus keeps its still finger.
        XCTAssertNil(action(CGSize(width: -20, height: 4)))
        XCTAssertNil(action(CGSize(width: -60, height: 55)))
        XCTAssertNil(action(CGSize(width: 4, height: -30)))
    }

    func testFilterSwipeClampsAtTheCatalogueEnds() {
        let ids = ["none", "vivid", "warm"]
        XCTAssertEqual(StoryCameraSwipePolicy.steppedID(ids, from: "none", by: 1), "vivid")
        XCTAssertEqual(StoryCameraSwipePolicy.steppedID(ids, from: "warm", by: -1), "vivid")
        XCTAssertNil(StoryCameraSwipePolicy.steppedID(ids, from: "none", by: -1))
        XCTAssertNil(StoryCameraSwipePolicy.steppedID(ids, from: "warm", by: 1))
        XCTAssertNil(StoryCameraSwipePolicy.steppedID(ids, from: "a-forge-look", by: 1))
    }

    /// The visible stops come from the live lens, so no button
    /// promises a zoom the device does not have — and a lens
    /// that barely zooms still gets a real second stop.
    func testZoomStopsFollowTheLiveLens() {
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: 15), [1, 2, 5, 10])
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: 10), [1, 2, 5, 10])
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: 6), [1, 2, 5])
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: 4), [1, 2])
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: 1.8), [1, 1.8])
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: 1), [1])
        XCTAssertEqual(StoryCameraZoom.stops(maxZoom: .nan), [1])
        XCTAssertTrue(StoryCameraZoom.isSelected(stop: 2, zoom: 2.04))
        XCTAssertFalse(StoryCameraZoom.isSelected(stop: 2, zoom: 3.4))
        XCTAssertEqual(StoryCameraZoom.label(1), "1×")
        XCTAssertEqual(StoryCameraZoom.label(10), "10×")
        XCTAssertEqual(StoryCameraZoom.label(1.8), "1.8×")
        XCTAssertEqual(StoryCameraZoom.label(3.42), "3.4×")
    }
}


/// B8 — presenting the camera never requests access: an undetermined
/// status shows the permission state and waits for an explicit tap.
final class CameraPermissionGateTests: XCTestCase {
    func testNotDeterminedAsksFirstAndNeverRuns() {
        XCTAssertEqual(CameraPermissionGate.startAction(for: .notDetermined), .askFirst)
    }

    func testAuthorizedRuns() {
        XCTAssertEqual(CameraPermissionGate.startAction(for: .authorized), .run)
    }

    func testDeniedAndRestrictedAreDenied() {
        XCTAssertEqual(CameraPermissionGate.startAction(for: .denied), .denied)
        XCTAssertEqual(CameraPermissionGate.startAction(for: .restricted), .denied)
    }
}
