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
/// - a launch grant that does not match the item being opened (grant id,
///   version, kind and manifest id are cross-checked before launch);
/// - a package with no pinned hash, no hash recorded at install time, or
///   a hash that does not match the hash pinned at install;
/// - an unsigned RN package, judged from the launch grant, not the
///   catalogue item;
/// - an app whose min_host_version or declared bridge version exceeds
///   what this client provides (sections 5.3 and 6.3);
/// - a manifest of an unknown kind, or one that declares remote or
///   executable content (both refused at parse time in MiniAppManifest —
///   such an app never reaches here);
/// - any attempt to load code from outside the package: there is no code
///   loading path in this host at all.
///
/// RN launch is refused closed in this build (B4): the bridge in this file
/// is only connected to the declarative renderer. The module runtime that
/// ModuleHost reads resolves bundled and account-cached module manifests
/// only, so a Mini App id cannot be registered with it from here, and
/// presenting ModuleHost would launch nothing enforceable. Rather than
/// open an RN Mini App without its declared permissions enforced, verify
/// refuses it plainly. Declarative apps, which render from data through
/// the bridge, are unaffected.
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
                            Text("By \(item.publisherDisplay)")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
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
                // Backstop only: verify refuses RN apps before this point
                // (see the header comment). Never fall through to a runtime
                // the bridge is not connected to.
                ContentUnavailableView {
                    Label("This Mini App can't be opened", systemImage: "exclamationmark.shield")
                } description: {
                    Text("React Native Mini Apps are refused in this build because the bridge is not connected to the module runtime, so their declared permissions could not be enforced.")
                }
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
            // Cross-check the grant against the item being opened (B2): a
            // grant for a different app, version or kind must never launch
            // this one.
            guard grant.miniAppId == item.id else {
                phase = .refused("The launch grant was issued for a different Mini App, so this one cannot be opened.")
                return
            }
            guard grant.kind == item.kind else {
                phase = .refused("The launch grant does not match this Mini App's kind, so it cannot be opened.")
                return
            }
            guard grant.version == item.version else {
                phase = .refused("The launch grant is for a different version of this Mini App. Please reinstall it so the granted version can be opened.")
                return
            }
            guard let manifest = grant.manifest else {
                phase = .refused("This Mini App's manifest does not meet the current contract, so it cannot be opened.")
                return
            }
            guard manifest.id == item.id, manifest.id == grant.miniAppId else {
                phase = .refused("The manifest in the launch grant does not belong to this Mini App, so it cannot be opened.")
                return
            }
            guard manifest.version == grant.version, manifest.kind == grant.kind else {
                phase = .refused("The manifest in the launch grant does not match the granted version, so this Mini App cannot be opened.")
                return
            }
            // Host and bridge version refusal (B1, sections 5.3 and 6.3).
            if let refusal = manifest.hostCompatibilityRefusal {
                phase = .refused(refusal)
                return
            }
            if item.kind != "declarative" {
                // Hash refusal (B2): a missing pinned hash refuses, on either
                // side. The grant must carry a hash and install must have
                // recorded the same hash; silence is not a pass.
                guard let hash = grant.packageHash, !hash.isEmpty else {
                    phase = .refused("This Mini App has no pinned package hash in its launch grant, so it cannot be verified.")
                    return
                }
                guard let pinned = store.installedHashes[item.id], !pinned.isEmpty else {
                    phase = .refused("No pinned package hash was recorded when this Mini App was installed, so it cannot be verified. Please reinstall it.")
                    return
                }
                guard pinned == hash else {
                    phase = .refused("The package has changed since it was installed. Please reinstall it so the new version can be reviewed.")
                    return
                }
                if let itemHash = item.packageHash, itemHash != hash {
                    phase = .refused("The catalogue hash for this Mini App does not match its launch grant, so it cannot be opened.")
                    return
                }
                // Signed refusal (B2): read from the launch grant, never from
                // the possibly stale catalogue item.
                guard grant.signed else {
                    phase = .refused("This Mini App is not signed, so it cannot be opened.")
                    return
                }
            }
            // RN refusal (B4): refused closed — see the header comment. The
            // bridge is connected only to the declarative renderer in this
            // build, so an RN app would run without enforcement.
            if item.kind == "rn" {
                phase = .refused("React Native Mini Apps cannot be opened yet: the bridge is not connected to the module runtime in this build, so this app would run without its declared permissions being enforced. It has been refused rather than opened unenforced.")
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
