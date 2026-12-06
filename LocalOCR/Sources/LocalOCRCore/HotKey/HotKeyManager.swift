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

    @discardableResult
    public func register(preset: HotKeyPreset, onTrigger: @escaping @MainActor () -> Void) -> Bool {
        register(binding: HotKeyBinding.from(preset: preset), onTrigger: onTrigger)
    }

    @discardableResult
    public func register(binding: HotKeyBinding, onTrigger: @escaping @MainActor () -> Void) -> Bool {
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
        guard installStatus == noErr else { return false }

        let id = EventHotKeyID(signature: signature, id: hotKeyIDValue)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if regStatus == noErr {
            hotKeyRef = ref
            return true
        }
        return false
    }

    public func pauseForRecording() {
        unregister()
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
}
