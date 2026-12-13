import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// MARK: - Dimon wallet (test)
//
// Dimon is Modula's own blockchain, in private development. This surface
// tells that truth everywhere it appears: the devnet (`dimon-devnet-1`)
// runs on loopback and this phone cannot reach it, so the balance is
// Unknown — never 0, never a price, never a chart — sending does not
// exist, and no network call is made or pretended. A wallet here is one
// self-custody key on this iPhone and its real `dmn1` address; nothing
// has value, and nothing is for sale.

/// Dimon's own mark: a faceted diamond cut into a ring — no other
/// chain's glyph, colour or language.
struct DimonMark: View {
    var size: CGFloat = 36
    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [Color(red: 0.16, green: 0.13, blue: 0.38),
                             Color(red: 0.36, green: 0.22, blue: 0.72),
                             Color(red: 0.08, green: 0.55, blue: 0.62)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "diamond.fill")
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct DimonTestPill: View {
    var body: some View {
        Text("Test")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.orange.opacity(0.18), in: Capsule())
            .foregroundStyle(Color.orange)
    }
}

/// The compact row inside the identity panel, between the switcher and
/// the footer: mark, name, honest network line, chevron. It reads the
/// Keychain once per account, never on every render.
struct DimonWalletPanelRow: View {
    let accountId: String?
    let action: () -> Void
    @State private var address: String?
    @State private var loadFailed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                DimonMark(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Dimon wallet").font(.body.weight(.semibold)).lineLimit(1)
                        DimonTestPill()
                    }
                    Text(loadFailed ? "Wallet could not be read"
                         : address.map { "\(DimonAddress.shortened($0)) · Balance unknown" }
                         ?? "Devnet not reachable · no value")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: ModulaSpacing.sm)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .frame(minHeight: 56)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(address == nil
            ? "Dimon wallet, test, devnet not reachable, no value"
            : "Dimon wallet, test, balance unknown")
        .accessibilityHint("Opens the Dimon test wallet")
        .task(id: accountId) {
            address = nil
            loadFailed = false
            guard let accountId else { return }
            do { address = try DimonWalletStore(accountId: accountId).wallet()?.address }
            catch { loadFailed = true }
        }
    }
}

/// The full wallet. Presented exactly like Manage identities — the
/// identity panel's other destination — in `ModulaSheet(sizing: .full)`
/// with its own navigation stack, so the panel has one doctrine, not a
/// new presentation invented for Dimon.
struct DimonWalletView: View {
    let accountId: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wallet: DimonWalletStore.Wallet?
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var errorText: String?
    @State private var copied = false
    @State private var confirmingDelete = false
    #if DEBUG
    @State private var confirmingDebugCreate = false
    #endif

    private var store: DimonWalletStore? { accountId.map { DimonWalletStore(accountId: $0) } }
    private var gate: DimonAgeGate { .current() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                header
                networkTruth
                if let wallet {
                    balanceCard
                    receiveCard(wallet)
                } else if loadFailed {
                    section("Wallet could not be read",
                            symbol: "exclamationmark.triangle",
                            text: "The Keychain could not be read, so this phone cannot say whether a test wallet exists. That is not treated as no wallet, and nothing is replaced.")
                } else if loaded {
                    createCard
                }
                section("Wardrobe provenance",
                        symbol: "tshirt",
                        text: "Nothing here yet. No wardrobe edition has Dimon provenance, and a bonded Moliboo is never minted.")
                section("Activity",
                        symbol: "clock.arrow.circlepath",
                        text: "No activity. This phone cannot reach the devnet, so there is nothing to show and nothing is invented.")
                section("Linking to your identity",
                        symbol: "link",
                        text: "Not available yet. Linking will be a signature proof from your own key — Modula never holds it — but no server binding exists, so this wallet is not linked to anything.")
                custodyCard
                if wallet != nil { deleteButton }
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Dimon wallet")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
        .task(id: accountId) {
            loaded = false
            loadFailed = false
            wallet = nil
            if let store {
                do { wallet = try store.wallet() }
                catch { loadFailed = true }
            }
            loaded = true
        }
        .confirmationDialog("Delete this test wallet?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete wallet", role: .destructive) { deleteWallet() }
            Button("Keep wallet", role: .cancel) {}
        } message: {
            Text("The key exists only on this iPhone. Deleting it loses the test wallet and its address for good. There is no recovery phrase.")
        }
    }

    private var header: some View {
        HStack(spacing: ModulaSpacing.md) {
            DimonMark(size: 58)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Dimon").font(.title2.weight(.bold))
                    DimonTestPill()
                }
                Text("Modula's own blockchain, in private development.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var networkTruth: some View {
        Label {
            Text("Test · devnet not reachable · no value")
                .font(.subheadline.weight(.semibold))
        } icon: {
            Image(systemName: "wifi.slash")
        }
        .padding(ModulaSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        .accessibilityLabel("Test network. The devnet is not reachable from this phone. Nothing here has value.")
    }

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Balance").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text("Unknown").font(.largeTitle.weight(.bold))
            Text("The devnet runs privately and this phone cannot reach it, so no balance can be read. Sending is not available for the same reason.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }

    private func receiveCard(_ wallet: DimonWalletStore.Wallet) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Your Dimon address").font(.headline)
            DimonQRCodeView(address: wallet.address)
            Text(DimonAddress.grouped(wallet.address))
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .accessibilityLabel("Address \(wallet.address)")
            Button {
                UIPasteboard.general.string = wallet.address
                withAnimation(reduceMotion ? nil : .default) { copied = true }
            } label: {
                Label(copied ? "Copied" : "Copy address", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .buttonStyle(.bordered)
            Text("A test address on \(DimonAddress.chainID). It cannot receive anything while the devnet is private.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }

    private var createCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("No wallet on this iPhone").font(.headline)
            if gate.mayCreateWallet, store != nil {
                Text("Creating one makes a real key on this iPhone only. Modula never sees or holds it.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Create test wallet") { createWallet() }
                    .buttonStyle(.modulaPrimary)
                    .frame(minHeight: ModulaLayout.minimumTouch)
            } else if gate == .unknown, store != nil {
                unverifiedCreation
            } else {
                closedCreation
            }
        }
        .card()
    }

    /// Unknown age. Release fails closed exactly like a minor; only a
    /// Debug build compiles the test-creation offer below.
    @ViewBuilder
    private var unverifiedCreation: some View {
        #if DEBUG
        debugTestCreation
        #else
        closedCreation
        #endif
    }

    private var closedCreation: some View {
        // Fail closed, and say why in plain words. No verified age
        // signal exists in Modula yet (Live and FamilyCentre age state
        // are both self-declared; see DimonAgeGate), so creation is
        // closed rather than guessed at.
        Label {
            Text(gate == .minor
                 ? "Dimon wallets are for adults, so one cannot be created on this account."
                 : "Wallet creation is closed for now: Modula cannot yet verify that an account belongs to an adult, and Dimon fails closed rather than guessing. The surface is here to see; no key is created.")
                .font(.subheadline)
        } icon: {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
        }
    }

    #if DEBUG
    /// Debug only, and honest about it: the age is NOT verified, this
    /// verifies nothing, and creation needs an explicit tap plus the
    /// confirmation below. No network call, no balance, no sending,
    /// buying or selling — one real key on this iPhone and its address.
    private var debugTestCreation: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Your age has not been verified. This Debug build can create a test-only wallet for development; that does not verify your age, and wallet creation stays closed in Release.")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("Test only · devnet not reachable · no value. The balance will be Unknown, and there is no sending, buying or selling.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Create test wallet (Debug)") { confirmingDebugCreate = true }
                .buttonStyle(.modulaPrimary)
                .frame(minHeight: ModulaLayout.minimumTouch)
        }
        .confirmationDialog("Create a Debug test wallet?", isPresented: $confirmingDebugCreate, titleVisibility: .visible) {
            Button("Create test wallet") { createDebugTestWallet() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Test only: the devnet is not reachable and nothing has value. Your age has not been verified. The real Ed25519 key will exist only on this iPhone, with no recovery phrase — deleting it, signing out or switching account loses it.")
        }
    }

    private func createDebugTestWallet() {
        do { wallet = try store?.createDebugTestWallet(); errorText = nil }
        catch { errorText = "The test wallet could not be created. Nothing was stored." }
    }
    #endif

    private var custodyCard: some View {
        section("Your key, this iPhone",
                symbol: "key.fill",
                text: "Self-custody only: the key would live in this iPhone's Keychain, never leave it, and Modula could not recover it. There is no Dimon recovery phrase standard yet, so losing or deleting the key loses the test wallet. Signing out or switching account deletes it too, like everything else of the previous account. Recovery is an open decision, not a promise.")
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirmingDelete = true } label: {
            Label("Delete test wallet", systemImage: "trash")
                .frame(minHeight: ModulaLayout.minimumTouch)
        }
    }

    private func section(_ title: String, symbol: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Label(title, systemImage: symbol).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .card()
    }

    private func createWallet() {
        do { wallet = try store?.createWallet(); errorText = nil }
        catch { errorText = "The wallet could not be created. Nothing was stored." }
    }

    private func deleteWallet() {
        do { try store?.deleteWallet(); wallet = nil; copied = false; errorText = nil }
        catch { errorText = "The wallet could not be deleted." }
    }

    static func qrImage(for address: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(address.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// QR generated once per address, not on every render.
private struct DimonQRCodeView: View {
    let address: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 176, height: 176)
                    .padding(ModulaSpacing.sm)
                    .background(.white, in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("QR code of your Dimon test address")
            }
        }
        .task(id: address) { image = DimonWalletView.qrImage(for: address) }
    }
}

private extension View {
    func card() -> some View {
        padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous))
    }
}
