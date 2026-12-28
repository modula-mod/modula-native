import SwiftUI
import Observation
import SafariServices
import UniformTypeIdentifiers

/// The website's account is independent of the app's. Safari owns its session,
/// file picker and downloads. Never inject cookies, bearer tokens or JS.
private struct SigningBrowser: UIViewControllerRepresentable {
    let tool: StudioTool

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: tool.consoleURL)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct StudioBrowserButton: View {
    let tool: StudioTool
    var title: String?
    @State private var show = false

    var body: some View {
        Button { show = true } label: {
            Label(title ?? "\(tool.label) on sign.modula.digital", systemImage: "safari")
        }
        .sheet(isPresented: $show) { SigningBrowser(tool: tool).ignoresSafeArea() }
    }
}

@MainActor @Observable final class StudioAction {
    private(set) var busy = false
    private(set) var message: String?
    private(set) var failed = false

    func run(_ notice: String? = nil, _ action: @MainActor () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        failed = false
        message = nil
        defer { busy = false }
        do {
            try await action()
            if !Task.isCancelled { message = notice }
        } catch is CancellationError {
            return
        } catch {
            failed = true
            message = (error as? StudioGitHub.Failure)?.errorDescription ??
                (error as? StudioFailure)?.errorDescription ?? (error as? APIError)?.userFacingMessage ??
                "Couldn’t confirm the request. Refresh before trying again."
        }
    }
}

struct StudioPage<Content: View>: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var phase
    let session: BuilderSession
    let tool: StudioTool
    let action: StudioAction
    var title: String?
    @ViewBuilder var content: () -> Content
    @State private var current = false

    private var allowed: Bool {
        current && !app.auth.accountChangeInFlight &&
        app.auth.account?.accountId == session.binding.accountID &&
        tool.visible(to: app.auth.account?.primaryHandle ?? "")
    }

    var body: some View {
        Form {
            if allowed {
                if action.busy { ProgressView("Checking…") }
                if let message = action.message {
                    Label(message, systemImage: action.failed ? "exclamationmark.circle" : "checkmark.circle")
                        .accessibilityIdentifier("studio.result")
                }
                content()
                Section {
                    StudioBrowserButton(tool: tool)
                } footer: {
                    Text("The website opens here in Safari with a separate sign-in. Check the account before making changes.")
                }
            } else {
                Text("Checking your session. If the account changed, reopen Developer Studio.")
            }
        }
        .disabled(action.busy || phase != .active)
        .privacySensitive()
        .navigationTitle(title ?? tool.label)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(StudioWorkspaceMenu(session: session, tool: tool,
                                      enabled: allowed && phase == .active && !action.busy))
        .task(id: phase) {
            if phase == .active { current = await session.client.isCurrent(session.binding) }
        }
    }
}

struct StudioField: View {
    let name: String
    @Binding var text: String

    init(_ name: String, _ text: Binding<String>) {
        self.name = name
        _text = text
    }

    var body: some View {
        TextField(name, text: $text)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .accessibilityLabel(name)
    }
}

struct StudioValue: View {
    let label: String
    let value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }
}

struct StudioPackageReview: View {
    let session: BuilderSession
    let item: StudioPackage

    var body: some View {
        if let report = item.readiness {
            LabeledContent("Channel", value: report.channel)
            #if DEBUG
            if let copy = item.localCopy {
                NavigationLink {
                    RNLocalImportHarnessView(copy: copy, forAccount: session.binding.accountID)
                } label: {
                    Label("Test on this iPhone", systemImage: "play.circle")
                }
                .accessibilityIdentifier("studio.packages.test")
                Text("Review the iOS bundle and permissions before importing. You can remove this private copy in Local RN import.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if report.privateDevelopment {
                Text("Local testing supports private modules and panels with a three-part version, no backend and at most their own settings.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            #endif
            DisclosureGroup {
                if report.issues.isEmpty {
                    Label("Local checks passed", systemImage: "checkmark.circle")
                } else {
                    ForEach(report.issues, id: \.rawValue) { issue in
                        Label(issue.hint, systemImage: "circle")
                    }
                }
                Text("The server checks repository control, device evidence, activation, grants and approval separately.")
                    .font(.footnote).foregroundStyle(.secondary)
            } label: {
                LabeledContent("Beta from main", value: report.issues.isEmpty ? "Checked" : "\(report.issues.count) to fix")
            }
            .accessibilityIdentifier("studio.packages.beta-checks")
        }
    }
}

struct StudioPublishingHome: View {
    @Environment(AppEnvironment.self) private var app
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var board: JSONValue?
    @State private var search = ""
    @State private var grants: [JSONValue] = []
    private var handle: String { app.auth.account?.primaryHandle ?? "" }
    private var products: [BuilderProduct]? {
        board.flatMap { BuilderProduct.owned(on: $0, by: session.binding.accountID) }
    }
    var body: some View {
        StudioPage(session: session, tool: .publishing, action: action) {
            Section {
                NavigationLink { StudioProgrammeView(session: session) } label: {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Label("Builder Programme", systemImage: StudioTool.programme.icon).font(.headline)
                        Text(status).foregroundStyle(.secondary).font(.subheadline)
                    }
                }
                if products != nil {
                    NavigationLink { StudioCreatorView(session: session) } label: {
                        Label("Create a module or panel", systemImage: "square.and.pencil")
                    }.accessibilityIdentifier("studio.creator")
                    NavigationLink { StudioCreateProductView(session: session) } label: {
                        Label("Add a product or import a manifest", systemImage: "doc.badge.plus")
                    }.accessibilityIdentifier("studio.publishing.add")
                }
            } header: { Text("@\(handle)") }
            if let products {
                let matches = StudioOverview.filter(products, search: search)
                Section("Products and source control") {
                    if products.isEmpty {
                        Text("Add your first product to start a release.")
                    } else if matches.isEmpty {
                        Button("Clear product search") { search = "" }
                    }
                    ForEach(matches) { product in
                        NavigationLink { BuilderReleaseView(session: session, product: product) } label: {
                            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                Text(product.name).font(.headline)
                                Text("\(product.visibility.capitalized) · \(product.state.capitalized)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text(nextStep(product)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let board, let counts = StudioOverview(board, account: session.binding.accountID) {
                Section {
                    DisclosureGroup("Board activity") {
                        LabeledContent("Builds", value: counts.builds.formatted())
                        LabeledContent("Releases", value: counts.releases.formatted())
                        LabeledContent("Pending reviews", value: counts.reviews.formatted())
                        LabeledContent("Active testers", value: counts.testers.formatted())
                        NavigationLink("Download installed packages") { StudioDownloadsView(session: session) }
                    }
                }
            }
            Section("Source control") {
                NavigationLink { StudioGitHubView(session: session) } label: {
                    Label("GitHub repositories", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .accessibilityIdentifier("studio.github")
            }
            Section("Release jobs") {
                if let products, !products.isEmpty {
                    StudioOpenJobView(session: session, products: products, action: action)
                }
                StudioLink(session: session, tool: .packages, title: "Check release files")
                StudioLink(session: session, tool: .codes)
                StudioLink(session: session, tool: .recovery)
                Button { Task { await refresh() } } label: { Label("Refresh workspace", systemImage: "arrow.clockwise") }
            }
        }
        .searchable(text: $search, prompt: "Search my products or status")
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private var status: String {
        guard let board else { return "Check your profile and membership" }
        guard board["profile"]?["status"]?.string == "ACTIVE" else { return "Set up your developer profile" }
        return board["programme"]?["state"]?.string?.capitalized ?? "Submit enrolment"
    }

    private func nextStep(_ product: BuilderProduct) -> String {
        guard product.state == "ACTIVE" else { return "Review the source and activation request" }
        guard product.grant(in: .array(grants)) != nil else { return "Check signing access" }
        return product.visibility == "PUBLIC" ? "Select a release to review" : "Check distribution eligibility"
    }

    private func refresh() async {
        await action.run {
            board = nil
            grants = []
            let snapshot = try await session.read("/v1/developer/board")
            if let id = snapshot["profile"]?["accountId"]?.string, id != session.binding.accountID {
                throw StudioFailure.account
            }
            board = snapshot
            if products != nil { grants = try await session.read("/v1/developer/signing-grants").array ?? [] }
        }
    }
}

struct StudioPackagesView: View {
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var picking = false
    @State private var result: StudioPackage?

    var body: some View {
        StudioPage(session: session, tool: .packages, action: action) {
            Section {
                Button { result = nil; picking = true } label: {
                    Label("Choose package", systemImage: "doc.badge.plus")
                }
                .accessibilityIdentifier("studio.packages.pick")
            } header: { Text("Check a React Native package") } footer: {
                Text("Choose a .modula or .tgz file up to 50 MB. This check stays on this device. It doesn’t run, install or upload the code.")
            }
            if let item = result, let digest = item.archiveHash {
                Section(item.name + " · " + item.version) {
                    Label("Three bundle digests match · \(item.checkedFiles) files checked", systemImage: "checkmark.circle")
                    StudioValue(item.runtime, item.id)
                    ForEach(item.bundles, id: \.platform) { bundle in
                        LabeledContent(bundle.platform, value: "\(bundle.size) bytes")
                    }
                    StudioPackageReview(session: session, item: item)
                    StudioValue("Package SHA-256", digest)
                    StudioValue("Bundle set SHA-256", item.bundleHash)
                    Text("File consistency only. Publisher, signature and installation are unverified.")
                    NavigationLink("Prepare a private draft") { StudioCreateProductView(session: session, initial: item) }
                    Button("Clear result") { result = nil }
                }
            }
            Section("Distribution") {
                NavigationLink { StudioDistributionView(session: session) } label: {
                    Label("Check provenance and device", systemImage: "doc.text.magnifyingglass")
                }
                NavigationLink { StudioDownloadsView(session: session) } label: {
                    Label("Download installed packages", systemImage: "arrow.down.doc")
                }
                #if DEBUG
                NavigationLink("Local RN import") { RNLocalImportHarnessView() }
                #endif
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { selection in
            guard case .success(let url) = selection else { return }
            Task {
                await action.run {
                    let files = try await StudioPackage.read(url)
                    guard files.count == 1, let file = files.first, file.archiveHash != nil else { throw StudioFailure.package }
                    result = file
                }
            }
        }
    }
}

struct StudioSecurityView: View {
    let session: BuilderSession
    @Environment(\.scenePhase) private var phase
    @State private var action = StudioAction()
    @State private var code = ""
    @State private var setup = false

    var body: some View {
        StudioPage(session: session, tool: .security, action: action) {
            Section("Authenticator") {
                Button("Set up an authenticator") { setup = true }
                SecureField("Six-digit code", text: $code)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                Button("Confirm identity") {
                    let value = code
                    code = ""
                    Task {
                        await action.run("Identity confirmed. Return to your task and retry it.") {
                            let response = try await session.studioWrite("/v1/auth/step-up/totp", ["code": .string(value)])
                            guard response["stepUp"]?.bool == true, response["authenticationStrength"]?.string == "strong"
                            else { throw StudioFailure.account }
                        }
                    }
                }
                .disabled(code.wholeMatch(of: /[0-9]{6}/) == nil)
            }
        }
        .sheet(isPresented: $setup) { TOTPSetupSheet(expectedAccount: session.binding) { setup = false } }
        .onChange(of: phase) { _, value in if value == .background { code = "" } }
    }
}
