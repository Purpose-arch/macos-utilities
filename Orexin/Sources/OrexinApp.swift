import AppKit
import SwiftUI

@main
@MainActor
final class OrexinAppDelegate: NSObject, NSApplicationDelegate {
    private let controller = SessionController()
    private var statusItem: NSStatusItem?
    private var panelController: PanelController?
    private var settingsWindow: NSWindow?

    private var cachedInactiveImage: NSImage?
    private var cachedActiveImage: NSImage?
    private var lastAppliedSymbolName: String = ""
    private var lastAppliedTitle: String = ""

    static func main() {
        let app = NSApplication.shared
        let delegate = OrexinAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        if let inactive = NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: L("app.name")) {
            let img = inactive.withSymbolConfiguration(config) ?? inactive
            img.isTemplate = true
            cachedInactiveImage = img
        }
        if let active = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: L("app.name")) {
            let img = active.withSymbolConfiguration(config) ?? active
            img.isTemplate = true
            cachedActiveImage = img
        }

        let panel = PanelController(controller: controller) { [weak self] in
            self?.openSettings()
        }
        panelController = panel

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            panel.statusBarButton = button
        }
        statusItem = item

        controller.onStateDidChange = { [weak self] in
            self?.updateStatusItem()
        }
        controller.onLayoutMayChange = { [weak self] in
            self?.panelController?.updateHeightIfNeeded()
        }

        updateStatusItem()
        scheduleInitialHelperPromptIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.cleanupOnTerminate()
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
        let isOptionClick = event?.modifierFlags.contains(.option) == true

        if isRightClick || isOptionClick {
            controller.toggle()
            return
        }

        if panelController?.isVisible != true {
            controller.refreshSystemState()
        }
        updateStatusItem()
        panelController?.toggle()
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let symbolName = controller.menuBarSymbolName
        if symbolName != lastAppliedSymbolName {
            lastAppliedSymbolName = symbolName
            button.image = controller.isActive ? cachedActiveImage : cachedInactiveImage
        }

        let newTitle: String
        if let countdown = controller.menuBarCountdownText {
            newTitle = " \(countdown)"
        } else {
            newTitle = ""
        }
        if newTitle != lastAppliedTitle {
            lastAppliedTitle = newTitle
            button.title = newTitle
            button.imagePosition = newTitle.isEmpty ? .imageOnly : .imageLeading
        }
    }

    private func openSettings() {
        panelController?.hide()
        NSApp.activate(ignoringOtherApps: true)

        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(controller: controller))
        let window = NSWindow(contentViewController: hosting)
        window.title = L("app.name")
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        settingsWindow = window
    }

    private func scheduleInitialHelperPromptIfNeeded() {
        let skippedKey = "orexin.skippedInitialHelperPrompt"
        guard !controller.helperInstalled,
              !UserDefaults.standard.bool(forKey: skippedKey) else {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.controller.helperInstalled else { return }
            NSApp.activate(ignoringOtherApps: true)

            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L("helper.prompt.title")
            alert.informativeText = L("helper.prompt.body")
            alert.addButton(withTitle: L("action.install_helper_now"))
            alert.addButton(withTitle: L("action.later"))

            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                self.controller.installHelper(enableAfterInstall: true)
            } else {
                UserDefaults.standard.set(true, forKey: skippedKey)
            }
        }
    }
}
