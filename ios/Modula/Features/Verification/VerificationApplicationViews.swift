import SwiftUI

// MARK: - Verification settings page (P19 application flow)
//
// Settings → Verification. Shows the live verification status from
// `GET /v1/me/verification`, the application form (type + optional
// statement, `POST /v1/me/verification/applications`), the application and
// appeal history, and appeals for declined or revoked decisions
// (`POST …/applications/:id/appeals`).
//
// Verification is free and decided on identity. It is never sold, never
// bundled with Premium, and no price or purchase action appears here.

// MARK: - Page

struct VerificationSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store: VerificationStore?
    @State private var selectedType: VerificationType = .person
    @State private var statement = ""
    @State private var appealStatement = ""
    @State private var appealingApplication: VerificationApplication?
    @State private var didSubmit = false
    @State private var statementFindPresented = false
    @State private var appealFindPresented = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Verification",
                subtitle: "Proof of who this identity is. Free, reviewed on identity, and never sold or bundled with Premium.",
                symbol: "checkmark.seal"
            )

            if let store {
                statusGroup(store: store)
                if let status = store.status, status.canApply {
                    applyGroup(store: store)
                }
                if let status = store.status, !status.applications.isEmpty {
                    applicationsGroup(store: store, status: status)
                }
                if let status = store.status, !status.appeals.isEmpty {
                    appealsGroup(status: status)
                }
                separationGroup()
            } else {
                ProgressView("Loading verification…")
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .accessibilityIdentifier("settings.verification.loading")
            }
        }
        .navigationTitle("Verification")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.verification")
        .task {
            if store == nil {
                let created = VerificationStore(client: app.client)
                store = created
                await created.load()
            }
        }
        .sheet(item: $appealingApplication) { application in
            Group {
                ModulaSheet(sizing: .form) {
                    appealSheet(store: store, application: application)
                }
            }
            .modulaSheetStyle()
        }
    }

    // MARK: Status

    @ViewBuilder
    private func statusGroup(store: VerificationStore) -> some View {
        SettingsGroup(title: "Your verification") {
            switch store.loadState {
            case .idle, .loading:
                ProgressView("Loading verification…")
                    .padding(.vertical, 8)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await store.load() }
                    }
                    .accessibilityIdentifier("settings.verification.retry")
                }
                .padding(.vertical, 4)
            case .loaded:
                if let status = store.status {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            if status.state == .verified, let type = status.type {
                                VerificationBadgeView(
                                    badge: VerificationBadge(
                                        isVerified: true,
                                        type: type,
                                        mark: VerificationBadge.mark(for: type),
                                        trustedVerifier: nil
                                    ),
                                    size: 22
                                )
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                SettingsStatusPill(
                                    text: status.state.title,
                                    symbol: status.state == .verified ? "checkmark.seal.fill" : "clock.fill",
                                    tint: status.state == .verified ? .green : app.appearance.liveAccent
                                )
                                Text(status.state.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let due = status.reverificationDueAt {
                            Text("Re-check due \(due.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        steps(state: status.state)
                        if let effective = status.effectiveAt, status.state == .verified {
                            Text("Verified since \(effective.formatted(date: .abbreviated, time: .omitted))\(status.verifiedVia == "trusted_verifier" ? " through a trusted verifier" : "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let verifier = status.trustedVerifier, verifier.showsScallop {
                            Label("Trusted verifier: \(verifier.name)", systemImage: "checkmark.seal")
                                .font(.caption.weight(.semibold))
                        }
                        if didSubmit {
                            Text("Application sent. We will let you know the outcome here.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// The whole journey in one stable row, derived from the server
    /// state — no invented review time and no step ticked early.
    private func steps(state: VerificationAccountState) -> some View {
        let done: Int = switch state {
        case .unverified, .denied, .revoked: 0
        case .pending: 1
        case .underReview, .accepted, .paused: 2
        case .verified: 3
        }
        let labels = ["Apply", "Review", "Decision"]
        return HStack(alignment: .center, spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                VStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(index <= done ? app.appearance.liveAccent.opacity(0.14) : Color.primary.opacity(0.05))
                            .frame(width: 30, height: 30)
                        Image(systemName: index < done ? "checkmark.circle.fill" : (index == done ? "circle.inset.filled" : "circle"))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(index <= done ? app.appearance.liveAccent : Color.secondary)
                    }
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(index <= done ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityValue(index < done ? "Done" : (index == done ? "Current" : "Not yet"))

                if index < labels.count - 1 {
                    Capsule()
                        .fill(index < done ? app.appearance.liveAccent : Color.primary.opacity(0.12))
                        .frame(height: 2.5)
                        .frame(maxWidth: 36)
                        .offset(y: -10)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("settings.verification.steps")
    }

    // MARK: Apply

    @ViewBuilder
    private func applyGroup(store: VerificationStore) -> some View {
        SettingsGroup(title: "Apply", subtitle: "1 · Choose what this identity is. 2 · Add anything that helps the reviewer. 3 · The decision appears here. Free, with no Premium route around review.") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(VerificationType.allCases, id: \.self) { type in
                    Button {
                        selectedType = type
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: selectedType == type ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedType == type ? app.appearance.liveAccent : Color.secondary)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(type.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(type.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(selectedType == type ? app.appearance.liveAccent.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(selectedType == type ? app.appearance.liveAccent : Color.primary.opacity(0.10),
                                          lineWidth: selectedType == type ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedType == type ? .isSelected : [])
                    .accessibilityIdentifier("settings.verification.type.\(type.rawValue)")
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("What should the reviewer know?")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        // X find 725: a visible way into the system find and
                        // replace for this one editor, not only Cmd-F.
                        Button {
                            statementFindPresented = true
                        } label: {
                            Label("Find", systemImage: "magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(statement.isEmpty)
                        .accessibilityIdentifier("settings.verification.statement.find")
                    }
                    TextEditor(text: $statement)
                        .findNavigator(isPresented: $statementFindPresented)
                        .frame(minHeight: 110)
                        .scrollContentBackground(.hidden)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                        )
                        .accessibilityLabel("Statement (optional)")
                        .accessibilityIdentifier("settings.verification.statement")
                    HStack {
                        Text("Optional — up to \(VerificationModels.statementLimit) characters.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text("\(statement.count)/\(VerificationModels.statementLimit)")
                            .font(.caption)
                            .foregroundStyle(statement.count > VerificationModels.statementLimit ? .red : .secondary)
                    }
                }

                if let error = store.submitError {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }

                Button {
                    Task {
                        didSubmit = false
                        let ok = await store.submitApplication(type: selectedType, statement: statement)
                        if ok {
                            didSubmit = true
                            statement = ""
                        }
                    }
                } label: {
                    HStack {
                        Spacer(minLength: 0)
                        if store.isSubmitting {
                            ProgressView()
                        } else {
                            Text("Submit application")
                                .font(.headline)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.modulaPrimary)
                .disabled(store.isSubmitting || !VerificationModels.isValidStatement(statement, required: false))
                .accessibilityIdentifier("settings.verification.submit")
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: History

    @ViewBuilder
    private func applicationsGroup(store: VerificationStore, status: VerificationStatusResponse) -> some View {
        SettingsGroup(title: "Applications") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(status.applications) { application in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(application.requestedType?.title ?? "Verification")
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Text(application.state.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        if let created = application.createdAt {
                            Text("Sent \(created.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let reason = application.reviewReason {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if application.canAppeal {
                            Button("Appeal this decision") {
                                appealStatement = ""
                                appealingApplication = application
                            }
                            .font(.subheadline)
                            .padding(.top, 4)
                            .accessibilityIdentifier("settings.verification.appeal.\(application.applicationId)")
                        }
                    }
                    .padding(.vertical, 8)
                    if application.id != status.applications.last?.id {
                        Divider()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func appealsGroup(status: VerificationStatusResponse) -> some View {
        SettingsGroup(title: "Appeals") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(status.appeals) { appeal in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Appeal")
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Text(appeal.state.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        if let created = appeal.createdAt {
                            Text("Sent \(created.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let reason = appeal.reviewReason {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                    if appeal.id != status.appeals.last?.id {
                        Divider()
                    }
                }
            }
        }
    }

    // MARK: Premium separation

    @ViewBuilder
    private func separationGroup() -> some View {
        SettingsGroup(title: "Verification and Premium") {
            VStack(alignment: .leading, spacing: 8) {
                Label("Different things, always", systemImage: "checkmark.seal")
                    .font(.subheadline.weight(.semibold))
                Text("Verification confirms identity. Premium is a membership being built separately — it never grants, speeds up or bundles verification, and a membership mark is not a verification badge.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.verification.separation")
        }
    }

    // MARK: Appeal sheet

    @ViewBuilder
    private func appealSheet(store: VerificationStore?, application: VerificationApplication) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Appeal the decision on your \(application.requestedType?.title ?? "verification") application.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Why should we look again?")
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Button {
                                appealFindPresented = true
                            } label: {
                                Label("Find", systemImage: "magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .disabled(appealStatement.isEmpty)
                            .accessibilityIdentifier("settings.verification.appeal.statement.find")
                        }
                        TextEditor(text: $appealStatement)
                            .findNavigator(isPresented: $appealFindPresented)
                            .frame(minHeight: 140)
                        .scrollContentBackground(.hidden)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                            )
                            .accessibilityLabel("Appeal statement")
                            .accessibilityIdentifier("settings.verification.appeal.statement")
                        HStack {
                            Text("Required — up to \(VerificationModels.statementLimit) characters.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text("\(appealStatement.count)/\(VerificationModels.statementLimit)")
                                .font(.caption)
                                .foregroundStyle(appealStatement.count > VerificationModels.statementLimit ? .red : .secondary)
                        }
                    }
                    if let error = store?.submitError {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                    Button {
                        Task {
                            guard let store else { return }
                            let ok = await store.submitAppeal(applicationId: application.applicationId, statement: appealStatement)
                            if ok { appealingApplication = nil }
                        }
                    } label: {
                        HStack {
                            Spacer(minLength: 0)
                            if store?.isSubmitting == true {
                                ProgressView()
                            } else {
                                Text("Send appeal")
                                    .font(.headline)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.modulaPrimary)
                    .disabled(store?.isSubmitting == true || !VerificationModels.isValidStatement(appealStatement, required: true))
                    .accessibilityIdentifier("settings.verification.appeal.submit")
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 18)
            }
            .modulaCanvas()
            .navigationTitle("Appeal decision")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { appealingApplication = nil }
                }
            }
        }
    }
}
