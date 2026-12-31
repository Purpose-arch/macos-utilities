import Cocoa
import ApplicationServices
import ServiceManagement
import os

private func L(_ key: String, _ fallback: String) -> String {
    let val = NSLocalizedString(key, bundle: .main, value: fallback, comment: "")
    return val.isEmpty ? fallback : val
}

enum ModifierChoice: String, CaseIterable {
    case option = "option"
    case control = "control"
    case optionShift = "optionShift"

    var label: String {
        switch self {
        case .option: return "⌥ Option"
        case .control: return "⌃ Control"
        case .optionShift: return "⌥ + ⇧ Option+Shift"
        }
    }

    func matches(_ flags: CGEventFlags) -> Bool {
        switch self {
        case .option:
            return flags.contains(.maskAlternate)
        case .control:
            return flags.contains(.maskControl)
        case .optionShift:
            return flags.contains(.maskAlternate) && flags.contains(.maskShift)
        }
    }
}

final class SnapPreferences {
    static let shared = SnapPreferences()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let titleBarHeight = "titleBarHeight"
        static let previewThreshold = "previewThreshold"
        static let commitThreshold = "commitThreshold"
        static let animateSnap = "animateSnap"
        static let modifierChoice = "modifierChoice"
        static let excludedBundleIDs = "excludedBundleIDs"
    }

    var titleBarHeight: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.titleBarHeight)
            return v >= 20 ? CGFloat(v) : 38.0
        }
        set { defaults.set(Double(newValue), forKey: Keys.titleBarHeight) }
    }

    var previewThreshold: Double {
        get {
            let v = defaults.double(forKey: Keys.previewThreshold)
            return v >= 10 ? v : 20.0
        }
        set { defaults.set(newValue, forKey: Keys.previewThreshold) }
    }

    var commitThreshold: Double {
        get {
            let v = defaults.double(forKey: Keys.commitThreshold)
            return v >= 14 ? v : 28.0
        }
        set { defaults.set(newValue, forKey: Keys.commitThreshold) }
    }

    var animateSnap: Bool {
        get {
            if defaults.object(forKey: Keys.animateSnap) == nil { return true }
            return defaults.bool(forKey: Keys.animateSnap)
        }
        set { defaults.set(newValue, forKey: Keys.animateSnap) }
    }

    var modifierChoice: ModifierChoice {
        get {
            if let raw = defaults.string(forKey: Keys.modifierChoice),
               let m = ModifierChoice(rawValue: raw) {
                return m
            }
            return .option
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.modifierChoice) }
    }

    var excludedBundleIDs: Set<String> {
        get {
            let arr = defaults.stringArray(forKey: Keys.excludedBundleIDs) ?? []
            return Set(arr)
        }
        set {
            defaults.set(Array(newValue).sorted(), forKey: Keys.excludedBundleIDs)
        }
    }

    func isExcluded(pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let bundleID = app.bundleIdentifier else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("SwipeSnap LaunchAtLogin error: %@", error.localizedDescription)
            }
        }
    }
}

// MARK: - Safe Accessibility Helpers (zero force-unwraps)
private enum AXHelpers {
    static func copyAXElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let value = ref,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    static func copyAXElements(_ element: AXUIElement, attribute: CFString) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let array = ref as? [Any] else {
            return []
        }
        return array.compactMap { item in
            let cf = item as CFTypeRef
            guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
            return unsafeBitCast(cf, to: AXUIElement.self)
        }
    }

    static func copyPoint(_ element: AXUIElement, attribute: CFString) -> CGPoint? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let value = ref,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axVal) == .cgPoint else { return nil }
        var pt = CGPoint.zero
        return AXValueGetValue(axVal, .cgPoint, &pt) ? pt : nil
    }

    static func copySize(_ element: AXUIElement, attribute: CFString) -> CGSize? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let value = ref,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axVal) == .cgSize else { return nil }
        var sz = CGSize.zero
        return AXValueGetValue(axVal, .cgSize, &sz) ? sz : nil
    }

    static func copyBool(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let value = ref else {
            return nil
        }
        return value as? Bool
    }

    static func setPoint(_ element: AXUIElement, attribute: CFString, _ point: CGPoint) {
        var p = point
        if let val = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(element, attribute, val)
        }
    }

    static func setSize(_ element: AXUIElement, attribute: CFString, _ size: CGSize) {
        var s = size
        if let val = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(element, attribute, val)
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
                ctx.duration = 0.18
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

final class SettingsWindowController: NSWindowController {
    private let prefs = SnapPreferences.shared
    private let titleSlider = NSSlider(value: 38, minValue: 24, maxValue: 64, target: nil, action: nil)
    private let titleValue = NSTextField(labelWithString: "38 pt")
    private let thresholdSlider = NSSlider(value: 20, minValue: 12, maxValue: 48, target: nil, action: nil)
    private let thresholdValue = NSTextField(labelWithString: "20 pt")
    private let modifierPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let animateCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let excludedField = NSTextField(wrappingLabelWithString: "")

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 290),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = L("settings.title", "SwipeSnap Settings")
        win.center()
        win.isReleasedWhenClosed = false
        super.init(window: win)
        buildUI()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20)
        ])

        titleSlider.target = self
        titleSlider.action = #selector(titleChanged)
        let titleRow = makeRow(label: L("settings.titlebar_height", "Title bar height:"), control: titleSlider, readout: titleValue)
        stack.addArrangedSubview(titleRow)

        thresholdSlider.target = self
        thresholdSlider.action = #selector(thresholdChanged)
        let threshRow = makeRow(label: L("settings.deadzone", "Swipe threshold:"), control: thresholdSlider, readout: thresholdValue)
        stack.addArrangedSubview(threshRow)

        modifierPopup.addItems(withTitles: ModifierChoice.allCases.map(\.label))
        modifierPopup.target = self
        modifierPopup.action = #selector(modifierChanged)
        let modRow = NSStackView(views: [NSTextField(labelWithString: L("settings.modifier", "Snap anywhere key:")), modifierPopup])
        modRow.spacing = 10
        stack.addArrangedSubview(modRow)

        animateCheckbox.title = L("settings.animate", "Smooth window snap animation")
        animateCheckbox.target = self
        animateCheckbox.action = #selector(animateChanged)
        stack.addArrangedSubview(animateCheckbox)

        let exTitle = NSTextField(labelWithString: L("settings.excluded", "Excluded apps (bundle IDs):"))
        exTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        stack.addArrangedSubview(exTitle)

        excludedField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        excludedField.textColor = .secondaryLabelColor
        excludedField.maximumNumberOfLines = 3
        stack.addArrangedSubview(excludedField)

        let clearBtn = NSButton(title: L("settings.clear_excluded", "Clear Exclusions"), target: self, action: #selector(clearExcluded))
        stack.addArrangedSubview(clearBtn)
    }

    private func makeRow(label: String, control: NSView, readout: NSTextField) -> NSStackView {
        let lbl = NSTextField(labelWithString: label)
        lbl.widthAnchor.constraint(equalToConstant: 140).isActive = true
        control.widthAnchor.constraint(equalToConstant: 140).isActive = true
        readout.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        readout.widthAnchor.constraint(equalToConstant: 46).isActive = true
        let row = NSStackView(views: [lbl, control, readout])
        row.spacing = 8
        return row
    }

    func refresh() {
        titleSlider.doubleValue = Double(prefs.titleBarHeight)
        titleValue.stringValue = "\(Int(prefs.titleBarHeight)) pt"
        thresholdSlider.doubleValue = prefs.previewThreshold
        thresholdValue.stringValue = "\(Int(prefs.previewThreshold)) pt"
        if let idx = ModifierChoice.allCases.firstIndex(of: prefs.modifierChoice) {
            modifierPopup.selectItem(at: idx)
        }
        animateCheckbox.state = prefs.animateSnap ? .on : .off
        let ids = prefs.excludedBundleIDs.sorted()
        excludedField.stringValue = ids.isEmpty ? L("settings.none", "None") : ids.joined(separator: ", ")
    }

    @objc private func titleChanged() {
        prefs.titleBarHeight = CGFloat(titleSlider.doubleValue.rounded())
        titleValue.stringValue = "\(Int(prefs.titleBarHeight)) pt"
    }

    @objc private func thresholdChanged() {
        let v = thresholdSlider.doubleValue.rounded()
        prefs.previewThreshold = v
        prefs.commitThreshold = max(v + 8, 22)
        thresholdValue.stringValue = "\(Int(v)) pt"
    }

    @objc private func modifierChanged() {
        let idx = modifierPopup.indexOfSelectedItem
        guard ModifierChoice.allCases.indices.contains(idx) else { return }
        prefs.modifierChoice = ModifierChoice.allCases[idx]
    }

    @objc private func animateChanged() {
        prefs.animateSnap = (animateCheckbox.state == .on)
    }

    @objc private func clearExcluded() {
        prefs.excludedBundleIDs = []
        refresh()
    }
}

final class GestureController: NSObject {
    private let prefs = SnapPreferences.shared
    private let overlay = PreviewOverlay()
    private var settingsController: SettingsWindowController?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var statusItem: NSStatusItem!
    private var accessMenuItem: NSMenuItem!
    private var undoMenuItem: NSMenuItem!
    private var loginMenuItem: NSMenuItem!
    private var excludeMenuItem: NSMenuItem!

    private var isTracking = false
    private var swallowMomentumUntil: Date = .distantPast
    private var lastSwallowedPID: pid_t = 0
    private var accumX: Double = 0
    private var accumY: Double = 0
    private var currentAction: SnapAction?
    private var targetPID: pid_t = 0
    private var targetWindowBounds: CGRect = .zero
    private var targetScreen: NSScreen?

    private let animQueue = DispatchQueue(label: "com.local.swipesnap.anim", qos: .userInteractive)
    private let animGenerationLock = OSAllocatedUnfairLock(initialState: 0)
    private let historyLock = OSAllocatedUnfairLock(initialState: (pid: pid_t(0), rect: CGRect.zero, hasValue: false))
    private let selfPID = ProcessInfo.processInfo.processIdentifier
    private var permTimer: Timer?

    func start() {
        setupMenuBar()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        tryAttachTap()
        permTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.checkAccessibilityStatus()
        }
    }

    private func checkAccessibilityStatus() {
        let trusted = AXIsProcessTrusted()
        if trusted && eventTap == nil {
            tryAttachTap()
        } else if !trusted && eventTap != nil {
            detachTap()
            updateAccessMenu(active: false)
        } else {
            updateAccessMenu(active: trusted && eventTap != nil)
        }
        loginMenuItem.state = prefs.launchAtLogin ? .on : .off
    }

    private func detachTap() {
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    private func updateAccessMenu(active: Bool) {
        if active {
            accessMenuItem.title = L("status.active", "● Active")
            accessMenuItem.isEnabled = false
        } else {
            accessMenuItem.title = L("status.access_required", "⚠️ Accessibility Required (Open Settings)")
            accessMenuItem.isEnabled = true
        }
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
        menu.delegate = self

        accessMenuItem = NSMenuItem(title: L("status.access_required", "⚠️ Accessibility Required (Open Settings)"), action: #selector(openAccessibility), keyEquivalent: "")
        accessMenuItem.target = self
        menu.addItem(accessMenuItem)

        menu.addItem(NSMenuItem.separator())

        let snapMenu = NSMenu()
        let quickSnapActions: [SnapAction] = [
            .left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight,
            .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds,
            .center, .full, .minimize, .nextDisplay, .prevDisplay
        ]
        for action in quickSnapActions {
            let item = NSMenuItem(title: L(action.menuTitleKey, action.rawValue), action: #selector(quickSnap(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            snapMenu.addItem(item)
        }
        let snapRoot = NSMenuItem(title: L("menu.quick_snap", "Quick Snap"), action: nil, keyEquivalent: "")
        snapRoot.submenu = snapMenu
        menu.addItem(snapRoot)

        undoMenuItem = NSMenuItem(title: L("menu.undo", "Undo Last Snap (⌃⌥Z)"), action: #selector(undoLastSnap), keyEquivalent: "")
        undoMenuItem.target = self
        undoMenuItem.isEnabled = false
        menu.addItem(undoMenuItem)

        menu.addItem(NSMenuItem.separator())

        excludeMenuItem = NSMenuItem(title: L("menu.exclude_app", "Exclude Frontmost App"), action: #selector(toggleExcludeFrontmost), keyEquivalent: "")
        excludeMenuItem.target = self
        menu.addItem(excludeMenuItem)

        let prefsItem = NSMenuItem(title: L("menu.settings", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        loginMenuItem = NSMenuItem(title: L("menu.launch_at_login", "Launch at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginMenuItem.target = self
        loginMenuItem.state = prefs.launchAtLogin ? .on : .off
        menu.addItem(loginMenuItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L("menu.quit", "Quit SwipeSnap"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController()
        }
        settingsController?.refresh()
        NSApp.activate(ignoringOtherApps: true)
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleLaunchAtLogin() {
        prefs.launchAtLogin.toggle()
        loginMenuItem.state = prefs.launchAtLogin ? .on : .off
    }

    @objc private func toggleExcludeFrontmost() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bid = app.bundleIdentifier,
              bid != Bundle.main.bundleIdentifier else { return }
        var set = prefs.excludedBundleIDs
        if set.contains(bid) { set.remove(bid) } else { set.insert(bid) }
        prefs.excludedBundleIDs = set
        settingsController?.refresh()
    }

    @objc private func quickSnap(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = SnapAction(rawValue: raw),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != selfPID else { return }
        let pid = front.processIdentifier
        let appAX = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appAX, 0.15)
        guard let win = AXHelpers.copyAXElement(appAX, attribute: kAXFocusedWindowAttribute as CFString),
              let pos = AXHelpers.copyPoint(win, attribute: kAXPositionAttribute as CFString),
              let size = AXHelpers.copySize(win, attribute: kAXSizeAttribute as CFString) else { return }
        let bounds = CGRect(origin: pos, size: size)
        let centerQuartz = CGPoint(x: bounds.midX, y: bounds.midY)
        guard let scr = screenFor(quartzPoint: centerQuartz) else { return }
        perform(action: action, pid: pid, initialBounds: bounds, screen: scr)
    }

    @objc private func undoLastSnap() {
        let entry = historyLock.withLock { $0 }
        guard entry.hasValue else { return }
        let gen = animGenerationLock.withLock { state -> Int in
            state += 1
            return state
        }
        animQueue.async { [weak self] in
            guard let self, self.animGenerationLock.withLock({ $0 }) == gen else { return }
            let appAX = AXUIElementCreateApplication(entry.pid)
            AXUIElementSetMessagingTimeout(appAX, 0.15)
            guard let axWin = self.findAXWindow(pid: entry.pid, bounds: .zero) else { return }
            AXHelpers.setSize(axWin, attribute: kAXSizeAttribute as CFString, entry.rect.size)
            AXHelpers.setPoint(axWin, attribute: kAXPositionAttribute as CFString, entry.rect.origin)
            AXHelpers.setSize(axWin, attribute: kAXSizeAttribute as CFString, entry.rect.size)
            self.historyLock.withLock { $0.hasValue = false }
            DispatchQueue.main.async {
                self.undoMenuItem.isEnabled = false
            }
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func tryAttachTap() {
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue)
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
            updateAccessMenu(active: false)
            return
        }
        eventTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        updateAccessMenu(active: true)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            // Esc cancels an active swipe gesture immediately.
            if isTracking && keyCode == 53 {
                isTracking = false
                currentAction = nil
                accumX = 0
                accumY = 0
                swallowMomentumUntil = Date().addingTimeInterval(0.20)
                DispatchQueue.main.async { self.overlay.hide(after: 0.0) }
                return nil
            }
            // Global Undo shortcut: Ctrl + Option + Z (keyCode 6)
            if keyCode == 6 && flags.contains(.maskControl) && flags.contains(.maskAlternate) && !flags.contains(.maskCommand) {
                let canUndo = historyLock.withLock { $0.hasValue }
                if canUndo {
                    DispatchQueue.main.async { self.undoLastSnap() }
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .scrollWheel,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
              let nsEvent = NSEvent(cgEvent: event) else {
            return Unmanaged.passUnretained(event)
        }

        let loc = event.location

        if nsEvent.momentumPhase != [] {
            if Date() < swallowMomentumUntil {
                if let hit = hitWindow(at: loc, allowAnywhere: true), hit.pid == lastSwallowedPID {
                    return nil
                }
                swallowMomentumUntil = .distantPast
            }
            return Unmanaged.passUnretained(event)
        }

        let phase = nsEvent.phase
        if phase == .began {
            isTracking = false
            currentAction = nil
            accumX = 0
            accumY = 0
            let modHeld = prefs.modifierChoice.matches(event.flags)
            if let hit = hitWindow(at: loc, allowAnywhere: modHeld), !prefs.isExcluded(pid: hit.pid) {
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

            let dist = hypot(accumX, accumY)
            if dist > prefs.previewThreshold {
                let act = SnapAction.actionFor(dx: accumX, dy: accumY)
                if act != currentAction {
                    currentAction = act
                    if let scr = targetScreen {
                        DispatchQueue.main.async {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            self.overlay.show(action: act, screen: scr)
                        }
                    }
                }
            } else if currentAction != nil {
                // Dragging back into the dead-zone cancels the snap.
                currentAction = nil
                DispatchQueue.main.async {
                    self.overlay.hide(after: 0.0)
                }
            }
            return nil
        }

        if phase == .ended || phase == .cancelled {
            let act = (phase == .ended && hypot(accumX, accumY) > prefs.commitThreshold) ? currentAction : nil
            let pid = targetPID
            let bounds = targetWindowBounds
            let scr = targetScreen
            isTracking = false
            currentAction = nil
            lastSwallowedPID = pid
            swallowMomentumUntil = Date().addingTimeInterval(0.25)
            DispatchQueue.main.async {
                if let act, let scr {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    self.perform(action: act, pid: pid, initialBounds: bounds, screen: scr)
                    self.overlay.hide(after: 0.20)
                } else {
                    self.overlay.hide(after: 0.0)
                }
            }
            return nil
        }
        return nil
    }

    private func hitWindow(at pt: CGPoint, allowAnywhere: Bool) -> (pid: pid_t, bounds: CGRect)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let titleH = prefs.titleBarHeight
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != selfPID,
                  let bDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bDict),
                  rect.width > 80, rect.height > 80 else { continue }
            if rect.contains(pt) {
                if allowAnywhere || pt.y <= rect.origin.y + titleH {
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

    private func adjacentScreen(from current: NSScreen, delta: Int) -> NSScreen {
        let screens = NSScreen.screens
        guard screens.count > 1,
              let idx = screens.firstIndex(of: current) else { return current }
        let next = (idx + delta + screens.count) % screens.count
        return screens[next]
    }

    private func findAXWindow(pid: pid_t, bounds: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let wins = AXHelpers.copyAXElements(app, attribute: kAXWindowsAttribute as CFString)
        if bounds != .zero {
            for w in wins {
                if let p = AXHelpers.copyPoint(w, attribute: kAXPositionAttribute as CFString),
                   abs(p.x - bounds.origin.x) < 18 && abs(p.y - bounds.origin.y) < 18 {
                    return w
                }
            }
        }
        return AXHelpers.copyAXElement(app, attribute: kAXFocusedWindowAttribute as CFString) ?? wins.first
    }

    private func perform(action: SnapAction, pid: pid_t, initialBounds: CGRect, screen: NSScreen) {
        let gen = animGenerationLock.withLock { state -> Int in
            state += 1
            return state
        }

        let targetScreen: NSScreen
        switch action {
        case .nextDisplay: targetScreen = adjacentScreen(from: screen, delta: 1)
        case .prevDisplay: targetScreen = adjacentScreen(from: screen, delta: -1)
        default: targetScreen = screen
        }

        let primaryH = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
        let appKitTarget = action.targetRect(in: targetScreen.visibleFrame)
        let targetQuartz = CGRect(
            x: appKitTarget.origin.x,
            y: primaryH - (appKitTarget.origin.y + appKitTarget.height),
            width: appKitTarget.width,
            height: appKitTarget.height
        )
        let shouldAnimate = prefs.animateSnap

        animQueue.async { [weak self] in
            guard let self,
                  self.animGenerationLock.withLock({ $0 }) == gen,
                  let axWin = self.findAXWindow(pid: pid, bounds: initialBounds) else { return }

            if action == .minimize {
                AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                return
            }

            let startPos = AXHelpers.copyPoint(axWin, attribute: kAXPositionAttribute as CFString) ?? initialBounds.origin
            let startSize = AXHelpers.copySize(axWin, attribute: kAXSizeAttribute as CFString) ?? initialBounds.size

            // Save previous frame for Undo.
            self.historyLock.withLock {
                $0 = (pid: pid, rect: CGRect(origin: startPos, size: startSize), hasValue: true)
            }
            DispatchQueue.main.async {
                self.undoMenuItem.isEnabled = true
            }

            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            let hadEnhanced = AXHelpers.copyBool(app, attribute: "AXEnhancedUserInterface" as CFString) ?? false
            if hadEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }

            if shouldAnimate {
                let steps = 14
                let stepInterval: TimeInterval = 1.0 / 60.0
                for step in 1...steps {
                    if self.animGenerationLock.withLock({ $0 }) != gen { break }
                    let frameStart = CACurrentMediaTime()
                    let t = Double(step) / Double(steps)
                    let ease = 1.0 - pow(1.0 - t, 3.0)

                    let curPos = CGPoint(
                        x: startPos.x + (targetQuartz.origin.x - startPos.x) * ease,
                        y: startPos.y + (targetQuartz.origin.y - startPos.y) * ease
                    )
                    let curSize = CGSize(
                        width: startSize.width + (targetQuartz.width - startSize.width) * ease,
                        height: startSize.height + (targetQuartz.height - startSize.height) * ease
                    )
                    AXHelpers.setPoint(axWin, attribute: kAXPositionAttribute as CFString, curPos)
                    AXHelpers.setSize(axWin, attribute: kAXSizeAttribute as CFString, curSize)

                    let remaining = stepInterval - (CACurrentMediaTime() - frameStart)
                    if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
                }
            }

            if self.animGenerationLock.withLock({ $0 }) == gen {
                AXHelpers.setSize(axWin, attribute: kAXSizeAttribute as CFString, targetQuartz.size)
                AXHelpers.setPoint(axWin, attribute: kAXPositionAttribute as CFString, targetQuartz.origin)
                AXHelpers.setSize(axWin, attribute: kAXSizeAttribute as CFString, targetQuartz.size)
            }
            if hadEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        }
    }
}

extension GestureController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        if let front = NSWorkspace.shared.frontmostApplication,
           let bid = front.bundleIdentifier,
           bid != Bundle.main.bundleIdentifier {
            let name = front.localizedName ?? bid
            let excluded = prefs.excludedBundleIDs.contains(bid)
            excludeMenuItem.title = excluded
                ? String(format: L("menu.include_app_fmt", "Re-enable for %@"), name)
                : String(format: L("menu.exclude_app_fmt", "Exclude %@"), name)
            excludeMenuItem.isEnabled = true
        } else {
            excludeMenuItem.title = L("menu.exclude_app", "Exclude Frontmost App")
            excludeMenuItem.isEnabled = false
        }
        undoMenuItem.isEnabled = historyLock.withLock { $0.hasValue }
        loginMenuItem.state = prefs.launchAtLogin ? .on : .off
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = GestureController()
controller.start()
app.run()
