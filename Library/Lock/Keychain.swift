import Foundation
import Security

/// Where a secret is kept: the key to the connected account, the passcode (tests keep them in memory).
protocol SecretStore: Sendable {
    /// Nil when there is nothing. Throws when it cannot be read now, as while the iPhone is locked.
    func load() throws -> Data?
    /// Nil removes it.
    func write(_ data: Data?) throws
}

extension SecretStore {
    func read() -> Data? { try? load() }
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

    func load() throws -> Data? {
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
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
