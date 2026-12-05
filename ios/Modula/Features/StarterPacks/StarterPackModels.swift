import CoreImage
import Foundation
import UIKit

// MARK: - P11 Starter Packs (FEATURES.md §12)
//
// Bluesky/X model: a shareable pack of up to 150 accounts + up to 3 custom
// feeds; a new user taps once and follows everyone + the feeds in it.
//
// Server contract (the server pack routes are being built in parallel by a
// sibling agent; this client codes against the §12 contract, not a live
// endpoint):
//   POST   /v1/starter-packs                 create (title, description,
//                                            memberHandles, feedIds)
//   GET    /v1/starter-packs                 my packs (items array)
//   GET    /v1/starter-packs/:id            resolve one pack, members +
//                                            feeds expanded
//   POST   /v1/starter-packs/:id/follow     one-tap follow-all
//   DELETE /v1/starter-packs/:id            delete an own pack
// Share link: https://modula.digital/starter-packs/:id — the app opens it
// in-app via the "starter-packs" route (AppRoute).
//
// Assumptions (flagged for the reviewer; change the decoder, not the UI,
// if the server lands a different shape):
//   * Pack members arrive expanded as profile objects; when only handles
//     arrive (`memberHandles`) the row still renders (handle as the name).
//   * Pack feeds arrive expanded; when only ids arrive (`feedIds`) the row
//     still renders (id as the title).
//   * Follow-all returns the handles/feeds actually followed plus the ones
//     already followed; missing fields mean "assume all followed".
//   * Decoders accept camelCase and snake_case spellings throughout.

enum StarterPackLimits {
    static let maxMembers = 150
    static let maxFeeds = 3
    static let maxTitleLength = 80
    static let maxDescriptionLength = 280

    /// Built-in feed ids are not custom feeds, so they can never be packed.
    static let builtInFeedIDs: Set<String> = [
        "discover", "following", "for-you", "video", "modules", "week-summary",
    ]
}

/// One custom feed inside a pack. A full `ModulaFeed` is overkill here —
/// the pack card only needs the identity and the title.
struct StarterPackFeed: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String

    init(id: String, title: String, description: String = "") {
        self.id = id
        self.title = title
        self.description = description
    }

    init(feed: ModulaFeed) {
        self.id = feed.id
        self.title = feed.title
        self.description = feed.description
    }
}

/// One pack. Members reuse `DiscoverPerson` (handle, display name, avatar,
/// following state) so pack rows render exactly like Discover people rows.
struct StarterPack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String
    let authorHandle: String
    let authorDisplayName: String?
    let authorAvatarURL: URL?
    var members: [DiscoverPerson]
    var feeds: [StarterPackFeed]
    let followCount: Int
    let createdAt: Date?
    let updatedAt: Date?

    var memberCount: Int { members.count }
    var feedCount: Int { feeds.count }

    var summary: String {
        let accounts = memberCount == 1 ? "1 account" : "\(memberCount) accounts"
        switch feedCount {
        case 0: return accounts
        case 1: return "\(accounts) · 1 feed"
        default: return "\(accounts) · \(feedCount) feeds"
        }
    }

    /// The link a pack is shared with: opens in-app on Modula, in a browser
    /// elsewhere. The id is path-escaped; ids are server-issued slugs.
    var shareURL: URL? {
        guard let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://modula.digital/starter-packs/\(escaped)")
    }
}

/// The result of one-tap follow-all. Handles/feeds already followed are
/// reported separately so the confirmation can say what actually changed.
struct StarterPackFollowResult: Hashable, Sendable {
    let followedHandles: [String]
    let followedFeedIDs: [String]
    let alreadyFollowingHandles: [String]
    let alreadyFollowingFeedIDs: [String]

    var followedCount: Int { followedHandles.count + followedFeedIDs.count }
    var alreadyCount: Int { alreadyFollowingHandles.count + alreadyFollowingFeedIDs.count }

    /// Confirmation line in en-GB, e.g. "Following 12 accounts and 2 feeds".
    var confirmation: String {
        var parts: [String] = []
        if !followedHandles.isEmpty {
            parts.append(followedHandles.count == 1 ? "1 account" : "\(followedHandles.count) accounts")
        }
        if !followedFeedIDs.isEmpty {
            parts.append(followedFeedIDs.count == 1 ? "1 feed" : "\(followedFeedIDs.count) feeds")
        }
        if parts.isEmpty { return "You already follow everything in this pack." }
        return "Following \(parts.joined(separator: " and "))"
    }
}

/// Draft for the create sheet. Validation mirrors the server limits so the
/// user hears about a bad pack before the request leaves the phone.
struct StarterPackDraft: Hashable, Sendable {
    var title: String = ""
    var description: String = ""
    var members: [DiscoverPerson] = []
    var feeds: [StarterPackFeed] = []

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// First validation failure, in en-GB, or nil when the draft can be sent.
    var validationError: String? {
        if trimmedTitle.isEmpty { return "Give your pack a title." }
        if trimmedTitle.count > StarterPackLimits.maxTitleLength {
            return "Keep the title to \(StarterPackLimits.maxTitleLength) characters."
        }
        if trimmedDescription.count > StarterPackLimits.maxDescriptionLength {
            return "Keep the description to \(StarterPackLimits.maxDescriptionLength) characters."
        }
        if members.isEmpty { return "Add at least one account to the pack." }
        if members.count > StarterPackLimits.maxMembers {
            return "A pack holds up to \(StarterPackLimits.maxMembers) accounts."
        }
        if feeds.count > StarterPackLimits.maxFeeds {
            return "A pack holds up to \(StarterPackLimits.maxFeeds) feeds."
        }
        return nil
    }

    var memberHandles: [String] {
        members.map { $0.handle.isEmpty ? $0.id : $0.handle }
    }

    var feedIDs: [String] { feeds.map(\.id) }
}

enum StarterPackPayloadDecoder {
    static func packs(from value: JSONValue) -> [StarterPack] {
        let items = value.array ?? value["items"]?.array ?? value["packs"]?.array ?? []
        return items.compactMap(pack)
    }

    static func pack(from value: JSONValue) -> StarterPack? {
        guard let id = value["id"]?.string ?? value["packId"]?.string ?? value["pack_id"]?.string,
              !id.isEmpty
        else { return nil }
        let title = value["title"]?.string ?? value["name"]?.string ?? ""
        guard !title.isEmpty else { return nil }
        return StarterPack(
            id: id,
            title: title,
            description: value["description"]?.string ?? "",
            authorHandle: value["authorHandle"]?.string ?? value["author_handle"]?.string ?? "",
            authorDisplayName: value["authorDisplayName"]?.string ?? value["author_display_name"]?.string,
            authorAvatarURL: (value["authorAvatarUrl"]?.string ?? value["author_avatar_url"]?.string ?? value["authorAvatar"]?.string)
                .flatMap(URL.init(string:)),
            members: decodeMembers(from: value),
            feeds: decodeFeeds(from: value),
            followCount: value["followCount"]?.int ?? value["follow_count"]?.int ?? value["followerCount"]?.int ?? 0,
            createdAt: decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string),
            updatedAt: decodeDate(value["updatedAt"]?.string ?? value["updated_at"]?.string)
        )
    }

    static func followResult(from value: JSONValue, pack: StarterPack) -> StarterPackFollowResult {
        let followedHandles = stringArray(value["followedHandles"] ?? value["followed_handles"])
            ?? stringArray(value["followedMembers"] ?? value["followed_members"])
            ?? pack.members.map { $0.handle.isEmpty ? $0.id : $0.handle }
        let followedFeedIDs = stringArray(value["followedFeedIds"] ?? value["followed_feed_ids"])
            ?? stringArray(value["followedFeeds"] ?? value["followed_feeds"])
            ?? pack.feeds.map(\.id)
        return StarterPackFollowResult(
            followedHandles: followedHandles,
            followedFeedIDs: followedFeedIDs,
            alreadyFollowingHandles: stringArray(value["alreadyFollowingHandles"] ?? value["already_following_handles"]) ?? [],
            alreadyFollowingFeedIDs: stringArray(value["alreadyFollowingFeedIds"] ?? value["already_following_feed_ids"]) ?? []
        )
    }

    static func feed(from value: JSONValue) -> StarterPackFeed? {
        guard let id = value["id"]?.string ?? value["feedId"]?.string ?? value["feed_id"]?.string,
              !id.isEmpty
        else { return nil }
        return StarterPackFeed(
            id: id,
            title: value["title"]?.string ?? value["name"]?.string ?? id,
            description: value["description"]?.string ?? ""
        )
    }

    private static func decodeMembers(from value: JSONValue) -> [DiscoverPerson] {
        if let expanded = value["members"]?.array, !expanded.isEmpty {
            return expanded.compactMap(DiscoverPayloadDecoder.person)
        }
        // Handles only: render a row per handle (name = handle) rather than
        // dropping the member entirely.
        let handles = stringArray(value["memberHandles"] ?? value["member_handles"]) ?? []
        return handles.map { handle in
            DiscoverPerson(
                id: handle, handle: handle, displayName: handle, kind: nil, bio: nil,
                avatarURL: nil, followerCount: nil, followingCount: nil, postCount: nil,
                isFollowing: false, followsViewer: false, isVerified: false, joinedAt: nil
            )
        }
    }

    private static func decodeFeeds(from value: JSONValue) -> [StarterPackFeed] {
        if let expanded = value["feeds"]?.array, !expanded.isEmpty {
            return expanded.compactMap(feed)
        }
        let ids = stringArray(value["feedIds"] ?? value["feed_ids"]) ?? []
        return ids.map { StarterPackFeed(id: $0, title: $0) }
    }

    private static func stringArray(_ value: JSONValue?) -> [String]? {
        value?.array?.compactMap(\.string)
    }

    private static func decodeDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return ModulaISODate.parse(raw)
    }
}

// MARK: - QR code (share sheet)

enum StarterPackQRCode {
    /// A QR code for the pack's share link, drawn with CoreImage
    /// (CIQRCodeGenerator) — no third-party dependency, no network.
    /// Returns nil when the link cannot be encoded.
    static func image(for url: URL, size: CGFloat = 240) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, size / max(1, output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
