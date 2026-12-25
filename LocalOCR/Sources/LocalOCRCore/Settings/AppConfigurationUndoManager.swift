import Foundation
import Observation

public enum ConfigUndoScope: String, Codable, Sendable, Equatable, CaseIterable {
    case general
    case appearance
    case ocr
    case translation
    case subtitle
    case models
    case lan
    case advanced
    case advancedMLX
    case advancedCoreML
    case advancedVision
    case advancedSpeech
    case advancedVLM
    case advancedTranslationModel
    case advancedTextRegions
    case advancedInpaint
    case diagnostics
    case allSettings
}

public struct ConfigUndoEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let scope: ConfigUndoScope
    public let coalesceKey: String?
    public let titleZh: String
    public let titleEn: String
    public let before: AppSettingsSnapshot
    public let after: AppSettingsSnapshot

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        scope: ConfigUndoScope,
        coalesceKey: String? = nil,
        titleZh: String,
        titleEn: String,
        before: AppSettingsSnapshot,
        after: AppSettingsSnapshot
    ) {
        self.id = id
        self.timestamp = timestamp
        self.scope = scope
        self.coalesceKey = coalesceKey
        self.titleZh = titleZh
        self.titleEn = titleEn
        self.before = before
        self.after = after
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        L10n.t(titleZh, titleEn, lang)
    }
}

/// App-wide transactional undo/redo stack for settings, popover layout, advanced tuning, and resets.
@MainActor
@Observable
public final class AppConfigurationUndoManager {
    public let maxHistoryCount: Int
    public let coalesceWindowSeconds: TimeInterval

    private var undoStack: [ConfigUndoEntry] = []
    private var redoStack: [ConfigUndoEntry] = []

    @ObservationIgnored private weak var settings: AppSettings?
    @ObservationIgnored private var lastKnownSnapshot: AppSettingsSnapshot?
    @ObservationIgnored private var onApplied: (@MainActor (_ scope: ConfigUndoScope) -> Void)?

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    public init(maxHistoryCount: Int = 50, coalesceWindowSeconds: TimeInterval = 0.8) {
        self.maxHistoryCount = max(1, maxHistoryCount)
        self.coalesceWindowSeconds = max(0, coalesceWindowSeconds)
    }

    public func nextUndoTitle(_ lang: AppLanguage) -> String? {
        undoStack.last?.localizedTitle(lang)
    }

    public func nextRedoTitle(_ lang: AppLanguage) -> String? {
        redoStack.last?.localizedTitle(lang)
    }

    public func attach(
        to settings: AppSettings,
        onApplied: @escaping @MainActor (_ scope: ConfigUndoScope) -> Void = { _ in }
    ) {
        self.settings = settings
        self.onApplied = onApplied
        self.lastKnownSnapshot = settings.makeSnapshot()
        settings.onSettingMutated = { [weak self] key in
            self?.captureAutomaticChange(for: key)
        }
    }

    /// Re-syncs the baseline snapshot after an external mutation that should not be recorded separately.
    public func syncBaseline() {
        lastKnownSnapshot = settings?.makeSnapshot()
    }

    public func record(
        scope: ConfigUndoScope,
        coalesceKey: String? = nil,
        titleZh: String,
        titleEn: String,
        before: AppSettingsSnapshot,
        after: AppSettingsSnapshot,
        at timestamp: Date = Date()
    ) {
        guard before != after else { return }

        if let key = coalesceKey, !key.isEmpty,
           let last = undoStack.last,
           last.scope == scope,
           last.coalesceKey == key,
           timestamp.timeIntervalSince(last.timestamp) <= coalesceWindowSeconds {
            let merged = ConfigUndoEntry(
                id: last.id,
                timestamp: timestamp,
                scope: scope,
                coalesceKey: key,
                titleZh: titleZh,
                titleEn: titleEn,
                before: last.before,
                after: after
            )
            undoStack[undoStack.count - 1] = merged
            if merged.before == merged.after {
                undoStack.removeLast()
            }
            redoStack.removeAll()
            return
        }

        undoStack.append(ConfigUndoEntry(
            timestamp: timestamp,
            scope: scope,
            coalesceKey: coalesceKey,
            titleZh: titleZh,
            titleEn: titleEn,
            before: before,
            after: after
        ))
        if undoStack.count > maxHistoryCount {
            undoStack.removeFirst(undoStack.count - maxHistoryCount)
        }
        redoStack.removeAll()
    }

    @discardableResult
    public func performTransaction(
        scope: ConfigUndoScope,
        coalesceKey: String? = nil,
        titleZh: String,
        titleEn: String,
        body: () -> Void
    ) -> Bool {
        guard let settings else {
            body()
            return false
        }
        let before = settings.makeSnapshot()
        settings.withoutRecordingUndo {
            body()
        }
        let after = settings.makeSnapshot()
        lastKnownSnapshot = after
        guard before != after else { return false }
        record(
            scope: scope,
            coalesceKey: coalesceKey,
            titleZh: titleZh,
            titleEn: titleEn,
            before: before,
            after: after
        )
        onApplied?(scope)
        return true
    }

    @discardableResult
    public func resetScope(
        _ scope: ConfigUndoScope,
        titleZh: String,
        titleEn: String
    ) -> Bool {
        guard let settings else { return false }
        return performTransaction(scope: scope, titleZh: titleZh, titleEn: titleEn) {
            let current = settings.makeSnapshot()
            let target = AppSettings.resetting(scope: scope, from: current)
            settings.applySnapshot(target, preservingUnwritablePaths: false)
        }
    }

    @discardableResult
    public func undo() -> ConfigUndoEntry? {
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(entry)
        if let settings {
            _ = settings.withoutRecordingUndo {
                settings.applySnapshot(entry.before, preservingUnwritablePaths: false)
            }
            lastKnownSnapshot = settings.makeSnapshot()
            onApplied?(entry.scope)
        }
        return entry
    }

    @discardableResult
    public func redo() -> ConfigUndoEntry? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(entry)
        if let settings {
            _ = settings.withoutRecordingUndo {
                settings.applySnapshot(entry.after, preservingUnwritablePaths: false)
            }
            lastKnownSnapshot = settings.makeSnapshot()
            onApplied?(entry.scope)
        }
        return entry
    }

    public func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        lastKnownSnapshot = settings?.makeSnapshot()
    }

    private func captureAutomaticChange(for key: String) {
        guard let settings else { return }
        let after = settings.makeSnapshot()
        guard let before = lastKnownSnapshot else {
            lastKnownSnapshot = after
            return
        }
        lastKnownSnapshot = after
        guard before != after else { return }
        let meta = Self.metadata(forKey: key)
        record(
            scope: meta.scope,
            coalesceKey: key,
            titleZh: meta.zh,
            titleEn: meta.en,
            before: before,
            after: after
        )
    }

    private static func metadata(forKey key: String) -> (scope: ConfigUndoScope, zh: String, en: String) {
        switch key {
        case "appLanguage": (.general, zh: "切换界面语言", en: "Change language")
        case "hotKeyPreset", "customHotKey": (.general, zh: "修改截屏快捷键", en: "Change capture shortcut")
        case "colorPickerHotKey": (.general, zh: "修改取色快捷键", en: "Change color picker shortcut")
        case "scrollCaptureHotKey": (.general, zh: "修改长截屏快捷键", en: "Change scrolling capture shortcut")
        case "meetingRecordingHotKey": (.general, zh: "修改会议录制快捷键", en: "Change meeting recording shortcut")
        case "showRecordingDot": (.general, zh: "切换录音红点", en: "Toggle recording dot")
        case "playSound": (.general, zh: "切换提示音", en: "Toggle feedback sounds")
        case "colorCopyFormat": (.general, zh: "修改色号格式", en: "Change color format")
        case "scrollCaptureIncludeShadow": (.general, zh: "切换长截屏阴影", en: "Toggle scrolling shadow")
        case "scrollCaptureOutputDir": (.general, zh: "修改长截屏保存目录", en: "Change scrolling output folder")
        case "scrollCaptureAutoOCR": (.general, zh: "切换长截屏自动识别", en: "Toggle scrolling auto-OCR")
        case "scrollCaptureExportFormats": (.general, zh: "修改长截屏导出格式", en: "Change scrolling export formats")
        case "autoCheckAppUpdates": (.general, zh: "切换自动检查更新", en: "Toggle auto update check")
        case "autoDownloadAppUpdates": (.general, zh: "切换自动下载更新", en: "Toggle auto update download")
        case "ocrBasePath", "transcribeBasePath": (.general, zh: "修改目录位置", en: "Change folder path")

        case "appAppearanceMode": (.appearance, zh: "切换外观模式", en: "Change appearance mode")
        case "buttonHoverStyle": (.appearance, zh: "切换按钮悬停动效", en: "Change button hover style")
        case "popoverWidgets", "litePopoverWidgets", "popoverCustomWidth", "popoverCustomHeight",
             "litePopoverCustomWidth", "litePopoverCustomHeight", "popoverWidgetSizes",
             "litePopoverWidgetSizes", "popoverWidgetSpans", "litePopoverWidgetSpans":
            (.appearance, zh: "调整菜单栏弹窗布局", en: "Change menu bar layout")

        case "routingMode": (.ocr, zh: "切换识别方式", en: "Change recognition mode")
        case "freezeScreenOnCapture": (.ocr, zh: "切换截屏冻屏", en: "Toggle freeze screen on capture")
        case "computeDeviceMode": (.ocr, zh: "切换计算设备", en: "Change compute device")
        case "mlxIdleTimeoutMinutes": (.ocr, zh: "调整模型闲置释放时间", en: "Change idle unload timeout")
        case "prewarmMLXOnLaunch": (.ocr, zh: "切换启动预加载", en: "Toggle launch prewarm")
        case "batchFormats", "batchEngineMode", "batchUseCustomOutputDir", "batchCustomOutputDir":
            (.ocr, zh: "调整批量识别设置", en: "Change batch OCR settings")

        case "translationEngine", "translationTargetLang", "autoTranslateScreenshot",
             "copyTranslationToClipboard", "batchTranslateEnabled", "subtitleTranslateMode",
             "translationPersona", "customPersonaPrompt", "customAPIBaseURL", "customAPIModel",
             "translationMemoryEnabled", "comicSFXStrategy", "comicVerticalTypesetting",
             "comicPDFCompressionEnabled", "translationSpeculativeDecoding":
            (.translation, zh: "调整翻译与漫画设置", en: "Change translation settings")

        case "subtitleModel", "subtitleLanguage", "subtitleFormats", "subtitleAutoStartOnDrop",
             "subtitleUseCustomOutputDir", "subtitleCustomOutputDir", "subtitleCustomHotwords",
             "subtitlePhoneticCorrectionEnabled", "subtitleLLMProofreadMode", "subtitleProofreadProvider",
             "selectedProofreadModel", "subtitleSpeakerLabels", "subtitleSpeakerCount",
             "meetingRecordingMode", "meetingCaptureSystemAudio", "meetingCaptureMicrophone",
             "meetingAutoTranscribe", "meetingOutputDir":
            (.subtitle, zh: "调整字幕与会议设置", en: "Change subtitle & meeting settings")

        case "selectedVLMModel", "selectedLayoutModel", "selectedTranslationModel",
             "selectedTextRegionsModel", "selectedCropTextModel", "secondTextRegionsModel",
             "selectedInpaintModel", "selectedVADModel", "selectedSpeakersModel", "selectedWordTimesModel":
            (.models, zh: "切换模型选择", en: "Change active model")

        case "lanWebEnabled", "lanWebPort", "lanWebOutputDir", "lanShowQRCode", "lanRequireAccessCode":
            (.lan, zh: "调整局域网服务设置", en: "Change LAN service settings")

        case "mlxResidentBudgetMB": (.advancedMLX, zh: "调整 MLX 常驻显存预算", en: "Change MLX resident budget")
        case "mlxWiredLimitEnabled": (.advancedMLX, zh: "切换 MLX 锁页内存限制", en: "Toggle MLX wired memory limit")
        case "mlxMetalCacheLimitMB": (.advancedMLX, zh: "调整 MLX Metal 缓存上限", en: "Change MLX Metal cache limit")
        case "mlxCacheClearIntervalPages": (.advancedMLX, zh: "调整 MLX 缓存清理间隔", en: "Change MLX cache clear interval")
        case "mlxWarmImportsEnabled": (.advancedMLX, zh: "切换 MLX 后台预导入", en: "Toggle MLX background imports")

        case "coreMLComputeUnits": (.advancedCoreML, zh: "切换 CoreML 计算单元", en: "Change CoreML compute units")
        case "coreMLEPCacheEnabled": (.advancedCoreML, zh: "切换 CoreML 编译缓存", en: "Toggle CoreML compile cache")

        case "visionRecognitionLevel": (.advancedVision, zh: "切换 Vision 识别级别", en: "Change Vision recognition level")
        case "visionUsesLanguageCorrection": (.advancedVision, zh: "切换 Vision 语言纠错", en: "Toggle Vision language correction")
        case "visionMinimumTextHeight": (.advancedVision, zh: "调整 Vision 最小文字高度", en: "Change Vision min text height")
        case "visionCustomWordsLimit": (.advancedVision, zh: "调整 Vision 热词上限", en: "Change Vision customWords limit")

        case "whisperVADThreshold": (.advancedSpeech, zh: "调整 Whisper VAD 灵敏度", en: "Change Whisper VAD threshold")
        case "speechMaxSegmentSeconds": (.advancedSpeech, zh: "调整语音分段上限", en: "Change max speech segment length")
        case "speakerMergeThreshold": (.advancedSpeech, zh: "调整说话人合并阈值", en: "Change speaker merge threshold")

        case "vlmMaxTokens": (.advancedVLM, zh: "调整 VLM 最大输出 Token", en: "Change VLM max tokens")
        case "vlmBatchSize": (.advancedVLM, zh: "调整 VLM 批处理大小", en: "Change VLM batch size")

        case "translationTemperature": (.advancedTranslationModel, zh: "调整翻译温度", en: "Change translation temperature")
        case "translationTopP": (.advancedTranslationModel, zh: "调整翻译 Top-P", en: "Change translation top-p")
        case "translationRepetitionPenalty": (.advancedTranslationModel, zh: "调整翻译重复惩罚", en: "Change repetition penalty")
        case "translationPrefixCacheEnabled": (.advancedTranslationModel, zh: "切换翻译前缀缓存", en: "Toggle prefix KV cache")
        case "translationSpeculativeDraftTokens": (.advancedTranslationModel, zh: "调整投机解码草稿 Token", en: "Change draft token count")

        case "textRegionScoreThreshold": (.advancedTextRegions, zh: "调整文字区域检测阈值", en: "Change text region threshold")
        case "inpaintMaskDilatePixels": (.advancedInpaint, zh: "调整擦字遮罩外扩像素", en: "Change mask dilation pixels")
        case "enableLocalMCPServer": (.diagnostics, zh: "切换本地只读 MCP 服务", en: "Toggle local MCP server")
        case "diagnosticLogMaxAgeDays": (.diagnostics, zh: "修改日志过期天数", en: "Change log retention days")
        case "diagnosticLogMaxSizeMB": (.diagnostics, zh: "修改单日志大小上限", en: "Change max log file size")

        case "useHFMirror": (.models, zh: "切换模型镜像源", en: "Toggle model mirror")
        default: (.allSettings, zh: "修改设置", en: "Change setting")
        }
    }
}
