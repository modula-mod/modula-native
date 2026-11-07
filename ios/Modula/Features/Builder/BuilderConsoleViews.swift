import SwiftUI

struct BuilderConsoleView: View {
    let route: BuilderConsoleRoute
    @Environment(AppEnvironment.self) private var app
    @State private var store: BuilderStore?

    var body: some View {
        Group {
            if let store {
                BuilderConsoleBody(route: route, store: store)
            } else {
                ProgressView("Opening Builder Console")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.large)
        .modulaCanvas()
        .accessibilityIdentifier(route.accessibilityIdentifier)
        .onAppear {
            if store == nil {
                store = BuilderStore(client: GreenfieldBuilderClient(client: app.client))
            }
        }
    }
}

private struct BuilderConsoleBody: View {
    let route: BuilderConsoleRoute
    @Bindable var store: BuilderStore
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Form {
            switch store.session {
            case .idle, .loading:
                Section {
                    ProgressView("Loading publisher data")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("builder.loading")
                }
            case .unauthorized(let reason):
                BuilderUnauthorizedSection(reason: reason) {
                    app.navigation.requestAuthentication(returningTo: .builder(route))
                }
            case .unavailable(let message):
                BuilderMessageSection(
                    title: "Publisher API unavailable",
                    message: message,
                    identifier: "builder.unavailable"
                )
            case .failed(let message):
                BuilderMessageSection(title: "Couldn’t load this screen", message: message, identifier: "builder.failed-load")
            case .empty:
                BuilderEmptyModulesSection()
            case .ready:
                readyContent
            }
            if !store.lastAction.isEmpty {
                Section {
                    Text(store.lastAction)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("builder.last-action")
                }
            }
        }
        .task(id: taskKey) {
            await store.refresh(route, signedIn: app.auth.isSignedIn)
        }
        .refreshable {
            await store.refresh(route, signedIn: app.auth.isSignedIn)
        }
    }

    private var taskKey: String {
        "\(route.accessibilityIdentifier)-\(app.auth.isSignedIn)"
    }

    @ViewBuilder
    private var readyContent: some View {
        switch route {
        case .myModules:
            BuilderMyModulesSection(modules: store.modules, installedIDs: app.catalogue.installedIDs)
        case .moduleDetails:
            if let module = store.selectedModule {
                BuilderModuleDetailsSection(module: module, installed: app.catalogue.installedIDs.contains(module.moduleId))
            }
        case .versions(let moduleId):
            BuilderVersionsSection(moduleId: moduleId, versions: store.versions)
        case .createRelease(let moduleId):
            BuilderCreateReleaseSection(moduleId: moduleId, store: store)
        case .releaseHistory(let moduleId):
            BuilderHistorySection(moduleId: moduleId, events: store.history)
        case .releaseValidation:
            if let release = store.release { BuilderValidationSection(release: release) }
        case .signatureStatus:
            if let release = store.release { BuilderSignatureSection(release: release) }
        case .publicationReview:
            if let release = store.release { BuilderReviewSection(release: release, store: store) }
        case .buildLogs:
            if let release = store.release { BuilderLogsSection(release: release) }
        case .failedRelease:
            if let release = store.release { BuilderFailedReleaseSection(release: release, store: store) }
        }
    }
}

private struct BuilderUnauthorizedSection: View {
    let reason: BuilderAuthorization
    var signIn: () -> Void

    var body: some View {
        Section {
            Text(title)
                .font(.headline)
            Text(message)
                .foregroundStyle(.secondary)
            if reason == .signedOut {
                Button("Sign in", action: signIn)
                    .accessibilityIdentifier("builder.sign-in")
            }
        }
        .accessibilityIdentifier("builder.unauthorized")
    }

    private var title: String {
        switch reason {
        case .signedOut: "Sign in to open Builder Console"
        case .notAPublisher: "This account isn’t an authorized publisher"
        }
    }

    private var message: String {
        switch reason {
        case .signedOut:
            "Release management requires a signed-in publisher account. Local Developer Studio previews stay separate from public publication."
        case .notAPublisher:
            "The publisher API did not authorize this account. Owned modules and releases won’t appear until the backend says this account can publish."
        }
    }
}

private struct BuilderMessageSection: View {
    let title: String
    let message: String
    let identifier: String

    var body: some View {
        Section {
            Text(title).font(.headline)
            Text(message).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier(identifier)
    }
}

private struct BuilderEmptyModulesSection: View {
    var body: some View {
        Section {
            Text("No owned modules")
                .font(.headline)
            Text("The publisher API returned no modules for this account. A module such as Vault Notes appears here only when it is independently installed and the backend lists this account as an authorized publisher.")
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("builder.empty")
    }
}

private struct BuilderMyModulesSection: View {
    let modules: [BuilderModuleSummary]
    let installedIDs: Set<String>
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Section("Owned modules") {
            ForEach(modules) { module in
                Button {
                    app.navigation.open(.builder(.moduleDetails(module.moduleId)))
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(module.name).font(.headline)
                        Text(module.moduleId)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            if let version = module.latestVersion {
                                Text(version).font(.caption).foregroundStyle(.secondary)
                            }
                            BuilderStatusLabel(status: module.status, raw: module.rawStatus)
                            if installedIDs.contains(module.moduleId) {
                                Text("Installed on this device")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("builder.module-row.\(module.moduleId)")
            }
        }
        .accessibilityIdentifier("builder.modules")
    }
}

private struct BuilderModuleDetailsSection: View {
    let module: BuilderModuleSummary
    let installed: Bool
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Section("Module") {
            LabeledContent("Name", value: module.name)
            LabeledContent("ID", value: module.moduleId)
            if let version = module.latestVersion {
                LabeledContent("Latest version", value: version)
            }
            BuilderStatusLabel(status: module.status, raw: module.rawStatus)
            if let summary = module.summary, !summary.isEmpty {
                Text(summary).foregroundStyle(.secondary)
            }
            if installed {
                Text("Installed on this device")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        Section("Release management") {
            Button("Versions") { app.navigation.open(.builder(.versions(module.moduleId))) }
            Button("Create release") { app.navigation.open(.builder(.createRelease(module.moduleId))) }
            Button("Release history") { app.navigation.open(.builder(.releaseHistory(module.moduleId))) }
            if let releaseId = module.latestReleaseId {
                Button("Release validation") {
                    app.navigation.open(.builder(.releaseValidation(moduleId: module.moduleId, releaseId: releaseId)))
                }
                Button("Signature status") {
                    app.navigation.open(.builder(.signatureStatus(moduleId: module.moduleId, releaseId: releaseId)))
                }
                Button("Publication review") {
                    app.navigation.open(.builder(.publicationReview(moduleId: module.moduleId, releaseId: releaseId)))
                }
                Button("Build logs") {
                    app.navigation.open(.builder(.buildLogs(moduleId: module.moduleId, releaseId: releaseId)))
                }
                if module.status == .failed || module.status == .validationFailed {
                    Button("Failed release details") {
                        app.navigation.open(.builder(.failedRelease(moduleId: module.moduleId, releaseId: releaseId)))
                    }
                }
            }
        }
    }
}

private struct BuilderVersionsSection: View {
    let moduleId: String
    let versions: [BuilderVersion]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Section {
            if versions.isEmpty {
                Text("The publisher API returned no versions for this module.")
                    .foregroundStyle(.secondary)
            }
            ForEach(versions) { version in
                VStack(alignment: .leading, spacing: 4) {
                    Text(version.version).font(.headline)
                    BuilderStatusLabel(status: version.status, raw: version.rawStatus)
                    if let tag = version.sourceTag {
                        Text("GitHub tag \(tag)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let repository = version.sourceRepository {
                        Text(repository)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let releaseId = version.releaseId {
                        Button("Open release") {
                            app.navigation.open(.builder(.publicationReview(moduleId: moduleId, releaseId: releaseId)))
                        }
                    }
                }
            }
        }
    }
}

private struct BuilderCreateReleaseSection: View {
    let moduleId: String
    @Bindable var store: BuilderStore
    @Environment(AppEnvironment.self) private var app
    @State private var repository = ""
    @State private var tag = ""
    @State private var notes = ""

    var body: some View {
        Section("Existing GitHub release") {
            Text("Connect a tagged GitHub release that already exists. Builder Console does not edit module source in the app.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Repository (owner/name)", text: $repository)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("builder.create-release.repository")
            TextField("Tag", text: $tag)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("builder.create-release.tag")
            TextField("Notes", text: $notes, axis: .vertical)
                .accessibilityIdentifier("builder.create-release.notes")
            Button("Submit for validation") {
                Task {
                    let created = await store.createRelease(
                        BuilderCreateReleaseRequest(
                            moduleId: moduleId,
                            repository: repository.trimmingCharacters(in: .whitespacesAndNewlines),
                            tag: tag.trimmingCharacters(in: .whitespacesAndNewlines),
                            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                    )
                    if let created {
                        app.navigation.open(.builder(.releaseValidation(moduleId: moduleId, releaseId: created.releaseId)))
                    }
                }
            }
            .disabled(!canSubmit)
            .accessibilityIdentifier("builder.create-release.submit")
            Text("This starts validation. It does not publish a public registry release.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var canSubmit: Bool {
        !repository.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && store.session != .loading
    }
}

private struct BuilderHistorySection: View {
    let moduleId: String
    let events: [BuilderHistoryEvent]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Section {
            if events.isEmpty {
                Text("The publisher API returned no release history.")
                    .foregroundStyle(.secondary)
            }
            ForEach(events) { event in
                Button {
                    if let releaseId = event.releaseId {
                        app.navigation.open(.builder(.publicationReview(moduleId: moduleId, releaseId: releaseId)))
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title).font(.headline)
                        if let detail = event.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        BuilderStatusLabel(status: event.status, raw: event.rawStatus)
                        if let timestamp = event.timestamp {
                            Text(timestamp).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(event.releaseId == nil)
            }
        }
    }
}

private struct BuilderValidationSection: View {
    let release: BuilderReleaseDetail

    var body: some View {
        Section("Status") {
            BuilderReleaseIdentity(release: release)
            BuilderStatusLabel(status: release.status, raw: release.rawStatus)
            if release.status == .validating {
                ProgressView("Validation in progress")
                    .accessibilityIdentifier("builder.validation.in-progress")
            }
        }
        if !release.issues.isEmpty {
            Section("Actionable errors") {
                ForEach(release.issues) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.message)
                        HStack {
                            if let code = issue.code { Text(code).font(.caption).foregroundStyle(.secondary) }
                            if let path = issue.path { Text(path).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .accessibilityIdentifier("builder.validation.errors")
        } else if release.status == .validationFailed {
            Section {
                Text("Validation failed, but the backend did not return specific errors.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct BuilderSignatureSection: View {
    let release: BuilderReleaseDetail

    var body: some View {
        Section {
            BuilderReleaseIdentity(release: release)
            BuilderStatusLabel(status: release.signatureStatus, raw: release.signatureRawStatus)
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var explanation: String {
        switch release.signatureStatus {
        case .signatureMissing:
            "The backend reports this release has no signature yet."
        case .signatureInvalid:
            "The backend reports the signature is invalid. A public publication should not proceed until this is corrected."
        case .signatureVerified:
            "The backend verified this release’s signature."
        case .none:
            "No signature status was returned."
        default:
            "Showing the signature status exactly as the backend returned it."
        }
    }
}

private struct BuilderReviewSection: View {
    let release: BuilderReleaseDetail
    @Bindable var store: BuilderStore
    @State private var confirmPublish = false

    var body: some View {
        Section("Candidate") {
            BuilderReleaseIdentity(release: release)
            BuilderStatusLabel(status: release.status, raw: release.rawStatus)
            if let repository = release.sourceRepository {
                LabeledContent("Repository", value: repository)
            }
            if let tag = release.sourceTag {
                LabeledContent("Tag", value: tag)
            }
            if let notes = release.reviewNotes, !notes.isEmpty {
                Text(notes)
            }
        }
        Section("Review") {
            if release.isPublished {
                Text("The backend reports this release as published.")
                    .accessibilityIdentifier("builder.review.published")
            } else {
                Text("Publication happens only after you confirm, and only if the publisher API accepts it. This console will not mark a release published unless the backend returns that status.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Submit for review") {
                Task { await store.submitForReview(releaseId: release.releaseId) }
            }
            .disabled(release.isPublished || store.session == .loading)
            .accessibilityIdentifier("builder.review.submit")
            Button("Publish this release", role: .destructive) {
                confirmPublish = true
            }
            .disabled(release.isPublished || store.session == .loading)
            .accessibilityIdentifier("builder.review.publish")
        }
        .confirmationDialog("Publish this release to the public registry?", isPresented: $confirmPublish, titleVisibility: .visible) {
            Button("Publish", role: .destructive) {
                Task { await store.publish(releaseId: release.releaseId) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This asks the publisher API to publish \(release.version ?? release.releaseId). Only do this with founder approval.")
        }
    }
}

private struct BuilderLogsSection: View {
    let release: BuilderReleaseDetail

    var body: some View {
        Section {
            BuilderReleaseIdentity(release: release)
            if release.logs.isEmpty {
                Text("The publisher API returned no build logs for this release.")
                    .foregroundStyle(.secondary)
            }
            ForEach(release.logs) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.message).font(.footnote.monospaced())
                    HStack {
                        if let level = line.level { Text(level).font(.caption2).foregroundStyle(.secondary) }
                        if let timestamp = line.timestamp { Text(timestamp).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }
}

private struct BuilderFailedReleaseSection: View {
    let release: BuilderReleaseDetail
    @Bindable var store: BuilderStore

    var body: some View {
        Section("Failure") {
            BuilderReleaseIdentity(release: release)
            BuilderStatusLabel(status: release.status, raw: release.rawStatus)
            if let job = release.jobRawStatus {
                LabeledContent("Job", value: job)
            }
        }
        if !release.issues.isEmpty {
            Section("Actionable errors") {
                ForEach(release.issues) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.message)
                        if let code = issue.code { Text(code).font(.caption).foregroundStyle(.secondary) }
                        if let path = issue.path { Text(path).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        Section("Job") {
            Button("Cancel job") {
                Task { await store.cancelJob() }
            }
            .disabled(!release.canCancelJob || release.jobId == nil || store.session == .loading)
            .accessibilityIdentifier("builder.failed.cancel")
            Button("Resume job") {
                Task { await store.resumeJob() }
            }
            .disabled(!release.canResumeJob || release.jobId == nil || store.session == .loading)
            .accessibilityIdentifier("builder.failed.resume")
            if release.jobId == nil {
                Text("The backend did not return a job that can be cancelled or resumed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct BuilderReleaseIdentity: View {
    let release: BuilderReleaseDetail

    var body: some View {
        if !release.moduleId.isEmpty {
            LabeledContent("Module", value: release.moduleId)
        }
        if let version = release.version {
            LabeledContent("Version", value: version)
        }
        LabeledContent("Release", value: release.releaseId)
    }
}

private struct BuilderStatusLabel: View {
    let status: BuilderStatusKind?
    let raw: String?

    var body: some View {
        if let status {
            Text(status.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(status.isPublished ? Color.accentColor : .primary)
                .accessibilityIdentifier(status.isPublished ? "builder.status.published" : "builder.status.\(identifier(for: status))")
        } else if let raw, !raw.isEmpty {
            Text(raw)
                .font(.subheadline)
                .accessibilityIdentifier("builder.status.raw")
        } else {
            Text("No status returned")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("builder.status.missing")
        }
    }

    private func identifier(for status: BuilderStatusKind) -> String {
        switch status {
        case .validating: "validating"
        case .validationFailed: "validation-failed"
        case .signatureMissing: "signature-missing"
        case .signatureInvalid: "signature-invalid"
        case .signatureVerified: "signature-verified"
        case .publicationReview: "review"
        case .published: "published"
        case .cancelled: "cancelled"
        case .resumed: "resumed"
        case .failed: "failed"
        case .unknown: "unknown"
        }
    }
}
