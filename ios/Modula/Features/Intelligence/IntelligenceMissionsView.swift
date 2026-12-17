import SwiftUI

/// Governed-intelligence home: the missions list and the cross-mission
/// approvals queue in one screen. Everything shown comes from the GAI-01
/// routes; when the server predates PR #220 the queue answers 404 and the
/// screen says so instead of showing an empty queue.

struct IntelligenceMissionsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    private enum Segment: String, CaseIterable {
        case missions
        case approvals

        var title: String {
            switch self {
            case .missions: "Missions"
            case .approvals: "Approvals"
            }
        }
    }

    @State private var path: [String] = []
    @State private var segment: Segment = .missions
    @State private var showCreate = false

    private var store: IntelligenceMissionsStore { app.governedMissions }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                ModulaSegmentedControl("Section", selection: $segment, options: Segment.allCases) { $0.title }
                .padding(.horizontal)
                .padding(.vertical, 8)

                if segment == .missions {
                    missionsList
                } else {
                    approvalsList
                }
            }
            .modulaCanvas()
            .navigationTitle("Missions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("intelligence.missions.close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreate = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("New mission")
                    .accessibilityIdentifier("intelligence.missions.create")
                }
            }
            .sheet(isPresented: $showCreate) {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                    IntelligenceMissionCreateSheet { mission in
                        showCreate = false
                        path.append(mission.id)
                    }
                    .environment(app)
                    }
                .modulaSheetStyle()
            }
            .navigationDestination(for: String.self) { missionId in
                IntelligenceMissionDetailView(missionId: missionId)
            }
            .task {
                await store.refreshMissions()
                await store.refreshQueue()
            }
            .accessibilityIdentifier("intelligence.missions")
        }
        // Detents/chrome come from the central ModulaSheet (shared-sheet step 3).
    }

    // MARK: - Missions list

    private var missionsList: some View {
        Group {
            if store.missionsUnavailable {
                IntelligenceUnavailableView(
                    title: "Missions aren't available yet",
                    message: "This server doesn't offer governed missions. It will appear after the server is updated."
                ) {
                    Task { await store.refreshMissions() }
                }
            } else {
                List {
                    filterRow
                    switch store.missionsState {
                    case .idle, .loading where store.missions.isEmpty:
                        ProgressView()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(Color.clear)
                    case .failed(let message):
                        IntelligenceErrorRow(message: message) {
                            Task { await store.refreshMissions() }
                        }
                    case .loaded, .loading, .idle:
                        if store.missions.isEmpty {
                            if let filter = store.missionsFilter {
                                // A remembered filter must never read as
                                // missing missions: name it, and clear it
                                // in one tap from the empty state too.
                                ContentUnavailableView {
                                    Label("No missions with this status", systemImage: "line.3.horizontal.decrease")
                                } description: {
                                    Text("Nothing matches the \(filter.displayName) filter.")
                                } actions: {
                                    Button("All statuses") { Task { await store.setMissionsFilter(nil) } }
                                        .buttonStyle(.borderless)
                                        .frame(minHeight: 44)
                                        .accessibilityIdentifier("intelligence.missions.filter.clearEmpty")
                                }
                                .listRowBackground(Color.clear)
                            } else {
                                ContentUnavailableView(
                                    "No missions yet",
                                    systemImage: "brain",
                                    description: Text("Create one to ask GAIA to run a governed task.")
                                )
                                .listRowBackground(Color.clear)
                            }
                        } else {
                            ForEach(store.missions) { mission in
                                NavigationLink(value: mission.id) {
                                    IntelligenceMissionRow(mission: mission)
                                }
                            }
                            if store.missionsNextCursor != nil {
                                loadMoreRow(action: { Task { await store.loadMoreMissions() } })
                            }
                            if let total = store.missionsTotal {
                                Text("\(total) mission\(total == 1 ? "" : "s")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .listRowBackground(Color.clear)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .modulaRefreshable { await store.refreshMissions() }
            }
        }
    }

    /// Always at the top of the list with its current value, remembered or
    /// not, and a visible one-tap All statuses reset while a filter is on.
    private var filterRow: some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack {
                Text("Status")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("All statuses") { Task { await store.setMissionsFilter(nil) } }
                    ForEach(IntelligenceMissionStatus.allCases.filter { $0 != .unknown }, id: \.self) { status in
                        Button(status.displayName) { Task { await store.setMissionsFilter(status) } }
                    }
                } label: {
                    Text(store.missionsFilter?.displayName ?? "All statuses")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("intelligence.missions.filter")
            }
            if store.missionsFilter != nil {
                Button("All statuses") { Task { await store.setMissionsFilter(nil) } }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("intelligence.missions.filter.clear")
            }
        }
        .listRowBackground(Color.clear)
    }

    // MARK: - Approvals queue

    private var approvalsList: some View {
        Group {
            if store.queueUnavailable {
                IntelligenceUnavailableView(
                    title: "Approvals queue isn't available yet",
                    message: "This server doesn't offer the cross-mission approvals queue. It will appear after the server is updated."
                ) {
                    Task { await store.refreshQueue() }
                }
            } else {
                List {
                    ModulaSegmentedControl("Queue", selection: Binding(
                        get: { store.queueTab },
                        set: { tab in Task { await store.setQueueTab(tab) } }
                    ), options: IntelligenceMissionsStore.QueueTab.allCases) { $0.title }
                    .listRowBackground(Color.clear)

                    if store.queueTab == .history {
                        historyStatusRow
                    }

                    switch store.queueState {
                    case .idle, .loading where store.queueItems.isEmpty:
                        ProgressView()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(Color.clear)
                    case .failed(let message):
                        IntelligenceErrorRow(message: message) {
                            Task { await store.refreshQueue() }
                        }
                    case .loaded, .loading, .idle:
                        if store.queueItems.isEmpty {
                            ContentUnavailableView(
                                store.queueTab == .pending ? "Nothing awaiting approval" : "No resolved approvals",
                                systemImage: "checkmark.seal",
                                description: Text(store.queueTab == .pending
                                    ? "When a mission needs your approval, it appears here."
                                    : "Approved, rejected and expired approvals appear here.")
                            )
                            .listRowBackground(Color.clear)
                        } else {
                            if let total = store.queueTotal, store.queueTab == .pending {
                                Text("\(total) awaiting approval")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .listRowBackground(Color.clear)
                            }
                            ForEach(store.queueItems) { item in
                                IntelligenceApprovalRow(item: item)
                            }
                            if store.queueNextCursor != nil {
                                loadMoreRow(action: { Task { await store.loadMoreQueue() } })
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .modulaRefreshable { await store.refreshQueue() }
            }
        }
    }

    private var historyStatusRow: some View {
        HStack {
            Text("Show")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Menu {
                ForEach(IntelligenceMissionsStore.queueHistoryStatuses, id: \.self) { status in
                    Button(status.capitalized) { Task { await store.setQueueHistoryStatus(status) } }
                }
            } label: {
                Text(store.queueHistoryStatus.capitalized)
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("intelligence.approvals.historyStatus")
        }
        .listRowBackground(Color.clear)
    }

    private func loadMoreRow(action: @escaping () -> Void) -> some View {
        Button("Load more", action: action)
            .frame(maxWidth: .infinity, alignment: .center)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("intelligence.loadMore")
    }
}

// MARK: - Rows

struct IntelligenceMissionRow: View {
    let mission: IntelligenceMission

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(mission.objective)
                .font(.body)
                .lineLimit(2)
            HStack(spacing: 8) {
                IntelligenceStatusPill(status: mission.status)
                if let createdAt = mission.createdAt {
                    Text(createdAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if mission.status == .awaitingApproval {
                    Text("Needs approval")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("intelligence.mission.row")
    }
}

struct IntelligenceApprovalRow: View {
    @Environment(AppEnvironment.self) private var app
    let item: IntelligenceApprovalQueueItem

    private var store: IntelligenceMissionsStore { app.governedMissions }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink(value: item.missionId) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.missionObjective)
                        .font(.body)
                        .lineLimit(2)
                    Text("\(item.proposalFamily) · \(item.proposalCapability)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let moduleId = item.proposalModuleId {
                        Text(moduleId)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        if let requestedAt = item.approval.requestedAt {
                            Text(requestedAt, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if item.approval.status == .pending,
                           let expiresAt = item.approval.expiresAt {
                            Text(IntelligenceTime.remainingText(until: expiresAt))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else {
                            Text(item.approval.status.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !item.approval.reason.isEmpty {
                        Text(item.approval.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .buttonStyle(.plain)

            if item.approval.status == .pending {
                HStack(spacing: 12) {
                    Button("Approve") {
                        Task { await store.approve(missionId: item.missionId, approvalId: item.approval.id) }
                    }
                    .buttonStyle(.modulaPrimary)
                    .disabled(store.actionInFlight)
                    Button("Reject") {
                        Task { await store.reject(missionId: item.missionId, approvalId: item.approval.id) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.actionInFlight)
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("intelligence.approval.row")
    }
}

struct IntelligenceStatusPill: View {
    let status: IntelligenceMissionStatus

    var body: some View {
        Text(status.displayName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint)
    }

    private var tint: Color {
        switch status {
        case .completed: .green
        case .failed, .blocked: .red
        case .awaitingApproval: .orange
        case .running, .planning, .awaitingVerification, .awaitingAuthorization: .blue
        case .cancelled: .gray
        case .draft: .gray
        case .unknown: .gray
        }
    }
}

struct IntelligenceErrorRow: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Try again", action: retry)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(Color.clear)
    }
}

struct IntelligenceUnavailableView: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("Try again", action: retry)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("intelligence.unavailable")
    }
}

// MARK: - Create sheet

struct IntelligenceMissionCreateSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let onCreated: (IntelligenceMission) -> Void

    @State private var objective = ""
    @State private var isCreating = false
    @State private var errorMessage: String?

    /// The one user-meaningful objective GAIA actually matches. Anything else
    /// runs as a generic record query — the sheet says so instead of
    /// presenting creation as free-form intelligence.
    static let supportedObjective = "Find my five most recently updated Vault Notes."

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Objective", text: $objective, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("intelligence.create.objective")
                    Text("\(objective.count) / 8000 characters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("What should GAIA do?")
                } footer: {
                    Text("GAIA matches a small set of supported objectives today. Anything else runs as a generic record query, and only record lookups and record creation can ever execute.")
                }

                Section("Supported objective") {
                    Button(Self.supportedObjective) {
                        objective = Self.supportedObjective
                    }
                    .accessibilityIdentifier("intelligence.create.suggestion")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("New mission")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create") {
                        Task { await create() }
                    }
                    .disabled(objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || objective.count > 8000 || isCreating)
                    .accessibilityIdentifier("intelligence.create.submit")
                }
            }
        }
    }

    private func create() async {
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        let trimmed = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mission = await app.governedMissions.createMission(objective: trimmed) {
            onCreated(mission)
        } else {
            errorMessage = app.governedMissions.actionError ?? "Could not create the mission. Try again."
        }
    }
}

enum IntelligenceTime {
    static func remainingText(until date: Date) -> String {
        let remaining = date.timeIntervalSinceNow
        guard remaining > 0 else { return "Expired" }
        let minutes = Int(remaining / 60)
        if minutes < 60 { return "\(minutes)m left" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h \(minutes % 60)m left" }
        return "\(hours / 24)d \(hours % 24)h left"
    }
}
