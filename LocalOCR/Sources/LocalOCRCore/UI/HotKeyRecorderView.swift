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

    private var keyMonitor: Any?

    public init() {}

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

        hintMessage = nil
        isError = false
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
                self.hintMessage = nil
                self.isError = false
                self.stopRecording(onCancel: onCancel)
                return nil
            }

            guard let binding = HotKeyBinding.from(keyCode: event.keyCode, modifierFlags: event.modifierFlags) else {
                self.isError = true
                self.hintMessage = L10n.t(
                    "请按下 ⌘ / ⌥ / ⌃ 组合键或 F1–F12 功能键",
                    "Press a combo with ⌘ / ⌥ / ⌃ or an F1–F12 key",
                    lang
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
                self.isError = false
                self.hintMessage = L10n.t("已设为 \(binding.displayLabel) ✓", "Shortcut set to \(binding.displayLabel) ✓", lang)
            } else {
                self.isError = true
                self.hintMessage = L10n.t(
                    "快捷键 \(binding.displayLabel) 冲突或已被其他功能/应用占用",
                    "Shortcut \(binding.displayLabel) conflicts with another action or system app",
                    lang
                )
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
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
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
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    recorderState.isRecording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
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

            if let hint = recorderState.hintMessage {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(recorderState.isError ? Color.red : Color.green)
            }
        }
    }
}
