import CryptoKit
import Foundation

/// Dimon's own address, byte for byte as the Go chain defines it
/// (`chain/dimon/address.go` in the Dimon Blockchain repo). No other
/// chain's address format, prefix or cryptography appears here:
///
///     address = "dmn1" + lower-case RFC 4648 base32, no padding, of
///               ( version(1) || body(32) || checksum(4) )
///     checksum = SHA-256("dimon-address-checksum-v1\0" || version || body)[0:4]
///     body (0x01) = SHA-256("dimon-address-v1\0" || ed25519PublicKey(32))
///
/// 37 payload bytes encode to 60 base32 characters, so every address is
/// exactly 64 characters. Pinned against the Go test vectors in
/// `DimonWalletTests`; any drift breaks those tests on purpose.
enum DimonAddress {
    static let prefix = "dmn1"
    static let length = 64
    static let versionSingleSigner: UInt8 = 0x01
    static let versionMultisig: UInt8 = 0x02
    static let chainID = "dimon-devnet-1"

    enum Failure: Error, Equatable {
        case badPublicKeyLength
        case badShape
        case notLowercase
        case notBase32
        case notCanonical
        case unknownVersion
        case badChecksum
    }

    static func fromPublicKey(_ publicKey: Data) throws -> String {
        guard publicKey.count == 32 else { throw Failure.badPublicKeyLength }
        var input = Data("dimon-address-v1".utf8)
        input.append(0)
        input.append(publicKey)
        let body = Data(SHA256.hash(data: input))
        return encode(version: versionSingleSigner, body: body)
    }

    static func encode(version: UInt8, body: Data) -> String {
        var payload = Data([version])
        payload.append(body)
        var checksumInput = Data("dimon-address-checksum-v1".utf8)
        checksumInput.append(0)
        checksumInput.append(payload)
        payload.append(Data(SHA256.hash(data: checksumInput)).prefix(4))
        return prefix + base32Encode(payload)
    }

    /// Validates an address and returns its version byte. Rejects
    /// upper-case input, wrong length, unknown versions, non-canonical
    /// base32 trailing bits and bad checksums — the same refusals as Go.
    @discardableResult
    static func parse(_ address: String) throws -> UInt8 {
        guard address.count == length, address.hasPrefix(prefix) else { throw Failure.badShape }
        let body = String(address.dropFirst(prefix.count))
        guard body == body.lowercased() else { throw Failure.notLowercase }
        guard let raw = base32Decode(body), raw.count == 37 else { throw Failure.notBase32 }
        // Re-encoding must round-trip exactly; this rejects non-zero
        // padding bits in the final character (one payload, one spelling).
        guard base32Encode(raw) == body else { throw Failure.notCanonical }
        let version = raw[raw.startIndex]
        guard version == versionSingleSigner || version == versionMultisig else {
            throw Failure.unknownVersion
        }
        var checksumInput = Data("dimon-address-checksum-v1".utf8)
        checksumInput.append(0)
        checksumInput.append(raw.prefix(33))
        guard Data(SHA256.hash(data: checksumInput)).prefix(4) == raw.suffix(4) else {
            throw Failure.badChecksum
        }
        return version
    }

    static func isValid(_ address: String) -> Bool { (try? parse(address)) != nil }

    /// Display grouping only; the canonical string never changes.
    static func grouped(_ address: String) -> String {
        stride(from: 0, to: address.count, by: 8).map { start in
            let from = address.index(address.startIndex, offsetBy: start)
            let to = address.index(from, offsetBy: min(8, address.count - start))
            return String(address[from..<to])
        }.joined(separator: " ")
    }

    static func shortened(_ address: String) -> String {
        guard address.count == length else { return address }
        return "\(address.prefix(10))…\(address.suffix(6))"
    }

    // MARK: RFC 4648 base32, lower-case, no padding

    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")

    static func base32Encode(_ data: Data) -> String {
        var result = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                result.append(alphabet[Int((buffer >> UInt32(bits)) & 0x1F)])
            }
        }
        if bits > 0 {
            result.append(alphabet[Int((buffer << UInt32(5 - bits)) & 0x1F)])
        }
        return result
    }

    static func base32Decode(_ string: String) -> Data? {
        var result = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for character in string {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5) | UInt32(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                result.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        return result
    }
}

/// The off-chain identity-linking challenge, exactly as the Dimon bridge
/// defines it (`src/linking.ts`): domain-separated, NUL-joined, pinned to
/// `dimon-devnet-1`, single-signer only. There is no server binding yet,
/// so nothing in the app sends this anywhere or claims a link exists;
/// the core exists so the bytes can never drift when one does.
enum DimonLinkChallenge {
    static let domain = "modula-dimon-link-v1"

    struct Fields: Equatable, Sendable {
        let chainID: String
        let subjectRef: String
        let address: String
        let nonce: String
        let expiresAtMilliseconds: Int64
    }

    enum Failure: Error, Equatable { case invalid }

    static func bytes(for fields: Fields) throws -> Data {
        guard fields.chainID == DimonAddress.chainID,
              !fields.subjectRef.isEmpty, fields.subjectRef.utf16.count <= 128, // bridge JS string length (UTF-16 units), not Swift characters
              fields.subjectRef.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
              (try? DimonAddress.parse(fields.address)) == DimonAddress.versionSingleSigner,
              (32...128).contains(fields.nonce.count), fields.nonce.count.isMultiple(of: 2),
              fields.nonce.allSatisfy({ "0123456789abcdef".contains($0) }),
              fields.expiresAtMilliseconds > 0
        else { throw Failure.invalid }
        let parts = [domain, fields.chainID, fields.subjectRef, fields.address,
                     fields.nonce, String(fields.expiresAtMilliseconds)]
        var data = Data()
        for (index, part) in parts.enumerated() {
            if index > 0 { data.append(0) }
            data.append(Data(part.utf8))
        }
        return data
    }
}
