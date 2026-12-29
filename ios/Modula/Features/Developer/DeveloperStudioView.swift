import SwiftUI

/// Local drafts run on this device. The separate release flow uses server-owned products only.
/// Plain words for Studio templates and states, pure and tested.
enum DeveloperStudioLanguage {
    static func templateTitle(_ raw: String) -> String {
        switch raw {
        case "basic": "Simple pages"
        case "records": "Records you can add and edit"
        case "dashboard": "Dashboard"
        case "document": "Documents"
        case "intelligence": "On-device intelligence"
        default: raw.capitalized
        }
    }

    static func projectLine(template: String, version: String, installedHere: Bool) -> String {
        "\(templateTitle(template)) · version \(version) · \(installedHere ? "installed on this iPhone" : "local draft")"
    }
}
struct DeveloperStudioView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var studioSession: BuilderSession?
    private var builderAccount: String? { app.auth.accountChangeInFlight ? nil : app.auth.account?.accountId }
    @State private var projects: [DeveloperModuleDraft] = []
    @State private var draft = DeveloperModuleDraft.new(name: "", template: "records")
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var savedDraft: DeveloperModuleDraft?
    @State private var templateName: String?
    @State private var confirmReload = false
    private var editing: Bool { savedDraft != nil }
    @State private var issues: [String] = []
    @State private var status = ""
    @State private var showPreview = false
    @State private var previewDocument: ProductUIDocument?
    @State private var newParagraph = ""
    @State private var newFieldLabel = ""
    @State private var newFieldKind = "string"
    @State private var fieldIssue: String?
    @State private var projectQuery = ""

    var body: some View {
        Form {
            if editing {
                editor
            } else {
                if let studioSession, studioSession.binding.accountID == builderAccount {
                    BuilderSigningSection(session: studioSession)
                } else if builderAccount == nil && !app.auth.accountChangeInFlight {
                    Section("Publishing") {
                        Button { app.navigation.open(.auth(.login)) } label: {
                            Label("Sign in to Modula", systemImage: "person.crop.circle")
                        }
                        .accessibilityIdentifier("developer.signIn")
                        Text("Sign in to connect GitHub, join the Builder Programme and manage releases.")
                        NavigationLink { StudioGuideView(session: nil) } label: {
                            Label(StudioTool.guide.label, systemImage: StudioTool.guide.icon)
                        }
                        .accessibilityIdentifier("developer.guestGuide")
                            .foregroundStyle(.secondary)
                    }
                } else if builderAccount != nil {
                    Button("Reconnect Developer Studio") { Task { await bindStudioSession() } }
                }
                gallery
                creator
            }
        }
        .navigationTitle(editing ? (draft.name.isEmpty ? "Draft" : draft.name) : "Developer Studio")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if editing {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Projects") { leaveEditor() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Reload saved project", systemImage: "arrow.clockwise") {
                            confirmReload = true
                        }
                    } label: {
                        Label("Project options", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog("Discard unsaved edits?", isPresented: $confirmReload, titleVisibility: .visible) {
            Button("Reload saved project", role: .destructive) {
                let id = draft.moduleId
                resetCreator()
                reload()
                if let latest = projects.first(where: { $0.moduleId == id }) {
                    savedDraft = latest
                    draft = latest
                    refreshPreview()
                }
            }
        }
        .onAppear { reload() }
        .task(id: builderAccount) { await bindStudioSession() }
        .onChange(of: builderAccount) { _, _ in
            showPreview = false
            previewDocument = nil
        }
        .onChange(of: phase) { _, value in
            if value == .active { Task { await bindStudioSession() } }
        }
        .accessibilityIdentifier("developer.studio")
    }

    private func bindStudioSession() async {
        guard let id = builderAccount, let binding = await app.client.currentAccountBinding(), binding.accountID == id else {
            studioSession = nil
            return
        }
        guard !Task.isCancelled, builderAccount == id, await app.client.isCurrent(binding) else { return }
        studioSession = BuilderSession(client: app.client, binding: binding)
    }

    private var gallery: some View {
        Section("Projects") {
            if projects.isEmpty {
                SproutIllustrationView(illustration: .builder, height: 140)
                Text("No local drafts yet. Make one below — it lives on this iPhone and can be installed here. Nothing is submitted or published.")
                    .foregroundStyle(.secondary)
            }
            if projects.count > 4 || !projectQuery.isEmpty {
                TextField("Search drafts", text: $projectQuery)
                    .autocorrectionDisabled()
            }
            ForEach(projects.filter {
                projectQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(projectQuery)
            }) { project in
                Button {
                    draft = project
                    issues = []
                    status = ""
                    newParagraph = ""
                    newFieldLabel = ""
                    newFieldKind = "string"
                    fieldIssue = nil
                    showPreview = false
                    savedDraft = project
                    templateName = nil
                    refreshPreview()
                } label: {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(project.name).font(.headline)
                        Text(DeveloperStudioLanguage.projectLine(template: project.template, version: project.version, installedHere: app.catalogue.installedIDs.contains(project.moduleId)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("developer.project.\(project.moduleId)")
            }
        }
    }

    private var creator: some View {
        Section("Create module") {
            if !projects.isEmpty {
                Menu {
                    Button("Start fresh") { resetCreator() }
                    ForEach(projects) { project in
                        Button(project.name) {
                            resetCreator()
                            draft = project.asTemplate(named: "")
                            templateName = project.name
                        }
                    }
                } label: {
                    Label(templateName.map { "Using \($0)" } ?? "Use a project as a template", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("developer.studio.template")
                if templateName != nil {
                    Text("Copies the layout, text and fields. Your records, settings and permissions stay with the original.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            TextField("Name", text: $draft.name)
                .onChange(of: draft.name) { old, name in
                    // Suggestions follow the name only while they are still
                    // suggestions; anything you typed yourself is yours.
                    if draft.moduleId == DeveloperModuleDraft.suggestedModuleID(name: old) {
                        draft.moduleId = DeveloperModuleDraft.suggestedModuleID(name: name)
                    }
                    if draft.homeTitle == old { draft.homeTitle = name }
                    if draft.intro == "Welcome to \(old)" { draft.intro = "Welcome to \(name)" }
                    if draft.summary == "\(old) created in Modula Developer Studio." {
                        draft.summary = name.isEmpty ? "" : "\(name) created in Modula Developer Studio."
                    }
                }
            if templateName == nil {
                Picker("Starts as", selection: $draft.template) {
                    ForEach(DeveloperModuleDraft.templates, id: \.self) { template in
                        Text(DeveloperStudioLanguage.templateTitle(template)).tag(template)
                    }
                }
                .onChange(of: draft.template) { _, selected in
                    let defaults = DeveloperModuleDraft.new(name: draft.name, template: selected)
                    draft.fields = defaults.fields
                    draft.primaryAction = defaults.primaryAction
                }
            }
            DisclosureGroup("Advanced") {
                TextField("Module identifier", text: $draft.moduleId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption.monospaced())
            }
            TextField("Description", text: $draft.summary, axis: .vertical)
            TextField("Version", text: $draft.version)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save local draft") { generate(install: false) }
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("developer.studio.generate")
            if !issues.isEmpty { issueList }
        }
    }

    private var editor: some View {
        Group {
            Section("Module") {
                LabeledContent("State", value: app.catalogue.installedIDs.contains(draft.moduleId) ? "Installed on this iPhone" : "Local draft")
                LabeledContent("Starts as", value: DeveloperStudioLanguage.templateTitle(draft.template))
                LabeledContent("Version", value: draft.version)
                TextField("Home title", text: $draft.homeTitle)
                TextField("Introduction", text: $draft.intro, axis: .vertical)
                TextField("Description", text: $draft.summary, axis: .vertical)
                TextField("Primary action", text: $draft.primaryAction)
            }
            Section("Copy") {
                ForEach(draft.paragraphs.indices, id: \.self) { index in
                    TextField("Paragraph", text: $draft.paragraphs[index], axis: .vertical)
                }
                .onDelete { draft.paragraphs.remove(atOffsets: $0) }
                TextField("Add a paragraph", text: $newParagraph)
                Button("Add paragraph") {
                    let text = newParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    draft.paragraphs.append(text)
                    newParagraph = ""
                }
            }
            if ModuleProjectGenerator.usesRecords(draft) {
                Section("Record fields") {
                    ForEach($draft.fields) { $field in
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            TextField("Label", text: $field.label)
                            Text(fieldTypeLabel(field.kind)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { draft.fields.remove(atOffsets: $0) }
                    .onMove { draft.fields.move(fromOffsets: $0, toOffset: $1) }
                    EditButton()
                }
                Section("Add a field") {
                    TextField("Field label", text: $newFieldLabel)
                    Picker("Type", selection: $newFieldKind) {
                        ForEach(["string", "multilineText", "boolean", "tags"], id: \.self) { kind in
                            Text(fieldTypeLabel(kind)).tag(kind)
                        }
                    }
                    Button("Add field") { addField() }
                        .disabled(newFieldLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let fieldIssue { Text(fieldIssue).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Section("Data on this iPhone") {
                if ModuleProjectGenerator.usesRecords(draft) {
                    Label("Local records", systemImage: "internaldrive")
                    Text("Records and settings stay on this iPhone for this account. Updating keeps them. Uninstalling removes them.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Settings are saved locally for this installation.")
                }
                DisclosureGroup("Declared permissions") {
                    ForEach(ModuleProjectGenerator.permissions(draft), id: \.id) { permission in
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            Text(permission.id).font(.caption.monospaced())
                            Text(permission.reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(draft.moduleId).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Text("Review these permissions before installing. Preview data is temporary. Publishing requires a separate review.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Check and install here") {
                Button("Save and check") { generate(install: false) }
                    .accessibilityIdentifier("developer.studio.validate")
                Button("Install on this iPhone") { generate(install: true) }
                    .accessibilityIdentifier("developer.studio.install")
                Button("Build a new local version") { buildLocalVersion() }
                    .accessibilityIdentifier("developer.studio.update")
                Button("Go back to the previous local version") { rollback() }
                    .accessibilityIdentifier("developer.studio.rollback")
                Button(showPreview ? "Hide native preview" : "Preview on this device") { showPreview.toggle(); refreshPreview() }
                    .accessibilityIdentifier("developer.studio.preview")
                if !status.isEmpty {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
                if !issues.isEmpty { issueList }
            }
            if showPreview, let previewDocument {
                Section("Native preview") {
                    Text("Try your changes here. Preview records and settings disappear when you close or rebuild the preview.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // Embedded preview inside a Studio screen: the Studio keeps its tab bar.
                    ProductUIHostView(session: previewSession(previewDocument), document: previewDocument, hidesTabBar: false, studioPreview: true)
                        .id(previewDocument.sha256)
                        .frame(minHeight: 420)
                        .accessibilityIdentifier("developer.studio.native-preview")
                }
            }
        }
    }

    private var issueList: some View {
        ForEach(issues, id: \.self) { issue in
            Text(issue).font(.caption).foregroundStyle(.red)
        }
    }

    private func reload() {
        projects = DeveloperModuleStore.list()
    }

    private func fieldTypeLabel(_ kind: String) -> String {
        switch kind {
        case "string": "Text"
        case "multilineText": "Long text"
        case "boolean": "On or off"
        case "tags": "Tags"
        default: kind
        }
    }

    private func addField() {
        let label = newFieldLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        let key = label.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let id = key.isEmpty ? "field" + UUID().uuidString.prefix(8).lowercased()
            : key.first?.isLetter == true ? key : "field" + key
        guard !draft.fields.contains(where: { $0.id == id }) else {
            fieldIssue = "This field already exists. Choose a different label."
            return
        }
        fieldIssue = nil
        draft.fields.append(DeveloperField(id: id, label: label, kind: newFieldKind))
        newFieldLabel = ""
    }

    private func resetCreator() {
        savedDraft = nil
        templateName = nil
        draft = .new(name: "", template: "records")
        showPreview = false
        previewDocument = nil
        projectQuery = ""
        newParagraph = ""
        newFieldLabel = ""
        newFieldKind = "string"
        fieldIssue = nil
        issues = []
        status = ""
    }

    private func generate(install: Bool) {
        do {
            guard !app.auth.accountChangeInFlight else { throw StudioFailure.changed }
            if (install || savedDraft == nil), let product = app.catalogue.product(draft.moduleId),
               product.betaClassification != "local-development" {
                throw DeveloperModuleError.invalid(["This identifier belongs to a catalogue product. Use a different local identifier."])
            }
            let generated = try DeveloperModuleStore.save(draft, replacing: savedDraft)
            savedDraft = draft
            issues = []
            status = "Saved on this iPhone · version \(draft.version) · build \(generated.frontendSha256.prefix(12))"
            refreshPreview()
            reload()
            if install {
                let account = builderAccount
                let selected = draft
                Task { await installCurrent(selected, for: account) }
            }
        } catch {
            issues = [error.localizedDescription]
            status = ""
        }
    }

    /// A local build, named as one. It submits nothing, publishes nothing
    /// and writes no marketing copy into your module.
    private func buildLocalVersion() {
        let original = draft.version
        let next = draft.bumpedVersion()
        guard next != original else {
            issues = ["Choose a new version before building."]
            return
        }
        draft.version = next
        generate(install: true)
        if !issues.isEmpty { draft.version = original }
    }

    /// Leaving never silently drops edits: a valid draft is saved first,
    /// an invalid one stays open with the reasons in front of you.
    private func leaveEditor() {
        let problems = ModuleProjectGenerator.validate(draft)
        guard problems.isEmpty else {
            issues = problems
            status = "This draft has not been saved — fix the points below, or keep editing."
            ModulaFeedback.play(.error)
            return
        }
        generate(install: false)
        guard issues.isEmpty else { return }
        resetCreator()
        reload()
    }

    private func installCurrent(_ selected: DeveloperModuleDraft, for owner: String?) async {
        guard builderAccount == owner, !app.auth.accountChangeInFlight, draft == selected else { return }
        let account = owner ?? "local-dev"
        app.runtime.setAccount(account)
        app.catalogue.accountID = account
        app.catalogue.localDevRoots = [DeveloperModuleStore.devRoot()]
        app.catalogue.mergeLocalDevModules()
        let permissions = ModuleProjectGenerator.permissions(draft).map(\.id)
        let installed = await app.catalogue.installLocalDevelopment(draft.moduleId, permissions: permissions, version: draft.version)
        guard builderAccount == owner, !app.auth.accountChangeInFlight, draft == selected else { return }
        if installed == true {
            status = "Installed \(draft.version). Open it from Product Hub or the button below."
            app.navigation.open(.module(draft.moduleId, localPath: nil))
        } else {
            issues = [app.catalogue.lifecycleErrors[draft.moduleId] ?? "Install did not activate."]
        }
    }

    private func rollback() {
        let account = app.auth.account?.accountId ?? app.catalogue.accountID ?? "local-dev"
        do {
            let restored = try app.catalogue.activation?.rollback(accountID: account, moduleId: draft.moduleId, reason: "developer-studio")
            status = restored.map { "Restored \($0.version)" } ?? "No previous good release."
        } catch {
            issues = [error.localizedDescription]
        }
    }

    private func refreshPreview() {
        let generated = ModuleProjectGenerator.generate(draft)
        guard generated.issues.isEmpty,
              let document = try? ProductUIDocument.parse(data: generated.frontend, productId: draft.moduleId, version: draft.version) else {
            previewDocument = nil
            issues = generated.issues.isEmpty ? ["This preview could not be opened. Check the project and try again."] : generated.issues
            return
        }
        previewDocument = document
    }

    private func previewSession(_ document: ProductUIDocument) -> ModuleSession {
        let manifest = ModuleManifest(
            id: draft.moduleId, name: draft.name, version: draft.version, runtime: "declarative",
            entry: "product-ui", permissions: ModuleProjectGenerator.permissions(draft).map(\.id),
            minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: [ModuleProjectGenerator.recordType(draft)]
        )
        let session = ModuleSession(
            manifest: manifest,
            environment: ModuleEnvironment(colorScheme: colorScheme == .dark ? "dark" : "light", oled: false, reduceMotion: reduceMotion, textScale: 1)
        )
        session.runtimeKind = .declarativeProductUI
        session.state = .ready
        session.productUI = document
        return session
    }
}
