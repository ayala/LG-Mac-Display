#if UX_TESTING_APP
import AppKit
import ScreenCaptureKit

extension UXSnapshotRenderer {
    /// WindowServer must composite the material and toolbar. Limit the capture
    /// to our own fixture windows, including a backdrop instead of the desktop.
    func renderChrome(to directory: URL) async throws {
        guard let screen = NSScreen.main else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bounds = screen.visibleFrame
        let backdrop = NSWindow(contentRect: NSRect(x: bounds.midX - 400, y: bounds.minY - 60,
            width: 800, height: bounds.height + 120), styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.backgroundColor = NSColor(srgbRed: 0.82, green: 0.18, blue: 0.16, alpha: 1)
        backdrop.hasShadow = false
        backdrop.orderFront(nil)
        defer { backdrop.orderOut(nil) }
        NSApp.activate()
        let anchor = NSRect(x: bounds.midX - 12, y: bounds.midY + 190, width: 24, height: 24)
        let settings = SettingsWindowController(controller: controller, displayLock: displayLock, softwareUpdates: nil)
        guard let window = settings.window else { throw CocoaError(.fileNoSuchFile) }
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            backdrop.backgroundColor = NSColor(srgbRed: 0.82, green: 0.18, blue: 0.16, alpha: 1)
            controller.applyUXTestingFixture(.deskStrip)
            let updates = SoftwareUpdateController(startingUpdater: false)
            let menu = MenuBarView(controller: controller, displayLock: displayLock, softwareUpdates: updates)
            let panel = StatusPanel(menu: menu, anchor: anchor, bounds: bounds)
            panel.appearance = NSAppearance(named: appearance)
            // A display filter can omit shadows. Capture the panel and backdrop
            // as one window group to include the real WindowServer composition.
            backdrop.addChildWindow(panel, ordered: .above)
            panel.present()
            let firstFrame = panel.frame
            // ScreenCaptureKit may not have registered the new window yet.
            for attempt in 0..<12 {
                do {
                    try await capture(panel, over: backdrop, to: directory.appending(path: "first-\(suffix).png"), settle: false)
                    break
                } catch where attempt < 11 {
                    continue
                }
            }
            guard panel.frame == firstFrame else { throw CaptureError.resize }
            try await capture(panel, over: backdrop, to: directory.appending(path: "panel-\(suffix).png"))
            guard panel.frame == firstFrame else { throw CaptureError.resize }
            let original = panel.frame
            for scenario in [TVController.UXScenario.updateAvailable, .updateDownloading, .updateInstalling] {
                Self.configureUpdate(updates.menu, scenario: scenario)
                try await capture(panel, over: backdrop, to: directory.appending(path: "panel-\(scenario.rawValue)-\(suffix).png"))
                guard panel.frame == original else { throw CaptureError.resize }
            }
            updates.menu.found(nil)
            controller.applyUXTestingFixture(.noTV)
            try await capture(panel, over: backdrop, to: directory.appending(path: "panel-empty-\(suffix).png"))
            guard panel.frame.maxY == original.maxY, panel.frame.height < original.height else {
                throw CaptureError.resize
            }
            controller.applyUXTestingFixture(.mixedLights)
            try await capture(panel, over: backdrop, to: directory.appending(path: "panel-expanded-\(suffix).png"))
            guard panel.frame.maxY == original.maxY, panel.frame.height > original.height else {
                throw CaptureError.resize
            }
            backdrop.removeChildWindow(panel)
            panel.cancelOperation(nil)
            guard !panel.isVisible, panel.childWindows?.isEmpty != false else { throw CaptureError.dismissal }

            // A cached offer is present before SwiftUI builds the next footer.
            // Compare its first visible frame with a settled one on the same panel.
            controller.applyUXTestingFixture(.deskStrip)
            Self.configureUpdate(updates.menu, scenario: .updateAvailable)
            let reopened = StatusPanel(menu: menu, anchor: anchor, bounds: bounds)
            reopened.appearance = NSAppearance(named: appearance)
            backdrop.addChildWindow(reopened, ordered: .above)
            reopened.present()
            for attempt in 0..<12 {
                do {
                    try await capture(reopened, over: backdrop, to: directory.appending(path: "offer-opening-\(suffix).png"), settle: false)
                    break
                } catch where attempt < 11 {
                    continue
                }
            }
            try await capture(reopened, over: backdrop, to: directory.appending(path: "offer-visible-\(suffix).png"))
            guard reopened.frame == original else { throw CaptureError.resize }
            backdrop.removeChildWindow(reopened)
            reopened.cancelOperation(nil)
            guard !reopened.isVisible, reopened.childWindows?.isEmpty != false else { throw CaptureError.dismissal }

            controller.applyUXTestingFixture(.rooted)
            window.appearance = NSAppearance(named: appearance)
            backdrop.backgroundColor = NSColor(white: suffix == "light" ? 0.87 : 0.22, alpha: 1)
            backdrop.addChildWindow(window, ordered: .above)
            for pane in SettingsWindowController.Pane.allCases {
                settings.show(pane: pane)
                if pane != .tv { window.makeFirstResponder(nil) }
                window.setFrameOrigin(NSPoint(x: bounds.midX - window.frame.width / 2,
                                              y: bounds.midY - window.frame.height / 2))
                try await capture(window, over: backdrop, to: directory.appending(path: "settings-\(pane.rawValue)-\(suffix).png"))
                if pane == .tv {
                    guard !(window.firstResponder is NSTextView) else { throw CaptureError.focus }
                    window.selectNextKeyView(nil)
                    try await Task.sleep(for: .milliseconds(200))
                    guard let editor = window.firstResponder as? NSTextView,
                          editor.string == controller.configuration?.name else { throw CaptureError.focus }
                    settings.show(pane: .general)
                    settings.show(pane: .tv)
                    try await Task.sleep(for: .milliseconds(300))
                    guard !(window.firstResponder is NSTextView) else { throw CaptureError.focus }
                }
            }
            let initial = window.frame
            guard let zoom = window.standardWindowButton(.zoomButton), zoom.isEnabled,
                  window.contentMinSize.width == window.contentMaxSize.width else { throw CaptureError.resize }
            zoom.performClick(nil)
            try await Task.sleep(for: .milliseconds(500))
            guard window.frame.width == initial.width, window.frame.height > initial.height,
                  window.frame.height <= bounds.height else { throw CaptureError.resize }
            try await capture(window, over: backdrop, to: directory.appending(path: "settings-expanded-\(suffix).png"))
            window.performZoom(nil)
            guard window.frame == initial else { throw CaptureError.resize }
            window.zoom(nil)
            settings.fitHeight(available: initial.height + 36)
            guard window.frame.height == initial.height + 36 else { throw CaptureError.resize }
            settings.show(pane: .picture)
            try await Task.sleep(for: .milliseconds(300))
            window.zoom(nil)
            guard window.frame == initial else { throw CaptureError.resize }
            settings.fitHeight(available: 540)
            try await capture(window, over: backdrop, to: directory.appending(path: "settings-compact-\(suffix).png"))
            settings.fitHeight(available: bounds.height)
            window.setFrame(initial, display: true)
            backdrop.removeChildWindow(window)
            window.orderOut(nil)
        }
    }

    private enum CaptureError: Error { case resize, dismissal, focus }

    private func capture(_ window: NSWindow, over background: NSWindow, to url: URL, settle: Bool = true) async throws {
        try await Task.sleep(for: .milliseconds(settle ? 900 : 17))
        let content = try await SCShareableContent.currentProcess
        guard let target = content.windows.first(where: { $0.windowID == window.windowNumber }),
              let backdrop = content.windows.first(where: { $0.windowID == background.windowNumber }),
              content.displays.contains(where: { $0.frame.contains(target.frame.origin) })
        else { throw CocoaError(.fileReadUnknown) }
        let group = SCContentFilter(desktopIndependentWindow: backdrop)
        let config = SCStreamConfiguration()
        config.includeChildWindows = true
        config.ignoreShadowsSingleWindow = false
        config.showsCursor = false
        let scale = window.backingScaleFactor
        config.width = Int(backdrop.frame.width * scale)
        config.height = Int(backdrop.frame.height * scale)
        let shot = try await SCScreenshotManager.captureImage(contentFilter: group, configuration: config)
        let crop = target.frame.insetBy(dx: -58, dy: -58)
            .offsetBy(dx: -backdrop.frame.minX, dy: -backdrop.frame.minY)
            .applying(.init(scaleX: scale, y: scale))
        guard let image = shot.cropping(to: crop) else { throw CocoaError(.fileReadUnknown) }
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        // Also capture this process's full window including the shadow alpha.
        let single = SCContentFilter(desktopIndependentWindow: target)
        let full = SCStreamConfiguration()
        full.showsCursor = false
        full.ignoreShadowsSingleWindow = false
        full.width = Int(target.frame.width * window.backingScaleFactor)
        full.height = Int(target.frame.height * window.backingScaleFactor)
        let raw = try await SCScreenshotManager.captureImage(contentFilter: single, configuration: full)
        let destination = url.deletingLastPathComponent().appending(path: "window-" + url.lastPathComponent)
        try NSBitmapImageRep(cgImage: raw).representation(using: .png, properties: [:])?.write(to: destination)
    }
}
#endif
