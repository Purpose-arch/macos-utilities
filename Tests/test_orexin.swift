import Foundation

@main
struct OrexinTestRunner {
    static func main() {
        var passed = 0
        var failed = 0

        func expect(_ condition: Bool, _ name: String) {
            if condition {
                passed += 1
                print("  [PASS] \(name)")
            } else {
                failed += 1
                print("  [FAIL] \(name)")
            }
        }

        print("Orexin Unit Tests")

        // 1. DurationPreset tests
        expect(DurationPreset.indefinitely.durationSeconds == nil, "indefinitely has nil duration")
        expect(DurationPreset.minutes15.durationSeconds == 900, "15m duration is 900s")
        expect(DurationPreset.minutes30.durationSeconds == 1800, "30m duration is 1800s")
        expect(DurationPreset.minutes60.durationSeconds == 3600, "60m duration is 3600s")

        // 2. SessionTimer tests (wall-clock behavior across sleep/wake)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        let infiniteTimer = SessionTimer(preset: .indefinitely, startedAt: baseDate)
        expect(infiniteTimer.endsAt == nil, "indefinite timer has nil endsAt")
        expect(infiniteTimer.remaining(at: baseDate.addingTimeInterval(99_999)) == nil, "indefinite timer remaining is nil")
        expect(!infiniteTimer.isExpired(at: baseDate.addingTimeInterval(99_999)), "indefinite timer never expires")
        expect(infiniteTimer.formattedCountdown(at: baseDate) == nil, "indefinite timer has nil countdown")
        expect(infiniteTimer.compactMenuBarLabel(at: baseDate) == nil, "indefinite timer has nil compact label")

        let timer15 = SessionTimer(preset: .minutes15, startedAt: baseDate)
        expect(timer15.remaining(at: baseDate) == 900, "15m timer starts at 900s")
        expect(timer15.remaining(at: baseDate.addingTimeInterval(300)) == 600, "15m timer after 5m has 600s")
        expect(timer15.formattedCountdown(at: baseDate.addingTimeInterval(300)) == "10:00", "15m timer formats 10:00")
        expect(timer15.compactMenuBarLabel(at: baseDate.addingTimeInterval(300)) == "10m", "15m timer compact label is 10m")
        expect(!timer15.isExpired(at: baseDate.addingTimeInterval(899)), "15m timer not expired at 899s")
        expect(timer15.isExpired(at: baseDate.addingTimeInterval(900)), "15m timer expired at 900s")
        expect(timer15.remaining(at: baseDate.addingTimeInterval(1200)) == 0, "15m timer clamps remaining to 0")

        let timer60 = SessionTimer(preset: .minutes60, startedAt: baseDate)
        expect(timer60.formattedCountdown(at: baseDate) == "1:00:00", "60m timer formats 1:00:00")
        expect(timer60.compactMenuBarLabel(at: baseDate) == "1h", "60m timer compact label is 1h")
        expect(timer60.compactMenuBarLabel(at: baseDate.addingTimeInterval(30)) == "1h", "60m timer at 59m30s rounds up to 1h")
        expect(timer60.formattedCountdown(at: baseDate.addingTimeInterval(1)) == "59:59", "60m timer after 1s formats 59:59")

        // 3. SafetyEvaluator tests
        let nominalAC = SafetySnapshot(batteryPercent: 10, isOnACPower: true, thermalLevel: .nominal)
        expect(SafetyEvaluator.evaluate(snapshot: nominalAC, batteryFloorPercent: 20, thermalCutOffEnabled: true) == .safe,
               "low battery on AC power is safe")

        let lowBat = SafetySnapshot(batteryPercent: 18, isOnACPower: false, thermalLevel: .nominal)
        expect(SafetyEvaluator.evaluate(snapshot: lowBat, batteryFloorPercent: 20, thermalCutOffEnabled: true) == .lowBattery(percent: 18, threshold: 20),
               "18% on battery with 20% floor triggers lowBattery")

        expect(SafetyEvaluator.evaluate(snapshot: lowBat, batteryFloorPercent: 15, thermalCutOffEnabled: true) == .safe,
               "18% on battery with 15% floor is safe")

        expect(SafetyEvaluator.evaluate(snapshot: lowBat, batteryFloorPercent: 0, thermalCutOffEnabled: true) == .safe,
               "low battery with floor disabled (0) is safe")

        let exactFloor = SafetySnapshot(batteryPercent: 20, isOnACPower: false, thermalLevel: .fair)
        expect(SafetyEvaluator.evaluate(snapshot: exactFloor, batteryFloorPercent: 20, thermalCutOffEnabled: true) == .lowBattery(percent: 20, threshold: 20),
               "exact floor (20% == 20%) triggers lowBattery")

        let hotAC = SafetySnapshot(batteryPercent: 100, isOnACPower: true, thermalLevel: .critical)
        expect(SafetyEvaluator.evaluate(snapshot: hotAC, batteryFloorPercent: 20, thermalCutOffEnabled: true) == .thermalCritical,
               "critical thermal state triggers thermalCritical even on AC")
        expect(SafetyEvaluator.evaluate(snapshot: hotAC, batteryFloorPercent: 20, thermalCutOffEnabled: false) == .safe,
               "critical thermal state ignored when thermalCutOffEnabled is false")

        let desktop = SafetySnapshot(batteryPercent: nil, isOnACPower: true, thermalLevel: .serious)
        expect(SafetyEvaluator.evaluate(snapshot: desktop, batteryFloorPercent: 20, thermalCutOffEnabled: true) == .safe,
               "serious (non-critical) thermal state on desktop is safe")

        // 4. ClosedDisplayManager pure parsing & sudoers tests
        let pmsetDisabled = """
        System-wide power settings:
         SleepDisabled\t\t1
        Currently in use:
         standby              1
        """
        let pmsetEnabled = """
        System-wide power settings:
         SleepDisabled\t\t0
        """
        let pmsetMissing = """
        System-wide power settings:
        Currently in use:
         sleep                1
        """
        expect(ClosedDisplayManager.parseSleepDisabled(from: pmsetDisabled) == true, "parses SleepDisabled 1")
        expect(ClosedDisplayManager.parseSleepDisabled(from: pmsetEnabled) == false, "parses SleepDisabled 0")
        expect(ClosedDisplayManager.parseSleepDisabled(from: pmsetMissing) == false, "missing SleepDisabled defaults to false")

        let sudoers = ClosedDisplayManager.sudoersContent(for: "testuser")
        expect(sudoers.contains("testuser ALL=(root) NOPASSWD:"), "sudoers scoped to exact username")
        expect(sudoers.contains("/usr/bin/pmset -a disablesleep 1"), "sudoers permits disablesleep 1")
        expect(sudoers.contains("/usr/bin/pmset -a disablesleep 0"), "sudoers permits disablesleep 0")
        expect(!sudoers.contains("ALL\n"), "sudoers does not grant blanket ALL")

        // 5. HotKeyConfig lookup tests
        expect(HotKeyConfig.preset(withID: "nonexistent") == HotKeyConfig.defaultConfig, "unknown hotkey id falls back to default")
        expect(HotKeyConfig.preset(withID: "ctrl_opt_a").displayName == "⌃⌥A", "ctrl_opt_a preset lookup works")

        // 6. AppSettings persistence round-trip in isolated suite
        let suiteName = "com.local.orexin.tests.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suiteName) {
            defer { defaults.removePersistentDomain(forName: suiteName) }
            var s = AppSettings()
            s.defaultPreset = .minutes30
            s.closedDisplayEnabled = true
            s.allowDisplaySleepWhenClosed = false
            s.preventDisplaySleepWhenOpen = true
            s.showCountdownInMenuBar = false
            s.batteryFloorPercent = 15
            s.thermalCutOffEnabled = false
            s.hotKeyPresetID = "cmd_shift_k"
            s.save(to: defaults)

            let loaded = AppSettings.load(from: defaults)
            expect(loaded == s, "AppSettings round-trip matches exactly")
        }

        // 7. Localization parity check (en.lproj vs ru.lproj)
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
        let enPath = rootURL.appendingPathComponent("Orexin/Resources/en.lproj/Localizable.strings").path
        let ruPath = rootURL.appendingPathComponent("Orexin/Resources/ru.lproj/Localizable.strings").path

        if fm.fileExists(atPath: enPath),
           fm.fileExists(atPath: ruPath),
           let enDict = NSDictionary(contentsOfFile: enPath) as? [String: String],
           let ruDict = NSDictionary(contentsOfFile: ruPath) as? [String: String] {
            let enKeys = Set(enDict.keys)
            let ruKeys = Set(ruDict.keys)
            let missingInRu = enKeys.subtracting(ruKeys)
            let missingInEn = ruKeys.subtracting(enKeys)
            expect(missingInRu.isEmpty, "all EN keys exist in RU (missing: \(missingInRu))")
            expect(missingInEn.isEmpty, "all RU keys exist in EN (missing: \(missingInEn))")
        } else {
            expect(false, "Localizable.strings files found for EN/RU parity check")
        }

        print("Orexin Tests Result: \(passed) passed, \(failed) failed")
        if failed > 0 {
            exit(1)
        }
    }
}
