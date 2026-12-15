import CryptoKit
import Foundation
import Security

/// Who may create a Dimon wallet.
///
/// Age truth in native today (checked 2026-12-13): there is NO verified
/// age signal. Both age-shaped sources are self-declared:
/// - Live's birthdate (`LiveBirthdateDefaults`, captured at first go-live
///   for the server's Live rule, stored in UserDefaults and purged on
///   account change).
/// - FamilyCentre's server `TeenAge` / `ageGroup`
///   (adult/teen/young-teen/unknown), derived from a set-once date of
///   birth the user enters in a picker. `parentAgeVerified` there only
///   means a date of birth on file says 18+ — despite the name, it is not
///   identity-verified adulthood.
/// A self-declaration is not proof of adulthood, so neither source is
/// reused here, and `TeenAge` must never be wired in as verified age.
/// Fail-closed stands until a real verified-age signal exists.
///
/// Minors and unknown age therefore fail closed on the normal creation
/// path in every build, and in Release there is no other path at all.
/// The wallet entry stays visible and honestly labelled Test so the
/// surface can be seen and reviewed, but `current()` can only become
/// `.verifiedAdult` when a real verified-age signal exists and is wired
/// in deliberately.
///
/// The one exception is compile-time fenced, not a runtime flag: Andrei
/// explicitly authorised a Debug-only test wallet for his own phone on
/// 2026-12-13. That path exists only inside `#if DEBUG`, only for
/// `.unknown` age (never a known minor), and only after an explicit tap
/// and confirmation. It does not verify anyone's age, and no Debug
/// creation entry point or UI is compiled into Release.
enum DimonAgeGate: Equatable, Sendable {
    case verifiedAdult
    case minor
    case unknown

    static func current() -> DimonAgeGate {
        // No verified-age signal is reachable in native yet (see above).
        .unknown
    }

    var mayCreateWallet: Bool { self == .verifiedAdult }
}

/// The creation policy as a pure table, so the Release refusal can be
/// pinned by tests that themselves run in Debug.
///
/// This type grants nothing by itself. Normal creation never consults
/// the Debug allowance — `createWallet()` stays verified-adult only —
/// and the only call site that can act on it is inside `#if DEBUG`. The
/// allowance is fenced here too: a Release binary returns false for
/// unknown age whatever configuration it is handed, so there is no
/// bypass in Release to reach, by flag, defaults or otherwise.
enum DimonWalletCreationPolicy {
    enum BuildConfiguration: Equatable, Sendable {
        case debug
        case release
    }

    static func allowsCreation(ageGate: DimonAgeGate,
                               build: BuildConfiguration) -> Bool {
        switch ageGate {
        case .verifiedAdult:
            return true
        case .minor:
            return false
        case .unknown:
            #if DEBUG
            return build == .debug
            #else
            return false
            #endif
        }
    }
}

/// A self-custody Dimon test wallet: one Ed25519 key, generated on this
/// iPhone, stored only in the Keychain, keyed to the signed-in account.
///
/// - Modula never has custody: the private key is never sent, logged,
///   copied to defaults or files, or returned from this type. Callers
///   get an address, a public key, or a signature — nothing else.
/// - `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`: readable only while
///   this device is unlocked, never in a backup, never on another device.
/// - No mnemonic standard exists for Dimon, so there is no seed phrase:
///   losing or deleting this key loses the test wallet. Recovery and
///   custody are an open starred decision, not something this code
///   invents.
/// - Account switch and sign-out purge every wallet key through
///   `AccountScopedDefaultsPurge`, like all other account content: one
///   identity per phone, nothing of the previous account left behind.
struct DimonWalletStore: Sendable {
    static let service = "digital.modula.app.native.dimon.wallet"

    let accountId: String
    var ageGate: DimonAgeGate = .current()

    enum Failure: Error, Equatable {
        case ageGateClosed
        case walletAlreadyExists
        case noWallet
        case keychain(OSStatus)
    }

    struct Wallet: Equatable, Sendable {
        let address: String
        let publicKey: Data
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: accountId]
    }

    /// The existing wallet for this account, if one was ever created.
    func wallet() throws -> Wallet? {
        guard let key = try loadKey() else { return nil }
        let publicKey = key.publicKey.rawRepresentation
        return Wallet(address: try DimonAddress.fromPublicKey(publicKey), publicKey: publicKey)
    }

    /// The normal creation path, unchanged in every build: verified
    /// adults only. Refuses when the age gate is closed or a wallet
    /// already exists — creating never silently replaces a key.
    @discardableResult
    func createWallet() throws -> Wallet {
        guard ageGate.mayCreateWallet else { throw Failure.ageGateClosed }
        return try createKey()
    }

    #if DEBUG
    /// Debug-only test creation, authorised by Andrei on 2026-12-13 for
    /// his own phone. Compile-time fenced: this entry point does not
    /// exist in Release. Unknown age only — a known minor is refused in
    /// Debug too, and a verified adult uses the normal path — and the
    /// UI reaches it only through an explicit tap and a confirmation
    /// that says the age is not verified, the devnet is not reachable
    /// and nothing has value. Same real Ed25519 Keychain key and `dmn1`
    /// address as the normal path; no network call, no balance.
    @discardableResult
    func createDebugTestWallet() throws -> Wallet {
        guard ageGate == .unknown,
              DimonWalletCreationPolicy.allowsCreation(ageGate: ageGate, build: .debug)
        else { throw Failure.ageGateClosed }
        return try createKey()
    }
    #endif

    /// Generates a real Ed25519 key with CryptoKit and stores it in the
    /// Keychain. Private, so every caller above has already passed its
    /// own gate; refuses to silently replace an existing key.
    private func createKey() throws -> Wallet {
        guard try loadKey() == nil else { throw Failure.walletAlreadyExists }
        let key = Curve25519.Signing.PrivateKey()
        var attributes = query
        attributes[kSecValueData as String] = key.rawRepresentation
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        let publicKey = key.publicKey.rawRepresentation
        return Wallet(address: try DimonAddress.fromPublicKey(publicKey), publicKey: publicKey)
    }

    /// Signs a bridge linking challenge inside the store, so the private
    /// key never leaves it. No server binding exists yet; the app does
    /// not call this from any surface or claim a link.
    func signLinkChallenge(_ fields: DimonLinkChallenge.Fields) throws -> Data {
        guard let key = try loadKey() else { throw Failure.noWallet }
        let address = try DimonAddress.fromPublicKey(key.publicKey.rawRepresentation)
        guard fields.address == address else { throw DimonLinkChallenge.Failure.invalid }
        return try key.signature(for: DimonLinkChallenge.bytes(for: fields))
    }

    func deleteWallet() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.keychain(status)
        }
    }

    /// Deletes every Dimon wallet key on this device, for any account.
    /// Wired into the central account-change purge.
    static func purgeAll() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service]
        SecItemDelete(query as CFDictionary)
    }

    private func loadKey() throws -> Curve25519.Signing.PrivateKey? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw Failure.keychain(status)
        }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
    }
}
