import AppKit
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
public final class HotKeyRecorderState {
    public var isRecording = false
    public var hintMessage: String?
    public var isError = false
    private var hintPair: (zh: String, en: String)?

    private var keyMonitor: Any?

    public init() {}

    public func localizedHint(_ lang: AppLanguage) -> String? {
        if let hintPair {
            return L10n.t(hintPair.zh, hintPair.en, lang)
        }
        return hintMessage
    }

    private func setHint(zh: String, en: String, isError: Bool, lang: AppLanguage) {
        self.hintPair = (zh, en)
        self.hintMessage = L10n.t(zh, en, lang)
        self.isError = isError
    }

    private func clearHint() {
        self.hintPair = nil
        self.hintMessage = nil
        self.isError = false
    }

    public func stopRecording(onCancel: (() -> Void)? = nil) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if isRecording {
            isRecording = false
            onCancel?()
        }
    }

    /// Shows under the shortcut that it could not be registered.
    public func showTaken(_ binding: HotKeyBinding, lang: AppLanguage) {
        setHint(
            zh: "快捷键 \(binding.displayLabel) 冲突或已被其他功能/应用占用",
            en: "Shortcut \(binding.displayLabel) conflicts with another action or system app",
            isError: true,
            lang: lang
        )
    }

    /// Switches the capture shortcut to a preset. When it is taken, the shortcut in use stays, and the page says so.
    public func choosePreset(
        _ preset: HotKeyPreset,
        settings: AppSettings,
        hotKeyManager: HotKeyManager,
        lang: AppLanguage,
        onTrigger: @escaping @MainActor () -> Void
    ) {
        stopRecording()
        let binding = HotKeyBinding.from(preset: preset)
        if hotKeyManager.register(action: .screenshotOCR, binding: binding, onTrigger: onTrigger) {
            settings.customHotKey = nil
            settings.hotKeyPreset = preset
            clearHint()
        } else {
            // Recording released the old shortcut; take it back.
            if hotKeyManager.binding(for: .screenshotOCR) == nil {
                hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey, onTrigger: onTrigger)
            }
            showTaken(binding, lang: lang)
        }
    }

    public func toggleRecording(
        hotKeyManager: HotKeyManager,
        action: HotKeyAction? = nil,
        lang: AppLanguage,
        onBeforeRecord: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onCaptured: @escaping (HotKeyBinding) -> Bool
    ) {
        if isRecording {
            stopRecording(onCancel: onCancel)
            return
        }

        clearHint()
        onBeforeRecord()
        if let action {
            hotKeyManager.pauseActionForRecording(action)
        } else {
            hotKeyManager.pauseForRecording()
        }
        isRecording = true

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }

            // Esc cancels recording cleanly
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                self.clearHint()
                self.stopRecording(onCancel: onCancel)
                return nil
            }

            guard let binding = HotKeyBinding.from(keyCode: event.keyCode, modifierFlags: event.modifierFlags) else {
                self.setHint(
                    zh: "请按下 ⌘ / ⌥ / ⌃ 组合键或 F1–F12 功能键",
                    en: "Press a combo with ⌘ / ⌥ / ⌃ or an F1–F12 key",
                    isError: true,
                    lang: lang
                )
                return nil
            }

            if let monitor = self.keyMonitor {
                NSEvent.removeMonitor(monitor)
                self.keyMonitor = nil
            }
            self.isRecording = false

            let registered = onCaptured(binding)
            if registered {
                self.setHint(
                    zh: "已设为 \(binding.displayLabel) ✓",
                    en: "Shortcut set to \(binding.displayLabel) ✓",
                    isError: false,
                    lang: lang
                )
            } else {
                self.showTaken(binding, lang: lang)
            }
            return nil
        }
    }
}

public struct HotKeyRecorderButton: View {
    public let currentLabel: String
    public let lang: AppLanguage
    @Bindable public var recorderState: HotKeyRecorderState
    public let hotKeyManager: HotKeyManager
    public let action: HotKeyAction?
    public let onRestoreExisting: () -> Void
    public let onCommitBinding: (HotKeyBinding) -> Bool

    public init(
        currentLabel: String,
        lang: AppLanguage,
        recorderState: HotKeyRecorderState,
        hotKeyManager: HotKeyManager,
        action: HotKeyAction? = nil,
        onRestoreExisting: @escaping () -> Void,
        onCommitBinding: @escaping (HotKeyBinding) -> Bool
    ) {
        self.currentLabel = currentLabel
        self.lang = lang
        self.recorderState = recorderState
        self.hotKeyManager = hotKeyManager
        self.action = action
        self.onRestoreExisting = onRestoreExisting
        self.onCommitBinding = onCommitBinding
    }

    /// For an action that `registerAll` already knows: a taken shortcut leaves the old one working.
    public init(
        action: HotKeyAction,
        binding: Binding<HotKeyBinding>,
        lang: AppLanguage,
        recorderState: HotKeyRecorderState,
        hotKeyManager: HotKeyManager
    ) {
        self.init(
            currentLabel: binding.wrappedValue.displayLabel,
            lang: lang,
            recorderState: recorderState,
            hotKeyManager: hotKeyManager,
            action: action,
            onRestoreExisting: { hotKeyManager.rebind(action, to: binding.wrappedValue) },
            onCommitBinding: { new in
                if hotKeyManager.rebind(action, to: new) {
                    binding.wrappedValue = new
                    return true
                }
                hotKeyManager.rebind(action, to: binding.wrappedValue)
                return false
            }
        )
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button {
                recorderState.toggleRecording(
                    hotKeyManager: hotKeyManager,
                    action: action,
                    lang: lang,
                    onBeforeRecord: {},
                    onCancel: onRestoreExisting,
                    onCaptured: onCommitBinding
                )
            } label: {
                HStack(spacing: 8) {
                    Text(currentLabel)
                        .font(.callout.monospaced().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            recorderState.isRecording ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.10),
                            in: Capsule()
                        )
                    Text(
                        recorderState.isRecording
                            ? L10n.t("请按下组合键… (Esc 取消)", "Press keys… (Esc cancels)", lang)
                            : L10n.t("点击录制快捷键", "Click to Record", lang)
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(recorderState.isRecording ? Color.accentColor : Color.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    recorderState.isRecording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            recorderState.isRecording ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.12),
                            lineWidth: recorderState.isRecording ? 1.5 : 1
                        )
                }
            }
            .buttonStyle(.plain)
            .onDisappear {
                recorderState.stopRecording(onCancel: onRestoreExisting)
            }

            if let hint = recorderState.localizedHint(lang) {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(recorderState.isError ? Color.red : Color.green)
            }
        }
    }
}
