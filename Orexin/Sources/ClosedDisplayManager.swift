import Foundation

/// Manages Closed-Display Mode (lid-close sleep prevention) via `pmset -a disablesleep`.
/// Uses a minimal, strictly scoped `/private/etc/sudoers.d/orexin` rule allowing ONLY:
///   - `/usr/bin/pmset -a disablesleep 1`
///   - `/usr/bin/pmset -a disablesleep 0`
/// No user-writable script ever executes as root.
final class ClosedDisplayManager {
    static let sudoersPath = "/private/etc/sudoers.d/orexin"
    private var watchdogProcess: Process?

    enum HelperError: LocalizedError, Equatable {
        case cancelledByUser
        case helperNotInstalled
        case commandFailed(String)

        var errorDescription: String? {
            switch self {
            case .cancelledByUser:
                return L("error.helper.cancelled")
            case .helperNotInstalled:
                return L("error.helper.not_installed")
            case .commandFailed(let detail):
                return detail.isEmpty ? L("error.helper.failed") : detail
            }
        }
    }

    // MARK: - Pure helpers (unit-testable)

    static func parseSleepDisabled(from pmsetOutput: String) -> Bool {
        for rawLine in pmsetOutput.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("SleepDisabled") else { continue }
            let tokens = trimmed.split(whereSeparator: \.isWhitespace)
            if tokens.count >= 2, tokens[1] == "1" {
                return true
            }
            return false
        }
        return false
    }

    static func sudoersContent(for username: String) -> String {
        """
        # Orexin Closed-Display Mode (allows only toggling disablesleep)
        \(username) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0
        """
    }

    // MARK: - System Inspection

    func isHelperInstalled() -> Bool {
        FileManager.default.fileExists(atPath: Self.sudoersPath)
    }

    func isSleepDisabled() -> Bool {
        let output = runProcess(
            executable: "/usr/bin/pmset",
            arguments: ["-g"]
        ).stdout
        return Self.parseSleepDisabled(from: output)
    }

    // MARK: - Install / Uninstall Helper

    func installHelper() -> Result<Void, HelperError> {
        let username = NSUserName()
        let content = Self.sudoersContent(for: username) + "\n"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("orexin-sudoers-\(UUID().uuidString)")

        do {
            try content.write(to: tempURL, atomically: true, encoding: .utf8)
        } catch {
            return .failure(.commandFailed(error.localizedDescription))
        }
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let escapedTemp = shellQuote(tempURL.path)
        let escapedDest = shellQuote(Self.sudoersPath)
        let shellCmd = "/usr/sbin/visudo -cf \(escapedTemp) && /usr/bin/install -o root -g wheel -m 0440 \(escapedTemp) \(escapedDest)"
        return runWithAdminPrivileges(shellCmd)
    }

    func uninstallHelper() -> Result<Void, HelperError> {
        stopWatchdog()
        if isSleepDisabled() {
            _ = setSleepDisabled(false)
        }
        let escapedDest = shellQuote(Self.sudoersPath)
        let shellCmd = "/usr/bin/pmset -a disablesleep 0 && /bin/rm -f \(escapedDest)"
        return runWithAdminPrivileges(shellCmd)
    }

    // MARK: - Toggle SleepDisabled + Watchdog

    func setSleepDisabled(_ disabled: Bool) -> Result<Void, HelperError> {
        if !disabled {
            stopWatchdog()
        }

        let value = disabled ? "1" : "0"
        let res = runProcess(
            executable: "/usr/bin/sudo",
            arguments: ["-n", "/usr/bin/pmset", "-a", "disablesleep", value]
        )

        if res.exitCode != 0 {
            if !isHelperInstalled() {
                return .failure(.helperNotInstalled)
            }
            let detail = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(.commandFailed(detail))
        }

        if disabled {
            startWatchdog()
        }
        return .success(())
    }

    func stopWatchdog() {
        if let proc = watchdogProcess, proc.isRunning {
            proc.terminate()
        }
        watchdogProcess = nil
    }

    private func startWatchdog() {
        stopWatchdog()
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while /bin/kill -0 "$1" 2>/dev/null; do
            /bin/sleep 3
        done
        /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1 || true
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script, "orexin-watchdog", String(pid)]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            watchdogProcess = proc
        } catch {
            // Non-fatal; app still restores disablesleep 0 on normal termination
        }
    }

    // MARK: - Shell Helpers

    private func runWithAdminPrivileges(_ shellCommand: String) -> Result<Void, HelperError> {
        let appleScriptCommand = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(appleScriptCommand)\" with administrator privileges"
        let res = runProcess(executable: "/usr/bin/osascript", arguments: ["-e", script])
        if res.exitCode == 0 {
            return .success(())
        }
        let errText = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if errText.contains("-128") || errText.localizedCaseInsensitiveContains("cancel") {
            return .failure(.cancelledByUser)
        }
        return .failure(.commandFailed(errText))
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func runProcess(executable: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (
                process.terminationStatus,
                String(decoding: outData, as: UTF8.self),
                String(decoding: errData, as: UTF8.self)
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    deinit {
        stopWatchdog()
    }
}
