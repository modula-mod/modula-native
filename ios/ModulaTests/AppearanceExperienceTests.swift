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
}
