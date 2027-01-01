import AppKit
import MetalKit
import SwiftUI

@MainActor
final class DesktopWallpaperManager {
    static let shared = DesktopWallpaperManager()

    private struct ScreenEntry {
        let displayID: CGDirectDisplayID
        let window: NSWindow
        let view: MTKView
        let renderer: NoiseMTKRenderer
    }

    private var entries: [ScreenEntry] = []
    private weak var settings: WallSettings?
    private var observers: [NSObjectProtocol] = []
    private var visibilityTimer: Timer?
    private var isSystemAsleep = false
    private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var isCoveredByFullscreen = false

    private init() {}

    func attach(settings: WallSettings) {
        self.settings = settings
        settings.onDesktopConfigChanged = { [weak self] in
            self?.applyDesktopConfig()
        }

        let nc = NotificationCenter.default
        let wnc = NSWorkspace.shared.notificationCenter

        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let s = self.settings, s.isDesktopActive else { return }
                self.reconcileScreens()
            }
        })
        observers.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                self?.updatePauseState()
            }
        })
        observers.append(wnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemAsleep = true
                self?.updatePauseState()
            }
        })
        observers.append(wnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemAsleep = false
                self?.updatePauseState()
            }
        })
        observers.append(wnc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemAsleep = true
                self?.updatePauseState()
            }
        })
        observers.append(wnc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemAsleep = false
                self?.updatePauseState()
            }
        })
    }

    func toggle() {
        guard let settings else { return }
        if settings.isDesktopActive { disable() } else { enable() }
    }

    func enable() {
        guard let settings, SharedMetalContext.shared.device != nil else { return }
        settings.isDesktopActive = true
        reconcileScreens()
        startVisibilityTimer()
        updatePauseState()
    }

    func disable() {
        visibilityTimer?.invalidate()
        visibilityTimer = nil
        for entry in entries {
            entry.view.isPaused = true
            entry.view.delegate = nil
            entry.window.orderOut(nil)
            entry.window.close()
        }
        entries.removeAll()
        settings?.isDesktopActive = false
    }

    private func startVisibilityTimer() {
        visibilityTimer?.invalidate()
        visibilityTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkFullscreenCoverage()
            }
        }
    }

    private func checkFullscreenCoverage() {
        guard let settings, settings.isDesktopActive, settings.pauseOnFullscreen else {
            if isCoveredByFullscreen {
                isCoveredByFullscreen = false
                updatePauseState()
            }
            return
        }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return
        }
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        var coveredCount = 0
        for screen in NSScreen.screens {
            let quartzScreen = CGRect(
                x: screen.frame.origin.x,
                y: primaryH - (screen.frame.origin.y + screen.frame.height),
                width: screen.frame.width,
                height: screen.frame.height
            )
            let covered = list.contains { info in
                guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                      let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != selfPID,
                      let alpha = info[kCGWindowAlpha as String] as? Double, alpha >= 0.99,
                      let bDict = info[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bDict) else { return false }
                return rect.width >= quartzScreen.width - 2 && rect.height >= quartzScreen.height - 2
                    && rect.intersects(quartzScreen)
            }
            if covered { coveredCount += 1 }
        }
        let allCovered = !NSScreen.screens.isEmpty && coveredCount == NSScreen.screens.count
        if allCovered != isCoveredByFullscreen {
            isCoveredByFullscreen = allCovered
            updatePauseState()
        }
    }

    private func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func reconcileScreens() {
        guard let settings, let device = SharedMetalContext.shared.device else { return }
        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        var activeIDs = Set<CGDirectDisplayID>()
        var updated: [ScreenEntry] = []

        for screen in NSScreen.screens {
            let id = displayID(for: screen)
            activeIDs.insert(id)
            if let existing = entries.first(where: { $0.displayID == id }) {
                if existing.window.frame != screen.frame {
                    existing.window.setFrame(screen.frame, display: true)
                }
                configureView(existing.view, screen: screen, settings: settings)
                updated.append(existing)
            } else {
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

                let mtkView = MTKView(frame: CGRect(origin: .zero, size: screen.frame.size), device: device)
                mtkView.colorPixelFormat = .bgra8Unorm
                mtkView.enableSetNeedsDisplay = false
                mtkView.autoresizingMask = [.width, .height]
                configureView(mtkView, screen: screen, settings: settings)

                let renderer = NoiseMTKRenderer(settings: settings, updatesGlobalPhase: false)
                mtkView.delegate = renderer

                window.contentView = mtkView
                window.setFrame(screen.frame, display: true)
                window.orderBack(nil)
                updated.append(ScreenEntry(displayID: id, window: window, view: mtkView, renderer: renderer))
            }
        }

        // Clean up only removed displays.
        for old in entries where !activeIDs.contains(old.displayID) {
            old.view.isPaused = true
            old.view.delegate = nil
            old.window.orderOut(nil)
            old.window.close()
        }
        entries = updated
        updatePauseState()
    }

    private func applyDesktopConfig() {
        guard let settings, settings.isDesktopActive else { return }
        for entry in entries {
            guard let screen = entry.window.screen ?? NSScreen.main ?? NSScreen.screens.first else { continue }
            configureView(entry.view, screen: screen, settings: settings)
        }
        updatePauseState()
    }

    private func configureView(_ view: MTKView, screen: NSScreen, settings: WallSettings) {
        view.preferredFramesPerSecond = settings.desktopFPS
        let scale = max(0.5, min(1.0, settings.desktopResolutionScale))
        if scale >= 0.99 {
            view.autoResizeDrawable = true
        } else {
            view.autoResizeDrawable = false
            let backing = screen.backingScaleFactor
            view.drawableSize = CGSize(
                width: max(64, (screen.frame.width * backing * scale).rounded()),
                height: max(64, (screen.frame.height * backing * scale).rounded())
            )
        }
    }

    private func updatePauseState() {
        guard let settings else { return }
        let shouldPause = isSystemAsleep
            || (settings.pauseOnBattery && isLowPower)
            || (settings.pauseOnFullscreen && isCoveredByFullscreen)
        for entry in entries {
            entry.view.isPaused = shouldPause
        }
    }
}
