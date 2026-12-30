import Testing
import Foundation
import Synchronization
@testable import LGMacDisplay

final class FixtureCredentials: CredentialStore {
    enum Failure: Error { case denied, collision, verification, removal }
    let failure: Failure?
    private let values = Mutex<[String: Data]>([:])
    init(_ failure: Failure? = nil) { self.failure = failure }

    func read(_ service: String, _ account: String) throws -> Data? {
        let result = values.withLock { $0[service + "/" + account] }
        if failure == .verification, service.hasPrefix("LG Mac Display"), result != nil {
            throw Failure.verification
        }
        return result
    }

    func add(_ data: Data, _ service: String, _ account: String) throws {
        if failure == .denied, service.hasPrefix("LG Mac Display") { throw Failure.denied }
        try values.withLock {
            let key = service + "/" + account
            guard $0[key] == nil else { throw Failure.collision }
            $0[key] = data
        }
    }

    func update(_ data: Data, _ service: String, _ account: String) throws {
        values.withLock { $0[service + "/" + account] = data }
    }

    func remove(_ service: String, _ account: String, matching: Data?) throws {
        if failure == .removal { throw Failure.removal }
        values.withLock {
            let key = service + "/" + account
            if matching == nil || $0[key] == matching { $0[key] = nil }
        }
    }
}

@Suite("KeychainManager Tests")
struct KeychainManagerTests {
    private let old = "com.lgtvmenubar.clientkeys"
    private let current = "LG Mac Display – TV pairing"
    private let fixture = Data("fixture".utf8)

    @Test("failed migration leaves the original intact", arguments: [
        FixtureCredentials.Failure.denied, .collision, .verification, .removal
    ])
    func failedMigration(_ failure: FixtureCredentials.Failure) throws {
        let store = FixtureCredentials(failure)
        let manager = KeychainManager(store: store)
        try store.add(fixture, old, "test")
        #expect(try manager.registrationKey(for: "test").legacy)
        if failure == .collision { try store.add(Data("other".utf8), current, "test") }
        #expect(throws: failure) {
            try manager.confirmLegacyKey("fixture", accepted: "fixture", for: "test")
        }
        #expect(try store.read(old, "test") == fixture)
        if failure == .collision { #expect(try manager.loadClientKey(for: "test") == "other") }
    }

    @Test("a changed source is never removed")
    func changed() throws {
        let store = FixtureCredentials()
        let manager = KeychainManager(store: store)
        try store.add(fixture, old, "test")
        try manager.confirmLegacyKey("previous", accepted: "previous", for: "test")
        #expect(try store.read(old, "test") == fixture)
        #expect(try manager.loadClientKey(for: "test") == "previous")
        try manager.deleteClientKey(for: "test")
        #expect(try manager.loadClientKey(for: "test") == nil)
    }

    @Test("optional credentials retain their original", arguments: ["ssh-key.", "password.", "hue.bridge."])
    func migrateSecret(prefix: String) throws {
        let store = FixtureCredentials()
        let manager = KeychainManager(store: store)
        try store.add(fixture, "com.lgtvmenubar.rootaccess", prefix)
        #expect(try manager.loadSecret(account: prefix) == fixture)
        let service = prefix == "hue.bridge." ? "LG Mac Display – Hue bridge" : "LG Mac Display – TV root access"
        #expect(try store.read(service, prefix) == fixture)
        try manager.saveSecret(Data([1]), account: prefix)
        #expect(try manager.loadSecret(account: prefix) == Data([1]))
        #expect(try store.read("com.lgtvmenubar.rootaccess", prefix) == fixture)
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
