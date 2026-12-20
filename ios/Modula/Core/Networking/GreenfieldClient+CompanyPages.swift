import Foundation

/// Company Pages (company-pages DESIGN.md §§1–7; server contract shipped
/// in production at migration tip 170, commit ab7a72f9): a page is a 1:1
/// extension record on an `organisation`/`team` identity; roles are
/// permissions held by a person's primary actor; affiliations are
/// dual-consent display facts. Models are hand-written against the shipped
/// server code (`domains/company-pages/service.ts`), following
/// `GreenfieldClient+Identities.swift` conventions: every call goes
/// through `authenticatedJSON` and decodes from `JSONValue`.
///
/// Contract (register-company-pages-routes.ts):
/// - `POST /v1/me/identities/:actorId/page` `{category, about?, links?}` —
///   create the page record for an owned organisation/team identity.
/// - `PATCH /v1/me/identities/:actorId/page` — owner or Admin.
/// - `DELETE /v1/me/identities/:actorId/page` — owner only, step-up
///   `page_delete`; a `STEP_UP_REQUIRED` error is surfaced to the caller.
/// - `GET /v1/me/pages` — `{pages: [{actorId, handle, displayName,
///   category, access, role}]}`: owned pages (`access: "owner"`) plus
///   role-held pages (`access`/`role`: "admin" | "editor"). The
///   switcher's source of truth.
/// - `POST /v1/pages/:actorId/roles` `{personHandle, role}` — Admin
///   grants are owner-only + step-up `page_admin_grant`.
/// - `DELETE /v1/pages/:actorId/roles/:personActorId` — revoke / resign.
/// - `GET /v1/pages/:actorId/team` — manage view (owner/Admin): roles +
///   affiliations incl. pending and hidden states.
/// - `GET /v1/pages/:actorId/communities` — `{communities, broadcastChannels}`
///   the page owns (§5); public read.
/// - `POST /v1/pages/:actorId/affiliations` `{personHandle, title}` —
///   page-side invite. `POST /v1/me/affiliations` `{pageHandle, title}` —
///   person-side request. `GET /v1/me/affiliation-invites` — the inbox,
///   both directions. `GET /v1/me/affiliations` — the caller's own
///   person-side rows in every state, both hide flags included.
///   `POST /v1/me/affiliations/:id/accept|decline|revoke`,
///   `PATCH /v1/me/affiliations/:id` `{personHidden?|pageHidden?}`.
/// - Profile DTOs gain `page` (§1.3) and `affiliations` (§2.4) blocks;
///   post authors carry them via the full profile DTO, comment authors
///   and messaging participants carry `affiliations` only. The server
///   returns ONLY displayable affiliation rows (active, not hidden on
///   that side, page owner's organisation verification gate met), so the
///   client renders exactly what the DTO carries and invents nothing.
/// - Acting-as is not an endpoint: post create and comment create/reply
///   accept the `X-Acting-Actor` header (see GreenfieldClient's acting
///   helpers). The draft-sync publish endpoint does NOT resolve it.

// MARK: - Page categories (server enum, §9 Q1 — fixed, decided)

/// The fixed server category enum (`PAGE_CATEGORIES` in the service).
/// The picker is fed only by this list — never free text (§8 rule 1).
enum PageCategory: String, CaseIterable, Identifiable, Sendable {
    case company, brand, publication, community, creator

    var id: String { rawValue }

    var label: String {
        switch self {
        case .company: "Company"
        case .brand: "Brand"
        case .publication: "Publication"
        case .community: "Community"
        case .creator: "Creator"
        }
    }

    static func label(for raw: String) -> String {
        PageCategory(rawValue: raw)?.label ?? raw.capitalized
    }
}

// MARK: - Page DTOs (§§1.3, 2.4)

/// One public link on a page record: `{label, url}`, http/https only,
/// at most 8 per page (server-validated).
struct PageLinkItem: Equatable, Hashable, Sendable, Identifiable {
    var label: String
    var url: String

    var id: String { "\(label)|\(url)" }

    static func from(_ value: JSONValue) -> PageLinkItem? {
        guard let label = value["label"]?.string, let url = value["url"]?.string else { return nil }
        return PageLinkItem(label: label, url: url)
    }

    var json: JSONValue { .object(["label": .string(label), "url": .string(url)]) }
}

/// The profile DTO's `page` block (§1.3): present only when the identity
/// has a page record. `verifiedOrganisation` is derived server-side at
/// read time from the CURRENT owner's organisation verification — the
/// marker renders only from this field, never from a stored flag
/// (§8 rule 4). `teamCount` counts exactly the publicly displayed
/// affiliation rows, and reads 0 while the verification gate is unmet.

/// Find 453: opening hours as the server publishes them — the page's
/// own IANA zone, weekly intervals and date overrides. Open-now and
/// the next change arrive derived from the server as UTC instants, so
/// this iPhone renders them in the visitor's time and never recomputes
/// a claim the server did not make.
struct PageHoursInterval: Equatable, Hashable, Sendable {
    var opens: String
    var closes: String
    static func from(_ value: JSONValue) -> PageHoursInterval? {
        guard let opens = value["opens"]?.string, let closes = value["closes"]?.string else { return nil }
        return PageHoursInterval(opens: opens, closes: closes)
    }
    var json: JSONValue { .object(["opens": .string(opens), "closes": .string(closes)]) }
}

struct PageOpeningHours: Equatable, Hashable, Sendable {
    var timeZone: String
    var weekly: [String: [PageHoursInterval]]
    var overrides: [Override]

    struct Override: Equatable, Hashable, Sendable {
        var date: String
        var intervals: [PageHoursInterval]
    }

    static let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    static func dayLabel(_ day: String) -> String {
        ["mon": "Monday", "tue": "Tuesday", "wed": "Wednesday", "thu": "Thursday",
         "fri": "Friday", "sat": "Saturday", "sun": "Sunday"][day] ?? day
    }

    /// One interval a day, no overrides and no 24:00 (a midnight
    /// close has no picker position, and rewriting it to 23:59 on
    /// save would be a silent edit): what the editor on this iPhone
    /// can change without destroying anything. Anything richer is
    /// shown and preserved, never flattened on save.
    var isSimple: Bool {
        overrides.isEmpty
            && weekly.values.allSatisfy { $0.count <= 1 }
            && weekly.values.flatMap { $0 }.allSatisfy { $0.opens != "24:00" && $0.closes != "24:00" }
    }

    static func from(_ value: JSONValue?) -> PageOpeningHours? {
        guard let value, let timeZone = value["timeZone"]?.string else { return nil }
        var weekly: [String: [PageHoursInterval]] = [:]
        for day in days {
            weekly[day] = (value["weekly"]?[day]?.array ?? []).compactMap(PageHoursInterval.from)
        }
        let overrides = (value["overrides"]?.array ?? []).compactMap { item -> Override? in
            guard let date = item["date"]?.string else { return nil }
            return Override(date: date, intervals: (item["intervals"]?.array ?? []).compactMap(PageHoursInterval.from))
        }
        return PageOpeningHours(timeZone: timeZone, weekly: weekly, overrides: overrides)
    }

    var json: JSONValue {
        .object([
            "timeZone": .string(timeZone),
            "weekly": .object(Dictionary(uniqueKeysWithValues: Self.days.map {
                ($0, JSONValue.array((weekly[$0] ?? []).map(\.json)))
            })),
            "overrides": .array(overrides.map {
                .object(["date": .string($0.date), "intervals": .array($0.intervals.map(\.json))])
            }),
        ])
    }
}

/// What a page save may claim. An older server ignores fields it
/// does not know, so hours sent and not echoed were not saved; and a
/// page that already existed (create CONFLICT) saved nothing from
/// this editor, so different hours there are not the entered ones.
enum PageHoursSaveCheck {
    static func wasDropped(hours: PageOpeningHours?, awayMessage: String?, saved: ProfilePageBlock?) -> Bool {
        if hours != nil, saved?.hours == nil { return true }
        if let awayMessage, !awayMessage.isEmpty, (saved?.awayMessage ?? "").isEmpty { return true }
        return false
    }

    static func existingDiffers(hours: PageOpeningHours?, awayMessage: String?, saved: ProfilePageBlock?) -> Bool {
        if let hours, saved?.hours != hours { return true }
        if let awayMessage, !awayMessage.isEmpty, saved?.awayMessage != awayMessage { return true }
        return false
    }
}

struct ProfilePageBlock: Equatable, Hashable, Sendable {
    var category: String
    var about: String?
    var links: [PageLinkItem]
    var verifiedOrganisation: Bool
    var teamCount: Int
    var hours: PageOpeningHours? = nil
    var openNow: Bool? = nil
    var closesAt: String? = nil
    var opensAt: String? = nil
    var awayMessage: String? = nil

    static func from(_ value: JSONValue?) -> ProfilePageBlock? {
        guard let value, let category = value["category"]?.string else { return nil }
        return ProfilePageBlock(
            category: category,
            about: value["about"]?.string,
            links: (value["links"]?.array ?? []).compactMap(PageLinkItem.from),
            verifiedOrganisation: value["verifiedOrganisation"]?.bool ?? false,
            teamCount: value["teamCount"]?.int ?? 0,
            hours: PageOpeningHours.from(value["hours"]),
            openNow: value["openNow"]?.bool,
            closesAt: value["closesAt"]?.string,
            opensAt: value["opensAt"]?.string,
            awayMessage: value["awayMessage"]?.string
        )
    }
}

/// One displayable affiliation row (§2.4), as carried by profile DTOs,
/// post/comment author payloads and messaging participants:
/// `{pageActorId, pageHandle, pageDisplayName, title}`. The server has
/// already applied the full display rule (§2.3), so a row's presence IS
/// the permission to render it. Note the shipped row carries no page
/// image URL — byline badges render the page's initials tile from
/// `pageDisplayName`, which is DTO data, not an invention.
struct AffiliationByline: Equatable, Hashable, Sendable, Identifiable {
    var pageActorId: String
    var pageHandle: String
    var pageDisplayName: String
    var title: String

    var id: String { pageActorId }

    var pageInitials: String {
        let parts = pageDisplayName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(pageDisplayName.prefix(2)).uppercased()
    }

    static func from(_ value: JSONValue) -> AffiliationByline? {
        guard let pageActorId = value["pageActorId"]?.string,
              let pageHandle = value["pageHandle"]?.string else { return nil }
        return AffiliationByline(
            pageActorId: pageActorId,
            pageHandle: pageHandle,
            pageDisplayName: value["pageDisplayName"]?.string ?? pageHandle,
            title: value["title"]?.string ?? ""
        )
    }

    static func decodeList(_ value: JSONValue?) -> [AffiliationByline] {
        (value?.array ?? []).compactMap(AffiliationByline.from)
    }
}

// MARK: - Switcher DTO (`GET /v1/me/pages`)

/// One page the caller can act on: owned (`access == "owner"`,
/// `role == nil`) or role-held (`access`/`role` == "admin" | "editor").
struct MyPage: Equatable, Sendable, Identifiable {
    var actorId: String
    var handle: String
    var displayName: String
    var category: String
    /// owner | admin | editor
    var access: String
    var role: String?

    var id: String { actorId }
    var isOwned: Bool { access == "owner" }

    /// The switcher row's detail: the caller's standing on the page.
    var accessLabel: String {
        switch access {
        case "owner": "Owner"
        case "admin": "Admin"
        case "editor": "Editor"
        default: access.capitalized
        }
    }

    static func from(_ value: JSONValue) -> MyPage? {
        // `access` is required and fail-closed: a row without it is
        // dropped rather than defaulted to "owner" — the server always
        // sends it, and defaulting a missing standing to the highest
        // one could mask a contract break as ownership.
        guard let actorId = value["actorId"]?.string,
              let access = value["access"]?.string else { return nil }
        return MyPage(
            actorId: actorId,
            handle: value["handle"]?.string ?? "",
            displayName: value["displayName"]?.string ?? value["handle"]?.string ?? "",
            category: value["category"]?.string ?? "",
            access: access,
            role: value["role"]?.string
        )
    }
}

// MARK: - Team DTOs (`GET /v1/pages/:actorId/team`)

/// One role row in the manage view: a permission held by a person's
/// primary actor. Roles are never public display (§2.4).
struct PageTeamRole: Equatable, Sendable, Identifiable {
    var personActorId: String
    var personHandle: String
    var personDisplayName: String
    /// admin | editor
    var role: String
    var grantedByAccountId: String
    var createdAt: String?

    var id: String { personActorId }

    static func from(_ value: JSONValue) -> PageTeamRole? {
        guard let personActorId = value["personActorId"]?.string else { return nil }
        return PageTeamRole(
            personActorId: personActorId,
            personHandle: value["personHandle"]?.string ?? "",
            personDisplayName: value["personDisplayName"]?.string ?? value["personHandle"]?.string ?? "",
            role: value["role"]?.string ?? "editor",
            grantedByAccountId: value["grantedByAccountId"]?.string ?? "",
            createdAt: value["createdAt"]?.string
        )
    }
}

/// One affiliation in its full manage/inbox shape (all states, both
/// hidden flags) — the DTO of the team view, the invites inbox and every
/// affiliation mutation response.
struct PageAffiliation: Equatable, Sendable, Identifiable {
    var affiliationId: String
    var pageActorId: String
    var pageHandle: String
    var pageDisplayName: String
    var personActorId: String
    var personHandle: String?
    var personDisplayName: String?
    var title: String
    /// invited | active | declined | revoked
    var state: String
    /// page | person — who initiated.
    var invitedBy: String
    var personHidden: Bool
    var pageHidden: Bool
    var createdAt: String?
    var acceptedAt: String?

    var id: String { affiliationId }
    var isInvited: Bool { state == "invited" }
    var isActive: Bool { state == "active" }

    /// Displayable on the page's roster under the manage view's own data:
    /// active and not page-hidden. (The public header additionally needs
    /// the verification gate, which only the profile DTO carries —
    /// applied via `PageTeam.publicRoster(verifiedOrganisation:)`; the
    /// manage view is private to owner/Admin, so it shows every state.)
    var showsOnPageRoster: Bool { isActive && !pageHidden }

    /// The server only accepts hide changes once a row is active
    /// (`patchAffiliation` refuses invited and closed rows), and only
    /// invited/active rows can be revoked. Controls follow exactly
    /// that, so the screen never offers an action the server refuses.
    var canChangePersonVisibility: Bool { isActive }
    var canRevoke: Bool { isInvited || isActive }

    /// Person-side state copy for My Affiliations. Deliberately never
    /// claims a row is shown publicly: this DTO does not carry the
    /// page owner's organisation-verification gate, so "active" is all
    /// the client actually knows. Both hide flags are named when set.
    var personStateLabel: String {
        switch state {
        case "invited":
            return invitedBy == "page"
                ? "Invited — waiting for you"
                : "Requested — waiting for the page"
        case "active":
            switch (personHidden, pageHidden) {
            case (true, true): return "Active — hidden by you and by the page"
            case (true, false): return "Active — hidden by you"
            case (false, true): return "Active — hidden by the page"
            case (false, false): return "Active"
            }
        case "declined": return "Declined"
        case "revoked": return "Revoked"
        default: return state.capitalized
        }
    }

    /// Withdrawing your own still-pending request and revoking an
    /// agreed affiliation are the same server call, but not the same
    /// act — label the one the person is actually doing.
    var revokeActionLabel: String {
        isInvited && invitedBy != "page" ? "Withdraw request" : "Revoke"
    }

    /// Unhiding only clears `personHidden`. Public display also needs
    /// the page owner's organisation verification (and the page not
    /// hiding its roster), neither of which this button controls — so
    /// it never promises the row will be shown.
    var personVisibilityActionLabel: String {
        personHidden ? "Stop hiding" : "Hide from my identity"
    }

    /// A deleted page identity comes back with empty handle and name;
    /// that must read as what it is, never as a bare "@" or a blank.
    var pageDisplayLabel: String {
        if !pageDisplayName.isEmpty { return pageDisplayName }
        if !pageHandle.isEmpty { return "@\(pageHandle)" }
        return "A page that is no longer available"
    }

    var pageHandleLabel: String? {
        pageHandle.isEmpty ? nil : "@\(pageHandle)"
    }

    /// Accept/Decline live in Page invites; a pending invite here
    /// offers only Revoke, so say where the decision is made.
    var personInvitePointer: String? {
        isInvited && invitedBy == "page"
            ? "Accept or decline this invite in Page invites."
            : nil
    }

    static func from(_ value: JSONValue) -> PageAffiliation? {
        guard let affiliationId = value["affiliationId"]?.string,
              let pageActorId = value["pageActorId"]?.string,
              let personActorId = value["personActorId"]?.string else { return nil }
        return PageAffiliation(
            affiliationId: affiliationId,
            pageActorId: pageActorId,
            pageHandle: value["pageHandle"]?.string ?? "",
            pageDisplayName: value["pageDisplayName"]?.string ?? "",
            personActorId: personActorId,
            personHandle: value["personHandle"]?.string,
            personDisplayName: value["personDisplayName"]?.string,
            title: value["title"]?.string ?? "",
            state: value["state"]?.string ?? "invited",
            invitedBy: value["invitedBy"]?.string ?? "page",
            personHidden: value["personHidden"]?.bool ?? false,
            pageHidden: value["pageHidden"]?.bool ?? false,
            createdAt: value["createdAt"]?.string,
            acceptedAt: value["acceptedAt"]?.string
        )
    }

    static func decodeList(_ value: JSONValue?) -> [PageAffiliation] {
        (value?.array ?? []).compactMap(PageAffiliation.from)
    }

    /// `GET /v1/me/affiliations` exactly as the server sends it:
    /// `{affiliations: [...]}`. A missing key or a malformed row is a
    /// failed read, never a successfully empty or shortened list —
    /// this is the one screen where a hidden row must be findable.
    static func decodeMyAffiliations(_ value: JSONValue) -> [PageAffiliation]? {
        guard let items = value["affiliations"]?.array else { return nil }
        let rows = items.compactMap(PageAffiliation.from)
        return rows.count == items.count ? rows : nil
    }
}

/// The manage view for one page: roles + affiliations (incl. pending and
/// hidden states). Owner/Admin only on the server.
struct PageTeam: Equatable, Sendable {
    var pageActorId: String
    var pageHandle: String?
    var roles: [PageTeamRole]
    var affiliations: [PageAffiliation]

    static func from(_ value: JSONValue) -> PageTeam? {
        guard let pageActorId = value["pageActorId"]?.string else { return nil }
        return PageTeam(
            pageActorId: pageActorId,
            pageHandle: value["pageHandle"]?.string,
            roles: (value["roles"]?.array ?? []).compactMap(PageTeamRole.from),
            affiliations: PageAffiliation.decodeList(value["affiliations"])
        )
    }

    /// The rows this manage payload may contribute to the page's
    /// PUBLIC header roster (§2.3): the manage view itself shows every
    /// state, but the public display rule additionally requires the
    /// page owner's organisation verification — the derived fact only
    /// the profile DTO carries. While it is false the public roster is
    /// empty, matching the DTO's `teamCount` of 0.
    func publicRoster(verifiedOrganisation: Bool) -> [PageAffiliation] {
        guard verifiedOrganisation else { return [] }
        return affiliations.filter(\.showsOnPageRoster)
    }
}

// MARK: - Page-owned sections (§5)

struct PageCommunityRef: Equatable, Sendable, Identifiable {
    var communityId: String
    var slug: String
    var name: String
    var description: String?
    var category: String?
    var visibility: String?

    var id: String { communityId }

    static func from(_ value: JSONValue) -> PageCommunityRef? {
        guard let communityId = value["communityId"]?.string else { return nil }
        return PageCommunityRef(
            communityId: communityId,
            slug: value["slug"]?.string ?? "",
            name: value["name"]?.string ?? "",
            description: value["description"]?.string,
            category: value["category"]?.string,
            visibility: value["visibility"]?.string
        )
    }
}

struct PageChannelRef: Equatable, Sendable, Identifiable {
    var channelId: String
    var title: String
    var description: String?

    var id: String { channelId }

    static func from(_ value: JSONValue) -> PageChannelRef? {
        guard let channelId = value["channelId"]?.string else { return nil }
        return PageChannelRef(
            channelId: channelId,
            title: value["title"]?.string ?? "",
            description: value["description"]?.string
        )
    }
}

struct PageOwnedSections: Equatable, Sendable {
    var communities: [PageCommunityRef]
    var broadcastChannels: [PageChannelRef]

    var isEmpty: Bool { communities.isEmpty && broadcastChannels.isEmpty }

    static func from(_ value: JSONValue) -> PageOwnedSections {
        PageOwnedSections(
            communities: (value["communities"]?.array ?? []).compactMap(PageCommunityRef.from),
            broadcastChannels: (value["broadcastChannels"]?.array ?? []).compactMap(PageChannelRef.from)
        )
    }
}

// MARK: - Endpoints

extension GreenfieldClient {
    private static func pagePathComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    /// Every page the caller can act on — the switcher's source of truth.
    func listMyPages() async throws -> [MyPage] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/pages")
        return (value["pages"]?.array ?? value.array ?? []).compactMap(MyPage.from)
    }

    /// Creates the page record for an owned organisation/team identity.
    func createPage(actorId: String, category: String, about: String?, links: [PageLinkItem],
                    hours: PageOpeningHours? = nil, awayMessage: String? = nil) async throws -> ProfilePageBlock? {
        var body: [String: JSONValue] = ["category": .string(category), "links": .array(links.map(\.json))]
        if let about, !about.isEmpty { body["about"] = .string(about) }
        if let hours { body["hours"] = hours.json }
        if let awayMessage, !awayMessage.isEmpty { body["awayMessage"] = .string(awayMessage) }
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/me/identities/\(Self.pagePathComponent(actorId))/page",
            body: .object(body)
        )
        return ProfilePageBlock.from(value["page"])
    }

    /// Updates page fields. Owner or Admin on the server.
    /// `hours` nil clears the published hours: the editor loaded the
    /// page first, so nil is a choice, never a missing field.
    func updatePage(actorId: String, category: String, about: String?, links: [PageLinkItem],
                    hours: PageOpeningHours?, awayMessage: String?) async throws -> ProfilePageBlock? {
        let body: [String: JSONValue] = [
            "category": .string(category),
            "about": about.map(JSONValue.string) ?? .null,
            "links": .array(links.map(\.json)),
            "hours": hours?.json ?? .null,
            "awayMessage": awayMessage.map(JSONValue.string) ?? .null,
        ]
        let value = try await authenticatedJSON(
            "PATCH",
            path: "/v1/me/identities/\(Self.pagePathComponent(actorId))/page",
            body: .object(body)
        )
        return ProfilePageBlock.from(value["page"])
    }

    /// Deletes the page record (the identity survives). Owner only;
    /// step-up `page_delete` enforced by the server — a
    /// `STEP_UP_REQUIRED` error is surfaced untouched for the step-up
    /// flow, exactly like identity transfers.
    func deletePage(actorId: String) async throws {
        let _: JSONValue = try await authenticatedJSON(
            "DELETE",
            path: "/v1/me/identities/\(Self.pagePathComponent(actorId))/page"
        )
    }

    /// Grants a role by handle. Admin grants are owner-only + step-up
    /// `page_admin_grant` on the server (error surfaced untouched);
    /// Editor grants are owner or Admin.
    func grantPageRole(pageActorId: String, personHandle: String, role: String) async throws {
        let _: JSONValue = try await authenticatedJSON(
            "POST",
            path: "/v1/pages/\(Self.pagePathComponent(pageActorId))/roles",
            body: .object(["personHandle": .string(personHandle), "role": .string(role)])
        )
    }

    /// Revokes a role, or resigns one's own (the server applies §2.1's
    /// rules: only the owner revokes an Admin; owner/Admin revoke an
    /// Editor; anyone may resign their own).
    func revokePageRole(pageActorId: String, personActorId: String) async throws {
        let _: JSONValue = try await authenticatedJSON(
            "DELETE",
            path: "/v1/pages/\(Self.pagePathComponent(pageActorId))/roles/\(Self.pagePathComponent(personActorId))"
        )
    }

    /// The manage view for a page (owner/Admin only on the server).
    func pageTeam(pageActorId: String) async throws -> PageTeam {
        let value = try await authenticatedJSON(
            "GET", path: "/v1/pages/\(Self.pagePathComponent(pageActorId))/team"
        )
        guard let team = PageTeam.from(value) else { throw APIError.invalidResponse }
        return team
    }

    /// Communities + broadcast channels the page owns (§5). Public read;
    /// the section renders only when non-empty.
    func pageCommunities(pageActorId: String) async throws -> PageOwnedSections {
        let value = try await authenticatedJSON(
            "GET", path: "/v1/pages/\(Self.pagePathComponent(pageActorId))/communities"
        )
        return PageOwnedSections.from(value)
    }

    /// Page-side affiliation invite: the page proposes a person + title.
    func inviteAffiliation(pageActorId: String, personHandle: String, title: String) async throws -> PageAffiliation {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/pages/\(Self.pagePathComponent(pageActorId))/affiliations",
            body: .object(["personHandle": .string(personHandle), "title": .string(title)])
        )
        guard let affiliation = PageAffiliation.from(value) else { throw APIError.invalidResponse }
        return affiliation
    }

    /// Person-side affiliation request: the caller proposes their own
    /// title to a page, by the page's handle.
    func requestAffiliation(pageHandle: String, title: String) async throws -> PageAffiliation {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/me/affiliations",
            body: .object(["pageHandle": .string(pageHandle), "title": .string(title)])
        )
        guard let affiliation = PageAffiliation.from(value) else { throw APIError.invalidResponse }
        return affiliation
    }

    /// The affiliation inbox: invites awaiting the caller's decision,
    /// both directions (as the invited person; and person requests
    /// awaiting the pages the caller owns or admins).
    func listAffiliationInvites() async throws -> [PageAffiliation] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/affiliation-invites")
        return PageAffiliation.decodeList(value["invites"] ?? value)
    }

    /// The caller's own person-side affiliation rows in EVERY state
    /// (invited, active, declined, revoked), newest first, with both
    /// hide flags — `listMyAffiliations` on the server. The public DTO
    /// only carries displayable rows, so this private read is what
    /// makes a hidden row findable again to unhide it.
    func listMyAffiliations() async throws -> [PageAffiliation] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/affiliations")
        guard let rows = PageAffiliation.decodeMyAffiliations(value) else {
            throw APIError.invalidResponse
        }
        return rows
    }

    /// The non-initiating side accepts — the consent event for the title
    /// as written (§2.2).
    func acceptAffiliation(affiliationId: String) async throws -> PageAffiliation {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/affiliations/\(Self.pagePathComponent(affiliationId))/accept"
        )
        guard let affiliation = PageAffiliation.from(value) else { throw APIError.invalidResponse }
        return affiliation
    }

    /// The non-initiating side declines (terminal).
    func declineAffiliation(affiliationId: String) async throws -> PageAffiliation {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/affiliations/\(Self.pagePathComponent(affiliationId))/decline"
        )
        guard let affiliation = PageAffiliation.from(value) else { throw APIError.invalidResponse }
        return affiliation
    }

    /// Either side revokes (terminal; removes the display from both
    /// sides).
    func revokeAffiliation(affiliationId: String) async throws -> PageAffiliation {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/affiliations/\(Self.pagePathComponent(affiliationId))/revoke"
        )
        guard let affiliation = PageAffiliation.from(value) else { throw APIError.invalidResponse }
        return affiliation
    }

    /// Per-side hide flags: a person may only set `personHidden`, page
    /// managers only `pageHidden` — the server refuses the other side's
    /// flag, so callers send exactly one.
    func patchAffiliation(affiliationId: String, personHidden: Bool?, pageHidden: Bool?) async throws -> PageAffiliation {
        var body: [String: JSONValue] = [:]
        if let personHidden { body["personHidden"] = .bool(personHidden) }
        if let pageHidden { body["pageHidden"] = .bool(pageHidden) }
        let value = try await authenticatedJSON(
            "PATCH",
            path: "/v1/me/affiliations/\(Self.pagePathComponent(affiliationId))",
            body: .object(body)
        )
        guard let affiliation = PageAffiliation.from(value) else { throw APIError.invalidResponse }
        return affiliation
    }

    /// A public identity by handle (`GET /v1/profiles/:handle`) — used to
    /// resolve an acting identity's real identity image and page block
    /// from the DTO, never from a local guess.
    func companyPageProfile(handle: String) async throws -> ModulaProfile? {
        let value = try await json("GET", path: "/v1/profiles/\(Self.pagePathComponent(handle))")
        return ProfilePayloadDecoder.profile(from: value)
    }
}
