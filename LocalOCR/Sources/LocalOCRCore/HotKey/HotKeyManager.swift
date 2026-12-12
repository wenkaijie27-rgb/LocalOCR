import Carbon
import Foundation

public enum HotKeyAction: UInt32, CaseIterable, Identifiable, Hashable, Sendable {
    case screenshotOCR = 1
    case colorPicker = 2
    case scrollCapture = 3

    public var id: UInt32 { rawValue }
}

@MainActor
public final class HotKeyManager {
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var registeredBindings: [HotKeyAction: HotKeyBinding] = [:]
    private var handlers: [HotKeyAction: @MainActor () -> Void] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x4C4F4352 // 'LOCR'

    public init() {}

    @discardableResult
    public func register(preset: HotKeyPreset, onTrigger: @escaping @MainActor () -> Void) -> Bool {
        register(action: .screenshotOCR, binding: HotKeyBinding.from(preset: preset), onTrigger: onTrigger)
    }

    @discardableResult
    public func register(binding: HotKeyBinding, onTrigger: @escaping @MainActor () -> Void) -> Bool {
        register(action: .screenshotOCR, binding: binding, onTrigger: onTrigger)
    }

    @discardableResult
    public func register(
        action: HotKeyAction,
        binding: HotKeyBinding,
        onTrigger: @escaping @MainActor () -> Void
    ) -> Bool {
        // Reject internal conflicts against other registered actions
        for (otherAction, otherBinding) in registeredBindings where otherAction != action {
            if otherBinding == binding {
                return false
            }
        }

        ensureEventHandlerInstalled()
        guard eventHandlerRef != nil else { return false }

        if let existingRef = hotKeyRefs[action] {
            UnregisterEventHotKey(existingRef)
            hotKeyRefs.removeValue(forKey: action)
        }

        handlers[action] = onTrigger
        let id = EventHotKeyID(signature: signature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if regStatus == noErr, let ref {
            hotKeyRefs[action] = ref
            registeredBindings[action] = binding
            return true
        }
        registeredBindings.removeValue(forKey: action)
        return false
    }

    public func binding(for action: HotKeyAction) -> HotKeyBinding? {
        registeredBindings[action]
    }

    public func pauseForRecording() {
        unregister()
    }

    public func pauseActionForRecording(_ action: HotKeyAction) {
        unregister(action: action)
    }

    public func unregister(action: HotKeyAction) {
        if let ref = hotKeyRefs.removeValue(forKey: action) {
            UnregisterEventHotKey(ref)
        }
        registeredBindings.removeValue(forKey: action)
        handlers.removeValue(forKey: action)
    }

    public func unregister() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        registeredBindings.removeAll()
        handlers.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func ensureEventHandlerInstalled() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var installedRef: EventHandlerRef?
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
                if hotKeyID.signature == manager.signature,
                   let action = HotKeyAction(rawValue: hotKeyID.id),
                   let actionHandler = manager.handlers[action] {
                    Task { @MainActor in
                        actionHandler()
                    }
                    return noErr
                }
                return OSStatus(eventNotHandledErr)
            },
            1,
            &eventType,
            selfPtr,
            &installedRef
        )
        if installStatus == noErr {
            self.eventHandlerRef = installedRef
        }
    }
}
