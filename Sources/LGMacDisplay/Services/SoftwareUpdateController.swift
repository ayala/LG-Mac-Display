import Foundation
import Observation

#if Updater && !UX_TESTING_APP
import Combine
import Sparkle

/// Menu and Settings share inline feedback. Sparkle still verifies the update,
/// performs installation and handles required system authorization.
@MainActor
private final class UpdateDriver: SPUStandardUserDriver, SPUUpdaterDelegate {
    let menu = MenuUpdate()
    var cancelTransfer: (() -> Void)? {
        didSet { menu.canCancel = cancelTransfer != nil }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        guard menu.check == .checking else { return }
        if let available = offer(item) {
            menu.checked(available)
        } else {
            menu.failed("This update cannot be installed automatically.")
        }
    }

    override func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        guard menu.phase != nil else {
            super.showUserInitiatedUpdateCheck(cancellation: cancellation)
            return
        }
        cancelTransfer = cancellation
    }

    private func offer(_ item: SUAppcastItem) -> MenuUpdate.Offer? {
        guard item.signingValidationStatus == .succeeded, !item.isInformationOnlyUpdate,
              !item.isMajorUpgrade, !item.isCriticalUpdate else { return nil }
        return .init(build: item.versionString, version: item.displayVersionString)
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        menu.found(offer(item))
        // Leave install-on-quit and future checks with Sparkle. A user check
        // resumes the prepared installer with UI, including authorization.
        return false
    }

    override func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancelTransfer = nil
        let available = offer(item)
        let requested = menu.phase != nil
        if menu.accept(available, userInitiated: state.userInitiated, ready: state.stage == .installing) {
            reply(.install)
        } else if requested {
            // The signed build changed between the probe and click. Ask for a new click.
            menu.found(available)
            if available == nil { menu.failed("This update cannot be installed automatically.") }
            reply(.dismiss)
        } else if !state.userInitiated, let available {
            // A quiet reminder must not hold Sparkle's session open.
            menu.found(available)
            reply(.dismiss)
        } else {
            super.showUpdateFound(with: item, state: state) { [weak self] choice in
                self?.menu.found(choice == .dismiss ? available : nil)
                reply(choice)
            }
        }
    }

    override func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard menu.authorized else {
            super.showDownloadInitiated(cancellation: cancellation)
            return
        }
        cancelTransfer = cancellation
        menu.advance(to: .downloading)
    }

    override func showDownloadDidStartExtractingUpdate() {
        cancelTransfer = nil
        if menu.authorized { menu.advance(to: .extracting) }
        else { super.showDownloadDidStartExtractingUpdate() }
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard menu.authorized else {
            super.showReady(toInstallAndRelaunch: reply)
            return
        }
        menu.advance(to: .installing)
        reply(.install)
    }

    override func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        if !menu.authorized { super.showDownloadDidReceiveExpectedContentLength(expectedContentLength) }
    }

    override func showDownloadDidReceiveData(ofLength length: UInt64) {
        if !menu.authorized { super.showDownloadDidReceiveData(ofLength: length) }
    }

    override func showExtractionReceivedProgress(_ progress: Double) {
        if !menu.authorized { super.showExtractionReceivedProgress(progress) }
    }

    override func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                                       retryTerminatingApplication retry: @escaping () -> Void) {
        if !menu.authorized {
            super.showInstallingUpdate(withApplicationTerminated: terminated, retryTerminatingApplication: retry)
        }
    }

    override func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        menu.failed(error.localizedDescription)
        acknowledgement()
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        // Never hold up Sparkle to finish a visual transition.
        menu.willRelaunch()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        if menu.check == .checking { menu.checked(nil) }
        else { menu.found(nil) }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // A retry always revalidates the offer. Never carry consent into a later session.
        cancelTransfer = nil
        if menu.check == .checking || (menu.phase != nil && error != nil) {
            menu.failed(error?.localizedDescription ?? "The update check could not finish.")
        } else {
            menu.finish()
        }
    }
}

@MainActor @Observable
final class SoftwareUpdateController {
    private let driver = UpdateDriver(hostBundle: .main, delegate: nil)
    private var updater: SPUUpdater?
    @ObservationIgnored private var observations = Set<AnyCancellable>()
    var menu: MenuUpdate { driver.menu }
    private(set) var canCheckForUpdates = false
    var canCancel: Bool { menu.canCancel }

    func cancelUpdate() {
        let cancel = driver.cancelTransfer
        driver.cancelTransfer = nil
        cancel?()
    }

    init(startingUpdater: Bool = true) {
        guard Self.hasRequiredBundleConfiguration else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: driver)
        do {
            if startingUpdater { try updater.start() }
        } catch {
            return
        }
        self.updater = updater
        updater.publisher(for: \.canCheckForUpdates).sink { [weak self] in
            self?.canCheckForUpdates = $0
        }.store(in: &observations)
        updater.publisher(for: \.sessionInProgress).sink { [weak self] in
            self?.menu.sessionBusy = $0
        }.store(in: &observations)
    }

    var isEnabled: Bool { updater != nil }

    var automaticallyChecksForUpdates: Bool {
        get { updater?.automaticallyChecksForUpdates ?? false }
        set { updater?.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? false }
        set { updater?.automaticallyDownloadsUpdates = newValue }
    }

    var lastUpdateCheckDate: Date? {
        [menu.lastCheck, updater?.lastUpdateCheckDate].compactMap { $0 }.max()
    }

    func menuOpened() { probe(manual: false) }
    func checkForUpdates() { probe(manual: true) }

    private func probe(manual: Bool) {
        guard let updater, menu.beginCheck(manual: manual,
            automaticChecks: updater.automaticallyChecksForUpdates,
            available: updater.canCheckForUpdates && !updater.sessionInProgress) else { return }
        updater.checkForUpdateInformation()
    }

    func installUpdate() {
        guard let updater, updater.canCheckForUpdates, !updater.sessionInProgress, menu.request() else { return }
        updater.checkForUpdates()
    }

    private static var hasRequiredBundleConfiguration: Bool {
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String else { return false }
        return !feed.isEmpty && !key.isEmpty
    }
}
#else
@MainActor
final class SoftwareUpdateController {
    init(startingUpdater: Bool = true) {}
    let menu = MenuUpdate()
    #if UX_TESTING_APP
    var isEnabled = false
    var canCheckForUpdates: Bool { isEnabled }
    #else
    let isEnabled = false
    let canCheckForUpdates = false
    #endif
    var automaticallyDownloadsUpdates = false
    var lastUpdateCheckDate: Date? { menu.lastCheck }
    var automaticallyChecksForUpdates: Bool {
        get { false }
        set {}
    }
    var canCancel: Bool { menu.canCancel }
    func cancelUpdate() {}
    func menuOpened() {}
    func checkForUpdates() {}
    func installUpdate() {}
}
#endif
