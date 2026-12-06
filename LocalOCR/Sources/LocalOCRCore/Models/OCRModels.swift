import Foundation

public enum OutputFormat: String, CaseIterable, Sendable, Codable, Identifiable {
    case plainText
    case markdown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plainText: "纯文本"
        case .markdown: "Markdown"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .plainText: L10n.t("纯文本", "Plain Text", lang)
        case .markdown: "Markdown"
        }
    }
}

public enum RoutingMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case auto
    case visionOnly
    case alwaysMLX

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "智能调度 (推荐)"
        case .visionOnly: "仅 Vision 极速"
        case .alwaysMLX: "始终 MLX 精识别"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("智能调度 (推荐)", "Smart Hybrid (Recommended)", lang)
        case .visionOnly: L10n.t("仅 Vision 极速", "Vision Only (Instant)", lang)
        case .alwaysMLX: L10n.t("始终 MLX 精识别", "Always MLX VLM", lang)
        }
    }
}

public enum MLXServerStatus: Equatable, Sendable {
    case stopped
    case starting
    case warm
    case unloading
    case error(String)

    public var displayText: String {
        switch self {
        case .stopped: "休眠中"
        case .starting: "唤醒中…"
        case .warm: "已热驻"
        case .unloading: "释放中…"
        case .error(let msg): "异常: \(msg)"
        }
    }

    public func localizedDisplayText(_ lang: AppLanguage) -> String {
        switch self {
        case .stopped: L10n.t("休眠中", "Sleeping", lang)
        case .starting: L10n.t("唤醒中…", "Waking…", lang)
        case .warm: L10n.t("已热驻", "Warm", lang)
        case .unloading: L10n.t("释放中…", "Unloading…", lang)
        case .error(let msg): L10n.t("异常: \(msg)", "Error: \(msg)", lang)
        }
    }

    public var isWarm: Bool {
        if case .warm = self { return true }
        return false
    }
}

public enum OCRStatus: Equatable, Sendable {
    case idle
    case capturing
    case analyzingVision
    case visionCopiedRefiningMLX(preview: String, reasons: [String])
    case completedVision(elapsedMs: Int, charCount: Int, preview: String)
    case completedMLX(elapsedSec: Double, charCount: Int, isMarkdown: Bool, clipboardOverwritten: Bool, preview: String)
    case fallbackVision(reason: String, preview: String)
    case emptyCapture
    case error(String)
}

public struct OCRHistoryItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sourceImagePath: String
    public let isPDFSource: Bool
    public var visionText: String
    public var mlxMarkdown: String?
    public var mlxPlainText: String?
    public var activeFormat: OutputFormat
    public var engineLabel: String
    public var routingReasons: [String]
    public var elapsedMs: Int
    public var isRefiningMLX: Bool
    public var hasComplexLayout: Bool
    public var isVerticalJapanese: Bool
    public var translatedText: String?
    public var translationEngineLabel: String?
    public var translationTargetLang: String?
    public var isTranslating: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceImagePath: String,
        isPDFSource: Bool = false,
        visionText: String,
        mlxMarkdown: String? = nil,
        mlxPlainText: String? = nil,
        activeFormat: OutputFormat = .plainText,
        engineLabel: String,
        routingReasons: [String],
        elapsedMs: Int,
        isRefiningMLX: Bool = false,
        hasComplexLayout: Bool = false,
        isVerticalJapanese: Bool = false,
        translatedText: String? = nil,
        translationEngineLabel: String? = nil,
        translationTargetLang: String? = nil,
        isTranslating: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceImagePath = sourceImagePath
        self.isPDFSource = isPDFSource
        self.visionText = visionText
        self.mlxMarkdown = mlxMarkdown
        self.mlxPlainText = mlxPlainText
        self.activeFormat = activeFormat
        self.engineLabel = engineLabel
        self.routingReasons = routingReasons
        self.elapsedMs = elapsedMs
        self.isRefiningMLX = isRefiningMLX
        self.hasComplexLayout = hasComplexLayout
        self.isVerticalJapanese = isVerticalJapanese
        self.translatedText = translatedText
        self.translationEngineLabel = translationEngineLabel
        self.translationTargetLang = translationTargetLang
        self.isTranslating = isTranslating
    }

    public var currentText: String {
        switch activeFormat {
        case .markdown:
            return mlxMarkdown ?? mlxPlainText ?? visionText
        case .plainText:
            return mlxPlainText ?? visionText
        }
    }

    public var previewLine: String {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "（无文本）" }
        return trimmed.replacingOccurrences(of: "\n", with: " ")
    }
}

public enum HotKeyPreset: String, CaseIterable, Sendable, Codable, Identifiable {
    case cmdShift2
    case optShiftS
    case ctrlShiftO
    case cmdShiftX

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .cmdShift2: "⌘⇧2"
        case .optShiftS: "⌥⇧S"
        case .ctrlShiftO: "⌃⇧O"
        case .cmdShiftX: "⌘⇧X"
        }
    }
}
