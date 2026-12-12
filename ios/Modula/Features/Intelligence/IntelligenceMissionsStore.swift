import Foundation
import Observation

/// Store for the governed-intelligence screens (missions list, approvals
/// queue, mission detail + Ledger). All server state comes from the GAI-01
/// routes; nothing is fabricated. When the server predates PR #220 the
/// approvals queue answers 404 — the store records that as `queueUnavailable`
/// (an honest "not available on this server" state) rather than an empty queue.

@MainActor @Observable
final class IntelligenceMissionsStore {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum QueueTab: String, CaseIterable {
        case pending
        case history

        var title: String {
            switch self {
            case .pending: "Pending"
            case .history: "History"
            }
        }
    }

    // MARK: - Persisted view choices

    /// Device view preferences only: each key holds one raw value from the
    /// fixed choices below. No mission or approval ids, objectives, names or
    /// any other account content is ever written, so these keys need no
    /// account-scoped purge and survive an identity switch unchanged.
    static let missionsFilterDefaultsKey = "intelligence.missions.filter"
    static let queueTabDefaultsKey = "intelligence.missions.queueTab"
    static let queueHistoryStatusDefaultsKey = "intelligence.missions.queueHistoryStatus"

    /// The resolved-approval statuses the history menu offers, in menu order.
    /// One list, so the menu, the restore check and the setter cannot drift.
    static let queueHistoryStatuses = ["approved", "rejected", "expired", "cancelled"]

    private let client: GreenfieldClient
    private let defaults: UserDefaults

    // MARK: - Missions list

    private(set) var missions: [IntelligenceMission] = []
    private(set) var missionsNextCursor: String?
    private(set) var missionsTotal: Int?
    private(set) var missionsState: LoadState = .idle
    private(set) var missionsFilter: IntelligenceMissionStatus?
    /// The missions endpoint itself answered 404: this server predates GAI-01.
    private(set) var missionsUnavailable = false

    // MARK: - Approvals queue

    private(set) var queueItems: [IntelligenceApprovalQueueItem] = []
    private(set) var queueNextCursor: String?
    private(set) var queueTotal: Int?
    private(set) var queueState: LoadState = .idle
    private(set) var queueTab: QueueTab = .pending
    /// History resolves one status at a time (the queue endpoint takes a
    /// single status); the view offers Approved / Rejected / Expired /
    /// Cancelled and the store remembers the choice.
    private(set) var queueHistoryStatus = "approved"
    /// The queue endpoint answered 404: this server predates PR #220.
    private(set) var queueUnavailable = false

    // MARK: - Mission detail + Ledger

    private(set) var detail: IntelligenceMissionDetail?
    private(set) var detailState: LoadState = .idle
    private(set) var ledger: [IntelligenceLedgerEvent] = []
    private(set) var ledgerNextCursor: String?
    private(set) var ledgerTotal: Int?
    private(set) var ledgerState: LoadState = .idle
    private(set) var evidenceCount: Int?

    // MARK: - Actions

    private(set) var actionInFlight = false
    private(set) var actionError: String?

    var isDetailTransient: Bool { detail?.mission.status.isTransient == true }

    init(client: GreenfieldClient, defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        missionsFilter = Self.restoredMissionsFilter(from: defaults)
        queueTab = Self.restoredQueueTab(from: defaults)
        queueHistoryStatus = Self.restoredQueueHistoryStatus(from: defaults)
    }

    /// Unknown or missing raw values fall back to the unchanged defaults:
    /// all statuses, the pending queue and approved history. The unknown
    /// mission status is not a menu choice, so it restores as all statuses
    /// rather than as a filter the screen cannot show or clear by name.
    private static func restoredMissionsFilter(from defaults: UserDefaults) -> IntelligenceMissionStatus? {
        guard let raw = defaults.string(forKey: missionsFilterDefaultsKey),
              let status = IntelligenceMissionStatus(rawValue: raw),
              status != .unknown else { return nil }
        return status
    }

    private static func restoredQueueTab(from defaults: UserDefaults) -> QueueTab {
        guard let raw = defaults.string(forKey: queueTabDefaultsKey) else { return .pending }
        return QueueTab(rawValue: raw) ?? .pending
    }

    private static func restoredQueueHistoryStatus(from defaults: UserDefaults) -> String {
        guard let raw = defaults.string(forKey: queueHistoryStatusDefaultsKey),
              queueHistoryStatuses.contains(raw) else { return "approved" }
        return raw
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    /// Section states return to `.idle` so the next account's first visit reloads.
    /// View choices (missions filter, queue tab, history status) are not account data
    /// and are left alone: only their raw values are persisted on this
    /// device, never anything the previous account's server state held.
    func resetForAccountChange() {
        missions = []
        missionsNextCursor = nil
        missionsTotal = nil
        missionsState = .idle
        missionsUnavailable = false
        queueItems = []
        queueNextCursor = nil
        queueTotal = nil
        queueState = .idle
        queueUnavailable = false
        detail = nil
        detailState = .idle
        ledger = []
        ledgerNextCursor = nil
        ledgerTotal = nil
        ledgerState = .idle
        evidenceCount = nil
        actionInFlight = false
        actionError = nil
    }

    // MARK: - Missions

    func refreshMissions() async {
        missionsState = .loading
        missionsUnavailable = false
        do {
            let page = try await client.listIntelligenceMissions(
                status: missionsFilter == nil ? nil : missionsFilter?.rawValue, limit: 25
            )
            missions = page.items
            missionsNextCursor = page.nextCursor
            missionsTotal = page.total
            missionsState = .loaded
        } catch {
            if Self.isNotFound(error) {
                missionsUnavailable = true
                missionsState = .loaded
            } else {
                missionsState = .failed(Self.message(for: error))
            }
        }
    }

    func loadMoreMissions() async {
        guard let cursor = missionsNextCursor, missionsState != .loading else { return }
        missionsState = .loading
        do {
            let page = try await client.listIntelligenceMissions(
                status: missionsFilter == nil ? nil : missionsFilter?.rawValue,
                limit: 25, cursor: cursor
            )
            missions += page.items
            missionsNextCursor = page.nextCursor
            missionsTotal = page.total
            missionsState = .loaded
        } catch {
            missionsState = .failed(Self.message(for: error))
        }
    }

    func setMissionsFilter(_ status: IntelligenceMissionStatus?) async {
        // Unknown is a decode fallback, not a choice the menu offers.
        let filter = status == .unknown ? nil : status
        guard missionsFilter != filter else { return }
        missionsFilter = filter
        if let filter {
            defaults.set(filter.rawValue, forKey: Self.missionsFilterDefaultsKey)
        } else {
            defaults.removeObject(forKey: Self.missionsFilterDefaultsKey)
        }
        await refreshMissions()
    }

    @discardableResult
    func createMission(objective: String) async -> IntelligenceMission? {
        actionInFlight = true
        actionError = nil
        defer { actionInFlight = false }
        do {
            let mission = try await client.createIntelligenceMission(objective: objective)
            if missionsFilter == nil || missionsFilter == mission.status {
                missions.insert(mission, at: 0)
            }
            return mission
        } catch {
            actionError = Self.message(for: error)
            return nil
        }
    }

    func startMission(id: String) async {
        actionInFlight = true
        actionError = nil
        defer { actionInFlight = false }
        do {
            detail = try await client.startIntelligenceMission(id: id)
            await refreshMissions()
        } catch {
            actionError = Self.message(for: error)
        }
    }

    func cancelMission(id: String) async {
        actionInFlight = true
        actionError = nil
        defer { actionInFlight = false }
        do {
            detail = try await client.cancelIntelligenceMission(id: id)
            await refreshMissions()
        } catch {
            actionError = Self.message(for: error)
        }
    }

    // MARK: - Approvals queue

    func refreshQueue() async {
        queueState = .loading
        queueUnavailable = false
        do {
            let status = queueTab == .pending ? "pending" : queueHistoryStatus
            let page = try await client.listIntelligenceApprovals(status: status, limit: 25)
            queueItems = page.items
            queueNextCursor = page.nextCursor
            queueTotal = page.total
            queueState = .loaded
        } catch {
            if Self.isNotFound(error) {
                queueUnavailable = true
                queueState = .loaded
            } else {
                queueState = .failed(Self.message(for: error))
            }
        }
    }

    func setQueueTab(_ tab: QueueTab) async {
        guard queueTab != tab else { return }
        queueTab = tab
        defaults.set(tab.rawValue, forKey: Self.queueTabDefaultsKey)
        await refreshQueue()
    }

    func setQueueHistoryStatus(_ status: String) async {
        // Only the fixed menu choices can be held or persisted, so no
        // caller-supplied string can reach the device preference.
        guard Self.queueHistoryStatuses.contains(status),
              queueHistoryStatus != status else { return }
        queueHistoryStatus = status
        defaults.set(status, forKey: Self.queueHistoryStatusDefaultsKey)
        await refreshQueue()
    }

    func loadMoreQueue() async {
        guard let cursor = queueNextCursor, queueState != .loading else { return }
        queueState = .loading
        do {
            let status = queueTab == .pending ? "pending" : queueHistoryStatus
            let page = try await client.listIntelligenceApprovals(status: status, limit: 25, cursor: cursor)
            queueItems += page.items
            queueNextCursor = page.nextCursor
            queueTotal = page.total
            queueState = .loaded
        } catch {
            queueState = .failed(Self.message(for: error))
        }
    }

    func approve(missionId: String, approvalId: String) async {
        actionInFlight = true
        actionError = nil
        defer { actionInFlight = false }
        do {
            detail = try await client.approveIntelligenceApproval(
                missionId: missionId, approvalId: approvalId
            )
            await refreshQueue()
            await refreshMissions()
        } catch {
            actionError = Self.message(for: error)
            await refreshQueue()
        }
    }

    func reject(missionId: String, approvalId: String) async {
        actionInFlight = true
        actionError = nil
        defer { actionInFlight = false }
        do {
            _ = try await client.rejectIntelligenceApproval(
                missionId: missionId, approvalId: approvalId
            )
            // Reject returns the bare mission; re-fetch for the full picture.
            detail = try await client.intelligenceMissionDetail(id: missionId)
            await refreshQueue()
            await refreshMissions()
        } catch {
            actionError = Self.message(for: error)
            await refreshQueue()
        }
    }

    // MARK: - Detail + Ledger

    func loadDetail(id: String) async {
        detailState = .loading
        ledger = []
        ledgerNextCursor = nil
        ledgerTotal = nil
        evidenceCount = nil
        do {
            detail = try await client.intelligenceMissionDetail(id: id)
            detailState = .loaded
            await refreshLedger()
            evidenceCount = try? await client.intelligenceMissionEvidence(id: id).count
        } catch {
            detailState = .failed(Self.message(for: error))
        }
    }

    func refreshLedger() async {
        guard let id = detail?.mission.id else { return }
        ledgerState = .loading
        do {
            let page = try await client.intelligenceMissionLedger(id: id, limit: 50, order: "desc")
            ledger = page.items
            ledgerNextCursor = page.nextCursor
            ledgerTotal = page.total
            ledgerState = .loaded
        } catch {
            ledgerState = .failed(Self.message(for: error))
        }
    }

    func loadMoreLedger() async {
        guard let id = detail?.mission.id,
              let cursor = ledgerNextCursor, ledgerState != .loading else { return }
        ledgerState = .loading
        do {
            let page = try await client.intelligenceMissionLedger(id: id, limit: 50, order: "desc", cursor: cursor)
            ledger += page.items
            ledgerNextCursor = page.nextCursor
            ledgerTotal = page.total
            ledgerState = .loaded
        } catch {
            ledgerState = .failed(Self.message(for: error))
        }
    }

    /// Silent re-fetch for the polling loop: updates detail + Ledger on
    /// success without flashing the loading state; failures leave the
    /// current data alone.
    func refreshDetailSilently(id: String) async {
        do {
            detail = try await client.intelligenceMissionDetail(id: id)
            await refreshLedger()
        } catch {
            // Polling never surfaces an error over good data.
        }
    }

    func retryExecution(proposalId: String) async {
        guard let id = detail?.mission.id else { return }
        actionInFlight = true
        actionError = nil
        defer { actionInFlight = false }
        do {
            _ = try await client.executeIntelligenceProposal(missionId: id, proposalId: proposalId)
            await loadDetail(id: id)
        } catch {
            actionError = Self.message(for: error)
        }
    }

    // MARK: - Errors

    static func isNotFound(_ error: Error) -> Bool {
        guard let apiError = error as? APIError else { return false }
        if case .rejected(let status, _) = apiError, status == 404 { return true }
        return false
    }

    static func message(for error: Error) -> String {
        (error as? APIError)?.userFacingMessage ?? error.localizedDescription
    }
}
