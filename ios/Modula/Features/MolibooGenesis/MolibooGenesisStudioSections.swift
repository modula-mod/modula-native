import SwiftUI

// MARK: - Studio: Identity + Certificates (master doc §9)
//
// The Studio sections the Certificate of Origin lives in. The Living Studio
// opens them as its "Certificates" panel (see the `Panel.certificates` case
// added to MolibooLivingStudioView); the classic Studio's "more" tab can
// embed the same views. One panel, two parts:
//   Identity — name (mutable), registry ID, character, origin, born, family.
//   Certificates — the birth certificate card, then any other certificates
//   the Registry has issued for this companion.
// The panel always shows the ACCOUNT's Genesis companion's certificates,
// headed with that companion's name — even if the Studio was opened for a
// different character. Showing another character's certificates here would
// be wrong; hiding them would strand the user.
//
// Renaming lives here, next to the name it changes, and reuses the one
// rename path (`MolibooGenesisStore.rename`). The copy next to it states
// the §4.1 rule: renaming never invalidates the certificate.
struct MolibooGenesisCertificatesPanel: View {
    let characterID: String

    @Environment(AppEnvironment.self) private var app
    @State private var store: MolibooGenesisStore?
    @State private var showRename = false

    var body: some View {
        Group {
            if let store {
                content(store)
            } else {
                ProgressView("Loading your certificates…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            }
        }
        .task {
            guard store == nil, let accountID = app.auth.account?.accountId else { return }
            let created = MolibooGenesisStore(client: app.client, accountID: accountID)
            store = created
            await created.load()
            await created.loadCertificates()
        }
        .accessibilityIdentifier("genesis.studio.certificates")
    }

    @ViewBuilder
    private func content(_ store: MolibooGenesisStore) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                if let genesis = store.genesis {
                    Text("Certificates for \(genesis.displayName)")
                        .font(.headline)
                    MolibooGenesisIdentitySection(genesis: genesis, store: store, showRename: $showRename)
                    if let origin = store.originCertificate {
                        MolibooGenesisCertificateView(genesis: genesis, certificate: origin)
                    } else {
                        MolibooGenesisCertificatePendingView()
                    }
                    let others = store.certificates.filter { !$0.isOriginCertificate }
                    if !others.isEmpty {
                        Text("Other certificates")
                            .font(.headline)
                        ForEach(others) { certificate in
                            MolibooGenesisCertificateView(genesis: genesis, certificate: certificate)
                        }
                    }
                    Button("Refresh certificates") {
                        Task { await store.loadCertificates() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("genesis.studio.certificates.refresh")
                } else if store.phase == .failed {
                    Text(store.errorMessage ?? "Couldn’t load your Moliboo.")
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await store.load(); await store.loadCertificates() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("genesis.studio.certificates.retry")
                } else if store.phase == .notBorn {
                    Text("No Genesis companion yet. Your Moliboo is born when your account is created — if this account predates Genesis, it appears here once Modula creates it.")
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading your Moliboo…")
                }
            }
            .padding(.horizontal, ModulaSpacing.lg)
            .padding(.bottom, 28)
        }
        .sheet(isPresented: $showRename) {
            if let genesis = store.genesis {
                MolibooGenesisRenameSheet(genesis: genesis, store: store)
            }
        }
    }
}

// MARK: - Identity (§9 Identity)

struct MolibooGenesisIdentitySection: View {
    let genesis: MolibooGenesisCompanion
    let store: MolibooGenesisStore
    @Binding var showRename: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Identity")
                    .font(.headline)
                Spacer()
                Button("Rename") { showRename = true }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("genesis.studio.identity.rename")
            }
            identityRow(label: "NAME", value: genesis.displayName)
            identityRow(label: "REGISTRY ID", value: genesis.registryID)
            if let characterName = genesis.displayCharacterName {
                identityRow(label: "CHARACTER", value: characterName)
            }
            if let number = genesis.characterNumber {
                identityRow(label: "CHARACTER NO.", value: "#\(String(format: "%03d", number))")
            }
            identityRow(label: "FAMILY", value: genesis.displayFamilyLabel)
            identityRow(label: "ORIGIN", value: genesis.origin ?? "Modula Genesis")
            identityRow(label: "BORN", value: MolibooGenesisDate.display(genesis.bornAt))
            identityRow(label: "BOND", value: genesis.bond ?? "Original")
            identityRow(label: "TRANSFER", value: genesis.transferable ? "Transferable" : "Non-transferable")
            Text("Renaming never changes this Moliboo's birth, registry ID or certificate.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("genesis.studio.identity")
    }

    private func identityRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Rename sheet (the one rename path)

struct MolibooGenesisRenameSheet: View {
    let genesis: MolibooGenesisCompanion
    let store: MolibooGenesisStore

    @State private var name: String
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(genesis: MolibooGenesisCompanion, store: MolibooGenesisStore) {
        self.genesis = genesis
        self.store = store
        _name = State(initialValue: genesis.name ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                Text("Rename your Moliboo")
                    .font(.title2.bold())
                Text("Changing the name never changes who your Moliboo is. The birth certificate stays valid, and the registry ID stays the same.")
                    .foregroundStyle(.secondary)
                TextField("", text: $name, prompt: Text("A name for your Moliboo").foregroundStyle(.tertiary))
                    .font(.title3.bold())
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($nameFocused)
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("Your Moliboo's name")
                    .accessibilityIdentifier("genesis.rename.field")
                    .onSubmit { Task { await save() } }
                if let errorMessage = store.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                AuthPrimaryButton(title: "Save name", busy: store.busy, enabled: !store.busy && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    Task { await save() }
                }
                .accessibilityIdentifier("genesis.rename.save")
                Spacer()
            }
            .padding(ModulaSpacing.lg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("genesis.rename.cancel")
                }
            }
        }
        .modulaSheetStyle()
        .onAppear { nameFocused = true }
        .accessibilityIdentifier("genesis.rename.root")
    }

    private func save() async {
        nameFocused = false
        guard await store.rename(name) else { return }
        HapticEngine.shared.play(.confirmation)
        dismiss()
    }
}
