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
    /// The acting identity's handle, committed with the context itself
    /// so the identity panel can always address the acting identity by
    /// its own handle -- never by falling back to the main account.
    private(set) var actingHandle: String?
    /// Pages the caller can act on (`GET /v1/me/pages`): the switcher's
    /// source of truth alongside the identities list.
    private(set) var pages: [MyPage] = []
    private(set) var isLoadingPages = false
    private(set) var pagesError: String?
    /// Set when an acting-as write was refused and the context dropped
    /// back to the primary actor. Shown until dismissed or the context
    /// changes again — a fallback is never silent (§8 rule 3).
    private(set) var fallbackNotice: String?
    /// Set when a primary-only engagement write was paused rather than
    /// sent under the primary while a non-primary identity was showing.
    /// Presented as an alert by the shell, never a timed toast.
    private(set) var engagementPause: EngagementPauseNotice?

    @ObservationIgnored private let client: GreenfieldClient
    @ObservationIgnored private var contextGuard = ActingActorContextGuard()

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
            await client.setPrimaryOnlyEngagementHandler { [weak self] action in
                Task { @MainActor [weak self] in
                    self?.noteEngagementPaused(action)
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

    /// VoiceOver hint for a control whose write is primary-only, so the
    /// pause is known before activation, not only explained after it.
    func engagementPauseHint(_ action: PrimaryOnlyEngagement) -> String? {
        guard isActingAsNonPrimary else { return nil }
        return EngagementPauseNotice.hint(action: action,
                                          actingName: actingIdentityName ?? "that identity")
    }

    /// Record a paused write for the shell alert. A no-op as the
    /// primary, so a stale handler hop can never explain a pause that
    /// is no longer true.
    func noteEngagementPaused(_ action: PrimaryOnlyEngagement) {
        guard isActingAsNonPrimary else { return }
        engagementPause = EngagementPauseNotice(
            action: action, actingName: actingIdentityName ?? "that identity")
    }

    func dismissEngagementPause() { engagementPause = nil }

    /// The one mascot celebration path for primary-only engagement
    /// (like, reaction, repost, follow). View closures used to post
    /// the hearts or pop burst themselves before the controller guard
    /// could pause the write, so an on-screen mascot celebrated a
    /// like that was never sent, beside the alert saying so. Every
    /// such closure now goes through here; save, share, refresh and
    /// the supported acting writes (posting, commenting) keep their
    /// own events, because those are not paused. Returns whether
    /// the celebration proceeded, so a caller can gate its matching
    /// confirmation haptic on the same answer.
    @discardableResult
    func celebrateEngagement(_ event: ModulaMascotEvent) -> Bool {
        Self.celebrate(event, isPaused: isActingAsNonPrimary)
    }

    static func celebrate(_ event: ModulaMascotEvent, isPaused: Bool) -> Bool {
        guard !isPaused else { return false }
        ModulaMascotEvent.post(event)
        return true
    }

    /// The identity panel's target for the person themselves: the
    /// acting identity while acting (any kind), the primary otherwise,
    /// and the honest unavailable target if an acting context somehow
    /// has no handle. The pages list is a second source for the handle,
    /// never the main account's.
    var identityPanelTarget: SpatialProfileTarget {
        .current(actingActorID: actingActorId,
                 actingHandle: actingHandle ?? actingProfile?.handle
                     ?? actingActorId.flatMap { pageAccess(actorId: $0)?.handle })
    }

    /// The caller's standing on a page, from the switcher list.
    func pageAccess(actorId: String) -> MyPage? {
        pages.first(where: { $0.actorId == actorId })
    }

    // MARK: Loading

    func loadPagesIfNeeded() async {
        // Not only-when-empty: a revoked page must not stay in the
        // switcher or composer dropdown all session. Callers open a
        // switcher/dropdown, so one refresh then is the honest cost.
        guard !isLoadingPages else { return }
        await loadPages()
    }

    func loadPages() async {
        guard !isLoadingPages else { return }
        isLoadingPages = true
        defer { isLoadingPages = false }
        let generation = contextGuard.accountGeneration
        do {
            let loaded = try await client.listMyPages()
            guard generation == contextGuard.accountGeneration else { return }
            pages = loaded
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
            guard generation == contextGuard.accountGeneration else { return }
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
        let token = contextGuard.token(actorID: actingActorId)
        let previousName = actingProfile?.displayName
        let resolved: ModulaProfile?
        do {
            resolved = try await client.companyPageProfile(handle: handle)
        } catch {
            resolved = nil
        }
        // Account generation + context generation + the actor at
        // start: a reset during the await is rejected even when both
        // contexts are nil, and a newer switch owns the context.
        guard contextGuard.accepts(token, currentActorID: actingActorId) else { return }
        guard let resolved,
              ActingActorContextGuard.resolvedMatches(requested: actorId, resolvedActorID: resolved.actorID)
        else {
            // Keep the previous context exactly as it was — dropping
            // a page to primary on a load failure left its draft
            // under a primary screen. Say so visibly.
            fallbackNotice = previousName.map {
                "That identity couldn't be loaded, so you're still acting as \($0)."
            } ?? "That identity couldn't be loaded, so you're still acting as yourself."
            return
        }
        contextGuard.invalidateContext()
        actingActorId = actorId
        actingProfile = resolved
        actingHandle = resolved.handle.isEmpty ? handle : resolved.handle
        fallbackNotice = nil
        engagementPause = nil
        await client.setActingActorId(actorId)
    }

    /// Back to the account's primary actor. User-chosen switches are
    /// quiet; only server-forced fallbacks carry a notice.
    func setActingAsPrimary() {
        contextGuard.invalidateContext()
        actingActorId = nil
        actingProfile = nil
        actingHandle = nil
        fallbackNotice = nil
        engagementPause = nil
        let client = self.client
        Task { await client.setActingActorId(nil) }
    }

    /// Awaited primary switch for the composer: the client header is
    /// cleared before any draft is rebound, so an immediate publish
    /// can never see a stale page.
    func setActingAsPrimaryAndWait() async {
        contextGuard.invalidateContext()
        actingActorId = nil
        actingProfile = nil
        actingHandle = nil
        fallbackNotice = nil
        engagementPause = nil
        await client.setActingActorId(nil)
    }

    /// Server refused an acting-as write: drop back to the primary
    /// actor and say so, in plain words, with the identity's name.
    func handleActingAuthorisationFailure() {
        guard actingActorId != nil else { return }
        let name = actingProfile?.displayName ?? "that identity"
        dropToPrimary(notice: "You can't act as \(name) any more, so nothing was posted under that name. You're acting as yourself again.")
    }

    private func dropToPrimary(notice: String) {
        contextGuard.invalidateContext()
        actingActorId = nil
        actingProfile = nil
        actingHandle = nil
        fallbackNotice = notice
        engagementPause = nil
        let client = self.client
        Task { await client.setActingActorId(nil) }
    }

    func dismissFallbackNotice() { fallbackNotice = nil }

    // MARK: Account isolation

    /// §3.3: on account change the acting actor resets to the new
    /// account's primary, and no page context or roster cache of the
    /// previous account survives.
    func resetForAccountChange() {
        contextGuard.resetForAccountChange()
        actingActorId = nil
        actingProfile = nil
        actingHandle = nil
        pages = []
        isLoadingPages = false
        pagesError = nil
        fallbackNotice = nil
        engagementPause = nil
        let client = self.client
        Task { await client.setActingActorId(nil) }
    }
}

/// Engagement writes whose server routes do not resolve an acting
/// identity, verified in native main: they are plain authenticated
/// writes, so while a non-primary identity is showing they would go
/// out as the primary. They pause instead. Save and the safety actions
/// (block, mute, report) are deliberately not in this list.
enum PrimaryOnlyEngagement: String, Equatable, Sendable, CaseIterable {
    case like, reaction, repost, pollVote, commentReaction, commentPollVote, follow

    var title: String {
        switch self {
        case .like: "Liking"
        case .reaction: "Reacting"
        case .repost: "Reposting"
        case .pollVote: "Voting in this poll"
        case .commentReaction: "Reacting to comments"
        case .commentPollVote: "Voting in comment polls"
        case .follow: "Following"
        }
    }
}

/// The one explanation for a paused primary-only write. It says the
/// shown viewer state is still the primary's: pausing writes does not
/// make the hearts on screen the acting identity's.
struct EngagementPauseNotice: Equatable, Sendable {
    var action: PrimaryOnlyEngagement
    var actingName: String

    var message: String {
        "\(action.title) is paused while you're acting as \(actingName). "
            + "It would go out as you, not \(actingName), because the server "
            + "does not accept an acting identity for it yet. Nothing was sent. "
            + "The like, follow and vote state shown is still yours. "
            + "Switch back to yourself to continue."
    }

    static func hint(action: PrimaryOnlyEngagement, actingName: String) -> String {
        "Paused while acting as \(actingName). \(action.title) would go out as you, not \(actingName)."
    }
}

/// Pure race guard for acting-identity switches, testable without a
/// client. Account generation rejects a resolution started for one
/// account landing in another (including nil == nil); context
/// generation rejects a resolution overtaken by a newer switch,
/// primary switch or forced fallback.
struct ActingActorContextGuard: Equatable {
    struct Token: Equatable {
        var accountGeneration: Int
        var contextGeneration: Int
        var actorAtStart: String?
    }
    private(set) var accountGeneration = 0
    private(set) var contextGeneration = 0

    func token(actorID: String?) -> Token {
        Token(accountGeneration: accountGeneration, contextGeneration: contextGeneration, actorAtStart: actorID)
    }
    func accepts(_ token: Token, currentActorID: String?) -> Bool {
        token.accountGeneration == accountGeneration
            && token.contextGeneration == contextGeneration
            && token.actorAtStart == currentActorID
    }
    mutating func invalidateContext() { contextGeneration += 1 }
    mutating func resetForAccountChange() {
        accountGeneration += 1
        contextGeneration += 1
    }
    /// A resolved profile that names a different actor (stale or
    /// reassigned handle) must never be shown over another header.
    /// Older servers may omit the id; absence is not a mismatch.
    static func resolvedMatches(requested: String, resolvedActorID: String?) -> Bool {
        guard let resolvedActorID, !resolvedActorID.isEmpty else { return true }
        return resolvedActorID == requested
    }
}

/// Ordering and account isolation for affiliation reads and writes,
/// as a pure value so every race is testable without a client.
///
/// - `accountGeneration` changes on account change: a load or mutation
///   started for one account is never accepted into another's state,
///   including its error and any follow-on load.
/// - Each load takes a sequence token, so of two concurrent loads only
///   the newest may land — an older response or error arriving late
///   cannot overwrite a newer one.
/// - In-flight mutations are held here, in the store, keyed by row (or
///   by requested handle), so the guard survives dismiss and reopen.
///   The generation is kept beside each key so a stale completion can
///   never clear the new account's in-flight entry for the same row.
struct AffiliationSyncGuard: Equatable {
    struct LoadToken: Equatable {
        let accountGeneration: Int
        let sequence: Int
    }

    private(set) var accountGeneration = 0
    private var myAffiliationsSequence = 0
    private var invitesSequence = 0
    private(set) var mutationsInFlight: [String: Int] = [:]

    mutating func beginMyAffiliationsLoad() -> LoadToken {
        myAffiliationsSequence += 1
        return LoadToken(accountGeneration: accountGeneration, sequence: myAffiliationsSequence)
    }

    func acceptsMyAffiliations(_ token: LoadToken) -> Bool {
        token.accountGeneration == accountGeneration && token.sequence == myAffiliationsSequence
    }

    mutating func beginInvitesLoad() -> LoadToken {
        invitesSequence += 1
        return LoadToken(accountGeneration: accountGeneration, sequence: invitesSequence)
    }

    func acceptsInvites(_ token: LoadToken) -> Bool {
        token.accountGeneration == accountGeneration && token.sequence == invitesSequence
    }

    /// The generation the mutation belongs to, or nil when the same
    /// row already has a mutation in flight.
    mutating func beginMutation(_ key: String) -> Int? {
        guard mutationsInFlight[key] == nil else { return nil }
        mutationsInFlight[key] = accountGeneration
        return accountGeneration
    }

    func isCurrentAccount(_ generation: Int) -> Bool {
        generation == accountGeneration
    }

    func isMutating(_ key: String) -> Bool {
        mutationsInFlight[key] != nil
    }

    mutating func endMutation(_ key: String, generation: Int) {
        if mutationsInFlight[key] == generation {
            mutationsInFlight[key] = nil
        }
    }

    mutating func resetForAccountChange() {
        accountGeneration += 1
        mutationsInFlight = [:]
    }
}

/// A row mutation that failed, kept beside the row it belongs to so
/// the recovery is where the person is looking — not a line at the
/// bottom of the scroll. `needsReload` marks the server's CONFLICT:
/// the row on screen is stale and its controls may no longer apply.
struct AffiliationRowFailure: Equatable {
    let affiliationId: String
    let message: String
    let needsReload: Bool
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
    /// The caller's own person-side rows in every state (My
    /// Affiliations). Hidden and closed rows stay listed here — this
    /// private list is the one place they can be found again.
    private(set) var myAffiliations: [PageAffiliation] = []
    /// False until a load has succeeded, so an empty list is never
    /// confused with "not loaded yet" or "load failed".
    private(set) var myAffiliationsLoaded = false
    private(set) var isLoadingMyAffiliations = false
    private(set) var myAffiliationsError: String?
    /// Account generation, load ordering and in-flight mutations for
    /// every affiliation read and write (see `AffiliationSyncGuard`).
    /// Observed, so a row's working state follows the store across
    /// dismiss and reopen.
    private(set) var affiliationGuard = AffiliationSyncGuard()
    /// The last row mutation failure, shown in that row with its
    /// recovery.
    private(set) var affiliationRowFailure: AffiliationRowFailure?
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
    func createPage(actorId: String, handle: String, category: String, about: String?, links: [PageLinkItem],
                    hours: PageOpeningHours? = nil, awayMessage: String? = nil) async -> Bool {
        do {
            let page = try await client.createPage(actorId: actorId, category: category, about: about, links: links, hours: hours, awayMessage: awayMessage)
            if let page {
                return acceptCreatedPage(page, actorId: actorId, hours: hours, awayMessage: awayMessage, alreadyExisted: false)
            }
            // A success response without a page block is not proof of
            // "no page": re-read the identity before deciding, and
            // check the hours on what comes back too.
            if let loaded = await loadPageBlock(actorId: actorId, handle: handle) {
                return acceptCreatedPage(loaded, actorId: actorId, hours: hours, awayMessage: awayMessage, alreadyExisted: false)
            }
            actionError = "Unable to create the page."
            return false
        } catch {
            // CONFLICT from create means the identity already has a page
            // (e.g. a duplicate submit whose first request succeeded),
            // not that it "changed elsewhere". Load the real page, but
            // never call it a save of what was entered: on an older
            // server the first create dropped the hours, and this
            // retry must keep saying so instead of clearing the error.
            if case APIError.rejected(_, "CONFLICT") = error,
               let loaded = await loadPageBlock(actorId: actorId, handle: handle) {
                return acceptCreatedPage(loaded, actorId: actorId, hours: hours, awayMessage: awayMessage, alreadyExisted: true)
            }
            actionError = IdentityStore.message(error, fallback: "Unable to create the page.")
            return false
        }
    }

    /// Caches the real page in every outcome (so the editor's next
    /// save updates it rather than creating again), then says plainly
    /// whether the entered hours are live.
    private func acceptCreatedPage(_ page: ProfilePageBlock, actorId: String,
                                   hours: PageOpeningHours?, awayMessage: String?,
                                   alreadyExisted: Bool) -> Bool {
        pageBlockLoaded.insert(actorId)
        pageBlocks[actorId] = page
        if alreadyExisted, PageHoursSaveCheck.existingDiffers(hours: hours, awayMessage: awayMessage, saved: page) {
            actionError = "This identity already has a page, and the opening hours you entered were not saved on it. Save again to update the page."
            return false
        }
        if !alreadyExisted, PageHoursSaveCheck.wasDropped(hours: hours, awayMessage: awayMessage, saved: page) {
            actionError = "The page was created, but opening hours are not available on the server yet, so they were not saved."
            return false
        }
        actionError = nil
        return true
    }

    @discardableResult
    func updatePage(actorId: String, category: String, about: String?, links: [PageLinkItem],
                    hours: PageOpeningHours?, awayMessage: String?) async -> Bool {
        do {
            let page = try await client.updatePage(actorId: actorId, category: category, about: about, links: links, hours: hours, awayMessage: awayMessage)
            guard let page else {
                actionError = "Unable to save the page: the server did not return it."
                return false
            }
            // The other fields were saved even when an older server
            // drops the hours, so local state follows the server
            // before the warning.
            pageBlockLoaded.insert(actorId)
            pageBlocks[actorId] = page
            if PageHoursSaveCheck.wasDropped(hours: hours, awayMessage: awayMessage, saved: page) {
                actionError = "The page was saved, but opening hours are not available on the server yet, so they were not saved."
                return false
            }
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
        let generation = affiliationGuard.accountGeneration
        do {
            let team = try await client.pageTeam(pageActorId: pageActorId)
            guard affiliationGuard.isCurrentAccount(generation) else { return nil }
            teams[pageActorId] = team
            lastError = nil
            return team
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return nil }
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

    func loadMyAffiliations() async {
        let token = affiliationGuard.beginMyAffiliationsLoad()
        isLoadingMyAffiliations = true
        // Only the newest load owns the loading flag; an older one
        // finishing late must not clear it under the newer.
        defer {
            if affiliationGuard.acceptsMyAffiliations(token) { isLoadingMyAffiliations = false }
        }
        do {
            let rows = try await client.listMyAffiliations()
            guard affiliationGuard.acceptsMyAffiliations(token) else { return }
            myAffiliations = rows
            myAffiliationsLoaded = true
            myAffiliationsError = nil
            // A fresh list supersedes the stale row a failure pointed
            // at, and the error that went with it.
            if affiliationRowFailure != nil {
                affiliationRowFailure = nil
                actionError = nil
            }
        } catch {
            guard affiliationGuard.acceptsMyAffiliations(token) else { return }
            // Rows already on screen stay; the error is shown beside
            // them rather than blanking a list the person was reading.
            myAffiliationsError = IdentityStore.message(error, fallback: "Unable to load your affiliations.")
        }
    }

    func isAffiliationMutating(_ affiliationId: String) -> Bool {
        affiliationGuard.isMutating(affiliationId)
    }

    /// The server's CONFLICT: the row changed elsewhere, so what is
    /// on screen is stale and only a reload settles it.
    static func isAffiliationConflict(_ error: Error) -> Bool {
        if case APIError.rejected(_, "CONFLICT") = error { return true }
        return false
    }

    static func affiliationRowFailure(
        affiliationId: String, error: Error, fallback: String
    ) -> AffiliationRowFailure {
        AffiliationRowFailure(
            affiliationId: affiliationId,
            message: IdentityStore.message(error, fallback: fallback),
            needsReload: isAffiliationConflict(error)
        )
    }

    /// Records a row failure in its row and as the shared action
    /// error (the team and invites surfaces read that one). Returns
    /// whether the row is stale and needs a reload.
    @discardableResult
    private func recordRowFailure(affiliationId: String, error: Error, fallback: String) -> Bool {
        let failure = Self.affiliationRowFailure(
            affiliationId: affiliationId, error: error, fallback: fallback
        )
        affiliationRowFailure = failure
        actionError = failure.message
        return failure.needsReload
    }

    private func clearRowFailure(for affiliationId: String) {
        if affiliationRowFailure?.affiliationId == affiliationId {
            affiliationRowFailure = nil
        }
    }

    /// Replaces a row already in the list with the server's mutation
    /// response, in place and whatever its new state — a hidden or
    /// revoked row stays listed to its owner. A row that was never in
    /// the list is NOT inserted: accepting a request to a page you
    /// manage returns somebody else's person-side row.
    static func replacing(_ updated: PageAffiliation, in rows: [PageAffiliation]) -> [PageAffiliation] {
        rows.map { $0.affiliationId == updated.affiliationId ? updated : $0 }
    }

    /// A newly requested affiliation is the caller's own row, newest
    /// first like the server list, without duplicating an existing id.
    static func insertingOwn(_ created: PageAffiliation, in rows: [PageAffiliation]) -> [PageAffiliation] {
        rows.contains { $0.affiliationId == created.affiliationId }
            ? replacing(created, in: rows)
            : [created] + rows
    }

    private func applyToMyAffiliations(_ updated: PageAffiliation) {
        myAffiliations = Self.replacing(updated, in: myAffiliations)
    }

    func loadInvites() async {
        let token = affiliationGuard.beginInvitesLoad()
        isLoading = true
        defer {
            if affiliationGuard.acceptsInvites(token) { isLoading = false }
        }
        do {
            let rows = try await client.listAffiliationInvites()
            guard affiliationGuard.acceptsInvites(token) else { return }
            invites = rows
            lastError = nil
        } catch {
            guard affiliationGuard.acceptsInvites(token) else { return }
            lastError = IdentityStore.message(error, fallback: "Unable to load page invites.")
        }
    }

    // Every mutation below captures the account generation before
    // its first await and drops its completion, its error and any
    // follow-on load if the account changed underneath it: a write
    // started for one account can never insert, update or error
    // into another's state (§3.3). The in-flight key is held for the
    // whole mutation, follow-on loads included, so a second tap on
    // the same row — even after dismiss and reopen — issues nothing.

    @discardableResult
    func inviteAffiliation(pageActorId: String, personHandle: String, title: String) async -> Bool {
        let key = "invite:\(pageActorId):\(personHandle.lowercased())"
        guard let generation = affiliationGuard.beginMutation(key) else { return false }
        defer { affiliationGuard.endMutation(key, generation: generation) }
        do {
            _ = try await client.inviteAffiliation(pageActorId: pageActorId, personHandle: personHandle, title: title)
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            actionError = nil
            await loadTeam(pageActorId: pageActorId)
            return affiliationGuard.isCurrentAccount(generation)
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            actionError = IdentityStore.message(error, fallback: "Unable to invite that person.")
            return false
        }
    }

    @discardableResult
    func requestAffiliation(pageHandle: String, title: String) async -> Bool {
        let key = "request:\(pageHandle.lowercased())"
        guard let generation = affiliationGuard.beginMutation(key) else { return false }
        defer { affiliationGuard.endMutation(key, generation: generation) }
        do {
            let created = try await client.requestAffiliation(pageHandle: pageHandle, title: title)
            // Checked before the insert, not just the loaded flag:
            // after a switch the new account's list may be loaded
            // again, and the previous account's own row must never
            // appear in it.
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            if myAffiliationsLoaded {
                myAffiliations = Self.insertingOwn(created, in: myAffiliations)
            }
            actionError = nil
            return true
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            actionError = IdentityStore.message(error, fallback: "Unable to request that affiliation.")
            return false
        }
    }

    func acceptInvite(affiliationId: String) async {
        guard let generation = affiliationGuard.beginMutation(affiliationId) else { return }
        defer { affiliationGuard.endMutation(affiliationId, generation: generation) }
        clearRowFailure(for: affiliationId)
        do {
            let updated = try await client.acceptAffiliation(affiliationId: affiliationId)
            guard affiliationGuard.isCurrentAccount(generation) else { return }
            applyToMyAffiliations(updated)
            actionError = nil
            await loadInvites()
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return }
            // A conflict means the inbox on screen is stale; re-read
            // it in place rather than leaving decided rows tappable.
            if recordRowFailure(affiliationId: affiliationId, error: error, fallback: "Unable to accept that invite.") {
                await loadInvites()
            }
        }
    }

    func declineInvite(affiliationId: String) async {
        guard let generation = affiliationGuard.beginMutation(affiliationId) else { return }
        defer { affiliationGuard.endMutation(affiliationId, generation: generation) }
        clearRowFailure(for: affiliationId)
        do {
            let updated = try await client.declineAffiliation(affiliationId: affiliationId)
            guard affiliationGuard.isCurrentAccount(generation) else { return }
            applyToMyAffiliations(updated)
            actionError = nil
            await loadInvites()
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return }
            if recordRowFailure(affiliationId: affiliationId, error: error, fallback: "Unable to decline that invite.") {
                await loadInvites()
            }
        }
    }

    /// Revokes an affiliation from whichever side the caller stands on
    /// (the server authorises per side), then refreshes the surfaces
    /// that showed it.
    @discardableResult
    func revokeAffiliation(affiliationId: String, pageActorId: String?) async -> Bool {
        guard let generation = affiliationGuard.beginMutation(affiliationId) else { return false }
        defer { affiliationGuard.endMutation(affiliationId, generation: generation) }
        clearRowFailure(for: affiliationId)
        do {
            let updated = try await client.revokeAffiliation(affiliationId: affiliationId)
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            applyToMyAffiliations(updated)
            actionError = nil
            if let pageActorId { await loadTeam(pageActorId: pageActorId) }
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            await loadInvites()
            return affiliationGuard.isCurrentAccount(generation)
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            recordRowFailure(affiliationId: affiliationId, error: error, fallback: "Unable to revoke that affiliation.")
            return false
        }
    }

    /// Page-side hide/unhide of an affiliation on the page's roster.
    func setPageHidden(affiliationId: String, pageActorId: String, hidden: Bool) async {
        guard let generation = affiliationGuard.beginMutation(affiliationId) else { return }
        defer { affiliationGuard.endMutation(affiliationId, generation: generation) }
        clearRowFailure(for: affiliationId)
        do {
            _ = try await client.patchAffiliation(affiliationId: affiliationId, personHidden: nil, pageHidden: hidden)
            guard affiliationGuard.isCurrentAccount(generation) else { return }
            actionError = nil
            await loadTeam(pageActorId: pageActorId)
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return }
            recordRowFailure(affiliationId: affiliationId, error: error, fallback: "Unable to change that visibility.")
        }
    }

    /// Person-side hide/unhide of an affiliation on the person's own
    /// identity. Clearing the flag is all this does; public display
    /// additionally needs the page owner's organisation verification.
    @discardableResult
    func setPersonHidden(affiliationId: String, hidden: Bool) async -> Bool {
        guard let generation = affiliationGuard.beginMutation(affiliationId) else { return false }
        defer { affiliationGuard.endMutation(affiliationId, generation: generation) }
        clearRowFailure(for: affiliationId)
        do {
            let updated = try await client.patchAffiliation(affiliationId: affiliationId, personHidden: hidden, pageHidden: nil)
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            applyToMyAffiliations(updated)
            actionError = nil
            return true
        } catch {
            guard affiliationGuard.isCurrentAccount(generation) else { return false }
            recordRowFailure(affiliationId: affiliationId, error: error, fallback: "Unable to change that visibility.")
            return false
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
        myAffiliations = []
        myAffiliationsLoaded = false
        isLoadingMyAffiliations = false
        myAffiliationsError = nil
        affiliationGuard.resetForAccountChange()
        affiliationRowFailure = nil
        pageBlocks = [:]
        pageBlockLoaded = []
        ownedSections = [:]
        isLoading = false
        lastError = nil
        actionError = nil
    }
}
