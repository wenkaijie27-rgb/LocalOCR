import Carbon
import AppKit
import Foundation
import Observation

public enum HotKeyAction: UInt32, CaseIterable, Identifiable, Hashable, Sendable {
    case screenshotOCR = 1
    case colorPicker = 2
    case scrollCapture = 3
    case meetingRecording = 4

    public var id: UInt32 { rawValue }

    public func title(_ lang: AppLanguage) -> String {
        switch self {
        case .screenshotOCR: L10n.t("截屏识别", "Capture & recognise", lang)
        case .colorPicker: L10n.t("屏幕取色", "Color picker", lang)
        case .scrollCapture: L10n.t("滚动长截屏", "Scrolling capture", lang)
        case .meetingRecording: L10n.t("会议录制", "Meeting recording", lang)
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
@Observable
public final class HotKeyManager {
    /// Where an action was started from.
    public enum Source: Sendable { case globalShortcut, menu }

    @ObservationIgnored private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    /// Only the shortcuts that work right now; menus show these.
    private var registeredBindings: [HotKeyAction: HotKeyBinding] = [:]
    /// What each action does. Kept while a shortcut is paused or taken, so it can be registered again.
    @ObservationIgnored private var handlers: [HotKeyAction: @MainActor () -> Void] = [:]
    @ObservationIgnored private var lastRun: [HotKeyAction: (source: Source, at: Date)] = [:]
    @ObservationIgnored private var eventHandlerRef: EventHandlerRef?
    @ObservationIgnored private let signature: OSType = 0x4C4F4352 // 'LOCR'

    @ObservationIgnored private let system: HotKeySystem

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
        handlers[action] = onTrigger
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
            hotKeyRefs[action] = ref
            registeredBindings[action] = binding
            return true
        }
        // The new one is taken: the shortcut that worked until now keeps working.
        if let previous, let ref = system.register(previous, id) {
            hotKeyRefs[action] = ref
        } else {
            registeredBindings.removeValue(forKey: action)
        }
        return false
    }

    /// Gives an action that was registered before another shortcut.
    @discardableResult
    public func rebind(_ action: HotKeyAction, to binding: HotKeyBinding) -> Bool {
        guard let handler = handlers[action] else { return false }
        return register(action: action, binding: binding, onTrigger: handler)
    }

    /// For menu items that show a global shortcut. The system normally hands the key press to the global
    /// shortcut only; if one press ever arrives both ways, or the key is held down, the action still runs once.
    public func runFromMenu(_ action: HotKeyAction, _ perform: () -> Void) {
        if let event = NSApp?.currentEvent, event.type == .keyDown, event.isARepeat { return }
        if claim(action, from: .menu) { perform() }
    }

    /// False when the other source just started the same action.
    func claim(_ action: HotKeyAction, from source: Source, at now: Date = Date()) -> Bool {
        if let last = lastRun[action], last.source != source, now.timeIntervalSince(last.at) < 0.5 { return false }
        lastRun[action] = (source, now)
        return true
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
    }

    public func unregister() {
        for ref in hotKeyRefs.values {
            system.unregister(ref)
        }
        hotKeyRefs.removeAll()
        registeredBindings.removeAll()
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
                        if manager.claim(action, from: .globalShortcut) { actionHandler() }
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
