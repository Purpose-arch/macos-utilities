import Cocoa
import ApplicationServices

enum SnapAction: Equatable {
    case full, minimize, left, right, topLeft, topRight, bottomLeft, bottomRight

    var symbol: String {
        switch self {
        case .full: return "arrow.up.left.and.arrow.down.right"
        case .minimize: return "minus.circle.fill"
        case .left: return "rectangle.lefthalf.filled"
        case .right: return "rectangle.righthalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        }
    }

    func targetRect(in visible: CGRect) -> CGRect {
        let w = visible.width, h = visible.height
        let x = visible.origin.x, y = visible.origin.y
        switch self {
        case .full: return visible
        case .minimize: return CGRect(x: x + w * 0.35, y: y + 8, width: w * 0.3, height: 48)
        case .left: return CGRect(x: x, y: y, width: w / 2, height: h)
        case .right: return CGRect(x: x + w / 2, y: y, width: w / 2, height: h)
        case .topLeft: return CGRect(x: x, y: y + h / 2, width: w / 2, height: h / 2)
        case .topRight: return CGRect(x: x + w / 2, y: y + h / 2, width: w / 2, height: h / 2)
        case .bottomLeft: return CGRect(x: x, y: y, width: w / 2, height: h / 2)
        case .bottomRight: return CGRect(x: x + w / 2, y: y, width: w / 2, height: h / 2)
        }
    }
}

final class PreviewOverlay {
    private var window: NSWindow?
    private let zoneGlass = NSVisualEffectView()
    private let hudGlass = NSVisualEffectView()
    private let iconView = NSImageView()
    private var hideWorkItem: DispatchWorkItem?

    func show(action: SnapAction, screen: NSScreen) {
        hideWorkItem?.cancel()
        hideWorkItem = nil

        if window == nil {
            let win = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            win.level = .floating
            win.isOpaque = false
            win.backgroundColor = .clear
            win.ignoresMouseEvents = true
            win.hasShadow = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            zoneGlass.material = .hudWindow
            zoneGlass.blendingMode = .behindWindow
            zoneGlass.state = .active
            zoneGlass.wantsLayer = true
            zoneGlass.layer?.cornerRadius = 18
            zoneGlass.layer?.cornerCurve = .continuous
            zoneGlass.layer?.masksToBounds = true
            zoneGlass.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            zoneGlass.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
            zoneGlass.layer?.borderWidth = 1.25

            hudGlass.material = .hudWindow
            hudGlass.blendingMode = .behindWindow
            hudGlass.state = .active
            hudGlass.wantsLayer = true
            hudGlass.layer?.cornerRadius = 26
            hudGlass.layer?.cornerCurve = .continuous
            hudGlass.layer?.masksToBounds = true
            hudGlass.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
            hudGlass.layer?.borderWidth = 1.0

            iconView.contentTintColor = .labelColor
            iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            hudGlass.addSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: hudGlass.centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: hudGlass.centerYAnchor)
            ])

            win.contentView?.addSubview(zoneGlass)
            win.contentView?.addSubview(hudGlass)
            window = win
        }

        guard let win = window else { return }
        if win.frame != screen.frame { win.setFrame(screen.frame, display: false) }

        let targetInScreen = action.targetRect(in: screen.visibleFrame)
        let inset: CGFloat = action == .minimize ? 0 : 8
        let localZone = CGRect(
            x: targetInScreen.origin.x - screen.frame.origin.x + inset,
            y: targetInScreen.origin.y - screen.frame.origin.y + inset,
            width: max(40, targetInScreen.width - inset * 2),
            height: max(40, targetInScreen.height - inset * 2)
        )

        iconView.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
        let hudFrame = CGRect(
            x: (screen.frame.width - 56) / 2,
            y: (screen.frame.height - 56) / 2,
            width: 56,
            height: 56
        )

        let wasHidden = !win.isVisible || win.alphaValue < 0.05
        if wasHidden {
            zoneGlass.frame = localZone.insetBy(dx: 16, dy: 16)
            hudGlass.frame = hudFrame
            win.alphaValue = 0
            win.orderFrontRegardless()
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = wasHidden ? 0.16 : 0.14
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            win.animator().alphaValue = 1
            zoneGlass.animator().frame = localZone
            hudGlass.animator().frame = hudFrame
        }
    }

    func hide(after delay: TimeInterval = 0.0) {
        hideWorkItem?.cancel()
        guard let win = window else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                win.animator().alphaValue = 0
            }, completionHandler: {
                if win.alphaValue == 0 { win.orderOut(nil) }
            })
            self.hideWorkItem = nil
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

final class GestureController: NSObject {
    private let overlay = PreviewOverlay()
    private var eventTap: CFMachPort?
    private var statusItem: NSStatusItem!
    private var accessMenuItem: NSMenuItem!
    private var isTracking = false
    private var swallowMomentumUntil: Date = .distantPast
    private var accumX: Double = 0
    private var accumY: Double = 0
    private var currentAction: SnapAction?
    private var targetPID: pid_t = 0
    private var targetWindowBounds: CGRect = .zero
    private var targetScreen: NSScreen?
    private let animQueue = DispatchQueue(label: "com.local.swipesnap.anim", qos: .userInteractive)
    private var animGeneration: Int = 0
    private let selfPID = ProcessInfo.processInfo.processIdentifier

    func start() {
        setupMenuBar()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        tryAttachTap()
    }

    private static func makeMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.labelColor.setStroke()
            let left = NSBezierPath()
            left.move(to: NSPoint(x: 5.5, y: 3.5))
            left.line(to: NSPoint(x: 8.5, y: 14.5))
            left.lineWidth = 2.4
            left.lineCapStyle = .round
            left.stroke()

            let right = NSBezierPath()
            right.move(to: NSPoint(x: 9.8, y: 3.5))
            right.line(to: NSPoint(x: 12.8, y: 14.5))
            right.lineWidth = 2.4
            right.lineCapStyle = .round
            right.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SwipeSnap"
        return image
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.makeMenuBarIcon()
        let menu = NSMenu()
        menu.autoenablesItems = false

        accessMenuItem = NSMenuItem(title: "⚠️ Accessibility Required (Open Settings)", action: #selector(openAccessibility), keyEquivalent: "")
        accessMenuItem.target = self
        menu.addItem(accessMenuItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit SwipeSnap", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func tryAttachTap() {
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let ctrl = Unmanaged<GestureController>.fromOpaque(userInfo).takeUnretainedValue()
                return ctrl.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            accessMenuItem.title = "⚠️ Accessibility Required (Open Settings)"
            accessMenuItem.isEnabled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.tryAttachTap() }
            return
        }
        eventTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        accessMenuItem.title = "● Active"
        accessMenuItem.isEnabled = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
              let nsEvent = NSEvent(cgEvent: event) else {
            return Unmanaged.passUnretained(event)
        }

        if nsEvent.momentumPhase != [] {
            return Date() < swallowMomentumUntil ? nil : Unmanaged.passUnretained(event)
        }

        let phase = nsEvent.phase
        if phase == .began {
            isTracking = false
            currentAction = nil
            accumX = 0
            accumY = 0
            let loc = event.location
            let optionHeld = event.flags.contains(.maskAlternate)
            if let hit = hitWindow(at: loc, allowAnywhere: optionHeld) {
                isTracking = true
                targetPID = hit.pid
                targetWindowBounds = hit.bounds
                targetScreen = screenFor(quartzPoint: loc)
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        guard isTracking else { return Unmanaged.passUnretained(event) }

        if phase == .changed {
            let dx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
            let dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
            let inverted = nsEvent.isDirectionInvertedFromDevice
            accumX += inverted ? dx : -dx
            accumY += inverted ? -dy : dy

            if hypot(accumX, accumY) > 20 {
                let act = actionFor(dx: accumX, dy: accumY)
                if act != currentAction {
                    currentAction = act
                    if let scr = targetScreen {
                        DispatchQueue.main.async {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            self.overlay.show(action: act, screen: scr)
                        }
                    }
                }
            }
            return nil
        }

        if phase == .ended || phase == .cancelled {
            let act = (phase == .ended && hypot(accumX, accumY) > 28) ? currentAction : nil
            let pid = targetPID
            let bounds = targetWindowBounds
            let scr = targetScreen
            isTracking = false
            swallowMomentumUntil = Date().addingTimeInterval(0.45)
            DispatchQueue.main.async {
                if let act, let scr {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    self.perform(action: act, pid: pid, initialBounds: bounds, screen: scr)
                    self.overlay.hide(after: 0.22)
                } else {
                    self.overlay.hide(after: 0.0)
                }
            }
            return nil
        }
        return nil
    }

    private func actionFor(dx: Double, dy: Double) -> SnapAction {
        let deg = atan2(dy, dx) * 180.0 / .pi
        switch deg {
        case 67.5..<112.5: return .full
        case -112.5..<(-67.5): return .minimize
        case -22.5..<22.5: return .right
        case 22.5..<67.5: return .topRight
        case 112.5..<157.5: return .topLeft
        case -67.5..<(-22.5): return .bottomRight
        case -157.5..<(-112.5): return .bottomLeft
        default: return .left
        }
    }

    private func hitWindow(at pt: CGPoint, allowAnywhere: Bool) -> (pid: pid_t, bounds: CGRect)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != selfPID,
                  let bDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bDict),
                  rect.width > 80, rect.height > 80 else { continue }
            if rect.contains(pt) {
                if allowAnywhere || pt.y <= rect.origin.y + 60 {
                    return (pid, rect)
                }
                return nil
            }
        }
        return nil
    }

    private func screenFor(quartzPoint pt: CGPoint) -> NSScreen? {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let appKitPt = CGPoint(x: pt.x, y: primaryH - pt.y)
        return NSScreen.screens.first { $0.frame.contains(appKitPt) } ?? NSScreen.main
    }

    private func findAXWindow(pid: pid_t, bounds: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
           let wins = ref as? [AXUIElement] {
            for w in wins {
                var posRef: CFTypeRef?, sizeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &posRef) == .success,
                   AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &sizeRef) == .success,
                   let pVal = posRef, let sVal = sizeRef {
                    var p = CGPoint.zero, s = CGSize.zero
                    AXValueGetValue(pVal as! AXValue, .cgPoint, &p)
                    AXValueGetValue(sVal as! AXValue, .cgSize, &s)
                    if abs(p.x - bounds.origin.x) < 16 && abs(p.y - bounds.origin.y) < 16 {
                        return w
                    }
                }
            }
            if let first = wins.first { return first }
        }
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success {
            return (focused as! AXUIElement)
        }
        return nil
    }

    private func perform(action: SnapAction, pid: pid_t, initialBounds: CGRect, screen: NSScreen) {
        animGeneration += 1
        let gen = animGeneration
        let primaryH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let appKitTarget = action.targetRect(in: screen.visibleFrame)
        let targetQuartz = CGRect(
            x: appKitTarget.origin.x,
            y: primaryH - (appKitTarget.origin.y + appKitTarget.height),
            width: appKitTarget.width,
            height: appKitTarget.height
        )

        animQueue.async { [weak self] in
            guard let self, self.animGeneration == gen,
                  let axWin = self.findAXWindow(pid: pid, bounds: initialBounds) else { return }

            if action == .minimize {
                AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                return
            }

            var startPos = initialBounds.origin
            var startSize = initialBounds.size
            var posRef: CFTypeRef?, sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &posRef) == .success, let pv = posRef {
                AXValueGetValue(pv as! AXValue, .cgPoint, &startPos)
            }
            if AXUIElementCopyAttributeValue(axWin, kAXSizeAttribute as CFString, &sizeRef) == .success, let sv = sizeRef {
                AXValueGetValue(sv as! AXValue, .cgSize, &startSize)
            }

            let app = AXUIElementCreateApplication(pid)
            var enhancedRef: CFTypeRef?
            let hadEnhanced = AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &enhancedRef) == .success
                && (enhancedRef as? Bool == true)
            if hadEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }

            let steps = 16
            let stepInterval: TimeInterval = 1.0 / 60.0

            for step in 1...steps {
                if self.animGeneration != gen { break }
                let frameStart = CACurrentMediaTime()
                let t = Double(step) / Double(steps)
                let ease = 1.0 - pow(1.0 - t, 3.0)

                var curPos = CGPoint(
                    x: startPos.x + (targetQuartz.origin.x - startPos.x) * ease,
                    y: startPos.y + (targetQuartz.origin.y - startPos.y) * ease
                )
                var curSize = CGSize(
                    width: startSize.width + (targetQuartz.width - startSize.width) * ease,
                    height: startSize.height + (targetQuartz.height - startSize.height) * ease
                )
                if let pv = AXValueCreate(.cgPoint, &curPos) {
                    AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, pv)
                }
                if let sv = AXValueCreate(.cgSize, &curSize) {
                    AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sv)
                }

                let remaining = stepInterval - (CACurrentMediaTime() - frameStart)
                if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
            }

            if self.animGeneration == gen {
                var fp = targetQuartz.origin, fs = targetQuartz.size
                if let sv = AXValueCreate(.cgSize, &fs) { AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sv) }
                if let pv = AXValueCreate(.cgPoint, &fp) { AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, pv) }
                if let sv = AXValueCreate(.cgSize, &fs) { AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sv) }
            }
            if hadEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = GestureController()
controller.start()
app.run()
