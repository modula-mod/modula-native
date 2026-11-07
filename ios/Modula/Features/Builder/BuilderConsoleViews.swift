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
            await pollWhileActive()
        }
        .refreshable {
            await store.refresh(route, signedIn: app.auth.isSignedIn)
        }
    }

    private var taskKey: String {
        "\(route.accessibilityIdentifier)-\(app.auth.isSignedIn)"
    }

    private func pollWhileActive() async {
        while !Task.isCancelled, store.job?.status?.isActive == true {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await store.refreshJob()
        }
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
            if let job = store.job { BuilderValidationSection(job: job, store: store) }
        case .signatureStatus:
            if let job = store.job { BuilderSignatureSection(job: job) }
        case .publicationReview:
            if let job = store.job { BuilderReviewSection(job: job, store: store) }
        case .buildLogs:
            if let job = store.job { BuilderLogsSection(job: job) }
        case .failedRelease:
            if let job = store.job { BuilderFailedReleaseSection(job: job, store: store) }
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
            "The publisher API did not authorize this account for this module. Founder or admin access is not a substitute for publisher ownership."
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
            if let jobId = module.latestJobId {
                Button("Release validation") {
                    app.navigation.open(.builder(.releaseValidation(moduleId: module.moduleId, jobId: jobId)))
                }
                Button("Signature status") {
                    app.navigation.open(.builder(.signatureStatus(moduleId: module.moduleId, jobId: jobId)))
                }
                Button("Publication review") {
                    app.navigation.open(.builder(.publicationReview(moduleId: module.moduleId, jobId: jobId)))
                }
                Button("Build logs") {
                    app.navigation.open(.builder(.buildLogs(moduleId: module.moduleId, jobId: jobId)))
                }
                if module.status == .failed || module.status == .validationFailed || module.status == .conflicted {
                    Button("Failed release details") {
                        app.navigation.open(.builder(.failedRelease(moduleId: module.moduleId, jobId: jobId)))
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
                    if let jobId = version.jobId {
                        Button("Open job") {
                            app.navigation.open(.builder(.publicationReview(moduleId: moduleId, jobId: jobId)))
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

    var body: some View {
        Section("Tagged GitHub releases") {
            Text("Connect a tagged GitHub release that already exists. Builder Console does not edit module source in the app.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if store.githubReleases.isEmpty {
                Text("The publisher API returned no tagged GitHub releases for this module.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("builder.create-release.empty")
            }
            ForEach(store.githubReleases) { release in
                Button {
                    Task { await submit(release) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(release.title ?? release.tag).font(.headline)
                        Text(release.tag).font(.caption).foregroundStyle(.secondary)
                        if let repository = release.repository {
                            Text(repository).font(.caption).foregroundStyle(.secondary)
                        }
                        if release.valid == false {
                            Text(release.invalidReason ?? "This tagged release cannot start a console job.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(store.session == .loading || release.valid == false)
                .accessibilityIdentifier("builder.create-release.tag.\(release.tag)")
            }
            Text("This starts an async release job. It does not publish a public registry release.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if let job = store.job {
            BuilderCandidatePreviewSection(job: job)
        }
    }

    private func submit(_ release: BuilderGitHubRelease) async {
        guard let repository = release.repository, !repository.isEmpty else {
            store.lastAction = "The publisher API did not include a repository for this tag."
            return
        }
        let created = await store.createJob(
            BuilderCreateJobRequest(moduleId: moduleId, sourceRepository: repository, releaseTag: release.tag)
        )
        if let created {
            app.navigation.open(nextRoute(for: created))
        }
    }

    private func nextRoute(for job: BuilderReleaseJob) -> AppRoute {
        switch job.status {
        case .validationFailed, .failed, .conflicted:
            return .builder(.failedRelease(moduleId: moduleId, jobId: job.jobId))
        case .created, .signatureMissing, .signatureInvalid, .validating:
            return .builder(.releaseValidation(moduleId: moduleId, jobId: job.jobId))
        default:
            return .builder(.publicationReview(moduleId: moduleId, jobId: job.jobId))
        }
    }
}

private struct BuilderHistorySection: View {
    let moduleId: String
    let events: [BuilderHistoryEvent]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Section {
            if events.isEmpty {
                Text("The publisher API returned no release jobs for this module.")
                    .foregroundStyle(.secondary)
            }
            ForEach(events) { event in
                Button {
                    if let jobId = event.jobId {
                        app.navigation.open(.builder(.publicationReview(moduleId: moduleId, jobId: jobId)))
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title).font(.headline)
                        if let detail = event.detail, !detail.isEmpty {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                        BuilderStatusLabel(status: event.status, raw: event.rawStatus)
                        if let timestamp = event.timestamp {
                            Text(timestamp).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(event.jobId == nil)
            }
        }
    }
}

private struct BuilderCandidatePreviewSection: View {
    let job: BuilderReleaseJob

    var body: some View {
        Section("Candidate preview") {
            BuilderJobIdentity(job: job)
            if let identity = job.identity {
                LabeledContent("Identity", value: identity)
            }
            if !job.permissions.isEmpty {
                LabeledContent("Permissions", value: job.permissions.joined(separator: ", "))
            }
            if let digest = job.packageDigest { LabeledContent("Package", value: digest) }
            if let digest = job.manifestDigest { LabeledContent("Manifest", value: digest) }
            if let digest = job.frontendDigest { LabeledContent("Frontend", value: digest) }
            if let commit = job.sourceCommit { LabeledContent("Commit", value: commit) }
            if let repository = job.sourceRepository { LabeledContent("Repository", value: repository) }
            if let tag = job.sourceTag { LabeledContent("Tag", value: tag) }
            if let summary = job.permissionDiffSummary {
                LabeledContent("Permission changes", value: summary)
            }
            if !job.addedPermissions.isEmpty {
                LabeledContent("Added permissions", value: job.addedPermissions.joined(separator: ", "))
            }
            if !job.removedPermissions.isEmpty {
                LabeledContent("Removed permissions", value: job.removedPermissions.joined(separator: ", "))
            }
            if let notes = job.reviewNotes {
                LabeledContent("Review", value: notes)
            }
        }
        .accessibilityIdentifier("builder.candidate-preview")
    }
}

private struct BuilderValidationSection: View {
    let job: BuilderReleaseJob
    @Bindable var store: BuilderStore

    var body: some View {
        Section("Status") {
            BuilderJobIdentity(job: job)
            BuilderStatusLabel(status: job.status, raw: job.rawStatus)
            if job.status == .validating {
                ProgressView("Validation in progress")
                    .accessibilityIdentifier("builder.validation.in-progress")
            }
            Button("Start validation") {
                Task { await store.validate() }
            }
            .disabled(!job.allowsValidation || store.session == .loading)
            .accessibilityIdentifier("builder.validation.start")
        }
        if !job.issues.isEmpty {
            Section("Actionable errors") {
                ForEach(job.issues) { issue in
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
        } else if job.status == .validationFailed {
            Section {
                Text("Validation failed, but the backend did not return specific errors.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct BuilderSignatureSection: View {
    let job: BuilderReleaseJob

    var body: some View {
        Section {
            BuilderJobIdentity(job: job)
            BuilderStatusLabel(status: job.status, raw: job.rawStatus)
            if let signature = job.signatureRawStatus {
                LabeledContent("Signature", value: signature)
            }
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var explanation: String {
        switch job.status {
        case .signatureMissing:
            "The backend reports this release has no signature yet. It cannot be published."
        case .signatureInvalid:
            "The backend reports the signature is invalid. It cannot be published until this is corrected."
        case .signatureVerified:
            "The backend verified this release’s publisher signature."
        case .none:
            "No signature status was returned."
        default:
            "Showing the job status exactly as the backend returned it."
        }
    }
}

private struct BuilderReviewSection: View {
    let job: BuilderReleaseJob
    @Bindable var store: BuilderStore
    @State private var confirmPublish = false
    @State private var permissionChangeAcknowledged = false

    var body: some View {
        BuilderCandidatePreviewSection(job: job)
        Section("Review") {
            BuilderStatusLabel(status: job.status, raw: job.rawStatus)
            if job.status == .publishing || job.status == .fetching {
                ProgressView(job.status == .publishing ? "Publishing" : "Fetching")
                    .accessibilityIdentifier(job.status == .publishing ? "builder.review.publishing" : "builder.review.fetching")
                Text("This job is queued for the publisher runner. That is not a published release.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if job.isPublished {
                Text("The backend reports this release as published.")
                    .accessibilityIdentifier("builder.review.published")
            } else if job.status?.blocksPublication == true {
                Text("This job cannot be published while the signature is missing or invalid, or while validation has failed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("builder.review.not-publishable")
            } else if job.isPublishable {
                Text("Publication happens only after you confirm, and only if the publisher API accepts it. This console will not mark a release published unless the backend returns that status.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("I acknowledge any material permission changes", isOn: $permissionChangeAcknowledged)
                    .accessibilityIdentifier("builder.review.acknowledge")
                Button("Publish this release", role: .destructive) {
                    confirmPublish = true
                }
                .disabled(store.session == .loading || (job.permissionReviewRequired != false && !permissionChangeAcknowledged))
                .accessibilityIdentifier("builder.review.publish")
            } else if job.allowsResume {
                Text("Resuming a cancelled job returns it to fetching or ready for review. It does not publish the release.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Resume job") {
                    Task { await store.resumeJob() }
                }
                .disabled(store.session == .loading)
                .accessibilityIdentifier("builder.review.resume")
            } else {
                Text("Publication is available only after independent validation succeeds and a verified publisher signature is present.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: job.permissionChangeAcknowledged) { _, acknowledged in
            if acknowledged != true {
                permissionChangeAcknowledged = false
            }
        }
        .confirmationDialog("Publish this release to the public registry?", isPresented: $confirmPublish, titleVisibility: .visible) {
            Button("Publish", role: .destructive) {
                Task { await store.publish(permissionChangeAcknowledged: permissionChangeAcknowledged) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This asks the publisher API to publish \(job.version ?? job.jobId). Only do this with founder approval.")
        }
    }
}

private struct BuilderLogsSection: View {
    let job: BuilderReleaseJob

    var body: some View {
        Section {
            BuilderJobIdentity(job: job)
            if job.logs.isEmpty {
                Text("The publisher API returned no build logs for this job.")
                    .foregroundStyle(.secondary)
            }
            ForEach(job.logs) { line in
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
    let job: BuilderReleaseJob
    @Bindable var store: BuilderStore

    var body: some View {
        Section("Failure") {
            BuilderJobIdentity(job: job)
            BuilderStatusLabel(status: job.status, raw: job.rawStatus)
        }
        if !job.issues.isEmpty {
            Section("Actionable errors") {
                ForEach(job.issues) { issue in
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
            .disabled(!job.allowsCancel || store.session == .loading)
            .accessibilityIdentifier("builder.failed.cancel")
            if job.allowsResume {
                Button("Resume job") {
                    Task { await store.resumeJob() }
                }
                .disabled(store.session == .loading || job.isPublished)
                .accessibilityIdentifier("builder.failed.resume")
                Text("Resuming returns this job to fetching or ready for review. It does not publish the release.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if job.status == .conflicted {
                Text("Another change conflicted with this job. Refresh and try again after the publisher API reports a non-conflicted status.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("builder.failed.conflicted")
            }
        }
    }
}

private struct BuilderJobIdentity: View {
    let job: BuilderReleaseJob

    var body: some View {
        if !job.moduleId.isEmpty {
            LabeledContent("Module", value: job.moduleId)
        }
        if let version = job.version {
            LabeledContent("Version", value: version)
        }
        LabeledContent("Job", value: job.jobId)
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
                .accessibilityIdentifier(status.isPublished ? "builder.status.published" : "builder.status.\(status.accessibilityToken)")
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
}
