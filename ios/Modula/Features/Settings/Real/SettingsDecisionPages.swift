import SwiftUI

// Pages whose last step needs a product/ops decision. Each shows the real data that
// exists today and names exactly what is missing, instead of a fake control.

// MARK: - Passkeys (`GET /v1/auth/passkeys`)

struct RegisteredPasskey: Decodable, Sendable, Identifiable, Equatable {
    var id: String { passkeyId }
    let passkeyId: String
    let createdAt: String
    let lastUsedAt: String?
    let backupEligible: Bool?
    let label: String?
    let revokedAt: String?

    /// A revoked passkey cannot sign anyone in, so it is never counted
    /// as protection and never listed as a current passkey.
    var isActive: Bool { revokedAt == nil }
}

enum PasskeySupport {
    /// The team in the Xcode project (`DEVELOPMENT_TEAM`, every target)
    /// and the app target's `PRODUCT_BUNDLE_IDENTIFIER`
    /// (ios/Configuration/Base.xcconfig and the project agree). The old
    /// constant here named `M29V4ZGUNK.digital.modula.app` -- a bundle
    /// this app has never shipped -- as already listed by the site, while
    /// modula.digital served no association file at all (checked
    /// 2026-12-15: `/.well-known/apple-app-site-association` answered
    /// 500 HTML, api 404, app an HTML fallback). Nothing below claims a
    /// live file until one is verified live.
    static let teamID = "M29V4ZGUNK"
    static let expectedBundleID = "digital.modula.app.native"
    static let expectedAppID = "\(teamID).\(expectedBundleID)"

    /// Whether modula.digital publishes the association file naming
    /// `expectedAppID` for `webcredentials`. The exact file is prepared
    /// at docs/passkeys/apple-app-site-association and is NOT deployed;
    /// publishing it is a production change needing Andrei's named go,
    /// after confirming the server's WebAuthn `rp.id` is modula.digital
    /// (the native flow uses the server-supplied RP ID, it hardcodes
    /// none). Flip this only in a change that verified the live file.
    static let associationFilePublished = false

    /// Passkeys need all three: the domain's association file naming
    /// this exact app ID, the Associated Domains entitlement in the
    /// app, and that file actually published. Any one missing fails
    /// closed, so no button is offered that iOS would only refuse.
    nonisolated static func nativeCreationReady(bundleID: String?, teamID: String = PasskeySupport.teamID,
                                                hasEntitlement: Bool, associationPublished: Bool) -> Bool {
        guard let bundleID, hasEntitlement, associationPublished else { return false }
        return "\(teamID).\(bundleID)" == expectedAppID
    }

    /// Whether this build declares the Associated Domains entitlement
    /// for modula.digital. It does not: Modula.entitlements contains
    /// only aps-environment. The entitlement is deliberately deferred
    /// to the association-publishing change -- while the file is
    /// unpublished it buys no function, and an unproven Associated
    /// Domains capability could make signed provisioning refuse at
    /// phone-build time. Add webcredentials:modula.digital and flip
    /// this only together, in that change, with provisioning proven.
    /// iOS offers no public runtime entitlement read, so this is a
    /// stated build fact, pinned to the entitlements file by test,
    /// not a guess made on the phone.
    static let declaresModulaWebCredentials = false

    /// The one gate every passkey-creation door must use.
    static var currentBuildCreationReady: Bool {
        nativeCreationReady(bundleID: Bundle.main.bundleIdentifier,
                            hasEntitlement: declaresModulaWebCredentials,
                            associationPublished: associationFilePublished)
    }

    nonisolated static func active(_ passkeys: [RegisteredPasskey]) -> [RegisteredPasskey] {
        passkeys.filter(\.isActive)
    }

    static let creationUnavailableTitle = "Adding a passkey from this app isn’t set up yet"
    static let creationUnavailableExplanation = "iOS only lets an app create passkeys for modula.digital once the site lists the app and the app declares the domain. That setup is not published yet, so the button stays hidden rather than failing."
}

struct PasskeysSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var passkeys: [RegisteredPasskey]?
    @State private var error: String?

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "On your account", subtitle: "Passkeys you added on the web sign you in at modula.digital.") {
                SettingsToggleCard {
                    if let passkeys {
                        let active = PasskeySupport.active(passkeys)
                        if active.isEmpty {
                            Text("No passkeys on this account.").foregroundStyle(.secondary)
                        }
                        ForEach(active) { passkey in
                            HStack(spacing: ModulaSpacing.sm) {
                                Image(systemName: "person.badge.key.fill").foregroundStyle(app.appearance.liveAccent).frame(width: 28)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(passkey.label ?? "Passkey").font(.body.weight(.medium))
                                    Text(Self.detail(passkey)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } else if let error {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            Text(error).foregroundStyle(.secondary)
                            Button("Try again") { Task { await load() } }.frame(minHeight: 44)
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
            SettingsGroup(title: "This iPhone") {
                SettingsToggleCard {
                    if PasskeySupport.currentBuildCreationReady {
                        Button { app.navigation.open(.settings(.privacy(.security))) } label: {
                            Label("Add a passkey in Security Centre", systemImage: "plus.circle.fill")
                                .frame(minHeight: 44)
                        }
                    } else {
                        Label(PasskeySupport.creationUnavailableTitle, systemImage: "info.circle")
                        Text(PasskeySupport.creationUnavailableExplanation)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
            
                }
            }
            SettingsGroup(title: "Related") {
                ModulaListRow(title: "Security Centre", subtitle: "Recovery codes, sessions and this iPhone’s lock", symbol: "lock.shield.fill", action: {
                    app.navigation.open(.settings(.privacy(.security)))
                }, style: .settingsTile)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Passkeys")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
    }

    nonisolated static func detail(_ passkey: RegisteredPasskey) -> String {
        let added = SettingsISODate.parse(passkey.createdAt)?.formatted(date: .abbreviated, time: .omitted) ?? "—"
        let used = SettingsISODate.parse(passkey.lastUsedAt)?.formatted(.relative(presentation: .named))
        let synced = passkey.backupEligible == true ? " · Synced" : ""
        return "Added \(added)\(used.map { " · Last used \($0)" } ?? "")\(synced)"
    }

    private func load() async {
        guard app.auth.isSignedIn else { passkeys = []; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/auth/passkeys")
            passkeys = try GreenfieldValueDecoder.decode([RegisteredPasskey].self, from: value)
            error = nil
        } catch {
            self.error = "Couldn’t load passkeys."
        }
    }
}

// MARK: - Connectors (`GET /v1/connectors`, `GET /v1/connections`)

struct ConnectorProvider: Decodable, Sendable, Identifiable, Equatable {
    var id: String { providerId }
    let providerId: String
    let displayName: String
    let configuredStatus: String?
    let operational: Bool?
    let privacySummary: String?
    let capabilities: [String]?

    var canConnect: Bool { configuredStatus == "configured" && operational == true }

    var statusLabel: String {
        if canConnect { return "Available" }
        switch configuredStatus {
        case "not-configured": return "Not set up on Modula’s servers yet"
        case "disabled": return "Turned off"
        default: return "Unavailable"
        }
    }
}

struct ConnectorsSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var providers: [ConnectorProvider]?
    @State private var connections: [JSONValue] = []
    @State private var error: String?

    var body: some View {
        SettingsScrollCanvas {
            if !connections.isEmpty {
                SettingsGroup(title: "Connected") {
                    VStack(spacing: 0) {
                        ForEach(Array(connections.enumerated()), id: \.offset) { index, connection in
                            Label(Self.connectionTitle(connection), systemImage: "link")
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            if index < connections.count - 1 { SettingsDivider() }
                        }
                    }
                }
            }
            SettingsGroup(title: "Services", subtitle: "Each service needs its own sign-in credentials registered on Modula’s servers before you can connect it. Nothing is shared with a service until you connect it and choose what it can access.") {
                    if let providers, providers.isEmpty {
                        Text("No services are offered yet.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.vertical, ModulaSpacing.sm)
                    } else if let providers {
                      VStack(spacing: 0) {
                        ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                HStack {
                                    Text(provider.displayName).font(.body.weight(.medium))
                                    Spacer()
                                    Text(provider.statusLabel)
                                        .font(.caption)
                                        .foregroundStyle(provider.canConnect ? AnyShapeStyle(app.appearance.liveAccent) : AnyShapeStyle(.secondary))
                                }
                                if let privacy = provider.privacySummary {
                                    Text(privacy).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .frame(minHeight: 52)
                            .accessibilityElement(children: .combine)
                            if index < providers.count - 1 { SettingsDivider() }
                        }
                      }
                    } else if let error {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            Text(error).foregroundStyle(.secondary)
                            Button("Try again") { Task { await load() } }.frame(minHeight: 44)
                        }
                        .padding(.vertical, ModulaSpacing.xs)
                    } else {
                        ProgressView()
                    }
            
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Connectors")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
    }

    nonisolated static func connectionTitle(_ value: JSONValue) -> String {
        if case .object(let object) = value {
            for key in ["displayName", "providerDisplayName", "providerId"] {
                if case .string(let text)? = object[key], !text.isEmpty { return text }
            }
        }
        return "Connection"
    }

    private func load() async {
        do {
            let value = try await app.client.publicJSON("GET", path: "/v1/connectors")
            providers = try GreenfieldValueDecoder.decode([ConnectorProvider].self, from: value)
            error = nil
        } catch {
            self.error = "Couldn’t load services."
        }
        if app.auth.isSignedIn, let value = try? await app.client.authenticatedJSON("GET", path: "/v1/connections") {
            switch value {
            case .array(let items): connections = items
            case .object(let object): if case .array(let items)? = object["items"] { connections = items }
            default: break
            }
        }
    }
}
