import SwiftUI

/// The Mini App host (design section 6): an orchestration layer, not a
/// browser and not a web view. It launches only a signed, hash-pinned,
/// installed package the server still allows, presents it in a sheet with
/// Modula chrome (app name, publisher, close) that the app cannot hide or
/// spoof, enforces the manifest on the client as well as the server, and
/// tears the session down on close — an app that is not open is not
/// running, and no background execution exists.
///
/// What the host refuses (design section 6.3), enforced in `verify`:
/// - an app that is not installed;
/// - a revoked or suspended version (the server launch check fails);
/// - a package whose hash does not match the hash pinned at install;
/// - an unsigned RN package;
/// - a manifest that declares remote/executable content (refused at
///   parse time in MiniAppManifest — such an app never reaches here);
/// - any attempt to load code from outside the package: there is no code
///   loading path in this host at all. Declarative apps render from data;
///   RN apps hand over to the existing ModuleHost package runtime with
///   the verified registry id, exactly like modules.
struct MiniAppHost: View {
    let item: MiniAppItem
    var conversationId: String? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .verifying
    @State private var grant: MiniAppLaunchGrant?

    private enum Phase {
        case verifying
        case ready
        case refused(String)
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 0) {
                            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("Mini App · \(item.version)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        // Modula-rendered close: the app cannot hide it.
                        Button("Close") { dismiss() }
                    }
                }
        }
        .task { await verify() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .verifying:
            ProgressView("Checking this Mini App…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .refused(let reason):
            ContentUnavailableView {
                Label("This Mini App can't be opened", systemImage: "exclamationmark.shield")
            } description: {
                Text(reason)
            } actions: {
                Button("Close") { dismiss() }.buttonStyle(.bordered)
            }
        case .ready:
            if item.kind == "declarative", let manifest = grant?.manifest {
                DeclarativeMiniAppView(item: item, manifest: manifest, conversationId: conversationId)
            } else {
                // RN package: hand the verified registry id to the existing
                // package runtime (the same host modules use). The package
                // bytes are the installed, signed artifact — nothing is
                // fetched or executed from the network at open time.
                ModuleHost(moduleID: item.id)
            }
        }
    }

    private func verify() async {
        let store = app.miniApps
        guard store.isInstalled(item.id) else {
            phase = .refused("Install this Mini App before opening it.")
            return
        }
        do {
            let grant = try await store.repositoryAccess.launch(id: item.id, conversationId: conversationId)
            if item.kind != "declarative" {
                guard let hash = grant.packageHash else {
                    phase = .refused("This Mini App has no pinned package hash, so it cannot be verified.")
                    return
                }
                if let pinned = store.installedHashes[item.id], pinned != hash {
                    phase = .refused("The package has changed since it was installed. Please reinstall it so the new version can be reviewed.")
                    return
                }
                guard item.signed else {
                    phase = .refused("This Mini App is not signed, so it cannot be opened.")
                    return
                }
            }
            if grant.manifest == nil {
                phase = .refused("This Mini App's manifest does not meet the current contract, so it cannot be opened.")
                return
            }
            self.grant = grant
            phase = .ready
        } catch {
            phase = .refused("This Mini App is unavailable. It may have been revoked or suspended.")
        }
    }
}

/// The bridge the host exposes to a Mini App session (design section 5.2),
/// with declared-permission enforcement on the client side too: a method
/// the manifest did not declare a capability for is refused before it
/// reaches the platform, and sendData is validated against the declared
/// outbound schema before it leaves the device.
@MainActor
final class MiniAppBridge {
    private let manifest: MiniAppManifest
    private let repository: any MiniAppRepository
    private let miniAppId: String
    private let conversationId: String?
    private var storage: [String: String] = [:]

    init(manifest: MiniAppManifest, repository: any MiniAppRepository, miniAppId: String, conversationId: String?) {
        self.manifest = manifest
        self.repository = repository
        self.miniAppId = miniAppId
        self.conversationId = conversationId
    }

    enum BridgeError: Error {
        case notDeclared
        case invalidData
        case quotaExceeded
    }

    /// Scoped identity (design 5.1): display name and avatar only when
    /// declared — never the handle, email or Modula user id. The stable
    /// per-app pseudonymous id is derived on the server; the client never
    /// sees the real account id through this bridge.
    func getUser(displayName: String?, avatarURL: String?) throws -> [String: String] {
        guard manifest.bridgeMethodAllowed("getUser") else { throw BridgeError.notDeclared }
        var result: [String: String] = [:]
        if manifest.identityFields.contains("display_name"), let displayName { result["display_name"] = displayName }
        if manifest.identityFields.contains("avatar"), let avatarURL { result["avatar"] = avatarURL }
        return result
    }

    func storageSet(key: String, value: String) throws {
        guard manifest.bridgeMethodAllowed("storageSet") else { throw BridgeError.notDeclared }
        let projected = storage.values.reduce(0) { $0 + $1.utf8.count } + value.utf8.count
        guard projected <= manifest.storageQuotaKb * 1024 else { throw BridgeError.quotaExceeded }
        storage[key] = value
    }

    func storageGet(key: String) throws -> String? {
        guard manifest.bridgeMethodAllowed("storageGet") else { throw BridgeError.notDeclared }
        return storage[key]
    }

    /// Network is allowlist-only (design 5.1): any other origin is refused
    /// here, before a request exists.
    func fetchAllowed(url: URL) -> Bool {
        guard manifest.bridgeMethodAllowed("fetch") else { return false }
        guard let scheme = url.scheme, let host = url.host else { return false }
        let origin = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
        return manifest.networkAllowlist.contains(origin)
    }

    func sendData(payloadName: String, data: [String: JSONValue]) async throws {
        guard manifest.bridgeMethodAllowed("sendData") else { throw BridgeError.notDeclared }
        guard manifest.validateSendData(payloadName: payloadName, data: data) else { throw BridgeError.invalidData }
        try await repository.sendData(id: miniAppId, payloadName: payloadName, data: data, conversationId: conversationId)
    }
}
