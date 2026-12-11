import CryptoKit
import Foundation
#if canImport(Crypto) && !canImport(Darwin)
import Crypto
#endif

/// PQXDH S2 (PQXDH-DESIGN.md sections 3 and 5.1): ML-KEM-1024 key
/// encapsulation for the v2 hybrid handshake, behind one provider
/// interface so the construction never cares which implementation
/// backs it:
///
/// - iOS 26+: CryptoKit MLKEM1024 (platform implementation).
/// - Non-Apple platforms: swift-crypto's Crypto module, which ships
///   the same ML-KEM API backed by BoringSSL there. swift-crypto is
///   pinned to exactly 4.5.2 in the project.
/// - Below iOS 26 (deployment target is iOS 18): NO provider. This
///   file originally assumed swift-crypto would supply a BoringSSL
///   ML-KEM on Apple platforms; the pinned 4.5.2 does not. Its
///   Package.swift only defines CRYPTO_IN_SWIFTPM_FORCE_BUILD_API
///   (and links BoringSSL into the Crypto target) on non-Apple
///   platforms, and Sources/Crypto/KEM/MLKEM.swift is an exported
///   CryptoKit import otherwise, so Crypto.MLKEM1024 on iOS IS
///   CryptoKit's, with CryptoKit's iOS 26 availability (the CI
///   error that exposed this, 2026-12-10). Rather than pretend a
///   fallback exists, activeProvider is nil below iOS 26 and the
///   device stays v1-only through the designed fail-closed path
///   (no KEM enrolment, no KEM prekey published, never a broken or
///   hand-rolled v2). Giving iOS 18-25 a real ML-KEM needs an
///   audited implementation decision; it is not a build fix.
///
/// Private-key storage form (design section 3.3): the API's seed
/// representation only (the 64-byte FIPS 203 seed, d || z). Both
/// provider APIs expose a seed representation and storage is
/// seed-only; the expanded private-key form is not reconstructed
/// anywhere (swift-crypto 4.5.2 has no expanded-form private-key
/// initializer). Never a hand-serialised internal form.
///
/// TEST STATUS: everything in this file is UNEXECUTED — there is no
/// Xcode on the build host; the suites in P14E2EEV2Tests are owed
/// their first run at the Mac session (see SESSION-PACK 2026-12-10).
protocol E2EEKEMProvider: Sendable {
    /// Short stable name for logs/tests ("CryptoKit", "swift-crypto").
    var providerName: String { get }
    /// Generate a fresh keypair; returns the storable private
    /// representation (seed form).
    func generatePrivateRepresentation() throws -> Data
    /// Deterministic generation from a 64-byte FIPS 203 seed
    /// (ACVP key-generation vectors drive this).
    func privateRepresentation(seed: Data) throws -> Data
    /// Public key (exactly 1,568 bytes) for a stored representation
    /// (seed form only).
    func publicKey(privateRepresentation: Data) throws -> Data
    /// Encapsulate to a 1,568-byte public key: (shared secret, CT).
    func encapsulate(to publicKey: Data) throws -> (sharedSecret: Data, ciphertext: Data)
    /// Decapsulate a 1,568-byte ciphertext with a stored representation.
    func decapsulate(ciphertext: Data, privateRepresentation: Data) throws -> Data
}

enum E2EEKEMError: Error {
    case invalidPublicKeyLength
    case invalidCiphertextLength
    case invalidPrivateRepresentation
    case providerUnavailable
}

/// ML-KEM-1024 wire sizes (FIPS 203), pinned by the design.
enum E2EEKEMParameters {
    static let publicKeyLength = 1_568
    static let ciphertextLength = 1_568
    static let sharedSecretLength = 32
    static let seedLength = 64
}

#if canImport(Crypto) && !canImport(Darwin)
/// swift-crypto path (non-Apple only, where its Crypto target really
/// builds the BoringSSL-backed API; see the header note).
struct SwiftCryptoKEMProvider: E2EEKEMProvider {
    var providerName: String { "swift-crypto" }

    private func privateKey(from representation: Data) throws -> Crypto.MLKEM1024.PrivateKey {
        // Seed form only (design section 3.3): swift-crypto 4.5.2
        // MLKEM1024.PrivateKey has no rawRepresentation initializer
        // for the expanded form. The seed initializer requires the
        // publicKey argument explicitly (no default); nil lets the
        // implementation derive it from the seed.
        guard representation.count == E2EEKEMParameters.seedLength else {
            throw E2EEKEMError.invalidPrivateRepresentation
        }
        return try Crypto.MLKEM1024.PrivateKey(seedRepresentation: representation, publicKey: nil)
    }

    func generatePrivateRepresentation() throws -> Data {
        try Crypto.MLKEM1024.PrivateKey().seedRepresentation
    }

    func privateRepresentation(seed: Data) throws -> Data {
        guard seed.count == E2EEKEMParameters.seedLength else { throw E2EEKEMError.invalidPrivateRepresentation }
        return try Crypto.MLKEM1024.PrivateKey(seedRepresentation: seed, publicKey: nil).seedRepresentation
    }

    func publicKey(privateRepresentation: Data) throws -> Data {
        try privateKey(from: privateRepresentation).publicKey.rawRepresentation
    }

    func encapsulate(to publicKey: Data) throws -> (sharedSecret: Data, ciphertext: Data) {
        guard publicKey.count == E2EEKEMParameters.publicKeyLength else { throw E2EEKEMError.invalidPublicKeyLength }
        let pub = try Crypto.MLKEM1024.PublicKey(rawRepresentation: publicKey)
        // swift-crypto returns the KEM.EncapsulationResult struct;
        // the tuple destructuring form is CryptoKit's (below).
        let result = try pub.encapsulate()
        return (result.sharedSecret.withUnsafeBytes { Data($0) }, result.encapsulated)
    }

    func decapsulate(ciphertext: Data, privateRepresentation: Data) throws -> Data {
        guard ciphertext.count == E2EEKEMParameters.ciphertextLength else { throw E2EEKEMError.invalidCiphertextLength }
        let secret = try privateKey(from: privateRepresentation).decapsulate(ciphertext)
        return secret.withUnsafeBytes { Data($0) }
    }
}
#endif

/// CryptoKit path (iOS 26+ only; constructed behind an availability
/// check in E2EEKEM.activeProvider).
@available(iOS 26.0, *)
struct CryptoKitKEMProvider: E2EEKEMProvider {
    var providerName: String { "CryptoKit" }

    private func privateKey(from representation: Data) throws -> MLKEM1024.PrivateKey {
        // Seed form only (design section 3.3), same as the
        // swift-crypto provider; the seed initializer requires the
        // publicKey argument explicitly (no default).
        guard representation.count == E2EEKEMParameters.seedLength else {
            throw E2EEKEMError.invalidPrivateRepresentation
        }
        return try MLKEM1024.PrivateKey(seedRepresentation: representation, publicKey: nil)
    }

    func generatePrivateRepresentation() throws -> Data {
        try MLKEM1024.PrivateKey().seedRepresentation
    }

    func privateRepresentation(seed: Data) throws -> Data {
        guard seed.count == E2EEKEMParameters.seedLength else { throw E2EEKEMError.invalidPrivateRepresentation }
        return try MLKEM1024.PrivateKey(seedRepresentation: seed, publicKey: nil).seedRepresentation
    }

    func publicKey(privateRepresentation: Data) throws -> Data {
        try privateKey(from: privateRepresentation).publicKey.rawRepresentation
    }

    func encapsulate(to publicKey: Data) throws -> (sharedSecret: Data, ciphertext: Data) {
        guard publicKey.count == E2EEKEMParameters.publicKeyLength else { throw E2EEKEMError.invalidPublicKeyLength }
        let pub = try MLKEM1024.PublicKey(rawRepresentation: publicKey)
        // CryptoKit returns the same KEM.EncapsulationResult struct as
        // swift-crypto (sharedSecret / encapsulated), not a tuple.
        let result = try pub.encapsulate()
        return (result.sharedSecret.withUnsafeBytes { Data($0) }, result.encapsulated)
    }

    func decapsulate(ciphertext: Data, privateRepresentation: Data) throws -> Data {
        guard ciphertext.count == E2EEKEMParameters.ciphertextLength else { throw E2EEKEMError.invalidCiphertextLength }
        let secret = try privateKey(from: privateRepresentation).decapsulate(ciphertext)
        return secret.withUnsafeBytes { Data($0) }
    }
}

enum E2EEKEM {
    /// The provider this device will actually use: CryptoKit on
    /// iOS 26+, swift-crypto on non-Apple platforms. Nil below
    /// iOS 26 (see the header note) — the device is then v1-only.
    static var activeProvider: E2EEKEMProvider? {
        if #available(iOS 26.0, *) {
            return CryptoKitKEMProvider()
        }
        #if canImport(Crypto) && !canImport(Darwin)
        return SwiftCryptoKEMProvider()
        #else
        return nil
        #endif
    }

    /// Every provider compiled into this build (tests iterate this so
    /// both paths are exercised wherever both exist).
    static var allProviders: [E2EEKEMProvider] {
        var providers: [E2EEKEMProvider] = []
        if #available(iOS 26.0, *) { providers.append(CryptoKitKEMProvider()) }
        #if canImport(Crypto) && !canImport(Darwin)
        providers.append(SwiftCryptoKEMProvider())
        #endif
        return providers
    }

    /// Enrolment self-test (design section 5.1): generate, encapsulate,
    /// decapsulate, compare — on the exact path the device will use.
    /// A path that fails is treated as absent: fail closed to v1,
    /// never to a broken v2.
    static func selfTest(provider: E2EEKEMProvider) -> Bool {
        do {
            let representation = try provider.generatePrivateRepresentation()
            let publicKey = try provider.publicKey(privateRepresentation: representation)
            guard publicKey.count == E2EEKEMParameters.publicKeyLength else { return false }
            let (secret, ciphertext) = try provider.encapsulate(to: publicKey)
            let recovered = try provider.decapsulate(ciphertext: ciphertext, privateRepresentation: representation)
            return recovered == secret && secret.count == E2EEKEMParameters.sharedSecretLength
        } catch {
            return false
        }
    }

    /// The signature input for a KEM prekey (design section 3.3): the
    /// UTF-8 string "ModulaE2EE-KEM-v1" || kemKeyId (decimal) ||
    /// publicKey (base64), signed with the identity signing key.
    /// Binding the key id in from birth means a replayed old key under
    /// a new id fails verification.
    static func signatureInput(kemKeyID: Int, publicKey: Data) -> Data {
        Data("ModulaE2EE-KEM-v1\(kemKeyID)\(publicKey.base64EncodedString())".utf8)
    }
}

/// A peer's signed KEM prekey as carried in a bundle (design
/// section 3.2's structured kemPrekey form).
struct E2EEKEMPrekey: Codable, Sendable {
    var keyID: Int
    var publicKey: Data
    var signature: Data
}
