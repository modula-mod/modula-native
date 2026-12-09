import Foundation
import Security

struct KeychainStore: Sendable {
    let namespace: String
    private let service = "digital.modula.app.native.session"
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: namespace] }
    func load() throws -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw APIError.secureStorage }
        return result as? Data
    }
    func save(_ data: Data) throws {
        // Design section 14 floor: key material (including every E2EE
        // store, which all save through this type) is only accessible
        // while the device is unlocked, and never leaves this device.
        // Audit R10: this was AfterFirstUnlockThisDeviceOnly, which left
        // key material readable by a background process on a
        // locked-but-once-unlocked device.
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw APIError.secureStorage }
    }
    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError.secureStorage }
    }
}
