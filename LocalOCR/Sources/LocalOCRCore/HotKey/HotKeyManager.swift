import Carbon
import Foundation

@MainActor
public final class HotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var handler: (@MainActor () -> Void)?
    private let signature: OSType = 0x4C4F4352 // 'LOCR'
    private let hotKeyIDValue: UInt32 = 1

    public init() {}

    public func register(preset: HotKeyPreset, onTrigger: @escaping @MainActor () -> Void) {
        unregister()
        self.handler = onTrigger

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData, let eventRef else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                if hotKeyID.signature == manager.signature && hotKeyID.id == manager.hotKeyIDValue {
                    Task { @MainActor in
                        manager.handler?()
                    }
                    return noErr
                }
                return OSStatus(eventNotHandledErr)
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
        guard installStatus == noErr else { return }

        let (keyCode, modifiers) = Self.carbonKeyCombo(for: preset)
        let id = EventHotKeyID(signature: signature, id: hotKeyIDValue)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if regStatus == noErr {
            hotKeyRef = ref
        }
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private static func carbonKeyCombo(for preset: HotKeyPreset) -> (keyCode: UInt32, modifiers: UInt32) {
        switch preset {
        case .cmdShift2:
            return (UInt32(kVK_ANSI_2), UInt32(cmdKey | shiftKey))
        case .optShiftS:
            return (UInt32(kVK_ANSI_S), UInt32(optionKey | shiftKey))
        case .ctrlShiftO:
            return (UInt32(kVK_ANSI_O), UInt32(controlKey | shiftKey))
        case .cmdShiftX:
            return (UInt32(kVK_ANSI_X), UInt32(cmdKey | shiftKey))
        }
    }
}
