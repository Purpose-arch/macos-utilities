import Foundation
import Carbon

// MARK: - Localization

func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

// MARK: - Duration Preset

enum DurationPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case indefinitely
    case minutes15
    case minutes30
    case minutes60

    var id: String { rawValue }

    var durationSeconds: TimeInterval? {
        switch self {
        case .indefinitely: return nil
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .minutes60: return 60 * 60
        }
    }

    var shortLabel: String {
        switch self {
        case .indefinitely: return "∞"
        case .minutes15: return "15m"
        case .minutes30: return "30m"
        case .minutes60: return "1h"
        }
    }

    var localizedShortLabel: String {
        switch self {
        case .indefinitely: return "∞"
        case .minutes15: return L("preset.15m.short")
        case .minutes30: return L("preset.30m.short")
        case .minutes60: return L("preset.1h.short")
        }
    }

    var localizedTitle: String {
        switch self {
        case .indefinitely: return L("preset.indefinitely")
        case .minutes15: return L("preset.15m")
        case .minutes30: return L("preset.30m")
        case .minutes60: return L("preset.1h")
        }
    }
}

// MARK: - Global Hotkey Config

struct HotKeyConfig: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let keyCode: UInt32
    let modifiers: UInt32
    let displayName: String

    static let presets: [HotKeyConfig] = [
        HotKeyConfig(
            id: "ctrl_opt_cmd_k",
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | optionKey | cmdKey),
            displayName: "⌃⌥⌘K"
        ),
        HotKeyConfig(
            id: "ctrl_opt_k",
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | optionKey),
            displayName: "⌃⌥K"
        ),
        HotKeyConfig(
            id: "cmd_shift_k",
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(cmdKey | shiftKey),
            displayName: "⌘⇧K"
        ),
        HotKeyConfig(
            id: "opt_shift_k",
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(optionKey | shiftKey),
            displayName: "⌥⇧K"
        ),
        HotKeyConfig(
            id: "ctrl_opt_a",
            keyCode: UInt32(kVK_ANSI_A),
            modifiers: UInt32(controlKey | optionKey),
            displayName: "⌃⌥A"
        )
    ]

    static let defaultConfig: HotKeyConfig = presets[0]

    static func preset(withID id: String) -> HotKeyConfig {
        presets.first(where: { $0.id == id }) ?? defaultConfig
    }
}

// MARK: - Battery Floor

enum BatteryFloorOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case p10 = 10
    case p15 = 15
    case p20 = 20

    var id: Int { rawValue }

    var localizedTitle: String {
        switch self {
        case .off: return L("battery.off")
        case .p10: return "10%"
        case .p15: return "15%"
        case .p20: return "20%"
        }
    }
}

// MARK: - Session Timer (pure wall-clock logic)

struct SessionTimer: Equatable, Sendable {
    let preset: DurationPreset
    let startedAt: Date
    let endsAt: Date?

    init(preset: DurationPreset, startedAt: Date = Date()) {
        self.preset = preset
        self.startedAt = startedAt
        if let seconds = preset.durationSeconds {
            self.endsAt = startedAt.addingTimeInterval(seconds)
        } else {
            self.endsAt = nil
        }
    }

    func remaining(at now: Date = Date()) -> TimeInterval? {
        guard let endsAt else { return nil }
        return max(0, endsAt.timeIntervalSince(now))
    }

    func isExpired(at now: Date = Date()) -> Bool {
        guard let endsAt else { return false }
        return now >= endsAt
    }

    func formattedCountdown(at now: Date = Date()) -> String? {
        guard let remaining = remaining(at: now) else { return nil }
        let total = Int(ceil(remaining))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    func compactMenuBarLabel(at now: Date = Date()) -> String? {
        guard let remaining = remaining(at: now) else { return nil }
        let minutes = Int(ceil(remaining / 60.0))
        if minutes >= 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m == 0 ? "\(h)h" : "\(h)h\(m)m"
        }
        return "\(max(1, minutes))m"
    }
}

// MARK: - Safety Snapshot & Decision

enum ThermalLevel: Int, Equatable, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    init(processThermalState: ProcessInfo.ThermalState) {
        switch processThermalState {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    var localizedTitle: String {
        switch self {
        case .nominal: return L("thermal.nominal")
        case .fair: return L("thermal.fair")
        case .serious: return L("thermal.serious")
        case .critical: return L("thermal.critical")
        }
    }
}

struct SafetySnapshot: Equatable, Sendable {
    let batteryPercent: Int?
    let isOnACPower: Bool
    let thermalLevel: ThermalLevel

    static let empty = SafetySnapshot(batteryPercent: nil, isOnACPower: true, thermalLevel: .nominal)
}

enum SafetyDecision: Equatable, Sendable {
    case safe
    case lowBattery(percent: Int, threshold: Int)
    case thermalCritical
}

enum SafetyEvaluator {
    static func evaluate(
        snapshot: SafetySnapshot,
        batteryFloorPercent: Int,
        thermalCutOffEnabled: Bool
    ) -> SafetyDecision {
        if thermalCutOffEnabled && snapshot.thermalLevel == .critical {
            return .thermalCritical
        }
        if batteryFloorPercent > 0,
           !snapshot.isOnACPower,
           let percent = snapshot.batteryPercent,
           percent <= batteryFloorPercent {
            return .lowBattery(percent: percent, threshold: batteryFloorPercent)
        }
        return .safe
    }
}

// MARK: - Stop Reason

enum SessionStopReason: Equatable, Sendable {
    case user
    case timerExpired
    case lowBattery(percent: Int, threshold: Int)
    case thermalCritical
    case appTerminating
}

// MARK: - Persisted Settings

struct AppSettings: Equatable, Sendable {
    static let defaultPresetKey = "orexin.defaultPreset"
    static let closedDisplayEnabledKey = "orexin.closedDisplayEnabled"
    static let allowDisplaySleepWhenClosedKey = "orexin.allowDisplaySleepWhenClosed"
    static let preventDisplaySleepWhenOpenKey = "orexin.preventDisplaySleepWhenOpen"
    static let showCountdownInMenuBarKey = "orexin.showCountdownInMenuBar"
    static let batteryFloorPercentKey = "orexin.batteryFloorPercent"
    static let thermalCutOffEnabledKey = "orexin.thermalCutOffEnabled"
    static let hotKeyPresetIDKey = "orexin.hotKeyPresetID"

    var defaultPreset: DurationPreset = .indefinitely
    var closedDisplayEnabled: Bool = false
    var allowDisplaySleepWhenClosed: Bool = true
    var preventDisplaySleepWhenOpen: Bool = true
    var showCountdownInMenuBar: Bool = true
    var batteryFloorPercent: Int = BatteryFloorOption.p20.rawValue
    var thermalCutOffEnabled: Bool = true
    var hotKeyPresetID: String = HotKeyConfig.defaultConfig.id

    var hotKeyConfig: HotKeyConfig {
        HotKeyConfig.preset(withID: hotKeyPresetID)
    }

    static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        var settings = AppSettings()
        if let raw = defaults.string(forKey: defaultPresetKey),
           let preset = DurationPreset(rawValue: raw) {
            settings.defaultPreset = preset
        }
        if defaults.object(forKey: closedDisplayEnabledKey) != nil {
            settings.closedDisplayEnabled = defaults.bool(forKey: closedDisplayEnabledKey)
        }
        if defaults.object(forKey: allowDisplaySleepWhenClosedKey) != nil {
            settings.allowDisplaySleepWhenClosed = defaults.bool(forKey: allowDisplaySleepWhenClosedKey)
        }
        if defaults.object(forKey: preventDisplaySleepWhenOpenKey) != nil {
            settings.preventDisplaySleepWhenOpen = defaults.bool(forKey: preventDisplaySleepWhenOpenKey)
        }
        if defaults.object(forKey: showCountdownInMenuBarKey) != nil {
            settings.showCountdownInMenuBar = defaults.bool(forKey: showCountdownInMenuBarKey)
        }
        if defaults.object(forKey: batteryFloorPercentKey) != nil {
            settings.batteryFloorPercent = defaults.integer(forKey: batteryFloorPercentKey)
        }
        if defaults.object(forKey: thermalCutOffEnabledKey) != nil {
            settings.thermalCutOffEnabled = defaults.bool(forKey: thermalCutOffEnabledKey)
        }
        if let id = defaults.string(forKey: hotKeyPresetIDKey) {
            settings.hotKeyPresetID = HotKeyConfig.preset(withID: id).id
        }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(defaultPreset.rawValue, forKey: Self.defaultPresetKey)
        defaults.set(closedDisplayEnabled, forKey: Self.closedDisplayEnabledKey)
        defaults.set(allowDisplaySleepWhenClosed, forKey: Self.allowDisplaySleepWhenClosedKey)
        defaults.set(preventDisplaySleepWhenOpen, forKey: Self.preventDisplaySleepWhenOpenKey)
        defaults.set(showCountdownInMenuBar, forKey: Self.showCountdownInMenuBarKey)
        defaults.set(batteryFloorPercent, forKey: Self.batteryFloorPercentKey)
        defaults.set(thermalCutOffEnabled, forKey: Self.thermalCutOffEnabledKey)
        defaults.set(hotKeyPresetID, forKey: Self.hotKeyPresetIDKey)
    }
}
