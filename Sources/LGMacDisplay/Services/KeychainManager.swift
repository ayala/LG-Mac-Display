import Foundation
import Security

/// Login Keychain generic passwords with deferred pairing migration.
/// Security calls are thread-safe and item references stay local to each operation.
public final class KeychainManager: KeychainManagerProtocol, Sendable {
    private let store: any CredentialStore

    public init() { store = LoginCredentialStore() }
    init(store: any CredentialStore) { self.store = store }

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
        try registrationKey(for: ipAddress).key
    }

    public func registrationKey(for ipAddress: String) throws -> (key: String?, legacy: Bool) {
        let kind = Credential.pairing
        let current = try store.read(kind.rawValue, ipAddress)
        guard let data = try current ?? store.read(kind.previousService, ipAddress) else {
            return (nil, false)
        }
        guard let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            throw LGTVError.keychainError(KeychainError.dataConversionFailed)
        }
        return (value, current == nil)
    }

    public func confirmLegacyKey(_ original: String, accepted: String, for ipAddress: String) throws {
        guard !accepted.isEmpty else { return }
        let kind = Credential.pairing
        let data = Data(accepted.utf8)
        // Add only. A destination created during registration belongs to another operation.
        try store.add(data, kind.rawValue, ipAddress)
        guard try store.read(kind.rawValue, ipAddress) == data else {
            throw LGTVError.keychainError(KeychainError.dataConversionFailed)
        }
        // Preserve a different old credential if the TV issued a replacement.
        if data == Data(original.utf8) {
            try store.remove(kind.previousService, ipAddress, matching: data)
        }
    }

    public func deleteClientKey(for ipAddress: String) throws {
        try remove(.pairing, ipAddress)
    }

    public func saveSecret(_ secret: Data, account: String) throws {
        try save(secret, .secret(account), account)
    }

    public func loadSecret(account: String) throws -> Data? {
        let kind = Credential.secret(account)
        if let data = try store.read(kind.rawValue, account) { return data }
        guard let old = try store.read(kind.previousService, account) else { return nil }
        // Optional credentials have no TV registration handshake. Keep their originals
        // available until the user explicitly removes the credential.
        try? store.add(old, kind.rawValue, account)
        return old
    }

    public func deleteSecret(account: String) throws {
        try remove(.secret(account), account)
    }

    private func save(_ data: Data, _ kind: Credential, _ account: String) throws {
        if let current = try store.read(kind.rawValue, account) {
            if current != data { try store.update(data, kind.rawValue, account) }
        } else {
            try store.add(data, kind.rawValue, account)
        }
    }

    private func remove(_ kind: Credential, _ account: String) throws {
        for service in [kind.previousService, kind.rawValue] {
            try store.remove(service, account, matching: nil)
        }
    }
}

protocol CredentialStore: Sendable {
    func read(_ service: String, _ account: String) throws -> Data?
    func add(_ data: Data, _ service: String, _ account: String) throws
    func update(_ data: Data, _ service: String, _ account: String) throws
    func remove(_ service: String, _ account: String, matching: Data?) throws
}

private struct LoginCredentialStore: CredentialStore {
    private func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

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

    func read(_ service: String, _ account: String) throws -> Data? {
        guard let item = try reference(service, account) else { return nil }
        return try value(item)
    }

    private func value(_ item: CFTypeRef) throws -> Data {
        let search: [String: Any] = [kSecValueRef as String: item, kSecReturnData as String: true]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            throw LGTVError.keychainError(KeychainError.retrieveFailed(status))
        }
        return data
    }

    func add(_ data: Data, _ service: String, _ account: String) throws {
        var attributes = query(service, account)
        attributes[kSecAttrLabel as String] = service
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        attributes[kSecValueData as String] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw LGTVError.keychainError(KeychainError.saveFailed(status))
        }
    }

    func update(_ data: Data, _ service: String, _ account: String) throws {
        let status = SecItemUpdate(query(service, account) as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        guard status == errSecSuccess else {
            throw LGTVError.keychainError(KeychainError.saveFailed(status))
        }
    }

    func remove(_ service: String, _ account: String, matching: Data?) throws {
        guard let item = try reference(service, account) else { return }
        if let matching, try value(item) != matching { return }
        let status = SecItemDelete(match(item))
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LGTVError.keychainError(KeychainError.deleteFailed(status))
        }
    }
}
