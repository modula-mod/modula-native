import SwiftUI

/// A destination is always opened with the session that rendered the link.
/// A menu selection cannot establish a new session or confer a role.
struct StudioDestination: View {
    let session: BuilderSession
    let tool: StudioTool

    @ViewBuilder var body: some View {
        switch tool {
        case .overview: BuilderWorkspaceView(session: session)
        case .programme: StudioProgrammeView(session: session)
        case .publishing: StudioPublishingHome(session: session)
        case .packages: StudioPackagesView(session: session)
        case .codes: StudioCodesView(session: session)
        case .accounts, .builders, .grants, .approval, .recovery:
            StudioOperatorView(session: session, tool: tool)
        case .verification: StudioVerificationView(session: session)
        case .security: StudioSecurityView(session: session)
        case .guide: StudioGuideView(session: session)
        }
    }
}

struct StudioLink: View {
    let session: BuilderSession
    let tool: StudioTool
    var title: String?
    var showHint = false
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if app.auth.account?.accountId == session.binding.accountID,
           !app.auth.accountChangeInFlight, tool.visible(to: app.auth.account?.primaryHandle ?? "") {
            NavigationLink {
                StudioDestination(session: session, tool: tool)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(title ?? tool.label).font(showHint ? .headline : .body)
                        if showHint {
                            Text(tool.hint).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } icon: { Image(systemName: tool.icon) }
            }
            .accessibilityIdentifier("studio.\(tool.rawValue)")
        }
    }
}

struct StudioWorkspaceMenu: ViewModifier {
    let session: BuilderSession
    let tool: StudioTool
    let enabled: Bool
    @Environment(AppEnvironment.self) private var app
    @State private var destination: StudioTool?
    @State private var confirmSignOut = false

    func body(content: Content) -> some View {
        let handle = app.auth.account?.primaryHandle ?? ""
        @Bindable var appearance = app.appearance
        content
            .toolbar {
                if enabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Section("@\(handle)") {
                                ForEach(StudioTool.sections(for: handle)) { item in
                                    Button { destination = item } label: {
                                        Label(item.label, systemImage: item == tool ? "checkmark" : item.icon)
                                    }
                                    .accessibilityIdentifier("studio.menu.\(item.rawValue)")
                                }
                            }
                            Button { destination = .guide } label: {
                                Label(StudioTool.guide.label, systemImage: StudioTool.guide.icon)
                            }
                            Divider()
                            Picker("App appearance", selection: $appearance.theme) {
                                Text("System").tag(AppearanceStore.Theme.system)
                                Text("Light").tag(AppearanceStore.Theme.light)
                                Text("Dark").tag(AppearanceStore.Theme.dark)
                            }
                            .pickerStyle(.menu)
                            Button(role: .destructive) { confirmSignOut = true } label: {
                                Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                            .disabled(app.auth.busy)
                        } label: { Label("Workspace menu", systemImage: "line.3.horizontal") }
                        .accessibilityIdentifier("studio.menu")
                        .confirmationDialog("Sign out of Modula?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                            Button("Sign out", role: .destructive) {
                                Task {
                                    guard enabled, !app.auth.busy, !app.auth.accountChangeInFlight,
                                          await session.client.isCurrent(session.binding),
                                          app.auth.account?.accountId == session.binding.accountID else { return }
                                    await app.performSignOut()
                                }
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Developer Studio shares your app session. This signs you out on this device and clears local test imports.")
                        }
                    }
                }
            }
            .navigationDestination(item: $destination) { target in
                StudioDestination(session: session, tool: target)
            }
    }
}

struct BuilderWorkspaceView: View {
    @Environment(AppEnvironment.self) private var app
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var activity: StudioActivity?
    private var handle: String { app.auth.account?.primaryHandle ?? "" }

    var body: some View {
        StudioPage(session: session, tool: .overview, action: action) {
            Section {
                if let activity {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), alignment: .leading)],
                              alignment: .leading, spacing: ModulaSpacing.md) {
                        metric("Products", activity.products)
                        metric("Builds", activity.builds)
                        metric("Releases", activity.releases)
                        metric("Pending reviews", activity.pendingReviews)
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                    LabeledContent("Profile", value: activity.profile?.capitalized ?? "Missing")
                    LabeledContent("Programme", value: activity.programme?.capitalized ?? "Not enrolled")
                    StudioLink(session: session, tool: activity.destination, title: activity.next)
                }
                Button { Task { await refresh() } } label: {
                    Label("Refresh activity", systemImage: "arrow.clockwise")
                }
            } header: {
                Text("My publishing")
            } footer: {
                Text("@\(handle)")
            }
            Section("Quick actions") {
                if activity?.destination != .publishing {
                    StudioLink(session: session, tool: .publishing, showHint: true)
                }
                ForEach(StudioTool.shortcuts(for: handle)) { tool in
                    StudioLink(session: session, tool: tool, showHint: true)
                }
                StudioLink(session: session, tool: .guide, title: "Read the guide")
            }
        }
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func metric(_ label: String, _ count: Int?) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(count?.formatted() ?? "—").font(.title2.weight(.semibold)).monospacedDigit()
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }

    private func refresh() async {
        await action.run {
            activity = nil
            let snapshot = try await session.read("/v1/developer/board")
            try Task.checkCancellation()
            activity = try StudioActivity(snapshot, account: session.binding.accountID)
        }
    }
}

struct StudioGuideView: View {
    let session: BuilderSession?
    @Environment(AppEnvironment.self) private var app
    @State private var action = StudioAction()
    @State private var kind = StudioGuide.Kind.module
    @State private var role = StudioGuide.Role.all
    @State private var query = ""

    var body: some View {
        Group {
            if let session {
                StudioPage(session: session, tool: .guide, action: action) { stepsContent }
            } else {
                Form {
                    Button { app.navigation.open(.auth(.login)) } label: {
                        Label("Sign in to Modula", systemImage: "person.crop.circle")
                    }
                    stepsContent
                }
                .navigationTitle(StudioTool.guide.label)
            }
        }
        .searchable(text: $query, prompt: "Search steps")
    }

    @ViewBuilder private var stepsContent: some View {
        Section("What are you releasing?") {
            Picker("Product type", selection: $kind) {
                ForEach(StudioGuide.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .accessibilityIdentifier("studio.guide.kind")
            Text(kind.detail).font(.subheadline).foregroundStyle(.secondary)
            if let session {
                StudioLink(session: session, tool: .publishing, title: "Load a product")
                StudioLink(session: session, tool: .packages, title: "Check or download files")
            }
        }
        Section {
            Picker("Filter by role", selection: $role) {
                ForEach(StudioGuide.Role.allCases.filter { $0 != .everyone }, id: \.self) {
                    Text($0.rawValue).tag($0)
                }
            }
            .accessibilityIdentifier("studio.guide.role")
        } footer: {
            Text("Only actions available to your account appear below.")
        }
        let steps = StudioGuide.steps(role: role, query: query)
        if steps.isEmpty {
            ContentUnavailableView.search(text: query)
            Button("Show all steps") { role = .all; query = "" }
        }
        ForEach(steps) { step in
            Section {
                Text(step.title).font(.headline)
                Text(step.detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let session { StudioLink(session: session, tool: step.tool, title: step.action) }
                #if DEBUG
                if step.offersLocalImport, session != nil {
                    NavigationLink("Local RN import") { RNLocalImportHarnessView() }
                }
                #endif
            } header: {
                Text("\(step.id.formatted()) · \(step.role.rawValue)")
            }
            .accessibilityIdentifier("studio.guide.step.\(step.id)")
        }
    }
}
