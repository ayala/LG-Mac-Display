import AppKit
import SwiftUI

/// The single glass surface belongs to the window. A borderless panel keeps
/// the flat menu edge and still allows normal sliders, keyboard focus and pickers.
@MainActor
final class StatusPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // Each new panel starts hidden even if Sparkle already has an offer.
    @MainActor @Observable final class Presentation {
        fileprivate(set) var presented = false
    }
    private let presentation = Presentation()
    private let depth = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let scroll = NSScrollView()
    private let hosted = NSHostingView(rootView: AnyView(EmptyView()))
    private let anchor: NSRect
    private let bounds: NSRect
    private var pendingHeight: CGFloat?

    init(menu: MenuBarView, anchor: NSRect, bounds: NSRect) {
        self.anchor = anchor
        self.bounds = bounds
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        title = "LG Mac Display"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        // WindowServer adds a high-contrast one-pixel keyline with its shadow.
        // Keep the interactive window exactly the size of the glass and draw
        // just the diffuse shadow in a mouse-transparent child underneath.
        hasShadow = false
        depth.hasShadow = false
        depth.isOpaque = false
        depth.backgroundColor = .clear
        depth.ignoresMouseEvents = true
        depth.animationBehavior = .none
        depth.setAccessibilityElement(false)
        depth.contentView = MenuShadowView()
        hidesOnDeactivate = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]

        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        hosted.sizingOptions = [.intrinsicContentSize]
        hosted.rootView = AnyView(menu.environment(presentation).fixedSize().onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { [weak self] height in
            self?.queueResize(height)
        })
        scroll.documentView = hosted
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = MenuBarView.cornerRadius
            glass.contentView = scroll
            // WindowServer traces the outer alpha for the window shadow. The
            // glass view alone leaves faint rectangular pixels outside its rim.
            let clip = NSView()
            clip.wantsLayer = true
            clip.layer?.cornerRadius = MenuBarView.cornerRadius
            clip.layer?.cornerCurve = .continuous
            clip.layer?.masksToBounds = true
            glass.autoresizingMask = [.width, .height]
            clip.addSubview(glass)
            contentView = clip
        } else {
            let material = NSVisualEffectView()
            material.material = .menu
            material.blendingMode = .behindWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = MenuBarView.cornerRadius
            material.layer?.masksToBounds = true
            scroll.autoresizingMask = [.width, .height]
            material.addSubview(scroll)
            contentView = material
        }
        resizeToFit(height: hosted.intrinsicContentSize.height)
    }

    func present() {
        // Resolve the screen appearance and all nested layers before ordering in.
        // A fitting size alone does not lay out the scroll view or its document.
        contentView?.layoutSubtreeIfNeeded()
        pendingHeight = nil
        resizeToFit(height: hosted.intrinsicContentSize.height)
        hosted.layoutSubtreeIfNeeded()
        contentView?.displayIfNeeded()
        addChildWindow(depth, ordered: .below)
        makeKeyAndOrderFront(nil)
        // Start the opacity change after the initial layout transaction.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible else { return }
            self.presentation.presented = true
        }
    }

    private func queueResize(_ height: CGFloat) {
        // Keep only the final measurement from a burst of status changes.
        let scheduled = pendingHeight != nil
        pendingHeight = height
        guard !scheduled else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let height = self.pendingHeight else { return }
            self.pendingHeight = nil
            self.resizeToFit(height: height)
        }
    }

    static func placement(size: NSSize, anchor: NSRect, bounds: NSRect) -> NSRect {
        let top = min(anchor.minY, bounds.maxY) - 4
        let height = min(ceil(size.height), max(0, top - bounds.minY - 6))
        let x = min(max(bounds.minX + 6, (anchor.midX - size.width / 2).rounded()),
                    bounds.maxX - size.width - 6)
        return NSRect(x: x, y: top - height, width: size.width, height: height)
    }

    private func resizeToFit(height: CGFloat) {
        let size = NSSize(width: MenuBarView.width, height: ceil(height))
        guard size.height > 0 else { return }
        let target = Self.placement(size: size, anchor: anchor, bounds: bounds)
        if hosted.frame.size != size { hosted.setFrameSize(size) }
        if frame != target {
            setFrame(target, display: false)
            contentView?.layoutSubtreeIfNeeded()
            let margin = MenuShadowView.margin
            depth.setFrame(target.insetBy(dx: -margin, dy: -margin), display: true)
            if isVisible { displayIfNeeded() }
        }
    }

    override func orderOut(_ sender: Any?) {
        if depth.parent === self {
            removeChildWindow(depth)
            depth.orderOut(nil)
        }
        super.orderOut(sender)
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
    }
}

private final class MenuShadowView: NSView {
    static let margin: CGFloat = 48

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let radius = MenuBarView.cornerRadius
        let outline = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        // The glass must continue sampling the desktop rather than a dark fill.
        let outside = NSBezierPath(rect: bounds)
        outside.append(outline)
        outside.windingRule = .evenOdd
        outside.addClip()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 20
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.19)
        shadow.set()
        NSColor.black.setFill()
        // Separate the casting path from the antialiased clip so no source ink
        // leaks through the curved corners.
        NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1).fill()
    }
}
