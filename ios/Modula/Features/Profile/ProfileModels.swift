import Foundation

typealias ProfileID = String
typealias ProfileHandle = String

enum ProfileIdentity: Hashable, Sendable, CustomStringConvertible {
    case me
    case handle(ProfileHandle)
    case id(ProfileID)

    var description: String {
        switch self {
        case .me: "me"
        case .handle(let handle): handle
        case .id(let id): id
        }
    }

    /// Prefer handle for Greenfield GET /v1/profiles/:handle.
    var lookupHandle: ProfileHandle? {
        switch self {
        case .me: nil
        case .handle(let handle): handle
        case .id: nil
        }
    }

    static func resolving(routeUserID: String?) -> ProfileIdentity {
        guard let routeUserID, !routeUserID.isEmpty else { return .me }
        return .handle(routeUserID)
    }
}

enum ProfileVisibility: String, Hashable, Sendable {
    case `public`, followers, `private`

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "followers": self = .followers
        // Greenfield enforces the legacy "teams" identity scope exactly
        // like followers. Reading it as private would tell the owner a
        // privacy story the server does not keep; unchanged visibility
        // is never rewritten, so the stored scope itself is preserved.
        case "teams": self = .followers
        case "private": self = .private
        default: self = .public
        }
    }

    var displayTitle: String {
        switch self {
        case .public: "Public"
        case .followers: "Followers"
        case .private: "Private"
        }
    }
}

struct ProfileLink: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let url: URL?
    let domain: String?
    let visibility: ProfileVisibility
}

struct ProfileLocation: Hashable, Sendable {
    let label: String
    let visibility: ProfileVisibility
}

struct ProfileFocusStatus: Hashable, Sendable {
    let id: String
    let label: String
    let message: String?
}

struct ProfileIdentityClaim: Hashable, Sendable {
    let kind: String?
    let label: String?
    let verified: Bool
}

enum ProfileFollowState: Hashable, Sendable {
    case none
    case following
    /// Reserved — Greenfield profiles do not emit approval state today.
    case requested

    init(isFollowing: Bool) {
        self = isFollowing ? .following : .none
    }

    var title: String {
        switch self {
        case .none: "Follow"
        case .following: "Following"
        case .requested: "Requested"
        }
    }
}

struct ModulaProfile: Identifiable, Hashable, Sendable {
    let id: ProfileID
    /// The actor id (actor-<accountId>) — a DIFFERENT id space from `id`,
    /// which is the profile id (profile-<accountId>). Anything keyed on
    /// authorship (posts, follows, custom-feed `profiles` rules) must use
    /// the actor id, never the profile id. Nil when the server is too old
    /// to emit `actorId`.
    let actorID: String?
    let handle: ProfileHandle
    let displayName: String
    let kind: String
    let avatarURL: URL?
    let coverURL: URL?
    let coverColour: String?
    let bio: String
    let headline: String?
    let pronouns: String?
    let location: ProfileLocation?
    let website: ProfileLink?
    let languages: [String]
    let presentation: ProfilePresentation
    let coverFocalPoint: CoverFocalPoint?
    let followerCount: Int
    let followingCount: Int
    let moduleCount: Int
    let postCount: Int
    let joinedAt: Date?
    let focusStatus: ProfileFocusStatus?
    let identityClaims: [ProfileIdentityClaim]
    let links: [ProfileLink]
    let featuredModuleIds: [String]
    /// Custom profile tabs (DESIGN §10): additive — nil when the server is
    /// too old to send them; the strip falls back to the canonical five.
    let tabs: [ProfileTabDto]?
    /// Profile badges (identity-transfer DESIGN §7): additive — empty when
    /// the server is too old to send them; renders nothing when empty.
    let badges: [ProfileBadge]
    /// Company Pages page block (company-pages DESIGN §1.3): additive —
    /// present only when this identity has a page record. The category
    /// chip, verified-organisation marker, About and links render only
    /// from this block; there is no other page-kind signal (§8 rule 1).
    let page: ProfilePageBlock?
    /// Company Pages affiliations (DESIGN §2.4): additive — only the
    /// rows that pass the full public display rule (§2.3), applied
    /// server-side. Renders the "Affiliated with" line; empty renders
    /// nothing.
    let affiliations: [AffiliationByline]
    var isFollowing: Bool
    var followsViewer: Bool
    let version: Int?
    let visibility: ProfileVisibility?
    let verification: VerificationBadge

    init(
        id: ProfileID,
        actorID: String? = nil,
        handle: ProfileHandle,
        displayName: String,
        kind: String,
        avatarURL: URL?,
        coverURL: URL?,
        coverColour: String?,
        bio: String,
        headline: String? = nil,
        pronouns: String?,
        location: ProfileLocation?,
        website: ProfileLink?,
        languages: [String] = [],
        presentation: ProfilePresentation = .unspecified,
        coverFocalPoint: CoverFocalPoint? = nil,
        followerCount: Int,
        followingCount: Int,
        moduleCount: Int,
        postCount: Int,
        joinedAt: Date?,
        focusStatus: ProfileFocusStatus?,
        identityClaims: [ProfileIdentityClaim],
        links: [ProfileLink],
        featuredModuleIds: [String],
        tabs: [ProfileTabDto]? = nil,
        badges: [ProfileBadge] = [],
        page: ProfilePageBlock? = nil,
        affiliations: [AffiliationByline] = [],
        isFollowing: Bool,
        followsViewer: Bool,
        version: Int?,
        visibility: ProfileVisibility?,
        verification: VerificationBadge = .unverified
    ) {
        self.id = id
        self.actorID = actorID
        self.handle = handle
        self.displayName = displayName
        self.kind = kind
        self.avatarURL = avatarURL
        self.coverURL = coverURL
        self.coverColour = coverColour
        self.bio = bio
        self.headline = headline
        self.pronouns = pronouns
        self.location = location
        self.website = website
        self.languages = languages
        self.presentation = presentation
        self.coverFocalPoint = coverFocalPoint
        self.followerCount = followerCount
        self.followingCount = followingCount
        self.moduleCount = moduleCount
        self.postCount = postCount
        self.joinedAt = joinedAt
        self.focusStatus = focusStatus
        self.identityClaims = identityClaims
        self.links = links
        self.featuredModuleIds = featuredModuleIds
        self.tabs = tabs
        self.badges = badges
        self.page = page
        self.affiliations = affiliations
        self.isFollowing = isFollowing
        self.followsViewer = followsViewer
        self.version = version
        self.visibility = visibility
        self.verification = verification
    }

    var initials: String {
        let parts = displayName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(displayName.prefix(2)).uppercased()
    }

    var routeID: String { handle.isEmpty ? id : handle }
    var isVerified: Bool { verification.isVerified || identityClaims.contains(where: \.verified) }

    /// The badge to render. The server's `verification` object wins; a legacy
    /// verified identity claim falls back to the standard blue seal.
    var effectiveBadge: VerificationBadge {
        verification.isVerified ? verification : (isVerified ? .legacyVerified : .unverified)
    }
    var followState: ProfileFollowState { .init(isFollowing: isFollowing) }
    var shareURL: URL {
        ModulaShareLink.profile(routeID)
    }

    /// Identity art shares the identity's canonical address, never the
    /// raw media URL.
    func mediaSharePayload(title: String, imageURL: URL?) -> SharePayload {
        .content(.init(kind: .media, title: title, subtitle: displayName,
                       url: shareURL, imageURL: imageURL, access: .link))
    }

    var publicLinks: [ProfileLink] {
        var items = links.filter { ProfileFieldPrivacy.isPublic($0.visibility) }
        if let website, ProfileFieldPrivacy.isPublic(website.visibility), !items.contains(where: { $0.id == website.id }) {
            items.insert(website, at: 0)
        }
        return items
    }

    /// Local visitor presentation. Not a security authority — Greenfield remains truth.
    var visitorVisible: ModulaProfile {
        ModulaProfile(
            id: id,
            handle: handle,
            displayName: displayName,
            kind: kind,
            avatarURL: avatarURL,
            coverURL: coverURL,
            coverColour: coverColour,
            bio: bio,
            headline: headline,
            pronouns: pronouns,
            location: ProfileFieldPrivacy.isPublic(location?.visibility) ? location : nil,
            website: website.flatMap { ProfileFieldPrivacy.isPublic($0.visibility) ? $0 : nil },
            languages: languages,
            presentation: presentation,
            coverFocalPoint: coverFocalPoint,
            followerCount: followerCount,
            followingCount: followingCount,
            moduleCount: moduleCount,
            postCount: postCount,
            joinedAt: joinedAt,
            focusStatus: focusStatus,
            identityClaims: identityClaims,
            links: publicLinks,
            featuredModuleIds: featuredModuleIds,
            tabs: tabs,
            badges: badges,
            page: page,
            affiliations: affiliations,
            isFollowing: isFollowing,
            followsViewer: followsViewer,
            version: version,
            visibility: visibility,
            verification: verification
        )
    }
}

struct ProfilePeoplePage: Sendable, Equatable {
    var items: [ModulaProfile]
    var nextCursor: String?
    var hasMore: Bool
    /// The order the server says it actually applied, when it says
    /// so at all. An older server ignores the order parameter and
    /// echoes nothing, and nil must never be read as known-first.
    var appliedOrder: String? = nil
}

struct ProfilePostPage: Sendable, Equatable {
    var items: [SocialPost]
    var nextCursor: String?
    var hasMore: Bool
    /// The view and sort the server says it actually applied, when
    /// it says so at all. An older server ignores both parameters
    /// and echoes nothing; nil is unconfirmed, never a match.
    var appliedView: String? = nil
    var appliedSort: String? = nil
}

struct ProfileModulePage: Sendable, Equatable {
    var items: [CatalogueProduct]
    var nextCursor: String?
    var hasMore: Bool
}

struct ProfileEditDraft: Equatable, Sendable {
    var displayName: String
    var bio: String
    var headline: String
    var visibility: ProfileVisibility
    var expectedVersion: Int?
    var accent: ProfileAccent?
    var featuredModuleIDs: [String]
    var links: [ProfileLink]
    /// Real Greenfield fields, edited as plain text. Location and website
    /// are sent public: the API does not enforce per-field privacy, so the
    /// editor must not offer a privacy choice it cannot keep.
    var pronouns: String = ""
    var location: String = ""
    var website: String = ""
    var websiteLabel: String = "Website"
    /// The identity look colour (find 409), the public cover colour
    /// the server already stores. Nil is no chosen colour.
    var coverColour: String? = nil

    static func from(_ profile: ModulaProfile) -> Self {
        Self(
            displayName: profile.displayName,
            bio: profile.bio,
            headline: profile.headline ?? "",
            visibility: profile.visibility ?? .public,
            expectedVersion: profile.version,
            accent: profile.presentation.accent,
            featuredModuleIDs: profile.featuredModuleIds,
            links: profile.links,
            pronouns: profile.pronouns ?? "",
            location: profile.location?.label ?? "",
            website: profile.website?.url?.absoluteString ?? "",
            websiteLabel: profile.website?.label ?? "Website",
            coverColour: profile.coverColour
        )
    }
}

enum ProfileLoadState: Equatable, Sendable {
    case idle
    case loading
    case refreshing
    case loaded
    case failed(String)
    case notFound
    case unavailable
}

struct ProfileSessionState: Equatable {
    var profile: ModulaProfile?
    var loadState: ProfileLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
    var posts = ProfileCollectionState<SocialPost>()
    /// Filtered or re-sorted shelf pages, by query key. The standing
    /// posts page above is never overwritten by a view.
    var shelfPosts: [String: ProfileCollectionState<SocialPost>] = [:]
    var modules = ProfileCollectionState<CatalogueProduct>()
    var followers = ProfileCollectionState<ModulaProfile>()
    var following = ProfileCollectionState<ModulaProfile>()
    var overviewPreviewPosts: [SocialPost] = []
    var scrollOffsets: [ProfileSection: CGFloat] = [:]
}

struct ProfileCollectionState<Item: Equatable>: Equatable {
    var items: [Item] = []
    var nextCursor: String?
    var hasMore = false
    var loadState: ProfileLoadState = .idle
    var lastError: String?
    /// A later page is in flight (the rows already loaded stay on screen).
    var isLoadingMore = false
    /// The later page failed. Kept apart from `lastError` (first page / refresh)
    /// so the footer can retry the same cursor instead of starting over.
    var pageError: String?
    /// Bumped by every people request for this list, and captured at request
    /// start: a completion whose generation is no longer current was
    /// superseded (a refresh, even one that lands on the same cursor) and
    /// must not write. Per list, not per store, so followers and following
    /// loading concurrently never invalidate each other. The store's account
    /// epoch covers reset-and-recreate, where this counter starts over.
    var requestGeneration = 0
    /// People lists: the server-echoed order this list was fetched
    /// under. Headings that name an order may only render when this
    /// confirms it; nil is the standing list, unheaded.
    var appliedOrder: String?
}

/// Audit 7: what Connections may honestly claim about its two source lists.
/// The intersection is only "complete" when both lists loaded in full; a
/// missing page or a failed refresh is partial, never a true empty.
enum ProfileConnectionsPresentation: Equatable {
    case loading
    case failed
    case partial
    case complete

    static func resolve(_ sources: [ProfileCollectionState<ModulaProfile>]) -> Self {
        if sources.contains(where: { $0.loadState == .idle || $0.loadState == .loading }) {
            return .loading
        }
        if sources.contains(where: {
            if case .failed = $0.loadState { return true }
            return false
        }) {
            return .failed
        }
        if sources.contains(where: {
            $0.hasMore || $0.isLoadingMore || $0.pageError != nil
                || $0.lastError != nil || $0.loadState == .refreshing
        }) {
            return .partial
        }
        return .complete
    }
}

/// Footer under a people list (or Connections, over both sources): a spinner
/// only while a request is really in flight, otherwise the action that can
/// actually make progress — retry the failed page, retry the refresh, or
/// load the next page.
enum ProfilePeopleFooter: Equatable {
    case none
    case loading
    case loadMore
    case retryPage(String)
    case retryRefresh(String)

    static func resolve(_ sources: [ProfileCollectionState<ModulaProfile>]) -> Self {
        if sources.contains(where: { $0.isLoadingMore || $0.loadState == .refreshing }) {
            return .loading
        }
        if let message = sources.compactMap(\.pageError).first { return .retryPage(message) }
        if let message = sources.compactMap(\.lastError).first { return .retryRefresh(message) }
        if sources.contains(where: \.hasMore) { return .loadMore }
        return .none
    }
}

enum ProfilePayloadDecoder {
    static func profile(from value: JSONValue) -> ModulaProfile? {
        let payload = value["profile"] ?? value
        let id = payload["id"]?.string
        guard let id else { return nil }
        let handle = payload["handle"]?.string ?? id
        let display = payload["displayName"]?.string ?? payload["name"]?.string ?? handle
        let claims = (payload["identityClaims"]?.array ?? []).map(claim)
        let links = (payload["links"]?.array ?? []).compactMap(link)
        let website = payload["website"].flatMap(link)
        let locationValue = payload["location"]
        let location: ProfileLocation? = {
            guard let label = locationValue?["label"]?.string, !label.isEmpty else { return nil }
            return ProfileLocation(
                label: label,
                visibility: ProfileVisibility(parsing: locationValue?["visibility"]?.string)
            )
        }()
        let focus = payload["focusStatus"].map {
            ProfileFocusStatus(
                id: $0["id"]?.string ?? "focus",
                label: $0["label"]?.string ?? "Available",
                message: emptyToNil($0["message"]?.string)
            )
        }
        return ModulaProfile(
            id: id,
            actorID: payload["actorId"]?.string ?? payload["actor_id"]?.string,
            handle: handle,
            displayName: display,
            // Absent is unknown, never a person: a missing kind used
            // to dress a company in a person's Focus (IdentityKind).
            kind: payload["kind"]?.string ?? "",
            avatarURL: url(payload["avatarUri"]?.string ?? payload["avatarUrl"]?.string ?? payload["avatar"]?.string),
            coverURL: url(payload["coverUri"]?.string ?? payload["coverUrl"]?.string ?? payload["cover"]?.string),
            coverColour: emptyToNil(payload["coverColour"]?.string ?? payload["cover_colour"]?.string),
            bio: payload["bio"]?.string ?? "",
            headline: emptyToNil(payload["headline"]?.string ?? payload["tagline"]?.string),
            pronouns: emptyToNil(payload["pronouns"]?.string),
            location: location,
            website: website,
            languages: (payload["languages"]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty },
            presentation: ProfilePresentation.decode(from: payload["presentation"] ?? payload["profilePresentation"]),
            coverFocalPoint: {
                let point = payload["coverFocalPoint"] ?? payload["cover_focal_point"]
                guard let x = point?["x"]?.number, let y = point?["y"]?.number else { return nil }
                return CoverFocalPoint(x: x, y: y)
            }(),
            followerCount: payload["followerCount"]?.int ?? payload["follower_count"]?.int ?? 0,
            followingCount: payload["followingCount"]?.int ?? payload["following_count"]?.int ?? 0,
            moduleCount: payload["moduleCount"]?.int ?? payload["module_count"]?.int ?? 0,
            postCount: payload["postCount"]?.int ?? payload["post_count"]?.int ?? 0,
            joinedAt: SocialPayloadDecoder.decodeDate(payload["joinedAt"]?.string ?? payload["joined_at"]?.string),
            focusStatus: focus,
            identityClaims: claims,
            links: links,
            featuredModuleIds: (payload["featuredModuleIds"]?.array ?? payload["featured_module_ids"]?.array ?? [])
                .compactMap(\.string),
            tabs: payload["tabs"].map { ProfileTabDto.decodeList($0) },
            badges: ProfileBadge.decodeList(payload["badges"]),
            page: ProfilePageBlock.from(payload["page"]),
            affiliations: AffiliationByline.decodeList(payload["affiliations"]),
            isFollowing: payload["isFollowing"]?.bool ?? payload["is_following"]?.bool ?? false,
            followsViewer: payload["followsViewer"]?.bool ?? payload["follows_viewer"]?.bool ?? false,
            version: payload["version"]?.int,
            visibility: payload["visibility"]?.string.map { ProfileVisibility(parsing: $0) },
            verification: VerificationBadge.from(payload: payload)
        )
    }

    static func peoplePage(from value: JSONValue) -> ProfilePeoplePage {
        let items = (value["items"]?.array ?? value.array ?? []).compactMap(profile)
        let next = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let hasMore = value["hasMore"]?.bool ?? value["has_more"]?.bool ?? (next != nil)
        return ProfilePeoplePage(items: items, nextCursor: next, hasMore: hasMore,
                                 appliedOrder: value["applied"]?["order"]?.string)
    }

    static func postPage(from value: JSONValue) -> ProfilePostPage {
        let home = SocialPayloadDecoder.homePage(from: value)
        return ProfilePostPage(items: home.items, nextCursor: home.nextCursor, hasMore: home.hasMore,
                               appliedView: value["applied"]?["view"]?.string,
                               appliedSort: value["applied"]?["sort"]?.string)
    }

    private static func link(_ value: JSONValue) -> ProfileLink? {
        let id = value["id"]?.string ?? value["url"]?.string
        guard let id else { return nil }
        return ProfileLink(
            id: id,
            label: value["label"]?.string ?? value["title"]?.string ?? value["domain"]?.string ?? "Link",
            url: url(value["url"]?.string),
            domain: emptyToNil(value["domain"]?.string),
            visibility: ProfileVisibility(parsing: value["visibility"]?.string)
        )
    }

    private static func claim(_ value: JSONValue) -> ProfileIdentityClaim {
        let verified = value["verified"]?.bool == true
            || value["status"]?.string?.lowercased() == "verified"
        return ProfileIdentityClaim(
            kind: emptyToNil(value["kind"]?.string ?? value["type"]?.string),
            label: emptyToNil(value["label"]?.string ?? value["title"]?.string),
            verified: verified
        )
    }

    private static func url(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), !raw.isEmpty else { return nil }
        return url
    }

    private static func emptyToNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum ProfileCountFormatter {
    /// Cached (one NumberFormatter per call showed up on every profile header redraw).
    nonisolated(unsafe) private static let compactFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        formatter.locale = .current
        return formatter
    }()
    nonisolated(unsafe) private static let decimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    static func compact(_ value: Int) -> String {
        let formatter = compactFormatter
        if value < 1_000 { return formatter.string(from: NSNumber(value: value)) ?? "\(value)" }
        if value < 1_000_000 {
            let scaled = Double(value) / 1_000
            let text = formatter.string(from: NSNumber(value: scaled)) ?? String(format: "%.1f", scaled)
            return text.replacingOccurrences(of: ".0", with: "") + "K"
        }
        let scaled = Double(value) / 1_000_000
        let text = formatter.string(from: NSNumber(value: scaled)) ?? String(format: "%.1f", scaled)
        return text.replacingOccurrences(of: ".0", with: "") + "M"
    }

    static func accessibility(_ value: Int, noun: String) -> String {
        let number = decimalFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
        return "\(number) \(noun)"
    }
}
