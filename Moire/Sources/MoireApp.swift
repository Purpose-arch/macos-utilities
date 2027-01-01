import SwiftUI
import AppKit

private func L(_ key: String, _ fallback: String) -> String {
    let val = NSLocalizedString(key, bundle: .main, value: fallback, comment: "")
    return val.isEmpty ? fallback : val
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings = WallSettings()
    var statusItem: NSStatusItem?
    var presetsMenu: NSMenu?
    var loginItem: NSMenuItem?
    var desktopItem: NSMenuItem?
    weak var studioWindow: NSWindow?
    var openWindowAction: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DesktopWallpaperManager.shared.attach(settings: settings)
        setupMenuBar()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "circle.dotted.circle", accessibilityDescription: "Moire")
        }

        let menu = NSMenu()
        menu.delegate = self

        let openItem = NSMenuItem(title: L("menu.open", "Open Moire 4K"), action: #selector(showWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let toggleItem = NSMenuItem(title: L("menu.toggle_desktop", "Toggle Live Wallpaper"), action: #selector(toggleDesktop), keyEquivalent: "w")
        toggleItem.target = self
        desktopItem = toggleItem
        menu.addItem(toggleItem)

        let randItem = NSMenuItem(title: L("menu.randomize", "Randomize Pattern"), action: #selector(randomize), keyEquivalent: "r")
        randItem.target = self
        menu.addItem(randItem)

        let presetsRoot = NSMenuItem(title: L("menu.presets", "Presets"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        presetsMenu = sub
        presetsRoot.submenu = sub
        menu.addItem(presetsRoot)

        menu.addItem(NSMenuItem.separator())

        let login = NSMenuItem(title: L("menu.launch_at_login", "Launch at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        loginItem = login
        menu.addItem(login)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L("menu.quit", "Quit"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        desktopItem?.state = settings.isDesktopActive ? .on : .off
        loginItem?.state = settings.launchAtLogin ? .on : .off

        guard let sub = presetsMenu else { return }
        sub.removeAllItems()
        if settings.userPresets.isEmpty {
            let empty = NSMenuItem(title: L("menu.no_presets", "No Saved Presets"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            for preset in settings.userPresets {
                let pItem = NSMenuItem(title: preset.name, action: #selector(applyPreset(_:)), keyEquivalent: "")
                pItem.target = self
                pItem.representedObject = preset.id
                sub.addItem(pItem)
            }
        }
    }

    @objc private func applyPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let preset = settings.userPresets.first(where: { $0.id == id }) else { return }
        settings.applyState(preset.state)
    }

    @objc private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let win = studioWindow, win.isVisible && !win.isMiniaturized {
            win.makeKeyAndOrderFront(nil)
            return
        }
        if let win = studioWindow, win.isMiniaturized {
            win.deminiaturize(nil)
            win.makeKeyAndOrderFront(nil)
            return
        }
        if let existing = NSApp.windows.first(where: { $0.canBecomeMain && $0.identifier?.rawValue == "studio" && $0.isVisible }) {
            existing.makeKeyAndOrderFront(nil)
            studioWindow = existing
            return
        }
        openWindowAction?()
    }

    @MainActor
    @objc private func toggleDesktop() {
        DesktopWallpaperManager.shared.toggle()
    }

    @objc private func randomize() {
        settings.randomizeSeed()
    }

    @objc private func toggleLaunchAtLogin() {
        settings.launchAtLogin.toggle()
        loginItem?.state = settings.launchAtLogin ? .on : .off
    }

    @MainActor
    @objc private func quitApp() {
        DesktopWallpaperManager.shared.disable()
        NSApp.terminate(nil)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

@main
struct MoireApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Moire 4K", id: "studio") {
            ContentView(settings: appDelegate.settings)
                .preferredColorScheme(.dark)
                .background(WindowAccessor { win in
                    appDelegate.studioWindow = win
                    appDelegate.openWindowAction = {
                        openWindow(id: "studio")
                    }
                })
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1100, height: 700)
    }
}
