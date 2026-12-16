import Foundation
import Observation

/// P17 — Teen Accounts + Family Centre: UI state.
///
/// Owns the capabilities, my age + safety settings, the family links,
/// the linked children and the selected teen's summary. Loads are honest
/// about the server: while the P17 routes have not shipped, the root
/// reads 404 and `serverAvailable` turns false, so the views show "not
/// available yet" instead of fake data. Toggles are optimistic (the row
/// flips immediately and reverts if the server call fails), following
/// the FeedsStore pin/like pattern.
///
/// Age is never computed here: `GET /v1/accounts/me/age` is the source
/// of truth, and the date of birth is set once via
/// `POST /v1/accounts/me/date-of-birth`.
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
    private(set) var capabilitiesState: LoadState = .idle
    private(set) var capabilities: TeenSafetyCapabilities?
    private(set) var ageState: LoadState = .idle
    private(set) var age: TeenAge?
    private(set) var settingsState: LoadState = .idle
    private(set) var settings: TeenSafetySettings?
    private(set) var linksState: LoadState = .idle
    private(set) var links: FamilyLinksPage?
    private(set) var childrenState: LoadState = .idle
    private(set) var children: [FamilyChild]?
    private(set) var summaryState: LoadState = .idle
    private(set) var summary: FamilyChildSummary?
    /// The teen actor id the dashboard / limits pages are showing.
    private(set) var selectedTeenActorId: String?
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

    /// Invites waiting on my answer — derived from the `asTeen` list.
    /// There is no `pendingInvites` field on the wire.
    var pendingInvites: [FamilyLink] { links?.pendingInvites ?? [] }
    var linkedTeens: [FamilyChild] { children ?? [] }

    var selectedChild: FamilyChild? {
        guard let selectedTeenActorId else { return nil }
        return children?.first { $0.teen.actorId == selectedTeenActorId }
    }

    var selectedLink: FamilyLink? {
        guard let selectedTeenActorId else { return nil }
        return links?.asParent.first { $0.teen.actorId == selectedTeenActorId }
    }

    /// True when a linked parent manages my limits: the whole limits
    /// section renders read-only as "Set by your parent".
    var limitsSetByParent: Bool { settings?.limitsSetByParent == true }

    func loadIfNeeded() async {
        if settingsState == .idle || linksState == .idle || childrenState == .idle {
            await refresh()
        }
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    /// Every section state returns to `.idle`, so `loadIfNeeded()` refreshes for the new
    /// account instead of serving the previous account's family links, children and
    /// teen-safety settings.
    func resetForAccountChange() {
        serverAvailable = nil
        capabilitiesState = .idle
        capabilities = nil
        ageState = .idle
        age = nil
        settingsState = .idle
        settings = nil
        linksState = .idle
        links = nil
        childrenState = .idle
        children = nil
        summaryState = .idle
        summary = nil
        selectedTeenActorId = nil
        actionError = nil
        savingKey = nil
        linkInviteError = nil
        inviteSentHandle = nil
    }

    func refresh() async {
        actionError = nil
        settingsState = settings == nil ? .loading : settingsState
        linksState = links == nil ? .loading : linksState
        childrenState = children == nil ? .loading : childrenState
        capabilitiesState = capabilities == nil ? .loading : capabilitiesState
        ageState = age == nil ? .loading : ageState
        do {
            async let fetchedCapabilities = repository.capabilities()
            async let fetchedAge = repository.age()
            async let fetchedSettings = repository.teenSafetySettings()
            async let fetchedLinks = repository.familyLinks()
            async let fetchedChildren = repository.children()
            let (newCapabilities, newAge, newSettings, newLinks, newChildren) = try await (
                fetchedCapabilities, fetchedAge, fetchedSettings, fetchedLinks, fetchedChildren
            )
            capabilities = newCapabilities
            age = newAge
            settings = newSettings
            links = newLinks
            children = newChildren
            serverAvailable = true
            capabilitiesState = .loaded
            ageState = .loaded
            settingsState = .loaded
            linksState = .loaded
            childrenState = .loaded
        } catch {
            if Self.isRouteMissing(error) {
                serverAvailable = false
                let message = "Family Centre isn’t available on the server yet."
                capabilitiesState = .failed(message)
                ageState = .failed(message)
                settingsState = .failed(message)
                linksState = .failed(message)
                childrenState = .failed(message)
            } else {
                let message = (error as? APIError)?.userFacingMessage ?? "Could not load Family Centre."
                capabilitiesState = .failed(message)
                ageState = .failed(message)
                settingsState = .failed(message)
                linksState = .failed(message)
                childrenState = .failed(message)
            }
        }
    }

    /// A route 404 on a root read means the P17 routes have not shipped.
    static func isRouteMissing(_ error: Error) -> Bool {
        guard let api = error as? APIError, case .rejected(let status, _) = api else { return false }
        return status == 404
    }

    func selectChild(_ child: FamilyChild) {
        selectedTeenActorId = child.teen.actorId
        summary = nil
        summaryState = .idle
    }

    func selectLink(_ link: FamilyLink) {
        selectedTeenActorId = link.teen.actorId
        summary = nil
        summaryState = .idle
    }

    func clearSelection() {
        selectedTeenActorId = nil
        summary = nil
        summaryState = .idle
    }

    // MARK: - Date of birth (set once)

    /// Sets the date of birth. Warn the user before calling: the server
    /// rejects a second set. Returns true on success.
    func setDateOfBirth(_ date: Date) async -> Bool {
        actionError = nil
        let dateString = FamilyCentreFormatting.dateOfBirthString(from: date)
        do {
            age = try await repository.setDateOfBirth(dateString)
            ageState = .loaded
            // Setting the birthdate flips a new teen's defaults
            // (private profile, teen settings row), so re-read everything.
            await refresh()
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not save your date of birth."
            return false
        }
    }

    // MARK: - Teen settings (my own account)

    func setMessagingMode(_ value: TeenMessagingMode) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "messagingMode") { patch in
            patch.messagingMode = value
        } optimistic: { settings in
            settings.messagingMode = value
        }
    }

    func setSensitiveContentLimited(_ value: Bool) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "sensitiveContentLimited") { patch in
            patch.sensitiveContentLimited = value
        } optimistic: { settings in
            settings.sensitiveContentLimited = value
        }
    }

    func setDownloadsEnabled(_ value: Bool) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "downloadsEnabled") { patch in
            patch.downloadsEnabled = value
        } optimistic: { settings in
            settings.downloadsEnabled = value
        }
    }

    /// nil clears the limit (the server then reports its default).
    /// Pass `.some(nil)` to clear, `.some(value)` to set.
    func setDailyScreenTime(minutes: Int?) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "dailyScreenTimeMinutes") { patch in
            patch.dailyScreenTimeMinutes = .some(minutes)
        } optimistic: { settings in
            // The server reports its default when no limit is stored, so
            // a cleared limit reads back as the default after refresh.
            settings.dailyScreenTimeMinutes = minutes ?? capabilities?.defaultDailyScreenTimeMinutes ?? settings.dailyScreenTimeMinutes
        }
    }

    func setQuietHoursEnabled(_ value: Bool) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "quietHoursEnabled") { patch in
            patch.quietHoursEnabled = value
        } optimistic: { settings in
            settings.quietHoursEnabled = value
        }
    }

    /// Whole-hour numbers, 0–23.
    func setQuietHoursStart(hour: Int) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "quietHoursStart") { patch in
            patch.quietHoursStart = hour
        } optimistic: { settings in
            settings.quietHoursStart = hour
        }
    }

    /// Whole-hour numbers, 0–23.
    func setQuietHoursEnd(hour: Int) async {
        guard !limitsSetByParent else { return }
        await saveTeenSetting(key: "quietHoursEnd") { patch in
            patch.quietHoursEnd = hour
        } optimistic: { settings in
            settings.quietHoursEnd = hour
        }
    }

    private func saveTeenSetting(
        key: String,
        build: (inout TeenSafetySettingsPatch) -> Void,
        optimistic: (inout TeenSafetySettings) -> Void
    ) async {
        guard var current = settings else { return }
        var patch = TeenSafetySettingsPatch()
        build(&patch)
        optimistic(&current)
        let previous = settings
        settings = current
        savingKey = key
        actionError = nil
        do {
            settings = try await repository.updateTeenSafety(patch)
        } catch {
            settings = previous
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
            inviteSentHandle = link.teen.handle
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

    func revokeLink(linkId: String) async {
        actionError = nil
        do {
            _ = try await repository.revokeLink(linkId: linkId)
            if selectedLink?.id == linkId { clearSelection() }
            await refresh()
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not remove that link."
        }
    }

    // MARK: - Parent dashboard + limits

    /// The summary takes no time-range argument and shows today + week
    /// minutes only — there is no `days` parameter to send.
    func loadSummary(teenActorId: String) async {
        summaryState = summary == nil ? .loading : summaryState
        do {
            summary = try await repository.childSummary(teenActorId: teenActorId)
            summaryState = .loaded
        } catch {
            summaryState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load the dashboard.")
        }
    }

    /// Applies a parent's limit changes to the linked teen, optimistically.
    /// The PATCH response is settings, not a link — after a successful
    /// save the child is refreshed (the summary is re-fetched).
    func updateLimits(teenActorId: String, patch: TeenSafetySettingsPatch) async {
        guard var currentChildren = children,
              let previous = currentChildren.first(where: { $0.teen.actorId == teenActorId }) else { return }
        applyLimitsPatch(patch, toChild: teenActorId, in: &currentChildren)
        children = currentChildren
        if summary?.teen.actorId == teenActorId {
            applyLimitsPatchToSummary(patch, summary: &summary)
        }
        actionError = nil
        do {
            let updated = try await repository.updateChildLimits(teenActorId: teenActorId, patch: patch)
            updateChildSettings(teenActorId: teenActorId, settings: updated)
            await loadSummary(teenActorId: teenActorId)
        } catch {
            var reverted = children ?? currentChildren
            if let at = reverted.firstIndex(where: { $0.teen.actorId == teenActorId }) {
                reverted[at] = previous
            }
            children = reverted
            if summary?.teen.actorId == teenActorId { await loadSummary(teenActorId: teenActorId) }
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not save those limits."
        }
    }

    /// The parent's grant toggle — 16–17 only. The server rejects it for
    /// any other age group, and the toggle is hidden (not disabled) for
    /// under-16s in the UI.
    func setAllowPublicProfile(teenActorId: String, allowed: Bool) async {
        actionError = nil
        do {
            let updated = try await repository.setAllowPublicProfile(teenActorId: teenActorId, allowed: allowed)
            updateChildSettings(teenActorId: teenActorId, settings: updated)
            await loadSummary(teenActorId: teenActorId)
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not change the public-identity permission."
        }
    }

    private func updateChildSettings(teenActorId: String, settings updated: TeenSafetySettings) {
        guard var currentChildren = children,
              let at = currentChildren.firstIndex(where: { $0.teen.actorId == teenActorId }) else { return }
        currentChildren[at].settings = updated
        children = currentChildren
    }

    private func applyLimitsPatch(
        _ patch: TeenSafetySettingsPatch,
        toChild teenActorId: String,
        in list: inout [FamilyChild]
    ) {
        guard let at = list.firstIndex(where: { $0.teen.actorId == teenActorId }) else { return }
        if let minutes = patch.dailyScreenTimeMinutes {
            list[at].settings.dailyScreenTimeMinutes = minutes ?? list[at].settings.dailyScreenTimeMinutes
        }
        if let enabled = patch.quietHoursEnabled { list[at].settings.quietHoursEnabled = enabled }
        if let start = patch.quietHoursStart { list[at].settings.quietHoursStart = start }
        if let end = patch.quietHoursEnd { list[at].settings.quietHoursEnd = end }
        if let mode = patch.messagingMode { list[at].settings.messagingMode = mode }
        if let limited = patch.sensitiveContentLimited { list[at].settings.sensitiveContentLimited = limited }
        if let downloads = patch.downloadsEnabled { list[at].settings.downloadsEnabled = downloads }
    }

    private func applyLimitsPatchToSummary(_ patch: TeenSafetySettingsPatch, summary: inout FamilyChildSummary?) {
        guard var current = summary else { return }
        if let minutes = patch.dailyScreenTimeMinutes {
            current.settings.dailyScreenTimeMinutes = minutes ?? current.settings.dailyScreenTimeMinutes
        }
        if let enabled = patch.quietHoursEnabled { current.settings.quietHoursEnabled = enabled }
        if let start = patch.quietHoursStart { current.settings.quietHoursStart = start }
        if let end = patch.quietHoursEnd { current.settings.quietHoursEnd = end }
        if let mode = patch.messagingMode { current.settings.messagingMode = mode }
        if let limited = patch.sensitiveContentLimited { current.settings.sensitiveContentLimited = limited }
        if let downloads = patch.downloadsEnabled { current.settings.downloadsEnabled = downloads }
        summary = current
    }

    // MARK: - Report on behalf

    /// Resolves the handle to a profile id first, then files a real
    /// report (`targetType: "profile"`, `targetId: <profile id>`) with
    /// `onBehalfOfActorId` set to the teen. Never files against a bare
    /// handle. Returns false (with `actionError` set) when the handle
    /// does not resolve or the report fails.
    func reportOnBehalf(
        teenActorId: String,
        targetHandle: String,
        categoryLabel: String,
        details: String
    ) async -> Bool {
        actionError = nil
        let trimmed = targetHandle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !trimmed.isEmpty else {
            actionError = "Add the account involved so the report has a real target."
            return false
        }
        do {
            let profileId = try await repository.resolveProfileId(handle: trimmed)
            let draft = FamilyReportDraft(
                categoryLabel: categoryLabel,
                details: details,
                targetType: "profile",
                targetId: profileId,
                onBehalfOfActorId: teenActorId
            )
            try await repository.fileReport(draft)
            await loadSummary(teenActorId: teenActorId)
            return true
        } catch {
            if let api = error as? APIError, case .rejected(let status, _) = api, status == 404 {
                actionError = "Couldn’t find @\(trimmed). Check the handle and try again."
            } else {
                actionError = (error as? APIError)?.userFacingMessage ?? "Could not send that report."
            }
            return false
        }
    }
}
