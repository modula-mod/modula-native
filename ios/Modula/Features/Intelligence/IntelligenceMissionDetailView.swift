import SwiftUI

/// One governed mission, in pipeline order: plan → proposal → AKI
/// verification → Governor authorisation → approval → execution → artifacts,
/// then the Ledger. Sections stay hidden when the server returns nothing for
/// them (except the Ledger and the evidence note, which say so explicitly).
/// While the status is transient the view polls detail + Ledger every 10s.

struct IntelligenceMissionDetailView: View {
    @Environment(AppEnvironment.self) private var app

    let missionId: String

    private var store: IntelligenceMissionsStore { app.governedMissions }

    var body: some View {
        Group {
            switch store.detailState {
            case .idle, .loading where store.detail == nil:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                IntelligenceErrorRow(message: message) {
                    Task { await store.loadDetail(id: missionId) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded, .loading, .idle:
                if let detail = store.detail {
                    detailContent(detail)
                } else {
                    ContentUnavailableView(
                        "Mission not found",
                        systemImage: "questionmark.circle",
                        description: Text("This mission is no longer available.")
                    )
                }
            }
        }
        .modulaCanvas()
        .navigationTitle("Mission")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail = store.detail, !detail.mission.status.isTerminal {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") {
                        Task { await store.cancelMission(id: missionId) }
                    }
                    .disabled(store.actionInFlight)
                }
            }
        }
        .task {
            await store.loadDetail(id: missionId)
        }
        .task(id: store.detail?.mission.id) {
            guard store.isDetailTransient else { return }
            while !Task.isCancelled && store.isDetailTransient {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, store.isDetailTransient else { return }
                await store.refreshDetailSilently(id: missionId)
            }
        }
        .accessibilityIdentifier("intelligence.mission.detail")
    }

    // MARK: - Content

    @ViewBuilder
    private func detailContent(_ detail: IntelligenceMissionDetail) -> some View {
        List {
            headerSection(detail.mission)

            if detail.mission.status == .draft {
                Section {
                    Button("Start mission") {
                        Task { await store.startMission(id: missionId) }
                    }
                    .disabled(store.actionInFlight)
                    Text("Starting runs the full pipeline: plan, AKI verification, Governor authorisation, then execution. Anything that needs approval waits for you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            planSection(detail)
            proposalSection(detail)
            akiSection(detail)
            governorSection(detail)
            approvalsSection(detail)
            executionSection(detail)
            artifactsSection(detail)
            evidenceSection
            ledgerSection
        }
        .listStyle(.insetGrouped)
        .modulaRefreshable { await store.loadDetail(id: missionId) }
    }

    private func headerSection(_ mission: IntelligenceMission) -> some View {
        Section {
            Text(mission.objective)
                .font(.headline)
            HStack(spacing: 8) {
                IntelligenceStatusPill(status: mission.status)
                Spacer()
                if let createdAt = mission.createdAt {
                    Text(createdAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let updatedAt = mission.updatedAt {
                LabeledContent("Updated", value: updatedAt, format: .dateTime)
                    .font(.caption)
            }
            if let completedAt = mission.completedAt {
                LabeledContent("Completed", value: completedAt, format: .dateTime)
                    .font(.caption)
            }
        }
    }

    // MARK: - Pipeline sections

    @ViewBuilder
    private func planSection(_ detail: IntelligenceMissionDetail) -> some View {
        if !detail.plans.isEmpty || !detail.steps.isEmpty {
            Section("Plan") {
                ForEach(detail.plans.indices, id: \.self) { index in
                    let plan = detail.plans[index]
                    if let summary = plan["summary"]?.string {
                        Text(summary)
                            .font(.subheadline)
                    }
                }
                ForEach(detail.steps.indices, id: \.self) { index in
                    let step = detail.steps[index]
                    VStack(alignment: .leading, spacing: 2) {
                        if let summary = step["summary"]?.string {
                            Text(summary)
                                .font(.subheadline)
                        }
                        HStack(spacing: 8) {
                            if let status = step["status"]?.string {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let capability = step["capability"]?.string {
                                Text(capability)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func proposalSection(_ detail: IntelligenceMissionDetail) -> some View {
        if let proposal = detail.firstProposal {
            Section("Proposal") {
                LabeledContent("Family", value: proposal.family)
                LabeledContent("Capability", value: proposal.capability)
                if let moduleId = proposal.moduleId {
                    LabeledContent("Module", value: moduleId)
                }
                if let actionId = proposal.actionId {
                    LabeledContent("Action", value: actionId)
                }
                if let summary = proposal.inputSummary {
                    LabeledContent("Input", value: summary)
                }
                if let execution = detail.firstExecution, execution.status == "failed" {
                    Button("Retry execution") {
                        Task { await store.retryExecution(proposalId: proposal.id) }
                    }
                    .disabled(store.actionInFlight)
                    Text("Retrying replays the same proposal; a completed proposal replays idempotently.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func akiSection(_ detail: IntelligenceMissionDetail) -> some View {
        if let decision = detail.firstAkiDecision {
            Section("AKI verification") {
                LabeledContent("Verdict", value: decision.verdict)
                LabeledContent("Risk", value: decision.risk)
                LabeledContent("Reversibility", value: decision.reversibility)
                if let confidence = decision.confidence {
                    LabeledContent("Confidence", value: confidence, format: .percent)
                }
                LabeledContent("Evidence", value: decision.evidenceState)
                if !decision.conditions.isEmpty {
                    Text("Conditions")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(decision.conditions, id: \.self) { condition in
                        Text(condition).font(.subheadline)
                    }
                }
                if !decision.conflicts.isEmpty {
                    Text("Conflicts")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(decision.conflicts, id: \.self) { conflict in
                        Text(conflict).font(.subheadline)
                    }
                }
                if !decision.checks.isEmpty {
                    Text("Checks")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(decision.checks) { check in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(check.source).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(check.status).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(check.reasonCode)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let detailText = check.detail {
                                Text(detailText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if decision.evidenceState == "NO_EVIDENCE" {
                    Text("No evidence recorded for this decision.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func governorSection(_ detail: IntelligenceMissionDetail) -> some View {
        if let decision = detail.firstGovernorDecision {
            Section("Governor authorisation") {
                LabeledContent("Authorisation", value: decision.authorization)
                if !decision.allowedCapabilities.isEmpty {
                    Text("Allowed capabilities")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(decision.allowedCapabilities, id: \.self) { capability in
                        Text(capability).font(.subheadline)
                    }
                }
                if !decision.constraints.isEmpty {
                    Text("Constraints")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(decision.constraints, id: \.self) { constraint in
                        Text(constraint).font(.subheadline)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func approvalsSection(_ detail: IntelligenceMissionDetail) -> some View {
        if !detail.approvals.isEmpty {
            Section("Approvals") {
                ForEach(detail.approvals) { approval in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(approval.status.displayName)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if approval.status == .pending,
                               let expiresAt = approval.expiresAt {
                                Text(IntelligenceTime.remainingText(until: expiresAt))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        if !approval.reason.isEmpty {
                            Text(approval.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if approval.status == .pending {
                            HStack(spacing: 12) {
                                Button("Approve") {
                                    Task { await store.approve(missionId: missionId, approvalId: approval.id) }
                                }
                                .buttonStyle(.modulaPrimary)
                                .disabled(store.actionInFlight)
                                Button("Reject") {
                                    Task { await store.reject(missionId: missionId, approvalId: approval.id) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(store.actionInFlight)
                            }
                            .padding(.top, 2)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func executionSection(_ detail: IntelligenceMissionDetail) -> some View {
        if let execution = detail.firstExecution {
            Section("Execution") {
                LabeledContent("Status", value: execution.status)
                if let errorCode = execution.errorCode {
                    LabeledContent("Error", value: errorCode)
                }
                if let result = execution.result {
                    LabeledContent("Result", value: IntelligenceJSON.summary(result))
                }
            }
        }
    }

    @ViewBuilder
    private func artifactsSection(_ detail: IntelligenceMissionDetail) -> some View {
        if !detail.artifacts.isEmpty {
            Section("Artifacts") {
                ForEach(detail.artifacts) { artifact in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artifact.kind).font(.subheadline.weight(.medium))
                        Text(artifact.mediaType)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let uri = artifact.uri {
                            Text(uri)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private var evidenceSection: some View {
        Section("Evidence") {
            if let count = store.evidenceCount, count > 0 {
                Text("\(count) evidence reference\(count == 1 ? "" : "s") recorded.")
                    .font(.subheadline)
            } else {
                Text("No evidence recorded for this mission.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Ledger

    private var ledgerSection: some View {
        Section("Ledger") {
            switch store.ledgerState {
            case .idle, .loading where store.ledger.isEmpty:
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
            case .failed(let message):
                IntelligenceErrorRow(message: message) {
                    Task { await store.refreshLedger() }
                }
            case .loaded, .loading, .idle:
                if store.ledger.isEmpty {
                    Text("No Ledger events yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    if let total = store.ledgerTotal {
                        Text("\(total) event\(total == 1 ? "" : "s"), newest first")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.ledger) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(event.type)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                if let timestamp = event.timestamp {
                                    Text(timestamp, style: .time)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            HStack(spacing: 8) {
                                Text(event.actorType)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let actorId = event.actorId {
                                    Text(actorId)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if let correlationId = event.correlationId {
                                    Text(correlationId)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    if store.ledgerNextCursor != nil {
                        Button("Load more") {
                            Task { await store.loadMoreLedger() }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .accessibilityIdentifier("intelligence.ledger.loadMore")
                    }
                }
            }
        }
    }
}
