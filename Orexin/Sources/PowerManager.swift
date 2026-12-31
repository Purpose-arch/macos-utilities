import Foundation
import IOKit
import IOKit.pwr_mgt

/// Manages standard macOS IOKit power assertions for idle system and display sleep.
/// Requires no elevated privileges and is automatically released by macOS if the process exits.
@MainActor
final class PowerManager {
    private var systemAssertionID: IOPMAssertionID = 0
    private var displayAssertionID: IOPMAssertionID = 0

    private(set) var isSystemAssertionActive: Bool = false
    private(set) var isDisplayAssertionActive: Bool = false

    /// Reads the built-in clamshell lid state directly from IOPMrootDomain (no subprocess).
    static func isLidClosed() -> Bool {
        let rootDomain = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard rootDomain != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(rootDomain) }

        guard let prop = IORegistryEntryCreateCFProperty(
            rootDomain,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }
        return (prop as? Bool) ?? false
    }

    @discardableResult
    func activate(preventDisplaySleep: Bool, reason: String) -> Bool {
        let cfReason = reason as CFString
        var ok = true

        if !isSystemAssertionActive {
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                cfReason,
                &id
            )
            if status == kIOReturnSuccess {
                systemAssertionID = id
                isSystemAssertionActive = true
            } else {
                ok = false
            }
        }

        if preventDisplaySleep {
            if !isDisplayAssertionActive {
                var id: IOPMAssertionID = 0
                let status = IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    cfReason,
                    &id
                )
                if status == kIOReturnSuccess {
                    displayAssertionID = id
                    isDisplayAssertionActive = true
                } else {
                    ok = false
                }
            }
        } else {
            releaseDisplayAssertion()
        }

        return ok
    }

    func updateDisplaySleep(preventDisplaySleep: Bool, reason: String) {
        guard isSystemAssertionActive else { return }
        if preventDisplaySleep {
            _ = activate(preventDisplaySleep: true, reason: reason)
        } else {
            releaseDisplayAssertion()
        }
    }

    func deactivate() {
        releaseDisplayAssertion()
        if isSystemAssertionActive {
            IOPMAssertionRelease(systemAssertionID)
            systemAssertionID = 0
            isSystemAssertionActive = false
        }
    }

    private func releaseDisplayAssertion() {
        if isDisplayAssertionActive {
            IOPMAssertionRelease(displayAssertionID)
            displayAssertionID = 0
            isDisplayAssertionActive = false
        }
    }
}
