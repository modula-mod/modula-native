import SwiftUI
import UniformTypeIdentifiers

/// The Arrangements surface (DESIGN §7): the account's assembled arrangements —
/// list with the active marker, create blank / from file, rename,
/// visibility, set active, export, delete, and the fork flow. Built on the
/// canonical Settings design system. Entry points: the Profile tab's
/// context actions and the Settings root row; both present this view.
struct ProfileProfilesView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var showsCreate = false
    @State private var showsImporter = false
    @State private var importName = ""
    @State private var renameTarget: ProfileAssemblySummary?
    @State private var renameText = ""
    @State private var deleteTarget: ProfileAssemblySummary?
    @State private var shareURL: URL?
    @State private var showsShare = false
    @State private var forkHandle = ""
    @State private var forkResults: [PublicAssemblySummary] = []
    @State private var forkSearched = false
    @State private var selectedDetail: ProfileAssemblyDetail?

    private var store: ProfileAssemblyStore { app.profileAssemblies }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Arrangements",
                subtitle: "Named arrangements of your tabs, Board and shareable settings. An arrangement is a file: export it, import it, or fork someone's public layout.",
                symbol: "square.grid.2x2"
            )

            if let error = store.lastError {
                SettingsGroup(title: "Something went wrong") {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    ModulaListRow(title: "Try Again", symbol: "arrow.clockwise", action: {
                        Task { await store.load() }
                    }, style: .settingsTile, showsChevron: false)
                }
            }

            SettingsGroup(title: "Your arrangements") {
                if store.isLoading && store.profiles.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading arrangements…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else if store.profiles.isEmpty {
                    Text("No arrangements yet. Your current setup becomes your first arrangement when you create one.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(store.profiles) { profile in
                    profileRow(profile)
                    if profile.id != store.profiles.last?.id { SettingsDivider() }
                }
            }

            SettingsGroup(title: "Create") {
                ModulaListRow(title: "New Blank Arrangement", subtitle: "Start from empty", symbol: "plus.square", action: {
                    showsCreate = true
                }, style: .settingsTile)
                SettingsDivider()
                ModulaListRow(title: "Create from File", subtitle: "Import an arrangement package", symbol: "square.and.arrow.down", action: {
                    showsImporter = true
                }, style: .settingsTile)
            }

            SettingsGroup(title: "Fork a public arrangement", subtitle: "Forking copies the arrangement — tabs, Board and settings — never the person: no handle, followers, posts or Moliboo.") {
                HStack(spacing: 10) {
                    TextField("Handle, e.g. andrei", text: $forkHandle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body)
                    Button("Find") {
                        Task {
                            forkResults = await store.publicProfiles(handle: cleanedHandle)
                            forkSearched = true
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(cleanedHandle.isEmpty)
                }
                .padding(.vertical, 6)
                if forkSearched && forkResults.isEmpty {
                    Text("No public arrangements for that handle. Private arrangements are indistinguishable from absent — that's by design.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }
                ForEach(forkResults) { candidate in
                    SettingsDivider()
                    ModulaListRow(title: candidate.name, subtitle: "Public arrangement", symbol: "arrow.triangle.branch", action: {
                        Task {
                            if await store.fork(handle: cleanedHandle, sourceProfileId: candidate.id, name: nil) != nil {
                                forkResults = []
                                forkSearched = false
                                forkHandle = ""
                            }
                        }
                    }, style: .settingsTile, showsChevron: false)
                }
            }

            if let detail = selectedDetail ?? store.activeDetail {
                detailSections(detail)
            }
        }
        .navigationTitle("Arrangements")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadIfNeeded() }
        .alert("New Arrangement", isPresented: $showsCreate) {
            TextField("Arrangement name", text: $importName)
            Button("Create") {
                let name = importName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Task { _ = await store.createBlank(name: name) }
                importName = ""
            }
            Button("Cancel", role: .cancel) { importName = "" }
        } message: {
            Text("A blank arrangement starts empty; switching to it applies it to the shell.")
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            Task { await importFile(url) }
        }
        .alert("Rename Arrangement", isPresented: Binding(
            get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("Arrangement name", text: $renameText)
            Button("Save") {
                guard let target = renameTarget else { return }
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    Task { _ = await store.rename(id: target.id, name: name, expectedVersion: target.version) }
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .confirmationDialog(
            "Delete this arrangement?",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Arrangement", role: .destructive) {
                guard let target = deleteTarget else { return }
                Task { await store.delete(id: target.id) }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("Deleting the active arrangement returns the shell to its default setup. This can't be undone.")
        }
        .sheet(isPresented: $showsShare) {
            if let shareURL {
                ProfileAssemblyShareSheet(url: shareURL) { showsShare = false }
            }
        }
    }

    private var cleanedHandle: String {
        forkHandle.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
    }

    private func profileRow(_ profile: ProfileAssemblySummary) -> some View {
        let isActive = profile.id == store.activeProfileId
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                ProfileAssemblyRowLabel(profile: profile, isActive: isActive)
                Spacer()
                Menu {
                    if !isActive {
                        Button("Set Active", systemImage: "checkmark.circle") {
                            Task { _ = await store.activate(id: profile.id, applier: app.profileApplier) }
                        }
                    }
                    Button("View Arrangement", systemImage: "list.bullet.rectangle") {
                        Task { selectedDetail = await store.detail(id: profile.id) }
                    }
                    Button("Rename", systemImage: "pencil") {
                        renameText = profile.name
                        renameTarget = profile
                    }
                    Button(profile.visibility == "public" ? "Make Private" : "Make Public", systemImage: profile.visibility == "public" ? "lock" : "lock.open") {
                        Task {
                            _ = await store.setVisibility(
                                id: profile.id, isPublic: profile.visibility != "public",
                                expectedVersion: profile.version
                            )
                        }
                    }
                    Button("Duplicate", systemImage: "plus.square.on.square") {
                        Task { _ = await store.duplicate(id: profile.id, name: "\(profile.name) copy") }
                    }
                    Button("Export Package", systemImage: "square.and.arrow.up") {
                        Task {
                            if let url = await store.exportFile(id: profile.id, name: profile.name) {
                                shareURL = url
                                showsShare = true
                            }
                        }
                    }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) { deleteTarget = profile }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Actions for \(profile.name)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("profiles.row.\(profile.id)")
    }

    @ViewBuilder
    private func detailSections(_ detail: ProfileAssemblyDetail) -> some View {
        let uninstalled = detail.assembly.installed.filter { !app.catalogue.installedIDs.contains($0.artefactId) }
        if !uninstalled.isEmpty {
            SettingsGroup(title: "Not installed", subtitle: "This arrangement references things that aren't installed on this account. Nothing was installed silently — open one in Product Hub to review and install it yourself.") {
                ForEach(uninstalled) { ref in
                    ModulaListRow(title: ref.artefactId, subtitle: "\(ref.kind.capitalized)\(ref.version.map { " · v\($0)" } ?? "") — open in Product Hub", symbol: "shippingbox", action: {
                        app.navigation.push(.productHub(.module(ref.artefactId, .overview)))
                    }, style: .settingsTile)
                    if ref.id != uninstalled.last?.id { SettingsDivider() }
                }
            }
        }

        // What this profile has saved, not what the phone is showing now.
        // Capture writes the Board and settings today, so tabs and modules
        // are commonly absent from the package while tabs are on screen and
        // modules are installed — reporting those as 0 was the screen
        // contradicting itself. Absent reads as "Not saved", never zero.
        SettingsGroup(title: "Arrangement", subtitle: "Saved in \(detail.summary.name). “Not saved” means this arrangement does not carry it — not that you do not have it.") {
            if detail.assembly.boardWidgetIds.isEmpty, detail.assembly.tabs.isEmpty,
               detail.assembly.installed.isEmpty, detail.assembly.featuredModuleIds.isEmpty {
                Text("Nothing saved yet. This arrangement is blank until something is saved into it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ModulaListRow(title: "Board widgets", symbol: "square.grid.3x3", action: {}, style: .settingsTile, value: savedCount(detail.assembly.boardWidgetIds.count), showsChevron: false)
                SettingsDivider()
                ModulaListRow(title: "Tabs", symbol: "rectangle.bottomthird.inset.filled", action: {}, style: .settingsTile, value: savedCount(detail.assembly.tabs.count), showsChevron: false)
                SettingsDivider()
                ModulaListRow(title: "Modules saved", symbol: "shippingbox", action: {}, style: .settingsTile, value: savedCount(detail.assembly.installed.count), showsChevron: false)
                SettingsDivider()
                ModulaListRow(title: "Featured modules", symbol: "star", action: {}, style: .settingsTile, value: savedCount(detail.assembly.featuredModuleIds.count), showsChevron: false)
            }
        }

        if let tabs = detail.assembly.profileTabs, !tabs.isEmpty {
            SettingsGroup(title: "Identity tabs in this package", subtitle: "Unresolved tabs are flagged here and stay hidden until you link them to your own content in the identity tab editor — they never show someone else's content.") {
                ForEach(tabs) { entry in
                    let unresolved = entry.target.unresolved
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: ModulaSystemSymbol.validated(entry.icon, fallback: "rectangle.stack"))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).font(.body.weight(.medium)).lineLimit(1)
                            Text(unresolved ? "Not linked — pick a target" : entry.kind.capitalized)
                                .font(.caption)
                                .foregroundStyle(unresolved ? Color.orange : Color.secondary)
                        }
                        Spacer()
                        if unresolved {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    .frame(minHeight: 52)
                    if entry.id != tabs.last?.id { SettingsDivider() }
                }
            }
        }
    }

    private func savedCount(_ count: Int) -> String {
        count > 0 ? "\(count)" : "Not saved"
    }

    private func importFile(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        _ = await store.importPackage(name: name.isEmpty ? "Imported Arrangement" : name, fileData: data)
    }
}

/// One space, as both homes render it: the management surface's row and
/// the tab bar's Spaces panel share this label, so the panel is the same
/// switcher at anchored scale, never a second spaces UI with its own idea
/// of what a space is. Only metadata the store actually carries —
/// visibility, origin, active — no invented counts or activity.
struct ProfileAssemblyRowLabel: View {
    let profile: ProfileAssemblySummary
    let isActive: Bool

    var body: some View {
        HStack(spacing: 12) {
            SettingsIconTile(symbol: isActive ? "person.crop.circle.fill.badge.checkmark" : "person.crop.rectangle")
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name).font(.body.weight(.medium)).lineLimit(2)
                Text(Self.subtitle(profile, isActive: isActive))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    static func subtitle(_ profile: ProfileAssemblySummary, isActive: Bool) -> String {
        var parts: [String] = [profile.visibility == "public" ? "Public" : "Private"]
        switch profile.origin {
        case "fork":
            if let handle = profile.sourceHandle { parts.append("Forked from @\(handle)") }
            else { parts.append("Fork") }
        case "imported": parts.append("Imported")
        default: parts.append("Created here")
        }
        if isActive { parts.append("Active") }
        return parts.joined(separator: " · ")
    }
}

/// ShareLink-style presenter for the exported package file (the file is
/// already written with the server's exact bytes by the store).
private struct ProfileAssemblyShareSheet: UIViewControllerRepresentable {
    let url: URL
    var onDismiss: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onDismiss() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
