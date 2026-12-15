import SwiftUI

// DNA colour value, in its own SwiftUI-only file so the resident renderer
// closure carries no account, haptics or UIKit (wearables, 2026-12-13).

struct MolibooRGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
    }

    /// Parses a server DNA palette value ("#FFD45C"). Nil for anything
    /// malformed — a missing palette is "no DNA sky", never a guessed colour.
    init?(hex: String?) {
        guard let hex else { return nil }
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    /// Relative luminance (0…1), for time-of-day darkness checks.
    var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

    func blended(toward other: MolibooRGB, amount: Double) -> MolibooRGB {
        let a = min(1, max(0, amount))
        return MolibooRGB(red: red + (other.red - red) * a,
                          green: green + (other.green - green) * a,
                          blue: blue + (other.blue - blue) * a)
    }

    func scaled(_ factor: Double) -> MolibooRGB {
        MolibooRGB(red: red * factor, green: green * factor, blue: blue * factor)
    }
}
