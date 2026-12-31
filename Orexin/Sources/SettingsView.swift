import SwiftUI
import AppKit

/// Native macOS grouped settings window for Orexin.
struct SettingsView: View {
    @Bindable var controller: SessionController

    var body: some View {
        Form {
            generalSection
            closedDisplaySection
            safetySection
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 430)
        .onAppear {
            controller.refreshSystemState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshLaunchAtLoginStatus()
        }
    }

    // MARK: - General

    private var generalSection: some View {
        Section(L("settings.section.general")) {
            Toggle(L("settings.launch_at_login"), isOn: Binding(
                get: { controller.isLaunchAtLoginEnabled },
                set: { controller.setLaunchAtLogin($0) }
            ))

            if controller.needsLoginApproval {
                HStack {
                    Text(L("settings.login_approval_needed"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("action.open_login_items")) {
                        controller.openLoginItemsSettings()
                    }
                    .controlSize(.small)
                }
            }

            Picker(L("settings.default_preset"), selection: Binding(
                get: { controller.settings.defaultPreset },
                set: { controller.updateDefaultPreset($0) }
            )) {
                ForEach(DurationPreset.allCases) { preset in
                    Text(preset.localizedTitle).tag(preset)
                }
            }

            Picker(L("settings.hotkey"), selection: Binding(
                get: { controller.settings.hotKeyPresetID },
                set: { controller.updateHotKeyPreset($0) }
            )) {
                ForEach(HotKeyConfig.presets) { preset in
                    Text(preset.displayName).tag(preset.id)
                }
            }

            Toggle(L("settings.show_countdown"), isOn: Binding(
                get: { controller.settings.showCountdownInMenuBar },
                set: { controller.updateShowCountdownInMenuBar($0) }
            ))
        }
    }

    // MARK: - Closed-Display Mode

    private var closedDisplaySection: some View {
        Section(L("settings.section.closed_display")) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("settings.helper_status"))
                    Text(controller.helperInstalled ? L("settings.helper_installed_desc") : L("settings.helper_missing_desc"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if controller.helperInstalled {
                    Button(L("action.remove_helper"), role: .destructive) {
                        controller.uninstallHelper()
                    }
                    .controlSize(.small)
                } else {
                    Button(L("action.install_helper")) {
                        controller.installHelper()
                    }
                    .controlSize(.small)
                }
            }

            Toggle(L("settings.allow_display_sleep_closed"), isOn: Binding(
                get: { controller.settings.allowDisplaySleepWhenClosed },
                set: { controller.setAllowDisplaySleepWhenClosed($0) }
            ))
        }
    }

    // MARK: - Safety

    private var safetySection: some View {
        Section(L("settings.section.safety")) {
            Picker(L("settings.battery_floor"), selection: Binding(
                get: { BatteryFloorOption(rawValue: controller.settings.batteryFloorPercent) ?? .p20 },
                set: { controller.updateBatteryFloor($0) }
            )) {
                ForEach(BatteryFloorOption.allCases) { option in
                    Text(option.localizedTitle).tag(option)
                }
            }

            Toggle(L("settings.thermal_cutoff"), isOn: Binding(
                get: { controller.settings.thermalCutOffEnabled },
                set: { controller.updateThermalCutOff($0) }
            ))

            HStack {
                Text(L("settings.current_state"))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(currentStateSummary)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if controller.sleepDisabledOnSystem {
                HStack {
                    Text(L("safety.sleep_is_disabled"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("action.restore_sleep")) {
                        controller.forceRestoreSystemSleep()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var currentStateSummary: String {
        let batteryPart: String
        if let pct = controller.safetySnapshot.batteryPercent {
            let source = controller.safetySnapshot.isOnACPower ? "AC" : "BAT"
            batteryPart = "\(pct)% (\(source))"
        } else {
            batteryPart = "AC"
        }
        return "\(batteryPart) · \(controller.safetySnapshot.thermalLevel.localizedTitle)"
    }
}
