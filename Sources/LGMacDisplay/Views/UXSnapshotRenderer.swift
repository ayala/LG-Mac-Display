#if UX_TESTING_APP
import AppKit
import SwiftUI

// Snapshot hosts don't have the LG panel in the rooted fixture attached.
private struct SnapshotDisplay: DisplayServiceProtocol {
    let mode: DisplayModeSpec
    let canControlHDR = true

    func displays() -> [DisplayInfo] {
        [DisplayInfo(displayID: 1, uuid: "snapshot", name: "LG C2", vendorID: DisplayInfo.lgVendorID,
                     isBuiltIn: false, currentMode: mode, hdrSupported: true, hdrEnabled: true)]
    }

    func availableModes(forDisplayUUID uuid: String) -> [DisplayModeSpec] { [mode] }
    func setMode(_ mode: DisplayModeSpec, displayUUID: String) throws { throw DisplayServiceError.displayNotFound }
    func setHDR(_ enabled: Bool, displayUUID: String) throws { throw DisplayServiceError.displayNotFound }
}

/// Renders the menu and every Settings pane to PNG files, in each state worth looking at.
///
/// Drawing happens inside the app, so it needs neither Screen Recording nor Accessibility
/// permission and can run from a script or an agent's shell.
@MainActor
struct UXSnapshotRenderer {
    let controller: TVController
    let displayLock: DisplayLockController

    static func configureUpdate(_ menu: MenuUpdate, scenario: TVController.UXScenario) {
        guard [.updateAvailable, .updateDownloading, .updateInstalling, .updateChecking,
               .updateCurrent, .updateError].contains(scenario) else { return }
        let offer = MenuUpdate.Offer(build: "44", version: "1.1")
        menu.found(nil)
        _ = menu.beginCheck(manual: true, automaticChecks: false, available: true)
        switch scenario {
        case .updateChecking: return
        case .updateCurrent: menu.checked(nil)
        case .updateError: menu.failed("The update server could not be reached.")
        case .updateAvailable: menu.checked(offer)
        default:
            menu.checked(offer)
            _ = menu.request()
            _ = menu.accept(offer, userInitiated: true, ready: scenario == .updateInstalling)
            if scenario == .updateDownloading {
                menu.advance(to: .downloading)
                menu.canCancel = true
            }
        }
    }

    func renderAll(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = appearance == .darkAqua ? "dark" : "light"

            for scenario in TVController.UXScenario.allCases {
                controller.applyUXTestingFixture(scenario)
                let updates = SoftwareUpdateController(startingUpdater: false)
                Self.configureUpdate(updates.menu, scenario: scenario)
                render(MenuBarView(controller: controller, displayLock: displayLock, softwareUpdates: updates).background(Color(nsColor: .windowBackgroundColor)), width: MenuBarView.width, height: nil, appearance: appearance, to: directory.appendingPathComponent("menu-\(scenario.rawValue)-\(suffix).png"))
            }

            controller.applyUXTestingFixture(.rooted)
            let snapshotLock = controller.configuration?.displayLock.mode.map {
                DisplayLockController(tv: controller, displayService: SnapshotDisplay(mode: $0))
            } ?? displayLock
            let panes: [(SettingsWindowController.Pane, AnyView)] = [
                (.tv, AnyView(TVSettingsPane(controller: controller))),
                (.sound, AnyView(SoundSettingsPane(controller: controller))),
                (.lighting, AnyView(LightingPane(store: controller.lighting))),
                (.picture, AnyView(PictureSettingsPane(controller: controller))),
                (.automation, AnyView(AutomationSettingsPane(controller: controller))),
                (.display, AnyView(DisplaySettingsPane(controller: controller, displayLock: snapshotLock))),
                (.panelCare, AnyView(PanelCareSettingsPane(controller: controller))),
                (.general, AnyView(GeneralSettingsPane(controller: controller, softwareUpdates: nil))),
                (.advanced, AnyView(AdvancedSettingsPane(controller: controller)))
            ]
            for (pane, view) in panes {
                render(view, width: SettingsWindowController.paneWidth, height: pane.height, appearance: appearance, to: directory.appendingPathComponent("settings-\(pane.rawValue)-\(suffix).png"))
            }

            for scenario in [TVController.UXScenario.updateChecking, .updateCurrent, .updateError,
                             .updateAvailable, .updateDownloading, .updateInstalling] {
                let updates = SoftwareUpdateController(startingUpdater: false)
                updates.isEnabled = true
                Self.configureUpdate(updates.menu, scenario: scenario)
                render(GeneralSettingsPane(controller: controller, softwareUpdates: updates, volumeScenario: .volumeMac),
                       width: SettingsWindowController.paneWidth, height: SettingsWindowController.Pane.general.height,
                       appearance: appearance, to: directory.appendingPathComponent("settings-general-\(scenario.rawValue)-\(suffix).png"))
            }

            for scenario in [TVController.UXScenario.volumePermission, .volumeSelected, .volumeDisconnected, .volumeAny, .volumeMac, .volumeOffline, .volumeDisabled] {
                render(GeneralSettingsPane(controller: controller, softwareUpdates: nil, volumeScenario: scenario),
                       width: SettingsWindowController.paneWidth, height: SettingsWindowController.Pane.general.height,
                       appearance: appearance, to: directory.appendingPathComponent("settings-general-\(scenario.rawValue)-\(suffix).png"))
            }

            for scenario in [TVController.UXScenario.mixedLights, .hueWhite] {
                controller.applyUXTestingFixture(scenario)
                render(LightingPane(store: controller.lighting), width: SettingsWindowController.paneWidth,
                       height: 960, appearance: appearance,
                       to: directory.appendingPathComponent("settings-lighting-\(scenario.rawValue)-\(suffix).png"))
            }
            for brand in LightBrand.allCases {
                render(LightingPane(store: controller.lighting, adding: brand), width: SettingsWindowController.paneWidth,
                       height: 460, appearance: appearance,
                       to: directory.appendingPathComponent("settings-add-\(brand)-\(suffix).png"))
            }

            // Show the whole automation section, including controls below the scroll fold.
            for enabled in [false, true] {
                controller.applyUXTestingFixture(enabled ? .wakeBrightness : .deskStrip)
                let state = enabled ? "on" : "off"
                render(LightingPane(store: controller.lighting), width: SettingsWindowController.paneWidth,
                       height: 960, appearance: appearance,
                       to: directory.appendingPathComponent("settings-lighting-wake-\(state)-\(suffix).png"))
            }

            controller.applyUXTestingFixture(.automationPaused)
            render(AutomationSettingsPane(controller: controller), width: SettingsWindowController.paneWidth, height: SettingsWindowController.Pane.automation.height, appearance: appearance, to: directory.appendingPathComponent("settings-automation-paused-\(suffix).png"))

            controller.applyUXTestingFixture(.noTV)
            for step in OnboardingStep.allCases {
                render(OnboardingView(controller: controller, previewStep: step)
                    .background(Color(nsColor: .windowBackgroundColor)), width: 500, height: 600,
                    appearance: appearance, to: directory.appendingPathComponent("onboarding-\(step)-\(suffix).png"))
            }
            render(PictureSettingsPane(controller: controller), width: SettingsWindowController.paneWidth, height: SettingsWindowController.Pane.picture.height, appearance: appearance, to: directory.appendingPathComponent("settings-picture-unavailable-\(suffix).png"))
            render(TVSettingsPane(controller: controller), width: SettingsWindowController.paneWidth, height: SettingsWindowController.Pane.tv.height, appearance: appearance, to: directory.appendingPathComponent("settings-tv-empty-\(suffix).png"))
        }
    }

    private func render<Content: View>(_ view: Content, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name, to url: URL) {
        let hosting = NSHostingView(rootView: view.frame(width: width, height: height))
        hosting.layoutSubtreeIfNeeded()
        let size = NSSize(width: width, height: height ?? ceil(hosting.fittingSize.height) + 2)

        // Controls only draw fully inside a window; this one is never shown.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        // Let SwiftUI run its first update pass (onAppear, tasks) before drawing.
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        hosting.layoutSubtreeIfNeeded()

        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
