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
            if app.auth.account == nil {
                // No identity on this device means no Genesis record to
                // load. The old panel spun "Loading…" for ever here.
                ContentUnavailableView {
                    Label("Sign in to see your certificates", systemImage: "seal")
                } description: {
                    Text("A Certificate of Origin belongs to an identity. Sign in and your Moliboo's real record loads here.")
                }
                .accessibilityIdentifier("genesis.studio.certificates.signed-out")
            } else if let store {
                content(store)
            } else {
                ProgressView("Loading your certificates…")
                    .frame(maxWidth: .infinity, minHeight: 420)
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Certificates for \(genesis.displayName)")
                            .font(.title3.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Your bonded Personal Moliboo's Registry record. It is never sold and never transferred.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MolibooGenesisIdentitySection(genesis: genesis, store: store, showRename: $showRename,
                                                recordOnCertificate: store.originCertificate != nil)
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
                    Button {
                        Task { await store.loadCertificates() }
                    } label: {
                        Label("Refresh certificates", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.modulaSecondary)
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
                    ContentUnavailableView {
                        Label("No Genesis companion yet", systemImage: "sparkles")
                    } description: {
                        Text("Your Moliboo is born when your identity is created. If this identity predates Genesis, it appears here once Modula creates it — nothing is invented in the meantime.")
                    }
                    .accessibilityIdentifier("genesis.studio.certificates.not-born")
                } else {
                    ProgressView("Loading your Moliboo…")
                        .frame(maxWidth: .infinity, minHeight: 420)
                }
            }
            .padding(.horizontal, ModulaSpacing.lg)
            .padding(.bottom, 28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showRename) {
            Group {
                ModulaSheet(sizing: .form) {
                    if let genesis = store.genesis {
                        MolibooGenesisRenameSheet(genesis: genesis, store: store)
                    }
                }
            }
            .modulaSheetStyle()
        }
    }
}

// MARK: - Identity (§9 Identity)

struct MolibooGenesisIdentitySection: View {
    let genesis: MolibooGenesisCompanion
    let store: MolibooGenesisStore
    @Binding var showRename: Bool
    /// When the certificate below carries the record, Identity does
    /// not print the same fields a second time above it; it keeps
    /// the name and the rename. With no certificate issued yet,
    /// Identity is the only record on screen and keeps every row.
    var recordOnCertificate = false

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
            if recordOnCertificate {
                Text("Registry ID, birth and family are on the certificate below — one record, printed once.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
            identityRow(label: "REGISTRY ID", value: genesis.registryID, mono: true)
            if let characterName = genesis.displayCharacterName {
                identityRow(label: "CHARACTER", value: characterName)
            }
            if let number = genesis.characterNumber {
                identityRow(label: "CHARACTER NO.", value: "#\(String(format: "%03d", number))")
            }
            if let family = MolibooCertificatePresentation.sourcedFamilyLabel(
                genesis: genesis, certificate: genesis.embeddedCertificate) {
                identityRow(label: "FAMILY", value: family)
            }
            // Fields the server omitted are omitted, never defaulted into
            // a plausible-looking record.
            if let origin = genesis.origin, !origin.isEmpty {
                identityRow(label: "ORIGIN", value: origin)
            }
            if let born = genesis.bornAt {
                identityRow(label: "BORN", value: MolibooGenesisDate.display(born))
            }
            if let bond = genesis.bond, !bond.isEmpty {
                identityRow(label: "BOND", value: bond)
            }
            if let transfer = MolibooCertificatePresentation.sourcedTransferStatus(
                certificate: genesis.embeddedCertificate) {
                identityRow(label: "TRANSFER", value: transfer)
            }
            }
            Text("Renaming never changes this Moliboo's birth, registry ID or certificate.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .accessibilityIdentifier("genesis.studio.identity")
    }

    /// Label over value, full width. The old fixed 110 pt label column
    /// crushed registry IDs as soon as Dynamic Type grew.
    private func identityRow(label: String, value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Text(value)
                .font(mono ? .caption.weight(.semibold).monospaced() : .subheadline.weight(.semibold))
                .lineLimit(mono ? 2 : nil)
                .minimumScaleFactor(mono ? 0.82 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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

// MARK: - The certificate door (classic Studio + World)

/// One visible, tappable route to the real certificates panel. The classic
/// 2D Studio — the shipping Studio while native 3D is off — had no
/// certificate access at all, and World only met the certificate inside a
/// celebration. The row claims nothing about state: whether a certificate
/// exists, and whether it is countersigned, is answered by the panel from
/// the server, never guessed by a door.
struct MolibooGenesisCertificateEntry: View {
    let characterID: String
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "seal.fill")
                    .font(.title3)
                    .foregroundStyle(ModulaBrandPalette.lavenderDeep)
                    .frame(width: 44, height: 44)
                    .background(ModulaBrandPalette.lavenderDeep.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text("Certificate of Origin")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Your bonded Moliboo's identity and Registry record")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
        .accessibilityIdentifier("genesis.certificate.entry")
        .accessibilityHint("Opens your Moliboo's identity and certificates")
        .sheet(isPresented: $shown) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        MolibooGenesisCertificatesPanel(characterID: characterID)
                            .navigationTitle("Certificates")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { shown = false }
                                        .accessibilityIdentifier("genesis.certificate.done")
                                }
                            }
                    }
                }
            }
            .modulaSheetStyle()
        }
    }
}
