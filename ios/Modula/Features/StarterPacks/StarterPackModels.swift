import CoreImage
import Foundation
import UIKit

// MARK: - P11 Starter Packs (FEATURES.md §12)
//
// Bluesky/X model: a shareable pack of up to 150 accounts + up to 3 custom
// feeds; a new user taps once and follows everyone + the feeds in it.
//
// Server contract (modula-latest #361, migration 149 — verified against
// the server source on branch server/p11-starter-packs):
//   POST   /v1/starter-packs                 create (title, description,
//                                            icon, members, feeds)
//   GET    /v1/starter-packs                 my packs (summary DTOs)
//   GET    /v1/starter-packs/:id            full DTO: member wrappers +
//                                            expanded feeds
//   POST   /v1/starter-packs/:id/follow     one-tap follow-all
//   PATCH  /v1/starter-packs/:id            owner-only edit
//   DELETE /v1/starter-packs/:id            delete an own pack
// Share link: https://modula.digital/starter-packs/:id — the app opens it
// in-app via the "starter-packs" route (AppRoute). The server's own
// shareUrl is the API preview URL, so the client keeps building the
// modula.digital link (a QR code pointing at API JSON would be useless).
//
// Create body: ONLY title, description, icon, members, feeds. Unknown
// fields are rejected and members is required. members are ACTOR ids
// (1..150), feeds are custom-feed ids (0..3, must already exist).
//   * Members arrive in the detail DTO as wrappers:
//     {actorId, profile, available, followed, pending} — profile is the
//     nested ModulaProfileDto, null when the member cannot be shown.
//     Decode from the nested profile; never run the person decoder on
//     the wrapper itself (it has no id/handle of its own).
//   * Follow-all returns per-member/per-feed status arrays plus a
//     summary: members carry {actorId, handle, status} with status in
//     followed / pending / already-following / skipped-self /
//     skipped-blocked / skipped-not-found; feeds carry {feedId, title,
//     status} with status in followed / already-following. There are no
//     followedHandles/followedMembers/followedFeedIds keys, and a missing
//     list means "unknown", never "everything followed".
//   * List/detail DTOs carry ownerHandle (not authorHandle) and
//     followerCount (how many accounts applied the pack).
//
// Actor ids: no profile payload exposes an actor id (ModulaProfileDto
// carries only the profile row id + handle). The server mints both ids
// from the same account id at registration — actor-<accountId> and
// profile-<accountId> (accounts/service.ts) — so the actor id for a
// picked profile is derived by StarterPackActorID below. The derivation
// is guarded: only profile- ids convert, actor- ids pass through, and
// anything else resolves to nil and blocks the create with a clear
// message instead of ever being sent. The durable fix is for the server
// to expose actorId on profile payloads; until then this is the only
// client-side route to a working create.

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

/// Actor ids for pack members. The server takes actor ids only, and no
/// profile payload carries one — see the file header. The server mints
/// actor-<accountId> and profile-<accountId> from the same account id at
/// registration (accounts/service.ts), so a profile id converts exactly;
/// anything that does not carry the profile- prefix cannot be converted
/// and resolves to nil instead of being guessed at.
enum StarterPackActorID {
    /// The actor id for a profile id, or nil when the id carries no
    /// derivable actor id. Actor ids pass through unchanged.
    static func actorID(forProfileID profileID: String) -> String? {
        if profileID.hasPrefix("actor-"), !profileID.dropFirst("actor-".count).isEmpty {
            return profileID
        }
        guard profileID.hasPrefix("profile-") else { return nil }
        let suffix = profileID.dropFirst("profile-".count)
        guard !suffix.isEmpty else { return nil }
        return "actor-\(suffix)"
    }

    /// The actor id for a picked person, or nil when it cannot be derived.
    static func actorID(for person: DiscoverPerson) -> String? {
        actorID(forProfileID: person.id)
    }

    /// Every key a member can be matched by: handle, profile id, actor id.
    static func matchKeys(for person: DiscoverPerson) -> Set<String> {
        var keys: Set<String> = [person.id]
        if !person.handle.isEmpty { keys.insert(person.handle) }
        if let actorID = actorID(for: person) { keys.insert(actorID) }
        return keys
    }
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
/// `pendingMemberKeys` holds the match keys (handle / profile id / actor id)
/// of members the viewer already has a pending follow request to, as
/// reported by the detail DTO — the store seeds its pending state from it.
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
    var pendingMemberKeys: Set<String> = []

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

/// The result of one-tap follow-all, parsed from the server's per-member
/// and per-feed status arrays. `reported` is false when the server sent
/// neither array at all — then nothing is claimed to have changed, and the
/// store reverts its optimistic state instead of showing a made-up
/// confirmation. Skipped members (self / blocked / not found) are counted,
/// never shown as followed.
struct StarterPackFollowResult: Hashable, Sendable {
    let followedHandles: [String]
    let followedFeedIDs: [String]
    let alreadyFollowingHandles: [String]
    let alreadyFollowingFeedIDs: [String]
    let pendingHandles: [String]
    let skippedHandles: [String]
    let reported: Bool

    var followedCount: Int { followedHandles.count + followedFeedIDs.count }
    var alreadyCount: Int { alreadyFollowingHandles.count + alreadyFollowingFeedIDs.count }
    var pendingCount: Int { pendingHandles.count }
    var skippedCount: Int { skippedHandles.count }

    /// Confirmation line in en-GB, e.g. "Following 12 accounts and
    /// 2 feeds · 1 follow request sent · 1 skipped". Pending and skipped
    /// are always named when present, so the line never overstates.
    var confirmation: String {
        guard reported else {
            return "Follow-all finished, but the server did not say what changed. Check the pack to see what followed."
        }
        var parts: [String] = []
        if !followedHandles.isEmpty {
            parts.append(followedHandles.count == 1 ? "1 account" : "\(followedHandles.count) accounts")
        }
        if !followedFeedIDs.isEmpty {
            parts.append(followedFeedIDs.count == 1 ? "1 feed" : "\(followedFeedIDs.count) feeds")
        }
        var line = ""
        if !parts.isEmpty {
            line = "Following \(parts.joined(separator: " and "))"
        }
        var suffixes: [String] = []
        if !pendingHandles.isEmpty {
            suffixes.append(pendingHandles.count == 1 ? "1 follow request sent" : "\(pendingHandles.count) follow requests sent")
        }
        if !skippedHandles.isEmpty {
            suffixes.append(skippedHandles.count == 1 ? "1 skipped" : "\(skippedHandles.count) skipped")
        }
        if line.isEmpty {
            if suffixes.isEmpty { return "You already follow everything in this pack." }
            line = suffixes.joined(separator: " · ")
            return line.prefix(1).uppercased() + String(line.dropFirst())
        }
        if !suffixes.isEmpty {
            line += " · " + suffixes.joined(separator: " · ")
        }
        return line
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
        if !unresolvableMembers.isEmpty {
            let names = unresolvableMembers.map { "@\($0.handle.isEmpty ? $0.id : $0.handle)" }.joined(separator: ", ")
            return "\(names) can't be added to a pack — Modula doesn't expose an account id for them yet."
        }
        if feeds.count > StarterPackLimits.maxFeeds {
            return "A pack holds up to \(StarterPackLimits.maxFeeds) feeds."
        }
        return nil
    }

    /// Members the server cannot take: picked people whose profile id
    /// carries no derivable actor id (see StarterPackActorID). They block
    /// the create rather than being silently dropped.
    var unresolvableMembers: [DiscoverPerson] {
        members.filter { StarterPackActorID.actorID(for: $0) == nil }
    }

    /// Actor ids the server's `members` field takes, in pack order.
    var memberActorIDs: [String] {
        members.compactMap { StarterPackActorID.actorID(for: $0) }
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
        let decodedMembers = decodeMembers(from: value)
        return StarterPack(
            id: id,
            title: title,
            description: value["description"]?.string ?? "",
            authorHandle: value["ownerHandle"]?.string ?? value["owner_handle"]?.string
                ?? value["authorHandle"]?.string ?? value["author_handle"]?.string ?? "",
            authorDisplayName: value["authorDisplayName"]?.string ?? value["author_display_name"]?.string,
            authorAvatarURL: (value["authorAvatarUrl"]?.string ?? value["author_avatar_url"]?.string ?? value["authorAvatar"]?.string)
                .flatMap(URL.init(string:)),
            members: decodedMembers.members,
            feeds: decodeFeeds(from: value),
            followCount: value["followCount"]?.int ?? value["follow_count"]?.int ?? value["followerCount"]?.int ?? value["follower_count"]?.int ?? 0,
            createdAt: decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string),
            updatedAt: decodeDate(value["updatedAt"]?.string ?? value["updated_at"]?.string),
            pendingMemberKeys: decodedMembers.pendingKeys
        )
    }

    static func followResult(from value: JSONValue, pack: StarterPack) -> StarterPackFollowResult {
        // The server's shape (server #361): members: [{actorId, handle,
        // status}], feeds: [{feedId, title, status}], plus a summary.
        // Status drives the bucket — never a missing list, never a guess.
        let memberEntries = value["members"]?.array
        let feedEntries = value["feeds"]?.array
        let reported = memberEntries != nil || feedEntries != nil
        // Actor id -> handle for entries whose handle is null (the server
        // sends handle null for skipped-not-found members).
        var handleByActorID: [String: String] = [:]
        for member in pack.members {
            if let actorID = StarterPackActorID.actorID(for: member), !member.handle.isEmpty {
                handleByActorID[actorID] = member.handle
            }
        }
        var followedHandles: [String] = []
        var alreadyFollowingHandles: [String] = []
        var pendingHandles: [String] = []
        var skippedHandles: [String] = []
        for entry in memberEntries ?? [] {
            let actorID = entry["actorId"]?.string ?? entry["actor_id"]?.string ?? ""
            guard let handle = entry["handle"]?.string ?? handleByActorID[actorID] ?? (actorID.isEmpty ? nil : actorID),
                  !handle.isEmpty
            else { continue }
            switch entry["status"]?.string {
            case "followed": followedHandles.append(handle)
            case "already-following": alreadyFollowingHandles.append(handle)
            case "pending": pendingHandles.append(handle)
            case "skipped-self", "skipped-blocked", "skipped-not-found": skippedHandles.append(handle)
            default: break
            }
        }
        var followedFeedIDs: [String] = []
        var alreadyFollowingFeedIDs: [String] = []
        for entry in feedEntries ?? [] {
            guard let feedID = entry["feedId"]?.string ?? entry["feed_id"]?.string ?? entry["id"]?.string else { continue }
            switch entry["status"]?.string {
            case "followed": followedFeedIDs.append(feedID)
            case "already-following": alreadyFollowingFeedIDs.append(feedID)
            default: break
            }
        }
        return StarterPackFollowResult(
            followedHandles: followedHandles,
            followedFeedIDs: followedFeedIDs,
            alreadyFollowingHandles: alreadyFollowingHandles,
            alreadyFollowingFeedIDs: alreadyFollowingFeedIDs,
            pendingHandles: pendingHandles,
            skippedHandles: skippedHandles,
            reported: reported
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

    /// Members arrive as server wrappers {actorId, profile, available,
    /// followed, pending} (server #361). The person is decoded from the
    /// NESTED profile — the wrapper itself has no id/handle — with the
    /// wrapper's followed state applied, and the wrapper's actorId (or the
    /// one derived from the profile id) recorded as pending keys when the
    /// viewer already has a follow request out. A member whose profile is
    /// null (deleted / not visible) still renders, as an "Unavailable
    /// account" row, so the count stays truthful instead of silently
    /// dropping the member. Bare profile objects and handle lists are
    /// still tolerated for older payloads.
    private static func decodeMembers(from value: JSONValue) -> (members: [DiscoverPerson], pendingKeys: Set<String>) {
        guard let expanded = value["members"]?.array, !expanded.isEmpty else {
            let handles = stringArray(value["memberHandles"] ?? value["member_handles"]) ?? []
            let members = handles.map { handle in
                DiscoverPerson(
                    id: handle, handle: handle, displayName: handle, kind: nil, bio: nil,
                    avatarURL: nil, followerCount: nil, followingCount: nil, postCount: nil,
                    isFollowing: false, followsViewer: false, isVerified: false, joinedAt: nil
                )
            }
            return (members, [])
        }
        var members: [DiscoverPerson] = []
        var pendingKeys: Set<String> = []
        for entry in expanded {
            if let wrapper = memberWrapper(entry) {
                members.append(wrapper.person)
                if wrapper.pending { pendingKeys.formUnion(wrapper.keys) }
                continue
            }
            // Bare profile object (pre-wrapper payloads): decode directly.
            if let person = DiscoverPayloadDecoder.person(entry) {
                members.append(person)
            }
        }
        return (members, pendingKeys)
    }

    /// Decode one member wrapper. Returns nil when the entry is not a
    /// wrapper (no actorId/profile keys), so the caller can try the bare
    /// profile shape instead.
    private static func memberWrapper(_ entry: JSONValue) -> (person: DiscoverPerson, pending: Bool, keys: Set<String>)? {
        let actorID = entry["actorId"]?.string ?? entry["actor_id"]?.string
        let profileValue = entry["profile"]
        guard actorID != nil || profileValue != nil else { return nil }
        let followed = entry["followed"]?.bool ?? false
        let pending = entry["pending"]?.bool ?? false
        var keys: Set<String> = []
        if let actorID, !actorID.isEmpty { keys.insert(actorID) }
        if let handle = profileValue?["handle"]?.string, !handle.isEmpty { keys.insert(handle) }
        if let profile = profileValue, let person = DiscoverPayloadDecoder.person(profile) {
            if let profileID = profile["id"]?.string, !profileID.isEmpty { keys.insert(profileID) }
            // Rebuild with the wrapper's followed state: the nested
            // profile's own isFollowing is viewer-relative to the profile
            // fetch, the wrapper's is authoritative for this pack.
            let personWithState = DiscoverPerson(
                id: person.id, handle: person.handle, displayName: person.displayName,
                kind: person.kind, bio: person.bio, avatarURL: person.avatarURL,
                followerCount: person.followerCount, followingCount: person.followingCount,
                postCount: person.postCount, isFollowing: followed,
                followsViewer: person.followsViewer, isVerified: person.isVerified,
                joinedAt: person.joinedAt
            )
            return (personWithState, pending, keys)
        }
        // No showable profile: keep the row so the member still counts.
        let unavailable = DiscoverPerson(
            id: actorID ?? "unavailable", handle: "", displayName: "Unavailable account",
            kind: nil, bio: nil, avatarURL: nil, followerCount: nil, followingCount: nil,
            postCount: nil, isFollowing: false, followsViewer: false, isVerified: false,
            joinedAt: nil
        )
        return (unavailable, pending, keys)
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
