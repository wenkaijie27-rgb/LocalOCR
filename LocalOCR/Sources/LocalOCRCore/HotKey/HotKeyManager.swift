import Carbon
import Foundation

public enum HotKeyAction: UInt32, CaseIterable, Identifiable, Hashable, Sendable {
    case screenshotOCR = 1
    case colorPicker = 2
    case scrollCapture = 3

    public var id: UInt32 { rawValue }

    public func title(_ lang: AppLanguage) -> String {
        switch self {
        case .screenshotOCR: L10n.t("截屏识别", "Capture & recognise", lang)
        case .colorPicker: L10n.t("屏幕取色", "Color picker", lang)
        case .scrollCapture: L10n.t("滚动长截屏", "Scrolling capture", lang)
        }
    }
}

/// A shortcut that does not work because LocalOCR or another app already uses it.
public struct HotKeyFailure: Equatable, Sendable {
    public let action: HotKeyAction
    public let binding: HotKeyBinding

    /// What the user is told; nil when every shortcut works.
    @MainActor
    public static func notice(_ failures: [HotKeyFailure], lang: AppLanguage, openSettings: @escaping @MainActor () -> Void) -> HUDNotice? {
        guard !failures.isEmpty else { return nil }
        let list = failures.map { "\($0.action.title(lang)) \($0.binding.displayLabel)" }.joined(separator: L10n.t("、", ", ", lang))
        return HUDNotice(
            title: L10n.t("快捷键没有生效", "Shortcut not working", lang),
            detail: L10n.t("\(list) 已被占用，请换一个组合", "\(list): already in use. Choose another one", lang),
            tone: .warning,
            actions: [HUDAction(id: "openHotKeySettings", title: L10n.t("打开设置", "Open Settings", lang), prominent: true, perform: openSettings)]
        )
    }
}

/// The two system calls, so tests can make a registration fail.
struct HotKeySystem {
    var register: (HotKeyBinding, EventHotKeyID) -> EventHotKeyRef?
    var unregister: (EventHotKeyRef) -> Void

    static var carbon: HotKeySystem { HotKeySystem(
        register: { binding, id in
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(binding.keyCode, binding.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
            return status == noErr ? ref : nil
        },
        unregister: { UnregisterEventHotKey($0) }
    ) }
}

@MainActor
public final class HotKeyManager {
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var registeredBindings: [HotKeyAction: HotKeyBinding] = [:]
    private var handlers: [HotKeyAction: @MainActor () -> Void] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x4C4F4352 // 'LOCR'

    private let system: HotKeySystem

    public init() { system = .carbon }
    init(system: HotKeySystem) { self.system = system }

    /// Registers the whole set at once (launch, settings import) and returns the ones that failed.
    /// The old set is released first, so two actions can swap their shortcuts.
    public func registerAll(_ entries: [(action: HotKeyAction, binding: HotKeyBinding, onTrigger: @MainActor () -> Void)]) -> [HotKeyFailure] {
        entries.forEach { unregister(action: $0.action) }
        return entries.compactMap { entry in
            register(action: entry.action, binding: entry.binding, onTrigger: entry.onTrigger)
                ? nil : HotKeyFailure(action: entry.action, binding: entry.binding)
        }
    }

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

        let id = EventHotKeyID(signature: signature, id: action.rawValue)
        let previous = registeredBindings[action]
        if let existingRef = hotKeyRefs.removeValue(forKey: action) {
            system.unregister(existingRef)
        }
        if let ref = system.register(binding, id) {
            handlers[action] = onTrigger
            hotKeyRefs[action] = ref
            registeredBindings[action] = binding
            return true
        }
        // The new one is taken: the shortcut that worked until now keeps working.
        if let previous, let ref = system.register(previous, id) {
            hotKeyRefs[action] = ref
        } else {
            registeredBindings.removeValue(forKey: action)
            handlers.removeValue(forKey: action)
        }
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
            system.unregister(ref)
        }
        registeredBindings.removeValue(forKey: action)
        handlers.removeValue(forKey: action)
    }

    public func unregister() {
        for ref in hotKeyRefs.values {
            system.unregister(ref)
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
