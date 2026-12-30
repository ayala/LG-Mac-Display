import AppKit
import SwiftUI

/// The Settings window hosts a persistent sidebar beside the selected pane.
///
/// AppKit hosts it because the app has no SwiftUI scene to attach a `Settings` scene to that can
/// be opened reliably from a status item; `NSTabViewController` manages pane switching.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    enum Pane: String, CaseIterable {
        case general, tv, sound, picture, lighting, automation, display, panelCare, advanced

        var title: String {
            switch self {
            case .tv: return "TV"
            case .automation: return "Automation"
            case .display: return "Display"
            case .panelCare: return "Panel Care"
            case .general: return "General"
            case .advanced: return "Advanced"
            case .sound: return "Sound"
            case .lighting: return "Lighting"
            case .picture: return "Picture"
            }
        }

        var symbolName: String {
            switch self {
            case .tv: return "tv"
            case .automation: return "clock.arrow.2.circlepath"
            case .display: return "lock.display"
            case .panelCare: return "sparkles.tv"
            case .general: return "gearshape"
            case .advanced: return "wrench.and.screwdriver"
            case .sound: return "hifispeaker"
            case .lighting: return "lightbulb"
            case .picture: return "slider.horizontal.3"
            }
        }

        var height: CGFloat {
            switch self {
            case .tv: return 620
            case .automation: return 680
            case .display: return 700
            case .panelCare: return 620
            case .general: return 580
            case .advanced: return 700
            case .sound: return 540
            case .lighting: return 720
            case .picture: return 400
            }
        }
    }

    static let paneWidth: CGFloat = 510
    private static let preferredHeight: CGFloat = 680
    private static let windowWidth = paneWidth + SettingsNavigation.width
    private static let selectedPaneKey = "settingsSelectedPane"

    private let tabController = NSTabViewController()
    private let selection = PaneSelection()
    private var measuredHeights: [Pane: CGFloat] = [:]
    private var compactFrame: NSRect?
    private var pendingFit: Task<Void, Never>?

    init(controller: TVController, displayLock: DisplayLockController, softwareUpdates: SoftwareUpdateController?) {
        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: Self.preferredHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.collectionBehavior = [.fullScreenNone]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "LG Mac Display"
        window.toolbarStyle = .unifiedCompact
        window.toolbar = NSToolbar(identifier: "SettingsTitleBar")
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        super.init(window: window)

        tabController.tabStyle = .unspecified
        tabController.tabView.tabViewType = .noTabsNoBorder
        var panes: [Pane] = []
        for pane in Pane.allCases {
            let content: AnyView
            switch pane {
            case .tv: content = AnyView(TVSettingsPane(controller: controller))
            case .automation: content = AnyView(AutomationSettingsPane(controller: controller))
            case .display: content = AnyView(DisplaySettingsPane(controller: controller, displayLock: displayLock))
            case .panelCare: content = AnyView(PanelCareSettingsPane(controller: controller))
            case .general: content = AnyView(GeneralSettingsPane(controller: controller, softwareUpdates: softwareUpdates))
            case .advanced: content = AnyView(AdvancedSettingsPane(controller: controller))
            case .lighting: content = AnyView(LightingPane(store: controller.lighting))
            case .picture: content = AnyView(PictureSettingsPane(controller: controller))
            case .sound:
                #if LOCAL_ARYLIC_BUILD
                content = AnyView(SoundSettingsPane(controller: controller))
                #else
                continue
                #endif
            }

            let measured = content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { [weak self] _, height in
                self?.record(height: height, for: pane)
            }
            let host = NSHostingController(rootView: measured)
            host.sizingOptions = []
            let item = NSTabViewItem(viewController: host)
            item.identifier = pane.rawValue
            item.label = pane.title
            panes.append(pane)
            tabController.addTabViewItem(item)
        }

        let navigation = SettingsNavigation(panes: panes, selection: selection) { [weak self] pane in
            self?.select(pane)
        }
        let tabs = SettingsTabs(controller: tabController)
        let layout = HStack(spacing: 0) {
            navigation
            VStack(spacing: 0) {
                Text("LG Mac Display")
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.leading, 24)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                Divider()
                tabs
            }
        }
        .ignoresSafeArea()
        let host = NSHostingView(rootView: layout)
        host.sizingOptions = []
        // Hosting views reset their own window sizing limits when SwiftUI relays out.
        // A plain content view keeps the window constraints independent of the active tab.
        let content = NSView(frame: window.contentView!.bounds)
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        content.addSubview(host)
        window.contentView = content
        window.delegate = self
        window.toggleHeight = { [weak self] in self?.toggleHeight() }
        window.isRestorable = false
        NotificationCenter.default.addObserver(self, selector: #selector(fitScreen),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        fitScreen()
        select(Pane(rawValue: UserDefaults.standard.string(forKey: Self.selectedPaneKey) ?? "") ?? .tv)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SettingsWindowController is created in code")
    }

    func windowDidChangeScreen(_ notification: Notification) {
        fitScreen()
    }

    @objc private func fitScreen() {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        fitHeight(available: screen.visibleFrame.height)
    }

    private func record(height: CGFloat, for pane: Pane) {
        guard height > 0 else { return }
        measuredHeights[pane] = height
        guard pane == selection.pane, compactFrame != nil else { return }
        // Grouped forms refine estimated row heights as more rows become visible.
        pendingFit?.cancel()
        pendingFit = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self?.fitScreen()
        }
    }

    private func toggleHeight() {
        guard let window else { return }
        if compactFrame == nil {
            compactFrame = window.frame
        } else {
            restoreCompactFrame()
            return
        }
        fitScreen()
    }

    private func restoreCompactFrame() {
        guard let window, let frame = compactFrame else { return }
        compactFrame = nil
        pendingFit?.cancel()
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        sender.frame.size
    }

    func fitHeight(available: CGFloat) {
        guard let window else { return }
        let baseline = min(Self.preferredHeight, floor(available))
        let viewport = tabController.view.bounds.height
        let content = measuredHeights[selection.pane] ?? 0
        let fullHeight = ceil(window.frame.height - viewport + content)
        let expanded = min(floor(available), max(baseline, fullHeight))
        window.contentMinSize = NSSize(width: Self.windowWidth, height: baseline)
        window.contentMaxSize = NSSize(width: Self.windowWidth, height: max(Self.preferredHeight, available))
        if compactFrame != nil && (expanded <= baseline || viewport <= 0) {
            restoreCompactFrame()
        }
        let height = compactFrame == nil ? baseline : expanded
        guard window.frame.height != height else { return }
        var frame = window.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        if let visible = window.screen?.visibleFrame {
            frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - height))
        }
        window.setFrame(frame, display: true)
    }

    func show(pane: Pane? = nil) {
        if let pane {
            select(pane)
        }
        fitScreen()
        let opening = window?.isVisible != true
        window?.makeKeyAndOrderFront(nil)
        if opening && selection.pane == .tv { window?.makeFirstResponder(nil) }
        NSApp.activate()
    }

    private func select(_ pane: Pane) {
        guard let index = tabController.tabViewItems.firstIndex(where: { ($0.identifier as? String) == pane.rawValue }) else { return }
        if pane != selection.pane { restoreCompactFrame() }
        tabController.selectedTabViewItemIndex = index
        // AppKit can restore the last field editor when switching tabs.
        if pane == .tv { window?.makeFirstResponder(nil) }
        selection.pane = pane
        window?.title = pane.title
        UserDefaults.standard.set(pane.rawValue, forKey: Self.selectedPaneKey)
    }
}

/// Route both the native button and title-bar zoom through the same vertical toggle.
private final class SettingsWindow: NSWindow {
    var toggleHeight: (() -> Void)?
    override func zoom(_ sender: Any?) { toggleHeight?() }
    override func performZoom(_ sender: Any?) { toggleHeight?() }
}

@MainActor @Observable
private final class PaneSelection {
    var pane = SettingsWindowController.Pane.tv
}

private struct SettingsNavigation: View {
    typealias Pane = SettingsWindowController.Pane
    static let width: CGFloat = 92
    private static let logo = Bundle.main.url(forResource: "lgmac-logo", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
    let panes: [Pane]
    let selection: PaneSelection
    let select: (Pane) -> Void
    @FocusState private var focused: Pane?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let logoSize = min(72, height * 0.108)
            let available = height - 51 - logoSize - 10
            let rows = CGFloat(panes.count)
            let spacing = min(8, max(2, floor((available - rows * 53) / (rows - 1))))
            let slot = min(38, floor((available - (rows - 1) * spacing) / rows) - 15)
            VStack(spacing: 0) {
                buttons(slot: slot, spacing: spacing)
                Spacer(minLength: 0)
                if let logo = Self.logo {
                    Image(nsImage: logo)
                        .resizable()
                        .scaledToFit()
                        .frame(width: logoSize, height: logoSize)
                        .padding(.bottom, 10)
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 51)
            .frame(height: height)
        }
        .frame(width: Self.width)
        .background(Color(white: 0.075))
        .overlay(alignment: .trailing) { Color.white.opacity(0.16).frame(width: 1) }
        .environment(\.colorScheme, .dark)
    }

    private func buttons(slot: CGFloat, spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            ForEach(panes, id: \.self) { pane in
                let selected = selection.pane == pane
                Button {
                    select(pane)
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: pane.symbolName)
                            .font(.system(size: min(17, slot * 0.65)))
                            .frame(width: slot, height: slot)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 11)
                                        .fill(Color.white.opacity(contrast == .increased ? 0.3 : 0.17))
                                }
                            }
                        Text(pane.title)
                            .font(.system(size: 11, weight: selected ? .medium : .regular))
                            .fixedSize()
                    }
                    .foregroundStyle(Color.white.opacity(selected || contrast == .increased ? 1 : 0.78))
                    .frame(width: Self.width, height: slot + 15)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: pane)
                .accessibilityLabel(pane.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                    guard let index = panes.firstIndex(of: pane) else { return .ignored }
                    let offset = press.key == .upArrow || press.key == .leftArrow ? -1 : 1
                    let next = panes[(index + panes.count + offset) % panes.count]
                    focused = next
                    select(next)
                    return .handled
                }
            }
        }
    }
}

/// Keep each pane's editing state when navigating and let the window size the tab view.
private struct SettingsTabs: NSViewControllerRepresentable {
    let controller: NSTabViewController
    func makeNSViewController(context: Context) -> NSTabViewController { controller }
    func updateNSViewController(_ nsViewController: NSTabViewController, context: Context) {}
}

extension View {
    func settingsForm() -> some View {
        formStyle(.grouped)
            .toggleStyle(.switch)
            // The grouped form already supplies 20 points on each side.
            .contentMargins(.horizontal, -4, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 36)
    }
}
