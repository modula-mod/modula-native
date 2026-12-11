import Foundation
import Observation

/// Acting-as state for the signed-in account (company-pages DESIGN §3):
/// an actor context WITHIN the one account — never account switching,
/// never touching the account-isolation machinery beyond joining its
/// reset funnel like every other store (§3.3).
///
/// The current acting actor defaults to the account's primary actor
/// (`actingActorId == nil`). It may be set to any identity the account
/// owns or any page returned by `GET /v1/me/pages` where the caller's
/// primary actor holds an Admin/Editor role. The server authorises the
/// `X-Acting-Actor` header per write; when it refuses (stale role,
/// transferred identity), the client drops back to the primary actor
/// VISIBLY — `fallbackNotice` is shown on the shell and in the composer
/// — and the refused write is never re-issued under another name
/// (§8 rule 3).
@MainActor @Observable
final class ActingActorStore {
    /// The acting actor's id, or nil when acting as the primary actor.
    private(set) var actingActorId: String?
    /// The acting identity's DTO-resolved identity (name, handle, image),
    /// fetched from `GET /v1/profiles/:handle` when the context is set —
    /// the capsule and composer render this, never a local guess.
    private(set) var actingProfile: ModulaProfile?
    /// Pages the caller can act on (`GET /v1/me/pages`): the switcher's
    /// source of truth alongside the identities list.
    private(set) var pages: [MyPage] = []
    private(set) var isLoadingPages = false
    private(set) var pagesError: String?
    /// Set when an acting-as write was refused and the context dropped
    /// back to the primary actor. Shown until dismissed or the context
    /// changes again — a fallback is never silent (§8 rule 3).
    private(set) var fallbackNotice: String?

    @ObservationIgnored private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
        // The client fires this off the main actor when an acting-as
        // write is refused; hop back before touching state.
        Task { [weak self] in
            await client.setActingActorRejectionHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleActingAuthorisationFailure()
                }
            }
        }
    }

    var isActingAsNonPrimary: Bool { actingActorId != nil }

    /// The acting identity's display name, when acting as a saved
    /// non-primary identity — completes the verbatim "Acting as ..."
    /// label. Nil while acting as the primary actor.
    var actingIdentityName: String? {
        guard actingActorId != nil else { return nil }
        return actingProfile?.displayName
    }

    var actingAvatarURL: URL? { actingProfile?.avatarURL }

    /// The caller's standing on a page, from the switcher list.
    func pageAccess(actorId: String) -> MyPage? {
        pages.first(where: { $0.actorId == actorId })
    }

    // MARK: Loading

    func loadPagesIfNeeded() async {
        guard pages.isEmpty, !isLoadingPages else { return }
        await loadPages()
    }

    func loadPages() async {
        isLoadingPages = true
        defer { isLoadingPages = false }
        do {
            pages = try await client.listMyPages()
            pagesError = nil
            // If the acting PAGE vanished from the list (role revoked,
            // page deleted, identity transferred), the context is stale:
            // drop back to the primary visibly rather than keep a name
            // the server will refuse on the next write. Owned pages and
            // role-held pages both appear in this list; an owned non-page
            // identity (§3.1a) does not, and its profile carries no page
            // block — so only a page-shaped context can be judged stale
            // from this list.
            if let actingActorId,
               actingProfile?.page != nil,
               !pages.contains(where: { $0.actorId == actingActorId }) {
                dropToPrimary(notice: "You no longer act as \(actingProfile?.displayName ?? "that page"), so you're acting as yourself again.")
            }
        } catch {
            pagesError = IdentityStore.message(error, fallback: "Unable to load your pages.")
        }
    }

    // MARK: Switching

    /// Sets the acting actor to an owned identity or a role-held page.
    /// The identity's real name/handle/image are resolved from its
    /// profile DTO BEFORE the context is committed anywhere: neither
    /// `actingActorId` nor the client's `X-Acting-Actor` context moves
    /// until the profile has loaded. On failure the context stays on —
    /// or drops back to — the primary actor VISIBLY via
    /// `fallbackNotice`, so the client never carries an acting actor
    /// the UI is not currently showing (§3.2 invariant, §8 rule 3).
    func setActingActor(actorId: String, handle: String) async {
        guard actorId != actingActorId else { return }
        let contextAtStart = actingActorId
        let resolved: ModulaProfile?
        do {
            resolved = try await client.companyPageProfile(handle: handle)
        } catch {
            resolved = nil
        }
        // A reset or another switch committed while resolving owns the
        // context now — do not overwrite it with this stale resolution.
        guard actingActorId == contextAtStart else { return }
        guard let resolved else {
            dropToPrimary(notice: "That identity couldn't be loaded, so you're acting as yourself again.")
            return
        }
        actingActorId = actorId
        actingProfile = resolved
        fallbackNotice = nil
        await client.setActingActorId(actorId)
    }

    /// Back to the account's primary actor. User-chosen switches are
    /// quiet; only server-forced fallbacks carry a notice.
    func setActingAsPrimary() {
        actingActorId = nil
        actingProfile = nil
        fallbackNotice = nil
        let client = self.client
        Task { await client.setActingActorId(nil) }
    }

    /// Server refused an acting-as write: drop back to the primary
    /// actor and say so, in plain words, with the identity's name.
    func handleActingAuthorisationFailure() {
        guard actingActorId != nil else { return }
        let name = actingProfile?.displayName ?? "that identity"
        dropToPrimary(notice: "You can't act as \(name) any more, so nothing was posted under that name. You're acting as yourself again.")
    }

    private func dropToPrimary(notice: String) {
        actingActorId = nil
        actingProfile = nil
        fallbackNotice = notice
        let client = self.client
        Task { await client.setActingActorId(nil) }
    }

    func dismissFallbackNotice() { fallbackNotice = nil }

    // MARK: Account isolation

    /// §3.3: on account change the acting actor resets to the new
    /// account's primary, and no page context or roster cache of the
    /// previous account survives.
    func resetForAccountChange() {
        actingActorId = nil
        actingProfile = nil
        pages = []
        isLoadingPages = false
        pagesError = nil
        fallbackNotice = nil
        let client = self.client
        Task { await client.setActingActorId(nil) }
    }
}

/// Page / team / affiliation management state (company-pages DESIGN
/// §§1–2, §7): page fields, roles, affiliation invites and rosters for
/// the pages the signed-in account owns or admins. Joins the
/// account-isolation reset funnel — no team or roster cache survives an
/// account switch (§3.3).
@MainActor @Observable
final class CompanyPagesStore {
    /// Manage views by page actor id (owner/Admin only on the server).
    private(set) var teams: [String: PageTeam] = [:]
    /// The affiliation inbox: invites awaiting the caller's decision,
    /// both directions.
    private(set) var invites: [PageAffiliation] = []
    /// Page blocks resolved per identity (create/update responses and
    /// profile DTO reads), keyed by actor id. A missing key after a load
    /// means the identity has no page — that is how "no page" is known,
    /// never assumed.
    private(set) var pageBlocks: [String: ProfilePageBlock] = [:]
    private(set) var pageBlockLoaded: Set<String> = []
    /// Page-owned communities/channels by page actor id (§5).
    private(set) var ownedSections: [String: PageOwnedSections] = [:]
    private(set) var isLoading = false
    private(set) var lastError: String?
    private(set) var actionError: String?

    @ObservationIgnored private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    var pendingInviteCount: Int { invites.count }

    func pageBlock(actorId: String) -> ProfilePageBlock? { pageBlocks[actorId] }
    func hasLoadedPageBlock(actorId: String) -> Bool { pageBlockLoaded.contains(actorId) }

    // MARK: Page fields

    /// Resolves whether an identity has a page, from its profile DTO —
    /// the same block the public header renders.
    @discardableResult
    func loadPageBlock(actorId: String, handle: String) async -> ProfilePageBlock? {
        do {
            let profile = try await client.companyPageProfile(handle: handle)
            pageBlockLoaded.insert(actorId)
            if let page = profile?.page {
                pageBlocks[actorId] = page
                return page
            }
            pageBlocks[actorId] = nil
            return nil
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to load the page.")
            return pageBlocks[actorId]
        }
    }

    @discardableResult
    func createPage(actorId: String, handle: String, category: String, about: String?, links: [PageLinkItem]) async -> Bool {
        do {
            let page = try await client.createPage(actorId: actorId, category: category, about: about, links: links)
            if let page {
                pageBlockLoaded.insert(actorId)
                pageBlocks[actorId] = page
                actionError = nil
                return true
            }
            // A success response without a page block is not proof of
            // "no page": re-read the identity before deciding.
            if await loadPageBlock(actorId: actorId, handle: handle) != nil {
                actionError = nil
                return true
            }
            actionError = "Unable to create the page."
            return false
        } catch {
            // CONFLICT from create means the identity already has a page
            // (e.g. a duplicate submit whose first request succeeded),
            // not that it "changed elsewhere". Load the real page and
            // continue with it.
            if case APIError.rejected(_, "CONFLICT") = error,
               await loadPageBlock(actorId: actorId, handle: handle) != nil {
                actionError = nil
                return true
            }
            actionError = IdentityStore.message(error, fallback: "Unable to create the page.")
            return false
        }
    }

    @discardableResult
    func updatePage(actorId: String, category: String, about: String?, links: [PageLinkItem]) async -> Bool {
        do {
            let page = try await client.updatePage(actorId: actorId, category: category, about: about, links: links)
            pageBlockLoaded.insert(actorId)
            pageBlocks[actorId] = page
            actionError = nil
            return true
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to save the page.")
            return false
        }
    }

    /// Deletes the page record. Step-up errors are rethrown untouched so
    /// the view can run the step-up flow and retry (`page_delete`).
    func deletePage(actorId: String) async throws {
        do {
            try await client.deletePage(actorId: actorId)
            pageBlocks[actorId] = nil
            pageBlockLoaded.insert(actorId)
            teams[actorId] = nil
            ownedSections[actorId] = nil
            actionError = nil
        } catch {
            if APIError.requiresStepUp(error) == nil {
                actionError = IdentityStore.message(error, fallback: "Unable to delete the page.")
            }
            throw error
        }
    }

    // MARK: Team (roles + affiliations manage view)

    @discardableResult
    func loadTeam(pageActorId: String) async -> PageTeam? {
        do {
            let team = try await client.pageTeam(pageActorId: pageActorId)
            teams[pageActorId] = team
            lastError = nil
            return team
        } catch {
            lastError = IdentityStore.message(error, fallback: "Unable to load the team.")
            return teams[pageActorId]
        }
    }

    /// Grants a role by handle. Admin grants rethrow step-up untouched
    /// (`page_admin_grant`); Editor grants complete directly.
    func grantRole(pageActorId: String, personHandle: String, role: String) async throws {
        do {
            try await client.grantPageRole(pageActorId: pageActorId, personHandle: personHandle, role: role)
            actionError = nil
            await loadTeam(pageActorId: pageActorId)
        } catch {
            if APIError.requiresStepUp(error) == nil {
                actionError = IdentityStore.message(error, fallback: "Unable to grant that role.")
            }
            throw error
        }
    }

    func revokeRole(pageActorId: String, personActorId: String) async {
        do {
            try await client.revokePageRole(pageActorId: pageActorId, personActorId: personActorId)
            actionError = nil
            await loadTeam(pageActorId: pageActorId)
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to revoke that role.")
        }
    }

    // MARK: Affiliations

    func loadInvites() async {
        isLoading = true
        defer { isLoading = false }
        do {
            invites = try await client.listAffiliationInvites()
            lastError = nil
        } catch {
            lastError = IdentityStore.message(error, fallback: "Unable to load page invites.")
        }
    }

    @discardableResult
    func inviteAffiliation(pageActorId: String, personHandle: String, title: String) async -> Bool {
        do {
            _ = try await client.inviteAffiliation(pageActorId: pageActorId, personHandle: personHandle, title: title)
            actionError = nil
            await loadTeam(pageActorId: pageActorId)
            return true
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to invite that person.")
            return false
        }
    }

    @discardableResult
    func requestAffiliation(pageHandle: String, title: String) async -> Bool {
        do {
            _ = try await client.requestAffiliation(pageHandle: pageHandle, title: title)
            actionError = nil
            return true
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to request that affiliation.")
            return false
        }
    }

    func acceptInvite(affiliationId: String) async {
        do {
            _ = try await client.acceptAffiliation(affiliationId: affiliationId)
            actionError = nil
            await loadInvites()
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to accept that invite.")
        }
    }

    func declineInvite(affiliationId: String) async {
        do {
            _ = try await client.declineAffiliation(affiliationId: affiliationId)
            actionError = nil
            await loadInvites()
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to decline that invite.")
        }
    }

    /// Revokes an affiliation from whichever side the caller stands on
    /// (the server authorises per side), then refreshes the surfaces
    /// that showed it.
    func revokeAffiliation(affiliationId: String, pageActorId: String?) async {
        do {
            _ = try await client.revokeAffiliation(affiliationId: affiliationId)
            actionError = nil
            if let pageActorId { await loadTeam(pageActorId: pageActorId) }
            await loadInvites()
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to revoke that affiliation.")
        }
    }

    /// Page-side hide/unhide of an affiliation on the page's roster.
    func setPageHidden(affiliationId: String, pageActorId: String, hidden: Bool) async {
        do {
            _ = try await client.patchAffiliation(affiliationId: affiliationId, personHidden: nil, pageHidden: hidden)
            actionError = nil
            await loadTeam(pageActorId: pageActorId)
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to change that visibility.")
        }
    }

    /// Person-side hide/unhide of an affiliation on the person's own
    /// identity.
    func setPersonHidden(affiliationId: String, hidden: Bool) async {
        do {
            _ = try await client.patchAffiliation(affiliationId: affiliationId, personHidden: hidden, pageHidden: nil)
            actionError = nil
        } catch {
            actionError = IdentityStore.message(error, fallback: "Unable to change that visibility.")
        }
    }

    // MARK: Page-owned sections (§5)

    @discardableResult
    func loadOwnedSections(pageActorId: String) async -> PageOwnedSections? {
        if let cached = ownedSections[pageActorId] { return cached }
        do {
            let sections = try await client.pageCommunities(pageActorId: pageActorId)
            ownedSections[pageActorId] = sections
            return sections
        } catch {
            // A page-owned section that cannot load renders nothing —
            // never a placeholder (§8 rule 6).
            return nil
        }
    }

    func clearActionError() { actionError = nil }

    // MARK: Account isolation

    func resetForAccountChange() {
        teams = [:]
        invites = []
        pageBlocks = [:]
        pageBlockLoaded = []
        ownedSections = [:]
        isLoading = false
        lastError = nil
        actionError = nil
    }
}
