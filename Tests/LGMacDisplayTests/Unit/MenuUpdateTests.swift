import Testing
@testable import LGMacDisplay

@Suite("Menu updates") @MainActor
struct MenuUpdateTests {
    private let offer = MenuUpdate.Offer(build: "32", version: "1.0")

    @Test func requiresIdleSessionAndKnownUpdate() {
        let menu = MenuUpdate()
        #expect(!menu.request())
        menu.found(offer)
        menu.sessionBusy = true
        #expect(!menu.request())
        menu.sessionBusy = false
        #expect(menu.request())
        #expect(!menu.request())
        #expect(!menu.authorized)
        menu.found(nil)
        #expect(menu.offer == nil && menu.phase == nil)
    }

    @Test func oneClickOnlyAppliesToThatBuild() {
        let menu = MenuUpdate()
        menu.found(offer)
        #expect(menu.request())
        let changed = MenuUpdate.Offer(build: "33", version: offer.version)
        let accepted = menu.accept(changed, userInitiated: true, ready: false)
        #expect(!accepted)
        #expect(!menu.authorized && menu.offer == nil)
        menu.found(offer)
        #expect(menu.request())
        #expect(!menu.accept(offer, userInitiated: false, ready: true))
        #expect(!menu.authorized)
    }

    @Test(arguments: [true, false])
    func freshAndStagedUpdates(ready: Bool) {
        let menu = MenuUpdate()
        menu.found(offer)
        #expect(menu.request())
        #expect(menu.phase == .checking)
        #expect(menu.accept(offer, userInitiated: true, ready: ready))
        #expect(menu.authorized)
        #expect(menu.phase == (ready ? .installing : .checking))
        if !ready {
            menu.advance(to: .downloading)
            #expect(menu.phase == .downloading)
            menu.advance(to: .extracting)
            #expect(menu.phase == .extracting)
            menu.advance(to: .installing)
        }
        #expect(menu.phase == .installing)
        menu.finish()
        #expect(menu.offer == offer && menu.phase == nil && !menu.authorized)
        #expect(!menu.accept(offer, userInitiated: true, ready: true))
    }

    @Test func cachedDownloadSkipsNetworkPhase() {
        let menu = MenuUpdate()
        menu.found(offer)
        #expect(menu.request())
        #expect(menu.accept(offer, userInitiated: true, ready: false))
        #expect(menu.phase == .checking)
        menu.advance(to: .extracting)
        #expect(menu.phase == .extracting)
        #expect(!menu.request())
        menu.advance(to: .installing)
        #expect(menu.phase == .installing)
    }

    @Test func cancellationOrFailureRequiresFreshAuthorization() {
        let menu = MenuUpdate()
        menu.found(offer)
        #expect(menu.request())
        #expect(menu.accept(offer, userInitiated: true, ready: false))
        menu.advance(to: .downloading)
        #expect(!menu.request())
        menu.finish()
        menu.advance(to: .extracting)
        #expect(menu.phase == nil && menu.offer == offer)
        #expect(menu.request())
        #expect(!menu.authorized)
        #expect(menu.accept(offer, userInitiated: true, ready: true))
        #expect(menu.phase == .installing)
    }

    @Test func pillTracksOfferTransferRelaunchAndRetry() {
        let menu = MenuUpdate()
        #expect(!menu.isVisible)
        menu.found(offer)
        #expect(menu.isVisible)
        #expect(menu.request())
        menu.sessionBusy = true
        #expect(menu.isVisible)
        #expect(menu.accept(offer, userInitiated: true, ready: false))
        menu.advance(to: .downloading)
        #expect(menu.isVisible)
        menu.advance(to: .installing)
        menu.willRelaunch()
        #expect(!menu.isVisible && !menu.request())
        menu.finish()
        menu.sessionBusy = false
        #expect(menu.isVisible && menu.phase == nil)
        menu.found(nil)
        #expect(!menu.isVisible)
    }

    @Test func menuChecksRespectPreferencesAndManualChecksStillWork() {
        let menu = MenuUpdate()
        #expect(!menu.beginCheck(manual: false, automaticChecks: false, available: true))
        #expect(!menu.beginCheck(manual: true, automaticChecks: false, available: false))
        #expect(menu.beginCheck(manual: true, automaticChecks: false, available: true))
        #expect(menu.check == .checking && !menu.isVisible)
        menu.checked(nil)
        #expect(menu.check == .current && menu.lastCheck != nil)
    }

    @Test func releaseBetweenOpeningsAppearsWithoutASecondSession() {
        let menu = MenuUpdate()
        func open() -> Bool { menu.beginCheck(manual: false, automaticChecks: true, available: true) }
        #expect(open())
        #expect(!open())
        #expect(!menu.beginCheck(manual: true, automaticChecks: true, available: true))
        menu.checked(nil)
        #expect(!menu.isVisible)
        #expect(open())
        menu.sessionBusy = true
        menu.checked(offer)
        #expect(!menu.isVisible && !menu.authorized)
        menu.sessionBusy = false
        #expect(menu.isVisible && !open())
        #expect(menu.request())
        #expect(!open())
        #expect(menu.accept(offer, userInitiated: true, ready: false))
        menu.advance(to: .downloading)
        menu.checked(nil)
        #expect(menu.phase == .downloading && menu.authorized)
    }

    @Test func errorsPermitRetryWithoutReusingConsent() {
        let menu = MenuUpdate()
        menu.sessionBusy = true
        #expect(!menu.beginCheck(manual: false, automaticChecks: true, available: true))
        menu.sessionBusy = false
        #expect(menu.beginCheck(manual: true, automaticChecks: false, available: true))
        menu.failed("Offline")
        #expect(menu.check == .failed("Offline") && !menu.isVisible)
        #expect(menu.beginCheck(manual: true, automaticChecks: false, available: true))
        menu.checked(offer)
        #expect(menu.request())
        #expect(menu.accept(offer, userInitiated: true, ready: true))
        menu.failed("Cancelled")
        #expect(!menu.authorized && menu.phase == nil && menu.isVisible)
        #expect(menu.beginCheck(manual: true, automaticChecks: false, available: true))
        #expect(!menu.request())
        menu.checked(nil)
        #expect(!menu.isVisible && menu.check == .current)
    }
}
