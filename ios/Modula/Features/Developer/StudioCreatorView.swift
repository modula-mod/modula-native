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
                beta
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
                      defaultFilename: recipe.product + "-" + recipe.version + ".modula") { result in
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
            StudioField("Beta version", $recipe.version)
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
            Button("Save .modula to Files") {
                file = StudioArchive(ready.bytes)
                saving = true
            }
            if !fileMessage.isEmpty { Text(fileMessage) }
            if let product {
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
