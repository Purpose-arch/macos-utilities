import Foundation
import IOKit.ps
import UserNotifications

/// Monitors battery charge and thermal state to protect MacBooks during Closed-Display Mode.
/// Uses event-driven thermal notifications and low-frequency battery polling only when active.
@MainActor
final class SafetyMonitor {
    private var batteryTimer: Timer?
    private var thermalObserver: NSObjectProtocol?
    private var onUpdate: ((SafetySnapshot) -> Void)?

    func currentSnapshot() -> SafetySnapshot {
        let thermal = ThermalLevel(processThermalState: ProcessInfo.processInfo.thermalState)
        let battery = Self.readBatteryInfo()
        return SafetySnapshot(
            batteryPercent: battery.percent,
            isOnACPower: battery.isOnACPower,
            thermalLevel: thermal
        )
    }

    func startMonitoring(interval: TimeInterval = 15, onUpdate: @escaping @MainActor (SafetySnapshot) -> Void) {
        stopMonitoring()
        self.onUpdate = onUpdate

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onUpdate?(self.currentSnapshot())
            }
        }

        batteryTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onUpdate?(self.currentSnapshot())
            }
        }

        onUpdate(currentSnapshot())
    }

    func stopMonitoring() {
        batteryTimer?.invalidate()
        batteryTimer = nil
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
            self.thermalObserver = nil
        }
        onUpdate = nil
    }

    static func sendSafetyNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "orexin.safety.\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request, withCompletionHandler: nil)
        }
    }

    private static func readBatteryInfo() -> (percent: Int?, isOnACPower: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, true)
        }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let type = desc[kIOPSTypeKey] as? String
            if type == kIOPSInternalBatteryType || desc[kIOPSCurrentCapacityKey] != nil {
                let current = desc[kIOPSCurrentCapacityKey] as? Int
                let maxCap = desc[kIOPSMaxCapacityKey] as? Int ?? 100
                let powerState = desc[kIOPSPowerSourceStateKey] as? String
                let isOnAC = (powerState == kIOPSACPowerValue)
                if let current, maxCap > 0 {
                    let pct = Int((Double(current) / Double(maxCap) * 100.0).rounded())
                    return (max(0, min(100, pct)), isOnAC)
                }
                return (nil, isOnAC)
            }
        }

        // Desktop Mac without internal battery
        return (nil, true)
    }
}
