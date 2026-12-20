import SwiftUI

struct IntelligenceSettingsHost: View {
    let route: IntelligenceSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            IntelligenceSettingsRootView()
        case .models:
            IntelligenceModelsSettingsView()
        case .knowledge:
            IntelligenceKnowledgeSettingsView()
        case .privacy:
            IntelligencePrivacySettingsView()
        case .tools:
            IntelligenceToolsSettingsView()
        case .missions:
            IntelligenceMissionsView()
        }
    }
}

struct IntelligenceSettingsRootView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var library = NodusLibrarySnapshot()
    @State private var memory = NodusMemorySnapshot()
    @State private var knowledge = NodusKnowledgeSnapshot()
    @State private var providerLine = "Checking on-device providers"
    @State private var promptTitle = ""
    @State private var promptBody = ""
    @State private var promptError: String?

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Intelligence",
                subtitle: providerLine,
                symbol: "brain", showsTitle: false)
            SproutIllustrationView(illustration: .ai, height: 148)
            NodusModelSettingsCard()
            SettingsGroup(title: "Chat") {
                VStack(spacing: 0) {
                    ModulaListRow(title: "Open \(IntelligenceChatIdentity.title)", subtitle: "Local chat, projects, and prompts", symbol: "bubble.left.and.bubble.right", action: {
                        PresentationCoordinator.present(.intelligenceChat, in: app.navigation)
                    }, style: .settingsTile)
                    SettingsDivider()
                    labeled("Projects", value: "\(library.projects.filter { !$0.archived }.count)")
                    SettingsDivider()
                    labeled("Folders", value: "\(library.folders.count)")
                    SettingsDivider()
                    labeled("Saved prompts", value: "\(library.prompts.count)")
                    SettingsDivider()
                    labeled("Important chats", value: "\(library.placements.filter(\.important).count)")
                }
            }
            SettingsGroup(title: "Saved prompts", subtitle: "Inserted into the composer. Stored on this iPhone.") {
                VStack(alignment: .leading, spacing: 10) {
                    if library.prompts.isEmpty {
                        Text("No saved prompts yet.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(library.prompts) { prompt in
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(prompt.title).font(.body.weight(.medium))
                            Text(prompt.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contextMenu {
                            Button("Delete", role: .destructive) {
                                Task {
                                    do {
                                        library = try await app.nodusConversationStore.deletePrompt(id: prompt.id)
                                        promptError = nil
                                    } catch {
                                        promptError = "That prompt could not be deleted, so it is still saved."
                                    }
                                }
                            }
                        }
                    }
                    if let promptError {
                        Text(promptError).font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.intelligence.prompt-error")
                    }
                    TextField("Title", text: $promptTitle).frame(minHeight: 44)
                    TextField("Prompt", text: $promptBody, axis: .vertical).lineLimit(2 ... 5)
                    Button("Save prompt") {
                        Task {
                            do {
                                library = try await app.nodusConversationStore.savePrompt(title: promptTitle, body: promptBody, projectID: nil)
                                // Cleared only once the prompt is actually
                                // stored; a refused write keeps the typing.
                                promptTitle = ""
                                promptBody = ""
                                promptError = nil
                            } catch {
                                promptError = "That prompt could not be saved on this iPhone. Your typing is still here."
                            }
                        }
                    }
                    .disabled(promptBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(ModulaSpacing.sm)
            }
            SettingsGroup(title: "Personal memory", subtitle: "Confirmed local Personal memory. Not model training. A Specialist casebook is never counted or shown here.") {
                VStack(spacing: 0) {
                    labeled("Active", value: "\(memory.items(in: .personal).filter(\.active).count)")
                    SettingsDivider()
                    labeled("Disabled", value: "\(memory.items(in: .personal).filter { !$0.active }.count)")
                    if memory.items(in: .personal).isEmpty {
                        Text("No stored memory.").font(.subheadline).foregroundStyle(.secondary).padding(ModulaSpacing.sm)
                    } else {
                        ForEach(memory.items(in: .personal).prefix(6), id: \.partitionScopedID) { item in
                            SettingsDivider()
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text(item.text).font(.subheadline).lineLimit(2)
                                Text(item.active ? item.kind.displayName : "Disabled").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, ModulaSpacing.sm)
                            .padding(.vertical, ModulaSpacing.xs)
                        }
                    }
                }
            }
            SettingsGroup(title: "Models, knowledge and privacy") {
                VStack(spacing: 0) {
                    ModulaListRow(title: "Models", subtitle: "Registered providers on this device", symbol: "cpu", action: {
                        app.navigation.open(.settings(.intelligence(.models)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Knowledge", subtitle: "\(knowledge.collections.count) collections on this iPhone", symbol: "books.vertical", action: {
                        app.navigation.open(.settings(.intelligence(.knowledge)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Privacy", subtitle: "Local-only policy", symbol: "hand.raised.fill", action: {
                        app.navigation.open(.settings(.intelligence(.privacy)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Tools", subtitle: "Registered tool descriptors", symbol: "wrench.and.screwdriver", action: {
                        app.navigation.open(.settings(.intelligence(.tools)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Missions & approvals", subtitle: "Governed missions and approval queue", symbol: "checkmark.seal", action: {
                        PresentationCoordinator.present(.intelligenceMissions, in: app.navigation)
                    }, style: .settingsTile)
                }
            }
        }
        .navigationTitle("Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .accessibilityIdentifier("settings.intelligence")
    }

    private func labeled(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .font(.body)
        .padding(.horizontal, ModulaSpacing.sm)
        .frame(minHeight: 44)
    }

    private func refresh() async {
        library = await app.nodusConversationStore.librarySnapshot()
        memory = await app.nodusMemoryStore.snapshot()
        knowledge = await app.nodusKnowledgeStore.snapshot()
        let providers = await app.intelligence.providers.allProviders()
        var nodusLabel = "Nodus not registered"
        for provider in providers where provider.id == NodusIntelligenceProvider.providerID {
            let availability = await provider.availability()
            nodusLabel = availability == .available ? "Nodus available" : availability.displayName
        }
        providerLine = "On-device · \(nodusLabel). Fail-closed."
    }
}

private struct IntelligenceProviderRow: Identifiable {
    let id: String
    let executionKind: IntelligenceExecutionKind
    let capabilityCount: Int
    let availabilityLabel: String
}

struct IntelligenceModelsSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var rows: [IntelligenceProviderRow] = []
    @State private var loaded = false

    var body: some View {
        SettingsScrollCanvas {
                SettingsGroup(
                    title: "Providers",
                    subtitle: "What can actually run on this iPhone. Diagnostics stay under Developer, in internal builds."
                ) {
                    if !loaded {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, ModulaSpacing.lg)
                    } else if rows.isEmpty {
                        ContentUnavailableView(
                            "No models available",
                            systemImage: "cpu",
                            description: Text("No product intelligence providers are registered on this build.")
                        )
                        .frame(minHeight: 180)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                HStack(spacing: 13) {
                                    SettingsIconTile(symbol: row.executionKind == .local ? "iphone" : "cloud")
                                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                        Text(displayName(for: row.id))
                                            .font(.body.weight(.medium))
                                        Text(subtitle(for: row))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: 52)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("\(displayName(for: row.id)), \(subtitle(for: row))")
                                if index < rows.count - 1 { SettingsDivider() }
                            }
                        }
                    }
                }
        }
        .navigationTitle("Models")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .accessibilityIdentifier("settings.intelligence.models")
    }

    private func refresh() async {
        let providers = await app.intelligence.providers.allProviders()
        var built: [IntelligenceProviderRow] = []
        for provider in providers {
            guard provider.id != DeterministicLocalProvider.providerID else { continue }
            let availability = await provider.availability()
            built.append(
                IntelligenceProviderRow(
                    id: provider.id,
                    executionKind: provider.executionKind,
                    capabilityCount: provider.capabilities.count,
                    availabilityLabel: availabilityLabel(availability)
                )
            )
        }
        rows = built
        loaded = true
    }

    private func displayName(for id: String) -> String {
        switch id {
        case NodusIntelligenceProvider.providerID: "Nodus"
        case AppleSystemIntelligenceProvider.providerID: "Apple System"
        default: intelligenceReadableName(id)
        }
    }

    private func subtitle(for row: IntelligenceProviderRow) -> String {
        let kind = row.executionKind == .local ? "On-device" : "Remote"
        return "\(kind) · \(row.availabilityLabel) · \(row.capabilityCount) capabilities"
    }

    private func availabilityLabel(_ availability: IntelligenceAvailability) -> String {
        availability.displayName
    }
}

struct IntelligenceKnowledgeSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var snapshot = NodusKnowledgeSnapshot()
    @State private var loaded = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Knowledge",
                subtitle: "Collections stored on this iPhone. System collections are read-only.",
                symbol: "books.vertical", showsTitle: false)
            if !loaded {
                // Never flash "nothing saved" before the store has answered.
                ModulaLoadingState(title: "Loading knowledge…")
            } else if snapshot.collections.isEmpty {
                ContentUnavailableView(
                    "No local knowledge",
                    systemImage: "books.vertical",
                    description: Text("Nothing has been saved into Knowledge yet.")
                )
            } else {
                ForEach(snapshot.collections) { collection in
                    let items = snapshot.items.filter { $0.collectionID == collection.id }
                    SettingsGroup(title: collection.name, subtitle: collection.isReadOnly ? "System · read-only" : "On this iPhone") {
                        VStack(alignment: .leading, spacing: 0) {
                            if items.isEmpty {
                                Text("No documents in this collection.").font(.subheadline).foregroundStyle(.secondary).padding(ModulaSpacing.sm)
                            }
                            ForEach(items) { item in
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(item.title).font(.body.weight(.medium))
                                    Text(item.sourceName).font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, ModulaSpacing.sm)
                                .padding(.vertical, 10)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Knowledge")
        .navigationBarTitleDisplayMode(.inline)
        .task { snapshot = await app.nodusKnowledgeStore.snapshot(); loaded = true }
        .accessibilityIdentifier("settings.intelligence.knowledge")
    }
}

struct IntelligencePrivacySettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var remotePermitted = false
    @State private var includeNodusInBackup = NodusBackupPreference.isIncluded()
    @State private var backupChangeError: String?

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "Where processing happens") {
                  SettingsToggleCard {
                    LabeledContent("Default policy", value: "Local only")
                    Text("Requests stay on this device. If on-device processing isn’t available, modula won’t quietly send them elsewhere.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                  }
            }
            SettingsGroup(title: "Device backups") {
                  SettingsToggleCard {
                    Toggle("Include Moliboo memory in device backups", isOn: Binding(
                        get: { includeNodusInBackup },
                        set: { setBackupIncluded($0) }
                    ))
                    Text("Your Moliboo’s memory, what it has learned, and your conversations with it are kept only on this iPhone and are never sent to modula’s servers. With this on, they are also included in your iPhone backup (such as iCloud Backup), so they survive if this phone is lost or replaced. Turn it off to keep them only on this device. Turning it off applies to future backups only — it doesn’t remove copies already inside earlier backups. To remove those, delete the earlier backup itself.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let backupChangeError {
                        Text(backupChangeError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                  }
            }
            SettingsGroup(title: "Off-device processing") {
                  SettingsToggleCard {
                    LabeledContent("Allowed", value: remotePermitted ? "Yes" : "No")
                    Text("This is set by modula’s intelligence service. There’s no option here to choose a remote model.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                  }
            }
            SettingsGroup(title: "Privacy levels", subtitle: "The levels a feature can ask for. Local only is the default above.") {
                  VStack(spacing: 0) {
                    ForEach(Array(IntelligencePrivacy.allCases.enumerated()), id: \.element) { index, policy in
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(policyTitle(policy))
                            Text(policyDetail(policy))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        if index < IntelligencePrivacy.allCases.count - 1 { SettingsDivider() }
                    }
                  }
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            remotePermitted = await app.intelligence.isRemoteIntelligencePermitted()
        }
        .accessibilityIdentifier("settings.intelligence.privacy")
    }

    /// The toggle moves only when the filesystem verified the new flag
    /// on every existing Nodus directory and file (S10); on failure it
    /// stays where the still-recorded preference says, with the reason
    /// visible on this page.
    private func setBackupIncluded(_ included: Bool) {
        do {
            try NodusBackupPreference.setIncluded(included)
            includeNodusInBackup = included
            backupChangeError = nil
        } catch {
            includeNodusInBackup = NodusBackupPreference.isIncluded()
            backupChangeError = "modula couldn’t verify that change on this iPhone, so nothing was changed. Try again."
        }
    }

    private func policyTitle(_ policy: IntelligencePrivacy) -> String {
        switch policy {
        case .localOnly: "Local only"
        case .preferLocal: "Prefer local"
        case .allowRemote: "Allow remote"
        }
    }

    private func policyDetail(_ policy: IntelligencePrivacy) -> String {
        switch policy {
        case .localOnly: "Only ever runs on this device."
        case .preferLocal: "Runs on this device when it can."
        case .allowRemote: "May use a remote service when allowed."
        }
    }
}

/// Turns ids like "nodus.knowledge_search" into "Knowledge Search".
func intelligenceReadableName(_ id: String) -> String {
    let last = id.split(separator: ".").last.map(String.init) ?? id
    return settingsDisplayTitle(last)
}

private struct IntelligenceToolRow: Identifiable {
    let id: String
    let title: String
    let detail: String
}

struct IntelligenceToolsSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var rows: [IntelligenceToolRow] = []
    @State private var loaded = false

    var body: some View {
        SettingsScrollCanvas {
                SettingsGroup(title: "Registered tools", subtitle: "What intelligence features may ask to use, and the permission each needs. Nothing runs from this page.") {
                    if !loaded {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, ModulaSpacing.lg)
                    } else if rows.isEmpty {
                        ContentUnavailableView(
                            "No tools registered",
                            systemImage: "wrench.and.screwdriver",
                            description: Text("The tool registry is empty on this build.")
                        )
                        .frame(minHeight: 180)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                HStack(spacing: 13) {
                                    SettingsIconTile(symbol: "wrench.and.screwdriver")
                                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                        Text(row.title)
                                            .font(.body.weight(.medium))
                                        Text(row.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: 52)
                                if index < rows.count - 1 { SettingsDivider() }
                            }
                        }
                    }
                }
        }
        .navigationTitle("Tools")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let tools = await app.intelligence.tools.allTools()
            rows = tools.map {
                IntelligenceToolRow(
                    id: $0.id,
                    title: intelligenceReadableName($0.id),
                    detail: $0.requiredPermission.map { "Needs \(intelligenceReadableName($0)) permission" } ?? "No extra permission"
                )
            }
            loaded = true
        }
        .accessibilityIdentifier("settings.intelligence.tools")
    }
}
