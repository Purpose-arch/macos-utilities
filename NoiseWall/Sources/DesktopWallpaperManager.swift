import AppKit
import MetalKit
import SwiftUI

final class DesktopWallpaperManager {
    static let shared = DesktopWallpaperManager()

    private var windows: [NSWindow] = []
    private var renderers: [NoiseMTKRenderer] = []
    private weak var settings: WallSettings?
    private var screenObserver: NSObjectProtocol?

    private init() {}

    func attach(settings: WallSettings) {
        self.settings = settings
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, let s = self.settings, s.isDesktopActive else { return }
            self.enable()
        }
    }

    func toggle() {
        guard let settings = settings else { return }
        if settings.isDesktopActive {
            disable()
        } else {
            enable()
        }
    }

    func enable() {
        guard let settings = settings else { return }
        disable()

        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))

        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.level = NSWindow.Level(rawValue: desktopLevel)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.isOpaque = true
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.backgroundColor = .black

            let mtkView = MTKView(frame: CGRect(origin: .zero, size: screen.frame.size), device: SharedMetalContext.shared.device)
            mtkView.colorPixelFormat = .bgra8Unorm
            mtkView.preferredFramesPerSecond = 30
            mtkView.isPaused = false
            mtkView.enableSetNeedsDisplay = false
            mtkView.autoresizingMask = [.width, .height]

            let renderer = NoiseMTKRenderer(settings: settings)
            mtkView.delegate = renderer

            window.contentView = mtkView
            window.setFrame(screen.frame, display: true)
            window.orderBack(nil)

            windows.append(window)
            renderers.append(renderer)
        }

        settings.isDesktopActive = true
    }

    func disable() {
        for window in windows {
            if let mtk = window.contentView as? MTKView {
                mtk.isPaused = true
                mtk.delegate = nil
            }
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        renderers.removeAll()
        settings?.isDesktopActive = false
    }
}
