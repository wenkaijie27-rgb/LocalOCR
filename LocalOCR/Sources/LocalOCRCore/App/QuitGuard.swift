import AppKit

/// Something that would be lost if the app quit right now.
public enum QuitBlocker: Equatable, Sendable {
    /// A meeting is being recorded.
    case recording(elapsed: String)
    /// A batch, subtitle or download job is running; the text says which and how far.
    case task(String)
    /// Subtitle edits that are not on disk yet.
    case unsavedEdits(fileName: String)
}

public enum QuitReason: Sendable {
    case quit
    case update
}

public enum QuitChoice: Equatable, Sendable {
    /// Stop and save the recording, save edits, then go on.
    case saveAndContinue
    /// Go on without saving the subtitle edits (a recording is still stopped and saved).
    case discardEditsAndContinue
    case cancel
}

/// The question to ask. Pure, so the wording and buttons are covered by tests.
public struct QuitPrompt: Equatable, Sendable {
    public struct Button: Equatable, Sendable {
        public let title: String
        public let choice: QuitChoice
    }

    public let title: String
    public let message: String
    public let buttons: [Button]

    /// nil when nothing would be lost: quit without asking.
    public static func make(blockers: [QuitBlocker], reason: QuitReason, lang: AppLanguage) -> QuitPrompt? {
        guard !blockers.isEmpty else { return nil }
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        let update = reason == .update
        var recording = false
        var edits = false
        var lines: [String] = []
        for blocker in blockers {
            switch blocker {
            case .recording(let elapsed):
                recording = true
                lines.append(t("正在录制会议（\(elapsed)），会先停止并保存。", "A meeting is being recorded (\(elapsed)). It will be stopped and saved first."))
            case .task(let text):
                lines.append(t("\(text)，会中断，没完成的部分要重新做。", "\(text) will be interrupted; unfinished work has to be run again."))
            case .unsavedEdits(let name):
                edits = true
                lines.append(t("「\(name)」有没保存的字幕修改。", "\"\(name)\" has unsaved subtitle edits."))
            }
        }

        let main: String
        if recording {
            main = update ? t("停止并保存后升级", "Stop, Save & Update") : t("停止并保存后退出", "Stop, Save & Quit")
        } else if edits {
            main = update ? t("保存并升级", "Save & Update") : t("保存并退出", "Save & Quit")
        } else {
            main = update ? t("停止任务并升级", "Stop & Update") : t("停止任务并退出", "Stop & Quit")
        }
        var buttons = [Button(title: main, choice: .saveAndContinue), Button(title: t("取消", "Cancel"), choice: .cancel)]
        if edits {
            buttons.append(Button(title: t("不保存字幕修改", "Don't Save Edits"), choice: .discardEditsAndContinue))
        }
        return QuitPrompt(
            title: update ? t("现在重启并升级吗？", "Restart and update now?") : t("现在退出吗？", "Quit now?"),
            message: lines.joined(separator: "\n"),
            buttons: buttons
        )
    }
}

/// Asks before quitting or restarting for an update while something would be lost, and finishes the
/// recording and the edits before the app goes away.
@MainActor
public final class QuitGuard {
    public enum Start: Equatable, Sendable {
        case proceed
        case cancelled
        /// Saving; `completion` is called with whether the app may go on.
        case saving
    }

    private let blockers: () -> [QuitBlocker]
    private let language: () -> AppLanguage
    /// Stops the recording and returns an error text when the file was not written.
    private let finishRecording: () async -> String?
    private let saveEdits: () throws -> Void
    private let ask: (QuitPrompt) -> QuitChoice
    private let reportFailure: (String) -> Void
    /// Set once an update restart was confirmed, so the quit that follows does not ask again.
    private var confirmed = false
    private var isSaving = false

    public init(
        blockers: @escaping () -> [QuitBlocker],
        language: @escaping () -> AppLanguage,
        finishRecording: @escaping () async -> String?,
        saveEdits: @escaping () throws -> Void = {},
        ask: ((QuitPrompt) -> QuitChoice)? = nil,
        reportFailure: ((String) -> Void)? = nil
    ) {
        self.blockers = blockers
        self.language = language
        self.finishRecording = finishRecording
        self.saveEdits = saveEdits
        self.ask = ask ?? Self.askWithAlert
        self.reportFailure = reportFailure ?? { message in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("没有退出：有内容没保存成功", "Did not quit: something could not be saved", language())
            alert.informativeText = message
            alert.runModal()
        }
    }

    public func markConfirmed() { confirmed = true }

    public func begin(_ reason: QuitReason, completion: @escaping (Bool) -> Void) -> Start {
        if confirmed { return .proceed }
        guard !isSaving else { return .cancelled }
        let found = blockers()
        guard let prompt = QuitPrompt.make(blockers: found, reason: reason, lang: language()) else { return .proceed }
        let choice = ask(prompt)
        guard choice != .cancel else { return .cancelled }

        if choice == .saveAndContinue, found.contains(where: { if case .unsavedEdits = $0 { true } else { false } }) {
            do {
                try saveEdits()
            } catch {
                reportFailure(error.localizedDescription)
                return .cancelled
            }
        }
        guard found.contains(where: { if case .recording = $0 { true } else { false } }) else { return .proceed }
        isSaving = true
        Task {
            let failure = await finishRecording()
            isSaving = false
            if let failure { reportFailure(failure) }
            completion(failure == nil)
        }
        return .saving
    }

    /// For `applicationShouldTerminate(_:)`.
    public func terminateReply(_ app: NSApplication) -> NSApplication.TerminateReply {
        switch begin(.quit, completion: { app.reply(toApplicationShouldTerminate: $0) }) {
        case .proceed: .terminateNow
        case .cancelled: .terminateCancel
        case .saving: .terminateLater
        }
    }

    private static func askWithAlert(_ prompt: QuitPrompt) -> QuitChoice {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = prompt.title
        alert.informativeText = prompt.message
        for item in prompt.buttons {
            let button = alert.addButton(withTitle: item.title)
            if item.choice == .cancel { button.keyEquivalent = "\u{1b}" }
            if item.choice == .discardEditsAndContinue { button.hasDestructiveAction = true }
        }
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return prompt.buttons.indices.contains(index) ? prompt.buttons[index].choice : .cancel
    }
}
