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
    @State private var tags: [BuilderTag] = []
    @State private var grantID: String?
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

    var body: some View {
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
                    Button { Task { await load() } } label: { Label("Refresh status", systemImage: "arrow.clockwise") }
                    StudioBrowserButton(tool: .publishing)
                }
            }
        }
        .navigationTitle(product.name)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: phase) { _, value in
            if value != .active { reviewed = false; confirm = nil; lifecycle = nil }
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
                Button("Load release") {
                    let id = lookupID
                    Task {
                        guard !busy, sameAccount, phase == .active else { return }
                        await update {
                            let row = try await session.read("/v1/publisher/release-jobs/" + StudioInput.id(id))
                            guard let found = BuilderJob(row, for: product), id == found.id else { throw StudioFailure.changed }
                            return found
                        }
                    }
                }
                .disabled(lookupID.wholeMatch(of: /prj_[0-9a-f-]{36}/) == nil)
            }
            if jobs.isEmpty && tags.isEmpty && !busy {
                Text("No releases available. Attach the package and provenance to a published GitHub release, then refresh.")
            }
            ForEach(tags) { tag in
                Button { Task { await start(tag) } } label: {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Label("Start review", systemImage: "plus.circle")
                        Text(tag.tag).font(.subheadline)
                        Text("\(tag.repository) · \(tag.package)").font(.caption).foregroundStyle(.secondary)
                    }
                }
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
                    Toggle("I checked this public version, its package digest and permissions", isOn: $reviewed)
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
        case .validate: "Validate package"
        case .sign: "Request online signing"
        case .publish: "Publish to Product Hub"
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
            guard product.state == "ACTIVE" else { return }
            grantID = try await session.grant(for: product)
            let result = try await session.read(product.base + "/release-jobs")
            jobs = (result.array ?? []).compactMap { BuilderJob($0, for: product) }
            if job == nil {
                if let initialJobID {
                    guard jobs.contains(where: { $0.id == initialJobID }) else { throw StudioFailure.changed }
                    selectedID = initialJobID
                } else { selectedID = jobs.first?.id }
            }
            tags = []
            do { tags = try await session.tags(for: product) }
            catch { message = "Couldn’t load new GitHub releases. Existing jobs are available." }
        } catch {
            if !Task.isCancelled { unavailable = true }
        }
    }

    private func start(_ tag: BuilderTag) async {
        guard !busy, sameAccount, tags.contains(tag) else { return }
        await update { try await session.start(tag, for: product) }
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
            tags.removeAll { $0.tag == item.tag && $0.repository == item.source }
        } catch {
            jobs = []
            tags = []
            message = "Couldn’t confirm the request. Refresh before trying again, or check the job in the console."
        }
    }
}
