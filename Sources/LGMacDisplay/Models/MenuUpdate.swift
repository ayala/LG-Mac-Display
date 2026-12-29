import Foundation
import Observation

/// A click authorizes one signed build in one user-initiated Sparkle session.
@MainActor @Observable
final class MenuUpdate {
    struct Offer: Equatable {
        let build: String
        let version: String
    }

    enum Phase: String {
        case checking = "Checking…"
        case downloading = "Downloading…"
        case extracting = "Preparing…"
        case installing = "Installing…"
    }

    enum Check: Equatable {
        case idle, checking, current, failed(String)
    }

    var canCancel = false
    private(set) var lastCheck: Date?
    private(set) var check: Check = .idle
    private(set) var offer: Offer?
    private(set) var phase: Phase?
    private(set) var authorized = false
    var sessionBusy = false
    private(set) var relaunching = false

    var isVisible: Bool {
        offer != nil && !relaunching && (phase != nil || !sessionBusy)
    }

    // A probe is informational. It can never authorize a download or install.
    func beginCheck(manual: Bool, automaticChecks: Bool, available: Bool) -> Bool {
        guard available, !sessionBusy, phase == nil, check != .checking,
              manual || (automaticChecks && offer == nil) else { return false }
        check = .checking
        return true
    }

    func checked(_ value: Offer?) {
        guard check == .checking else { return }
        lastCheck = Date()
        found(value)
        if value == nil { check = .current }
    }

    func failed(_ message: String) {
        finish()
        check = .failed(message)
    }

    func willRelaunch() {
        if authorized { relaunching = true }
    }

    func found(_ value: Offer?) {
        check = .idle
        offer = value
        finish()
    }

    func request() -> Bool {
        guard offer != nil, phase == nil, !sessionBusy, check != .checking else { return false }
        check = .idle
        phase = .checking
        return true
    }

    func accept(_ value: Offer?, userInitiated: Bool, ready: Bool) -> Bool {
        guard phase == .checking, !authorized, userInitiated, let value, value == offer else {
            found(nil)
            return false
        }
        authorized = true
        // A cached archive can go directly to extraction. Wait for Sparkle's
        // download callback before announcing a network transfer.
        if ready { phase = .installing }
        return true
    }

    func advance(to next: Phase) {
        if authorized { phase = next }
    }

    func finish() {
        phase = nil
        authorized = false
        relaunching = false
    }
}
