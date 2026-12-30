import Testing
import Foundation
import Security
@testable import LGMacDisplay

/// Each test owns a unique synthetic account, never a TV address or actual bridge ID.
@Suite("KeychainManager Tests")
struct KeychainManagerTests {
    private let manager = KeychainManager()

    private func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func seed(_ service: String, _ account: String) throws -> CFTypeRef {
        var q = query(service, account)
        q[kSecValueData as String] = Data("fixture".utf8)
        q[kSecReturnRef as String] = true
        var ref: CFTypeRef?
        let status = SecItemAdd(q as CFDictionary, &ref)
        try #require(status == errSecSuccess)
        return try #require(ref)
    }

    private func checkIdentity(_ item: CFTypeRef, service: String, account: String) throws {
        var q = query(service, account)
        q[kSecAttrLabel as String] = service
        q[kSecReturnRef as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &found)
        try #require(status == errSecSuccess)
        #expect(CFEqual(item, found))
    }

    @Test("existing pairing is renamed once, then updated on the same item")
    func migratePairing() throws {
        let account = UUID().uuidString
        let old = "com.lgtvmenubar.clientkeys"
        let current = "LG Mac Display – TV pairing"
        let item = try seed(old, account)
        defer { try? manager.deleteClientKey(for: account) }
        for _ in 0..<2 {
            #expect(try manager.loadClientKey(for: account) == "fixture")
            try checkIdentity(item, service: current, account: account)
        }
        #expect(SecItemCopyMatching(query(old, account) as CFDictionary, nil) == errSecItemNotFound)
        try manager.saveClientKey("replacement", for: account)
        try checkIdentity(item, service: current, account: account)
        #expect(try manager.loadClientKey(for: account) == "replacement")
    }

    @Test("new credentials win without overwriting a legacy item")
    func collision() throws {
        let account = UUID().uuidString
        defer { try? manager.deleteClientKey(for: account) }
        #expect(try manager.loadClientKey(for: account) == nil)
        try manager.saveClientKey("current", for: account)
        let old = try seed("com.lgtvmenubar.clientkeys", account)
        #expect(try manager.loadClientKey(for: account) == "current")
        var result: CFTypeRef?
        let search: [String: Any] = [kSecValueRef as String: old, kSecReturnData as String: true]
        #expect(SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess)
        #expect(result as? Data == Data("fixture".utf8))
        try manager.deleteClientKey(for: account)
        #expect(try manager.loadClientKey(for: account) == nil)
    }

    @Test("root and bridge credentials keep their identity", arguments: ["ssh-key.", "password.", "hue.bridge."])
    func migrateSecret(prefix: String) throws {
        let account = prefix + UUID().uuidString
        let item = try seed("com.lgtvmenubar.rootaccess", account)
        defer { try? manager.deleteSecret(account: account) }
        let service = prefix == "hue.bridge." ? "LG Mac Display – Hue bridge" : "LG Mac Display – TV root access"
        #expect(try manager.loadSecret(account: account) == Data("fixture".utf8))
        try checkIdentity(item, service: service, account: account)
        let replacement = Data([0, 249, 2])
        try manager.saveSecret(replacement, account: account)
        try checkIdentity(item, service: service, account: account)
        #expect(try manager.loadSecret(account: account) == replacement)
    }

    // MARK: - KeychainError Tests (these don't require real keychain access)
    
    @Test("KeychainError.saveFailed provides localized description")
    func keychainErrorSaveFailedDescription() {
        let error = KeychainError.saveFailed(-25300)
        #expect(error.errorDescription?.contains("Failed to save to keychain") == true)
        #expect(error.errorDescription?.contains("-25300") == true)
    }
    
    @Test("KeychainError.retrieveFailed provides localized description")
    func keychainErrorRetrieveFailedDescription() {
        let error = KeychainError.retrieveFailed(-25300)
        #expect(error.errorDescription?.contains("Failed to retrieve from keychain") == true)
    }
    
    @Test("KeychainError.deleteFailed provides localized description")
    func keychainErrorDeleteFailedDescription() {
        let error = KeychainError.deleteFailed(-25300)
        #expect(error.errorDescription?.contains("Failed to delete from keychain") == true)
    }
    
    @Test("KeychainError.dataConversionFailed provides localized description")
    func keychainErrorDataConversionFailedDescription() {
        let error = KeychainError.dataConversionFailed
        #expect(error.errorDescription?.contains("Failed to convert data") == true)
    }
    
    @Test("KeychainError conforms to Error protocol")
    func keychainErrorConformsToError() {
        let error: Error = KeychainError.saveFailed(-25300)
        #expect(error is KeychainError)
    }
    
    @Test("KeychainError conforms to LocalizedError protocol")
    func keychainErrorConformsToLocalizedError() {
        let error: LocalizedError = KeychainError.saveFailed(-25300)
        #expect(error.errorDescription != nil)
    }
}
