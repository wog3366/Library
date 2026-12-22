import Foundation
import Security

/// Where the key to the connected account is kept (tests keep it in memory).
protocol SecretStore: Sendable {
    func read() -> Data?
    /// Nil removes it.
    func write(_ data: Data?) throws
}

/// One entry of this iPhone's keychain. It never leaves this iPhone, not even in its backups.
struct KeychainEntry: SecretStore {
    struct Failure: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
        }
    }

    let name: String

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Library", kSecAttrAccount: name]
    }

    func read() -> Data? {
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return nil }
        return found as? Data
    }

    func write(_ data: Data?) throws {
        SecItemDelete(query as CFDictionary)
        guard let data else { return }
        var entry = query
        entry[kSecValueData] = data
        entry[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(entry as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
