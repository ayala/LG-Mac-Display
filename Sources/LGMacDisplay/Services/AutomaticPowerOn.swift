import Foundation

/// Scope the live display check to one automatic on command and its child work.
/// Network discovery, authentication and retries can all outlast the connection
/// to the display. Concurrent manual commands and off commands have no check.
enum AutomaticPowerOn {
    typealias Check = @MainActor @Sendable () -> Bool
    @TaskLocal static var displayPresent: Check?

    @MainActor static func validate() throws {
        guard let displayPresent else { return }
        try Task.checkCancellation()
        guard displayPresent() else { throw CancellationError() }
    }
}
