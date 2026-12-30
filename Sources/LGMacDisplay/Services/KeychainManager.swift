import Foundation
import Security

/// Login Keychain generic passwords. Only explicit removal deletes an item.
/// Security calls are thread-safe and item references stay local to each operation.
public final class KeychainManager: KeychainManagerProtocol, Sendable {
    public init() {}

    private enum Credential: String {
        case pairing = "LG Mac Display – TV pairing"
        case hue = "LG Mac Display – Hue bridge"
        case shell = "LG Mac Display – TV root access"

        var previousService: String {
            self == .pairing ? "com.lgtvmenubar.clientkeys" : "com.lgtvmenubar.rootaccess"
        }

        static func secret(_ account: String) -> Self {
            account.hasPrefix("hue.bridge.") ? .hue : .shell
        }
    }

    public func saveClientKey(_ clientKey: String, for ipAddress: String) throws {
        try save(Data(clientKey.utf8), .pairing, ipAddress)
    }

    public func loadClientKey(for ipAddress: String) throws -> String? {
        guard let data = try load(.pairing, ipAddress) else { return nil }
        guard let value = String(data: data, encoding: .utf8) else {
            throw LGTVError.keychainError(KeychainError.dataConversionFailed)
        }
        return value
    }

    public func deleteClientKey(for ipAddress: String) throws {
        try remove(.pairing, ipAddress)
    }

    public func saveSecret(_ secret: Data, account: String) throws {
        try save(secret, .secret(account), account)
    }

    public func loadSecret(account: String) throws -> Data? {
        try load(.secret(account), account)
    }

    public func deleteSecret(account: String) throws {
        try remove(.secret(account), account)
    }

    private func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    // Request only a reference. Reading the password here would prompt under the old name.
    private func reference(_ service: String, _ account: String) throws -> CFTypeRef? {
        var search = query(service, account)
        search[kSecReturnRef as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item else {
            throw LGTVError.keychainError(KeychainError.retrieveFailed(status))
        }
        return item
    }

    private func match(_ item: CFTypeRef) -> CFDictionary {
        [kSecValueRef as String: item] as CFDictionary
    }

    private func resolve(_ kind: Credential, _ account: String) throws -> CFTypeRef? {
        if let current = try reference(kind.rawValue, account) { return current }
        guard let old = try reference(kind.previousService, account) else {
            // A concurrent request may have just renamed the item.
            return try reference(kind.rawValue, account)
        }

        // Keep the same item, password and access list. A persistent reference can
        // change with the service name, so use the live item reference throughout.
        let changes = [kSecAttrService as String: kind.rawValue,
                       kSecAttrLabel as String: kind.rawValue]
        let status = SecItemUpdate(match(old), changes as CFDictionary)
        switch status {
        case errSecSuccess:
            return old
        case errSecDuplicateItem, errSecItemNotFound:
            guard let current = try reference(kind.rawValue, account) else {
                throw LGTVError.keychainError(KeychainError.retrieveFailed(status))
            }
            return current
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            // Respect a denied request instead of immediately asking again.
            throw LGTVError.keychainError(KeychainError.retrieveFailed(status))
        default:
            // If the store cannot rename metadata, keep using its existing item.
            return old
        }
    }

    private func load(_ kind: Credential, _ account: String) throws -> Data? {
        guard let item = try resolve(kind, account) else { return nil }
        let search: [String: Any] = [kSecValueRef as String: item, kSecReturnData as String: true]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            throw LGTVError.keychainError(KeychainError.retrieveFailed(status))
        }
        return data
    }

    private func save(_ data: Data, _ kind: Credential, _ account: String) throws {
        let status: OSStatus
        if let item = try resolve(kind, account) {
            status = SecItemUpdate(match(item), [kSecValueData as String: data] as CFDictionary)
        } else {
            var attributes = query(kind.rawValue, account)
            attributes[kSecAttrLabel as String] = kind.rawValue
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            attributes[kSecValueData as String] = data
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw LGTVError.keychainError(KeychainError.saveFailed(status))
        }
    }

    private func remove(_ kind: Credential, _ account: String) throws {
        // Remove the legacy entry first so it cannot reappear after a deliberate removal.
        for service in [kind.previousService, kind.rawValue] {
            let status = SecItemDelete(query(service, account) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw LGTVError.keychainError(KeychainError.deleteFailed(status))
            }
        }
    }
}
