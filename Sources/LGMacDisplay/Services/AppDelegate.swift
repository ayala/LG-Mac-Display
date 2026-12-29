import AppKit
import SwiftUI
import OSLog

/// Owns the status item and its transient menu panel.
/// Replaces MenuBarExtra to prevent unwanted auto-dismiss behavior
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    
    // MARK: - Properties
    
    private var statusItem: NSStatusItem?
    private var panel: StatusPanel?
    private var settingsWindowController: SettingsWindowController?
    private var onboardingWindow: NSWindow?
    private var uxTestingWindow: NSWindow?
    private var controller: TVController!
    private var displayLock: DisplayLockController!
    private let softwareUpdates = SoftwareUpdateController()
    private var eventMonitors: [Any] = []
    
    private let logger = Logger(subsystem: "com.lgmacdisplay", category: "AppDelegate")
    
    // MARK: - Application Lifecycle
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Initialize controller
        controller = TVController()
        displayLock = DisplayLockController(tv: controller, displayService: DisplayService())
        displayLock.log = { [weak self] level, message, metadata in
            self?.controller.diagnosticLogger.log(level: level, category: "DisplayLock", message: message, metadata: metadata)
        }

        #if UX_TESTING_APP
        controller.applyUXTestingFixture(.rooted)
        NSApp.setActivationPolicy(.regular)
        if let directory = ProcessInfo.processInfo.environment["LGTV_UX_SNAPSHOT_DIR"] {
            UXSnapshotRenderer(controller: controller, displayLock: displayLock).renderAll(to: URL(fileURLWithPath: directory))
            NSApp.terminate(nil)
            return
        }
        if let path = ProcessInfo.processInfo.environment["LGTV_UX_CHROME_DIR"] {
            Task {
                do {
                    let renderer = UXSnapshotRenderer(controller: controller, displayLock: displayLock)
                    try await renderer.renderChrome(to: URL(fileURLWithPath: path))
                } catch {
                    print("Window capture failed: \(error)")
                    exit(1)
                }
                NSApp.terminate(nil)
            }
            return
        }
        showUXTestingWindow()

        logger.info("\("UX testing window launched successfully", privacy: .public)")
        return
        #else
        
        // Set activation policy to hide dock icon (menu bar only)
        NSApp.setActivationPolicy(.accessory)
        
        // Set up status bar item
        setupStatusItem()

        setupMainMenu()

        controller.connectionStateDidChange = { [weak self] state in
            self?.displayLock.noteChange("connection")
            guard let statusItem = self?.statusItem else { return }
            StatusItemIconManager.updateStatusItem(statusItem, for: state)
        }
        controller.foregroundDidChange = { [weak self] _ in
            self?.displayLock.noteChange("foreground")
        }
        controller.configurationDidChange = { [weak self] _ in
            self?.displayLock.profileDidChange()
        }
        controller.displayStability = { [weak self] in
            self?.displayLock.displayStability ?? .stable
        }
        displayLock.startObservingDisplays()
        
        // Set up event monitors for dismiss handling
        setupEventMonitors()
        
        // Check if onboarding is needed
        checkOnboardingStatus()
        
        // Auto-connect if enabled and configuration exists (not during onboarding)
        if controller.configuration != nil {
            let hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
            if hasCompletedOnboarding {
                Task {
                    // Small delay to let the app fully initialize
                    try? await Task.sleep(for: .milliseconds(500))
                    await controller.autoConnectOnStartup()
                }
            }
        }
        
        logger.info("\("Application launched successfully", privacy: .public)")
        #endif
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        // Clean up event monitors
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()
        
        logger.info("Application terminating")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        #if UX_TESTING_APP
        return
        #else
        guard let controller = controller else { return }
        controller.refreshMediaKeyCapture()

        if panel?.isVisible == true {
            return
        }

        controller.handleAutomationTrigger(.appActivated)
        #endif
    }
    
    // MARK: - Status Item Setup
    
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        
        guard let button = statusItem?.button else {
            logger.error("\("Failed to create status bar button", privacy: .public)")
            return
        }
        
        // Set icon
        if let statusItem {
            StatusItemIconManager.updateStatusItem(statusItem, for: controller.connectionState)
        }
        
        // Left click shows the popover; right click (or Control-click) shows a short menu.
        button.action = #selector(statusItemClicked)
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        
        logger.info("Status bar item configured")
    }
    
    func applicationDidResignActive(_ notification: Notification) {
        hidePopover()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        hidePopover()
    }

    private func setupEventMonitors() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            self?.hidePopover()
        }) {
            eventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] event in
            guard let self, let panel, panel.isVisible else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53, panel.isKeyWindow {
                    hidePopover()
                    return nil
                }
            } else if event.window !== panel, event.window !== statusItem?.button?.window,
                      event.window?.level == .normal {
                // Other app windows dismiss the panel. A picker's tracking menu does not.
                hidePopover()
            }
            return event
        }) {
            eventMonitors.append(monitor)
        }
    }

    // MARK: - Popover Actions
    
    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let isSecondaryClick = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isSecondaryClick {
            hidePopover()
            showStatusMenu()
        } else {
            togglePopover()
        }
    }

    private func showStatusMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        if softwareUpdates.isEnabled {
            let updates = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
            updates.target = self
            updates.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit LG Mac Display", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)

        // Attaching the menu only for this click keeps left click free for the popover.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openSettings() {
        showSettingsWindow(pane: nil)
    }

    @objc private func checkForUpdates() {
        showSettingsWindow(pane: .general)
        softwareUpdates.checkForUpdates()
    }

    /// An accessory app has no menu bar of its own, but text fields still rely on the Edit menu
    /// for Cut, Copy and Paste, and Settings on the standard Command-comma.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit LG Mac Display", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    private func togglePopover() {
        if panel?.isVisible == true {
            hidePopover()
            return
        }
        guard let button = statusItem?.button, let window = button.window,
              let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        controller.handleAutomationTrigger(.menuOpened)
        let menu = MenuBarView(controller: controller, displayLock: displayLock, softwareUpdates: softwareUpdates) { [weak self] pane in
            self?.showSettingsWindow(pane: pane)
        }
        let panel = StatusPanel(menu: menu, anchor: anchor, bounds: screen.visibleFrame)
        self.panel = panel
        panel.present()
        NSApp.activate()
        softwareUpdates.menuOpened()
    }

    private func hidePopover() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func showSettingsWindow(pane: SettingsWindowController.Pane?) {
        hidePopover()
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                controller: controller,
                displayLock: displayLock,
                softwareUpdates: softwareUpdates
            )
        }
        settingsWindowController?.show(pane: pane)
    }
    
    // MARK: - Onboarding
    
    private func checkOnboardingStatus() {
        let hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
        let hasConfiguration = controller.configuration != nil
        
        // Show onboarding if not completed and no configuration exists
        if !hasCompletedOnboarding && !hasConfiguration {
            logger.info("First run detected, showing onboarding")
            showOnboarding()
        } else {
            logger.info("Onboarding already completed")
        }
    }
    
    private func showOnboarding() {
        let onboardingView = OnboardingView(controller: controller) { [weak self] in
            self?.logger.info("Onboarding completed")
            self?.onboardingWindow?.close()
            self?.onboardingWindow = nil
        }
        
        let hostingController = NSHostingController(rootView: onboardingView)
        
        // Create window for onboarding
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Welcome to LG Mac Display"
        window.styleMask = [.titled, .closable]
        window.center()
        window.setContentSize(NSSize(width: 500, height: 600))
        window.isReleasedWhenClosed = false
        onboardingWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        
        logger.info("Onboarding window displayed")
    }

    #if UX_TESTING_APP
    private func showUXTestingWindow() {
        let rootView = UXTestingRootView(controller: controller, displayLock: displayLock)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "LG Mac Display UX Validation"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.center()
        window.setContentSize(NSSize(width: 980, height: 720))
        window.minSize = NSSize(width: 820, height: 560)
        window.isReleasedWhenClosed = false

        uxTestingWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    #endif
}
