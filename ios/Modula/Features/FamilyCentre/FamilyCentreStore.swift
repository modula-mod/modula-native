import Foundation
import Observation

/// P17 — Teen Accounts + Family Centre: UI state.
///
/// Owns the teen safety status, the family links and the selected teen's
/// dashboard. Loads are honest about the server: while the P17 routes
/// have not shipped, the root reads 404 and `serverAvailable` turns
/// false, so the views show "not available yet" instead of fake data.
/// Toggles are optimistic (the row flips immediately and reverts if the
/// server call fails), following the FeedsStore pin/like pattern.
@MainActor @Observable
final class FamilyCentreStore {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private let repository: any FamilyCentreRepository

    /// nil = not known yet; false = the server has no P17 routes (yet).
    private(set) var serverAvailable: Bool?
    private(set) var statusState: LoadState = .idle
    private(set) var status: TeenSafetyStatus?
    private(set) var linksState: LoadState = .idle
    private(set) var links: FamilyLinksPage?
    private(set) var dashboardState: LoadState = .idle
    private(set) var dashboard: FamilyDashboard?
    private(set) var dashboardDays = 7
    /// The link the dashboard / limits pages are showing.
    private(set) var selectedLinkID: String?
    private(set) var actionError: String?
    /// Which setting key is mid-save, for row spinners.
    private(set) var savingKey: String?
    private(set) var linkInviteError: String?
    private(set) var inviteSentHandle: String?

    init(repository: any FamilyCentreRepository) {
        self.repository = repository
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldFamilyCentreRepository(client: client))
    }

    var selectedLink: FamilyLink? {
        guard let selectedLinkID else { return nil }
        return links?.link(id: selectedLinkID)
    }

    var pendingInvites: [FamilyLink] { links?.pendingInvites ?? [] }
    var linkedTeens: [FamilyLink] { links?.asParent ?? [] }

    func isLocked(_ key: String) -> Bool { status?.isLocked(key) ?? false }
    func lockReason(_ key: String) -> String? { status?.lockReason(key) }

    // MARK: - Loading

    func loadIfNeeded() async {
        if statusState == .idle || linksState == .idle { await refresh() }
    }

    func refresh() async {
        actionError = nil
        statusState = status == nil ? .loading : statusState
        linksState = links == nil ? .loading : linksState
        do {
            async let fetchedStatus = repository.teenSafetyStatus()
            async let fetchedLinks = repository.familyLinks()
            let (newStatus, newLinks) = try await (fetchedStatus, fetchedLinks)
            status = newStatus
            links = newLinks
            serverAvailable = true
            statusState = .loaded
            linksState = .loaded
        } catch {
            if Self.isRouteMissing(error) {
                serverAvailable = false
                statusState = .failed("Family Centre isn’t available on the server yet.")
                linksState = .failed("Family Centre isn’t available on the server yet.")
            } else {
                let message = (error as? APIError)?.userFacingMessage ?? "Could not load Family Centre."
                statusState = .failed(message)
                linksState = .failed(message)
            }
        }
    }

    /// A route 404 on a root read means the P17 routes have not shipped.
    static func isRouteMissing(_ error: Error) -> Bool {
        guard let api = error as? APIError, case .rejected(let status, _) = api else { return false }
        return status == 404
    }

    func selectLink(_ link: FamilyLink) {
        selectedLinkID = link.id
        dashboard = nil
        dashboardState = .idle
    }

    func clearSelection() {
        selectedLinkID = nil
        dashboard = nil
        dashboardState = .idle
    }

    // MARK: - Teen settings (my own account)

    func setPrivateByDefault(_ value: Bool) async {
        guard !isLocked(TeenSafetySettingKey.privateByDefault) else { return }
        await saveTeenSetting(key: TeenSafetySettingKey.privateByDefault) { patch in
            patch.privateByDefault = value
        } optimistic: { status in
            status.privateByDefault = value
        }
    }

    func setMessaging(_ value: TeenMessagingAudience) async {
        guard !isLocked(TeenSafetySettingKey.messaging) else { return }
        await saveTeenSetting(key: TeenSafetySettingKey.messaging) { patch in
            patch.messaging = value
        } optimistic: { status in
            status.messaging = value
        }
    }

    func setContentLevel(_ value: TeenContentLevel) async {
        guard !isLocked(TeenSafetySettingKey.contentLevel) else { return }
        await saveTeenSetting(key: TeenSafetySettingKey.contentLevel) { patch in
            patch.contentLevel = value
        } optimistic: { status in
            status.contentLevel = value
        }
    }

    /// nil clears the limit. Pass `.some(nil)` to clear, `.some(value)` to set.
    func setDailyScreenTime(minutes: Int?) async {
        guard !isLocked(TeenSafetySettingKey.dailyScreenTimeMinutes) else { return }
        await saveTeenSetting(key: TeenSafetySettingKey.dailyScreenTimeMinutes) { patch in
            patch.dailyScreenTimeMinutes = .some(minutes)
        } optimistic: { status in
            status.dailyScreenTimeMinutes = minutes
        }
    }

    /// nil clears quiet hours. Pass `.some(nil)` to clear, `.some(value)` to set.
    func setQuietHours(_ value: TeenQuietHours?) async {
        guard !isLocked(TeenSafetySettingKey.quietHours) else { return }
        await saveTeenSetting(key: TeenSafetySettingKey.quietHours) { patch in
            patch.quietHours = .some(value)
        } optimistic: { status in
            status.quietHours = value
        }
    }

    private func saveTeenSetting(
        key: String,
        build: (inout TeenSafetyPatch) -> Void,
        optimistic: (inout TeenSafetyStatus) -> Void
    ) async {
        guard var current = status else { return }
        var patch = TeenSafetyPatch()
        build(&patch)
        optimistic(&current)
        let previous = status
        status = current
        savingKey = key
        actionError = nil
        do {
            status = try await repository.updateTeenSafety(patch)
        } catch {
            status = previous
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not save that setting."
        }
        savingKey = nil
    }

    // MARK: - Linking

    func linkTeen(handle: String) async -> Bool {
        linkInviteError = nil
        inviteSentHandle = nil
        do {
            let link = try await repository.linkTeen(handle: handle)
            inviteSentHandle = link.teenHandle
            await refresh()
            return true
        } catch {
            linkInviteError = (error as? APIError)?.userFacingMessage ?? "Could not send that invite."
            return false
        }
    }

    func respondToInvite(linkId: String, accept: Bool) async {
        actionError = nil
        do {
            _ = try await repository.respondToInvite(linkId: linkId, accept: accept)
            await refresh()
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not answer that invite."
        }
    }

    func unlink(linkId: String) async {
        actionError = nil
        do {
            try await repository.unlink(linkId: linkId)
            if selectedLinkID == linkId { clearSelection() }
            await refresh()
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not remove that link."
        }
    }

    // MARK: - Parent dashboard + limits

    func loadDashboard(linkId: String, days: Int? = nil) async {
        let period = days ?? dashboardDays
        dashboardDays = period
        dashboardState = dashboard == nil ? .loading : dashboardState
        do {
            dashboard = try await repository.dashboard(linkId: linkId, days: period)
            dashboardState = .loaded
        } catch {
            dashboardState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load the dashboard.")
        }
    }

    /// Applies a parent's limit changes to the linked teen, optimistically.
    func updateLimits(linkId: String, patch: FamilyLimitsPatch) async {
        guard var currentLinks = links, let previous = currentLinks.link(id: linkId) else { return }
        currentLinks.updateLink(id: linkId) { applyLimitsPatch(patch, to: &$0) }
        links = currentLinks
        actionError = nil
        do {
            let updated = try await repository.updateLimits(linkId: linkId, patch: patch)
            var refreshed = links ?? currentLinks
            refreshed.updateLink(id: linkId) { $0 = updated }
            links = refreshed
        } catch {
            var reverted = links ?? currentLinks
            reverted.updateLink(id: linkId) { $0 = previous }
            links = reverted
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not save those limits."
        }
    }

    private func applyLimitsPatch(_ patch: FamilyLimitsPatch, to link: inout FamilyLink) {
        if let minutes = patch.dailyScreenTimeMinutes { link.dailyScreenTimeMinutes = minutes }
        if let hours = patch.quietHours { link.quietHours = hours }
        if let messaging = patch.messaging { link.messaging = messaging }
        if let level = patch.contentLevel { link.contentLevel = level }
    }

    // MARK: - Report on behalf

    func reportOnBehalf(linkId: String, draft: FamilyReportDraft) async -> Bool {
        actionError = nil
        do {
            try await repository.reportOnBehalf(linkId: linkId, draft: draft)
            if selectedLinkID == linkId { await loadDashboard(linkId: linkId) }
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not send that report."
            return false
        }
    }
}
