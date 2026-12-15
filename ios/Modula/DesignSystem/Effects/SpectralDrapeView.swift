import MetalKit
import SwiftUI
import simd

/// The app-wide Spectral backdrop (login, onboarding, auth, app lock, Settings, wallpapers).
/// t237u: every drape now draws the Canvas `SpectralRibbonsView`, so they all match and fill
/// their box edge to edge. The older Metal sheet below is kept only as `SpectralDrapeMetalView`.
struct SpectralDrapeView: View {
    var accent: Color = Color(hex: "#7B5CFF")
    /// Kept for call-site compatibility; the ribbons are decorative and never take touches.
    var interactive: Bool = true
    var intensity: Double = 1

    var body: some View {
        SpectralRibbonsView(accent: accent, intensity: intensity)
    }
}

/// Legacy Metal dotted sheet (not used by default). Paused off-screen; static for Reduce Motion.
struct SpectralDrapeMetalView: View {
    var accent: Color = .accentColor
    var interactive: Bool = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var visible = false

    var body: some View {
        SpectralDrapeRepresentable(
            dark: scheme == .dark,
            accent: UIColor(accent),
            animated: !reduceMotion && !lowPower && phase == .active && visible,
            interactive: interactive
        )
        .background(scheme == .dark ? Color(hex: "#0A0A0A") : Color(white: 0.985))
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .accessibilityHidden(true)
    }
}

private struct SpectralDrapeRepresentable: UIViewRepresentable {
    var dark: Bool
    var accent: UIColor
    var animated: Bool
    var interactive: Bool

    func makeCoordinator() -> DrapeRenderer { DrapeRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.framebufferOnly = true
        context.coordinator.setup(view)
        view.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(DrapeRenderer.tapped(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let r = context.coordinator
        r.dark = dark
        r.accent = accent
        r.interactive = interactive
        r.rebuildPipelineIfNeeded(view)
        view.isPaused = !animated
        view.enableSetNeedsDisplay = !animated
        if !animated { view.setNeedsDisplay() }
    }
}

private struct DrapeUniforms {
    var viewProj: simd_float4x4
    var time: Float
    var aspect: Float
    var pointScale: Float
    var dark: Float
    var nearColor: SIMD4<Float>
    var farColor: SIMD4<Float>
    var ripple: SIMD2<Float>
    var rippleAge: Float
    var strands: UInt32
    var dotsPerStrand: UInt32
}

fileprivate final class DrapeRenderer: NSObject, MTKViewDelegate {
    var dark = true
    var accent: UIColor = .systemPurple
    var interactive = true
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var pipelineDark: Bool?
    private let start = CACurrentMediaTime()
    private var staticTime: Float = 18
    private var ripple = SIMD2<Float>(-9, -9)
    private var rippleStart: CFTimeInterval = 0
    private let strands: UInt32 = 120
    private let dots: UInt32 = 200

    func setup(_ view: MTKView) {
        queue = view.device?.makeCommandQueue()
        rebuildPipelineIfNeeded(view)
    }

    func rebuildPipelineIfNeeded(_ view: MTKView) {
        guard pipelineDark != dark, let device = view.device,
              let lib = device.makeDefaultLibrary(),
              let v = lib.makeFunction(name: "spectralDrapeVertex"),
              let f = lib.makeFunction(name: "spectralDrapeFragment") else { return }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = v
        d.fragmentFunction = f
        let a = d.colorAttachments[0]!
        a.pixelFormat = view.colorPixelFormat
        a.isBlendingEnabled = true
        a.rgbBlendOperation = .add
        a.alphaBlendOperation = .add
        a.sourceRGBBlendFactor = .one
        a.sourceAlphaBlendFactor = .one
        // Dark: pure additive glow. Light: premultiplied "over" so dots read as ink on white.
        a.destinationRGBBlendFactor = dark ? .one : .oneMinusSourceAlpha
        a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try? device.makeRenderPipelineState(descriptor: d)
        pipelineDark = dark
    }

    @objc func tapped(_ g: UITapGestureRecognizer) {
        guard interactive, let v = g.view, v.bounds.width > 0 else { return }
        let p = g.location(in: v)
        ripple = SIMD2(Float(p.x / v.bounds.width), Float(1 - p.y / v.bounds.height))
        rippleStart = CACurrentMediaTime()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue, let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size = view.drawableSize
        let aspect = Float(size.width / max(size.height, 1))
        let time = view.isPaused ? staticTime : Float(CACurrentMediaTime() - start)
        let proj = Self.perspective(fovy: 0.9, aspect: aspect, near: 0.1, far: 40)
        // Camera tilted ~-40°, turned ~-45°, looking at the sheet.
        let view4 = Self.translate(0, -0.2, -6.5) * Self.rotX(0.70) * Self.rotY(-.pi / 4)
        let near: SIMD4<Float>, far: SIMD4<Float>
        if dark {
            near = SIMD4(0.894, 0.859, 1.0, 1)   // #E4DBFF
            far = SIMD4(0.416, 0.294, 1.0, 1)    // #6A4BFF
        } else {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
            accent.getRed(&r, green: &g, blue: &b, alpha: &al)
            near = SIMD4(Float(r), Float(g), Float(b), 1)
            far = SIMD4(Float(r) * 0.5 + 0.45, Float(g) * 0.5 + 0.45, Float(b) * 0.5 + 0.45, 1)
        }
        let age = rippleStart > 0 ? Float(CACurrentMediaTime() - rippleStart) : 99
        var u = DrapeUniforms(viewProj: proj * view4, time: time, aspect: aspect,
                              pointScale: Float(view.contentScaleFactor) * 1.4,
                              dark: dark ? 1 : 0, nearColor: near, farColor: far,
                              ripple: age < 3 ? ripple : SIMD2(-9, -9), rippleAge: age,
                              strands: strands, dotsPerStrand: dots)
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<DrapeUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<DrapeUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: Int(strands * dots))
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    private static func perspective(fovy: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovy * 0.5), x = y / aspect, z = far / (near - far)
        return simd_float4x4(columns: (SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }
    private static func translate(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 {
        var m = matrix_identity_float4x4; m.columns.3 = SIMD4(x, y, z, 1); return m
    }
    private static func rotX(_ a: Float) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, cos(a), sin(a), 0), SIMD4(0, -sin(a), cos(a), 0), SIMD4(0, 0, 0, 1)))
    }
    private static func rotY(_ a: Float) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(cos(a), 0, -sin(a), 0), SIMD4(0, 1, 0, 0), SIMD4(sin(a), 0, cos(a), 0), SIMD4(0, 0, 0, 1)))
    }
}

// MARK: - Spectral ribbons (Canvas, fills any box) — t236u

/// Silky "Spectral" ribbons (Apple Spectral wallpaper feel) drawn with Canvas.
/// Always fills its container edge to edge: geometry is computed in unit space and scaled to
/// the bounds, lines run past both edges, and a vignette fades every edge, so there is never
/// a cropped blob or hard cut. Slow 20 fps drift; a static frame for Reduce Motion, Low Power,
/// background or off-screen. Decorative only.
struct SpectralRibbonsView: View {
    var accent: Color = .purple
    /// 0…1: how bright the ribbons draw. Lower behind text.
    var intensity: Double = 1
    /// False for thumbnails: one static frame, no timeline.
    var animated = true
    /// Palette in place of the scheme default. The Board passes its
    /// luminous resolver colours; login, Settings and the rest keep the
    /// deep default.
    var paletteOverride: SpectralRibbonPalette? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    /// Round 8: Settings › Effects (Off freezes the scene) and the app-wide Low Power monitor.
    @AppStorage(ModulaEffectsIntensity.storageKey) private var effectsRaw = ModulaEffectsIntensity.fallback.rawValue

    private var running: Bool { animated && !ModulaEffectGate.reduceMotion(reduceMotion) && !ModulaPowerMonitor.shared.lowPower
        && ModulaEffectsIntensity.stored(effectsRaw) != .off && phase == .active && visible }

    var body: some View {
        let dark = scheme == .dark
        let palette = paletteOverride ?? SpectralRibbonPalette(accent: accent, dark: dark)
        ZStack {
            LinearGradient(colors: palette.base, startPoint: .top, endPoint: .bottom)
            // Static blooms (no per-frame cost) give the ribbons a soft glow to sit in.
            EllipticalGradient(colors: [palette.bloom.opacity(dark ? 0.55 : 0.35), .clear],
                               center: UnitPoint(x: 0.25, y: 0.42), startRadiusFraction: 0, endRadiusFraction: 0.6)
            EllipticalGradient(colors: [palette.bloom2.opacity(dark ? 0.40 : 0.28), .clear],
                               center: UnitPoint(x: 0.85, y: 0.65), startRadiusFraction: 0, endRadiusFraction: 0.55)
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !running)) { context in
                    canvas(time: running ? context.date.timeIntervalSinceReferenceDate : Self.stillTime,
                           palette: palette, dark: dark)
                }
            } else {
                canvas(time: Self.stillTime, palette: palette, dark: dark)
            }
            // Vignette: every edge fades into the base, so nothing ends on a hard line.
            // Proportional to the box, so small cards fade as softly as full screens.
            EllipticalGradient(colors: [.clear, .clear, palette.base[1].opacity(palette.vignetteOpacity)],
                               center: .center, startRadiusFraction: 0, endRadiusFraction: 0.72)
        }
        .clipped()
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let stillTime: TimeInterval = 42

    private func canvas(time: TimeInterval, palette: SpectralRibbonPalette, dark: Bool) -> some View {
        Canvas(opaque: false, rendersAsynchronously: true) { ctx, size in
            guard size.width > 1, size.height > 1 else { return }
            let t = time.truncatingRemainder(dividingBy: 10_000) * 0.11
            if dark { ctx.blendMode = .plusLighter }
            let w = size.width, h = size.height
            // Scale bands with the box's area so wide cards and tall screens both look full.
            let unit = (w * h).squareRoot() * 0.8
            for ribbon in Self.ribbons {
                let lines = ribbon.lines
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: palette.ribbon(ribbon.hue)),
                    startPoint: CGPoint(x: 0, y: h * 0.2), endPoint: CGPoint(x: w, y: h * 0.8))
                for i in 0..<lines {
                    let f = Double(i) / Double(lines - 1)
                    let centre = sin(f * .pi)
                    var path = Path()
                    let steps = 44
                    for s in 0...steps {
                        let u = -0.08 + 1.16 * Double(s) / Double(steps)
                        let x = u * w
                        let wave = sin(u * ribbon.k1 + t * ribbon.s1 + ribbon.p)
                            + 0.55 * sin(u * ribbon.k2 - t * ribbon.s2 + f * 1.6)
                        let pinch = 0.55 + 0.45 * sin(u * ribbon.k3 + t * 0.7 + ribbon.p * 2)
                        let y = h * ribbon.y
                            + unit * ribbon.amp * wave
                            + unit * ribbon.width * (f - 0.5) * pinch
                        if s == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    var line = ctx
                    line.opacity = (0.10 + 0.55 * centre) * intensity * (dark ? 1 : 0.85)
                    line.stroke(path, with: shading, lineWidth: 0.7 + 0.5 * centre)
                }
            }
        }
    }

    private struct Ribbon {
        var y: Double, amp: Double, width: Double
        var k1: Double, k2: Double, k3: Double
        var s1: Double, s2: Double, p: Double
        var hue: Int, lines: Int
    }

    private static let ribbons: [Ribbon] = [
        Ribbon(y: 0.40, amp: 0.10, width: 0.34, k1: 4.2, k2: 7.1, k3: 3.3, s1: 1.0, s2: 0.6, p: 0.0, hue: 0, lines: 26),
        Ribbon(y: 0.62, amp: 0.08, width: 0.26, k1: 3.4, k2: 6.0, k3: 4.1, s1: 0.8, s2: 0.9, p: 1.7, hue: 1, lines: 20),
        Ribbon(y: 0.24, amp: 0.06, width: 0.18, k1: 5.0, k2: 8.3, k3: 2.6, s1: 0.6, s2: 0.5, p: 3.1, hue: 2, lines: 14)
    ]
}

struct SpectralRibbonPalette {
    var base: [Color]
    var bloom: Color
    var bloom2: Color
    /// How far the edge vignette closes in.
    var vignetteOpacity: Double
    private let hues: [[Color]]

    /// The scheme ribbons over a caller's base and blooms (the Board's
    /// luminous wallpaper), so the ribbons themselves never fork.
    init(accent: Color, dark: Bool, base: [Color], bloom: Color, bloom2: Color, vignetteOpacity: Double) {
        self.init(accent: accent, dark: dark)
        if base.count >= 2 { self.base = base }
        self.bloom = bloom
        self.bloom2 = bloom2
        self.vignetteOpacity = vignetteOpacity
    }

    init(accent: Color, dark: Bool) {
        vignetteOpacity = dark ? 0.85 : 0.65
        if dark {
            base = [Color(hex: "#07060F"), Color(hex: "#03030A")]
            bloom = Color(hex: "#3B2A8F")
            bloom2 = Color(hex: "#123A5C")
            hues = [[Color(hex: "#7B5CFF"), Color(hex: "#C9B8FF"), Color(hex: "#5AC8FA")],
                    [Color(hex: "#5AC8FA"), Color(hex: "#9F7BFF"), Color(hex: "#FF8AD8")],
                    [accent, Color(hex: "#E4DBFF"), Color(hex: "#7B5CFF")]]
        } else {
            base = [Color(hex: "#F6F5FB"), Color(hex: "#ECEAF6")]
            bloom = Color(hex: "#C9BCFF")
            bloom2 = Color(hex: "#B8E3FF")
            hues = [[Color(hex: "#5B3FE0"), Color(hex: "#8E7BF0"), Color(hex: "#2F8FD8")],
                    [Color(hex: "#2F8FD8"), Color(hex: "#6E54E8"), Color(hex: "#D05AB0")],
                    [accent, Color(hex: "#7A66E0"), Color(hex: "#4A3BC8")]]
        }
    }

    func ribbon(_ i: Int) -> [Color] { hues[i % hues.count] }
}
