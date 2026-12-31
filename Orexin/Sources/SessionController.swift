import Foundation
import AppKit
import Observation
import ServiceManagement

/// Central state coordinator for Orexin.
/// Keeps UI state, IOKit assertions, Closed-Display Mode (`pmset disablesleep`),
/// global Carbon hotkey, Launch at Login (`SMAppService`), and safety monitoring in sync.
@MainActor
@Observable
final class SessionController {
    var settings: AppSettings
    var selectedPreset: DurationPreset
    var activeTimer: SessionTimer?
    var isActive: Bool = false
    var isClosedDisplayActive: Bool = false
    var helperInstalled: Bool = false
    var sleepDisabledOnSystem: Bool = false
    var safetySnapshot: SafetySnapshot = .empty
    var statusMessage: String?
    var launchAtLoginStatus: SMAppService.Status = .notRegistered
    var now: Date = Date()

    @ObservationIgnored
    var onStateDidChange: (@MainActor () -> Void)?
    @ObservationIgnored
    var onLayoutMayChange: (@MainActor () -> Void)?

    private let powerManager = PowerManager()
    private let closedDisplayManager = ClosedDisplayManager()
    private let safetyMonitor = SafetyMonitor()
    private let hotKeyManager = HotKeyManager()

    private var countdownTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    init() {
        let loaded = AppSettings.load()
        self.settings = loaded
        self.selectedPreset = loaded.defaultPreset
        self.helperInstalled = closedDisplayManager.isHelperInstalled()
        self.sleepDisabledOnSystem = closedDisplayManager.isSleepDisabled()
        self.safetySnapshot = safetyMonitor.currentSnapshot()
        self.launchAtLoginStatus = SMAppService.mainApp.status

        registerHotKey()
        observeSystemWake()
    }

    // MARK: - Computed Menu Bar Representation

    var menuBarSymbolName: String {
        isActive ? "cup.and.saucer.fill" : "cup.and.saucer"
    }

    var menuBarCountdownText: String? {
        guard isActive, settings.showCountdownInMenuBar else { return nil }
        return activeTimer?.compactMenuBarLabel(at: now)
    }

    var countdownFormatted: String? {
        guard isActive else { return nil }
        return activeTimer?.formattedCountdown(at: now)
    }

    var statusHeadline: String {
        if !isActive {
            return L("status.inactive")
        }
        if let countdown = countdownFormatted {
            return String(format: L("status.active_remaining"), countdown)
        }
        return L("status.active_indefinitely")
    }

    var statusSubtitle: String {
        if !isActive {
            return L("status.subtitle.inactive")
        }
        if isClosedDisplayActive {
            return L("status.subtitle.closed_display")
        }
        if settings.preventDisplaySleepWhenOpen {
            return L("status.subtitle.system_and_display")
        }
        return L("status.subtitle.system_only")
    }

    var isLaunchAtLoginEnabled: Bool {
        launchAtLoginStatus == .enabled
    }

    var needsLoginApproval: Bool {
        launchAtLoginStatus == .requiresApproval
    }

    // MARK: - Core Actions

    func toggle() {
        if isActive {
            stop(reason: .user)
        } else {
            start(preset: selectedPreset)
        }
    }

    func start(preset: DurationPreset) {
        let hadMessage = (statusMessage != nil)
        statusMessage = nil
        selectedPreset = preset

        let wantClosedDisplay = settings.closedDisplayEnabled
        var closedDisplayOK = false

        if wantClosedDisplay {
            let result = closedDisplayManager.setSleepDisabled(true)
            switch result {
            case .success:
                closedDisplayOK = true
            case .failure(let error):
                statusMessage = error.localizedDescription
                closedDisplayOK = false
            }
        }

        let lidClosed = PowerManager.isLidClosed()
        let preventDisplay: Bool
        if closedDisplayOK && lidClosed {
            preventDisplay = !settings.allowDisplaySleepWhenClosed
        } else {
            preventDisplay = settings.preventDisplaySleepWhenOpen
        }

        powerManager.activate(
            preventDisplaySleep: preventDisplay,
            reason: "Orexin keep-awake session"
        )

        let startedAt = Date()
        now = startedAt
        activeTimer = SessionTimer(preset: preset, startedAt: startedAt)
        isActive = true
        isClosedDisplayActive = closedDisplayOK
        sleepDisabledOnSystem = closedDisplayOK

        startCountdownTimerIfNeeded()
        startSafetyMonitoringIfNeeded()
        notifyUI(layoutChanged: hadMessage || statusMessage != nil)
    }

    func stop(reason: SessionStopReason) {
        let hadMessage = (statusMessage != nil)
        stopCountdownTimer()
        safetyMonitor.stopMonitoring()
        powerManager.deactivate()

        if isClosedDisplayActive || sleepDisabledOnSystem {
            let res = closedDisplayManager.setSleepDisabled(false)
            if case .failure(let error) = res {
                if reason == .user {
                    statusMessage = error.localizedDescription
                }
                sleepDisabledOnSystem = closedDisplayManager.isSleepDisabled()
            } else {
                sleepDisabledOnSystem = false
            }
        } else {
            closedDisplayManager.stopWatchdog()
        }

        isActive = false
        isClosedDisplayActive = false
        activeTimer = nil

        switch reason {
        case .lowBattery(let percent, let threshold):
            let message = String(format: L("safety.low_battery_stopped"), percent, threshold)
            statusMessage = message
            SafetyMonitor.sendSafetyNotification(title: L("app.name"), body: message)
        case .thermalCritical:
            let message = L("safety.thermal_stopped")
            statusMessage = message
            SafetyMonitor.sendSafetyNotification(title: L("app.name"), body: message)
        case .timerExpired, .user, .appTerminating:
            break
        }
        notifyUI(layoutChanged: hadMessage || statusMessage != nil)
    }

    func selectPreset(_ preset: DurationPreset) {
        selectedPreset = preset
        if isActive {
            let startedAt = Date()
            now = startedAt
            activeTimer = SessionTimer(preset: preset, startedAt: startedAt)
            startCountdownTimerIfNeeded()
        }
        notifyUI()
    }

    func setClosedDisplayEnabled(_ enabled: Bool, promptIfMissing: Bool = false) {
        if enabled && !helperInstalled && promptIfMissing {
            installHelper(enableAfterInstall: true)
            return
        }

        settings.closedDisplayEnabled = enabled
        settings.save()

        guard isActive else {
            notifyUI()
            return
        }

        let hadMessage = (statusMessage != nil)
        if enabled {
            if !helperInstalled {
                statusMessage = L("error.helper.not_installed")
                notifyUI(layoutChanged: true)
                return
            }
            switch closedDisplayManager.setSleepDisabled(true) {
            case .success:
                isClosedDisplayActive = true
                sleepDisabledOnSystem = true
                statusMessage = nil
                let preventDisplay = PowerManager.isLidClosed()
                    ? !settings.allowDisplaySleepWhenClosed
                    : settings.preventDisplaySleepWhenOpen
                powerManager.updateDisplaySleep(
                    preventDisplaySleep: preventDisplay,
                    reason: "Orexin keep-awake session"
                )
                startSafetyMonitoringIfNeeded()
            case .failure(let error):
                statusMessage = error.localizedDescription
            }
        } else {
            if isClosedDisplayActive {
                if case .success = closedDisplayManager.setSleepDisabled(false) {
                    sleepDisabledOnSystem = false
                }
                isClosedDisplayActive = false
            }
            safetyMonitor.stopMonitoring()
            powerManager.updateDisplaySleep(
                preventDisplaySleep: settings.preventDisplaySleepWhenOpen,
                reason: "Orexin keep-awake session"
            )
        }
        notifyUI(layoutChanged: hadMessage || statusMessage != nil)
    }

    func setPreventDisplaySleepWhenOpen(_ enabled: Bool) {
        settings.preventDisplaySleepWhenOpen = enabled
        settings.save()
        if isActive && !isClosedDisplayActive {
            powerManager.updateDisplaySleep(
                preventDisplaySleep: enabled,
                reason: "Orexin keep-awake session"
            )
        }
        notifyUI()
    }

    func setAllowDisplaySleepWhenClosed(_ enabled: Bool) {
        settings.allowDisplaySleepWhenClosed = enabled
        settings.save()
        if isActive && isClosedDisplayActive {
            powerManager.updateDisplaySleep(
                preventDisplaySleep: !enabled,
                reason: "Orexin keep-awake session"
            )
        }
        notifyUI()
    }

    func updateDefaultPreset(_ preset: DurationPreset) {
        settings.defaultPreset = preset
        settings.save()
        if !isActive {
            selectedPreset = preset
        }
        notifyUI()
    }

    func updateHotKeyPreset(_ id: String) {
        settings.hotKeyPresetID = HotKeyConfig.preset(withID: id).id
        settings.save()
        registerHotKey()
        notifyUI()
    }

    func updateBatteryFloor(_ option: BatteryFloorOption) {
        settings.batteryFloorPercent = option.rawValue
        settings.save()
        evaluateSafety(with: safetyMonitor.currentSnapshot())
    }

    func updateThermalCutOff(_ enabled: Bool) {
        settings.thermalCutOffEnabled = enabled
        settings.save()
        evaluateSafety(with: safetyMonitor.currentSnapshot())
    }

    func updateShowCountdownInMenuBar(_ enabled: Bool) {
        settings.showCountdownInMenuBar = enabled
        settings.save()
        notifyUI()
    }

    // MARK: - Helper Management

    func installHelper(enableAfterInstall: Bool = false) {
        statusMessage = nil
        switch closedDisplayManager.installHelper() {
        case .success:
            helperInstalled = closedDisplayManager.isHelperInstalled()
            statusMessage = L("helper.installed_ok")
            if enableAfterInstall && helperInstalled {
                settings.closedDisplayEnabled = true
                settings.save()
                if isActive {
                    setClosedDisplayEnabled(true, promptIfMissing: false)
                    return
                }
            }
        case .failure(let error):
            if error != .cancelledByUser {
                statusMessage = error.localizedDescription
            }
        }
        notifyUI(layoutChanged: true)
    }

    func uninstallHelper() {
        statusMessage = nil
        if isClosedDisplayActive {
            stop(reason: .user)
        }
        switch closedDisplayManager.uninstallHelper() {
        case .success:
            helperInstalled = closedDisplayManager.isHelperInstalled()
            sleepDisabledOnSystem = closedDisplayManager.isSleepDisabled()
            settings.closedDisplayEnabled = false
            settings.save()
            statusMessage = L("helper.removed_ok")
        case .failure(let error):
            if error != .cancelledByUser {
                statusMessage = error.localizedDescription
            }
        }
        notifyUI(layoutChanged: true)
    }

    func forceRestoreSystemSleep() {
        _ = closedDisplayManager.setSleepDisabled(false)
        if isClosedDisplayActive {
            isClosedDisplayActive = false
            safetyMonitor.stopMonitoring()
        }
        sleepDisabledOnSystem = closedDisplayManager.isSleepDisabled()
        statusMessage = L("safety.restored_ok")
        notifyUI(layoutChanged: true)
    }

    // MARK: - Launch at Login (SMAppService)

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            statusMessage = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
        notifyUI(layoutChanged: statusMessage != nil)
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = SMAppService.mainApp.status
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: - System State Refresh & Lifecycle

    func refreshSystemState() {
        helperInstalled = closedDisplayManager.isHelperInstalled()
        sleepDisabledOnSystem = closedDisplayManager.isSleepDisabled()
        safetySnapshot = safetyMonitor.currentSnapshot()
        refreshLaunchAtLoginStatus()
        now = Date()
        if let timer = activeTimer, timer.isExpired(at: now) {
            stop(reason: .timerExpired)
            return
        }
        notifyUI()
    }

    func handleWake() {
        now = Date()
        sleepDisabledOnSystem = closedDisplayManager.isSleepDisabled()
        if let timer = activeTimer, timer.isExpired(at: now) {
            stop(reason: .timerExpired)
            return
        }
        if isClosedDisplayActive {
            evaluateSafety(with: safetyMonitor.currentSnapshot())
        }
        notifyUI()
    }

    func cleanupOnTerminate() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        hotKeyManager.unregister()
        if isActive || isClosedDisplayActive {
            stop(reason: .appTerminating)
        } else {
            powerManager.deactivate()
            closedDisplayManager.stopWatchdog()
        }
    }

    // MARK: - Private Timers & Observers

    private func notifyUI(layoutChanged: Bool = false) {
        onStateDidChange?()
        if layoutChanged {
            onLayoutMayChange?()
        }
    }

    private func registerHotKey() {
        hotKeyManager.register(config: settings.hotKeyConfig) { [weak self] in
            Task { @MainActor [weak self] in
                self?.toggle()
            }
        }
    }

    private func observeSystemWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWake()
            }
        }
    }

    private func startCountdownTimerIfNeeded() {
        stopCountdownTimer()
        guard let timer = activeTimer, timer.endsAt != nil else { return }

        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let current = Date()
                self.now = current
                if let active = self.activeTimer, active.isExpired(at: current) {
                    self.stop(reason: .timerExpired)
                } else {
                    self.notifyUI()
                }
            }
        }
    }

    private func stopCountdownTimer() {
        countdownTimer?.invalidate()
        countdownTimer = nil
    }

    private func startSafetyMonitoringIfNeeded() {
        guard isClosedDisplayActive else {
            safetyMonitor.stopMonitoring()
            return
        }
        safetyMonitor.startMonitoring(interval: 15.0) { [weak self] snapshot in
            self?.evaluateSafety(with: snapshot)
        }
    }

    private func evaluateSafety(with snapshot: SafetySnapshot) {
        safetySnapshot = snapshot
        guard isClosedDisplayActive else { return }

        let decision = SafetyEvaluator.evaluate(
            snapshot: snapshot,
            batteryFloorPercent: settings.batteryFloorPercent,
            thermalCutOffEnabled: settings.thermalCutOffEnabled
        )

        switch decision {
        case .safe:
            break
        case .lowBattery(let percent, let threshold):
            stop(reason: .lowBattery(percent: percent, threshold: threshold))
        case .thermalCritical:
            stop(reason: .thermalCritical)
        }
    }
}
