import SwiftUI
import UniformTypeIdentifiers

struct StudioProgrammeView: View {
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var board: JSONValue?
    @State private var publishers: [JSONValue] = []
    @State private var grants: [JSONValue] = []
    @State private var name = ""
    @State private var bio = ""
    @State private var website = ""
    @State private var publisher = ""
    @State private var publisherName = ""
    @State private var namespace = ""
    @State private var target = ""
    @State private var organisation = ""
    @State private var slug = ""
    @State private var transfer = ""

    var body: some View {
        StudioPage(session: session, tool: .programme, action: action) {
            if let board {
                Section("Developer profile") {
                    TextField("Public display name", text: $name)
                    TextField("Biography", text: $bio, axis: .vertical)
                    StudioField("Website (optional)", $website).keyboardType(.URL)
                    Button(board["profile"] == .null ? "Create my profile" : "Save my profile") {
                        submit("profile", ["displayName": .string(name), "biography": .string(bio),
                                           "website": .string(website)], method: "PUT")
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("studio.profile.save")
                }
                Section("Membership") {
                    LabeledContent("Status", value: board["programme"]?["state"]?.string?.capitalized ?? "Not enrolled")
                    if let why = board["programme"]?["stateReason"]?.string { Text(why) }
                    if board["programme"] == .null || board["programme"] == nil {
                        Button("Enrol in Builder Programme") { submit("programme/enrol", [:]) }
                            .disabled(board["profile"]?["status"]?.string != "ACTIVE")
                            .accessibilityIdentifier("studio.programme.submit")
                        Text("Save an active profile first. A different operator reviews your application.")
                    }
                }
                if board["programme"]?["state"]?.string == "ACTIVE" {
                    Section {
                        StudioLink(session: session, tool: .publishing, title: "Manage products and releases")
                    }
                    publisherSection
                    organisationSection(board.studioRows("organisations"))
                    Section("Signing access") {
                        if grants.isEmpty { Text("No publisher grants returned.") }
                        ForEach(grants.indices, id: \.self) { i in
                            let row = grants[i]
                            StudioValue(row.studioText("publisherId") + " · " + row.studioText("state"),
                                        row.studioText("grantKind") + " · " + row.studioText("validUntil"))
                        }
                    }
                    Section("Incoming transfer") {
                        StudioField("Transfer request ID", $transfer)
                        Button("Accept transfer for review") {
                            guard let id = try? StudioInput.id(transfer) else { return }
                            submit("product-transfers/\(id)/accept", [:])
                        }.disabled((try? StudioInput.id(transfer)) == nil)
                    }
                }
            }
            StudioLink(session: session, tool: .builders, title: "Manage other builders")
            Button("Refresh status") { Task { await reload() } }
        }
        .task { await reload() }
    }

    private var publisherSection: some View {
        Section("Publishers") {
            ForEach(publishers.indices, id: \.self) { i in
                let row = publishers[i]
                LabeledContent(row.studioText("displayName"), value: row.studioText("status"))
                ForEach(row.studioRows("namespaces").indices, id: \.self) { j in
                    let item = row.studioRows("namespaces")[j]
                    Label(item.studioText("namespace"), systemImage: item["verified"]?.bool == true ? "checkmark.seal" : "clock")
                }
            }
            DisclosureGroup("Register a publisher") {
                StudioField("Publisher ID", $publisher)
                TextField("Publisher name", text: $publisherName)
                Button("Register for review") {
                    submit("publishers", ["publisherId": .string(publisher.lowercased()), "displayName": .string(publisherName)])
                }.disabled(publisher.isEmpty || publisherName.isEmpty)
            }
            if !publishers.isEmpty {
                DisclosureGroup("Claim a namespace") {
                    Picker("Publisher", selection: $target) {
                        ForEach(publishers.indices, id: \.self) { i in
                            let id = publishers[i].studioText("publisherId")
                            Text(id).tag(id)
                        }
                    }
                    StudioField("Namespace", $namespace)
                    Button("Request verification") {
                        guard let id = try? StudioInput.id(target) else { return }
                        submit("publishers/\(id)/namespaces", ["namespace": .string(namespace.lowercased())])
                    }.disabled(namespace.isEmpty || target.isEmpty)
                }
            }
        }
    }

    private func organisationSection(_ rows: [JSONValue]) -> some View {
        Section("Organisations") {
            ForEach(rows.indices, id: \.self) { index in
                let item = rows[index]
                LabeledContent(item.studioText("displayName"), value: item.studioText("state").capitalized)
                if item["state"]?.string == "INVITED", let id = try? StudioInput.id(item.studioText("organisationId")) {
                    Button("Accept invitation") { submit("organisations/\(id)/invitations/accept", [:]) }
                }
            }
            DisclosureGroup("Create an organisation") {
                TextField("Organisation name", text: $organisation)
                StudioField("Slug", $slug)
                Button("Create organisation") {
                    submit("organisations", ["displayName": .string(organisation), "slug": .string(slug.lowercased())])
                }.disabled(organisation.isEmpty || slug.isEmpty)
            }
        }
    }

    private func submit(_ path: String, _ body: [String: JSONValue], method: String = "POST") {
        Task {
            await action.run("Saved. Check the latest status below.") {
                _ = try await session.studioWrite("/v1/developer/" + path, method: method, body)
                namespace = ""; transfer = ""; publisher = ""; publisherName = ""; organisation = ""; slug = ""
                try await load()
            }
        }
    }

    private func reload() async { await action.run { try await load() } }

    private func load() async throws {
        board = nil
        grants = []
        publishers = []
        let row = try await session.read("/v1/developer/board")
        let profile = row["profile"]
        if let id = profile?["accountId"]?.string, id != session.binding.accountID { throw StudioFailure.account }
        name = profile?.studioText("displayName") ?? ""
        bio = profile?.studioText("biography") ?? ""
        website = profile?.studioText("website") ?? ""
        board = row
        guard row["programme"]?["state"]?.string == "ACTIVE" else { return }
        publishers = try await session.read("/v1/developer/publishers").array ?? []
        target = publishers.first?.studioText("publisherId") ?? ""
        grants = try await session.read("/v1/developer/signing-grants").array ?? []
    }
}

struct StudioCreateProductView: View {
    let session: BuilderSession
    var initial: StudioPackage?
    var initialSource: StudioGitHub.Repository?
    var generatedHere = false
    @State private var action = StudioAction()
    @State private var picking = false
    @State private var choices: [StudioPackage] = []
    @State private var importedSource: StudioGitHub.Repository?
    @State private var item: StudioPackage?
    @State private var name = ""
    @State private var productID = ""
    @State private var publisher = ""
    @State private var kind = "module"
    @State private var visibility = "PRIVATE"
    @State private var publishers: [String] = []
    @State private var created: BuilderProduct?
    @State private var confirm = false

    var body: some View {
        StudioPage(session: session, tool: .publishing, action: action, title: "Add product") {
            if let created {
                Section("Draft saved") {
                    NavigationLink("Connect GitHub") {
                        StudioSourceView(session: session, product: created, initialRepository: item?.repository ?? "",
                                         initialSource: importedSource ?? (item == initial ? initialSource : nil))
                    }
                }
            } else {
                Section {
                    NavigationLink {
                        StudioGitHubView(session: session, onImport: { entries, repo in
                            choices = entries
                            importedSource = repo
                            fill(entries.first)
                        })
                    } label: {
                        Label("Import from GitHub", systemImage: "arrow.down.doc")
                    }
                    .accessibilityIdentifier("studio.github.import")
                } footer: {
                    Text("Choose a repository to read its modula.product.json. Review the details before saving a private draft.")
                }
                Section("Product details") {
                    Button("Choose manifest or package") { picking = true }
                    ForEach(choices) { entry in
                        Button { fill(entry) } label: {
                            Label(entry.name, systemImage: item == entry ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    if let item {
                        StudioValue("\(item.runtime) · \(item.version)", item.repository)
                        if isGenerated {
                            Text("Private keeps installs with your team. Choose Beta if testers will use install codes.")
                        } else {
                            Text("Imported files start as private drafts. A file cannot grant publishing rights.")
                        }
                        if !publishers.contains(item.publisher) { Text("Link the publisher \(item.publisher) before creating this draft.") }
                        if item.kind == "tab" { Text("Tabs require a supporting product. Standalone tab registration is unavailable.") }
                        Button("Clear import") { fill(nil); choices = []; importedSource = nil }
                    }
                }
                Section("Product") {
                    StudioField("Product ID", $productID).disabled(item != nil)
                    TextField("Display name", text: $name)
                    if let item {
                        LabeledContent("Publisher", value: item.publisher)
                        LabeledContent("Kind", value: item.kind)
                        if isGenerated {
                            Picker("Audience", selection: $visibility) {
                                Text("Private").tag("PRIVATE")
                                Text("Beta · with install code").tag("BETA")
                            }
                        } else {
                            LabeledContent("Audience", value: "Private")
                        }
                    } else {
                        Picker("Publisher", selection: $publisher) {
                            ForEach(publishers, id: \.self) { Text($0).tag($0) }
                        }
                        Picker("Kind", selection: $kind) {
                            ForEach(StudioPackage.kinds, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                        Picker("Audience", selection: $visibility) {
                            ForEach(["PRIVATE", "INTERNAL", "UNLISTED", "BETA", "PUBLIC"], id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                    Button("Create draft") { confirm = true }
                        .disabled(!canCreate)
                        .accessibilityIdentifier("studio.product.create")
                }
                if publishers.isEmpty {
                    NavigationLink("Set up your publisher") { StudioProgrammeView(session: session) }
                }
            }
        }
        .task {
            await action.run {
                publishers = try await session.read("/v1/developer/publishers").array?.compactMap { $0["publisherId"]?.string } ?? []
                if item == nil && productID.isEmpty { fill(initial) }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { selection in
            guard case .success(let url) = selection else { return }
            Task {
                await action.run {
                    fill(nil)
                    choices = []
                    importedSource = nil
                    choices = try await StudioPackage.read(url)
                    fill(choices.first)
                }
            }
        }
        .confirmationDialog("Create \(productID) for \(publisher) as a \(visibility.lowercased()) draft?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Create draft") { create() }
        }
    }

    private var isGenerated: Bool { generatedHere && item != nil && item == initial && choices.isEmpty }

    private var canCreate: Bool {
        publishers.contains(publisher) && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            GreenfieldClient.modulePath(productID) == productID && StudioPackage.kinds.contains(kind) &&
            (item == nil || ((visibility == "PRIVATE" || (isGenerated && visibility == "BETA")) &&
                            item?.publisher == publisher && item?.id == productID && item?.kind == kind))
    }

    private func fill(_ entry: StudioPackage?) {
        item = entry
        name = entry?.name ?? ""
        productID = entry?.id ?? ""
        publisher = entry?.publisher ?? publishers.first ?? ""
        kind = entry?.kind ?? "module"
        visibility = "PRIVATE"
    }

    private func create() {
        Task {
            await action.run {
                guard canCreate else { throw StudioFailure.changed }
                let row = try await session.studioWrite("/v1/developer/products", [
                    "productId": .string(productID), "publisherId": .string(publisher), "kind": .string(kind),
                    "displayName": .string(name), "visibility": .string(visibility)
                ])
                guard row.studioText("productId") == productID, row.studioText("publisherId") == publisher,
                      let match = try await session.products().first(where: { $0.id == productID && $0.publisher == publisher })
                else { throw StudioFailure.changed }
                created = match
            }
        }
    }
}

struct StudioSourceView: View {
    let session: BuilderSession
    let product: BuilderProduct
    var initialRepository = ""
    var initialSource: StudioGitHub.Repository?
    @State private var chosen: StudioGitHub.Repository?
    @State private var proofCommits: [String: String] = [:]
    @State private var proofFile: StudioProofFile?
    @State private var exportingProof = false
    @State private var initialized = false
    @State private var action = StudioAction()
    @State private var sources: [JSONValue] = []
    @State private var repository = ""
    @State private var branch = "main"
    @State private var reason = ""
    @State private var recipient = ""
    @State private var operation = "ACTIVATE"
    @State private var confirm = false
    @State private var name = ""
    @State private var description = ""
    @State private var ready = false
    private var path: String { "/v1/developer/products/" + product.id }
    private var verified: Bool {
        sources.contains { $0.studioText("state") == "ACTIVE" && !$0.studioText("signing_verified_at").isEmpty }
    }

    var body: some View {
        StudioPage(session: session, tool: .publishing, action: action, title: "Product setup") {
            StudioValue(product.name, product.id)
            if ready {
                Section("Listing") {
                    TextField("Display name", text: $name)
                    TextField("Description", text: $description, axis: .vertical)
                    Button("Save listing") {
                        perform("", ["displayName": .string(name), "description": .string(description)], method: "PATCH")
                    }.disabled(name.isEmpty)
                }
                Section("GitHub source") {
                    ForEach(sources.indices, id: \.self) { index in sourceRow(sources[index]) }
                    NavigationLink {
                        StudioGitHubView(session: session, onSelect: { repo in
                            chosen = repo
                            repository = repo.fullName
                            branch = repo.branch
                        })
                    } label: {
                        Label("Choose from GitHub", systemImage: "list.bullet")
                    }
                    .accessibilityIdentifier("studio.github.select")
                    if let chosen {
                        StudioValue("GitHub repository #\(chosen.id)", chosen.fullName + " · " + chosen.branch)
                        Button("Enter a different source") { self.chosen = nil; repository = ""; branch = "main" }
                    } else {
                        StudioField("owner/repository", $repository)
                        StudioField("Default branch", $branch)
                    }
                    Button("Connect repository") {
                        guard let fields = try? StudioGitHub.sourceFields(repository: repository, branch: branch, selected: chosen)
                        else { return }
                        perform("/sources", fields)
                    }
                    .disabled((try? StudioGitHub.sourceFields(repository: repository, branch: branch, selected: chosen)) == nil)
                }
                Section("Request review") {
                    Picker("Action", selection: $operation) {
                        Text("Activate").tag("ACTIVATE")
                        Text("Suspend").tag("SUSPEND")
                        Text("Transfer ownership").tag("TRANSFER")
                    }
                    if operation == "TRANSFER" { StudioField("Recipient account ID", $recipient) }
                    TextField("Audit reason", text: $reason, axis: .vertical)
                    if operation == "ACTIVATE" && !verified {
                        Text("Commit the control proof, then ask a different operator to verify the source.")
                    }
                    Button("Submit for review") { confirm = true }.disabled(!canRequest)
                }
            }
            Button("Refresh source status") { Task { await action.run { try await reload() } } }
        }
        .task {
            if !initialized {
                initialized = true
                repository = initialRepository
                chosen = initialSource
                branch = initialSource?.branch ?? "main"
                operation = product.state == "ACTIVE" ? "SUSPEND" : "ACTIVATE"
            }
            await action.run { try await reload() }
        }
        .fileExporter(isPresented: $exportingProof, document: proofFile,
                      contentType: .json, defaultFilename: "modula-signing-source.json") { result in
            proofFile = nil
            if case .failure = result {
                Task { await action.run { throw StudioFailure.file } }
            }
        }
        .confirmationDialog("\(operation.capitalized) \(product.id)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Request \(operation.lowercased())") {
                guard canRequest, let audit = try? StudioInput.reason(reason) else { return }
                var body: [String: JSONValue] = ["action": .string(operation), "reason": audit]
                if operation == "TRANSFER" { body["recipientAccountId"] = .string(recipient) }
                perform("/governance-requests", body)
            }
        }
    }

    private var canRequest: Bool {
        guard (try? StudioInput.reason(reason)) != nil else { return false }
        switch operation {
        case "ACTIVATE": return verified && ["DRAFT", "SUSPENDED"].contains(product.state)
        case "SUSPEND": return product.state == "ACTIVE"
        case "TRANSFER": return (try? StudioInput.id(recipient)) == recipient && recipient != session.binding.accountID
        default: return false
        }
    }

    @ViewBuilder private func sourceRow(_ row: JSONValue) -> some View {
        let id = row.studioText("source_connection_id")
        StudioValue(row.studioText("repository") + " · " + row.studioText("default_branch"), id)
        if let time = row["signing_verified_at"]?.string {
            Label("Verified \(time)", systemImage: "checkmark.seal")
        } else if row.studioText("state") == "ACTIVE", let challenge = row["signing_challenge"]?.string, !challenge.isEmpty, !id.isEmpty {
            let proof = JSONValue.object(["productId": .string(product.id), "sourceConnectionId": .string(id),
                                          "challenge": .string(challenge)]).studioDescription
            StudioValue("Commit .well-known/modula-signing-source.json", proof)
            Button("Download proof file") {
                proofFile = StudioProofFile(bytes: Data(proof.utf8))
                exportingProof = true
            }
            .accessibilityIdentifier("studio.source.export")
            ShareLink(item: proof) { Label("Share control proof", systemImage: "square.and.arrow.up") }
            if let sha = proofCommits[id] { StudioValue("Proof matches this commit. Operator review required.", sha) }
            Button("Check committed proof on GitHub") {
                Task {
                    await action.run {
                        proofCommits[id] = nil
                        let github = StudioGitHub()
                        let link = try await session.client.studioGitHubCredential(session.binding, clientID: github.clientID)
                        let sha = try await github.checkProof(row, productID: product.id, credential: link)
                        try await reload()
                        guard sources.contains(row) else { throw StudioFailure.changed }
                        proofCommits[id] = sha
                    }
                }
            }
        }
    }

    private func perform(_ suffix: String, _ fields: [String: JSONValue], method: String = "POST") {
        Task {
            await action.run("Request saved.") {
                guard ready, try await session.products().contains(where: { $0.id == product.id && $0.publisher == product.publisher })
                else { throw StudioFailure.changed }
                _ = try await session.studioWrite(path + suffix, method: method, fields)
                reason = ""; recipient = ""; repository = ""; chosen = nil; branch = "main"
                try await reload()
            }
        }
    }

    private func reload() async throws {
        ready = false
        let result = try await session.read(path)
        guard let item = result["product"], item.studioText("ownerAccountId") == session.binding.accountID,
              item.studioText("productId") == product.id, item.studioText("publisherId") == product.publisher,
              item.studioText("state") == product.state else { throw StudioFailure.changed }
        name = item.studioText("displayName")
        description = item.studioText("description")
        proofCommits = [:]
        sources = result.studioRows("sources").filter { $0.studioText("product_id") == product.id }
        ready = true
    }
}

private struct StudioProofFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { throw StudioFailure.file }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
