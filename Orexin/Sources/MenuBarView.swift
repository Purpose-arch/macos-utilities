import SwiftUI
import AppKit

/// Clean transparent SwiftUI content hosted inside the real Liquid Glass `NSPanel`.
/// All state transitions animate smoothly without shifting layout or flickering the glass backdrop.
struct MenuBarView: View {
    @Bindable var controller: SessionController
    let onOpenSettings: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            primaryActionButton
            durationPresetRow
            togglesSection

            if !controller.helperInstalled {
                helperInstallCard
            }

            if let message = controller.statusMessage, !message.isEmpty {
                statusBanner(message)
            }

            if !controller.isActive && controller.sleepDisabledOnSystem {
                staleSleepWarning
            }

            Divider()
                .opacity(0.45)

            footerSection
        }
        .padding(14)
        .frame(width: 276, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.clear)
        .animation(.easeInOut(duration: 0.2), value: controller.isActive)
        .animation(.easeInOut(duration: 0.2), value: controller.isClosedDisplayActive)
        .animation(.easeInOut(duration: 0.18), value: controller.selectedPreset)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(controller.isActive ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08))
                    .frame(width: 34, height: 34)
                Image(systemName: controller.menuBarSymbolName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(controller.isActive ? Color.accentColor : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(controller.statusHeadline)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                Text(controller.statusSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Circle()
                .fill(controller.isClosedDisplayActive ? Color.orange : Color.green)
                .frame(width: 8, height: 8)
                .opacity(controller.isActive ? 1 : 0)
                .scaleEffect(controller.isActive ? 1 : 0.5)
        }
    }

    // MARK: - Primary Toggle Button

    private var primaryActionButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                controller.toggle()
            }
        } label: {
            Label {
                Text(controller.isActive ? L("action.stop") : L("action.start"))
            } icon: {
                Image(systemName: controller.isActive ? "stop.fill" : "bolt.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(controller.isActive ? Color.primary : Color.white)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(controller.isActive ? Color.primary.opacity(0.12) : Color.accentColor)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Duration Presets (∞ / 15m / 30m / 1h)

    private var durationPresetRow: some View {
        HStack(spacing: 6) {
            ForEach(DurationPreset.allCases) { preset in
                let isSelected = controller.selectedPreset == preset
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        controller.selectPreset(preset)
                    }
                } label: {
                    Text(preset.localizedShortLabel)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.06))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                            lineWidth: 0.75
                                        )
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.localizedTitle)
            }
        }
    }

    // MARK: - Mode Toggles

    private var togglesSection: some View {
        VStack(spacing: 9) {
            Toggle(isOn: Binding(
                get: { controller.settings.closedDisplayEnabled },
                set: { controller.setClosedDisplayEnabled($0, promptIfMissing: true) }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("toggle.closed_display"))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(controller.helperInstalled ? L("toggle.closed_display.ready") : L("toggle.closed_display.setup_needed"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(controller.helperInstalled ? Color.secondary : Color.orange)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Toggle(isOn: Binding(
                get: { controller.settings.preventDisplaySleepWhenOpen },
                set: { controller.setPreventDisplaySleepWhenOpen($0) }
            )) {
                Text(L("toggle.keep_display_awake"))
                    .font(.system(size: 12.5, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    // MARK: - One-Click Helper Setup Card

    private var helperInstallCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("helper.banner.title"))
                    .font(.system(size: 11.5, weight: .semibold))
                Text(L("helper.banner.subtitle"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(L("action.install_short")) {
                controller.installHelper(enableAfterInstall: true)
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.75)
                )
        )
    }

    // MARK: - Banners

    private func statusBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
    }

    private var staleSleepWarning: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))
            Text(L("safety.stale_disabled"))
                .font(.system(size: 11))
            Spacer()
            Button(L("action.restore")) {
                controller.forceRestoreSystemSleep()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.14))
        )
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 8) {
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help(L("action.settings"))

            Text(controller.settings.hotKeyConfig.displayName)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )

            Spacer()

            Button(L("action.quit")) {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }
}
