import Foundation

public struct AppSettingsSnapshot: Codable, Equatable, Sendable {
    public var appLanguage: AppLanguage
    public var appAppearanceMode: AppAppearanceMode
    public var buttonHoverStyle: ButtonHoverStyle

    public var routingMode: RoutingMode
    public var freezeScreenOnCapture: Bool?
    public var computeDeviceMode: ComputeDeviceMode
    public var mlxIdleTimeoutMinutes: Int
    public var prewarmMLXOnLaunch: Bool
    public var translationSpeculativeDecoding: Bool?
    public var selectedVLMModel: String
    public var selectedLayoutModel: String

    public var hotKeyPreset: HotKeyPreset
    public var customHotKey: HotKeyBinding?
    public var colorPickerHotKey: HotKeyBinding
    public var scrollCaptureHotKey: HotKeyBinding
    /// nil (a backup without it) keeps the current one, like `showRecordingDot`.
    public var meetingRecordingHotKey: HotKeyBinding?
    public var showRecordingDot: Bool?
    public var playSound: Bool

    public var popoverWidgets: [PopoverWidgetID]
    public var litePopoverWidgets: [PopoverWidgetID]
    public var popoverCustomWidth: Double
    public var popoverCustomHeight: Double
    public var litePopoverCustomWidth: Double
    public var litePopoverCustomHeight: Double
    public var popoverWidgetSizes: [String: PopoverWidgetSize]
    public var litePopoverWidgetSizes: [String: PopoverWidgetSize]
    public var popoverWidgetSpans: [String: PopoverWidgetSpan]
    public var litePopoverWidgetSpans: [String: PopoverWidgetSpan]

    public var colorCopyFormat: ColorCopyFormat
    public var scrollCaptureIncludeShadow: Bool
    public var scrollCaptureOutputDir: String
    public var scrollCaptureAutoOCR: Bool
    public var scrollCaptureExportFormats: [ScrollExportFormat]

    public var meetingRecordingMode: MeetingRecordingMode
    public var meetingCaptureSystemAudio: Bool
    public var meetingCaptureMicrophone: Bool
    public var meetingAutoTranscribe: Bool?
    public var subtitleSpeakerLabels: Bool?
    public var subtitleSpeakerCount: Int?
    public var meetingOutputDir: String

    public var batchFormats: [BatchExportFormat]
    public var batchEngineMode: BatchEngineMode
    public var batchUseCustomOutputDir: Bool
    public var batchCustomOutputDir: String

    public var subtitleModel: String
    public var subtitleLanguage: SubtitleLanguage
    public var subtitleFormats: [SubtitleExportFormat]
    public var subtitleAutoStartOnDrop: Bool
    public var subtitleUseCustomOutputDir: Bool
    public var subtitleCustomOutputDir: String

    public var subtitleCustomHotwords: String
    public var subtitlePhoneticCorrectionEnabled: Bool
    public var subtitleLLMProofreadMode: SubtitleLLMProofreadMode
    public var subtitleProofreadProvider: SubtitleProofreadProvider
    public var selectedProofreadModel: String

    public var translationEngine: TranslationEngine
    public var translationTargetLang: TranslationLanguage
    public var selectedTranslationModel: String
    public var autoTranslateScreenshot: Bool
    public var copyTranslationToClipboard: Bool
    public var batchTranslateEnabled: Bool
    public var subtitleTranslateMode: SubtitleTranslateMode
    public var translationPersona: TranslationPersona
    public var customPersonaPrompt: String
    public var customAPIBaseURL: String
    public var customAPIModel: String
    public var translationMemoryEnabled: Bool

    public var comicSFXStrategy: ComicSFXStrategy
    public var comicVerticalTypesetting: Bool
    public var comicPDFCompressionEnabled: Bool

    public var lanWebEnabled: Bool
    public var lanWebPort: Int
    public var lanWebOutputDir: String
    public var lanShowQRCode: Bool
    /// Whether a code is needed. The code itself is a credential and is never exported.
    public var lanRequireAccessCode: Bool?
    public var useHFMirror: Bool

    public var autoCheckAppUpdates: Bool
    public var autoDownloadAppUpdates: Bool

    public var ocrBasePath: String
    public var transcribeBasePath: String

    /// Selections of the roles added with the model page reorganisation (text regions, inpaint, voice
    /// activity, speakers), keyed by `ModelRole.rawValue`. Optional so older backups still restore.
    public var extraModelSelections: [String: String]?
    /// "" means no second model; nil (older backup) keeps the current one.
    public var secondTextRegionsModel: String?

    // Advanced framework-layer tuning (optional so older v1 backups remain compatible)
    public var mlxResidentBudgetMB: Int?
    public var mlxWiredLimitEnabled: Bool?
    public var mlxMetalCacheLimitMB: Int?
    public var mlxCacheClearIntervalPages: Int?
    public var mlxWarmImportsEnabled: Bool?
    public var coreMLComputeUnits: CoreMLComputeUnitsMode?
    public var coreMLEPCacheEnabled: Bool?
    public var visionRecognitionLevel: VisionRecognitionLevelMode?
    public var visionUsesLanguageCorrection: Bool?
    public var visionMinimumTextHeight: Double?
    public var visionCustomWordsLimit: Int?
    public var whisperVADThreshold: Double?
    public var speechMaxSegmentSeconds: Double?
    public var speakerMergeThreshold: Double?

    // Advanced model-layer overrides (optional so older v1 backups remain compatible)
    public var vlmMaxTokens: Int?
    public var vlmBatchSize: Int?
    public var translationTemperature: Double?
    public var translationTopP: Double?
    public var translationRepetitionPenalty: Double?
    public var translationPrefixCacheEnabled: Bool?
    public var translationSpeculativeDraftTokens: Int?
    public var textRegionScoreThreshold: Double?
    public var inpaintMaskDilatePixels: Int?

    // Diagnostics & local read-only MCP (optional for backward compatibility)
    public var enableLocalMCPServer: Bool?
    public var diagnosticLogMaxAgeDays: Int?
    public var diagnosticLogMaxSizeMB: Int?

    /// Settings this backup carries (a value an older backup does not have is not counted).
    var fieldCount: Int {
        Mirror(reflecting: self).children.reduce(0) { count, child in
            if child.label == "extraModelSelections" { return count + (extraModelSelections?.count ?? 0) }
            let value = Mirror(reflecting: child.value)
            return value.displayStyle == .optional && value.children.isEmpty ? count : count + 1
        }
    }
}

public struct SettingsBackupEnvelope: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var appEdition: String
    public var appVersion: String
    public var exportedAt: Date
    public var snapshot: AppSettingsSnapshot
    public var glossaries: [GlossaryProfile]?
    /// Old backups: 本次专属词 quick presets (imported as scene presets).
    public var termQuickPresets: [LegacyTermQuickPreset]?
    /// Domain-lexicon tree selection and scene presets.
    public var lexiconSelection: LexiconSelection?
    public var lexiconPresets: [ScenePreset]?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        appEdition: String,
        appVersion: String,
        exportedAt: Date = Date(),
        snapshot: AppSettingsSnapshot,
        glossaries: [GlossaryProfile]? = nil,
        termQuickPresets: [LegacyTermQuickPreset]? = nil,
        lexiconSelection: LexiconSelection? = nil,
        lexiconPresets: [ScenePreset]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.appEdition = appEdition
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.snapshot = snapshot
        self.glossaries = glossaries
        self.termQuickPresets = termQuickPresets
        self.lexiconSelection = lexiconSelection
        self.lexiconPresets = lexiconPresets
    }
}

public struct LegacyTermQuickPreset: Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var terms: String
}

public struct SettingsBackupImportResult: Equatable, Sendable {
    public let restoredFieldCount: Int
    public let importedGlossaryCount: Int
    public let importedPresetCount: Int
    public let skippedUnwritablePaths: [String]
    public let sourceEdition: String
    public let sourceVersion: String

    public func summaryText(lang: AppLanguage) -> String {
        var parts = [
            L10n.t(
                "已恢复 \(restoredFieldCount) 项配置（来源：\(sourceEdition) v\(sourceVersion)）",
                "Restored \(restoredFieldCount) settings (from \(sourceEdition) v\(sourceVersion))",
                lang
            )
        ]
        if importedGlossaryCount > 0 {
            parts.append(L10n.t("合并术语库 \(importedGlossaryCount) 套", "merged \(importedGlossaryCount) glossary profiles", lang))
        }
        if importedPresetCount > 0 {
            parts.append(L10n.t("场景预设 \(importedPresetCount) 个", "\(importedPresetCount) scene presets", lang))
        }
        if !skippedUnwritablePaths.isEmpty {
            parts.append(L10n.t("保留本机默认路径 \(skippedUnwritablePaths.count) 项", "kept \(skippedUnwritablePaths.count) local default path(s)", lang))
        }
        return parts.joined(separator: " · ")
    }
}

public enum SettingsBackupError: LocalizedError, Sendable {
    case unsupportedSchema(Int)
    case corruptedFile(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let ver):
            return L10n.now("不支持的备份格式版本 (schema v\(ver))，请升级 LocalOCR 后重试。", "This backup uses a newer format (schema v\(ver)). Update LocalOCR and try again.")
        case .corruptedFile(let msg):
            return L10n.now("无法解析设置备份文件：\(msg)", "Cannot read the settings backup: \(msg)")
        }
    }
}

public enum SettingsBackupCodec {
    public static func encodeBackup(
        envelope: SettingsBackupEnvelope
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    public static func decodeBackup(from data: Data) throws -> SettingsBackupEnvelope {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: SettingsBackupEnvelope
        do {
            envelope = try decoder.decode(SettingsBackupEnvelope.self, from: data)
        } catch {
            throw SettingsBackupError.corruptedFile(error.localizedDescription)
        }
        guard envelope.schemaVersion <= SettingsBackupEnvelope.currentSchemaVersion else {
            throw SettingsBackupError.unsupportedSchema(envelope.schemaVersion)
        }
        return envelope
    }

    public static func isPathUsableOnCurrentMac(_ rawPath: String) -> Bool {
        let expanded = (rawPath as NSString).expandingTildeInPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expanded.isEmpty, expanded.hasPrefix("/") else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: expanded) {
            return fm.isWritableFile(atPath: expanded)
        }
        var probe = URL(fileURLWithPath: expanded, isDirectory: true).deletingLastPathComponent()
        for _ in 0..<4 {
            if fm.fileExists(atPath: probe.path) {
                return fm.isWritableFile(atPath: probe.path)
            }
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        return false
    }
}

extension AppSettings {
    public func makeSnapshot() -> AppSettingsSnapshot {
        AppSettingsSnapshot(
            appLanguage: appLanguage,
            appAppearanceMode: appAppearanceMode,
            buttonHoverStyle: buttonHoverStyle,
            routingMode: routingMode,
            freezeScreenOnCapture: freezeScreenOnCapture,
            computeDeviceMode: computeDeviceMode,
            mlxIdleTimeoutMinutes: mlxIdleTimeoutMinutes,
            prewarmMLXOnLaunch: prewarmMLXOnLaunch,
            translationSpeculativeDecoding: translationSpeculativeDecoding,
            selectedVLMModel: selectedVLMModel,
            selectedLayoutModel: selectedLayoutModel,
            hotKeyPreset: hotKeyPreset,
            customHotKey: customHotKey,
            colorPickerHotKey: colorPickerHotKey,
            scrollCaptureHotKey: scrollCaptureHotKey,
            meetingRecordingHotKey: meetingRecordingHotKey,
            showRecordingDot: showRecordingDot,
            playSound: playSound,
            popoverWidgets: popoverWidgets,
            litePopoverWidgets: litePopoverWidgets,
            popoverCustomWidth: popoverCustomWidth,
            popoverCustomHeight: popoverCustomHeight,
            litePopoverCustomWidth: litePopoverCustomWidth,
            litePopoverCustomHeight: litePopoverCustomHeight,
            popoverWidgetSizes: popoverWidgetSizes,
            litePopoverWidgetSizes: litePopoverWidgetSizes,
            popoverWidgetSpans: popoverWidgetSpans,
            litePopoverWidgetSpans: litePopoverWidgetSpans,
            colorCopyFormat: colorCopyFormat,
            scrollCaptureIncludeShadow: scrollCaptureIncludeShadow,
            scrollCaptureOutputDir: scrollCaptureOutputDir,
            scrollCaptureAutoOCR: scrollCaptureAutoOCR,
            scrollCaptureExportFormats: Array(scrollCaptureExportFormats).sorted { $0.rawValue < $1.rawValue },
            meetingRecordingMode: meetingRecordingMode,
            meetingCaptureSystemAudio: meetingCaptureSystemAudio,
            meetingCaptureMicrophone: meetingCaptureMicrophone,
            meetingAutoTranscribe: meetingAutoTranscribe,
            subtitleSpeakerLabels: subtitleSpeakerLabels,
            subtitleSpeakerCount: subtitleSpeakerCount,
            meetingOutputDir: meetingOutputDir,
            batchFormats: Array(batchFormats).sorted { $0.rawValue < $1.rawValue },
            batchEngineMode: batchEngineMode,
            batchUseCustomOutputDir: batchUseCustomOutputDir,
            batchCustomOutputDir: batchCustomOutputDir,
            subtitleModel: subtitleModel,
            subtitleLanguage: subtitleLanguage,
            subtitleFormats: Array(subtitleFormats).sorted { $0.rawValue < $1.rawValue },
            subtitleAutoStartOnDrop: subtitleAutoStartOnDrop,
            subtitleUseCustomOutputDir: subtitleUseCustomOutputDir,
            subtitleCustomOutputDir: subtitleCustomOutputDir,
            subtitleCustomHotwords: subtitleCustomHotwords,
            subtitlePhoneticCorrectionEnabled: subtitlePhoneticCorrectionEnabled,
            subtitleLLMProofreadMode: subtitleLLMProofreadMode,
            subtitleProofreadProvider: subtitleProofreadProvider,
            selectedProofreadModel: selectedProofreadModel,
            translationEngine: translationEngine,
            translationTargetLang: translationTargetLang,
            selectedTranslationModel: selectedTranslationModel,
            autoTranslateScreenshot: autoTranslateScreenshot,
            copyTranslationToClipboard: copyTranslationToClipboard,
            batchTranslateEnabled: batchTranslateEnabled,
            subtitleTranslateMode: subtitleTranslateMode,
            translationPersona: translationPersona,
            customPersonaPrompt: customPersonaPrompt,
            customAPIBaseURL: customAPIBaseURL,
            customAPIModel: customAPIModel,
            translationMemoryEnabled: translationMemoryEnabled,
            comicSFXStrategy: comicSFXStrategy,
            comicVerticalTypesetting: comicVerticalTypesetting,
            comicPDFCompressionEnabled: comicPDFCompressionEnabled,
            lanWebEnabled: lanWebEnabled,
            lanWebPort: lanWebPort,
            lanWebOutputDir: lanWebOutputDir,
            lanShowQRCode: lanShowQRCode,
            lanRequireAccessCode: lanRequireAccessCode,
            useHFMirror: useHFMirror,
            autoCheckAppUpdates: autoCheckAppUpdates,
            autoDownloadAppUpdates: autoDownloadAppUpdates,
            ocrBasePath: ocrBasePath,
            transcribeBasePath: transcribeBasePath,
            extraModelSelections: [
                ModelRole.textRegions.rawValue: selectedTextRegionsModel,
                ModelRole.cropText.rawValue: selectedCropTextModel,
                ModelRole.inpaint.rawValue: selectedInpaintModel,
                ModelRole.voiceActivity.rawValue: selectedVADModel,
                ModelRole.speakers.rawValue: selectedSpeakersModel,
                ModelRole.wordTimes.rawValue: selectedWordTimesModel,
            ],
            secondTextRegionsModel: secondTextRegionsModel,
            mlxResidentBudgetMB: mlxResidentBudgetMB,
            mlxWiredLimitEnabled: mlxWiredLimitEnabled,
            mlxMetalCacheLimitMB: mlxMetalCacheLimitMB,
            mlxCacheClearIntervalPages: mlxCacheClearIntervalPages,
            mlxWarmImportsEnabled: mlxWarmImportsEnabled,
            coreMLComputeUnits: coreMLComputeUnits,
            coreMLEPCacheEnabled: coreMLEPCacheEnabled,
            visionRecognitionLevel: visionRecognitionLevel,
            visionUsesLanguageCorrection: visionUsesLanguageCorrection,
            visionMinimumTextHeight: visionMinimumTextHeight,
            visionCustomWordsLimit: visionCustomWordsLimit,
            whisperVADThreshold: whisperVADThreshold,
            speechMaxSegmentSeconds: speechMaxSegmentSeconds,
            speakerMergeThreshold: speakerMergeThreshold,
            vlmMaxTokens: vlmMaxTokens,
            vlmBatchSize: vlmBatchSize,
            translationTemperature: translationTemperature,
            translationTopP: translationTopP,
            translationRepetitionPenalty: translationRepetitionPenalty,
            translationPrefixCacheEnabled: translationPrefixCacheEnabled,
            translationSpeculativeDraftTokens: translationSpeculativeDraftTokens,
            textRegionScoreThreshold: textRegionScoreThreshold,
            inpaintMaskDilatePixels: inpaintMaskDilatePixels,
            enableLocalMCPServer: enableLocalMCPServer,
            diagnosticLogMaxAgeDays: diagnosticLogMaxAgeDays,
            diagnosticLogMaxSizeMB: diagnosticLogMaxSizeMB
        )
    }

    public static func factoryDefaultSnapshot(
        preservingPathsFrom current: AppSettingsSnapshot,
        memoryGB: Int = HardwareProfile.detect().memoryGB
    ) -> AppSettingsSnapshot {
        let fm = FileManager.default
        let homeDir = fm.homeDirectoryForCurrentUser
        let picturesDir = fm.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? homeDir.appendingPathComponent("Pictures", isDirectory: true)
        let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? homeDir.appendingPathComponent("Documents", isDirectory: true)
        return AppSettingsSnapshot(
            appLanguage: .system,
            appAppearanceMode: .system,
            buttonHoverStyle: .appleTVParallax,
            routingMode: .auto,
            freezeScreenOnCapture: true,
            computeDeviceMode: .autoHardware,
            mlxIdleTimeoutMinutes: Self.defaultIdleTimeoutMinutes(memoryGB: memoryGB),
            prewarmMLXOnLaunch: false,
            translationSpeculativeDecoding: false,
            selectedVLMModel: Self.defaultVLMModel,
            selectedLayoutModel: Self.defaultLayoutModel,
            hotKeyPreset: .cmdShift2,
            customHotKey: nil,
            colorPickerHotKey: .defaultColorPicker,
            scrollCaptureHotKey: .defaultScrollCapture,
            meetingRecordingHotKey: .defaultMeetingRecording,
            showRecordingDot: true,
            playSound: true,
            popoverWidgets: PopoverLayoutPreset.fullStudio.widgets,
            litePopoverWidgets: PopoverWidgetID.liteDefaultWidgets,
            popoverCustomWidth: 0,
            popoverCustomHeight: 0,
            litePopoverCustomWidth: 0,
            litePopoverCustomHeight: 0,
            popoverWidgetSizes: [:],
            litePopoverWidgetSizes: [:],
            popoverWidgetSpans: [:],
            litePopoverWidgetSpans: [:],
            colorCopyFormat: .hex,
            scrollCaptureIncludeShadow: true,
            scrollCaptureOutputDir: picturesDir.appendingPathComponent("LocalOCR", isDirectory: true).path,
            scrollCaptureAutoOCR: true,
            scrollCaptureExportFormats: [.png],
            meetingRecordingMode: .audioOnly,
            meetingCaptureSystemAudio: true,
            meetingCaptureMicrophone: true,
            meetingAutoTranscribe: true,
            subtitleSpeakerLabels: false,
            subtitleSpeakerCount: 0,
            meetingOutputDir: docsDir.appendingPathComponent("LocalOCR Meetings", isDirectory: true).path,
            batchFormats: [.markdown, .searchablePDF],
            batchEngineMode: .auto,
            batchUseCustomOutputDir: false,
            batchCustomOutputDir: ("~/Downloads/LocalOCR-Output" as NSString).expandingTildeInPath,
            subtitleModel: Self.unchosenTranscribeModel(transcribeBasePath: current.transcribeBasePath),
            subtitleLanguage: .zh,
            subtitleFormats: [.srt],
            subtitleAutoStartOnDrop: true,
            subtitleUseCustomOutputDir: false,
            subtitleCustomOutputDir: ("~/Downloads/LocalOCR-Subtitles" as NSString).expandingTildeInPath,
            subtitleCustomHotwords: "",
            subtitlePhoneticCorrectionEnabled: true,
            subtitleLLMProofreadMode: .onDemand,
            subtitleProofreadProvider: .localMLX,
            selectedProofreadModel: "",
            translationEngine: .google,
            translationTargetLang: .zhHans,
            selectedTranslationModel: Self.defaultTranslationModel,
            autoTranslateScreenshot: true,
            copyTranslationToClipboard: false,
            batchTranslateEnabled: false,
            subtitleTranslateMode: .none,
            translationPersona: .general,
            customPersonaPrompt: "",
            customAPIBaseURL: BYOKProviderPreset.deepseek.defaultBaseURL,
            customAPIModel: BYOKProviderPreset.deepseek.defaultModel,
            translationMemoryEnabled: true,
            comicSFXStrategy: .sideNote,
            comicVerticalTypesetting: true,
            comicPDFCompressionEnabled: true,
            lanWebEnabled: false,
            lanWebPort: 8766,
            lanWebOutputDir: ("~/Downloads/LocalOCR-Web" as NSString).expandingTildeInPath,
            lanShowQRCode: false,
            lanRequireAccessCode: true,
            useHFMirror: false,
            autoCheckAppUpdates: true,
            autoDownloadAppUpdates: false,
            ocrBasePath: current.ocrBasePath,
            transcribeBasePath: current.transcribeBasePath,
            extraModelSelections: [
                ModelRole.textRegions.rawValue: ModelCatalog.defaultModelID(for: .textRegions),
                ModelRole.cropText.rawValue: ModelCatalog.defaultModelID(for: .cropText),
                ModelRole.inpaint.rawValue: ModelCatalog.defaultModelID(for: .inpaint),
                ModelRole.voiceActivity.rawValue: ModelCatalog.defaultModelID(for: .voiceActivity),
                ModelRole.speakers.rawValue: ModelCatalog.defaultModelID(for: .speakers),
                ModelRole.wordTimes.rawValue: ModelCatalog.defaultModelID(for: .wordTimes),
            ],
            secondTextRegionsModel: "",
            mlxResidentBudgetMB: 0,
            mlxWiredLimitEnabled: true,
            mlxMetalCacheLimitMB: 0,
            mlxCacheClearIntervalPages: 8,
            mlxWarmImportsEnabled: true,
            coreMLComputeUnits: .all,
            coreMLEPCacheEnabled: true,
            visionRecognitionLevel: .accurate,
            visionUsesLanguageCorrection: true,
            visionMinimumTextHeight: 0.0,
            visionCustomWordsLimit: 500,
            whisperVADThreshold: 0.50,
            speechMaxSegmentSeconds: 20.0,
            speakerMergeThreshold: 0.60,
            vlmMaxTokens: 4096,
            vlmBatchSize: 2,
            translationTemperature: 0.0,
            translationTopP: 1.0,
            translationRepetitionPenalty: 1.0,
            translationPrefixCacheEnabled: true,
            translationSpeculativeDraftTokens: 3,
            textRegionScoreThreshold: 0.35,
            inpaintMaskDilatePixels: 0,
            enableLocalMCPServer: false,
            diagnosticLogMaxAgeDays: 14,
            diagnosticLogMaxSizeMB: 5
        )
    }

    public static func resetting(
        scope: ConfigUndoScope,
        from current: AppSettingsSnapshot,
        memoryGB: Int = HardwareProfile.detect().memoryGB
    ) -> AppSettingsSnapshot {
        let def = factoryDefaultSnapshot(preservingPathsFrom: current, memoryGB: memoryGB)
        var next = current
        switch scope {
        case .allSettings:
            return def
        case .general:
            next.appLanguage = def.appLanguage
            next.hotKeyPreset = def.hotKeyPreset
            next.customHotKey = def.customHotKey
            next.colorPickerHotKey = def.colorPickerHotKey
            next.scrollCaptureHotKey = def.scrollCaptureHotKey
            next.meetingRecordingHotKey = def.meetingRecordingHotKey
            next.showRecordingDot = def.showRecordingDot
            next.playSound = def.playSound
            next.colorCopyFormat = def.colorCopyFormat
            next.scrollCaptureIncludeShadow = def.scrollCaptureIncludeShadow
            next.scrollCaptureOutputDir = def.scrollCaptureOutputDir
            next.scrollCaptureAutoOCR = def.scrollCaptureAutoOCR
            next.scrollCaptureExportFormats = def.scrollCaptureExportFormats
            next.autoCheckAppUpdates = def.autoCheckAppUpdates
            next.autoDownloadAppUpdates = def.autoDownloadAppUpdates
        case .appearance:
            next.appAppearanceMode = def.appAppearanceMode
            next.buttonHoverStyle = def.buttonHoverStyle
            next.popoverWidgets = def.popoverWidgets
            next.litePopoverWidgets = def.litePopoverWidgets
            next.popoverCustomWidth = def.popoverCustomWidth
            next.popoverCustomHeight = def.popoverCustomHeight
            next.litePopoverCustomWidth = def.litePopoverCustomWidth
            next.litePopoverCustomHeight = def.litePopoverCustomHeight
            next.popoverWidgetSizes = def.popoverWidgetSizes
            next.litePopoverWidgetSizes = def.litePopoverWidgetSizes
            next.popoverWidgetSpans = def.popoverWidgetSpans
            next.litePopoverWidgetSpans = def.litePopoverWidgetSpans
        case .ocr:
            next.routingMode = def.routingMode
            next.freezeScreenOnCapture = def.freezeScreenOnCapture
            next.computeDeviceMode = def.computeDeviceMode
            next.mlxIdleTimeoutMinutes = def.mlxIdleTimeoutMinutes
            next.prewarmMLXOnLaunch = def.prewarmMLXOnLaunch
            next.batchFormats = def.batchFormats
            next.batchEngineMode = def.batchEngineMode
            next.batchUseCustomOutputDir = def.batchUseCustomOutputDir
            next.batchCustomOutputDir = def.batchCustomOutputDir
        case .translation:
            next.translationEngine = def.translationEngine
            next.translationTargetLang = def.translationTargetLang
            next.autoTranslateScreenshot = def.autoTranslateScreenshot
            next.copyTranslationToClipboard = def.copyTranslationToClipboard
            next.batchTranslateEnabled = def.batchTranslateEnabled
            next.subtitleTranslateMode = def.subtitleTranslateMode
            next.translationPersona = def.translationPersona
            next.customPersonaPrompt = def.customPersonaPrompt
            next.customAPIBaseURL = def.customAPIBaseURL
            next.customAPIModel = def.customAPIModel
            next.translationMemoryEnabled = def.translationMemoryEnabled
            next.comicSFXStrategy = def.comicSFXStrategy
            next.comicVerticalTypesetting = def.comicVerticalTypesetting
            next.comicPDFCompressionEnabled = def.comicPDFCompressionEnabled
            next.translationSpeculativeDecoding = def.translationSpeculativeDecoding
        case .subtitle:
            next.subtitleModel = def.subtitleModel
            next.subtitleLanguage = def.subtitleLanguage
            next.subtitleFormats = def.subtitleFormats
            next.subtitleAutoStartOnDrop = def.subtitleAutoStartOnDrop
            next.subtitleUseCustomOutputDir = def.subtitleUseCustomOutputDir
            next.subtitleCustomOutputDir = def.subtitleCustomOutputDir
            next.subtitleCustomHotwords = def.subtitleCustomHotwords
            next.subtitlePhoneticCorrectionEnabled = def.subtitlePhoneticCorrectionEnabled
            next.subtitleLLMProofreadMode = def.subtitleLLMProofreadMode
            next.subtitleProofreadProvider = def.subtitleProofreadProvider
            next.selectedProofreadModel = def.selectedProofreadModel
            next.subtitleSpeakerLabels = def.subtitleSpeakerLabels
            next.subtitleSpeakerCount = def.subtitleSpeakerCount
            next.meetingRecordingMode = def.meetingRecordingMode
            next.meetingCaptureSystemAudio = def.meetingCaptureSystemAudio
            next.meetingCaptureMicrophone = def.meetingCaptureMicrophone
            next.meetingAutoTranscribe = def.meetingAutoTranscribe
            next.meetingOutputDir = def.meetingOutputDir
        case .models:
            next.selectedVLMModel = def.selectedVLMModel
            next.selectedLayoutModel = def.selectedLayoutModel
            next.selectedTranslationModel = def.selectedTranslationModel
            next.extraModelSelections = def.extraModelSelections
            next.secondTextRegionsModel = def.secondTextRegionsModel
            next.useHFMirror = def.useHFMirror
        case .lan:
            next.lanWebEnabled = def.lanWebEnabled
            next.lanWebPort = def.lanWebPort
            next.lanWebOutputDir = def.lanWebOutputDir
            next.lanShowQRCode = def.lanShowQRCode
            next.lanRequireAccessCode = def.lanRequireAccessCode
        case .advanced:
            next.mlxResidentBudgetMB = def.mlxResidentBudgetMB
            next.mlxWiredLimitEnabled = def.mlxWiredLimitEnabled
            next.mlxMetalCacheLimitMB = def.mlxMetalCacheLimitMB
            next.mlxCacheClearIntervalPages = def.mlxCacheClearIntervalPages
            next.mlxWarmImportsEnabled = def.mlxWarmImportsEnabled
            next.coreMLComputeUnits = def.coreMLComputeUnits
            next.coreMLEPCacheEnabled = def.coreMLEPCacheEnabled
            next.visionRecognitionLevel = def.visionRecognitionLevel
            next.visionUsesLanguageCorrection = def.visionUsesLanguageCorrection
            next.visionMinimumTextHeight = def.visionMinimumTextHeight
            next.visionCustomWordsLimit = def.visionCustomWordsLimit
            next.whisperVADThreshold = def.whisperVADThreshold
            next.speechMaxSegmentSeconds = def.speechMaxSegmentSeconds
            next.speakerMergeThreshold = def.speakerMergeThreshold
            next.vlmMaxTokens = def.vlmMaxTokens
            next.vlmBatchSize = def.vlmBatchSize
            next.translationTemperature = def.translationTemperature
            next.translationTopP = def.translationTopP
            next.translationRepetitionPenalty = def.translationRepetitionPenalty
            next.translationPrefixCacheEnabled = def.translationPrefixCacheEnabled
            next.translationSpeculativeDraftTokens = def.translationSpeculativeDraftTokens
            next.textRegionScoreThreshold = def.textRegionScoreThreshold
            next.inpaintMaskDilatePixels = def.inpaintMaskDilatePixels
        case .advancedMLX:
            next.mlxResidentBudgetMB = def.mlxResidentBudgetMB
            next.mlxWiredLimitEnabled = def.mlxWiredLimitEnabled
            next.mlxMetalCacheLimitMB = def.mlxMetalCacheLimitMB
            next.mlxCacheClearIntervalPages = def.mlxCacheClearIntervalPages
            next.mlxWarmImportsEnabled = def.mlxWarmImportsEnabled
        case .advancedCoreML:
            next.coreMLComputeUnits = def.coreMLComputeUnits
            next.coreMLEPCacheEnabled = def.coreMLEPCacheEnabled
        case .advancedVision:
            next.visionRecognitionLevel = def.visionRecognitionLevel
            next.visionUsesLanguageCorrection = def.visionUsesLanguageCorrection
            next.visionMinimumTextHeight = def.visionMinimumTextHeight
            next.visionCustomWordsLimit = def.visionCustomWordsLimit
        case .advancedSpeech:
            next.whisperVADThreshold = def.whisperVADThreshold
            next.speechMaxSegmentSeconds = def.speechMaxSegmentSeconds
            next.speakerMergeThreshold = def.speakerMergeThreshold
        case .advancedVLM:
            next.vlmMaxTokens = def.vlmMaxTokens
            next.vlmBatchSize = def.vlmBatchSize
        case .advancedTranslationModel:
            next.translationTemperature = def.translationTemperature
            next.translationTopP = def.translationTopP
            next.translationRepetitionPenalty = def.translationRepetitionPenalty
            next.translationPrefixCacheEnabled = def.translationPrefixCacheEnabled
            next.translationSpeculativeDraftTokens = def.translationSpeculativeDraftTokens
        case .advancedTextRegions:
            next.textRegionScoreThreshold = def.textRegionScoreThreshold
        case .advancedInpaint:
            next.inpaintMaskDilatePixels = def.inpaintMaskDilatePixels
        case .diagnostics:
            next.enableLocalMCPServer = def.enableLocalMCPServer
            next.diagnosticLogMaxAgeDays = def.diagnosticLogMaxAgeDays
            next.diagnosticLogMaxSizeMB = def.diagnosticLogMaxSizeMB
        }
        return next
    }

    @discardableResult
    public func applySnapshot(
        _ s: AppSettingsSnapshot,
        preservingUnwritablePaths: Bool,
        pathValidator: (String) -> Bool = SettingsBackupCodec.isPathUsableOnCurrentMac
    ) -> [String] {
        withoutRecordingUndo {
            appLanguage = s.appLanguage
            appAppearanceMode = s.appAppearanceMode
            buttonHoverStyle = s.buttonHoverStyle

            routingMode = s.routingMode
            freezeScreenOnCapture = s.freezeScreenOnCapture ?? true
            computeDeviceMode = s.computeDeviceMode
            mlxIdleTimeoutMinutes = s.mlxIdleTimeoutMinutes
            prewarmMLXOnLaunch = s.prewarmMLXOnLaunch
            translationSpeculativeDecoding = s.translationSpeculativeDecoding ?? false
            if !s.selectedVLMModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                selectedVLMModel = s.selectedVLMModel
            }
            selectedLayoutModel = s.selectedLayoutModel

            hotKeyPreset = s.hotKeyPreset
            customHotKey = s.customHotKey
            colorPickerHotKey = s.colorPickerHotKey
            scrollCaptureHotKey = s.scrollCaptureHotKey
            if let hotKey = s.meetingRecordingHotKey { meetingRecordingHotKey = hotKey }
            if let showDot = s.showRecordingDot { showRecordingDot = showDot }
            playSound = s.playSound

            if !s.popoverWidgets.isEmpty { popoverWidgets = s.popoverWidgets }
            if !s.litePopoverWidgets.isEmpty {
                let filtered = s.litePopoverWidgets.filter(\.isLiteSupported)
                if !filtered.isEmpty { litePopoverWidgets = filtered }
            }
            popoverCustomWidth = s.popoverCustomWidth
            popoverCustomHeight = s.popoverCustomHeight
            litePopoverCustomWidth = s.litePopoverCustomWidth
            litePopoverCustomHeight = s.litePopoverCustomHeight
            popoverWidgetSizes = s.popoverWidgetSizes
            litePopoverWidgetSizes = s.litePopoverWidgetSizes
            popoverWidgetSpans = s.popoverWidgetSpans
            litePopoverWidgetSpans = s.litePopoverWidgetSpans

            colorCopyFormat = s.colorCopyFormat
            scrollCaptureIncludeShadow = s.scrollCaptureIncludeShadow
            scrollCaptureAutoOCR = s.scrollCaptureAutoOCR
            if !s.scrollCaptureExportFormats.isEmpty {
                scrollCaptureExportFormats = Set(s.scrollCaptureExportFormats)
            }

            meetingRecordingMode = s.meetingRecordingMode
            meetingCaptureSystemAudio = s.meetingCaptureSystemAudio
            meetingCaptureMicrophone = s.meetingCaptureMicrophone
            meetingAutoTranscribe = s.meetingAutoTranscribe ?? true
            subtitleSpeakerLabels = s.subtitleSpeakerLabels ?? false
            subtitleSpeakerCount = max(0, s.subtitleSpeakerCount ?? 0)

            if !s.batchFormats.isEmpty { batchFormats = Set(s.batchFormats) }
            batchEngineMode = s.batchEngineMode
            batchUseCustomOutputDir = s.batchUseCustomOutputDir

            if !s.subtitleModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                subtitleModel = s.subtitleModel
            }
            subtitleLanguage = s.subtitleLanguage
            if !s.subtitleFormats.isEmpty { subtitleFormats = Set(s.subtitleFormats) }
            subtitleAutoStartOnDrop = s.subtitleAutoStartOnDrop
            subtitleUseCustomOutputDir = s.subtitleUseCustomOutputDir

            subtitleCustomHotwords = s.subtitleCustomHotwords
            subtitlePhoneticCorrectionEnabled = s.subtitlePhoneticCorrectionEnabled
            subtitleLLMProofreadMode = s.subtitleLLMProofreadMode
            subtitleProofreadProvider = s.subtitleProofreadProvider
            selectedProofreadModel = s.selectedProofreadModel

            translationEngine = s.translationEngine
            translationTargetLang = s.translationTargetLang
            if !s.selectedTranslationModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                selectedTranslationModel = s.selectedTranslationModel
            }
            autoTranslateScreenshot = s.autoTranslateScreenshot
            copyTranslationToClipboard = s.copyTranslationToClipboard
            batchTranslateEnabled = s.batchTranslateEnabled
            subtitleTranslateMode = s.subtitleTranslateMode
            translationPersona = s.translationPersona
            customPersonaPrompt = s.customPersonaPrompt
            if !s.customAPIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                customAPIBaseURL = s.customAPIBaseURL
            }
            if !s.customAPIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                customAPIModel = s.customAPIModel
            }
            translationMemoryEnabled = s.translationMemoryEnabled

            for (key, value) in s.extraModelSelections ?? [:] {
                if let role = ModelRole(rawValue: key) { setSelectedModelID(value, for: role) }
            }

            if let second = s.secondTextRegionsModel { secondTextRegionsModel = second }

            comicSFXStrategy = s.comicSFXStrategy
            comicVerticalTypesetting = s.comicVerticalTypesetting
            comicPDFCompressionEnabled = s.comicPDFCompressionEnabled

            lanWebEnabled = s.lanWebEnabled
            if s.lanWebPort > 0 { lanWebPort = s.lanWebPort }
            lanShowQRCode = s.lanShowQRCode
            if let required = s.lanRequireAccessCode { lanRequireAccessCode = required }
            useHFMirror = s.useHFMirror

            autoCheckAppUpdates = s.autoCheckAppUpdates
            autoDownloadAppUpdates = s.autoDownloadAppUpdates

            // Advanced framework-layer tuning (nil in older backups keeps current value)
            if let v = s.mlxResidentBudgetMB { mlxResidentBudgetMB = v }
            if let v = s.mlxWiredLimitEnabled { mlxWiredLimitEnabled = v }
            if let v = s.mlxMetalCacheLimitMB { mlxMetalCacheLimitMB = v }
            if let v = s.mlxCacheClearIntervalPages { mlxCacheClearIntervalPages = v }
            if let v = s.mlxWarmImportsEnabled { mlxWarmImportsEnabled = v }
            if let v = s.coreMLComputeUnits { coreMLComputeUnits = v }
            if let v = s.coreMLEPCacheEnabled { coreMLEPCacheEnabled = v }
            if let v = s.visionRecognitionLevel { visionRecognitionLevel = v }
            if let v = s.visionUsesLanguageCorrection { visionUsesLanguageCorrection = v }
            if let v = s.visionMinimumTextHeight { visionMinimumTextHeight = v }
            if let v = s.visionCustomWordsLimit { visionCustomWordsLimit = v }
            if let v = s.whisperVADThreshold { whisperVADThreshold = v }
            if let v = s.speechMaxSegmentSeconds { speechMaxSegmentSeconds = v }
            if let v = s.speakerMergeThreshold { speakerMergeThreshold = v }

            // Advanced model-layer overrides
            if let v = s.vlmMaxTokens { vlmMaxTokens = v }
            if let v = s.vlmBatchSize { vlmBatchSize = v }
            if let v = s.translationTemperature { translationTemperature = v }
            if let v = s.translationTopP { translationTopP = v }
            if let v = s.translationRepetitionPenalty { translationRepetitionPenalty = v }
            if let v = s.translationPrefixCacheEnabled { translationPrefixCacheEnabled = v }
            if let v = s.translationSpeculativeDraftTokens { translationSpeculativeDraftTokens = v }
            if let v = s.textRegionScoreThreshold { textRegionScoreThreshold = v }
            if let v = s.inpaintMaskDilatePixels { inpaintMaskDilatePixels = v }
            if let v = s.enableLocalMCPServer { enableLocalMCPServer = v }
            if let v = s.diagnosticLogMaxAgeDays { diagnosticLogMaxAgeDays = v }
            if let v = s.diagnosticLogMaxSizeMB { diagnosticLogMaxSizeMB = v }

            var skippedPaths: [String] = []
            let pathAssignments: [(String, (String) -> Void)] = [
                (s.scrollCaptureOutputDir, { self.scrollCaptureOutputDir = $0 }),
                (s.meetingOutputDir, { self.meetingOutputDir = $0 }),
                (s.batchCustomOutputDir, { self.batchCustomOutputDir = $0 }),
                (s.subtitleCustomOutputDir, { self.subtitleCustomOutputDir = $0 }),
                (s.lanWebOutputDir, { self.lanWebOutputDir = $0 }),
                (s.ocrBasePath, { self.ocrBasePath = $0 }),
                (s.transcribeBasePath, { self.transcribeBasePath = $0 }),
            ]
            for (candidate, setter) in pathAssignments {
                if !preservingUnwritablePaths || pathValidator(candidate) {
                    setter(candidate)
                } else if !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    skippedPaths.append(candidate)
                }
            }
            return skippedPaths
        }
    }

    public func exportBackupData(
        edition: String,
        appVersion: String,
        glossaryStore: GlossaryStore? = nil,
        lexiconStore: LexiconStore? = nil,
        includeGlossariesAndPresets: Bool = true
    ) throws -> Data {
        flushPendingWrites()
        let envelope = SettingsBackupEnvelope(
            appEdition: edition,
            appVersion: appVersion,
            snapshot: makeSnapshot(),
            glossaries: includeGlossariesAndPresets ? glossaryStore?.profiles : nil,
            termQuickPresets: nil,
            lexiconSelection: includeGlossariesAndPresets ? lexiconStore?.selection : nil,
            lexiconPresets: includeGlossariesAndPresets ? lexiconStore?.scenePresets : nil
        )
        return try SettingsBackupCodec.encodeBackup(envelope: envelope)
    }

    public func importBackupData(
        _ data: Data,
        glossaryStore: GlossaryStore? = nil,
        lexiconStore: LexiconStore? = nil,
        pathValidator: (String) -> Bool = SettingsBackupCodec.isPathUsableOnCurrentMac
    ) throws -> SettingsBackupImportResult {
        let envelope = try SettingsBackupCodec.decodeBackup(from: data)
        let s = envelope.snapshot
        let skippedPaths = applySnapshot(s, preservingUnwritablePaths: true, pathValidator: pathValidator)

        var glossaryCount = 0
        if let importedGlossaries = envelope.glossaries, let glossaryStore {
            glossaryCount = glossaryStore.mergeImportedProfiles(importedGlossaries)
        }
        var presetCount = 0
        if let lexiconStore {
            var presets = envelope.lexiconPresets ?? []
            for legacy in envelope.termQuickPresets ?? [] where !presets.contains(where: { $0.name == legacy.name }) {
                presets.append(ScenePreset(id: legacy.id, name: legacy.name, sessionTerms: legacy.terms))
            }
            presetCount = presets.count
            lexiconStore.importBackup(selection: envelope.lexiconSelection, presets: presets)
        }

        return SettingsBackupImportResult(
            restoredFieldCount: s.fieldCount - skippedPaths.count,
            importedGlossaryCount: glossaryCount,
            importedPresetCount: presetCount,
            skippedUnwritablePaths: skippedPaths,
            sourceEdition: envelope.appEdition,
            sourceVersion: envelope.appVersion
        )
    }
}
