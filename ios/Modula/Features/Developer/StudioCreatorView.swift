import SwiftUI
import UniformTypeIdentifiers

struct StudioCreatorView: View {
    let session: BuilderSession
    @Environment(\.scenePhase) private var phase
    @State private var recipe = StudioRecipe()
    @State private var publishers: [String] = []
    @State private var products: [BuilderProduct] = []
    @State private var action = StudioAction()
    @State private var build: StudioBuild?
    @State private var file: StudioArchive?
    @State private var saving = false
    @State private var fileMessage = ""
    @State private var confirmed = false
    @State private var submitted: String?
    @State private var source: StudioGitHub.Repository?

    private var product: BuilderProduct? {
        products.first { $0.id == recipe.product && $0.publisher == recipe.publisher }
    }

    var body: some View {
        StudioPage(session: session, tool: .publishing, action: action, title: "Create a package") {
            if publishers.isEmpty {
                NavigationLink("Set up your publisher") { StudioProgrammeView(session: session) }
            } else {
                project
                checklist
                if !recipe.deviceTest { beta }
                if let build, build.recipe == recipe { review(build) }
            }
        }
        .onChange(of: recipe) {
            build = nil
            submitted = nil
            fileMessage = ""
            confirmed = false
        }
        .onChange(of: phase) { if phase != .active { confirmed = false } }
        .task {
            await action.run {
                publishers = try await session.read("/v1/developer/publishers").array?.compactMap { $0["publisherId"]?.string } ?? []
                if recipe.publisher.isEmpty { recipe.publisher = publishers.first ?? "" }
                products = try await session.products()
            }
        }
        .fileExporter(isPresented: $saving, document: file, contentType: StudioArchive.packageType,
                      defaultFilename: recipe.product + "-" + recipe.buildVersion + ".modula") { result in
            file = nil
            switch result {
            case .success: fileMessage = "Package saved."
            case .failure: fileMessage = "Couldn’t save the package. Check Files and try again."
            }
        }
    }

    private var project: some View {
        Section("Project") {
            ModulaSegmentedControl(segments: [.init(id: "module", title: "Module"), .init(id: "panel", title: "Panel")],
                                   selection: $recipe.kind, accessibilityLabel: "Opens as", identifier: { "studio.create.\($0)" })
            TextField("Checklist title", text: $recipe.title)
            Picker("Publisher", selection: $recipe.publisher) {
                ForEach(publishers, id: \.self) { Text($0).tag($0) }
            }
            StudioField("Product ID e.g. your.namespace.packing", $recipe.product)
            #if DEBUG
            Toggle("iPhone test build", isOn: $recipe.deviceTest)
                .accessibilityIdentifier("studio.create.device-test")
            #endif
            if recipe.deviceTest {
                Text("Creates a private 0.0.0 package. Check it below, then choose Test on this iPhone. Turn this off to return to your beta version.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                StudioField("Beta version", $recipe.version)
            }
            NavigationLink {
                StudioGitHubView(session: session, onSelect: { repo in
                    source = repo
                    recipe.repository = repo.fullName
                })
            } label: { Label("Choose from GitHub", systemImage: "link") }
            StudioField("owner/repository", $recipe.repository)
        }
    }

    private var checklist: some View {
        Section {
            TextField("Add one item per line", text: $recipe.lines, axis: .vertical)
                .lineLimit(3...10)
            ForEach(Array(recipe.rows.prefix(4).enumerated()), id: \.offset) { _, item in
                Label(item, systemImage: "square")
            }
            Button("Build private package") { prepare(beta: false) }
                .disabled((try? recipe.request(beta: false)) == nil)
                .accessibilityIdentifier("studio.build.private")
        } header: {
            Text("Checklist · \(recipe.rows.count)/32")
        } footer: {
            Text("Tick items and start again. Progress resets when the screen closes. Use content you can share under MIT. Private builds stay off GitHub.")
        }
    }

    private var beta: some View {
        Section("Beta release") {
            if let product {
                NavigationLink("Check activation and source") {
                    StudioSourceView(session: session, product: product, initialRepository: recipe.repository)
                }
                StudioField("Support and privacy page (https)", $recipe.contact).keyboardType(.URL)
                TextField("What changed? At least 20 characters", text: $recipe.notes, axis: .vertical)
                Button("Check beta candidate") { prepare(beta: true) }
                    .disabled(product.state != "ACTIVE" || !["PRIVATE", "BETA"].contains(product.visibility) || (try? recipe.request(beta: true)) == nil)
                    .accessibilityIdentifier("studio.build.beta")
                Text("Use an active Private or Beta product, a verified private repository and a signing grant. Include documentation and contact details on the support page.")
            } else {
                Text("Build a private package first. Then register its product, connect GitHub and request activation.")
            }
        }
    }

    @ViewBuilder private func review(_ ready: StudioBuild) -> some View {
        Section("Checked on this device") {
            Label("iOS, Android and web", systemImage: "checkmark.seal")
            StudioValue("Unsigned archive", ready.item.archiveHash ?? "")
            StudioPackageReview(session: session, item: ready.item)
            Button("Save .modula to Files") {
                file = StudioArchive(ready.bytes)
                saving = true
            }
            if !fileMessage.isEmpty { Text(fileMessage) }
            if ready.recipe.deviceTest {
                Text("For a beta, switch off iPhone test build and review a new package.")
            } else if let product {
                if let submitted {
                    NavigationLink("Open release job") {
                        BuilderReleaseView(session: session, product: product, initialJobID: submitted)
                    }
                    StudioValue("Job", submitted)
                } else if ready.review != nil {
                    StudioValue(ready.item.repository, ready.releaseTag)
                    StudioValue("Repository revision", ready.commit)
                    StudioValue("Release archive SHA-256", ready.releaseDigest)
                    NavigationLink("Confirm identity") { StudioSecurityView(session: session) }
                    Toggle("I reviewed this version and its private GitHub prerelease", isOn: $confirmed)
                    Button("Create prerelease and submit for review") { send(ready) }
                        .disabled(!confirmed)
                        .accessibilityIdentifier("studio.build.submit")
                    Text("Approval, signing and publication follow in Release jobs.")
                }
            } else {
                NavigationLink("Set up this product") {
                    StudioCreateProductView(session: session, initial: ready.item,
                        initialSource: source?.fullName == ready.item.repository ? source : nil, generatedHere: true)
                }
            }
        }
    }

    private func prepare(beta: Bool) {
        let input = recipe
        build = nil
        submitted = nil
        confirmed = false
        Task {
            await action.run {
                let response = try await session.studioWrite("/v1/publisher/studio/prepare", try input.request(beta: beta))
                let actor = session.binding.accountID
                let checked = try await Task.detached(priority: .userInitiated) {
                    try StudioBuild(response, recipe: input, beta: beta, actor: actor)
                }.value
                guard input == recipe, await session.client.isCurrent(session.binding) else { throw StudioFailure.changed }
                build = checked
            }
        }
    }

    private func send(_ ready: StudioBuild) {
        guard confirmed, phase == .active else { return }
        confirmed = false
        Task {
            await action.run("Submitted for validation.") {
                let fields = try ready.submission(recipe, account: session.binding.accountID)
                let row = try await session.studioWrite("/v1/publisher/studio/submit", fields)
                guard row.studioText("moduleId") == ready.item.id,
                      row.studioText("releaseTag") == ready.releaseTag,
                      let id = row["jobId"]?.string, !id.isEmpty else { throw StudioFailure.changed }
                submitted = id
            }
        }
    }
}

struct StudioMainBuildView: View {
    let session: BuilderSession
    let product: BuilderProduct
    @Environment(\.scenePhase) private var phase
    @State private var action = StudioAction()
    @State private var build: StudioMainBuild?
    @State private var file: StudioArchive?
    @State private var saving = false
    @State private var saved = ""
    @State private var confirmed = false
    @State private var submitted: String?

    var body: some View {
        StudioPage(session: session, tool: .publishing, action: action, title: "Build from main") {
            Section {
                LabeledContent(product.name, value: product.visibility.capitalized)
                Text(product.id).font(.caption).foregroundStyle(.secondary)
                Button("Build private copy") { prepare(beta: false) }
                    .accessibilityIdentifier("studio.main.private")
                Button("Check beta from main") { prepare(beta: true) }
                    .accessibilityIdentifier("studio.main.beta")
            } footer: {
                Text("Uses the iOS, Android and web bundles committed to your verified repository. No GitHub release or tag is created. For beta, commit the beta manifest and final artwork first.")
            }
            if let build {
                Section("Checked package") {
                    LabeledContent(build.item.name, value: build.item.version)
                    StudioValue(build.item.repository + " · main", build.commit)
                    StudioValue("Unsigned archive", build.item.archiveHash ?? "")
                    StudioPackageReview(session: session, item: build.item)
                    Button("Save .modula to Files") {
                        file = StudioArchive(build.bytes)
                        saving = true
                    }
                    if !saved.isEmpty { Text(saved) }
                }
                if let submitted {
                    Section {
                        NavigationLink("Open release job") {
                            BuilderReleaseView(session: session, product: product, initialJobID: submitted)
                        }
                        StudioValue("Job", submitted)
                    }
                } else if build.review != nil {
                    Section {
                        StudioValue("Release archive SHA-256", build.releaseDigest)
                        NavigationLink("Confirm identity") { StudioSecurityView(session: session) }
                        Toggle("I reviewed this commit, package and audience", isOn: $confirmed)
                        Button("Submit this build for review") { send(build) }
                            .disabled(!confirmed)
                            .accessibilityIdentifier("studio.main.submit")
                    } header: {
                        Text("Beta release")
                    } footer: {
                        Text("Open the job after approval to request online signing and publication.")
                    }
                }
            }
        }
        .onChange(of: phase) { if phase != .active { confirmed = false } }
        .fileExporter(isPresented: $saving, document: file, contentType: StudioArchive.packageType,
                      defaultFilename: product.id + "-" + (build?.item.version ?? "private") + ".modula") { result in
            file = nil
            switch result {
            case .success: saved = "Package saved."
            case .failure: saved = "Couldn’t save the package. Check Files and try again."
            }
        }
    }

    private func prepare(beta: Bool) {
        guard phase == .active, !action.busy else { return }
        confirmed = false
        build = nil
        submitted = nil
        saved = ""
        Task {
            await action.run {
                let detail = try await session.read("/v1/developer/products/" + product.id)
                let input = try StudioMainSource(detail, product: product, account: session.binding.accountID)
                let row = try await session.studioWrite("/v1/publisher/studio/prepare", input.request(beta: beta))
                let checked = try await Task.detached(priority: .userInitiated) {
                    try StudioMainBuild(row, source: input, beta: beta)
                }.value
                guard await session.client.isCurrent(session.binding) else { throw StudioFailure.account }
                build = checked
            }
        }
    }

    private func send(_ checked: StudioMainBuild) {
        guard confirmed, phase == .active, !action.busy else { return }
        confirmed = false
        Task {
            await action.run("Submitted for validation.") {
                let fields = try checked.submission(account: session.binding.accountID)
                let row = try await session.studioWrite("/v1/publisher/studio/submit", fields)
                guard let job = BuilderJob(row, for: product), job.tag == checked.releaseTag,
                      job.source == checked.item.repository else { throw StudioFailure.changed }
                submitted = job.id
            }
        }
    }
}
