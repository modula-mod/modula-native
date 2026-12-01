import SwiftUI

// Round 31: profile header interactions (avatar layout untouched): tap @handle to copy with an inline
// "Copied" check, hold a count for the exact number, and the bio parse cached once per bio.

/// Round 31 speed: the profile bio's links/hashtags/mentions are parsed once per bio, not on every
/// header redraw (scrolling the profile, count-ups, follow taps).
@MainActor
enum ProfileBioCache {
    private static var last: (bio: String, attributed: AttributedString)?

    static func attributed(_ bio: String) -> AttributedString {
        if let last, last.bio == bio { return last.attributed }
        let value = PostTextLinks.attributed(bio)
        last = (bio, value)
        return value
    }
}

/// Round 31: tap @handle on a profile to copy it; the handle briefly reads "Copied" with a check.
enum ProfileHandleCopy {
    static let confirmSeconds: Double = 1.4
    static func text(handle: String) -> String { "@\(handle)" }
}

/// Round 31: "12,431 Followers · Copy" for the long-press menu on a profile count.
enum ProfileCountExact {
    static func text(_ value: Int, label: String) -> String {
        "\(value.formatted(.number.grouping(.automatic))) \(label) · Copy"
    }
}
