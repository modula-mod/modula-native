import SwiftUI

/// Narrow projections for the review queue. Never retain the server envelope,
/// applicant account IDs, attachments or credentials in a project or a cache.
struct StudioReview: Identifiable, Equatable, Sendable {
    enum Decision: String, Sendable, CaseIterable {
        case start = "start_review", approve, deny, pause, reopen, resume, revoke

        var label: String {
            switch self {
            case .start: "Start review"
            case .approve: "Approve verification"
            case .deny: "Deny application"
            case .pause: "Pause verification"
            case .reopen: "Reopen review"
            case .resume: "Resume and grant verification"
            case .revoke: "Revoke verification"
            }
        }

        var target: VerificationAccountState {
            switch self {
            case .start, .reopen: .underReview
            case .approve, .resume: .verified
            case .deny: .denied
            case .pause: .paused
            case .revoke: .revoked
            }
        }

        var requiresReason: Bool { [.deny, .pause, .revoke].contains(self) }
    }

    static let path = "/v1/admin/verification/applications"
    static let filters: [VerificationAccountState] = [.pending, .underReview, .verified, .paused, .denied, .revoked]
    let id: String
    let handle: String
    let type: VerificationType
    let state: VerificationAccountState
    let revision: Int
    let own: Bool
    let updated: String
    var path: String { Self.path + "/" + id }

    init(_ value: JSONValue) throws {
        let key = value.studioText("applicationId")
        guard key.wholeMatch(of: /[A-Za-z0-9_-]{10,80}/) != nil,
              let name = value["handle"]?.string, !name.isEmpty,
              let kind = VerificationType(rawValue: value.studioText("type")),
              let phase = VerificationAccountState(rawValue: value.studioText("state")), Self.filters.contains(phase),
              case .number(let number) = value["revision"], let version = Int(exactly: number), version > 0,
              case .bool(let selfApplication) = value["selfApplication"],
              let stamp = value["updatedAt"]?.string, ModulaISODate.parse(stamp) != nil
        else { throw APIError.invalidResponse }
        id = key
        handle = name
        type = kind
        state = phase
        revision = version
        own = selfApplication
        updated = stamp
    }

    var decisions: [Decision] {
        switch state {
        case .pending: [.start, .deny]
        case .underReview: [.approve, .deny, .pause]
        case .verified: [.pause, .revoke]
        case .paused: [.resume, .reopen, .revoke]
        default: []
        }
    }

    struct Page {
        let items: [StudioReview]
        let next: String?

        init(_ value: JSONValue, state: VerificationAccountState?, visited: [String]) throws {
            guard let list = value["applications"]?.array, list.count <= 25 else { throw APIError.invalidResponse }
            let rows = try list.map(StudioReview.init)
            guard Set(rows.map(\.id)).count == rows.count,
                  rows.allSatisfy({ state == nil || state == $0.state }) else { throw APIError.invalidResponse }
            items = rows
            switch value["nextCursor"] {
            case .null: next = nil
            case .string(let cursor) where !rows.isEmpty && !visited.contains(cursor) &&
                cursor.wholeMatch(of: /[a-zA-Z0-9_-]{1,512}/) != nil: next = cursor
            default: throw APIError.invalidResponse
            }
        }
    }

    struct Detail {
        struct Event: Identifiable {
            let id: String
            let name: String
            let time: String
            let reason: String
        }

        let application: StudioReview
        let statement: String
        let previousReason: String
        let due: String
        let history: [Event]
        let canDecide: Bool

        init(_ value: JSONValue, selected: StudioReview) throws {
            guard let row = value["application"], try StudioReview(row) == selected,
                  let events = value["history"]?.array, let text = row["statement"],
                  text == .null || text.string != nil else { throw APIError.invalidResponse }
            application = selected
            statement = text.string ?? ""
            previousReason = row.studioText("reviewReason")
            due = row.studioText("reverificationDueAt")
            canDecide = row["documentCollection"]?["enabled"] == .bool(false)
            let mapped = try events.map { item -> Event in
                let identifier = item.studioText("eventId")
                let name = item.studioText("type")
                let time = item.studioText("createdAt")
                guard !identifier.isEmpty, !name.isEmpty, ModulaISODate.parse(time) != nil else { throw APIError.invalidResponse }
                return Event(id: identifier, name: name.replacingOccurrences(of: "_", with: " "),
                             time: time, reason: item.studioText("reason"))
            }
            guard Set(mapped.map(\.id)).count == mapped.count else { throw APIError.invalidResponse }
            history = mapped
        }

        func body(for action: Decision, reason: String, confirmOwn: Bool, dueAt: Date?, now: Date = Date()) throws -> [String: JSONValue] {
            let note = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard canDecide, application.decisions.contains(action), !application.own || confirmOwn,
                  note.utf16.count <= 1000, !action.requiresReason || !note.isEmpty else { throw StudioFailure.changed }
            var body: [String: JSONValue] = ["action": .string(action.rawValue), "expectedRevision": .number(Double(application.revision))]
            if !note.isEmpty { body["reason"] = .string(note) }
            if let dueAt {
                guard action.target == .verified, dueAt > now else { throw StudioFailure.changed }
                body["reverificationDueAt"] = .string(dueAt.ISO8601Format())
            }
            return body
        }

        func confirms(_ response: JSONValue, decision: Decision) -> Bool {
            guard let raw = response["application"], let changed = try? StudioReview(raw) else { return false }
            return changed.id == application.id && changed.handle == application.handle &&
                changed.type == application.type && changed.own == application.own &&
                changed.revision > application.revision && changed.state == decision.target
        }
    }
}

/// Only the designated reviewer may load this screen. The server rechecks the
/// session, immutable account and current handle for each queue, detail and write.
struct StudioVerificationView: View {
    private struct Confirmation: Identifiable {
        let id = UUID()
        let detail: StudioReview.Detail
        let decision: StudioReview.Decision
        let body: [String: JSONValue]
    }

    @Environment(\.scenePhase) private var phase
    @Environment(AppEnvironment.self) private var app
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var filter: VerificationAccountState? = .pending
    @State private var cursors: [String] = []
    @State private var page: StudioReview.Page?
    @State private var detail: StudioReview.Detail?
    @State private var selected: StudioReview.Decision?
    @State private var confirmation: Confirmation?
    @State private var code = ""
    @State private var reason = ""
    @State private var confirmOwn = false
    @State private var schedule = false
    @State private var due = Date.now.addingTimeInterval(86400)
    @State private var generation = UUID()
    @State private var authenticatedUntil: Date?
    @State private var notice = ""

    var body: some View {
        StudioPage(session: session, tool: .verification, action: action) {
            Section {
                Label("Statement review only", systemImage: "doc.text.magnifyingglass")
                Text("No documents are checked. A verification badge does not grant signing access.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !notice.isEmpty { Text(notice).accessibilityIdentifier("studio.review.notice") }
            }
            if let detail {
                application(detail)
            } else {
                queue
            }
        }
        .onChange(of: phase) { _, value in if value != .active { clear() } }
        .onChange(of: app.auth.account?.accountId) { _, _ in clear() }
        .onChange(of: app.auth.accountChangeInFlight) { _, changing in if changing { clear() } }
        .onDisappear { clear() }
        .confirmationDialog("Confirm identity review", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { item in
            Button(item.decision.label, role: item.decision.requiresReason ? .destructive : nil) {
                let stamp = generation
                Task { await submit(item, stamp: stamp) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            let row = item.detail.application
            Text("@\(row.handle) · \(row.type.title) · revision \(row.revision)\n\(item.decision.label)\n\(item.body["reason"]?.string ?? "")\n\(item.body["reverificationDueAt"]?.string ?? "")")
        }
    }

    @ViewBuilder private var queue: some View {
        Section("Applications") {
            Picker("Status", selection: $filter) {
                Text("All").tag(nil as VerificationAccountState?)
                ForEach(StudioReview.filters, id: \.self) { state in Text(state.title).tag(Optional(state)) }
            }
            .onChange(of: filter) { _, _ in clear() }
            Button(page == nil ? "Load applications" : "Refresh list") { load([]) }
                .accessibilityIdentifier("studio.review.load")
            if let page {
                if page.items.isEmpty { Text("No applications on this page.").foregroundStyle(.secondary) }
                ForEach(page.items) { row in
                    Button { open(row) } label: {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            Text("@\(row.handle)").font(.headline)
                            Text("\(row.type.title) · \(row.state.title)").foregroundStyle(.secondary)
                            if row.own { Label("Your own application", systemImage: "person.crop.circle") }
                        }
                    }
                }
                if !cursors.isEmpty { Button("Previous page") { load(Array(cursors.dropLast())) } }
                if let next = page.next { Button("Next page") { load(cursors + [next]) } }
            }
        }
    }

    @ViewBuilder private func application(_ view: StudioReview.Detail) -> some View {
        let row = view.application
        Section("@\(row.handle)") {
            Button("Back to queue") { load(cursors) }
            Text("\(row.type.title) · \(row.state.title) · revision \(row.revision)")
            if row.own { Label("This is your own application.", systemImage: "exclamationmark.triangle") }
            Text(verbatim: view.statement.isEmpty ? "No statement supplied." : view.statement)
            if !view.previousReason.isEmpty { Text(verbatim: view.previousReason) }
            if !view.due.isEmpty { Text("Re-verification due \(view.due)") }
        }
        Section("History") {
            if view.history.isEmpty { Text("No events recorded.") }
            ForEach(view.history) { event in
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text(verbatim: event.name.capitalized)
                    Text(event.time).font(.caption).foregroundStyle(.secondary)
                    if !event.reason.isEmpty { Text(verbatim: event.reason) }
                }
            }
        }
        if !view.canDecide {
            Section { Text("This application requires a different evidence review. Decisions are unavailable here.") }
        } else if !row.decisions.isEmpty {
            Section("Decision") {
                Picker("Action", selection: $selected) {
                    Text("Choose an action").tag(nil as StudioReview.Decision?)
                    ForEach(row.decisions, id: \.self) { option in Text(option.label).tag(Optional(option)) }
                }
                .onChange(of: selected) { _, _ in resetDecision() }
                if let choice = selected {
                    editor(view, choice: choice)
                }
            }
        }
    }

    @ViewBuilder private func editor(_ view: StudioReview.Detail, choice: StudioReview.Decision) -> some View {
        TextField(choice.requiresReason ? "Reason (required)" : "Reason (optional)", text: $reason, axis: .vertical)
            .lineLimit(2...6).autocorrectionDisabled()
        Text("\(reason.utf16.count)/1000 · Saved to the application history.").font(.caption)
        if choice.target == .verified {
            Text("This grants verification based on the statement alone.")
            Toggle("Schedule re-verification", isOn: $schedule)
            if schedule { DatePicker("Due", selection: $due, in: Date.now...) }
        }
        if view.application.own {
            Toggle("I am reviewing my own application. This is recorded in the audit history.", isOn: $confirmOwn)
        }
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if (authenticatedUntil ?? .distantPast) <= context.date {
                SecureField("Authenticator code", text: $code).textContentType(.oneTimeCode).keyboardType(.numberPad)
                Button("Confirm identity") { authenticate() }
                    .disabled(code.wholeMatch(of: /[0-9]{6}/) == nil)
            } else {
                let fields = try? view.body(for: choice, reason: reason, confirmOwn: confirmOwn, dueAt: schedule ? due : nil)
                Button("Review decision") {
                    guard let fields else { return }
                    confirmation = Confirmation(detail: view, decision: choice, body: fields)
                }
                .disabled(fields == nil)
                .accessibilityIdentifier("studio.review.confirm")
            }
        }
    }

    private func resetDecision() {
        confirmation = nil
        confirmOwn = false
        code = ""
        reason = ""
        schedule = false
        due = Date.now.addingTimeInterval(86400)
    }

    private func clear() {
        generation = UUID()
        authenticatedUntil = nil
        page = nil
        cursors = []
        detail = nil
        selected = nil
        notice = ""
        resetDecision()
        action = StudioAction()
    }

    private func current(_ stamp: UUID) async -> Bool {
        guard await session.client.isCurrent(session.binding) else { return false }
        return phase == .active && generation == stamp && !app.auth.accountChangeInFlight &&
            app.auth.account?.accountId == session.binding.accountID &&
            StudioTool.verification.visible(to: app.auth.account?.primaryHandle ?? "")
    }

    private func load(_ trail: [String]) {
        clear()
        let stamp = generation
        let state = filter
        let path = StudioReview.path + "?limit=25" + (state.map { "&state=" + $0.rawValue } ?? "") + StudioInput.cursor(trail.last)
        Task {
            await action.run {
                guard await current(stamp) else { return }
                let result = try await session.read(path)
                guard await current(stamp) else { return }
                page = try StudioReview.Page(result, state: state, visited: trail)
                cursors = trail
            }
        }
    }

    private func open(_ item: StudioReview) {
        let trail = cursors
        clear()
        let stamp = generation
        Task {
            await action.run {
                guard await current(stamp) else { return }
                let result = try await session.read(item.path)
                guard await current(stamp) else { return }
                detail = try StudioReview.Detail(result, selected: item)
                cursors = trail
            }
        }
    }

    private func authenticate() {
        let stamp = generation
        let value = code
        code = ""
        confirmOwn = false
        Task {
            await action.run("Identity confirmed. Review the decision separately.") {
                guard await current(stamp) else { return }
                let start = Date.now
                let result = try await session.client.totpStepUp(code: value, expectedAccount: session.binding)
                guard await current(stamp), result.stepUp, result.authenticationStrength == "strong" else {
                    throw StudioFailure.account
                }
                authenticatedUntil = start.addingTimeInterval(15 * 60)
            }
        }
    }

    private func submit(_ item: Confirmation, stamp: UUID) async {
        guard await current(stamp), !action.busy, item.detail.application == detail?.application,
              item.decision == selected, (authenticatedUntil ?? .distantPast) > Date.now,
              let fields = try? item.detail.body(for: item.decision, reason: reason,
                  confirmOwn: confirmOwn, dueAt: schedule ? due : nil), fields == item.body else { return }
        await action.run {
            // Invalidate the form before sending. Even a lost response requires
            // a new queue read, a fresh version and an explicit confirmation.
            detail = nil
            selected = nil
            resetDecision()
            authenticatedUntil = nil
            notice = "Check the latest application history before deciding again."
            let row = item.detail.application
            do {
                let result = try await session.client.submitVerificationReview(
                    applicationID: row.id, body: .object(fields), expectedAccount: session.binding)
                guard await current(stamp), item.detail.confirms(result, decision: item.decision) else { return }
                notice = "Decision recorded. Reload the queue for the latest status."
            } catch {
                guard await current(stamp) else { return }
                throw error
            }
        }
    }
}
