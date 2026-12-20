import SwiftUI
import XCTest
@testable import Modula

@MainActor
final class AppearanceExperienceTests: XCTestCase {
    func testNamedAccentsRoundTripThroughLiveColour() {
        let defaults = UserDefaults(suiteName: "appearance.experience.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults)
        for accent in AppearanceStore.Accent.allCases {
            store.selectNamedAccent(accent)
            XCTAssertNil(store.customAccentHex)
            XCTAssertEqual(store.accentTitle, accent.title)
            XCTAssertEqual(AppearanceStore.normalizedHex(accent.hex), accent.hex.uppercased())
            let painted = AppearanceStore.hex(from: accent.color)
            XCTAssertEqual(painted, accent.hex.uppercased(), accent.rawValue)
            XCTAssertEqual(AppearanceStore.hex(from: store.liveAccent), accent.hex.uppercased())
        }
    }

    func testCustomAccentStaysLocalAndResetClearsIt() {
        let defaults = UserDefaults(suiteName: "appearance.custom.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults)
        store.theme = .light
        store.brandWordmark = .moliboos
        store.selectCustomAccent(hex: "d66056")
        XCTAssertEqual(store.customAccentHex, "#D66056")
        XCTAssertEqual(store.accentTitle, "Custom")
        XCTAssertEqual(AppearanceStore.hex(from: store.liveAccent), "#D66056")
        store.selectCustomAccent(hex: "nope")
        XCTAssertEqual(store.customAccentHex, "#D66056")
        store.flushPendingSave() // writes debounce 200 ms

        let restored = AppearanceStore(defaults: defaults)
        XCTAssertEqual(restored.theme, .light)
        XCTAssertEqual(restored.brandWordmark, .moliboos)
        XCTAssertEqual(restored.customAccentHex, "#D66056")

        restored.reset()
        XCTAssertNil(restored.customAccentHex)
        XCTAssertEqual(restored.theme, .system)
        XCTAssertEqual(restored.brandWordmark, .modula)
        XCTAssertEqual(restored.accent, .modulaTeal)
    }

    func testLegacyAppearanceBlobIgnoresMissingCustomAccent() {
        let defaults = UserDefaults(suiteName: "appearance.legacy.\(UUID().uuidString)")!
        let legacy = """
        {"theme":"dark","darkStyle":"oled","accent":"coral","fontFamily":"system","textSize":"standard","appIcon":"default","density":"standard","motion":"standard","haptics":"standard","contrastTransparency":"standard","iconStyle":"balanced","interfaceShape":"balanced","moduleBranding":"blend"}
        """.data(using: .utf8)!
        defaults.set(legacy, forKey: "modula.native.appearance.v2")
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.theme, .dark)
        XCTAssertEqual(store.accent, .coral)
        XCTAssertNil(store.customAccentHex)
        XCTAssertEqual(store.brandWordmark, .modula)
        XCTAssertEqual(store.accentTitle, "Coral")
    }

    // MARK: - Hero glyph contrast (M07)
    //
    // Written and unexecuted on the VPS; the Friday Mac run is the first
    // execution. Ratios below were computed independently from the source hex
    // values with the WCAG relative-luminance formula before being written here.

    private func heroRGB(_ hex: String) -> SettingsHeroContrast.RGB {
        let value = UInt64(hex.dropFirst(), radix: 16)!
        return SettingsHeroContrast.RGB(
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255
        )
    }

    func testHeroContrastFormulaMatchesKnownRatios() {
        let white = SettingsHeroContrast.RGB.white
        XCTAssertEqual(white.contrast(with: .black), 21, accuracy: 0.001)
        XCTAssertEqual(white.contrast(with: white), 1, accuracy: 0.001)
        // The old fixed white glyph, even before the 0.45 fade over glass.
        XCTAssertEqual(heroRGB("#369CAA").contrast(with: white), 3.23, accuracy: 0.01)
        XCTAssertEqual(heroRGB("#FFFF00").contrast(with: white), 1.07, accuracy: 0.01)
        XCTAssertEqual(heroRGB("#FFFFFF").contrast(with: white), 1.00, accuracy: 0.01)
    }

    func testEveryNamedAccentKeepsTheWhiteGlyphAtFourAndAHalfOrBetter() {
        // Weakest end of the opaque gradient, per named accent in source order:
        // teal, ocean, violet, coral, moss and graphite are deepened only where
        // they need it, so the four that started below 4.5 land on it and the
        // rest keep their own colour.
        let expected: [AppearanceStore.Accent: Double] = [
            .modulaTeal: 4.50, .ocean: 4.50, .violet: 5.16,
            .coral: 4.50, .moss: 4.50, .graphite: 4.97,
        ]
        for accent in AppearanceStore.Accent.allCases {
            let palette = SettingsHeroContrast.palette(for: heroRGB(accent.hex))
            XCTAssertEqual(palette.glyph, .white, accent.rawValue)
            XCTAssertGreaterThanOrEqual(palette.minimumContrast, 4.5, accent.rawValue)
            XCTAssertEqual(palette.minimumContrast, expected[accent]!, accuracy: 0.01, accent.rawValue)
            // The gradient never lightens back toward the glyph.
            XCTAssertLessThanOrEqual(palette.bottom.luminance, palette.top.luminance, accent.rawValue)
        }
        // An accent already past the target is painted exactly as chosen.
        XCTAssertEqual(SettingsHeroContrast.palette(for: heroRGB("#7656D6")).top, heroRGB("#7656D6"))
    }

    func testLightCustomAccentsStayTheirOwnColourWithABlackGlyph() {
        for (hex, weakest) in [("#FFFFFF", 21.00), ("#FFFF00", 19.56), ("#00FF00", 15.30), ("#FEFEFE", 20.82)] {
            let palette = SettingsHeroContrast.palette(for: heroRGB(hex))
            XCTAssertEqual(palette.glyph, .black, hex)
            XCTAssertEqual(palette.bottom, heroRGB(hex), "the picked colour is not muddied: \(hex)")
            XCTAssertEqual(palette.minimumContrast, weakest, accuracy: 0.01, hex)
            XCTAssertGreaterThanOrEqual(palette.top.luminance, palette.bottom.luminance, hex)
        }
        let black = SettingsHeroContrast.palette(for: heroRGB("#000000"))
        XCTAssertEqual(black.glyph, .white)
        XCTAssertEqual(black.minimumContrast, 21, accuracy: 0.001)
    }

    func testNoColourFromTheWheelFallsBelowTarget() {
        // The wheel is unrestricted, so sample the whole cube rather than the
        // colours someone thought to list. Both targets, both glyph branches.
        for increased in [false, true] {
            let target = increased ? 7.0 : 4.5
            var glyphs = Set<String>()
            for red in stride(from: 0, through: 255, by: 15) {
                for green in stride(from: 0, through: 255, by: 15) {
                    for blue in stride(from: 0, through: 255, by: 15) {
                        let accent = SettingsHeroContrast.RGB(
                            red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255
                        )
                        let palette = SettingsHeroContrast.palette(for: accent, increasedContrast: increased)
                        glyphs.insert(palette.glyph == .white ? "white" : "black")
                        XCTAssertGreaterThanOrEqual(
                            palette.minimumContrast, target,
                            "rgb(\(red), \(green), \(blue)) increased=\(increased)"
                        )
                    }
                }
            }
            XCTAssertEqual(glyphs, ["white", "black"], "the sample must exercise both branches")
        }
    }

    func testIncreasedContrastDeepensTheTileInsteadOfChangingTheGlyph() {
        let standard = SettingsHeroContrast.palette(for: heroRGB("#369CAA"))
        let increased = SettingsHeroContrast.palette(for: heroRGB("#369CAA"), increasedContrast: true)
        XCTAssertEqual(increased.glyph, .white)
        XCTAssertGreaterThanOrEqual(increased.minimumContrast, 7.0)
        XCTAssertLessThan(increased.top.luminance, standard.top.luminance)
        // A light accent already clears 7:1 with a black glyph, so increased
        // contrast does not repaint it.
        XCTAssertEqual(
            SettingsHeroContrast.palette(for: heroRGB("#FFFF00"), increasedContrast: true),
            SettingsHeroContrast.palette(for: heroRGB("#FFFF00"))
        )
    }

    func testLiveAccentColourResolvesThroughTheSamePalette() {
        // The view hands over a SwiftUI colour, not components, so pin that wire:
        // a named accent and a custom wheel colour must land on the palette their
        // hex values produce.
        XCTAssertEqual(
            SettingsHeroContrast.palette(for: Color(hex: "#369CAA")).minimumContrast,
            SettingsHeroContrast.palette(for: heroRGB("#369CAA")).minimumContrast,
            accuracy: 0.01
        )
        XCTAssertEqual(SettingsHeroContrast.palette(for: Color(hex: "#FFFFFF")).glyph, .black)
    }
}

/// M01: Haptics Off silences switches and sensory feedback; a switch tick
/// needs a real user flip. Physical output still needs the device check.
@MainActor
final class HapticGateTests: XCTestCase {
    func testOffBlocksEveryIntensityPath() {
        XCTAssertFalse(HapticGate.allows(.off))
        XCTAssertFalse(HapticGate.shouldPlay(intensity: .off, condition: true))
        XCTAssertFalse(HapticGate.shouldPlay(intensity: .off, condition: false))
        XCTAssertFalse(HapticGate.userToggleShouldTick(old: false, new: true, intensity: .off))
        XCTAssertFalse(HapticGate.userToggleShouldTick(old: true, new: false, intensity: .off))
    }

    func testLightStandardStrongAllow() {
        for intensity in [AppearanceStore.HapticIntensity.light, .standard, .strong] {
            XCTAssertTrue(HapticGate.allows(intensity), "\(intensity)")
            XCTAssertTrue(HapticGate.shouldPlay(intensity: intensity, condition: true), "\(intensity)")
            XCTAssertTrue(HapticGate.userToggleShouldTick(old: false, new: true, intensity: intensity), "\(intensity)")
            XCTAssertTrue(HapticGate.userToggleShouldTick(old: true, new: false, intensity: intensity), "\(intensity)")
        }
    }

    func testCallerConditionStillApplies() {
        // e.g. the Moliboo hub's own haptics toggle on top of the setting.
        for intensity in AppearanceStore.HapticIntensity.allCases {
            XCTAssertFalse(HapticGate.shouldPlay(intensity: intensity, condition: false), "\(intensity)")
        }
    }

    func testNoChangeSetterNeverTicks() {
        for intensity in AppearanceStore.HapticIntensity.allCases {
            XCTAssertFalse(HapticGate.userToggleShouldTick(old: true, new: true, intensity: intensity), "\(intensity)")
            XCTAssertFalse(HapticGate.userToggleShouldTick(old: false, new: false, intensity: intensity), "\(intensity)")
        }
    }

    func testEveryIntensityIsCovered() {
        XCTAssertEqual(Set(AppearanceStore.HapticIntensity.allCases), [.off, .light, .standard, .strong])
    }
}

/// Find 218: the shared glass kit's accessibility resolver. The drawing
/// itself (opaque fill, regular-not-clear glass, border strength) is a
/// phone check; what is pinned here is that no combination of the system
/// settings and Modula's own choice is dropped or switched off.
@MainActor
final class ModulaGlassAccessibilityTests: XCTestCase {
    func testTruthTableHonoursBothSources() {
        // Every combination, spelled out rather than recomputed: system
        // Reduce Transparency x system contrast x the in-app choice.
        let table: [(systemReduceTransparency: Bool, systemContrast: ColorSchemeContrast,
                     inApp: AppearanceStore.ContrastTransparency,
                     opaque: Bool, increasedContrast: Bool)] = [
            (false, .standard, .standard, false, false),
            (false, .standard, .higherContrast, false, true),
            (false, .standard, .reduceTransparency, true, false),
            (false, .increased, .standard, false, true),
            (false, .increased, .higherContrast, false, true),
            // Conflicting: system increased contrast, in-app Reduce
            // Transparency. Both are honoured, neither wins outright.
            (false, .increased, .reduceTransparency, true, true),
            (true, .standard, .standard, true, false),
            // Conflicting the other way: system Reduce Transparency,
            // in-app Higher Contrast — opaque, and still bordered.
            (true, .standard, .higherContrast, true, true),
            (true, .standard, .reduceTransparency, true, false),
            (true, .increased, .standard, true, true),
            (true, .increased, .higherContrast, true, true),
            (true, .increased, .reduceTransparency, true, true),
        ]
        XCTAssertEqual(table.count, 2 * 2 * AppearanceStore.ContrastTransparency.allCases.count)
        for row in table {
            let resolved = ModulaGlassAccessibility.resolve(
                systemReduceTransparency: row.systemReduceTransparency,
                systemContrast: row.systemContrast,
                inApp: row.inApp)
            XCTAssertEqual(resolved,
                           ModulaGlassAccessibility(opaque: row.opaque, increasedContrast: row.increasedContrast),
                           "systemRT=\(row.systemReduceTransparency) systemContrast=\(row.systemContrast) inApp=\(row.inApp)")
        }
    }

    func testInAppStandardNeverSwitchesASystemSettingOff() {
        XCTAssertTrue(ModulaGlassAccessibility.resolve(systemReduceTransparency: true, systemContrast: .standard, inApp: .standard).opaque)
        XCTAssertTrue(ModulaGlassAccessibility.resolve(systemReduceTransparency: false, systemContrast: .increased, inApp: .standard).increasedContrast)
    }

    func testUninjectedEnvironmentIsStandard() {
        // Previews and tests that never go through AppGateHost keep the
        // system-only answer instead of inheriting a stray choice.
        XCTAssertEqual(EnvironmentValues().modulaContrastTransparency, .standard)
    }

    func testIncreasedContrastBorderIsOneTunableConstant() {
        XCTAssertEqual(ModulaGlassAccessibility.increasedContrastBorderOpacity, 0.4)
        XCTAssertEqual(ModulaGlassAccessibility.increasedContrastBorderWidth, 1)
    }

    /// Spaces (2026-12-14): a text panel is regular Liquid Glass, never
    /// clear glass over the feed and never material under glass. Controls
    /// keep the user's Clear choice exactly as before.
    func testClearGlassNeverCarriesReadableText() {
        XCTAssertTrue(ModulaGlassAccessibility.usesClearGlass(
            intensity: .clear, increasedContrast: false, neverClear: false))
        XCTAssertFalse(ModulaGlassAccessibility.usesClearGlass(
            intensity: .clear, increasedContrast: false, neverClear: true),
            "Readable rows got clear glass")
        XCTAssertFalse(ModulaGlassAccessibility.usesClearGlass(
            intensity: .clear, increasedContrast: true, neverClear: false))
        for intensity in [ModulaGlassIntensity.standard, .frosted] {
            XCTAssertFalse(ModulaGlassAccessibility.usesClearGlass(
                intensity: intensity, increasedContrast: false, neverClear: false))
        }
    }
}

/// 2026-12-12 blur + themes overhaul. Ratios were computed independently
/// from the hex values below (WCAG relative luminance) before being
/// written here; the drawing itself is a phone check.
@MainActor
final class AppearanceCanvasTests: XCTestCase {
    /// canvas, surface, elevated, primary, secondary, secondary HC, tertiary
    private let expected: [(name: String, scheme: ColorScheme,
                            light: AppearanceStore.LightStyle, dark: AppearanceStore.DarkStyle,
                            hexes: [String])] = [
        ("light", .light, .standard, .standard,
         ["#F6F8FA", "#FFFFFF", "#E9EEF2", "#11161B", "#4E5A63", "#333E47", "#5F6D78"]),
        ("paper", .light, .paper, .standard,
         ["#FAF6EE", "#FFFCF5", "#F0E7D8", "#221C13", "#5C5140", "#403727", "#6E624D"]),
        ("standard", .dark, .standard, .standard,
         ["#16181D", "#1E2128", "#282D36", "#F2F4F7", "#B7BFC9", "#D3DAE2", "#929DAB"]),
        ("dim", .dark, .standard, .dim,
         ["#1D242E", "#26303C", "#313D4B", "#EEF2F6", "#C0CAD5", "#DCE4EC", "#A2B1BF"]),
        ("oled", .dark, .standard, .oled,
         ["#000000", "#0D0E10", "#17191D", "#FFFFFF", "#B9BEC6", "#D8DCE2", "#8E959F"]),
        ("midnight", .dark, .standard, .midnight,
         ["#0B1220", "#121C30", "#1A2740", "#EEF3FF", "#B2C2E0", "#D6E0F2", "#8A9CC0"]),
        ("forest", .dark, .standard, .forest,
         ["#0D1712", "#14211A", "#1C2E23", "#EDF5EE", "#B1C6B5", "#D7E6DA", "#879D8C"]),
        ("plum", .dark, .standard, .plum,
         ["#191118", "#221822", "#2E2130", "#F7EEF4", "#CFB6C8", "#E8D7E3", "#A68BA0"]),
    ]

    private func palette(_ row: (name: String, scheme: ColorScheme,
                                 light: AppearanceStore.LightStyle, dark: AppearanceStore.DarkStyle,
                                 hexes: [String]), increased: Bool = false) -> ModulaPalette {
        ModulaPalette.resolve(scheme: row.scheme, light: row.light, dark: row.dark,
                              accent: Color(hex: "#369CAA"), increasedContrast: increased)
    }

    func testEveryCanvasResolvesItsOwnOpaquePalette() {
        XCTAssertEqual(expected.count,
                       AppearanceStore.LightStyle.allCases.count + AppearanceStore.DarkStyle.allCases.count)
        for row in expected {
            let p = palette(row)
            XCTAssertEqual([p.canvas, p.surface, p.elevated, p.primary, p.secondary, p.tertiary]
                            .map(AppearanceStore.hex(from:)),
                           [row.hexes[0], row.hexes[1], row.hexes[2], row.hexes[3], row.hexes[4], row.hexes[6]],
                           row.name)
            // Higher contrast is a real change on every canvas, not a no-op.
            let hc = palette(row, increased: true)
            XCTAssertEqual(AppearanceStore.hex(from: hc.secondary), row.hexes[5], row.name)
            XCTAssertNotEqual(hc.separator, p.separator, row.name)
        }
    }

    func testStandardDimAndOLEDareThreeDifferentCanvases() {
        let canvases = [AppearanceStore.DarkStyle.standard, .dim, .oled].map {
            AppearanceStore.hex(from: ModulaPalette.resolve(scheme: .dark, light: .standard, dark: $0,
                                                             accent: .teal).canvas)
        }
        XCTAssertEqual(canvases, ["#16181D", "#1D242E", "#000000"])
        XCTAssertEqual(Set(canvases).count, 3, "Standard was the system background: identical to OLED")
    }

    func testTextClearsFourAndAHalfOnEverySurfaceOfEveryCanvas() {
        for row in expected {
            for text in row.hexes[3...6] {
                for background in row.hexes[0...2] {
                    XCTAssertGreaterThanOrEqual(AppearanceStore.contrastRatio(text, background) ?? 0, 4.5,
                                                "\(row.name) \(text) on \(background)")
                }
            }
        }
    }

    func testNamedAccentsClearThreeOnTheBoundingCanvases() {
        XCTAssertEqual(AppearanceStore.accentCanvases, ["#FFFFFF", "#FAF6EE", "#1D242E"])
        for accent in AppearanceStore.Accent.allCases {
            XCTAssertTrue(AppearanceStore.isReadableAccent(hex: accent.hex), accent.rawValue)
            for canvas in expected.map({ $0.hexes[0] }) {
                XCTAssertGreaterThanOrEqual(AppearanceStore.contrastRatio(accent.hex, canvas) ?? 0, 3.0,
                                            "\(accent.rawValue) on \(canvas)")
            }
        }
        // The tightest pair in the whole set, named rather than rounded away.
        XCTAssertEqual(AppearanceStore.contrastRatio("#369CAA", "#FAF6EE") ?? 0, 3.00, accuracy: 0.01)
    }

    func testBlurBaseIsTheThemeColourOnEveryCanvas() {
        for row in expected {
            let p = palette(row)
            XCTAssertEqual(ModulaEdgeBlurBase.canvas.color(in: p), p.canvas, row.name)
            XCTAssertEqual(ModulaEdgeBlurBase.surface.color(in: p), p.surface, row.name)
            XCTAssertEqual(ModulaEdgeBlurBase.elevated.color(in: p), p.elevated, row.name)
            XCTAssertEqual(AppearanceStore.hex(from: ModulaEdgeBlurBase.canvas.color(in: p)), row.hexes[0], row.name)
        }
        XCTAssertEqual(ModulaEdgeBlurBase.custom(.red).color(in: palette(expected[0])), .red)
    }

    func testBlurColourNeverLeavesBeforeTheMaterial() {
        for increased in [false, true] {
            let material = ModulaEdgeBlurRamp.materialStops(increasedContrast: increased)
            let base = ModulaEdgeBlurRamp.baseStops(increasedContrast: increased)
            XCTAssertEqual(material.count, base.count)
            XCTAssertGreaterThanOrEqual(base.first!.opacity, 0.9, "the edge is the canvas")
            for (m, b) in zip(material, base) {
                XCTAssertEqual(m.location, b.location)
                // Normalised to their own edge opacities: the old tint
                // decayed faster, which is exactly the grey band.
                XCTAssertGreaterThanOrEqual(b.opacity / base.first!.opacity + 0.0001,
                                            m.opacity / material.first!.opacity)
            }
            XCTAssertEqual(base.last!.opacity, 0, accuracy: 0.0001)
            XCTAssertEqual(material.last!.opacity, 0, accuracy: 0.0001)
        }
        // Increased contrast: fully the base at the edge, half the frost.
        XCTAssertEqual(ModulaEdgeBlurRamp.baseStops(increasedContrast: true).first?.opacity, 1)
        XCTAssertEqual(ModulaEdgeBlurRamp.materialStops(increasedContrast: true).first?.opacity, 0.5)
        // Reduce Transparency: solid at the edge, still no hard line.
        XCTAssertEqual(ModulaEdgeBlurRamp.solidStops.first?.opacity, 1)
        XCTAssertEqual(ModulaEdgeBlurRamp.solidStops.last?.opacity, 0)
        // A hold keeps the ramp's own edge opacity, not a forced 1.
        XCTAssertEqual(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.baseStops(), solid: 0.45).first?.opacity,
                       ModulaEdgeBlurRamp.baseStops().first?.opacity)
    }

    func testOldBlobWithoutLightStyleAndUnknownCanvasKeepEveryOtherChoice() {
        func store(_ json: String) -> AppearanceStore {
            let defaults = UserDefaults(suiteName: "appearance.canvas.\(UUID().uuidString)")!
            defaults.set(json.data(using: .utf8)!, forKey: "modula.native.appearance.v2")
            return AppearanceStore(defaults: defaults)
        }
        let tail = #""accent":"coral","fontFamily":"editorial","textSize":"large","appIcon":"default","density":"compact","motion":"calm","haptics":"strong","contrastTransparency":"higherContrast","iconStyle":"filled","interfaceShape":"soft","moduleBranding":"blend"}"#
        let old = store(#"{"theme":"dark","darkStyle":"dim","# + tail)
        XCTAssertEqual(old.darkStyle, .dim)
        XCTAssertEqual(old.lightStyle, .standard)
        XCTAssertEqual(old.accent, .coral)

        let future = store(#"{"theme":"dark","darkStyle":"aurora","lightStyle":"linen","# + tail)
        XCTAssertEqual(future.darkStyle, .standard, "an unknown canvas falls back alone")
        XCTAssertEqual(future.lightStyle, .standard)
        XCTAssertEqual(future.theme, .dark)
        XCTAssertEqual(future.accent, .coral)
        XCTAssertEqual(future.fontFamily, .editorial)
        XCTAssertEqual(future.density, .compact)
        XCTAssertEqual(future.haptics, .strong)
    }

    func testEveryCanvasRoundTripsAndResetClearsTheSeparateDials() {
        let defaults = UserDefaults(suiteName: "appearance.roundtrip.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults)
        for dark in AppearanceStore.DarkStyle.allCases {
            for light in AppearanceStore.LightStyle.allCases {
                store.darkStyle = dark; store.lightStyle = light; store.flushPendingSave()
                let restored = AppearanceStore(defaults: defaults)
                XCTAssertEqual(restored.darkStyle, dark)
                XCTAssertEqual(restored.lightStyle, light)
            }
        }
        defaults.set("frosted", forKey: ModulaGlassIntensity.storageKey)
        defaults.set("off", forKey: ModulaEffectsIntensity.storageKey)
        defaults.set("compact", forKey: ModulaGridSize.storageKey)
        defaults.set(false, forKey: ModulaReadableWidthPreference.storageKey)
        store.reset()
        XCTAssertEqual(store.darkStyle, .standard)
        XCTAssertEqual(store.lightStyle, .standard)
        for key in [ModulaGlassIntensity.storageKey, ModulaEffectsIntensity.storageKey,
                    ModulaGridSize.storageKey, ModulaReadableWidthPreference.storageKey] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    func testFocusedRoutesLandOnTheOnePageAndFontLabelsAreHonest() {
        XCTAssertNil(AppearanceSettingsView.anchor(for: .root))
        XCTAssertEqual(AppearanceSettingsView.anchor(for: .darkStyle), "appearance.theme")
        XCTAssertEqual(AppearanceSettingsView.anchor(for: .contrastTransparency), "appearance.contrastTransparency")
        XCTAssertEqual(AppearanceSettingsView.anchor(for: .moduleBranding), "appearance.moduleBranding")
        XCTAssertEqual(AppearanceSettingsView.fontLabel(.humanist), "Humanist (System)")
        XCTAssertEqual(AppearanceSettingsView.fontLabel(.geometric), "Geometric (Rounded)")
    }
}

/// Review blockers on #708: the palette resolves at the leaf, every root
/// is injected, and a custom edge blur never stacks on Apple's. The
/// drawing is a phone check; the resolver is pure and pinned here, and
/// the root/edge wiring is pinned by source structure (the pattern
/// N4ETests uses for entitlements), because no unit test can mount the
/// toast window or read a scroll edge effect back.
@MainActor
final class ModulaPaletteRootTests: XCTestCase {
    private func source(_ relative: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(relative))
    }

    func testForcedDarkLeafInALightAppGetsTheChosenDarkCanvas() {
        // Paper app, Plum dark choice: Reels/calls/Stories force dark, so
        // their opaque glass is Plum's surface, never near-white Paper.
        let selection = ModulaPaletteSelection(light: .paper, dark: .plum, accent: Color(hex: "#369CAA"))
        let forcedDark = selection.palette(scheme: .dark)
        XCTAssertEqual(AppearanceStore.hex(from: forcedDark.canvas), "#191118")
        XCTAssertEqual(AppearanceStore.hex(from: forcedDark.surface), "#221822")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .light).canvas), "#FAF6EE")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .light).surface), "#FFFCF5")
    }

    func testEverySelectionResolvesByLeafSchemeAlone() {
        for light in AppearanceStore.LightStyle.allCases {
            for dark in AppearanceStore.DarkStyle.allCases {
                let selection = ModulaPaletteSelection(light: light, dark: dark, accent: .teal)
                XCTAssertEqual(selection.palette(scheme: .light),
                               ModulaPalette.resolve(scheme: .light, light: light, dark: dark, accent: .teal),
                               "\(light)/\(dark) light leaf")
                XCTAssertEqual(selection.palette(scheme: .dark),
                               ModulaPalette.resolve(scheme: .dark, light: light, dark: dark, accent: .teal),
                               "\(light)/\(dark) dark leaf")
                XCTAssertNotEqual(selection.palette(scheme: .light).canvas,
                                  selection.palette(scheme: .dark).canvas)
            }
        }
    }

    func testContrastStateTravelsWithTheLeaf() {
        let selection = ModulaPaletteSelection(light: .paper, dark: .dim, accent: .teal)
        // Either source picks the high-contrast tokens, in the leaf's scheme.
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .dark, inApp: .higherContrast).secondary), "#DCE4EC")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .dark, systemContrast: .increased).secondary), "#DCE4EC")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .light, inApp: .higherContrast).secondary), "#403727")
        // Reduce Transparency is opacity, not contrast: standard tokens.
        XCTAssertEqual(selection.palette(scheme: .dark, inApp: .reduceTransparency),
                       selection.palette(scheme: .dark))
        XCTAssertNotEqual(selection.palette(scheme: .dark, inApp: .higherContrast).separator,
                          selection.palette(scheme: .dark).separator)
    }

    func testUninjectedFallbackIsSchemeCorrectNotLight() {
        XCTAssertEqual(AppearanceStore.hex(from: ModulaPaletteSelection.standard.palette(scheme: .dark).canvas), "#16181D")
        XCTAssertEqual(AppearanceStore.hex(from: ModulaPaletteSelection.standard.palette(scheme: .light).canvas), "#F6F8FA")
    }

    func testSelectionFromTheStoreCarriesBothCanvasesAndTheLiveAccent() {
        let defaults = UserDefaults(suiteName: "appearance.roots.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults)
        store.lightStyle = .paper; store.darkStyle = .oled; store.selectCustomAccent(hex: "d66056")
        let selection = ModulaPaletteSelection(store: store)
        XCTAssertEqual(selection.light, .paper)
        XCTAssertEqual(selection.dark, .oled)
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .dark).canvas), "#000000")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .light).accent), "#D66056")
    }

    func testEveryRootIsInjectedAndNoLeafReadsARootResolvedPalette() throws {
        let app = try source("Modula/App/ModulaApp.swift")
        let call = try XCTUnwrap(app.range(of: "CallOverlayHost()"))
        let injection = try XCTUnwrap(app.range(of: ".modulaAppearanceEnvironment(environment.appearance)"))
        XCTAssertGreaterThan(injection.lowerBound, call.lowerBound,
                             "the injection must sit above (after) the call overlay")
        XCTAssertTrue(app.contains("ModulaLiveAppearance.shared.store = environment.appearance"))
        XCTAssertTrue(try source("Modula/Features/Browser/ModulaInAppBrowser.swift")
            .contains(".modulaAppearanceEnvironment(environment.appearance, appliesPreferredColorScheme: true)"))
        // The island surface used to be the second UIHostingController
        // root (a separate toast window). The 2026-12-19 rewrite mounts
        // it in the app's own window instead: RootView hosts
        // ModulaIslandHost, and the island file builds no hosting
        // controller root of its own — the browser's is the only one.
        XCTAssertTrue(try source("Modula/App/RootView.swift").contains("ModulaIslandHost()"))
        XCTAssertFalse(try source("Modula/DesignSystem/Glass/ModulaIslandBanner.swift")
            .contains("UIHostingController(rootView:"))
        for relative in ["Modula/DesignSystem/Glass/ModulaGlass.swift",
                         "Modula/DesignSystem/Glass/ModulaEdgeBlur.swift",
                         "Modula/Core/AppGate/AppGateHost.swift"] {
            let text = try source(relative)
            XCTAssertFalse(text.contains("@Environment(\\.modulaPalette)"), relative)
            XCTAssertFalse(text.contains(".environment(\\.modulaPalette,"), relative)
        }
        XCTAssertTrue(try source("Modula/DesignSystem/Glass/ModulaGlass.swift").contains("@ModulaLivePalette"))
        XCTAssertTrue(try source("Modula/DesignSystem/Glass/ModulaEdgeBlur.swift").contains("@ModulaLivePalette"))
    }

    func testCustomEdgesHideTheSystemEffectOnTheirEdge() throws {
        let share = try source("Modula/Features/UniversalShare/ModulaShareSheet.swift")
        // Redesigned share sheet: the people picker carries the soft
        // system edge and no custom edge anywhere in the file, so an
        // edge can never get both effects.
        XCTAssertTrue(share.contains(".modulaSoftScrollEdge()"), "share: soft edge")
        XCTAssertFalse(share.contains("modulaCustomScrollEdge"), "share: never both")
        let versions = try source("Modula/Features/ProductHub/ModuleDetail/ModuleVersionsSection.swift")
        XCTAssertTrue(versions.contains(".modulaCustomScrollEdge(.bottom)"), "version confirm bar")
        let composer = try source("Modula/DesignSystem/AdvancedInteraction/ModulaComposerMediaPanel.swift")
        XCTAssertTrue(composer.contains(".modulaCustomScrollEdge(.top)"), "emoji pinned header")
    }

    // MARK: - Downloadable themes

    private func themeJSON(version: String = "1.0.0") -> String {
        """
        {"schema":"modula.theme.1","id":"digital.modula.themes.north-sea","version":"\(version)","themeAPI":1,
         "name":{"en-GB":"North Sea","ro":"Marea Nordului"},
         "summary":{"en-GB":"Deep teal water and sea-glass light."},
         "accent":"#2F7F8C","onAccent":"#FFFFFF",
         "light":{"canvas":"#EEF5F6","surface":"#FFFFFF","elevated":"#DEECEE","textPrimary":"#10242A","textSecondary":"#3E5A61","textSecondaryHighContrast":"#243E45","textTertiary":"#506C73"},
         "dark":{"canvas":"#0C1B20","surface":"#14282F","elevated":"#172E37","textPrimary":"#EAF5F7","textSecondary":"#B9D2D8","textSecondaryHighContrast":"#D8E9ED","textTertiary":"#93B3BB"}}
        """
    }

    private func temporaryThemeStore() -> DownloadedThemeStore {
        DownloadedThemeStore(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("themes-\(UUID().uuidString)", isDirectory: true))
    }

    @discardableResult
    private func installTheme(_ store: DownloadedThemeStore, version: String = "1.0.0") throws -> Data {
        let data = Data(themeJSON(version: version).utf8)
        try store.install(data: data, expectedSHA256: DownloadedThemeStore.sha256(data),
                          expectedID: "digital.modula.themes.north-sea", expectedVersion: version,
                          trustVerified: true, revoked: false)
        return data
    }

    func testThemeValidatorAcceptsTheFirstPackageAndFailsClosedOnBadTokens() throws {
        let theme = try DownloadedThemeValidator.decode(Data(themeJSON().utf8))
        XCTAssertEqual(theme.displayName, "North Sea")
        XCTAssertEqual(theme.dark.canvas, "#0C1B20")
        // Unknown token (a theme may never repaint danger), unreadable
        // text, a dark "light" canvas, a weak onAccent, a future API.
        for bad in [
            themeJSON().replacingOccurrences(of: "\"textTertiary\":\"#506C73\"",
                                             with: "\"textTertiary\":\"#506C73\",\"danger\":\"#00FF00\""),
            themeJSON().replacingOccurrences(of: "#EAF5F7", with: "#223333"),
            themeJSON().replacingOccurrences(of: "#EEF5F6", with: "#101418"),
            themeJSON().replacingOccurrences(of: "\"onAccent\":\"#FFFFFF\"", with: "\"onAccent\":\"#2F7F8C\""),
            themeJSON().replacingOccurrences(of: "\"themeAPI\":1", with: "\"themeAPI\":2"),
            themeJSON().replacingOccurrences(of: "#2F7F8C", with: "#2F7F8C80"),
        ] {
            XCTAssertThrowsError(try DownloadedThemeValidator.decode(Data(bad.utf8)), bad)
        }
    }

    func testThemeInstallRequiresVerifiedExactBytes() throws {
        let store = temporaryThemeStore()
        let data = Data(themeJSON().utf8)
        let digest = DownloadedThemeStore.sha256(data)
        for (sha, id, version, trusted, revoked) in [
            (digest, "digital.modula.themes.north-sea", "1.0.0", false, false),
            (digest, "digital.modula.themes.north-sea", "1.0.0", true, true),
            (String(repeating: "0", count: 64), "digital.modula.themes.north-sea", "1.0.0", true, false),
            (digest, "digital.modula.themes.other", "1.0.0", true, false),
            (digest, "digital.modula.themes.north-sea", "9.9.9", true, false),
        ] {
            XCTAssertThrowsError(try store.install(
                data: data, expectedSHA256: sha, expectedID: id, expectedVersion: version,
                trustVerified: trusted, revoked: revoked))
        }
        XCTAssertTrue(store.entries().isEmpty)
        XCTAssertNil(store.applied())
    }

    func testThemeUpdateRollbackRevocationRemoveAndTamper() throws {
        let store = temporaryThemeStore()
        let id = "digital.modula.themes.north-sea"
        let v1 = try installTheme(store)
        try store.apply(id: id)
        XCTAssertEqual(store.applied()?.version, "1.0.0")
        // An update to the applied theme is installed, never imposed: the
        // drawn palette stays 1.0.0 until the person chooses 1.1.0.
        try installTheme(store, version: "1.1.0")
        XCTAssertEqual(store.applied()?.version, "1.0.0")
        XCTAssertEqual(store.entries().first?.theme.version, "1.0.0")
        XCTAssertEqual(store.entries().first?.pending?.version, "1.1.0")
        XCTAssertEqual(try store.usePendingUpdate(id: id).version, "1.1.0")
        XCTAssertEqual(store.applied()?.version, "1.1.0")
        XCTAssertNil(store.entries().first?.pending)
        XCTAssertEqual(try store.rollback(id: id).version, "1.0.0")
        XCTAssertEqual(store.applied()?.version, "1.0.0")
        // Revocation stops it running and it can never reapply or reinstall.
        try store.revoke(id: id, sha256: DownloadedThemeStore.sha256(v1))
        XCTAssertNil(store.applied())
        XCTAssertThrowsError(try store.apply(id: id))
        XCTAssertThrowsError(try installTheme(store))
        try store.remove(id: id)
        XCTAssertTrue(store.entries().isEmpty)

        // Tampered bytes on disk resolve to no theme, never to a guess.
        try installTheme(store, version: "1.1.0")
        try store.apply(id: id)
        let files = FileManager.default.enumerator(at: store.root, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { $0.lastPathComponent == "theme.json" }
        XCTAssertEqual(files.count, 1)
        try Data(themeJSON(version: "1.1.0").replacingOccurrences(of: "#0C1B20", with: "#0C1B21").utf8)
            .write(to: files[0])
        XCTAssertNil(store.applied())
        XCTAssertTrue(store.entries().isEmpty)
    }

    func testAppliedThemeOwnsThePaletteAndBlurButNotSemantics() throws {
        let defaults = UserDefaults(suiteName: "appearance.themes.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults, downloadedThemeStore: temporaryThemeStore())
        store.lightStyle = .paper; store.darkStyle = .oled
        let data = Data(themeJSON().utf8)
        try store.installDownloadedTheme(
            data: data, expectedSHA256: DownloadedThemeStore.sha256(data),
            expectedID: "digital.modula.themes.north-sea", expectedVersion: "1.0.0",
            trustVerified: true, revoked: false)
        // Installing does not apply: built-ins until the person chooses.
        XCTAssertEqual(AppearanceStore.hex(from: ModulaPalette.resolve(store, scheme: .dark).canvas), "#000000")
        try store.applyDownloadedTheme(id: "digital.modula.themes.north-sea")
        let selection = ModulaPaletteSelection(store: store)
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .dark).canvas), "#0C1B20")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .light).canvas), "#EEF5F6")
        XCTAssertEqual(AppearanceStore.hex(from: selection.palette(scheme: .dark, inApp: .higherContrast).secondary), "#D8E9ED")
        XCTAssertEqual(store.liveAccentHex, "#2F7F8C")
        // The progressive blur settles into the theme canvas, and danger
        // is still the shell's.
        let dark = selection.palette(scheme: .dark)
        XCTAssertEqual(ModulaEdgeBlurBase.canvas.color(in: dark), dark.canvas)
        XCTAssertEqual(dark.danger, GeneratedDesignContract.Theme.dark.danger)
        XCTAssertEqual(dark.success, GeneratedDesignContract.Theme.dark.success)
        // Reset returns to the built-in canvases without deleting the theme.
        store.reset()
        XCTAssertNil(store.appliedDownloadedTheme)
        XCTAssertEqual(store.downloadedThemeEntries.count, 1)
        XCTAssertEqual(AppearanceStore.hex(from: ModulaPalette.resolve(store, scheme: .dark).canvas), "#16181D")
        store.clearDownloadedThemesForAccountChange()
        XCTAssertTrue(store.downloadedThemeEntries.isEmpty)
    }

    func testThemeCannotSwallowTheShellSemantics() throws {
        // The reviewer's crafted package: saturated orange light canvases
        // that clear every text and accent floor (primary 9.55, accent 3.02)
        // while sitting on the shell warning colour. It must not install.
        let orange = """
        {"schema":"modula.theme.1","id":"digital.modula.themes.orange","version":"1.0.0","themeAPI":1,
         "name":{"en-GB":"Orange"},"summary":{"en-GB":"Adversarial."},
         "accent":"#14685C","onAccent":"#FFFFFF",
         "light":{"canvas":"#FF9500","surface":"#FFA51F","elevated":"#FFC266","textPrimary":"#000000","textSecondary":"#333333","textSecondaryHighContrast":"#1A1A1A","textTertiary":"#333333"},
         "dark":{"canvas":"#0C1B20","surface":"#14282F","elevated":"#172E37","textPrimary":"#EAF5F7","textSecondary":"#B9D2D8","textSecondaryHighContrast":"#D8E9ED","textTertiary":"#93B3BB"}}
        """
        XCTAssertThrowsError(try DownloadedThemeValidator.decode(Data(orange.utf8))) {
            XCTAssertEqual($0 as? DownloadedThemeError, .invalid("light shell success contrast"))
        }
        // Accent is floored on elevated too: the first North Sea dark
        // elevated was 2.67:1 against its accent.
        XCTAssertThrowsError(try DownloadedThemeValidator.decode(
            Data(themeJSON().replacingOccurrences(of: "#172E37", with: "#1D363F").utf8)))
        // And the shipped package clears every shell floor in both schemes.
        let theme = try DownloadedThemeValidator.decode(Data(themeJSON().utf8))
        for (tokens, dark) in [(theme.light, false), (theme.dark, true)] {
            for background in [tokens.canvas, tokens.surface, tokens.elevated] {
                XCTAssertGreaterThanOrEqual(DownloadedThemeValidator.contrast(theme.accent, background), 3)
                for semantic in DownloadedThemeValidator.shellSemantics(dark: dark) {
                    XCTAssertGreaterThanOrEqual(
                        DownloadedThemeValidator.contrast(semantic.hex, background), semantic.floor,
                        "\(semantic.field) on \(background)")
                }
            }
        }
    }

    func testCorruptIndexAndPendingPurgeFailClosed() throws {
        let store = temporaryThemeStore()
        let id = "digital.modula.themes.north-sea"
        try installTheme(store)
        try store.apply(id: id)
        // A purge that did not finish leaves its marker: nothing runs,
        // nothing writes, and purging again is the way out.
        try Data().write(to: store.purgeMarker)
        XCTAssertNil(store.applied())
        XCTAssertThrowsError(try store.snapshot()) {
            XCTAssertEqual($0 as? DownloadedThemeError, .purgePending)
        }
        XCTAssertThrowsError(try installTheme(store, version: "1.1.0"))
        try store.purge()
        XCTAssertTrue(store.entries().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.purgeMarker.path))

        // A corrupt index is not an empty one: no theme runs and no save
        // may overwrite the revocation list it failed to read.
        try installTheme(store)
        try store.apply(id: id)
        let indexFile = store.root.appendingPathComponent("index.json")
        try Data("not json".utf8).write(to: indexFile)
        XCTAssertNil(store.applied())
        XCTAssertThrowsError(try store.snapshot()) {
            XCTAssertEqual($0 as? DownloadedThemeError, .corruptIndex)
        }
        XCTAssertThrowsError(try installTheme(store, version: "1.1.0"))
        XCTAssertThrowsError(try store.apply(id: nil))
        XCTAssertThrowsError(try store.remove(id: id))
        XCTAssertEqual(try Data(contentsOf: indexFile), Data("not json".utf8))
        try store.purge()
        XCTAssertTrue(store.entries().isEmpty)
    }

    func testFailedThemeDeleteThrowsAndKeepsTheEntry() throws {
        let store = temporaryThemeStore()
        let id = "digital.modula.themes.north-sea"
        try installTheme(store)
        // Read-only directories make the byte delete fail for real, before
        // any file goes (a read-only root alone would let the recursive
        // delete empty the theme first and only then fail).
        let directories = [store.root] + FileManager.default
            .enumerator(at: store.root, includingPropertiesForKeys: [.isDirectoryKey])!
            .compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        for directory in directories {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        }
        defer {
            for directory in directories {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            }
        }
        XCTAssertThrowsError(try store.remove(id: id))
        XCTAssertEqual(store.entries().count, 1, "the entry stays while its bytes stay")
    }

    func testAppearanceNeverPresentsBuiltInsAsSelectedUnderATheme() throws {
        let view = try source("Modula/Features/Settings/AppearanceSettingsView.swift")
        XCTAssertTrue(view.contains("selected: store.appliedDownloadedTheme == nil && store.lightStyle == style"))
        XCTAssertTrue(view.contains("selected: store.appliedDownloadedTheme == nil && store.darkStyle == style"))
        XCTAssertTrue(view.contains("downloaded: store.appliedDownloadedTheme"),
                      "mode cards draw the theme palettes")
        XCTAssertTrue(view.contains(".disabled(themeApplied)"), "the accent picker does not pretend to work")
        XCTAssertTrue(view.contains("let selected = !themeApplied"), "no stored swatch reads selected")
        XCTAssertTrue(view.contains("usePendingDownloadedThemeUpdate"), "a waiting update is a choice")
    }
}

// MARK: - Three-mode colour picker (X find 463)

@MainActor
final class AccentColourDraftTests: XCTestCase {
    func testDraftRoundTripsHexAndNeverTouchesTheStore() {
        let defaults = UserDefaults(suiteName: "appearance.draft.\(UUID().uuidString)")!
        let store = AppearanceStore(defaults: defaults)
        store.selectNamedAccent(.coral)
        var draft = AccentColourDraft(hex: store.storedAccentHex)
        XCTAssertEqual(draft.hex, "#D66056")
        draft.setHue(0.6, saturation: 0.7)
        draft.red = 0.2
        // Editing (and discarding) a draft is Cancel: the store never moved.
        XCTAssertEqual(store.storedAccentHex, "#D66056")
        XCTAssertNil(store.customAccentHex)
    }

    func testContrastWarningIsTheStoresOwnFloor() {
        XCTAssertTrue(AccentColourDraft(hex: "#369CAA").isReadable)
        let pale = AccentColourDraft(hex: "#FFFFEE")
        XCTAssertFalse(pale.isReadable)
        XCTAssertLessThan(pale.worstContrast, AppearanceStore.accentContrastFloor)
        XCTAssertFalse(AccentColourDraft(hex: "#101418").isReadable)
    }

    func testChannelsClampAndSpokenNameCarriesHex() {
        let draft = AccentColourDraft(red: 2, green: -1, blue: 0)
        XCTAssertEqual(draft.hex, "#FF0000")
        XCTAssertTrue(draft.spokenDescription.contains("Red"))
        XCTAssertTrue(draft.spokenDescription.contains("#FF0000"))
        XCTAssertEqual(AccentColourDraft(hex: "#808080").colourName, "Grey")
    }

    func testGridStartsWithNamedAccentsAndHasNoDuplicates() {
        let grid = AccentColourDraft.gridDrafts
        XCTAssertEqual(Array(grid.prefix(AppearanceStore.Accent.allCases.count)).map(\.hex),
                       AppearanceStore.Accent.allCases.map { $0.hex.uppercased() })
        XCTAssertEqual(Set(grid.map(\.hex)).count, grid.count)
        XCTAssertGreaterThan(grid.count, 30)
    }

    func testSpectrumKeepsBrightnessAndClampsDrag() {
        var draft = AccentColourDraft(hex: "#369CAA")
        let before = draft.brightness
        draft.setHue(1.4, saturation: -0.5)
        XCTAssertEqual(draft.brightness, before, accuracy: 0.01)
    }

    /// The field is drawn pale at the top (grey overlay opaque) and fully
    /// saturated at the bottom (overlay gone). Drag and thumb must agree
    /// with that drawing: this pins the inversion an independent review
    /// caught, where tapping the palest row selected saturation 1.
    func testSpectrumSaturationAgreesWithItsDrawing() {
        // Top edge is the palest row, bottom edge the most saturated.
        XCTAssertEqual(AccentColourDraft.spectrumSaturation(yFraction: 0), 0)
        XCTAssertEqual(AccentColourDraft.spectrumSaturation(yFraction: 1), 1)
        XCTAssertEqual(AccentColourDraft.spectrumSaturation(yFraction: 0.25), 0.25)
        // Drags past either edge clamp instead of wrapping round.
        XCTAssertEqual(AccentColourDraft.spectrumSaturation(yFraction: -0.4), 0)
        XCTAssertEqual(AccentColourDraft.spectrumSaturation(yFraction: 1.4), 1)
        // The thumb is the exact inverse: a saturated draft rests at the
        // bottom, a desaturated one at the top.
        XCTAssertEqual(AccentColourDraft.spectrumYFraction(saturation: 0), 0)
        XCTAssertEqual(AccentColourDraft.spectrumYFraction(saturation: 1), 1)
        for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
            XCTAssertEqual(
                AccentColourDraft.spectrumYFraction(
                    saturation: AccentColourDraft.spectrumSaturation(yFraction: fraction)),
                fraction, accuracy: 0.0001)
        }
        // And the colour a tap actually selects matches the row tapped.
        var tappedTop = AccentColourDraft(hex: "#369CAA")
        tappedTop.setHue(0.5, saturation: AccentColourDraft.spectrumSaturation(yFraction: 0))
        XCTAssertEqual(tappedTop.saturation, 0, accuracy: 0.01)
        var tappedBottom = AccentColourDraft(hex: "#369CAA")
        tappedBottom.setHue(0.5, saturation: AccentColourDraft.spectrumSaturation(yFraction: 1))
        XCTAssertEqual(tappedBottom.saturation, 1, accuracy: 0.01)
    }
}

@MainActor
final class SwipeTintContrastTests: XCTestCase {
    private func source(_ relative: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(relative))
    }

    // MARK: - Swipe-action contrast (2026-12-15)

    func testEverySwipeTintKeepsTheWhiteLabelAtFourAndAHalfOrBetter() {
        // The root .tint(.primary) made an untinted Saved swipe white under
        // its white label in dark mode. Swipe backgrounds are fixed colours
        // now, so the same ratio holds in both schemes.
        for tint in ModulaSwipeTint.allCases {
            let rgb = SettingsHeroContrast.RGB(
                red: Double((tint.rawValue >> 16) & 255) / 255,
                green: Double((tint.rawValue >> 8) & 255) / 255,
                blue: Double(tint.rawValue & 255) / 255)
            XCTAssertGreaterThanOrEqual(rgb.contrast(with: .white), 4.5,
                                        "swipe tint \(tint) under a white label")
        }
    }

    func testSavedSwipeCarriesItsOwnRedTintAndIcon() throws {
        let saved = try source("Modula/Features/Saved/SavedView.swift")
        XCTAssertTrue(saved.contains(
            "Button(\"Unsave\", systemImage: \"bookmark.slash\", role: .destructive, action: onUnsave)\n            .tint(ModulaSwipeTint.red.color)"),
            "the swipe Unsave must not fall back to the root .primary tint")
    }
}

/// X find 813: hold-to-step walks the stored 8-bit channel exactly.
final class AccentChannelStepTests: XCTestCase {
    func testStepsByOneStoredValue() {
        XCTAssertEqual(AccentColourDraft.steppedChannel(128.0 / 255, by: 1), 129.0 / 255)
        XCTAssertEqual(AccentColourDraft.steppedChannel(128.0 / 255, by: -1), 127.0 / 255)
    }

    func testSliderValueRoundsToTheStoredChannelFirst() {
        // 0.5 stores as 128 (127.5 rounds up), so one step down is 127.
        XCTAssertEqual(AccentColourDraft.steppedChannel(0.5, by: -1), 127.0 / 255)
        XCTAssertEqual(AccentColourDraft.steppedChannel(0.5, by: 1), 129.0 / 255)
    }

    func testBothEndsClamp() {
        XCTAssertEqual(AccentColourDraft.steppedChannel(0, by: -1), 0)
        XCTAssertEqual(AccentColourDraft.steppedChannel(1, by: 1), 1)
        XCTAssertEqual(AccentColourDraft.steppedChannel(-3, by: 1), 1.0 / 255)
        XCTAssertEqual(AccentColourDraft.steppedChannel(4, by: -1), 254.0 / 255)
    }
}

// MARK: - App icon variants (alternate icons)
//
// The mapping between AppearanceStore.AppIcon and the system alternate
// icon names is pure and testable; the picker itself talks to
// UIApplication, which is not exercised here. Names must match
// CFBundleAlternateIcons in Info.plist and the app icon sets in the
// asset catalogue exactly — a drift in any of the three places makes
// iOS refuse the change, and these tests pin the Swift side.

@MainActor
final class AppIconVariantTests: XCTestCase {
    func testEveryVariantHasAUniqueSystemIdentity() {
        let icons = AppearanceStore.AppIcon.allCases
        XCTAssertEqual(icons.count, 21)
        XCTAssertEqual(Set(icons.map { $0.rawValue }).count, icons.count)
        let alternateNames = icons.compactMap { $0.alternateIconName }
        XCTAssertEqual(alternateNames.count, icons.count - 1, "Only the primary icon has no alternate name")
        XCTAssertEqual(Set(alternateNames).count, alternateNames.count)
        XCTAssertNil(AppearanceStore.AppIcon.default.alternateIconName)
    }

    func testSystemNameRoundTripsToTheSameVariant() {
        for icon in AppearanceStore.AppIcon.allCases {
            XCTAssertEqual(AppearanceStore.AppIcon.fromAlternateIconName(icon.alternateIconName), icon)
        }
        XCTAssertEqual(AppearanceStore.AppIcon.fromAlternateIconName(nil), .default)
        XCTAssertEqual(AppearanceStore.AppIcon.fromAlternateIconName("NoSuchIcon"), .default)
    }

    func testEveryVariantHasRealCopyAndPreviewArtwork() {
        for icon in AppearanceStore.AppIcon.allCases {
            XCTAssertFalse(icon.title.isEmpty, icon.rawValue)
            XCTAssertFalse(icon.iconDescription.isEmpty, icon.rawValue)
            XCTAssertFalse(icon.accessibilityDescription.isEmpty, icon.rawValue)
            XCTAssertFalse(icon.previewImageName.isEmpty, icon.rawValue)
        }
        XCTAssertEqual(Set(AppearanceStore.AppIcon.allCases.map { $0.title }).count,
                       AppearanceStore.AppIcon.allCases.count)
        XCTAssertEqual(AppearanceStore.AppIcon.default.previewImageName, "ModulaAppIcon")
    }

    func testStoredValueStillDecodesTheLegacyDefault() throws {
        // Saves written before the variants existed store "default"; they
        // must keep decoding as the primary icon, never as a failure.
        let decoded = try JSONDecoder().decode(AppearanceStore.AppIcon.self, from: Data("\"default\"".utf8))
        XCTAssertEqual(decoded, .default)
    }

    func testEveryVariantHasItsOwnGlowPair() {
        // Each variant carries its own glow pair as data; two icons
        // sharing one would make any surface lit from the artwork
        // lie about which icon it is showing.
        let glows = AppearanceStore.AppIcon.allCases.map { $0.glowHex }
        XCTAssertEqual(Set(glows).count, glows.count)
        let deeps = AppearanceStore.AppIcon.allCases.map { $0.glowDeepHex }
        XCTAssertEqual(Set(deeps).count, deeps.count)
    }

    func testAppIconGridStaysThreeColumns() {
        // The picker is a plain settings grid: three columns of large
        // tiles whatever the variant count — future icons arrive as new
        // cases and the layout never changes.
        XCTAssertEqual(AppIconGridMetrics.columnCount, 3)
        XCTAssertGreaterThan(AppIconGridMetrics.indicatorDiameter, 0)
    }

    func testNewArtworkVariantsCarryTheirSystemNames() {
        // The eight artworks Andrei sent on 2026-12-18, pinned to the
        // names iOS knows them by — the same names as their app icon
        // sets and their CFBundleAlternateIcons entries.
        XCTAssertEqual(AppearanceStore.AppIcon.newYear2027.alternateIconName, "AppIconNewYear")
        XCTAssertEqual(AppearanceStore.AppIcon.halloween.alternateIconName, "AppIconHalloween")
        XCTAssertEqual(AppearanceStore.AppIcon.christmas.alternateIconName, "AppIconChristmas")
        XCTAssertEqual(AppearanceStore.AppIcon.christmasCosy.alternateIconName, "AppIconChristmasCosy")
        XCTAssertEqual(AppearanceStore.AppIcon.spectrum.alternateIconName, "AppIconSpectrum")
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumGlass.alternateIconName, "AppIconSpectrumGlass")
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumPearl.alternateIconName, "AppIconSpectrumPearl")
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumPop.alternateIconName, "AppIconSpectrumPop")
        XCTAssertEqual(AppearanceStore.AppIcon.newYear2027.title, "New Year 2027")
        XCTAssertEqual(AppearanceStore.AppIcon.christmasCosy.title, "Christmas Cosy")
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumPop.title, "Spectrum Pop")
    }

    func testAccentVariantsCarryTheirSystemNames() {
        // The Accents palette: the classic flower recoloured eight
        // ways, pre-rendered and bundled — iOS only applies icons
        // that ship in the app, so the palette is the customisation.
        // Names pinned to their app icon sets and plist entries.
        XCTAssertEqual(AppearanceStore.AppIcon.amber.alternateIconName, "AppIconAmber")
        XCTAssertEqual(AppearanceStore.AppIcon.coral.alternateIconName, "AppIconCoral")
        XCTAssertEqual(AppearanceStore.AppIcon.crimson.alternateIconName, "AppIconCrimson")
        XCTAssertEqual(AppearanceStore.AppIcon.violet.alternateIconName, "AppIconViolet")
        XCTAssertEqual(AppearanceStore.AppIcon.indigo.alternateIconName, "AppIconIndigo")
        XCTAssertEqual(AppearanceStore.AppIcon.ocean.alternateIconName, "AppIconOcean")
        XCTAssertEqual(AppearanceStore.AppIcon.forest.alternateIconName, "AppIconForest")
        XCTAssertEqual(AppearanceStore.AppIcon.graphite.alternateIconName, "AppIconGraphite")
        XCTAssertEqual(AppearanceStore.AppIcon.amber.title, "Amber")
        XCTAssertEqual(AppearanceStore.AppIcon.coral.title, "Coral")
        XCTAssertEqual(AppearanceStore.AppIcon.crimson.title, "Crimson")
        XCTAssertEqual(AppearanceStore.AppIcon.violet.title, "Violet")
        XCTAssertEqual(AppearanceStore.AppIcon.indigo.title, "Indigo")
        XCTAssertEqual(AppearanceStore.AppIcon.ocean.title, "Ocean")
        XCTAssertEqual(AppearanceStore.AppIcon.forest.title, "Forest")
        XCTAssertEqual(AppearanceStore.AppIcon.graphite.title, "Graphite")
    }

    func testSectionsCoverEveryVariantExactlyOnce() {
        // The sectioned picker is driven by groupedBySection: every
        // variant appears in exactly one section, no section is
        // empty, and the shelves keep their display order.
        let groups = AppearanceStore.AppIcon.groupedBySection
        XCTAssertEqual(groups.map { $0.section }, [.classics, .accents, .seasonal, .spectrum])
        let grouped = groups.flatMap { $0.icons }
        XCTAssertEqual(grouped.count, AppearanceStore.AppIcon.allCases.count)
        XCTAssertEqual(Set(grouped), Set(AppearanceStore.AppIcon.allCases))
        for group in groups {
            XCTAssertFalse(group.icons.isEmpty, group.section.rawValue)
            for icon in group.icons {
                XCTAssertEqual(icon.section, group.section, icon.rawValue)
            }
        }
    }

    func testSectionMembershipMatchesTheShelves() {
        XCTAssertEqual(AppearanceStore.AppIcon.default.section, .classics)
        XCTAssertEqual(AppearanceStore.AppIcon.mono.section, .classics)
        XCTAssertEqual(AppearanceStore.AppIcon.amber.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.coral.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.crimson.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.violet.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.indigo.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.ocean.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.forest.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.graphite.section, .accents)
        XCTAssertEqual(AppearanceStore.AppIcon.newYear2027.section, .seasonal)
        XCTAssertEqual(AppearanceStore.AppIcon.halloween.section, .seasonal)
        XCTAssertEqual(AppearanceStore.AppIcon.christmas.section, .seasonal)
        XCTAssertEqual(AppearanceStore.AppIcon.christmasCosy.section, .seasonal)
        XCTAssertEqual(AppearanceStore.AppIcon.spectrum.section, .spectrum)
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumGlass.section, .spectrum)
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumPearl.section, .spectrum)
        XCTAssertEqual(AppearanceStore.AppIcon.spectrumPop.section, .spectrum)

        let counts = Dictionary(uniqueKeysWithValues: AppearanceStore.AppIcon.groupedBySection.map { ($0.section, $0.icons.count) })
        XCTAssertEqual(counts[.classics], 5)
        XCTAssertEqual(counts[.accents], 8)
        XCTAssertEqual(counts[.seasonal], 4)
        XCTAssertEqual(counts[.spectrum], 4)
        XCTAssertEqual(AppearanceStore.AppIconSection.classics.title, "Classics")
        XCTAssertEqual(AppearanceStore.AppIconSection.accents.title, "Accents")
        XCTAssertEqual(AppearanceStore.AppIconSection.accents.subtitle, "The classic flower, in your colour.")
        XCTAssertNil(AppearanceStore.AppIconSection.classics.subtitle)
        XCTAssertNil(AppearanceStore.AppIconSection.seasonal.subtitle)
        XCTAssertNil(AppearanceStore.AppIconSection.spectrum.subtitle)
        XCTAssertEqual(AppearanceStore.AppIconSection.seasonal.title, "Seasonal")
        XCTAssertEqual(AppearanceStore.AppIconSection.spectrum.title, "Spectrum")
    }

    func testAppIconPreviewHeaderMetricsStayPinned() {
        // The preview header shows the current icon large — about
        // 84pt — and the tile press scale stays a small bounce, not
        // a squash.
        XCTAssertEqual(AppIconGridMetrics.previewSide, 84)
        XCTAssertGreaterThan(AppIconGridMetrics.previewCornerRadius, 0)
        XCTAssertLessThan(AppIconGridMetrics.pressScale, 1)
        XCTAssertGreaterThan(AppIconGridMetrics.pressScale, 0.85)
    }

    func testAppIconGridCheckMarksOnlyTheActiveIcon() {
        // The green check is the honest state of the grid: it sits on
        // the icon the phone is wearing and nowhere else, so a failed
        // apply can never leave it pointing at the wrong tile.
        for active in AppearanceStore.AppIcon.allCases {
            for icon in AppearanceStore.AppIcon.allCases {
                XCTAssertEqual(AppIconGridMetrics.showsCheck(for: icon, active: active),
                               icon == active,
                               "\(icon.rawValue) against active \(active.rawValue)")
            }
        }
    }
}
