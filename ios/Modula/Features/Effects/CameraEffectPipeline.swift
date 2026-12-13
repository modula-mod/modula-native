import CoreImage
import UIKit

// MARK: - P9 Stage 1: the camera effect pipeline
//
// One code path for live frames and stills. The order is fixed:
// built-in filter look, then the spec pipeline (server effects and the
// spec-driven built-ins), then the intensity blend over the original.
// Beauty / portrait / green-screen are camera modes, not colour work —
// the pipeline leaves the pixels alone for those and the engine's
// segmentation path does its job (see StoryCameraEngine).
//
// Video clips record the unfiltered session output (the movie file
// output taps the session, not the processed frames) — that is
// pre-existing behaviour and out of scope for Stage 1. Live preview
// and photo captures both carry the effect.
//
// Value mapping (server spec values are normalised; the renderer maps
// them onto Core Image): brightness -1...1 straight onto
// CIColorControls; contrast and saturation -1...1 onto 1 + value;
// exposure -1...1 onto EV -2...2; temperature -1...1 onto 3000...10000 K
// around a 6500 K neutral; tint -1...1 onto -100...100; highlights and
// shadows onto CIHighlightShadowAdjust; fade onto a dissolved
// CIPhotoEffectFade; vignette onto CIVignette; grain onto a tiled
// noise overlay; sharpen onto CISharpenLuminance; blur onto
// CIGaussianBlur. LUT / overlay / frame steps are asset steps: they are
// validated but not rendered in Stage 1, so an asset-only spec renders
// as the original (its tile shows a glyph, not a thumbnail).
//
// Colour-control ops (brightness / contrast / saturation) and
// temperature / tint accumulate and are applied once at the end; every
// other op applies in step order. The difference from strict step order
// is negligible for grading and keeps the frame cost to two filters.

enum CameraEffectPipeline {
    nonisolated(unsafe) private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Apply an effect to a live frame. Pure Core Image; safe to call
    /// from the camera frame queue.
    nonisolated static func apply(_ effect: CameraEffect, intensity: Double, to ci: CIImage) -> CIImage {
        var image = ci
        if let filterID = effect.filterID, filterID != "none" {
            image = StoryFilterEngine.ciApply(filterID, to: image).cropped(to: ci.extent)
        }
        if let spec = effect.spec {
            image = CameraEffectSpecRenderer.apply(spec, to: image).cropped(to: ci.extent)
        }
        let strength = min(max(intensity, 0), 1)
        if strength < 0.99 {
            image = blend(image, over: ci, strength: strength).cropped(to: ci.extent)
        }
        return image
    }

    /// Dissolve blend of the processed image over the original, the same
    /// trick StoryFilterEngine uses for stills.
    nonisolated static func blend(_ processed: CIImage, over original: CIImage, strength: Double) -> CIImage {
        original.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: processed,
            kCIInputTimeKey: strength,
        ])
    }

    /// Apply an effect to a still, off the main actor. Built-in-only
    /// filters reuse the existing still path; anything with a spec
    /// renders through this pipeline.
    static func apply(_ effect: CameraEffect, intensity: Double, to image: UIImage) async -> UIImage {
        if effect.spec == nil, let filterID = effect.filterID {
            return await StoryFilterEngine.applyAsync(filterID, to: image, intensity: intensity)
        }
        guard let cg = image.cgImage else { return image }
        let source = CIImage(cgImage: cg)
        return await Task.detached(priority: .userInitiated) {
            let output = apply(effect, intensity: intensity, to: source).cropped(to: source.extent)
            guard let rendered = context.createCGImage(output, from: output.extent) else { return image }
            return UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
        }.value
    }

    /// Deterministic sample frame for browser thumbnails: no asset
    /// dependency, so thumbnails render the same on every device.
    static func sampleImage(size: CGSize = CGSize(width: 320, height: 320)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let sky = [UIColor(red: 0.35, green: 0.62, blue: 0.95, alpha: 1).cgColor,
                       UIColor(red: 0.98, green: 0.78, blue: 0.45, alpha: 1).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sky, locations: [0, 1]) else { return }
            cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: size.width * 0.62, y: size.height * 0.12, width: 72, height: 72))
            UIColor(red: 0.25, green: 0.45, blue: 0.3, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: size.height * 0.72, width: size.width, height: size.height * 0.28))
            UIColor(red: 0.9, green: 0.35, blue: 0.3, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: size.width * 0.38, y: size.height * 0.42, width: 76, height: 76))
        }
    }

    /// Thumbnails for every effect that can render one, off the main
    /// actor in one pass. Face / mode effects have no colour work, so
    /// they keep the plain sample and the tile shows their glyph; specs
    /// with no renderable step (asset-only) get no thumbnail and the
    /// tile shows a glyph instead.
    static func thumbnails(for effects: [CameraEffect], sample: UIImage) async -> [String: UIImage] {
        await Task.detached(priority: .utility) {
            var thumbs: [String: UIImage] = [:]
            thumbs.reserveCapacity(effects.count)
            for effect in effects {
                if Task.isCancelled { break }
                switch effect.kind {
                case .filter:
                    if let spec = effect.spec, !spec.hasRenderableSteps { continue }
                    thumbs[effect.id] = await apply(effect, intensity: effect.defaultIntensity, to: sample)
                default:
                    thumbs[effect.id] = sample
                }
            }
            return thumbs
        }.value
    }
}

// MARK: - Spec rendering (server spec ops onto Core Image)

/// Resolves a validated effect spec onto a Core Image. Asset steps
/// (LUT / overlay / frame) are skipped — Stage 1 has no asset pipeline.
/// Unknown ops cannot occur (the spec decoder rejects them), but the
/// renderer still fails closed to the input image.
enum CameraEffectSpecRenderer {
    nonisolated static func apply(_ spec: CameraEffectSpec, to ci: CIImage) -> CIImage {
        var image = ci
        var brightness: Double = 0
        var contrast: Double = 0
        var saturation: Double = 0
        var temperature: Double = 0
        var tint: Double = 0
        var highlights: Double = 0
        var shadows: Double = 0
        var hasColourControls = false
        var hasTemperatureTint = false
        var hasHighlightShadow = false

        for step in spec.steps {
            let value = spec.resolvedValue(for: step)
            switch step.op {
            case .brightness:
                brightness += value
                hasColourControls = true
            case .contrast:
                contrast += value
                hasColourControls = true
            case .saturation:
                saturation += value
                hasColourControls = true
            case .temperature:
                temperature += value
                hasTemperatureTint = true
            case .tint:
                tint += value
                hasTemperatureTint = true
            case .highlights:
                highlights += value
                hasHighlightShadow = true
            case .shadows:
                shadows += value
                hasHighlightShadow = true
            case .exposure:
                image = exposure(image, ev: value * 2).cropped(to: ci.extent)
            case .fade:
                image = fade(image, amount: value).cropped(to: ci.extent)
            case .vignette:
                image = vignette(image, amount: value).cropped(to: ci.extent)
            case .grain:
                image = grain(image, amount: value).cropped(to: ci.extent)
            case .sharpen:
                image = sharpen(image, amount: value).cropped(to: ci.extent)
            case .blur:
                image = blur(image, radius: value).cropped(to: ci.extent)
            case .lut, .overlay, .frame:
                // Asset step: validated but not rendered in Stage 1.
                continue
            }
        }

        if hasColourControls {
            let controls = CIFilter.colorControls()
            controls.inputImage = image
            controls.brightness = Float(brightness)
            controls.contrast = Float(1 + contrast)
            controls.saturation = Float(1 + saturation)
            image = (controls.outputImage ?? image).cropped(to: ci.extent)
        }
        if hasTemperatureTint {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 6500, y: 0)
            // Spec +1 is warm. CITemperatureAndTint cools the frame
            // when the target neutral rises above the source neutral
            // (CI evidence: +1 gave red 0.46 / blue 0.58 on mid grey),
            // so warmth moves the target DOWN toward 3000 K. Duplicate
            // steps are summed and the validator only ranges each one,
            // so clamp the sum: two +1 steps must not ask for -500 K.
            let clampedTemperature = min(max(temperature, -1), 1)
            filter.targetNeutral = CIVector(x: 6500 - clampedTemperature * 3500, y: tint * 100)
            image = (filter.outputImage ?? image).cropped(to: ci.extent)
        }
        if hasHighlightShadow {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            filter.highlightAmount = Float(min(max(1 + highlights, 0), 1))
            filter.shadowAmount = Float(min(max(shadows, -1), 1))
            image = (filter.outputImage ?? image).cropped(to: ci.extent)
        }
        return image
    }

    nonisolated static func exposure(_ ci: CIImage, ev: Double) -> CIImage {
        let filter = CIFilter.exposureAdjust()
        filter.inputImage = ci
        filter.ev = Float(min(max(ev, -2), 2))
        return filter.outputImage ?? ci
    }

    nonisolated static func fade(_ ci: CIImage, amount: Double) -> CIImage {
        guard amount > 0.01 else { return ci }
        let filter = CIFilter.photoEffectFade()
        filter.inputImage = ci
        guard let faded = filter.outputImage else { return ci }
        return CameraEffectPipeline.blend(faded, over: ci, strength: min(max(amount, 0), 1))
    }

    nonisolated static func vignette(_ ci: CIImage, amount: Double) -> CIImage {
        guard amount > 0.01 else { return ci }
        let filter = CIFilter.vignette()
        filter.inputImage = ci
        filter.intensity = Float(min(max(amount * 2, 0), 2))
        filter.radius = 1.6
        return filter.outputImage ?? ci
    }

    /// Film grain: a tiled random-noise layer composited over the frame
    /// at low opacity. The noise tile is a recipe, not pixels — creating
    /// it is cheap, so no cache is needed even on the frame queue.
    nonisolated static func grain(_ ci: CIImage, amount: Double) -> CIImage {
        guard amount > 0.01 else { return ci }
        let extent = ci.extent
        guard let noise = CIFilter.randomGenerator().outputImage else { return ci }
        let tile = noise.cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let tiler = CIFilter(name: "CIAffineTile")
        tiler?.setValue(tile, forKey: kCIInputImageKey)
        tiler?.setValue(NSValue(cgAffineTransform: .identity), forKey: kCIInputTransformKey)
        guard let tiled = tiler?.outputImage?.cropped(to: extent) else { return ci }
        // Opaque noise, dissolved in. Setting alpha to 0.18 while the
        // random RGB stayed full-range broke premultiplication, so
        // source-over brightened the whole frame far beyond the grain
        // amount (mid grey moved 0.17 at full grain in CI).
        let opaque = tiled.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        return CameraEffectPipeline.blend(opaque, over: ci, strength: min(max(amount * 0.18, 0), 0.18))
            .cropped(to: extent)
    }

    nonisolated static func sharpen(_ ci: CIImage, amount: Double) -> CIImage {
        guard amount > 0.01 else { return ci }
        let filter = CIFilter.sharpenLuminance()
        filter.inputImage = ci
        filter.sharpness = Float(min(max(amount * 2, 0), 2))
        return filter.outputImage ?? ci
    }

    nonisolated static func blur(_ ci: CIImage, radius: Double) -> CIImage {
        guard radius > 0.01 else { return ci }
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = ci
        filter.radius = Float(min(max(radius, 0), 20))
        return filter.outputImage ?? ci
    }
}
