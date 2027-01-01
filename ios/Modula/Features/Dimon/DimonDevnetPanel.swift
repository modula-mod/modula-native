import Foundation
import SwiftUI

// MARK: - DIMON devnet developer panel (activation prep)
//
// The DIMON counterpart of the modula Money developer preview (#912):
// a developer-only surface that normal users never see, showing live
// devnet chain status and nothing else.
//
// Gating mirrors the Money preview exactly, in two layers:
//   - The door: this panel is a Settings destination with the
//     `.developerOnly` disposition (Settings → Developer), so it is
//     offered only in developer mode — the same "developers see it,
//     normal users see nothing" rule Money ships under.
//   - The data: the only content comes from
//     `GET /v1/dev/dimon/status`, which the server gates with the
//     PR #629 developer check and refuses outright
//     (CAPABILITY_DISABLED) while `MODULA_DIMON_SURFACE_ENABLED` is
//     off or the chain RPC is unreachable. Any refusal, error or
//     malformed payload shows an honest unavailable state — never
//     placeholder chain data, never a zero height.
//
// tDIM is a valueless test asset. This panel shows no balance, offers
// no send / receive / buy / sell action and displays no price, by
// design; the labelling below is on screen in every state.

/// The one description of tDIM this panel ever shows.
enum DimonCopy {
    static let valuelessLabelling = "tDIM is a valueless test asset. It cannot be bought, sold or exchanged for value."
}

/// The shaped payload of `GET /v1/dev/dimon/status`. Every field is
/// required: a partial payload is a failed read, not a partial panel.
struct DimonStatus: Decodable, Sendable, Equatable {
    struct Asset: Decodable, Sendable, Equatable {
        let symbol: String
        let label: String
    }

    let network: String
    let chainId: String
    let latestHeight: Int
    let appHash: String
    let anchorChain: Bool
    let asset: Asset
}

/// Thin client over the devnet status route, following the
/// MonetisationService networking pattern.
struct DimonService {
    let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    /// The signed-in developer's view of the DIMON devnet. Throws on
    /// any refusal (surface off, non-developer, chain unreachable), so
    /// the caller can only ever render a real payload or nothing.
    func status() async throws -> DimonStatus {
        let value = try await client.authenticatedJSON("GET", path: "/v1/dev/dimon/status")
        return try GreenfieldValueDecoder.decode(DimonStatus.self, from: value)
    }
}

struct DimonDevnetPanelView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var status: DimonStatus?
    @State private var loaded = false

    var body: some View {
        SettingsScrollCanvas {
            labellingBanner
            if !loaded {
                ProgressView()
                    .padding(20)
            } else if let status {
                chainGroup(status)
            } else {
                unavailableGroup
            }
        }
        .navigationTitle("DIMON · Devnet")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.developer.dimon")
        .task(id: moneyIdentityKey(app)) {
            loaded = false
            status = nil
            status = await loadStatus()
            loaded = true
        }
    }

    /// The valueless labelling, on screen in every state — loading,
    /// live and unavailable alike.
    private var labellingBanner: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Developer preview — devnet only")
                    .font(.subheadline.weight(.semibold))
                Text(DimonCopy.valuelessLabelling)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "hammer")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dimon.developerPreview")
    }

    private func chainGroup(_ status: DimonStatus) -> some View {
        SettingsGroup(title: "Chain", subtitle: "Read live from the DIMON devnet by the server. This panel holds no keys and cannot move anything.") {
            VStack(spacing: 0) {
                LabeledContent("Network", value: "DEVNET")
                    .frame(minHeight: 52)
                SettingsDivider()
                LabeledContent("Chain ID", value: status.chainId)
                    .frame(minHeight: 52)
                SettingsDivider()
                LabeledContent("Latest height", value: status.latestHeight.formatted())
                    .frame(minHeight: 52)
                SettingsDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("App hash")
                    Text(status.appHash)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                SettingsDivider()
                LabeledContent("Test asset", value: status.asset.symbol)
                    .frame(minHeight: 52)
            }
        }
    }

    /// Honest unavailable state: the surface may be switched off on
    /// the server, this account may not be a developer there, or the
    /// devnet may be unreachable. Nothing is invented to fill the gap.
    private var unavailableGroup: some View {
        SettingsGroup(title: "Chain") {
            VStack(alignment: .leading, spacing: 6) {
                Text("DIMON devnet status isn't available right now.")
                    .font(.subheadline.weight(.semibold))
                Text("The developer surface may be switched off on the server, or the devnet may be unreachable. Nothing is shown rather than showing invented chain data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, ModulaSpacing.sm)
        }
    }

    /// A read that lands after an account or identity switch is
    /// dropped whole, exactly as loadMoneyStatus drops it: the previous
    /// identity's developer answer must never carry over.
    private func loadStatus() async -> DimonStatus? {
        guard app.auth.isSignedIn else { return nil }
        let identity = moneyIdentityKey(app)
        do {
            let status = try await DimonService(client: app.client).status()
            guard moneyIdentityKey(app) == identity else { return nil }
            return status
        } catch {
            return nil
        }
    }
}
