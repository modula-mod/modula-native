import SwiftUI

/// Round 54: the fields Edit Identity can tell apart, so the screen can list what you changed and
/// put any single field back without discarding everything else.
enum ProfileEditField: String, CaseIterable, Identifiable, Sendable {
    case name, headline, bio, pronouns, location, website, visibility, accent, featured, look

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "Name"
        case .headline: "Headline"
        case .bio: "Bio"
        case .pronouns: "Pronouns"
        case .location: "Location"
        case .website: "Website"
        case .visibility: "Visibility"
        case .accent: "Accent"
        case .featured: "Featured Modules"
        case .look: "Identity colour"
        }
    }
}

extension ProfileEditDraft {
    /// Fields that differ from `original`, in on-screen order.
    func changedFields(from original: ProfileEditDraft) -> [ProfileEditField] {
        var fields: [ProfileEditField] = []
        if displayName != original.displayName { fields.append(.name) }
        if headline != original.headline { fields.append(.headline) }
        if bio != original.bio { fields.append(.bio) }
        if pronouns != original.pronouns { fields.append(.pronouns) }
        if location != original.location { fields.append(.location) }
        if website != original.website { fields.append(.website) }
        if visibility != original.visibility { fields.append(.visibility) }
        if accent != original.accent { fields.append(.accent) }
        if featuredModuleIDs != original.featuredModuleIDs { fields.append(.featured) }
        if coverColour != original.coverColour { fields.append(.look) }
        return fields
    }

    /// Puts one field back to its value in `original`.
    mutating func revert(_ field: ProfileEditField, from original: ProfileEditDraft) {
        switch field {
        case .name: displayName = original.displayName
        case .headline: headline = original.headline
        case .bio: bio = original.bio
        case .pronouns: pronouns = original.pronouns
        case .location: location = original.location
        case .website: website = original.website
        case .visibility: visibility = original.visibility
        case .accent: accent = original.accent
        case .featured: featuredModuleIDs = original.featuredModuleIDs
        case .look: coverColour = original.coverColour
        }
    }
}

/// Round 54: one character counter for Edit Identity text fields (bio, headline). Orange at the
/// limit; reads "N characters left" to VoiceOver.
struct ProfileFieldCounter: View {
    let count: Int
    let limit: Int

    var body: some View {
        Text("\(count)/\(limit)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(count >= limit ? Color.orange : Color.secondary)
            .contentTransition(.numericText())
            .accessibilityLabel("\(max(0, limit - count)) characters left")
    }
}

/// Round 54: the profile Posts / Media / Reels shelves filter in one pass (they used to run up to
/// three passes per render: pinned, pinned-not, then media, then video).
enum ProfilePostFilter {
    static func items(_ posts: [SocialPost], mediaOnly: Bool, videoOnly: Bool) -> [SocialPost] {
        var pinned: [SocialPost] = []
        var rest: [SocialPost] = []
        var seen: Set<SocialPostID> = []
        rest.reserveCapacity(posts.count)
        for post in posts {
            // A post repeated in a page (e.g. pinned and in the timeline) would give the grid duplicate ids.
            guard seen.insert(post.id).inserted else { continue }
            if mediaOnly, !post.hasMedia { continue }
            if videoOnly, !isVideo(post) { continue }
            if post.isPinned { pinned.append(post) } else { rest.append(post) }
        }
        return pinned.isEmpty ? rest : pinned + rest
    }

    static func isVideo(_ post: SocialPost) -> Bool {
        post.kind == .video || post.kind == .movie || post.media.contains(where: \.isVideo)
    }
}

/// The one website rule, shared by the field and the save payload.
/// A bare domain becomes https; anything else must already be an
/// http or https URL with a host. Empty means clear it.
enum ProfileWebsiteRule {
    static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, host.contains("."),
              url.user == nil, url.password == nil else { return nil }
        return url.absoluteString
    }

    static func isValid(_ raw: String) -> Bool { normalized(raw) != nil }
}
