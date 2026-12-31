import AppKit
import Carbon
import ApplicationServices

/// Restores selected clipboard representations safely (tagged with self bundle ID to prevent feedback loops)
/// and optionally triggers a layout-independent synthetic Cmd+V when Accessibility is granted.
final class PasteEngine {
    static func writeToPasteboard(representations: [CapturedRepresentation]) {
        guard !representations.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()

        let item = NSPasteboardItem()
        for rep in representations {
            let pbType = NSPasteboard.PasteboardType(rep.uti)
            item.setData(rep.data, forType: pbType)
        }
        // Tag our own write so ClipboardMonitor skips re-capturing it.
        item.setString(PrivacyFilter.selfBundleID, forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        if !pb.writeObjects([item]) {
            // Direct fallback for apps/types where writeObjects rejects an item representation.
            let declaredTypes = representations.map { NSPasteboard.PasteboardType($0.uti) }
                + [NSPasteboard.PasteboardType("org.nspasteboard.source")]
            pb.declareTypes(declaredTypes, owner: nil)
            for rep in representations {
                pb.setData(rep.data, forType: NSPasteboard.PasteboardType(rep.uti))
            }
            pb.setString(PrivacyFilter.selfBundleID, forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        }
    }

    static func canAutoPaste() -> Bool {
        AXIsProcessTrusted()
    }

    static func pasteIntoPreviousApp(targetApp: NSRunningApplication?) {
        guard AXIsProcessTrusted() else { return }
        if let targetApp, targetApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            targetApp.activate()
        }

        // Short settle delay so the target app regains focus before synthetic Cmd+V arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            postSyntheticPaste()
        }
    }

    private static func postSyntheticPaste() {
        let vKeyCode = resolveVirtualKeyCodeForV()
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    /// Resolves physical keycode producing 'v' in the active keyboard layout (supports Dvorak/Colemak/etc.).
    private static func resolveVirtualKeyCodeForV() -> CGKeyCode {
        let fallback = CGKeyCode(kVK_ANSI_V)
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawLayout = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return fallback
        }
        let layoutData = unsafeBitCast(rawLayout, to: CFData.self)
        guard let bytePtr = CFDataGetBytePtr(layoutData) else { return fallback }
        let keyboardLayout = UnsafeRawPointer(bytePtr).assumingMemoryBound(to: UCKeyboardLayout.self)

        for code in 0..<128 {
            var deadKeyState: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let err = UCKeyTranslate(
                keyboardLayout,
                UInt16(code),
                UInt16(kUCKeyActionDown),
                0,
                UInt32(LMGetKbdType()),
                UInt32(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
            if err == noErr && length > 0 {
                let str = String(utf16CodeUnits: chars, count: length).lowercased()
                if str == "v" {
                    return CGKeyCode(code)
                }
            }
        }
        return fallback
    }
}
