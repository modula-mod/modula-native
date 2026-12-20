import ARKit
import ModelIO
import SceneKit
import SceneKit.ModelIO
import SwiftUI
import UIKit

// MARK: - P9 Stage 2: true AR effects (ARKit)
//
// The Stage 2 engine. An effect whose spec carries anchors runs
// through an ARKit session rendered by an ARSCNView: face-anchored
// props ride the ARFaceAnchor node, world-anchored props sit on the
// first detected plane, and blendshape triggers show / hide / toggle
// props as the user's expression crosses a threshold. The captured
// photo is the ARSCNView snapshot — the same composited pixels the
// preview shows — with the spec's colour steps applied on top, so an
// AR effect lands in the published photo, never just the preview.
// Recorded video is not offered for anchor effects (the movie output
// taps the raw session, so the props would be missing): the camera
// restricts those effects to Photo mode instead of shipping a control
// whose output drops the effect.
//
// Segmentation effects (background blur / replace) need no session:
// they run in the frame pipeline (StoryCameraEngine), which is the
// same code path the captured still is flattened from. Segmentation
// is therefore never combined with anchors: validation rejects that
// combination and prepare() reports it, rather than letting the AR
// session silently drop the declared background effect.
//
// Face-data rule: ARFaceAnchor transforms and blendshape values are
// read per frame, used to place props and fire triggers, and then
// discarded. Nothing in this file stores, sends or logs them, and no
// face template is ever created.

// MARK: - Device capabilities

/// What this device can run, asked fresh each time (the answer is a
/// hardware fact, not a setting). The browser hides effects whose
/// required capabilities are missing here.
enum CameraDeviceCapabilities {
    static func supports(_ capability: CameraEffectCapability) -> Bool {
        switch capability {
        case .face:
            ARFaceTrackingConfiguration.isSupported
        case .world:
            ARWorldTrackingConfiguration.isSupported
        case .segmentation:
            // Vision person segmentation, already used by the built-in
            // Portrait / Backdrop modes on every supported device.
            true
        }
    }

    static func canRun(_ effect: CameraEffect) -> Bool {
        // Hardware is not enough: an effect this client cannot
        // actually render is hidden too, never a tile that
        // selects to nothing.
        effect.rendersInCamera && effect.requiredCapabilities.allSatisfy { supports($0) }
    }
}

// MARK: - Asset loading

enum CameraARAssetError: Error, LocalizedError {
    case invalidModel([CameraEffectSpecIssue])
    case downloadFailed
    case unreadableModel
    case unreadableImage

    var errorDescription: String? {
        switch self {
        case .invalidModel(let issues):
            "The effect model failed validation: " + issues.map { $0.message }.joined(separator: "; ")
        case .downloadFailed:
            "The effect asset could not be downloaded."
        case .unreadableModel:
            "The effect model could not be read."
        case .unreadableImage:
            "The background image could not be read."
        }
    }
}

/// Downloads effect assets and verifies them before use. A model is
/// checked against the spec's declared size and the GLB rules
/// (container, self-contained, no scripts) before SceneKit sees it —
/// the same checks the server runs at Forge validation time, repeated
/// on the real bytes because the client renders what it downloaded.
enum CameraARAssetLoader {
    static func loadModel(from urlString: String, declaredSizeBytes: Int) async throws -> SCNNode {
        guard let url = URL(string: urlString) else { throw CameraARAssetError.downloadFailed }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CameraARAssetError.downloadFailed }
        guard data.count <= CameraEffectSDK.maxModelBytes, data.count == declaredSizeBytes else {
            throw CameraARAssetError.invalidModel([
                CameraEffectSpecIssue(field: "model", message: "downloaded model is \(data.count) bytes, over the cap or not the declared size"),
            ])
        }
        let issues = CameraEffectSDK.validateGlbData(data)
        guard issues.isEmpty else { throw CameraARAssetError.invalidModel(issues) }
        let fileURL = FileManager.default.temporaryDirectory
            .appending(path: "effect-model-\(UUID().uuidString).glb")
        try data.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        // ModelIO imports glTF on current iOS; the scene graph is then
        // bridged into SceneKit nodes for the ARSCNView.
        let asset = MDLAsset(url: fileURL)
        asset.loadTextures()
        let container = SCNNode()
        var loaded = false
        for index in 0..<asset.count {
            container.addChildNode(SCNNode(mdlObject: asset.object(at: index)))
            loaded = true
        }
        guard loaded else { throw CameraARAssetError.unreadableModel }
        return container
    }

    /// A segmentation replace background, size-capped like a model.
    static func loadImage(from urlString: String, declaredSizeBytes: Int) async throws -> UIImage {
        guard let url = URL(string: urlString) else { throw CameraARAssetError.downloadFailed }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= CameraEffectSDK.maxModelBytes, declaredSizeBytes <= CameraEffectSDK.maxModelBytes,
              let image = UIImage(data: data) else { throw CameraARAssetError.unreadableImage }
        return image
    }
}

// MARK: - Trigger engine (render-thread state)

/// Blendshape trigger evaluation. Runs on the SceneKit render thread
/// (the ARSCNViewDelegate callbacks), guarded by a lock, and keeps
/// only one Bool per trigger — whether it was above its threshold
/// last frame. The blendshape values themselves are read, compared
/// and discarded in the same call.
final class CameraARTriggerEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var triggers: [CameraEffectTrackingTrigger] = []
    private var nodes: [String: SCNNode] = [:]
    private var armed: [String: Bool] = [:]
    private var worldPlaced = false

    func configure(triggers: [CameraEffectTrackingTrigger], nodes: [String: SCNNode]) {
        lock.withLock {
            self.triggers = triggers
            self.nodes = nodes
            armed = [:]
            worldPlaced = false
        }
    }

    func reset() {
        lock.withLock {
            triggers = []
            nodes = [:]
            armed = [:]
            worldPlaced = false
        }
    }

    /// Claim the one world placement: true exactly once, for the
    /// first plane the caller decides to use.
    func claimWorldPlacement() -> Bool {
        lock.withLock {
            if worldPlaced { return false }
            worldPlaced = true
            return true
        }
    }

    func evaluate(faceAnchor: ARFaceAnchor) {
        lock.withLock {
            for trigger in triggers {
                guard let value = Self.blendshapeValue(trigger.blendshape, in: faceAnchor) else { continue }
                let above = value >= trigger.threshold
                let wasAbove = armed[trigger.id] ?? false
                armed[trigger.id] = above
                guard above, !wasAbove, let node = nodes[trigger.anchorId] else { continue }
                switch trigger.mode {
                case .show: node.isHidden = false
                case .hide: node.isHidden = true
                case .toggle: node.isHidden.toggle()
                }
            }
        }
    }

    /// Map the spec's blendshape vocabulary onto ARKit's. Smile
    /// averages the two mouth-smile shapes; mouthOpen reads jawOpen.
    private static func blendshapeValue(_ shape: CameraEffectBlendshape, in anchor: ARFaceAnchor) -> Double? {
        let shapes = anchor.blendShapes
        func value(_ location: ARFaceAnchor.BlendShapeLocation) -> Double? {
            shapes[location].map { Double(truncating: $0) }
        }
        switch shape {
        case .mouthOpen: return value(.jawOpen)
        case .eyeBlinkLeft: return value(.eyeBlinkLeft)
        case .eyeBlinkRight: return value(.eyeBlinkRight)
        case .browInnerUp: return value(.browInnerUp)
        case .cheekPuff: return value(.cheekPuff)
        case .tongueOut: return value(.tongueOut)
        case .smile:
            guard let left = value(.mouthSmileLeft), let right = value(.mouthSmileRight) else { return nil }
            return (left + right) / 2
        }
    }
}

/// The scene state the render-thread delegate reads: prop containers
/// and the declared plane orientations. Written by the controller on
/// the main actor during prepare(), read by ARSCNViewDelegate
/// callbacks on the render thread — hence the lock.
final class CameraARSceneBox: @unchecked Sendable {
    private let lock = NSLock()
    private var face: SCNNode?
    private var world: SCNNode?
    private var planes: [CameraEffectTracking.World.Plane] = [.horizontal]

    func set(face: SCNNode?, world: SCNNode?, planes: [CameraEffectTracking.World.Plane]) {
        lock.withLock {
            self.face = face
            self.world = world
            self.planes = planes
        }
    }

    func clear() {
        lock.withLock {
            face = nil
            world = nil
            planes = [.horizontal]
        }
    }

    var faceContainer: SCNNode? { lock.withLock { face } }
    var worldContainer: SCNNode? { lock.withLock { world } }
    var declaredPlanes: [CameraEffectTracking.World.Plane] { lock.withLock { planes } }
}

// MARK: - AR effect session

/// Owns the ARKit session for one selected anchor effect. The view is
/// attached by CameraAREffectView; prepare() loads the models first,
/// so a broken or oversized model fails before the session starts and
/// the camera can say so instead of showing a bare camera feed.
@MainActor
final class CameraAREffectController: NSObject, ObservableObject {
    @Published private(set) var isReady = false
    @Published private(set) var loadError: String?

    weak var view: ARSCNView?

    private var tracking: CameraEffectTracking?
    /// Prebuilt prop containers, handed to ARKit by the delegate.
    private let sceneBox = CameraARSceneBox()
    private let triggerEngine = CameraARTriggerEngine()

    private var usesFaceConfiguration: Bool {
        guard let tracking else { return false }
        if tracking.face != nil { return true }
        return (tracking.anchors ?? []).contains { $0.attach == .face }
    }

    /// Load the effect's models and start the session on the attached
    /// view. An effect mixing face and world anchors cannot run on one
    /// ARKit configuration; that is reported, not silently half-applied.
    /// The same reporting applies to the other combinations validation
    /// rejects (anchors with segmentation, a trigger on a world
    /// anchor), so a spec that somehow reaches here unvalidated is
    /// still never half-applied.
    func prepare(effect: CameraEffect) async {
        stop()
        guard let tracking = effect.spec?.tracking, effect.spec?.hasAnchors == true else { return }
        let anchors = tracking.anchors ?? []
        let hasFace = anchors.contains { $0.attach == .face }
        let hasWorld = anchors.contains { $0.attach == .world }
        if hasFace && hasWorld {
            loadError = "This effect mixes face and world anchors, which cannot run together on this device."
            return
        }
        if tracking.segmentation != nil {
            loadError = "This effect combines anchors with background segmentation, which cannot run together on this device."
            return
        }
        var attachByID: [String: CameraEffectTrackingAnchor.Attach] = [:]
        for anchor in anchors where attachByID[anchor.id] == nil {
            attachByID[anchor.id] = anchor.attach
        }
        if (tracking.triggers ?? []).contains(where: { attachByID[$0.anchorId] != .face }) {
            loadError = "This effect attaches a trigger to a world anchor, which cannot run on this device."
            return
        }
        self.tracking = tracking
        do {
            var nodes: [String: SCNNode] = [:]
            let face = SCNNode()
            let world = SCNNode()
            for anchor in anchors {
                let node = try await CameraARAssetLoader.loadModel(from: anchor.model, declaredSizeBytes: anchor.sizeBytes)
                node.name = anchor.id
                let scale = Float(anchor.scale ?? 1)
                node.scale = SCNVector3(scale, scale, scale)
                // A show-mode trigger reveals its anchor, so the prop
                // starts hidden; every other anchor starts visible.
                if (tracking.triggers ?? []).contains(where: { $0.anchorId == anchor.id && $0.mode == .show }) {
                    node.isHidden = true
                }
                nodes[anchor.id] = node
                if anchor.attach == .face { face.addChildNode(node) } else { world.addChildNode(node) }
            }
            sceneBox.set(face: hasFace ? face : nil, world: hasWorld ? world : nil, planes: tracking.world?.planes ?? [.horizontal])
            triggerEngine.configure(triggers: tracking.triggers ?? [], nodes: nodes)
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? "The effect could not be loaded."
            sceneBox.clear()
            return
        }
        runSession()
    }

    func stop() {
        view?.session.pause()
        isReady = false
        loadError = nil
        tracking = nil
        sceneBox.clear()
        triggerEngine.reset()
    }

    /// The captured photo: the ARSCNView's own composited snapshot
    /// (camera feed + rendered props), exactly what the preview shows.
    func snapshot() -> UIImage? {
        view?.snapshot()
    }

    fileprivate func attach(_ view: ARSCNView) {
        self.view = view
        if tracking != nil, !isReady { runSession() }
    }

    fileprivate func detach() {
        view?.session.pause()
        isReady = false
    }

    private func runSession() {
        guard let view, let tracking else { return }
        let configuration: ARConfiguration
        if usesFaceConfiguration {
            let face = ARFaceTrackingConfiguration()
            face.isLightEstimationEnabled = true
            face.maximumNumberOfTrackedFaces = 1
            configuration = face
        } else {
            let world = ARWorldTrackingConfiguration()
            var planes: ARWorldTrackingConfiguration.PlaneDetection = []
            for plane in tracking.world?.planes ?? [.horizontal] {
                planes.insert(plane == .horizontal ? .horizontal : .vertical)
            }
            world.planeDetection = planes
            world.isLightEstimationEnabled = true
            if tracking.world?.occlusion == .depthIfAvailable,
               ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
                // SceneKit occlusion, the way this view stack supports
                // it: scene reconstruction makes ARKit deliver
                // ARMeshAnchors, and the delegate renders each mesh as
                // a depth-only node (see occlusionNode(for:)), so real
                // geometry in front of a prop occludes it. The
                // RealityKit ARView sceneUnderstanding API does not
                // exist on an ARSCNView and is not used. On hardware
                // without scene-reconstruction support the check above
                // is false and the effect runs without occlusion,
                // exactly as depth-if-available declares.
                world.sceneReconstruction = .meshWithClassification
            }
            configuration = world
        }
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        isReady = true
    }
}

// MARK: - ARSCNView plumbing

extension CameraAREffectController: ARSCNViewDelegate {
    /// The SceneKit geometry for one reconstructed-mesh anchor, with
    /// a material that writes depth but no colour: the mesh itself is
    /// invisible, and virtual content behind it fails the depth test,
    /// which is how an ARSCNView occludes props with real geometry.
    nonisolated private static func occlusionGeometry(from mesh: ARMeshAnchor) -> SCNGeometry {
        let vertices = mesh.geometry.vertices
        let vertexSource = SCNGeometrySource(
            buffer: vertices.buffer,
            vertexFormat: vertices.format,
            semantic: .vertex,
            vertexCount: vertices.count,
            dataOffset: vertices.offset,
            dataStride: vertices.stride
        )
        let faces = mesh.geometry.faces
        let faceElement = SCNGeometryElement(
            buffer: faces.buffer,
            primitiveType: .triangles,
            primitiveCount: faces.count,
            bytesPerIndex: faces.bytesPerIndex
        )
        let geometry = SCNGeometry(sources: [vertexSource], elements: [faceElement])
        let material = SCNMaterial()
        material.colorBufferWriteMask = []
        material.writesToDepthBuffer = true
        geometry.materials = [material]
        return geometry
    }

    nonisolated private static func occlusionNode(for mesh: ARMeshAnchor) -> SCNNode {
        SCNNode(geometry: occlusionGeometry(from: mesh))
    }

    /// Face anchors get the prebuilt face container; ARKit then moves
    /// that node with the face, per frame. The first plane matching
    /// the declared orientations gets the world container, offset to
    /// the plane's centre so props sit on the surface.
    nonisolated func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        if let mesh = anchor as? ARMeshAnchor {
            // Mesh anchors arrive only when scene reconstruction was
            // enabled in runSession, so this branch is itself gated
            // on the hardware support check there.
            return Self.occlusionNode(for: mesh)
        }
        if anchor is ARFaceAnchor {
            return sceneBox.faceContainer
        }
        if let plane = anchor as? ARPlaneAnchor {
            let declared = sceneBox.declaredPlanes
            let alignmentMatches = (plane.alignment == .vertical && declared.contains(.vertical))
                || (plane.alignment == .horizontal && declared.contains(.horizontal))
            guard alignmentMatches, triggerEngine.claimWorldPlacement() else { return nil }
            let container = sceneBox.worldContainer
            container?.position = SCNVector3(plane.center.x, plane.center.y, plane.center.z)
            return container
        }
        return nil
    }

    /// Per-frame anchor updates drive the blendshape triggers and
    /// refresh the occlusion mesh. The face anchor's values are
    /// consumed inside the trigger engine and never leave it.
    nonisolated func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        if let mesh = anchor as? ARMeshAnchor {
            node.geometry = Self.occlusionGeometry(from: mesh)
            return
        }
        guard let face = anchor as? ARFaceAnchor else { return }
        triggerEngine.evaluate(faceAnchor: face)
    }
}

/// The AR preview surface for an anchor effect. Mirrors the existing
/// StoryARView pattern: an ARSCNView the controller drives, whose
/// snapshot is the capture.
struct CameraAREffectView: UIViewRepresentable {
    @ObservedObject var controller: CameraAREffectController

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.delegate = controller
        view.automaticallyUpdatesLighting = true
        controller.attach(view)
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: ()) {
        uiView.session.pause()
    }
}
