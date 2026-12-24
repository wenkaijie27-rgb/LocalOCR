import Foundation

/// A button in the floating HUD.
public struct HUDAction: Identifiable {
    public let id: String
    public let title: String
    public let prominent: Bool
    public let perform: @MainActor () -> Void

    public init(id: String, title: String, prominent: Bool = false, perform: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.prominent = prominent
        self.perform = perform
    }
}

/// A message in the HUD that is not the recognition status itself: a translation, an interrupted
/// recording, a shortcut that could not be registered.
public struct HUDNotice {
    public enum Tone: Sendable { case progress, success, warning, error }

    public let title: String
    public let detail: String
    public let tone: Tone
    public let actions: [HUDAction]

    public init(title: String, detail: String, tone: Tone, actions: [HUDAction] = []) {
        self.title = title
        self.detail = detail
        self.tone = tone
        self.actions = actions
    }

    public var symbolName: String {
        switch tone {
        case .progress: "ellipsis.bubble"
        case .success: "checkmark.seal.fill"
        case .warning, .error: "exclamationmark.triangle.fill"
        }
    }

    /// nil: stays until something replaces it.
    public var dwell: Duration? {
        switch tone {
        case .progress: nil
        case .success: HUDTiming.dwell(.seconds(3.4), actionCount: actions.count, failed: false)
        case .warning, .error: HUDTiming.dwell(.seconds(5), actionCount: actions.count, failed: true)
        }
    }

    /// The notice for a translation, the same in both editions.
    @MainActor
    public static func translation(
        _ announcement: TranslationAnnouncement,
        lang: AppLanguage,
        retry: @escaping @MainActor () -> Void,
        copy: @escaping @MainActor () -> Void
    ) -> HUDNotice? {
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        switch announcement {
        case .superseded:
            return nil
        case .translating:
            return HUDNotice(title: t("正在翻译…", "Translating…"), detail: "", tone: .progress)
        case .done(let text, let engine, let copied):
            return HUDNotice(
                title: copied ? t("译文已写入剪贴板 · \(engine)", "Translation copied · \(engine)") : t("翻译完成 · \(engine)", "Translated · \(engine)"),
                detail: HUDNotice.preview(text),
                tone: .success,
                actions: copied ? [] : [HUDAction(id: "copyTranslation", title: t("复制译文", "Copy Translation"), prominent: true, perform: copy)]
            )
        case .failed(let message):
            return HUDNotice(
                title: t("翻译失败", "Translation failed"),
                detail: message,
                tone: .error,
                actions: [HUDAction(id: "retryTranslation", title: t("重试", "Retry"), prominent: true, perform: retry)]
            )
        }
    }

    public static func preview(_ text: String) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        return line.count <= 120 ? line : String(line.prefix(120)) + "…"
    }
}

/// How long the HUD stays. With buttons it stays long enough to read the text and reach one of them.
public enum HUDTiming {
    public static func dwell(_ base: Duration, actionCount: Int, failed: Bool) -> Duration {
        guard actionCount > 0 else { return base }
        return max(base, failed ? .seconds(8) : .seconds(5))
    }

    /// After the pointer leaves the HUD.
    public static let afterHover: Duration = .seconds(3)
}

/// What the HUD should say about a translation.
public enum TranslationAnnouncement: Equatable, Sendable {
    case translating
    case done(text: String, engineLabel: String, copied: Bool)
    case failed(message: String)
    /// Another translation replaced the one the HUD was waiting for.
    case superseded
}

/// Who asked for the translation, which decides what the HUD reports.
public enum TranslationOrigin: Sendable {
    /// A window or the popover, which shows progress, result and error itself.
    case window
    /// 截图翻译 is on: failures are reported in the HUD.
    case automatic
    /// The HUD's own button: progress, result and failure all belong in the HUD.
    case hud
}

/// The part of `TranslationService` the screenshot flow uses (tests pass their own).
public protocol ScreenshotTranslating: Sendable {
    func translate(
        text: String,
        targetLang: TranslationLanguage,
        engine: TranslationEngine,
        mlxManager: MLXServerManager?,
        options: TranslationRequestOptions
    ) async throws -> TranslationResult
}

extension TranslationService: ScreenshotTranslating {
    public func translate(
        text: String,
        targetLang: TranslationLanguage,
        engine: TranslationEngine,
        mlxManager: MLXServerManager?,
        options: TranslationRequestOptions
    ) async throws -> TranslationResult {
        try await translate(text: text, targetLang: targetLang, engine: engine, mlxManager: mlxManager, mlxModel: nil, glossary: nil, options: options)
    }
}
