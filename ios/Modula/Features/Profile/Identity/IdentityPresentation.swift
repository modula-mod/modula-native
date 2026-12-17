import Foundation

// MARK: - Identity-kind presentation (Andrei, 2026-12-14 10:03)
//
// "Also we will need to have things like an different layout, for
// Company, Page, and more / Because when creating etc / It should look
// / feel different"
//
// The taxonomy this resolves is the server's, verified before building
// (identity-kinds scout, 2026-12-14): three user-facing identity kinds
// -- person, organisation, team -- and one optional state, a Page: a
// 1:1 record on an organisation OR team, categorised company / brand /
// publication / community / creator. "Company" is therefore a page
// category, not a fourth kind, and a team can hold a company page
// while an organisation holds a creator page. `creator` and
// `professional` as profile kinds are schema ghosts with no write
// path; `service` actors are bots with no profile; a Community is a
// separate object, not an identity. None of those gets an invented
// layout: ghosts and anything unrecognised resolve to `.unknown`, a
// plain honest identity, and bots are kept out of the identities list
// and the switcher altogether.
//
// This supersedes the old company-pages doctrine ("a page renders as
// an identity -- same route, same tab strip -- with the page extras").
// Same route, yes; same layout, no longer. Everything here is a pure
// value so the matrix -- kind x page x category x standing, and what
// must never show -- is testable without a view.

/// One raw `kind` string, read fail-closed. Absent or unrecognised is
/// unknown, never a person: the two decoders used to default a missing
/// kind to `"person"`, which dressed a company in a person's Focus.
enum IdentityKind: Equatable, Sendable {
    case person
    case organisation
    case team
    /// A bot actor: no profile row, no identity surface.
    case service
    case unknown(String)

    init(raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "person": self = .person
        case "organisation": self = .organisation
        case "team": self = .team
        case "service": self = .service
        default: self = .unknown(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// The two kinds a person can found, and the only two that can hold a
/// page. A person is made by registration, never by this flow.
enum IdentitySecondaryKind: String, CaseIterable, Equatable, Sendable, Identifiable {
    case organisation
    case team

    var id: String { rawValue }
    var label: String { self == .organisation ? "Organisation" : "Team" }
    /// What founding one means, in the founding flow's words. Neither
    /// line promises members, products or contact details: the server
    /// holds none of those for a plain secondary identity.
    var foundingLine: String {
        switch self {
        case .organisation:
            "A company, brand or body with its own handle, followers and posts."
        case .team:
            "A group that posts under one name."
        }
    }
}

/// The silhouette an identity is recognised by, at any size.
enum IdentityMarkShape: Equatable, Sendable {
    /// Person: the established circle (in its cover notch on the surface).
    case circle
    /// Organisation: a squircle monogram seal with an engraved ring.
    case seal
    /// Team: the seal with its orbiting unit dots.
    case cluster
    /// Unknown: a plain rounded tile, claiming nothing.
    case plain
}

/// One section of a non-person surface. Posts is the shared shelf;
/// everything else renders only from data the server actually sent.
enum IdentitySurfaceSection: String, Equatable, Sendable, Identifiable {
    case setup
    case details
    case about
    case links
    case people
    case affiliations
    case communities
    case posts

    var id: String { rawValue }
}

/// The real facts a surface may order itself around. Every flag is a
/// fact read from the DTO or a loaded read -- an empty About, a zero
/// people count (which is also what an unmet verification gate reads
/// as) or no public communities simply omit their section.
struct IdentitySurfaceFacts: Equatable, Sendable {
    var hasDetails = false
    var hasAbout = false
    var hasLinks = false
    var teamCount = 0
    var hasAffiliations = false
    var hasPublicCommunitiesOrChannels = false
}

/// Who the signed-in person is to a non-person identity, refined from
/// #744's `ProfileViewerRelationship` with the two lists that prove a
/// page standing. Ownership is never re-derived from handles here:
/// the relationship, the owned record and `GET /v1/me/pages` are the
/// inputs, and a role the lists have not named yet can act, not edit.
enum IdentityStanding: Equatable, Sendable {
    case primary
    case visitor
    case owner
    case admin
    case editor
    /// Managed by the relationship, but no list has named the role:
    /// acting is real, editing is not offered on a guess.
    case roleHeld

    static func resolve(
        relationship: ProfileViewerRelationship,
        hasOwnedRecord: Bool,
        pageAccess: String?
    ) -> IdentityStanding {
        switch relationship {
        case .primary: return .primary
        case .other: return .visitor
        case .acting, .owned, .pageRole:
            if hasOwnedRecord || relationship == .owned { return .owner }
            switch pageAccess {
            case "owner": return .owner
            case "admin": return .admin
            case "editor": return .editor
            default: return .roleHeld
            }
        }
    }
}

/// Exactly the controls a surface may offer. There is no message, no
/// subscribe, no tip, no join and no contact here, because the server
/// proves none of them for a secondary identity -- messaging a
/// secondary actor is unproven, creator monetisation is an account
/// concept with no per-identity probe, and a plain team has no
/// membership to join.
struct IdentitySurfaceActions: Equatable, Sendable {
    var follow = false
    var share = false
    var actAs = false
    var actAsYourself = false
    var createPage = false
    var editPage = false
    /// The owned identity's management detail (page, team, people,
    /// ownership).
    var manageIdentity = false
    /// Roles and affiliations, for an Admin who owns no record here.
    var pageTeam = false
    /// Person-side affiliation request: a visitor may ask a page;
    /// its managers decide and nothing displays on the ask alone.
    var requestAffiliation = false
    /// The coarse public record (joined month, kind, verification).
    var aboutIdentity = false
}

/// The four architectures, with the five category treatments inside
/// the page one. A page whose category the client does not know keeps
/// the page architecture and the neutral order; it never borrows a
/// category it was not sent.
enum IdentityPresentation: Equatable, Sendable {
    case personal
    case organisation
    case team
    case page(kind: IdentitySecondaryKind, category: PageCategory?)
    case unknown(String)

    /// Resolved from the DTO alone. The primary identity is personal
    /// by fact (one per account, made by registration), whatever an
    /// older payload left out of `kind`; everyone else is read as
    /// sent. A page block on a kind that cannot hold one is a contract
    /// break, and a plain identity is the honest answer to it.
    static func resolve(
        rawKind: String,
        pageCategory: String?,
        isPrimary: Bool = false
    ) -> IdentityPresentation {
        if isPrimary { return .personal }
        switch IdentityKind(raw: rawKind) {
        case .person:
            return pageCategory == nil ? .personal : .unknown(rawKind)
        case .organisation:
            return pageCategory.map { .page(kind: .organisation, category: PageCategory(rawValue: $0)) }
                ?? .organisation
        case .team:
            return pageCategory.map { .page(kind: .team, category: PageCategory(rawValue: $0)) }
                ?? .team
        case .service:
            return .unknown(rawKind)
        case .unknown(let raw):
            return .unknown(raw)
        }
    }

    var isPersonal: Bool { self == .personal }

    var markShape: IdentityMarkShape {
        switch self {
        case .personal: .circle
        case .organisation: .seal
        case .team: .cluster
        case .page(let kind, _): kind == .team ? .cluster : .seal
        case .unknown: .plain
        }
    }

    /// The word set above the name. A page leads with its category;
    /// the kind stays quiet beside the handle where it helps.
    var eyebrow: String? {
        switch self {
        case .personal: nil
        case .organisation: "Organisation"
        case .team: "Team"
        case .page(_, let category): category?.label ?? "Page"
        case .unknown: "Identity"
        }
    }

    /// "Company page", "Organisation", "Team" -- for switcher rows,
    /// the acting pill's spoken label and manage surfaces.
    var kindLabel: String {
        switch self {
        case .personal: "Personal"
        case .organisation: "Organisation"
        case .team: "Team"
        case .page(_, let category):
            category.map { "\($0.label) page" } ?? "Page"
        case .unknown: "Identity"
        }
    }

    /// The quiet second word on a page: which kind holds it.
    var pageKindLabel: String? {
        if case .page(let kind, _) = self { return kind.label }
        return nil
    }

    /// Person furniture -- Focus, pronouns, story ring, highlights,
    /// heatmap, mutuals, monetisation, Saved, showcase, recap,
    /// Moliboo -- belongs to a person alone. A secondary's Focus is a
    /// fabricated creation default ("Ready in Modula") and must never
    /// render; its following count is structurally zero, so a
    /// Following shelf stands only if the server ever counts some;
    /// its module count and featured modules are dead fields no
    /// write path fills.
    var showsPersonFurniture: Bool { isPersonal }

    /// The shelves a non-person surface carries, as raw shelf keys so
    /// this model stays independent of the view's tab type: posts and
    /// media, the two presentations of the same real posts. No
    /// modules (no identity-to-products read exists), no saved (the
    /// account's library), no reels shelf of its own.
    var shelfKeys: [String] {
        switch self {
        case .personal: []
        case .unknown: ["posts"]
        case .organisation, .team, .page: ["posts", "media"]
        }
    }

    /// A brand page opens on its media when real media exists, and on
    /// its posts when it does not -- never an empty showcase.
    func initialShelfKey(hasMedia: Bool) -> String {
        if case .page(_, .brand) = self, hasMedia { return "media" }
        return "posts"
    }

    /// Section order is where the categories differ in feel, over the
    /// same loaded data: a company is trust-first, a brand and a
    /// creator put the work first, a publication leads with its
    /// latest, a community gathers first. Empty facts omit their
    /// section; posts always stands, with its honest empty state.
    func sections(facts: IdentitySurfaceFacts, standing: IdentityStanding) -> [IdentitySurfaceSection] {
        func real(_ order: [IdentitySurfaceSection]) -> [IdentitySurfaceSection] {
            order.filter { section in
                switch section {
                case .details: facts.hasDetails
                case .about: facts.hasAbout
                case .links: facts.hasLinks
                case .people: facts.teamCount > 0
                case .affiliations: facts.hasAffiliations
                case .communities: facts.hasPublicCommunitiesOrChannels
                case .posts, .setup: true
                }
            }
        }
        switch self {
        case .personal:
            return []
        case .organisation, .team:
            // No page record is not an empty identity: the DTO's own
            // details, public links and server-gated affiliations
            // still stand. The setup card is the owner's alone.
            return real((standing == .owner ? [.setup] : [])
                        + [.details, .links, .affiliations, .posts])
        case .unknown:
            return real([.details, .links, .posts])
        case .page(_, let category):
            let order: [IdentitySurfaceSection]
            switch category {
            case .company, nil:
                order = [.about, .details, .links, .people, .affiliations, .communities, .posts]
            case .brand:
                order = [.posts, .about, .details, .links, .people, .affiliations, .communities]
            case .publication:
                order = [.posts, .about, .details, .links, .communities, .people, .affiliations]
            case .community:
                order = [.communities, .people, .affiliations, .about, .details, .links, .posts]
            case .creator:
                order = [.posts, .about, .details, .links, .communities, .people, .affiliations]
            }
            return real(order)
        }
    }

    /// Controls by standing, never one the server will refuse: page
    /// fields are owner/Admin, page creation and the identity detail
    /// are the owner's, an Editor acts and that is all.
    func actions(standing: IdentityStanding, isActing: Bool) -> IdentitySurfaceActions {
        guard !isPersonal, standing != .primary else { return IdentitySurfaceActions() }
        var actions = IdentitySurfaceActions(share: true, aboutIdentity: true)
        if case .unknown = self {
            // A plain identity: share it, and nothing that presumes a
            // kind the client was not sent.
            return actions
        }
        switch standing {
        case .visitor:
            actions.follow = true
            if case .page = self { actions.requestAffiliation = true }
        case .owner:
            actions.actAs = !isActing
            actions.actAsYourself = isActing
            actions.manageIdentity = true
            if case .page = self {
                actions.editPage = true
                actions.pageTeam = true
            } else { actions.createPage = true }
        case .admin:
            actions.actAs = !isActing
            actions.actAsYourself = isActing
            if case .page = self {
                actions.editPage = true
                actions.pageTeam = true
            }
        case .editor, .roleHeld:
            actions.actAs = !isActing
            actions.actAsYourself = isActing
        case .primary:
            break
        }
        return actions
    }

    /// Company verification is the page DTO's derived
    /// `verifiedOrganisation` alone. The generic DTO verification is
    /// the owner's account verification projected onto every actor,
    /// so a company must never wear a person's seal from it.
    func showsVerifiedOrganisation(pageVerifiedOrganisation: Bool) -> Bool {
        if case .page = self { return pageVerifiedOrganisation }
        return false
    }

    /// The DTO's page block, only for an identity that resolved as a
    /// page. A block riding a person, a service or an unknown kind is
    /// the contract break the resolver already refused: its category,
    /// verified-organisation claim, About, links, hours and people
    /// count must not reach a plain identity's Details through a
    /// second, ungated read of the same block.
    func gatedPageBlock(_ block: ProfilePageBlock?) -> ProfilePageBlock? {
        if case .page = self { return block }
        return nil
    }

    /// The about route's page category, under the same gate as the
    /// profile DTO's page block: the transparency record is a second
    /// read of the same page, so a category riding an identity that
    /// did not resolve as a page must not reach its passport either.
    func gatedAboutPageCategory(_ category: String?) -> String? {
        if case .page = self { return category }
        return nil
    }

    /// The about route's verified-organisation claim, gated likewise.
    /// Optional in, optional out: a page the server said is not a
    /// verified organisation keeps that honest false.
    func gatedAboutVerifiedOrganisation(_ verified: Bool?) -> Bool? {
        if case .page = self { return verified }
        return nil
    }

    /// The verification words an identity panel's standing line may
    /// carry. A page wears only its gated block's
    /// verified-organisation claim; the generic mark is a person's
    /// alone, because on every other actor it is the owner's account
    /// verification projected onto them (see
    /// showsVerifiedOrganisation). An unknown identity carrying a
    /// full page block and a generic mark wears neither.
    func standingVerificationTitle(pageBlock: ProfilePageBlock?, isVerified: Bool) -> String? {
        if showsVerifiedOrganisation(
            pageVerifiedOrganisation: gatedPageBlock(pageBlock)?.verifiedOrganisation ?? false) {
            return "Verified organisation"
        }
        return isPersonal && isVerified ? "Verified" : nil
    }

    /// Public communities only, fail-closed: the page-communities
    /// read has returned private rows to any caller, and a row whose
    /// visibility was not sent is not proven public. (The server
    /// filter is its own PR; the client does not wait for it.)
    static func publicCommunities(_ communities: [PageCommunityRef]) -> [PageCommunityRef] {
        communities.filter { $0.visibility == "public" }
    }
}

/// The one web-link criterion for an identity surface, so the Links
/// section is counted by exactly the rule its rows render by: a
/// mailto:, a relative string or any other scheme makes no section.
enum IdentitySurfaceLinkPolicy {
    static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), isWeb(url) else { return nil }
        return url
    }
}

extension ModulaProfile {
    /// This identity's architecture. `isPrimary` is the caller's
    /// proven fact (#744's relationship), never guessed here.
    func presentation(isPrimary: Bool = false) -> IdentityPresentation {
        .resolve(rawKind: kind, pageCategory: page?.category, isPrimary: isPrimary)
    }
}

extension OwnedIdentity {
    var kindValue: IdentityKind { IdentityKind(raw: kind) }
    /// Bots carry no profile and an empty handle; they are not
    /// identities a person lists, opens or acts as. They still count
    /// against the server's ten secondaries, which the founding flow
    /// says in plain words rather than hiding.
    var isService: Bool { kindValue == .service }
    var isListedIdentity: Bool { !isService }
    /// The switcher offers only what acting-as can really hold.
    var isActableIdentity: Bool {
        isPrimary || kindValue == .organisation || kindValue == .team
    }
    var presentation: IdentityPresentation {
        .resolve(rawKind: kind, pageCategory: nil, isPrimary: isPrimary)
    }
}

/// The monogram a seal is struck with. A secondary identity can hold
/// no logo today -- there is no server write path for one -- so this
/// is a first-class mark, not a placeholder: the name's own initials,
/// the handle's when the name has no letters to give.
enum IdentityMonogram {
    static func initials(name: String, handle: String = "") -> String {
        for source in [name, handle] {
            let words = source.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
            if letters.count == 2 { return letters.joined() }
            if let word = words.first, !word.isEmpty {
                return String(word.prefix(2)).uppercased()
            }
        }
        return "?"
    }
}

// MARK: - Founding (creation) model
//
// One stepped flow instead of a segmented settings form and a second
// form elsewhere: choose what you are founding, name it with a live
// handle check and its own silhouette previewing as you type, give it
// a public face if you want one, review, create. The caps are the
// tighter honest numbers -- creation accepts a 120-character name and
// silently truncates a bio at 500, while profile update caps them at
// 50 and 160 -- so nothing typed here is ever silently cut.

struct IdentityFoundingDraft: Equatable, Sendable {
    var kind: IdentitySecondaryKind?
    var displayName = ""
    var handle = ""
    var bio = ""
    var wantsPage = false
    var category: PageCategory?
    var about = ""
    var links: [PageLinkItem] = []

    static let nameLimit = 50
    static let bioLimit = 160
    static let aboutLimit = 5_000
    static let linkLimit = 8
    static let linkLabelLimit = 80
    /// `MAX_SECONDARY_IDENTITIES_PER_ACCOUNT` on the server. Every
    /// non-primary actor counts, bots included.
    static let secondaryLimit = 10

    /// The secondary count, only when the identities actually loaded.
    /// An empty list is unloaded, still loading or a failed load -- a
    /// loaded account holds at least its primary -- so it is never
    /// proof of 0 of 10. The server refuses over the limit either way.
    static func knownSecondaryCount(in identities: [OwnedIdentity]) -> Int? {
        guard !identities.isEmpty else { return nil }
        return identities.filter { !$0.isPrimary }.count
    }

    var trimmedName: String { displayName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedBio: String { bio.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedAbout: String { about.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Links with anything in them, trimmed -- what is validated is
    /// exactly what is submitted. A wholly blank row is not a link.
    var enteredLinks: [PageLinkItem] {
        links.map {
            PageLinkItem(
                label: $0.label.trimmingCharacters(in: .whitespacesAndNewlines),
                url: $0.url.trimmingCharacters(in: .whitespacesAndNewlines))
        }.filter { !$0.label.isEmpty || !$0.url.isEmpty }
    }

    var presentation: IdentityPresentation {
        guard let kind else { return .unknown("") }
        if wantsPage { return .page(kind: kind, category: category) }
        return kind == .organisation ? .organisation : .team
    }

    /// The name step stands when the name and bio are inside the caps,
    /// the handle passes the server's own rule, and no live answer has
    /// said the handle is taken. An unanswered check does not block:
    /// the server re-resolves the handle under its lock at creation,
    /// and its refusal is shown plainly.
    func nameStepIsValid(handleAvailable: Bool?) -> Bool {
        kind != nil
            && !trimmedName.isEmpty && trimmedName.count <= Self.nameLimit
            && trimmedBio.count <= Self.bioLimit
            && UsernameRules.problem(handle) == nil
            && handleAvailable != false
    }

    var pageStepIsValid: Bool {
        guard wantsPage else { return true }
        return category != nil
            && trimmedAbout.count <= Self.aboutLimit
            && enteredLinks.count <= Self.linkLimit
            && enteredLinks.allSatisfy { link in
                let label = link.label.trimmingCharacters(in: .whitespaces)
                guard !label.isEmpty, label.count <= Self.linkLabelLimit,
                      let url = URL(string: link.url.trimmingCharacters(in: .whitespaces)),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https",
                      let host = url.host, !host.isEmpty
                else { return false }
                return true
            }
    }

    func isValid(handleAvailable: Bool?) -> Bool {
        nameStepIsValid(handleAvailable: handleAvailable) && pageStepIsValid
    }
}

/// Where a founding has got to. Identity-then-page partial failure is
/// a designed state, not an error string: the identity exists, the
/// page does not, and a retry sends the page alone -- never a second
/// identity POST, never a claim that both failed.
enum IdentityFoundingProgress: Equatable, Sendable {
    case editing
    /// A submit in flight. `createdIdentity` is present once the
    /// identity exists and only its page is still owed, so claiming a
    /// page retry can never drop the identity it is retrying for.
    case working(createdIdentity: OwnedIdentity?)
    case pageFailed(identity: OwnedIdentity, message: String)
    case done(identity: OwnedIdentity, pageCreated: Bool)

    var isWorking: Bool {
        if case .working = self { return true }
        return false
    }

    /// The identity that exists while its page does not yet -- failed,
    /// or being created right now.
    var identityAwaitingPage: OwnedIdentity? {
        switch self {
        case .pageFailed(let identity, _): identity
        case .working(let identity): identity
        case .editing, .done: nil
        }
    }

    var pageFailureMessage: String? {
        if case .pageFailed(_, let message) = self { return message }
        return nil
    }

    enum SubmitTarget: Equatable, Sendable {
        case identityOnly
        case identityThenPage
        case pageOnly(identity: OwnedIdentity)
        case none
    }

    /// The pure submit claim. The button action applies this
    /// synchronously, before any Task exists: setting `working`
    /// inside the Task let a second tap fire a duplicate create
    /// before the first Task ran (the page form's two POSTs 1 ms
    /// apart, 201 + 409 -- and here the refusal landing after the
    /// success could blank the Founded step). A claim on `working`
    /// or `done` changes nothing and targets nothing, so the second
    /// tap is a no-op however the Tasks are scheduled.
    func claimingSubmit(wantsPage: Bool) -> (progress: Self, target: SubmitTarget) {
        switch self {
        case .editing:
            (.working(createdIdentity: nil),
             wantsPage ? .identityThenPage : .identityOnly)
        case .pageFailed(let identity, _):
            (.working(createdIdentity: identity), .pageOnly(identity: identity))
        case .working, .done:
            (self, .none)
        }
    }
}

/// Deterministic generated art for an identity with no chosen colour
/// and no cover a server write can save yet. Seeded by the handle so
/// Builders is the same colour on every phone and every visit; it is
/// material, never a logo or a photograph, and a real chosen colour
/// or image always wins over it.
enum IdentityArtSeed {
    static func hue(handle: String, name: String = "") -> Double {
        let source = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = source.isEmpty ? name.lowercased() : source
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        // Twelve well-spread hues, never the grey every identity wore.
        return Double(hash % 12) / 12.0 + 0.02
    }
}
