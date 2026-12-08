import Foundation

// MARK: - P9 Stage 1: the Forge effect SDK
//
// The contract a builder follows to publish an effect through Forge.
// An effect is a JSON spec (version 1): a pipeline of named colour
// adjustments with bounded values, plus optional LUT / overlay / frame
// asset steps that reference https assets. That is the whole format:
// pure data, no scripts, no downloaded code, no custom kernels, no
// expression language. This file mirrors the server's validator
// (packages/greenfield-module-manifest/src/effects.ts, single source of
// truth) so the client rejects exactly what the server rejects, and
// re-validates every spec it receives.
//
// Publishing flow (server side, migration 147): a builder submits the
// spec through Forge; the server stores it as a draft, a reviewer
// approves it (the Meta Spark lesson: keep the review path and the
// ability to revoke), and only then does it appear in GET /v1/effects.
// The approval binds the exact spec hash, so a changed spec needs a
// fresh review. The client re-validates every spec it receives and
// drops anything invalid instead of rendering it.
//
// Authoring an effect:
//   {
//     "version": 1,
//     "steps": [
//       { "op": "temperature", "value": 0.35 },
//       { "op": "saturation", "value": 0.12 },
//       { "op": "vignette", "value": 0.15 },
//       { "op": "fade", "value": 0.05 }
//     ]
//   }
//
// A step value may also reference a declared parameter:
//   "parameters": [{ "id": "warmth", "label": "Warmth",
//                    "min": -1, "max": 1, "default": 0.35 }],
//   "steps": [{ "op": "temperature", "value": { "$param": "warmth" } }]
//
// Asset steps (Stage 1: validated, not rendered):
//   { "op": "lut", "assetUrl": "https://…/grade.cube", "intensity": 0.8 }
//   { "op": "overlay", "assetUrl": "https://…/dust.png",
//     "blend": "screen", "opacity": 0.5 }
//   { "op": "frame", "assetUrl": "https://…/frame.png" }
//
// Stage 1 limits (deliberate, mirroring the server): at most 12 steps,
// at most 8 parameters (every declared parameter must be referenced),
// at most 6 asset steps (at most 1 LUT, 1 frame, 4 overlays).
//
// Stage 2 (spec version 2) adds the tracking section: face / world
// anchors with .glb models (5 MiB per asset, 15 MiB per effect),
// person segmentation and blendshape triggers, validated by
// validateTracking below and rendered by CameraAREffects (ARKit).
// Face data is computed on-device per frame and discarded — never
// stored, never sent, never logged.

/// One validation problem. Empty means the spec is valid.
struct CameraEffectSpecIssue: Equatable, Sendable {
    let field: String
    let message: String
}

enum CameraEffectSpecError: Error, LocalizedError, Equatable {
    case invalid([CameraEffectSpecIssue])
    case undecodable(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let issues):
            "Effect spec is invalid: " + issues.map { "\($0.field): \($0.message)" }.joined(separator: "; ")
        case .undecodable(let detail):
            "Effect spec could not be read: \(detail)"
        }
    }
}

enum CameraEffectSDK {
    static let specVersion = 1
    /// Stage 2 spec version: adds the optional tracking section.
    static let specVersionV2 = 2
    static let maxSteps = 12
    /// Stage 2 asset caps, mirroring the server (5 MiB per asset,
    /// 15 MiB per effect).
    static let maxModelBytes = 5 * 1024 * 1024
    static let maxTrackingTotalBytes = 15 * 1024 * 1024
    static let maxAnchors = 4
    static let maxTriggers = 4
    static let maxParameters = 8
    static let maxAssetSteps = 6
    static let maxLutSteps = 1
    static let maxFrameSteps = 1
    static let maxOverlaySteps = 4
    static let maxAssetURLLength = 2000
    static let maxParameterIDLength = 40
    static let maxParameterLabelLength = 40

    /// Validate a decoded spec, mirroring the server's
    /// validateEffectSpec. Returns every problem found; an empty array
    /// means the spec is safe to render.
    static func validate(_ spec: CameraEffectSpec) -> [CameraEffectSpecIssue] {
        var issues: [CameraEffectSpecIssue] = []
        func add(_ field: String, _ message: String) {
            issues.append(CameraEffectSpecIssue(field: field, message: message))
        }
        if spec.version != specVersion && spec.version != specVersionV2 {
            add("version", "must be \(specVersion) or \(specVersionV2)")
        }
        if let tracking = spec.tracking {
            if spec.version != specVersionV2 {
                add("tracking", "tracking requires spec version \(specVersionV2)")
            } else {
                validateTracking(tracking, add: add)
            }
        }
        // A v2 spec whose tracking section does the work (anchors,
        // segmentation) may declare zero colour steps; every other
        // spec needs at least one.
        let minSteps = spec.version == specVersionV2 && spec.tracking != nil ? 0 : 1
        if spec.steps.count < minSteps || spec.steps.count > maxSteps {
            add("steps", "must contain \(minSteps) to \(maxSteps) entries")
        }
        if spec.parameters.count > maxParameters {
            add("parameters", "at most \(maxParameters) parameters")
        }
        var declared: [String: CameraEffectSpecParameter] = [:]
        for (index, parameter) in spec.parameters.enumerated() {
            let field = "parameters[\(index)]"
            if parameter.id.isEmpty || parameter.id.count > maxParameterIDLength
                || parameter.id.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) == nil {
                add("\(field).id", "must be a lowercase slug, at most \(maxParameterIDLength) characters")
            } else if declared[parameter.id] != nil {
                add("\(field).id", "duplicate parameter id \(parameter.id)")
            } else {
                declared[parameter.id] = parameter
            }
            if parameter.label.isEmpty || parameter.label.count > maxParameterLabelLength {
                add("\(field).label", "must be 1 to \(maxParameterLabelLength) characters")
            }
            if !(parameter.min < parameter.max) {
                add(field, "min must be less than max")
            }
            if parameter.defaultValue < parameter.min || parameter.defaultValue > parameter.max {
                add("\(field).default", "must be within min to max")
            }
            if let step = parameter.step, !(step > 0) || !step.isFinite {
                add("\(field).step", "must be a positive finite number")
            }
        }
        var referenced = Set<String>()
        var assetSteps = 0
        var lutSteps = 0
        var frameSteps = 0
        var overlaySteps = 0
        for (index, step) in spec.steps.enumerated() {
            let field = "steps[\(index)]"
            if step.op.isAdjustment {
                guard let value = step.value else {
                    add("\(field).value", "adjustment step requires a value")
                    continue
                }
                guard let range = step.op.range else { continue }
                checkValue(value, field: "\(field).value", range: range, declared: declared, referenced: &referenced, add: add)
            } else {
                assetSteps += 1
                switch step.op {
                case .lut: lutSteps += 1
                case .overlay: overlaySteps += 1
                case .frame: frameSteps += 1
                default: break
                }
                if let assetUrl = step.assetUrl, !isHTTPSURL(assetUrl) {
                    add("\(field).assetUrl", "must be an https URL, at most \(maxAssetURLLength) characters")
                } else if step.assetUrl == nil {
                    add("\(field).assetUrl", "asset step requires an assetUrl")
                }
                if step.op == .lut, let intensity = step.intensity {
                    checkValue(intensity, field: "\(field).intensity", range: 0...1, declared: declared, referenced: &referenced, add: add)
                }
                if step.op == .overlay {
                    if let opacity = step.opacity {
                        checkValue(opacity, field: "\(field).opacity", range: 0...1, declared: declared, referenced: &referenced, add: add)
                    }
                }
            }
        }
        if assetSteps > maxAssetSteps {
            add("steps", "at most \(maxAssetSteps) asset steps (lut / overlay / frame)")
        }
        if lutSteps > maxLutSteps {
            add("steps", "at most \(maxLutSteps) lut step")
        }
        if frameSteps > maxFrameSteps {
            add("steps", "at most \(maxFrameSteps) frame step")
        }
        if overlaySteps > maxOverlaySteps {
            add("steps", "at most \(maxOverlaySteps) overlay steps")
        }
        for id in declared.keys where !referenced.contains(id) {
            add("parameters", "parameter \(id) is declared but never referenced by a step")
        }
        return issues
    }

    /// Validate the Stage 2 tracking section, mirroring the server's
    /// validateEffectTracking. Closed sets throughout: unknown
    /// blendshapes, non-https or non-.glb models, oversized assets and
    /// dangling trigger references all fail closed.
    static func validateTracking(_ tracking: CameraEffectTracking, add: (String, String) -> Void) {
        if tracking.face == nil && tracking.anchors == nil && tracking.world == nil && tracking.segmentation == nil {
            add("tracking", "must declare at least one of face, anchors, world, segmentation")
        }
        var totalBytes = 0
        var anchorIDs = Set<String>()
        var anchorAttach: [String: CameraEffectTrackingAnchor.Attach] = [:]
        if let face = tracking.face, let shapes = face.blendshapes {
            if shapes.count > CameraEffectBlendshape.allCases.count {
                add("tracking.face.blendshapes", "at most \(CameraEffectBlendshape.allCases.count) blendshapes")
            }
            if Set(shapes).count != shapes.count {
                add("tracking.face.blendshapes", "duplicate blendshape")
            }
        }
        if let anchors = tracking.anchors {
            if anchors.isEmpty || anchors.count > maxAnchors {
                add("tracking.anchors", "must contain 1 to \(maxAnchors) entries")
            }
            for (index, anchor) in anchors.enumerated() {
                let field = "tracking.anchors[\(index)]"
                if anchor.id.isEmpty || anchor.id.count > 40
                    || anchor.id.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) == nil {
                    add("\(field).id", "must be a lowercase slug, at most 40 characters")
                } else if anchorIDs.contains(anchor.id) {
                    add("\(field).id", "duplicate anchor id \(anchor.id)")
                } else {
                    anchorIDs.insert(anchor.id)
                    anchorAttach[anchor.id] = anchor.attach
                }
                if !isHTTPSURL(anchor.model) || !anchor.model.lowercased().hasSuffix(".glb") {
                    add("\(field).model", "must be an https URL of a .glb file")
                }
                if anchor.sizeBytes < 1 || anchor.sizeBytes > maxModelBytes {
                    add("\(field).sizeBytes", "must be in 1 to \(maxModelBytes) (the 5 MiB per-asset cap)")
                } else {
                    totalBytes += anchor.sizeBytes
                }
                if let scale = anchor.scale, !scale.isFinite || scale < 0.01 || scale > 10 {
                    add("\(field).scale", "must be a finite number in 0.01 to 10")
                }
            }
        }
        if let world = tracking.world, let planes = world.planes {
            if planes.isEmpty || planes.count > 2 || Set(planes).count != planes.count {
                add("tracking.world.planes", "must contain 1 to 2 unique planes")
            }
        }
        if let segmentation = tracking.segmentation {
            switch segmentation.background {
            case .replace:
                if let url = segmentation.assetUrl, isHTTPSURL(url) {
                    // Valid shape; size checked below.
                } else {
                    add("tracking.segmentation.assetUrl", "a replace background requires an https asset URL")
                }
                if let size = segmentation.assetSizeBytes, size >= 1, size <= maxModelBytes {
                    totalBytes += size
                } else {
                    add("tracking.segmentation.assetSizeBytes", "must be in 1 to \(maxModelBytes) (the 5 MiB per-asset cap)")
                }
            case .blur:
                if segmentation.assetUrl != nil || segmentation.assetSizeBytes != nil {
                    add("tracking.segmentation", "a blur background takes no assetUrl or assetSizeBytes")
                }
            }
        }
        // Anchors and segmentation cannot run together: an anchor
        // effect runs only in the AR session (its photo is the
        // ARSCNView snapshot), while segmentation runs only in the
        // frame pipeline the AR session replaces, so the declared
        // background blur / replace would never reach the preview
        // or the published photo. Reject the combination instead of
        // half-applying it, mirroring the face-plus-world anchor
        // rule in CameraAREffectController.prepare.
        if let anchors = tracking.anchors, !anchors.isEmpty, tracking.segmentation != nil {
            add("tracking.segmentation", "segmentation cannot be combined with anchors: anchor effects run in the AR session, which does not apply segmentation")
        }
        if let triggers = tracking.triggers {
            if triggers.count > maxTriggers {
                add("tracking.triggers", "at most \(maxTriggers) triggers")
            }
            var triggerIDs = Set<String>()
            for (index, trigger) in triggers.enumerated() {
                let field = "tracking.triggers[\(index)]"
                if trigger.id.isEmpty || trigger.id.count > 40
                    || trigger.id.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) == nil {
                    add("\(field).id", "must be a lowercase slug, at most 40 characters")
                } else if triggerIDs.contains(trigger.id) {
                    add("\(field).id", "duplicate trigger id \(trigger.id)")
                } else {
                    triggerIDs.insert(trigger.id)
                }
                if !trigger.threshold.isFinite || trigger.threshold <= 0 || trigger.threshold > 1 {
                    add("\(field).threshold", "must be a finite number in (0, 1]")
                }
                if !anchorIDs.contains(trigger.anchorId) {
                    add("\(field).anchorId", "must reference a declared anchor")
                } else if anchorAttach[trigger.anchorId] != .face {
                    // Triggers are evaluated only from ARFaceAnchor
                    // updates, which a world-tracking session never
                    // produces, so a trigger on a world anchor could
                    // never fire.
                    add("\(field).anchorId", "must reference a face anchor: triggers are evaluated from face tracking only, so a world anchor can never fire")
                }
            }
        }
        if totalBytes > maxTrackingTotalBytes {
            add("tracking", "tracking assets total \(totalBytes) bytes, over the \(maxTrackingTotalBytes) byte (15 MiB) per-effect cap")
        }
    }

    /// Validate the real bytes of a .glb model, mirroring the server's
    /// validateGlbAsset: glTF binary v2 container, within the
    /// per-asset cap, self-contained (no uri references anywhere in
    /// the JSON chunk — neither external files nor data URIs), and no
    /// script content. The asset loader runs this before a model is
    /// handed to SceneKit.
    static func validateGlbData(_ data: Data) -> [CameraEffectSpecIssue] {
        var issues: [CameraEffectSpecIssue] = []
        func add(_ message: String) {
            issues.append(CameraEffectSpecIssue(field: "model", message: message))
        }
        if data.count > maxModelBytes {
            add("model is \(data.count) bytes, over the \(maxModelBytes) byte (5 MiB) per-asset cap")
        }
        guard data.count >= 20 else {
            add("model is too small to be a glTF binary (.glb) file")
            return issues
        }
        let bytes = [UInt8](data)
        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        guard String(bytes: bytes[0..<4], encoding: .ascii) == "glTF" else {
            add("model is not a glTF binary (.glb) file (bad magic)")
            return issues
        }
        if u32(4) != 2 { add("glTF binary version must be 2") }
        if u32(8) != UInt32(data.count) { add("glTF binary length header does not match the file size") }
        let jsonLength = Int(u32(12))
        guard String(bytes: bytes[16..<20], encoding: .ascii) == "JSON", 20 + jsonLength <= data.count else {
            add("glTF binary has no valid JSON chunk")
            return issues
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data.subdata(in: 20..<(20 + jsonLength))) else {
            add("glTF JSON chunk does not parse")
            return issues
        }
        func walk(_ value: Any, at: String) {
            if let array = value as? [Any] {
                for (index, item) in array.enumerated() { walk(item, at: "\(at)[\(index)]") }
                return
            }
            if let object = value as? [String: Any] {
                for (key, child) in object {
                    if key == "uri" {
                        add("\(at).uri: models must be self-contained; uri references (external or data) are not allowed")
                    }
                    if let string = child as? String, string.contains("javascript:") || string.contains("<script") {
                        add("\(at).\(key): script content is not allowed in a model")
                    }
                    walk(child, at: "\(at).\(key)")
                }
            }
        }
        walk(parsed, at: "gltf")
        return issues
    }

    private static func checkValue(
        _ value: CameraEffectSpecValue,
        field: String,
        range: ClosedRange<Double>,
        declared: [String: CameraEffectSpecParameter],
        referenced: inout Set<String>,
        add: (String, String) -> Void
    ) {
        if let number = value.number {
            if !number.isFinite || !range.contains(number) {
                add(field, "must be a finite number in \(range.lowerBound) to \(range.upperBound)")
            }
            return
        }
        guard let id = value.param else {
            add(field, "value must be a number or {\"$param\": \"<id>\"}")
            return
        }
        guard let parameter = declared[id] else {
            add(field, "references undeclared parameter \(id)")
            return
        }
        referenced.insert(id)
        if parameter.min < range.lowerBound || parameter.max > range.upperBound {
            add(field, "parameter \(id) range \(parameter.min) to \(parameter.max) exceeds the step range \(range.lowerBound) to \(range.upperBound)")
        }
    }

    static func isHTTPSURL(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= maxAssetURLLength, !value.contains(where: \.isWhitespace) else { return false }
        guard let url = URL(string: value) else { return false }
        return url.scheme == "https" && !(url.host ?? "").isEmpty
    }

    /// Decode and validate spec JSON. Throws on bad JSON or on any
    /// validation issue — callers drop the effect, never render it.
    static func decode(_ data: Data) throws -> CameraEffectSpec {
        let spec: CameraEffectSpec
        do {
            spec = try JSONDecoder().decode(CameraEffectSpec.self, from: data)
        } catch {
            throw CameraEffectSpecError.undecodable(error.localizedDescription)
        }
        let issues = validate(spec)
        if !issues.isEmpty { throw CameraEffectSpecError.invalid(issues) }
        return spec
    }

    /// A complete, valid Stage 2 example spec for builders to copy: a
    /// face-anchored glasses model toggled by opening your mouth.
    static let exampleSpecV2JSON = """
        {
          "version": 2,
          "steps": [
            { "op": "saturation", "value": 0.1 }
          ],
          "tracking": {
            "face": { "landmarks": true, "blendshapes": ["mouthOpen", "eyeBlinkLeft"] },
            "anchors": [
              { "id": "glasses", "attach": "face",
                "model": "https://example.com/glasses.glb",
                "sizeBytes": 1200000, "scale": 1.0 }
            ],
            "triggers": [
              { "id": "mouth-pop", "blendshape": "mouthOpen",
                "threshold": 0.6, "anchorId": "glasses", "mode": "toggle" }
            ]
          }
        }
        """

    /// A complete, valid example spec for builders to copy — the seeded
    /// Golden Hour, step for step.
    static let exampleSpecJSON = """
        {
          "version": 1,
          "steps": [
            { "op": "temperature", "value": 0.35 },
            { "op": "saturation", "value": 0.12 },
            { "op": "vignette", "value": 0.15 },
            { "op": "fade", "value": 0.05 }
          ]
        }
        """
}
