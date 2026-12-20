import SwiftUI

// MARK: - Goals surface (modula-goals DESIGN §7)
//
// Goals live near Moliboo World/home — the companion's home-domain
// data — not in a new tab. World presents this list as a sheet; the
// list, detail, create/edit and record-progress flows all render
// server DTOs only. No sample goals, no demo progress, no placeholder
// streaks: zero goals is the honest invitation (§7), and a failed
// load says so instead of pretending the account has none.
//
// Goal cards are the first real caller of the S3 stage pre-selection
// seam (DESIGN §6.3): tapping a card's World action hands a
// `MolibooStagePreSelection` to `MolibooModeStore` — via the
// `onRouteToWorld` closure the World host provides — and returns to
// World, where the visit starts in the suggested posture, visibly,
// with its reason line and a one-tap way back. The card never
// switches a mode itself.

struct GoalsListView: View {
    let client: GreenfieldClient
    /// The host's one goals store, when it has one: Home shares its
    /// account-scoped store with this sheet, so a record intent
    /// begun on the Home card and retried here (or the other way
    /// round) keeps the same idempotency key instead of minting a
    /// second store with a second key. Nil in a host without one,
    /// where this sheet keeps its own, as before.
    var sharedStore: GoalsStore?
    /// The resident, when the host has one: the empty state is
    /// warmed by this being's own figure, never a stand-in.
    var companion: MolibooGenesisCompanion?
    /// Routes back to World with this goal's mode suggestion (§6.3).
    /// The host (World) requests the pre-selection through the S3
    /// seam and dismisses this sheet; nil in other hosts, where the
    /// card action is simply absent.
    var onRouteToWorld: ((GoalDto) -> Void)?

    @State private var store: GoalsStore?
    @State private var filter: GoalListFilter = .active
    @State private var showCreate = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Your goals")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showCreate = true } label: {
                            Label("New goal", systemImage: "plus")
                        }
                        .accessibilityIdentifier("goals.create.open")
                    }
                }
        }
        .task {
            if store == nil { store = sharedStore ?? GoalsStore(client: client) }
            await store?.load(filter: filter)
        }
        .onChange(of: filter) { _, newFilter in
            Task { await store?.load(filter: newFilter) }
        }
        .sheet(isPresented: $showCreate) {
            Group {
                ModulaSheet(sizing: .form) {
                    if let store {
                        GoalFormView(store: store, existing: nil) { showCreate = false }
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(spacing: ModulaSpacing.sm) {
            ModulaSegmentedControl(
                segments: GoalListFilter.allCases.map { .init(id: $0, title: $0.title) },
                selection: $filter,
                accessibilityLabel: "Goal status",
                identifier: { "goals.filter.\($0.rawValue)" }
            )
            .padding(.horizontal, ModulaSpacing.md)

            if let store {
                if store.showsEmptyState(for: filter) {
                    emptyState
                } else if store.loadFailed(filter), store.goals(for: filter).isEmpty {
                    failedState(store: store)
                } else {
                    goalList(store: store)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, ModulaSpacing.sm)
    }

    /// The honest empty state (§7): an invitation, no fabricated
    /// content — and it only ever renders after a successful load
    /// returned zero goals (see `GoalsListPresentation`).
    private var emptyState: some View {
        VStack(spacing: ModulaSpacing.md) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(red:0.98,green:0.86,blue:0.66), Color(red:0.72,green:0.84,blue:0.68)], startPoint:.top, endPoint:.bottom))
                    .frame(width: 148, height: 148)
                Circle().fill(Color.white.opacity(0.55)).frame(width: 108, height: 108).offset(y: 20)
                if let dna = companion?.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 104)
                        .frame(width: 118, height: 118)
                } else {
                    Image(systemName: "target").font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(Color(red:0.35,green:0.45,blue:0.32))
                }
            }
            .accessibilityHidden(true)
            if let companion {
                Text("\(companion.displayName) will keep track with you")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(GoalsListPresentation.emptyMessage(for: filter))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if GoalsListPresentation.offersCreate(for: filter) {
                Button { showCreate = true } label: {
                    Label("Set a goal", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 22)
                        .frame(minHeight: 48)
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("goals.empty.create")
            }
        }
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goals.empty")
    }

    private func failedState(store: GoalsStore) -> some View {
        VStack(spacing: ModulaSpacing.sm) {
            Image(systemName: "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(store.loadErrorMessage ?? "Couldn't load your goals.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try again") { Task { await store.load(filter: filter) } }
                .font(.subheadline.weight(.semibold))
        }
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("goals.failed")
    }

    private func goalList(store: GoalsStore) -> some View {
        List {
            ForEach(store.goals(for: filter)) { goal in
                NavigationLink {
                    GoalDetailView(store: store, goalID: goal.id, onRouteToWorld: onRouteToWorld)
                } label: {
                    GoalCardView(goal: goal, onRouteToWorld: onRouteToWorld)
                }
                .accessibilityIdentifier("goals.row.\(goal.id)")
                .onAppear {
                    if goal.id == store.goals(for: filter).last?.id, store.hasMore(filter) {
                        Task { await store.loadMore(filter: filter) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .modulaRefreshable { await store.load(filter: filter) }
    }
}

// MARK: - Goal card

/// One goal rendered from its DTO only: honest progress (server
/// percent + current/target in the goal's unit), deadline copy
/// computed from `deadlineAt`, a plain-text streak when ≥ 2, and —
/// on completed goals — the real `completedAt`.
struct GoalCardView: View {
    let goal: GoalDto
    var onRouteToWorld: ((GoalDto) -> Void)?

    private var metadataLine: String {
        var parts = [GoalAmountText.progressLine(for: goal)]
        if goal.status == .completed, let completed = goal.completedDate {
            parts.append("Completed \(completed.formatted(date: .abbreviated, time: .omitted))")
        } else if let deadline = GoalDeadlineText.label(for: goal) {
            parts.append(deadline)
        }
        if goal.streakCurrentDays >= 2 {
            parts.append("\(goal.streakCurrentDays)-day streak")
        } else if let history = GoalHistoryText.label(for: goal) {
            parts.append(history)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: ModulaSpacing.xs) {
                if goal.status == .completed {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Text(goal.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 0)
                Text("\(goal.progressPercent)%")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: Double(min(max(goal.progressPercent, 0), 100)), total: 100)
            // One wrapping line, not a fixed row of captions: at
            // accessibility sizes the amount, deadline and streak used
            // to squeeze each other into truncation.
            Text(metadataLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let onRouteToWorld {
                let mode = GoalModeSuggestion.suggestedMode(for: goal)
                Button {
                    onRouteToWorld(goal)
                } label: {
                    Label("Open in World with \(mode.title)", systemImage: mode.symbol)
                        .font(.caption.weight(.semibold))
                }
                .accessibilityIdentifier("goals.card.world.\(goal.id)")
                .accessibilityHint("Opens World with \(mode.title) suggested — you make every switch")
            }
        }
        .padding(.vertical, ModulaSpacing.xxs)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Goal detail

struct GoalDetailView: View {
    let store: GoalsStore
    let goalID: String
    var onRouteToWorld: ((GoalDto) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var showRecordProgress = false
    @State private var showEdit = false
    @State private var showDeleteConfirm = false
    @State private var actionError: String?

    /// This goal only, from its detail or any loaded list — never the
    /// previously opened goal the store may still be holding.
    private var goal: GoalDto? { store.knownGoal(goalID) }

    var body: some View {
        Group {
            if let goal {
                detailBody(goal)
            } else if store.failedDetailID == goalID {
                // A failed load says so, with a way back and a retry —
                // it used to spin for ever over a goal that was not coming.
                VStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Couldn't load this goal. It may have been deleted on another device, or the connection dropped.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try again") { Task { await store.loadDetail(goalId: goalID) } }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("goals.detail.retry")
                }
                .padding(ModulaSpacing.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("goals.detail.failed")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(goal?.title ?? "Goal")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadDetail(goalId: goalID) }
        .sheet(isPresented: $showRecordProgress) {
            Group {
                ModulaSheet(sizing: .form) {
                    if let goal {
                        RecordProgressView(store: store, goal: goal) { showRecordProgress = false }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showEdit) {
            Group {
                ModulaSheet(sizing: .form) {
                    if let goal {
                        GoalFormView(store: store, existing: goal) { showEdit = false }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Delete this goal?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete goal", role: .destructive) {
                guard let goal else { return }
                Task {
                    do {
                        try await store.delete(goal: goal)
                        dismiss()
                    } catch {
                        actionError = "Couldn't delete this goal. It may have changed — reopen it and try again."
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the goal and its progress history from your lists. This can't be undone here.")
        }
    }

    private func detailBody(_ goal: GoalDto) -> some View {
        List {
            Section {
                GoalCardView(goal: goal, onRouteToWorld: onRouteToWorld)
                if goal.status == .completed, let completed = goal.completedDate {
                    LabeledContent("Completed",
                                   value: completed.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if goal.status == .active {
                Section {
                    Button {
                        store.beginProgressIntent()
                        showRecordProgress = true
                    } label: {
                        Label("Record progress", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("goals.detail.recordProgress")
                }
            }
            if let detail = store.detail(for: goalID), !detail.recentProgress.isEmpty {
                Section("Recent progress") {
                    ForEach(detail.recentProgress) { entry in
                        HStack {
                            Text(entry.amountDelta >= 0
                                 ? "+\(GoalAmountText.format(entry.amountDelta)) \(goal.unit)"
                                 : "\(GoalAmountText.format(entry.amountDelta)) \(goal.unit)")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                            if let note = entry.note, !note.isEmpty {
                                Text(note)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            if let date = entry.recordedDate {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if store.detail(for: goalID) == nil, store.failedDetailID == goalID {
                Section {
                    Text("Progress history couldn't be loaded. The goal above is the last copy on this phone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") { Task { await store.loadDetail(goalId: goalID) } }
                        .accessibilityIdentifier("goals.detail.historyRetry")
                }
            }
            Section {
                if goal.status != .archived {
                    Button("Edit title and deadline") { showEdit = true }
                    Button("Archive goal") {
                        Task {
                            do { try await store.archive(goal: goal) }
                            catch { actionError = "Couldn't archive this goal. It may have changed — reopen it and try again." }
                        }
                    }
                }
                Button("Delete goal", role: .destructive) { showDeleteConfirm = true }
            }
            if let actionError {
                Section {
                    Text(actionError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.plain)
    }
}

// MARK: - Create / edit (§7 — no percent field anywhere)

/// Create: title, target amount + unit, optional deadline. The
/// binary shortcut is presented honestly as target 1 × "times".
/// Edit: title and deadline ONLY, matching `UpdateGoalInput` —
/// target and unit are shown as fixed text with the §3.1 reason.
struct GoalFormView: View {
    let store: GoalsStore
    let existing: GoalDto?
    var onDone: () -> Void

    @State private var title: String
    @State private var targetText: String
    @State private var unit: String
    @State private var hasDeadline: Bool
    @State private var deadline: Date
    @State private var isSaving = false
    @State private var saveError: String?

    init(store: GoalsStore, existing: GoalDto?, onDone: @escaping () -> Void) {
        self.store = store
        self.existing = existing
        self.onDone = onDone
        _title = State(initialValue: existing?.title ?? "")
        _targetText = State(initialValue: existing.map { GoalAmountText.format($0.targetAmount) } ?? "")
        _unit = State(initialValue: existing?.unit ?? "times")
        _hasDeadline = State(initialValue: existing?.deadline != nil)
        _deadline = State(initialValue: existing?.deadline ?? Date())
    }

    private var isCreate: Bool { existing == nil }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var targetAmount: Double? {
        let value = Double(targetText.replacingOccurrences(of: ",", with: "."))
        guard let value, value > 0 else { return nil }
        return value
    }
    private var canSave: Bool {
        guard !trimmedTitle.isEmpty, !isSaving else { return false }
        if isCreate { return targetAmount != nil }
        return trimmedTitle != (existing?.title ?? "") || hasDeadline != (existing?.deadline != nil)
            || (hasDeadline && deadline != existing?.deadline)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Goal") {
                    TextField("Title", text: $title)
                        .modulaTextFieldStyle(.plain)
                        .accessibilityIdentifier("goals.form.title")
                    if isCreate {
                        HStack {
                            TextField("Target", text: $targetText)
                                .modulaTextFieldStyle(.plain)
                                .keyboardType(.decimalPad)
                                .accessibilityIdentifier("goals.form.target")
                            TextField("Unit", text: $unit)
                                .modulaTextFieldStyle(.plain)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("goals.form.unit")
                        }
                        Text("For a one-off goal — \"book the flights\" — use target 1, unit \"times\".")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let existing {
                        LabeledContent("Target",
                                       value: "\(GoalAmountText.format(existing.targetAmount)) \(existing.unit)")
                        Text("Target can't change — archive and start a new goal if the aim changes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Deadline") {
                    Toggle("Set a deadline", isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker("Deadline", selection: $deadline, displayedComponents: [.date])
                    }
                }
                if let saveError {
                    Section {
                        Text(saveError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(isCreate ? "New goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDone() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!canSave)
                        .accessibilityIdentifier("goals.form.save")
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if isCreate {
                guard let targetAmount else { return }
                _ = try await store.create(
                    title: trimmedTitle,
                    unit: unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : unit,
                    targetAmount: targetAmount,
                    deadline: hasDeadline ? deadline : nil)
            } else if let existing {
                _ = try await store.update(
                    goal: existing,
                    title: trimmedTitle,
                    deadline: hasDeadline ? deadline : nil,
                    clearDeadline: !hasDeadline && existing.deadline != nil)
            }
            onDone()
        } catch {
            saveError = isCreate
                ? "Couldn't create this goal. Your entries are kept here — try Save again."
                : "Couldn't save. The goal may have changed on another device — reopen it and try again."
        }
    }
}

// MARK: - Record progress (§3.1 — a delta, never an absolute, never a percent)

/// One progress entry: a signed amount delta (+ optional note). The
/// store's per-intent idempotency key is minted when this sheet opens
/// and reused across every retry of this intent, so a retried record
/// never double-counts. If the response shows the goal completed,
/// the detail simply reflects the server's fact — the celebration
/// itself is the S6 seam's moment (tracker step 4), not invented here.
/// Find 381 adds only the motion language's transfer dust, and only
/// here: after the server has confirmed completion and the completed
/// line already stands, the amount that finished the goal dissolves
/// from its field and reassembles on that line. An ordinary entry
/// still dismisses at once, with no dust and no delay.
struct RecordProgressView: View {
    let store: GoalsStore
    let goal: GoalDto
    var onDone: () -> Void

    @State private var amountText = ""
    @State private var isCorrection = false
    @State private var note = ""
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var completedGoal: GoalDto?
    /// One identity per server-confirmed completion (find 381); nil
    /// until a completion has actually landed.
    @State private var completedDustID: String?

    private var amount: Double? {
        let value = Double(amountText.replacingOccurrences(of: ",", with: "."))
        guard let value, value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Progress on \(goal.title)") {
                    HStack {
                        Text(isCorrection ? "−" : "+")
                            .font(.title3.weight(.semibold))
                            .frame(width: 24)
                        TextField("Amount", text: $amountText)
                            .modulaTextFieldStyle(.plain)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("goals.progress.amount")
                        Text(goal.unit)
                            .foregroundStyle(.secondary)
                    }
                    .modulaValueDustAnchor(.source)
                    Toggle("This is a correction", isOn: $isCorrection)
                    TextField("Note (optional)", text: $note)
                        .modulaTextFieldStyle(.plain)
                        .accessibilityIdentifier("goals.progress.note")
                    Text("So far: \(GoalAmountText.progressLine(for: goal)). Progress is added as an entry — it is never set to a total, and never entered as a percent.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let completedGoal {
                    Section {
                        Label("Goal completed — \(GoalAmountText.progressLine(for: completedGoal))",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.subheadline.weight(.semibold))
                            .modulaValueDustAnchor(.destination)
                    }
                }
                if let saveError {
                    Section {
                        Text(saveError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .modulaValueDust(trigger: completedDustID,
                             colours: [.green, Color.green.opacity(0.65), Color.mint.opacity(0.8)])
            .navigationTitle("Record progress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        store.abandonProgressIntent()
                        onDone()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if completedGoal != nil {
                        Button("Done") { onDone() }
                            .accessibilityIdentifier("goals.progress.done")
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(amount == nil || isSaving)
                            .accessibilityIdentifier("goals.progress.save")
                    }
                }
            }
        }
    }

    private func save() async {
        guard let amount else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let outcome = try await store.recordProgress(
                goal: goal,
                amountDelta: isCorrection ? -amount : amount,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note)
            if outcome.goal.status == .completed {
                // Real state first: the completed line stands before
                // any dust moves, and a correction -- which takes
                // progress away -- never dusts at all.
                completedGoal = outcome.goal
                if !isCorrection {
                    completedDustID = "goal-completed:\(outcome.goal.id):\(outcome.goal.completedAt ?? "")"
                }
            } else {
                onDone()
            }
        } catch {
            // The intent's idempotency key stays pending in the store:
            // tapping Save again replays THIS entry, never a duplicate.
            saveError = "Couldn't record that. Try Save again — the same entry is retried, never doubled."
        }
    }
}
