import SwiftUI
import SafariServices
import UniformTypeIdentifiers

private struct StudioGitHubAuthorization: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: StudioGitHub.deviceURL)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct StudioGitHubView: View {
    let session: BuilderSession
    var onSelect: ((StudioGitHub.Repository) -> Void)?
    var onImport: (([StudioPackage], StudioGitHub.Repository) -> Void)?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private let github = StudioGitHub()
    @State private var action = StudioAction()
    @State private var login: String?
    @State private var repos: [StudioGitHub.Repository] = []
    @State private var search = ""
    @State private var address = ""
    @State private var publicOwner = ""
    @State private var pending: StudioGitHub.Pending?
    @State private var authorizing = false
    @State private var work: Task<Void, Never>?
    @State private var error: String?
    @State private var confirmingDisconnect = false
    @State private var selected: StudioGitHub.Repository?
    @State private var products: [StudioPackage] = []

    private var matches: [StudioGitHub.Repository] {
        search.isEmpty ? repos : repos.filter { $0.fullName.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        StudioPage(session: session, tool: .publishing, action: action, title: "GitHub") {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.circle")
                        .accessibilityIdentifier("studio.github.error")
                }
            }
            account
            if pending == nil {
                if work != nil { ProgressView("Checking GitHub…") }
                if let selected {
                    selection(selected)
                } else {
                    repositoryBrowser
                }
            }
        }
        .onAppear { if work == nil && pending == nil { reload() } }
        .onDisappear { if !authorizing { cancel() } }
        .onChange(of: app.auth.account?.accountId) { _, _ in reset() }
        .onChange(of: app.auth.accountChangeInFlight) { _, changing in if changing { reset() } }
        .sheet(isPresented: $authorizing) { StudioGitHubAuthorization().ignoresSafeArea() }
        .confirmationDialog("Disconnect GitHub on this iPhone?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                start {
                    try await session.client.disconnectStudioGitHub(session.binding)
                    clearAccount()
                }
            }
        } message: {
            Text("This clears the saved sign-in. Manage or revoke GitHub App access in GitHub settings. Product sources and signing grants stay unchanged.")
        }
    }

    @ViewBuilder private var repositoryBrowser: some View {
        if !repos.isEmpty {
            Section("Repositories") {
                StudioField("Filter by owner or name", $search)
                if matches.isEmpty { Text("No matching repositories.").foregroundStyle(.secondary) }
                ForEach(matches) { repo in
                    Button { choose(repo.fullName, expected: repo) } label: { row(repo) }
                }
            }
            .disabled(work != nil)
        }
        if login == nil {
            Section("Browse public projects") {
                StudioField("GitHub user or organization", $publicOwner)
                Button("Show public repositories") {
                    let owner = publicOwner
                    start {
                        selected = nil
                        products = []
                        search = ""
                        repos = []
                        let entries = try await github.publicRepositories(owner: owner)
                        try await checkSession()
                        repos = entries
                        if entries.isEmpty { error = "No active public repositories found." }
                    }
                }
                .disabled(work != nil || publicOwner.isEmpty)
                .accessibilityIdentifier("studio.github.browse")
            }
        }
        Section {
            StudioField("owner/repository or GitHub URL", $address)
            Button("Look up repository") { choose(address) }
                .disabled(work != nil || (try? StudioInput.repository(address)) == nil)
                .accessibilityIdentifier("studio.github.lookup")
        } header: {
            Text(login == nil ? "Public repository" : "Find by address")
        } footer: {
            Text("The lookup reads repository details and the default branch. It never runs project code or changes GitHub.")
        }
    }

    @ViewBuilder private var account: some View {
        if let pending {
            Section {
                Text("Use this code on GitHub").font(.headline)
                if phase == .active {
                    Text(pending.userCode).font(.system(.title, design: .monospaced))
                        .accessibilityIdentifier("studio.github.code")
                }
                Button("Copy code and open GitHub") {
                    guard pending.expires > Date() else {
                        cancel()
                        error = StudioGitHub.Failure.expired.localizedDescription
                        return
                    }
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: pending.userCode]],
                                                  options: [.localOnly: true, .expirationDate: pending.expires])
                    authorizing = true
                }
                Button("Cancel sign-in", role: .cancel) { cancel() }
            } footer: {
                Text("Only enter the code at github.com/login/device for a sign-in you started. Check the app name and permissions. Return here after authorizing.")
            }
        } else if let login {
            Section {
                Label("@\(login)", systemImage: "checkmark.circle")
                Button("Refresh repositories") { reload() }
                Link("Manage repository access", destination: StudioGitHub.installationsURL)
                Link("GitHub account settings", destination: StudioGitHub.settingsURL)
                Button("Disconnect GitHub", role: .destructive) { confirmingDisconnect = true }
            } header: {
                Text("Connected account")
            } footer: {
                Text(repos.isEmpty ? "Give the GitHub App access to a repository, then refresh. Archived and disabled repositories are hidden." :
                     "Only repositories shared with the GitHub App appear. Signing still requires source verification.")
            }
            .disabled(work != nil)
        } else {
            Section {
                if github.clientID.isEmpty {
                    Label("GitHub sign-in isn’t configured in this build.", systemImage: "info.circle")
                    Text("You can still look up a public repository or enter a source manually.")
                } else {
                    Button { connect() } label: { Label("Sign in to GitHub", systemImage: "person.badge.key") }
                        .accessibilityIdentifier("studio.github.signIn")
                        .disabled(work != nil)
                }
            } footer: {
                Text("Your Modula account stays signed in. GitHub access is saved on this iPhone until it expires, you disconnect or you sign out of Modula.")
            }
        }
    }

    private func row(_ repo: StudioGitHub.Repository) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Label(repo.fullName, systemImage: repo.isPrivate ? "lock" : "book.closed").font(.headline)
            Text((repo.isPrivate ? "Private" : "Public") + " · " + repo.branch)
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func selection(_ repo: StudioGitHub.Repository) -> some View {
        Section("Selected repository") {
            row(repo)
            Button("Choose another repository") { selected = nil; products = []; error = nil }
            if let onSelect {
                Button("Use this repository") {
                    start {
                        let current = try await withAccess { try await github.resolve(repo.fullName, using: $0, expected: repo) }
                        try await checkSession()
                        onSelect(current)
                        dismiss()
                    }
                }
            } else if products.isEmpty {
                Button("Read modula.product.json") {
                    start {
                        let items = try await withAccess { try await github.manifests(for: repo, using: $0) }
                        try await checkSession()
                        products = items
                        if let onImport { onImport(items, repo); dismiss() }
                    }
                }
            } else {
                ForEach(products) { item in
                    NavigationLink {
                        StudioCreateProductView(session: session, initial: item, initialSource: repo)
                    } label: {
                        Label("Prepare \(item.name) · \(item.version)", systemImage: "shippingbox")
                    }
                }
                Text("The next step creates a private draft only after your confirmation.")
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(work != nil)
    }

    private func checkSession() async throws {
        try Task.checkCancellation()
        guard await session.client.isCurrent(session.binding) else { throw StudioFailure.account }
    }

    private func credential() async throws -> StudioGitHub.Credential? {
        let saved = try await session.client.studioGitHubCredential(session.binding, clientID: github.clientID)
        guard login == saved?.login else { throw StudioGitHub.Failure.expired }
        return saved
    }

    private func withAccess<T: Sendable>(_ operation: (StudioGitHub.Credential?) async throws -> T) async throws -> T {
        let link = try await credential()
        do {
            let result = try await operation(link)
            try await checkSession()
            guard try await credential() == link else { throw StudioGitHub.Failure.changed }
            return result
        } catch StudioGitHub.Failure.expired {
            if let link { try await session.client.disconnectStudioGitHub(session.binding, ifMatching: link) }
            throw StudioGitHub.Failure.expired
        }
    }

    private func choose(_ name: String, expected: StudioGitHub.Repository? = nil) {
        selected = nil
        products = []
        start {
            let item = try await withAccess { try await github.resolve(name, using: $0, expected: expected) }
            try await checkSession()
            selected = item
            address = ""
        }
    }

    private func connect() {
        start {
            let device = try await github.begin()
            try await checkSession()
            pending = device
            let link = try await github.authorize(device)
            try await checkSession()
            try await session.client.linkStudioGitHub(link, for: session.binding)
            pending = nil
            authorizing = false
            selected = nil
            products = []
            try await load(link)
        }
    }

    private func reload() {
        start {
            let saved = try await session.client.studioGitHubCredential(session.binding, clientID: github.clientID)
            try await checkSession()
            clearAccount()
            if let saved { try await load(saved) }
        }
    }

    private func load(_ link: StudioGitHub.Credential) async throws {
        login = link.login
        do {
            let entries = try await github.repositories(link)
            try await checkSession()
            guard try await credential() == link else { throw StudioGitHub.Failure.changed }
            repos = entries
        } catch let problem as StudioGitHub.Failure where problem == .expired || problem == .changed {
            try await session.client.disconnectStudioGitHub(session.binding, ifMatching: link)
            clearAccount()
            throw problem
        }
    }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        error = nil
        work = Task {
            defer {
                if !Task.isCancelled {
                    work = nil
                    pending = nil
                    authorizing = false
                }
            }
            do {
                try await checkSession()
                try await operation()
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? StudioGitHub.Failure {
                    self.error = failure.localizedDescription
                    if failure == .expired { clearAccount() }
                } else if let failure = error as? StudioFailure {
                    self.error = failure.localizedDescription
                } else {
                    self.error = "Can’t access the connection. Unlock your iPhone and reopen Developer Studio."
                }
            }
        }
    }

    private func cancel() {
        work?.cancel()
        work = nil
        pending = nil
        authorizing = false
    }

    private func clearAccount() {
        login = nil
        publicOwner = ""
        repos = []
        search = ""
        address = ""
        products = []
        selected = nil
    }

    private func reset() { cancel(); clearAccount(); error = nil }
}
