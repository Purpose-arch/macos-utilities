import Foundation
import Carbon

/// Zero-permission global hotkey manager powered by Carbon RegisterEventHotKey.
/// Requires neither Accessibility nor Input Monitoring.
final class HotKeyManager {
    private static let signature: OSType = 0x4F52584E // "ORXN"
    private static let hotKeyIDNumber: UInt32 = 1

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var handler: (() -> Void)?

    func register(config: HotKeyConfig, handler: @escaping () -> Void) {
        unregister()
        self.handler = handler

        if eventHandlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let userData = Unmanaged.passUnretained(self).toOpaque()
            InstallEventHandler(
                GetEventDispatcherTarget(),
                { _, eventRef, userData -> OSStatus in
                    guard let userData, let eventRef else { return OSStatus(eventNotHandledErr) }
                    var hkID = EventHotKeyID()
                    let status = GetEventParameter(
                        eventRef,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hkID
                    )
                    guard status == noErr,
                          hkID.signature == HotKeyManager.signature,
                          hkID.id == HotKeyManager.hotKeyIDNumber else {
                        return OSStatus(eventNotHandledErr)
                    }
                    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                    DispatchQueue.main.async {
                        manager.handler?()
                    }
                    return noErr
                },
                1,
                &eventType,
                userData,
                &eventHandlerRef
            )
        }

        let id = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDNumber)
        RegisterEventHotKey(
            config.keyCode,
            config.modifiers,
            id,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    deinit {
        unregister()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}
