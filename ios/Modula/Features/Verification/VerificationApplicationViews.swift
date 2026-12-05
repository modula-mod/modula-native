import SwiftUI

// MARK: - Verification settings page (P19 application flow)
//
// Settings → Verification. Shows the live verification status from
// `GET /v1/me/verification`, the application form (type + optional
// statement, `POST /v1/me/verification/applications`), the application and
// appeal history, and appeals for declined or revoked decisions
// (`POST …/applications/:id/appeals`).
//
// Verification is free and decided on identity. The paid tier section is
// informational only — paid-tier billing depends on P2, so there is no
// payment, no price and no purchase action on this page.

// MARK: - Page

struct VerificationSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store: VerificationStore?
    @State private var selectedType: VerificationType = .person
    @State private var statement = ""
    @State private var appealStatement = ""
    @State private var appealingApplication: VerificationApplication?
    @State private var didSubmit = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Verification",
                subtitle: "Proof of identity for your account. Verification confirms who you are — it is never bought.",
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
                paidTierGroup()
            } else {
                ProgressView("Loading verification…")
                    .accessibilityIdentifier("settings.verification.loading")
            }
        }
        .accessibilityIdentifier("settings.verification")
        .task {
            if store == nil {
                let created = VerificationStore(client: app.client)
                store = created
                await created.load()
            }
        }
        .sheet(item: $appealingApplication) { application in
            appealSheet(store: store, application: application)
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
                                        verifiedBy: nil
                                    ),
                                    size: 22
                                )
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(status.state.title)
                                    .font(.headline)
                                Text(status.state.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let due = status.reverificationDueAt {
                            Text("Re-check due \(due.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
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

    // MARK: Apply

    @ViewBuilder
    private func applyGroup(store: VerificationStore) -> some View {
        SettingsGroup(title: "Apply for verification", subtitle: "Free. We review every application by hand.") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(VerificationType.allCases, id: \.self) { type in
                    Button {
                        selectedType = type
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: selectedType == type ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedType == type ? Color.accentColor : Color.secondary)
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
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.verification.type.\(type.rawValue)")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Tell us why this account should be verified")
                        .font(.subheadline.weight(.semibold))
                    TextEditor(text: $statement)
                        .frame(minHeight: 110)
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
                .buttonStyle(.borderedProminent)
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

    // MARK: Paid tier

    @ViewBuilder
    private func paidTierGroup() -> some View {
        SettingsGroup(title: "Paid verification") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Not available yet")
                    .font(.subheadline.weight(.semibold))
                Text(VerificationPaidTier.planned.note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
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
                        Text("Why should we look again?")
                            .font(.subheadline.weight(.semibold))
                        TextEditor(text: $appealStatement)
                            .frame(minHeight: 140)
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
                    .buttonStyle(.borderedProminent)
                    .disabled(store?.isSubmitting == true || !VerificationModels.isValidStatement(appealStatement, required: true))
                    .accessibilityIdentifier("settings.verification.appeal.submit")
                }
                .padding()
            }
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
