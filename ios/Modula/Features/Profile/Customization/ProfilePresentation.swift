import SwiftUI

/// Public Profile identity styling. Distinct from `AppearanceStore` (viewer chrome).
struct ProfilePresentation: Hashable, Sendable, Equatable {
    var accent: ProfileAccent?
    var featuredModuleIDs: [String]
    var featuredLinkIDs: [String]

    static let unspecified = ProfilePresentation(accent: nil, featuredModuleIDs: [], featuredLinkIDs: [])
}

enum ProfileAccent: String, Hashable, Sendable, CaseIterable, Identifiable {
    case teal, ocean, violet, coral, moss, graphite

    var id: Self { self }

    var title: String {
        switch self {
        case .teal: "Teal"
        case .ocean: "Ocean"
        case .violet: "Violet"
        case .coral: "Coral"
        case .moss: "Moss"
        case .graphite: "Graphite"
        }
    }

    var hex: String {
        switch self {
        case .teal: "#369CAA"
        case .ocean: "#3478F6"
        case .violet: "#7656D6"
        case .coral: "#D66056"
        case .moss: "#4E8B67"
        case .graphite: "#667085"
        }
    }

    var color: Color { Color(hex: hex) }

    init?(parsing raw: String?) {
        guard let raw else { return nil }
        let key = raw.lowercased().replacingOccurrences(of: "modula", with: "")
        if let match = Self.allCases.first(where: { $0.rawValue == key || $0.hex.lowercased() == raw.lowercased() }) {
            self = match
            return
        }
        switch key {
        case "modulteal", "teal", "modulateal": self = .teal
        default: return nil
        }
    }
}

struct CoverFocalPoint: Hashable, Sendable {
    var x: Double
    var y: Double

    static let center = CoverFocalPoint(x: 0.5, y: 0.5)

    var unitPoint: UnitPoint { UnitPoint(x: x, y: y) }
}

struct ProfileCustomizationCapabilities: Sendable, Equatable {
    var headlineWritable = false
    var languagesWritable = false
    var linksWritable = false
    var featuredModulesWritable = false
    var presentationWritable = false
    var accentWritable = false
    var coverFocalWritable = true
    var avatarWritable = true
    var coverWritable = true

    static let production = ProfileCustomizationCapabilities()
}

private struct ProfileAccentColorKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    var profileAccentColor: Color? {
        get { self[ProfileAccentColorKey.self] }
        set { self[ProfileAccentColorKey.self] = newValue }
    }
}

enum ProfileFieldPrivacy {
    /// Never surface these even if an authenticated payload includes them.
    static let blockedKeys: Set<String> = ["email", "phone", "birthday", "birthDate", "privateLocation"]

    static func isPublic(_ visibility: ProfileVisibility?) -> Bool {
        visibility == nil || visibility == .public
    }
}

extension ProfilePresentation {
    static func decode(from value: JSONValue?) -> ProfilePresentation {
        guard let value else { return .unspecified }
        let accent = ProfileAccent(parsing: value["accent"]?.string ?? value["profileAccent"]?.string)
        let modules = (value["featuredModuleIds"]?.array ?? []).compactMap(\.string)
        let links = (value["featuredLinkIds"]?.array ?? []).compactMap(\.string)
        return ProfilePresentation(accent: accent, featuredModuleIDs: modules, featuredLinkIDs: links)
    }
}

// MARK: - Identity look, light and dark (find 409)
//
// One owner-chosen colour, free for everyone, stored in the
// identity's existing public cover colour -- no new column, no paid
// tier, and nothing about verification, Focus or trust reads it.
// Each scheme gets its own exact variant: the chosen colour moved
// only as far as it must, towards black on light and white on dark,
// to clear a 3:1 contrast floor against that scheme's ground. Text
// stays on the viewer's own palette, so an identity can never skin
// away legibility or accessibility.

struct IdentityLookColour: Equatable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    /// Only #RRGGBB, the one shape the server stores.
    init?(hex: String?) {
        guard let hex else { return nil }
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.hasPrefix("#"),
              let value = UInt64(trimmed.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    var hex: String {
        String(format: "#%02X%02X%02X",
               Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    /// WCAG relative luminance.
    var luminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    func contrast(against other: IdentityLookColour) -> Double {
        let high = max(luminance, other.luminance)
        let low = min(luminance, other.luminance)
        return (high + 0.05) / (low + 0.05)
    }

    func blended(towards other: IdentityLookColour, by fraction: Double) -> IdentityLookColour {
        IdentityLookColour(
            red: red + (other.red - red) * fraction,
            green: green + (other.green - green) * fraction,
            blue: blue + (other.blue - blue) * fraction)
    }
}

enum IdentityLook {
    static let contrastFloor = 3.0
    static let lightGround = IdentityLookColour(red: 1, green: 1, blue: 1)
    static let darkGround = IdentityLookColour(red: 0, green: 0, blue: 0)

    /// The exact variant for one scheme: unchanged when it already
    /// clears the floor, otherwise the smallest step towards the
    /// scheme's ink that does.
    static func variant(_ colour: IdentityLookColour, dark: Bool) -> IdentityLookColour {
        let ground = dark ? darkGround : lightGround
        let ink = dark ? lightGround : darkGround
        if colour.contrast(against: ground) >= contrastFloor { return colour }
        for step in 1...20 {
            let candidate = colour.blended(towards: ink, by: Double(step) / 20)
            if candidate.contrast(against: ground) >= contrastFloor { return candidate }
        }
        return ink
    }

    static func color(hex: String?, scheme: ColorScheme) -> Color? {
        IdentityLookColour(hex: hex).map { variant($0, dark: scheme == .dark).color }
    }
}
