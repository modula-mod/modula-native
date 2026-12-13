import SwiftUI

// MARK: - Genesis re-offer for existing accounts
//
// FirstRun only runs once per account, so accounts created before Genesis
// shipped never see the reveal there. This banner is the second entry point:
// Moliboo World shows it while the account's companion still needs its
// reveal (born but not yet through the flow, or still unnamed). It hides
// itself once the reveal is complete, and it never appears before the server
// answers — no companion, no banner, no local invention.
//
// Integration (one line, MolibooWorldView home section — see MANIFEST):
//   MolibooGenesisBanner(client: app.client, accountID: accountID)
// next to the other Home/Moliboos cards, where `accountID` is the signed-in
// account. The banner owns its store and its own cover; the host adds
// nothing else.
struct MolibooGenesisBanner: View {
    let client: GreenfieldClient
    let accountID: String

    @State private var store: MolibooGenesisStore?
    @State private var showReveal = false

    var body: some View {
        Group {
            if let store, store.needsReveal, let genesis = store.genesis {
                Button {
                    HapticEngine.shared.play(.navigation)
                    showReveal = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "pawprint.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.accentColor))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Meet your Moliboo")
                                .font(.headline)
                            Text(genesis.isNamed
                                ? "\(genesis.displayName) is waiting — see your birth certificate."
                                : "Your Moliboo is born — not named yet. Give them a name.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(ModulaSpacing.md)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("genesis.banner")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .task {
            guard store == nil else { return }
            let created = MolibooGenesisStore(client: client, accountID: accountID)
            store = created
            await created.load()
        }
        .fullScreenCover(isPresented: $showReveal) {
            MolibooGenesisRevealView(client: client, accountID: accountID)
        }
    }
}
