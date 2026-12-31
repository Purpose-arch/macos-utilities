import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = WallSettings()
    var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DesktopWallpaperManager.shared.attach(settings: settings)
        setupMenuBar()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "circle.dotted.circle", accessibilityDescription: "NoiseWall")
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Open NoiseWall 4K", action: #selector(showWindow), keyEquivalent: "o")
        menu.addItem(withTitle: "Toggle Live Wallpaper", action: #selector(toggleDesktop), keyEquivalent: "w")
        menu.addItem(withTitle: "Randomize Pattern", action: #selector(randomize), keyEquivalent: "r")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit", action: #selector(quitApp), keyEquivalent: "q")

        for m in menu.items {
            m.target = self
        }
        item.menu = menu
        statusItem = item
    }

    @objc private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleDesktop() {
        DesktopWallpaperManager.shared.toggle()
    }

    @objc private func randomize() {
        settings.randomizeSeed()
    }

    @objc private func quitApp() {
        DesktopWallpaperManager.shared.disable()
        NSApp.terminate(nil)
    }
}

@main
struct NoiseWallApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("NoiseWall 4K") {
            ContentView(settings: appDelegate.settings)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1080, height: 680)
    }
}
