import SwiftUI

/// Keep local editing separate from online activity. Joining the programme
/// must also be reachable before the account has an active membership.
struct BuilderSigningSection: View {
    let session: BuilderSession

    var body: some View {
        Section("Publishing") {
            NavigationLink {
                BuilderWorkspaceView(session: session)
            } label: {
                Label("Sign and publish", systemImage: "signature")
            }
            .accessibilityIdentifier("developer.signing")
            StudioLink(session: session, tool: .publishing)
            StudioLink(session: session, tool: .codes, title: "Test access and activation codes")
            NavigationLink {
                StudioProgrammeView(session: session)
            } label: {
                Label("Builder Programme", systemImage: StudioTool.programme.icon)
            }
            .accessibilityIdentifier("developer.programme")
            NavigationLink { StudioPackagesView(session: session) } label: {
                Label("Check a package", systemImage: StudioTool.packages.icon)
            }
            .accessibilityIdentifier("developer.packages")
            NavigationLink { StudioGitHubView(session: session) } label: {
                Label("GitHub repositories", systemImage: "point.3.connected.trianglepath.dotted")
            }
            .accessibilityIdentifier("developer.github")
            NavigationLink { StudioGuideView(session: session) } label: {
                Label(StudioTool.guide.label, systemImage: StudioTool.guide.icon)
            }
            .accessibilityIdentifier("developer.guide")
        }
    }
}

struct BuilderReleaseView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var phase
    let session: BuilderSession
    let product: BuilderProduct
    var initialJobID: String? = nil

    @State private var jobs: [BuilderJob] = []
    @State private var selectedID: String?
    @State private var listings: [JSONValue] = []
    @State private var repository = ""
    @State private var releaseTag = ""
    @State private var creating = false
    private var reference: StudioReleaseReference? { StudioReleaseReference(repository, tag: releaseTag) }
    @State private var grantID: String?
    @State private var checks: StudioSigningChecks?
    @State private var reviewed = false
    @State private var busy = false
    @State private var unavailable = false
    @State private var message: String?
    @State private var confirm: BuilderJob.Step?
    @State private var lifecycle: BuilderJob?
    @State private var lookupID = ""

    private var job: BuilderJob? { jobs.first { $0.id == selectedID } }
    private var sameAccount: Bool {
        !app.auth.accountChangeInFlight && app.auth.account?.accountId == session.binding.accountID
    }

    private var releaseForm: some View {
        Form {
            if !sameAccount || unavailable {
                Text("This product or account changed. Go back and select it again.")
            } else {
                Section {
                    LabeledContent("Publisher", value: product.publisher)
                    LabeledContent("Audience", value: product.visibility.capitalized)
                    Text(product.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if product.state != "ACTIVE" {
                        Text("Open Product setup to connect the repository and request activation.")
                    } else if grantID == nil && !busy {
                        Text("An active standard grant from your publisher is required for online signing.")
                    }
                }
                Section {
                    NavigationLink { StudioSourceView(session: session, product: product) } label: {
                        Label("Product setup", systemImage: "link")
                    }.accessibilityIdentifier("studio.product.setup")
                    NavigationLink { StudioProgrammeView(session: session) } label: {
                        Label("Check signing access", systemImage: "key")
                    }
                }
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
                if let checks {
                    Section("Before signing") {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            let issues = checks.issues(repository: job?.source ?? repository, now: context.date)
                            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                                if issues.isEmpty {
                                    Label("Current checks passed. The server verifies this release again.", systemImage: "checkmark.circle")
                                }
                                ForEach(issues, id: \.self) { Label($0, systemImage: "circle") }
                            }
                            .font(.subheadline)
                        }
                        StudioLink(session: session, tool: .packages, title: "Check release files")
                        StudioLink(session: session, tool: .recovery)
                    }
                }
                if busy { ProgressView("Checking release…") }
                if product.state == "ACTIVE" {
                    if ["BETA", "PRIVATE"].contains(product.visibility) {
                        Section {
                            NavigationLink {
                                StudioMainBuildView(session: session, product: product)
                            } label: {
                                Label("Build from main", systemImage: "shippingbox")
                            }
                            .accessibilityIdentifier("studio.main")
                        } footer: {
                            Text("Package committed React Native bundles without creating a GitHub release or tag.")
                        }
                    }
                    releasePicker
                    if let job { review(job) }
                }
                Section {
                    Button { Task { await load() } } label: { Label("Refresh job", systemImage: "arrow.clockwise") }
                    StudioBrowserButton(tool: .publishing)
                }
            }
        }
    }

    var body: some View {
        releaseForm
            .navigationTitle(product.name)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(busy || phase != .active)
            .modifier(StudioWorkspaceMenu(session: session, tool: .publishing,
                                          enabled: sameAccount && !busy && phase == .active))
            .privacySensitive()
            .task { await load() }
            .refreshable { await load() }
            .onChange(of: phase) { _, value in
                if value != .active { reviewed = false; confirm = nil; lifecycle = nil; creating = false }
                if value == .active { Task { await load() } }
            }
            .confirmationDialog("Confirm this release", isPresented: Binding(
                get: { confirm != nil }, set: { if !$0 { confirm = nil } }
            ), titleVisibility: .visible, presenting: confirm) { step in
                if let job {
                    Button(title(step)) { Task { await advance(job, step: step) } }
                }
                Button("Cancel", role: .cancel) {}
            } message: { step in
                Text("\(job?.tag ?? "") · \(step == .publish ? "Publish to Product Hub · \(product.visibility.capitalized)" : "Request online signing for these exact bytes")")
            }
            .confirmationDialog("Change this release job?", isPresented: Binding(
                get: { lifecycle != nil }, set: { if !$0 { lifecycle = nil } }
            ), titleVisibility: .visible, presenting: lifecycle) { item in
                if let control = item.control {
                    Button(control == .cancel ? "Cancel release job" : "Resume job", role: control == .cancel ? .destructive : nil) {
                        Task {
                            guard item == job, phase == .active, sameAccount, !busy else { return }
                            await update { try await session.change(item, for: product, control: control) }
                        }
                    }
                }
            } message: { item in Text(item.tag + "\n" + item.id) }
    }

    @ViewBuilder private var releasePicker: some View {
        Section("Releases") {
            if !jobs.isEmpty {
                Picker("Release", selection: $selectedID) {
                    ForEach(jobs) { item in Text(item.tag).tag(Optional(item.id)) }
                }
                .onChange(of: selectedID) { _, _ in reviewed = false; confirm = nil; lifecycle = nil }
            }
            DisclosureGroup("Find a job by ID") {
                StudioField("Release job ID", $lookupID)
                Button("Open job") { openJob(lookupID) }
                .disabled(lookupID.wholeMatch(of: /prj_[0-9a-f-]{36}/) == nil)
            }
            Button("Find GitHub releases") { Task { await load() } }
            if listings.isEmpty && !busy {
                Text("No GitHub releases listed. You can enter a registered repository and immutable tag below.")
            }
            ForEach(listings.indices, id: \.self) { index in
                let row = listings[index]
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text(row.studioText("releaseTag")).font(.headline)
                    Text(row.studioText("repository")).font(.subheadline).foregroundStyle(.secondary)
                    if let id = row["existingJobId"]?.string, id.wholeMatch(of: /prj_[0-9a-f-]{36}/) != nil {
                        Button("Open job") { openJob(id) }.buttonStyle(.borderless)
                    } else if let tag = BuilderTag(row) {
                        Text(tag.package).font(.caption).foregroundStyle(.secondary)
                        Button("Use release") {
                            repository = tag.repository
                            releaseTag = tag.tag
                            reviewed = false; confirm = nil; lifecycle = nil
                        }.buttonStyle(.borderless)
                    } else {
                        Text(row["invalidReason"]?.string ?? "Unavailable for review").font(.footnote)
                    }
                }
            }
        }
        Section("Create release job") {
            StudioField("Registered GitHub repository", $repository)
            StudioField("Immutable release tag", $releaseTag)
            Button("Create release job") { creating = true }
                .disabled(reference == nil)
                .accessibilityIdentifier("studio.release.create")
                .confirmationDialog("Create a release job for these files?", isPresented: $creating,
                                    titleVisibility: .visible, presenting: reference) { value in
                    Button("Create release job") {
                        Task {
                            guard !busy, sameAccount, phase == .active, value == reference else { return }
                            await update { try await session.newRelease(value, for: product) }
                        }
                    }
                } message: { value in
                    Text("\(product.name)\n\(value.repository)\n\(value.tag)")
                }
        }
    }

    private func openJob(_ id: String) {
        Task {
            guard !busy, sameAccount, phase == .active else { return }
            await update {
                let row = try await session.read("/v1/publisher/release-jobs/" + StudioInput.id(id))
                guard let found = BuilderJob(row, for: product), id == found.id else { throw StudioFailure.changed }
                return found
            }
        }
    }

    @ViewBuilder private func review(_ job: BuilderJob) -> some View {
        Section("Package") {
            LabeledContent("Status", value: job.state.replacingOccurrences(of: "_", with: " ").capitalized)
            LabeledContent("Repository", value: job.source)
            if let version = job.data["version"]?.string { LabeledContent("Version", value: version) }
            if let channel = job.data["channel"]?.string { LabeledContent("Channel", value: channel) }
            if let commit = job.data["sourceCommit"]?.string { fingerprint("Commit", commit) }
            if let digest = job.digest { fingerprint("Package SHA-256", digest) }
            if let approval = job.approval { fingerprint("Approved facts SHA-256", approval) }
            StudioValue("Job ID", job.id)
            if let receipt = job.data["signing"]?["receipt"], receipt != .null {
                StudioValue("Verification receipt", receipt.studioDescription)
            }
            if let code = job.data["error"]?["code"]?.string { Text(code).textSelection(.enabled) }
        }
        if job.data["preview"]?["permissions"]?.array != nil {
            Section("Permissions") {
                if job.permissions.isEmpty { Text("No permissions requested") }
                ForEach(job.permissions.indices, id: \.self) { index in
                    let row = job.permissions[index]
                    LabeledContent(row["permission"]?.string ?? "Unknown", value: row["risk"]?.string ?? "Unknown risk")
                    if let reason = row["reason"]?.string { Text(reason).foregroundStyle(.secondary) }
                }
                if job.reviewRequired { Text("This version changes permissions. Check each request before continuing.") }
            }
        }
        Section("Next step") {
            if let step = job.next(for: product, grant: grantID) {
                if step == .validate {
                    Button(title(step)) { Task { await advance(job, step: step) } }
                } else {
                    if step == .publish { Label("Signature verified", systemImage: "checkmark.seal") }
                    Toggle("I checked this version, its audience, package digest and permissions", isOn: $reviewed)
                    Button(title(step)) { confirm = step }.disabled(!reviewed)
                }
            } else if job.state == "awaiting_approval" {
                Text("Ask the release approver to check this exact package under Release approval, then refresh.")
                ShareLink(item: job.id) { Label("Share job ID", systemImage: "square.and.arrow.up") }
            } else if job.state == "published" {
                Label("Published", systemImage: "checkmark.circle")
            } else if ["fetching", "validating", "signing", "signature_pending_verification", "signature_verified", "publishing"].contains(job.state) {
                Text("Processing on the server. Refresh to see the next step.")
            } else {
                Text("Check product setup, signing access and release details.")
            }
            if let control = job.control {
                Button(control == .cancel ? "Cancel release job" : "Resume job",
                       role: control == .cancel ? .destructive : nil) { lifecycle = job }
            }
        }
    }

    private func fingerprint(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text(name).font(.subheadline)
            Text(value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func title(_ step: BuilderJob.Step) -> String {
        switch step {
        case .validate: "Validate release"
        case .sign: "Request online signature"
        case .publish: "Request publication"
        }
    }

    private func load() async {
        guard sameAccount, !busy else { return }
        busy = true
        defer { busy = false }
        reviewed = false
        confirm = nil
        message = nil
        do {
            guard try await session.products().contains(product) else { throw BuilderSession.Failure.changed }
            unavailable = false
            checks = nil
            let rows = try await session.read("/v1/developer/signing-grants")
            grantID = product.grant(in: rows)
            do {
                let publishers = try await session.read("/v1/developer/publishers")
                let detail = try await session.read("/v1/developer/products/" + product.id)
                checks = try StudioSigningChecks(product: product, account: session.binding.accountID,
                                                 publishers: publishers, detail: detail, grants: rows)
            } catch is CancellationError {
                return
            } catch {
                message = "Couldn’t load all signing checks. Refresh the product before continuing."
            }
            guard product.state == "ACTIVE" else { return }
            let result = try await session.read(product.base + "/release-jobs")
            jobs = (result.array ?? []).compactMap { BuilderJob($0, for: product) }
            if job == nil {
                if let initialJobID {
                    if !jobs.contains(where: { $0.id == initialJobID }) {
                        guard initialJobID.wholeMatch(of: /prj_[0-9a-f-]{36}/) != nil else { throw StudioFailure.changed }
                        let row = try await session.read("/v1/publisher/release-jobs/" + initialJobID)
                        guard let item = BuilderJob(row, for: product), item.id == initialJobID else { throw StudioFailure.changed }
                        jobs.insert(item, at: 0)
                    }
                    selectedID = initialJobID
                } else { selectedID = jobs.first?.id }
            }
            listings = []
            do { listings = try await session.read(product.base + "/github-releases").array ?? [] }
            catch { message = "Couldn’t load new GitHub releases. Existing jobs are available." }
        } catch {
            if !Task.isCancelled { unavailable = true }
        }
    }

    private func advance(_ item: BuilderJob, step: BuilderJob.Step) async {
        guard !busy, sameAccount, phase == .active, item == job else { return }
        let checked = reviewed
        await update { try await session.advance(item, for: product, grantID: grantID, step: step, reviewed: checked) }
    }

    private func update(_ action: @MainActor () async throws -> BuilderJob) async {
        busy = true
        defer { busy = false }
        reviewed = false
        confirm = nil
        message = nil
        do {
            let item = try await action()
            jobs.removeAll { $0.id == item.id }
            jobs.insert(item, at: 0)
            selectedID = item.id
            listings.removeAll {
                $0.studioText("releaseTag") == item.tag && $0.studioText("repository") == item.source
            }
            repository = ""; releaseTag = ""
        } catch {
            jobs = []
            listings = []
            message = "Couldn’t confirm the request. Refresh before trying again, or check the job in the console."
        }
    }
}


/// Job IDs can be pasted from an approval handoff without selecting a
/// product first. Never show a job outside this account's owned products.
struct StudioOpenJobView: View {
    let session: BuilderSession
    let products: [BuilderProduct]
    let action: StudioAction
    @State private var jobID = ""
    @State private var result: StudioOwnedJob?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        StudioField("Job ID", $jobID)
            .onChange(of: jobID) { _, _ in result = nil }
            .accessibilityIdentifier("studio.publishing.jobID")
        Button("Refresh job") {
            let id = jobID
            result = nil
            Task {
                await action.run {
                    let row = try await session.read("/v1/publisher/release-jobs/" + StudioInput.id(id))
                    guard let resolved = StudioOwnedJob(row, id: id, products: products),
                          try await session.products().contains(resolved.product),
                          phase == .active, jobID == id else { throw StudioFailure.changed }
                    result = resolved
                }
            }
        }
        .disabled(jobID.wholeMatch(of: /prj_[0-9a-f-]{36}/) == nil)
        if let result, result.job.id == jobID {
            NavigationLink {
                BuilderReleaseView(session: session, product: result.product, initialJobID: result.job.id)
            } label: {
                Label("Open job · \(result.product.name) · \(result.job.tag)", systemImage: "doc.text")
            }
        }
    }
}
