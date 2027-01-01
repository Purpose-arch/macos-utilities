import AppKit
import SwiftUI

/// Non-activating floating NSPanel mirroring Engram's MaccyStylePanel.
/// Provides rock-solid positioning with zero SwiftUI MenuBarExtra jitter or clipping.
final class OrexinFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Builds the real macOS 26/27 Tahoe Liquid Glass background (`NSGlassEffectView` with style = .regular),
/// identical to Engram/PanelController.swift, with an `NSVisualEffectView` fallback on macOS 14–15.
@MainActor
private func makeLiquidGlassBackground(frame: NSRect) -> NSView {
    if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
        let glass = glassClass.init(frame: frame)
        glass.autoresizingMask = [.width, .height]
        if glass.responds(to: NSSelectorFromString("setStyle:")) {
            glass.setValue(0, forKey: "style")
        }
        return glass
    }

    let effect = NSVisualEffectView(frame: frame)
    effect.autoresizingMask = [.width, .height]
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    return effect
}

@MainActor
private func applyContinuousCornerRadius(_ view: NSView?, radius: CGFloat) {
    guard let view else { return }
    view.wantsLayer = true
    view.layer?.cornerRadius = radius
    view.layer?.cornerCurve = .continuous
    view.layer?.masksToBounds = true
}

/// Hosts the SwiftUI popover view inside a real Liquid Glass `NSPanel` anchored to the menu bar icon.
/// Removes safe-area insets and sizes tightly to exact SwiftUI content height (no dead space above/below).
@MainActor
final class PanelController {
    private static let panelWidth: CGFloat = 276
    private static let cornerRadius: CGFloat = 14

    private let panel: OrexinFloatingPanel
    private let hostingController: NSHostingController<MenuBarView>
    private let glassBackground: NSView
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var lastHideTime: CFAbsoluteTime = 0

    weak var statusBarButton: NSStatusBarButton?

    init(controller: SessionController, onOpenSettings: @escaping @MainActor () -> Void) {
        panel = OrexinFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 220),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        let rootView = MenuBarView(controller: controller, onOpenSettings: onOpenSettings)
        hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []
        hostingController.safeAreaRegions = []
        glassBackground = makeLiquidGlassBackground(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 220))

        configurePanel()
        buildUI()
    }

    private func configurePanel() {
        panel.animationBehavior = .none
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.auxiliary, .stationary, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
    }

    private func buildUI() {
        let initialSize = NSSize(width: Self.panelWidth, height: 220)
        let container = NSView(frame: NSRect(origin: .zero, size: initialSize))
        container.autoresizingMask = [.width, .height]

        glassBackground.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(glassBackground)

        let hostView = hostingController.view
        hostView.translatesAutoresizingMaskIntoConstraints = false
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(hostView)

        NSLayoutConstraint.activate([
            glassBackground.topAnchor.constraint(equalTo: container.topAnchor),
            glassBackground.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glassBackground.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            glassBackground.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            hostView.topAnchor.constraint(equalTo: container.topAnchor),
            hostView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        panel.contentView = container
        applyContinuousCornerRadius(panel.contentView, radius: Self.cornerRadius)
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        if !panel.isVisible && (CFAbsoluteTimeGetCurrent() - lastHideTime) < 0.14 {
            return
        }
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let size = computeDesiredSize()
        let origin = computeOrigin(size: size)
        let targetFrame = NSRect(origin: origin, size: size)

        var startFrame = targetFrame
        startFrame.origin.y += 4

        panel.setFrame(startFrame, display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            panel.animator().alphaValue = 1.0
            panel.animator().setFrame(targetFrame, display: true)
        }

        DispatchQueue.main.async { [weak self] in
            self?.statusBarButton?.isHighlighted = true
            self?.updateHeightIfNeeded()
        }
        installMonitors()
    }

    func hide() {
        guard panel.isVisible else { return }
        lastHideTime = CFAbsoluteTimeGetCurrent()
        removeMonitors()
        statusBarButton?.isHighlighted = false

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1.0
            }
        })
    }

    /// Smoothly updates height downward from the pinned top edge only when content genuinely changes height.
    func updateHeightIfNeeded() {
        guard panel.isVisible else { return }
        let targetSize = computeDesiredSize()
        guard abs(targetSize.height - panel.frame.height) > 2.0 else { return }
        var frame = panel.frame
        frame.origin.y += (frame.height - targetSize.height)
        frame.size = targetSize
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func computeDesiredSize() -> NSSize {
        let measured = hostingController.sizeThatFits(
            in: CGSize(width: Self.panelWidth, height: 1000)
        )
        let height = ceil(measured.height)
        return NSSize(width: Self.panelWidth, height: height)
    }

    private func computeOrigin(size: NSSize) -> NSPoint {
        if let button = statusBarButton, let btnWindow = button.window {
            let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let visible = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var x = btnRect.midX - size.width / 2
            var y = btnRect.minY - size.height - 6
            if x + size.width > visible.maxX - 8 { x = visible.maxX - size.width - 8 }
            if x < visible.minX + 8 { x = visible.minX + 8 }
            if y + size.height > visible.maxY - 4 { y = visible.maxY - size.height - 4 }
            if y < visible.minY + 8 { y = visible.minY + 8 }
            return NSPoint(x: round(x), y: round(y))
        }

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: round(screen.maxX - size.width - 16),
            y: round(screen.maxY - size.height - 8)
        )
    }

    private func installMonitors() {
        removeMonitors()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible else { return }
                let location = NSEvent.mouseLocation
                if let btnWindow = self.statusBarButton?.window, btnWindow.frame.contains(location) {
                    return
                }
                if !self.panel.frame.contains(location) {
                    self.hide()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.hide()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}
