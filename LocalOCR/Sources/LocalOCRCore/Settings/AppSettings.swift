import Foundation
import Observation

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let ocrBasePath = "localocr.ocrBasePath"
        static let routingMode = "localocr.routingMode"
        static let freezeScreenOnCapture = "localocr.freezeScreenOnCapture"
        static let mlxIdleTimeoutMinutes = "localocr.mlxIdleTimeoutMinutes"
        static let hotKeyPreset = "localocr.hotKeyPreset"
        static let playSound = "localocr.playSound"
        static let selectedVLMModel = "localocr.selectedVLMModel"
        static let selectedLayoutModel = "localocr.selectedLayoutModel"
        static let prewarmMLXOnLaunch = "localocr.prewarmMLXOnLaunch"
        static let translationSpeculativeDecoding = "localocr.translationSpeculativeDecoding"
        static let lanWebEnabled = "localocr.lanWebEnabled"
        static let lanWebPort = "localocr.lanWebPort"
        static let lanWebOutputDir = "localocr.lanWebOutputDir"
        static let lanShowQRCode = "localocr.lanShowQRCode"
        static let lanAccessCode = "localocr.lanAccessCode"
        static let lanRequireAccessCode = "localocr.lanRequireAccessCode"
        static let useHFMirror = "localocr.useHFMirror"
        static let hasCompletedOnboarding = "localocr.hasCompletedOnboarding"
        static let batchFormats = "localocr.batchFormats"
        static let batchEngineMode = "localocr.batchEngineMode"
        static let batchUseCustomOutputDir = "localocr.batchUseCustomOutputDir"
        static let batchCustomOutputDir = "localocr.batchCustomOutputDir"
        static let transcribeBasePath = "localocr.transcribeBasePath"
        static let subtitleModel = "localocr.subtitleModel"
        static let selectedWordTimesModel = "localocr.selectedWordTimesModel"
        static let subtitleLanguage = "localocr.subtitleLanguage"
        static let subtitleFormats = "localocr.subtitleFormats"
        static let subtitleAutoStartOnDrop = "localocr.subtitleAutoStartOnDrop"
        static let subtitleUseCustomOutputDir = "localocr.subtitleUseCustomOutputDir"
        static let subtitleCustomOutputDir = "localocr.subtitleCustomOutputDir"
        static let translationEngine = "localocr.translationEngine"
        static let translationTargetLang = "localocr.translationTargetLang"
        static let selectedTranslationModel = "localocr.selectedTranslationModel"
        static let autoTranslateScreenshot = "localocr.autoTranslateScreenshot"
        static let copyTranslationToClipboard = "localocr.copyTranslationToClipboard"
        static let batchTranslateEnabled = "localocr.batchTranslateEnabled"
        static let subtitleTranslateMode = "localocr.subtitleTranslateMode"
        static let translationPersona = "localocr.translationPersona"
        static let customPersonaPrompt = "localocr.customPersonaPrompt"
        static let customAPIBaseURL = "localocr.customAPIBaseURL"
        static let customAPIModel = "localocr.customAPIModel"
        static let translationMemoryEnabled = "localocr.translationMemoryEnabled"
        static let comicSFXStrategy = "localocr.comicSFXStrategy"
        static let comicVerticalTypesetting = "localocr.comicVerticalTypesetting"
        static let comicPDFCompressionEnabled = "localocr.comicPDFCompressionEnabled"
        static let dismissedUpgradeIDs = "localocr.dismissedUpgradeIDs"
        static let lastModelUpdateCheckTime = "localocr.lastModelUpdateCheckTime"
        static let computeDeviceMode = "localocr.computeDeviceMode"
        static let appLanguage = "localocr.appLanguage"
        static let customHotKey = "localocr.customHotKey"
        static let popoverWidgets = "localocr.popoverWidgets"
        static let litePopoverWidgets = "localocr.litePopoverWidgets"
        static let popoverCustomWidth = "localocr.popoverCustomWidth"
        static let popoverCustomHeight = "localocr.popoverCustomHeight"
        static let litePopoverCustomWidth = "localocr.litePopoverCustomWidth"
        static let litePopoverCustomHeight = "localocr.litePopoverCustomHeight"
        static let popoverWidgetSizes = "localocr.popoverWidgetSizes"
        static let litePopoverWidgetSizes = "localocr.litePopoverWidgetSizes"
        static let popoverWidgetSpans = "localocr.popoverWidgetSpans"
        static let litePopoverWidgetSpans = "localocr.litePopoverWidgetSpans"
        static let colorPickerHotKey = "localocr.colorPickerHotKey"
        static let scrollCaptureHotKey = "localocr.scrollCaptureHotKey"
        static let meetingRecordingHotKey = "localocr.meetingRecordingHotKey"
        static let showRecordingDot = "localocr.showRecordingDot"
        static let colorCopyFormat = "localocr.colorCopyFormat"
        static let scrollCaptureIncludeShadow = "localocr.scrollCaptureIncludeShadow"
        static let scrollCaptureOutputDir = "localocr.scrollCaptureOutputDir"
        static let scrollCaptureAutoOCR = "localocr.scrollCaptureAutoOCR"
        static let scrollCaptureExportFormats = "localocr.scrollCaptureExportFormats"
        static let meetingRecordingMode = "localocr.meetingRecordingMode"
        static let meetingCaptureSystemAudio = "localocr.meetingCaptureSystemAudio"
        static let meetingCaptureMicrophone = "localocr.meetingCaptureMicrophone"
        static let meetingAutoTranscribe = "localocr.meetingAutoTranscribe"
        static let selectedTextRegionsModel = "localocr.selectedTextRegionsModel"
        static let selectedCropTextModel = "localocr.selectedCropTextModel"
        static let secondTextRegionsModel = "localocr.secondTextRegionsModel"
        static let selectedInpaintModel = "localocr.selectedInpaintModel"
        static let selectedVADModel = "localocr.selectedVADModel"
        static let selectedSpeakersModel = "localocr.selectedSpeakersModel"
        static let subtitleSpeakerLabels = "localocr.subtitleSpeakerLabels"
        static let subtitleSpeakerCount = "localocr.subtitleSpeakerCount"
        static let previousModelByRole = "localocr.previousModelByRole"
        static let meetingOutputDir = "localocr.meetingOutputDir"
        static let appAppearanceMode = "localocr.appAppearanceMode"
        static let buttonHoverStyle = "localocr.buttonHoverStyle"
        static let autoCheckAppUpdates = "localocr.autoCheckAppUpdates"
        static let autoDownloadAppUpdates = "localocr.autoDownloadAppUpdates"
        static let lastAppUpdateCheckTime = "localocr.lastAppUpdateCheckTime"
        static let skippedAppUpdateVersion = "localocr.skippedAppUpdateVersion"
        static let subtitleCustomHotwords = "localocr.subtitleCustomHotwords"
        static let subtitlePhoneticCorrectionEnabled = "localocr.subtitlePhoneticCorrectionEnabled"
        static let subtitleLLMProofreadMode = "localocr.subtitleLLMProofreadMode"
        static let subtitleProofreadProvider = "localocr.subtitleProofreadProvider"
        static let selectedProofreadModel = "localocr.selectedProofreadModel"
        // Advanced framework-layer tuning
        static let mlxResidentBudgetMB = "localocr.mlxResidentBudgetMB"
        static let mlxWiredLimitEnabled = "localocr.mlxWiredLimitEnabled"
        static let mlxMetalCacheLimitMB = "localocr.mlxMetalCacheLimitMB"
        static let mlxCacheClearIntervalPages = "localocr.mlxCacheClearIntervalPages"
        static let mlxWarmImportsEnabled = "localocr.mlxWarmImportsEnabled"
        static let coreMLComputeUnits = "localocr.coreMLComputeUnits"
        static let coreMLEPCacheEnabled = "localocr.coreMLEPCacheEnabled"
        static let visionRecognitionLevel = "localocr.visionRecognitionLevel"
        static let visionUsesLanguageCorrection = "localocr.visionUsesLanguageCorrection"
        static let visionMinimumTextHeight = "localocr.visionMinimumTextHeight"
        static let visionCustomWordsLimit = "localocr.visionCustomWordsLimit"
        static let whisperVADThreshold = "localocr.whisperVADThreshold"
        static let speechMaxSegmentSeconds = "localocr.speechMaxSegmentSeconds"
        static let speakerMergeThreshold = "localocr.speakerMergeThreshold"
        // Advanced model-layer overrides
        static let vlmMaxTokens = "localocr.vlmMaxTokens"
        static let vlmBatchSize = "localocr.vlmBatchSize"
        static let translationTemperature = "localocr.translationTemperature"
        static let translationTopP = "localocr.translationTopP"
        static let translationRepetitionPenalty = "localocr.translationRepetitionPenalty"
        static let translationPrefixCacheEnabled = "localocr.translationPrefixCacheEnabled"
        static let translationSpeculativeDraftTokens = "localocr.translationSpeculativeDraftTokens"
        static let textRegionScoreThreshold = "localocr.textRegionScoreThreshold"
        static let inpaintMaskDilatePixels = "localocr.inpaintMaskDilatePixels"
        // Diagnostics & local read-only MCP
        static let enableLocalMCPServer = "localocr.enableLocalMCPServer"
        static let diagnosticLogMaxAgeDays = "localocr.diagnosticLogMaxAgeDays"
        static let diagnosticLogMaxSizeMB = "localocr.diagnosticLogMaxSizeMB"
    }

    nonisolated public static let defaultVLMModel = "mlx-community/PaddleOCR-VL-1.6-5bit"
    nonisolated public static let defaultLayoutModel = "HashNuke/pp-doclayout-v3-mlx"
    /// The whisper.cpp model: installed with the subtitle tools, and the model a job falls back to.
    nonisolated public static let defaultWhisperModel = "ggml-large-v3-turbo-q5_0.bin"
    /// The model new installs transcribe with, once it is installed (until then, the whisper.cpp model).
    nonisolated public static let defaultTranscribeModel = "mlx-community/Qwen3-ASR-0.6B-8bit"
    nonisolated public static let defaultTranslationModel = "mlx-community/HY-MT1.5-1.8B-4bit"

    private let defaults: UserDefaults

    /// Debounce window (ms) for continuous high-frequency settings (sliders, popover resize drags).
    /// Defaults to 150ms for `UserDefaults.standard` and 0ms for isolated test suites.
    @ObservationIgnored public var persistenceDebounceMilliseconds: Int
    @ObservationIgnored private var pendingDebouncedWrites: [String: () -> Void] = [:]
    @ObservationIgnored private var debounceFlushTask: Task<Void, Never>?

    /// Fired when a user-facing setting mutates outside `withoutRecordingUndo`.
    @ObservationIgnored public var onSettingMutated: ((_ key: String) -> Void)?
    @ObservationIgnored private var undoSuppressionDepth = 0

    private func persistDebounced(key: String, write: @escaping () -> Void) {
        guard persistenceDebounceMilliseconds > 0 else {
            write()
            return
        }
        pendingDebouncedWrites[key] = write
        debounceFlushTask?.cancel()
        let delayMs = persistenceDebounceMilliseconds
        debounceFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            self?.flushPendingWrites()
        }
    }

    public func flushPendingWrites() {
        debounceFlushTask?.cancel()
        debounceFlushTask = nil
        guard !pendingDebouncedWrites.isEmpty else { return }
        let writes = pendingDebouncedWrites
        pendingDebouncedWrites.removeAll()
        for write in writes.values {
            write()
        }
    }

    public func withoutRecordingUndo<T>(_ body: () throws -> T) rethrows -> T {
        undoSuppressionDepth += 1
        defer { undoSuppressionDepth -= 1 }
        return try body()
    }

    private func notifySettingChanged(_ key: String) {
        if undoSuppressionDepth == 0 {
            onSettingMutated?(key)
        }
    }

    public var ocrBasePath: String {
        didSet { defaults.set(ocrBasePath, forKey: Keys.ocrBasePath); notifySettingChanged("ocrBasePath") }
    }

    public var routingMode: RoutingMode {
        didSet { defaults.set(routingMode.rawValue, forKey: Keys.routingMode); notifySettingChanged("routingMode") }
    }

    /// Freeze all displays with ScreenCaptureKit at T=0 so dropdown menus and tooltips stay visible.
    public var freezeScreenOnCapture: Bool {
        didSet { defaults.set(freezeScreenOnCapture, forKey: Keys.freezeScreenOnCapture); notifySettingChanged("freezeScreenOnCapture") }
    }

    /// 0 means never auto-unload
    public var mlxIdleTimeoutMinutes: Int {
        didSet { defaults.set(mlxIdleTimeoutMinutes, forKey: Keys.mlxIdleTimeoutMinutes); notifySettingChanged("mlxIdleTimeoutMinutes") }
    }

    public var hotKeyPreset: HotKeyPreset {
        didSet { defaults.set(hotKeyPreset.rawValue, forKey: Keys.hotKeyPreset); notifySettingChanged("hotKeyPreset") }
    }

    public var playSound: Bool {
        didSet { defaults.set(playSound, forKey: Keys.playSound); notifySettingChanged("playSound") }
    }

    public var selectedVLMModel: String {
        didSet { defaults.set(selectedVLMModel, forKey: Keys.selectedVLMModel); notifySettingChanged("selectedVLMModel") }
    }

    /// Empty string disables layout cropping (fullpage mode)
    public var selectedLayoutModel: String {
        didSet { defaults.set(selectedLayoutModel, forKey: Keys.selectedLayoutModel); notifySettingChanged("selectedLayoutModel") }
    }

    public var prewarmMLXOnLaunch: Bool {
        didSet { defaults.set(prewarmMLXOnLaunch, forKey: Keys.prewarmMLXOnLaunch); notifySettingChanged("prewarmMLXOnLaunch") }
    }

    /// Use the installed 1.8B sibling of a larger Hy-MT model as a speculative-decoding draft (experimental).
    public var translationSpeculativeDecoding: Bool {
        didSet { defaults.set(translationSpeculativeDecoding, forKey: Keys.translationSpeculativeDecoding); notifySettingChanged("translationSpeculativeDecoding") }
    }

    public var lanWebEnabled: Bool {
        didSet { defaults.set(lanWebEnabled, forKey: Keys.lanWebEnabled); notifySettingChanged("lanWebEnabled") }
    }

    public var lanWebPort: Int {
        didSet { defaults.set(lanWebPort, forKey: Keys.lanWebPort); notifySettingChanged("lanWebPort") }
    }

    public var lanWebOutputDir: String {
        didSet { defaults.set(lanWebOutputDir, forKey: Keys.lanWebOutputDir); notifySettingChanged("lanWebOutputDir") }
    }

    public var lanShowQRCode: Bool {
        didSet { defaults.set(lanShowQRCode, forKey: Keys.lanShowQRCode); notifySettingChanged("lanShowQRCode") }
    }

    /// Six digits a browser must enter before it can use the LAN page (see `LANAccessGate`).
    public var lanAccessCode: String {
        didSet { defaults.set(lanAccessCode, forKey: Keys.lanAccessCode) }
    }

    /// On by default; off lets anyone on the same Wi-Fi in, as before.
    public var lanRequireAccessCode: Bool {
        didSet { defaults.set(lanRequireAccessCode, forKey: Keys.lanRequireAccessCode); notifySettingChanged("lanRequireAccessCode") }
    }

    public var useHFMirror: Bool {
        didSet { defaults.set(useHFMirror, forKey: Keys.useHFMirror); notifySettingChanged("useHFMirror") }
    }

    public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    public var batchFormats: Set<BatchExportFormat> {
        didSet {
            defaults.set(batchFormats.map(\.rawValue).sorted(), forKey: Keys.batchFormats)
            notifySettingChanged("batchFormats")
        }
    }

    public var batchEngineMode: BatchEngineMode {
        didSet { defaults.set(batchEngineMode.rawValue, forKey: Keys.batchEngineMode); notifySettingChanged("batchEngineMode") }
    }

    public var batchUseCustomOutputDir: Bool {
        didSet { defaults.set(batchUseCustomOutputDir, forKey: Keys.batchUseCustomOutputDir); notifySettingChanged("batchUseCustomOutputDir") }
    }

    public var batchCustomOutputDir: String {
        didSet { defaults.set(batchCustomOutputDir, forKey: Keys.batchCustomOutputDir); notifySettingChanged("batchCustomOutputDir") }
    }

    public var transcribeBasePath: String {
        didSet { defaults.set(transcribeBasePath, forKey: Keys.transcribeBasePath); notifySettingChanged("transcribeBasePath") }
    }

    /// Whether the user (or an install they started) picked the transcription model; until then it follows the default.
    public var hasChosenTranscribeModel: Bool {
        defaults.object(forKey: Keys.subtitleModel) != nil
    }

    /// The aligner that adds word times for speech models that give only text ("" = off).
    public var selectedWordTimesModel: String {
        didSet { defaults.set(selectedWordTimesModel, forKey: Keys.selectedWordTimesModel); notifySettingChanged("selectedWordTimesModel") }
    }

    /// The user switched word timing off (an empty selection that was set, not the empty default).
    public var hasTurnedOffWordTimes: Bool {
        defaults.object(forKey: Keys.selectedWordTimesModel) != nil && selectedWordTimesModel.isEmpty
    }

    public var subtitleModel: String {
        didSet { defaults.set(subtitleModel, forKey: Keys.subtitleModel); notifySettingChanged("subtitleModel") }
    }

    public var subtitleLanguage: SubtitleLanguage {
        didSet { defaults.set(subtitleLanguage.rawValue, forKey: Keys.subtitleLanguage); notifySettingChanged("subtitleLanguage") }
    }

    public var subtitleFormats: Set<SubtitleExportFormat> {
        didSet {
            defaults.set(subtitleFormats.map(\.rawValue).sorted(), forKey: Keys.subtitleFormats)
            notifySettingChanged("subtitleFormats")
        }
    }

    public var subtitleAutoStartOnDrop: Bool {
        didSet { defaults.set(subtitleAutoStartOnDrop, forKey: Keys.subtitleAutoStartOnDrop); notifySettingChanged("subtitleAutoStartOnDrop") }
    }

    public var subtitleUseCustomOutputDir: Bool {
        didSet { defaults.set(subtitleUseCustomOutputDir, forKey: Keys.subtitleUseCustomOutputDir); notifySettingChanged("subtitleUseCustomOutputDir") }
    }

    public var subtitleCustomOutputDir: String {
        didSet { defaults.set(subtitleCustomOutputDir, forKey: Keys.subtitleCustomOutputDir); notifySettingChanged("subtitleCustomOutputDir") }
    }

    public var translationEngine: TranslationEngine {
        didSet { defaults.set(translationEngine.rawValue, forKey: Keys.translationEngine); notifySettingChanged("translationEngine") }
    }

    public var translationTargetLang: TranslationLanguage {
        didSet { defaults.set(translationTargetLang.rawValue, forKey: Keys.translationTargetLang); notifySettingChanged("translationTargetLang") }
    }

    public var selectedTranslationModel: String {
        didSet { defaults.set(selectedTranslationModel, forKey: Keys.selectedTranslationModel); notifySettingChanged("selectedTranslationModel") }
    }

    public var autoTranslateScreenshot: Bool {
        didSet { defaults.set(autoTranslateScreenshot, forKey: Keys.autoTranslateScreenshot); notifySettingChanged("autoTranslateScreenshot") }
    }

    public var copyTranslationToClipboard: Bool {
        didSet { defaults.set(copyTranslationToClipboard, forKey: Keys.copyTranslationToClipboard); notifySettingChanged("copyTranslationToClipboard") }
    }

    public var batchTranslateEnabled: Bool {
        didSet { defaults.set(batchTranslateEnabled, forKey: Keys.batchTranslateEnabled); notifySettingChanged("batchTranslateEnabled") }
    }

    public var subtitleTranslateMode: SubtitleTranslateMode {
        didSet {
            defaults.set(subtitleTranslateMode.rawValue, forKey: Keys.subtitleTranslateMode)
            notifySettingChanged("subtitleTranslateMode")
        }
    }

    public var translationPersona: TranslationPersona {
        didSet { defaults.set(translationPersona.rawValue, forKey: Keys.translationPersona); notifySettingChanged("translationPersona") }
    }

    public var customPersonaPrompt: String {
        didSet { defaults.set(customPersonaPrompt, forKey: Keys.customPersonaPrompt); notifySettingChanged("customPersonaPrompt") }
    }

    public var customAPIBaseURL: String {
        didSet { defaults.set(customAPIBaseURL, forKey: Keys.customAPIBaseURL); notifySettingChanged("customAPIBaseURL") }
    }

    public var customAPIModel: String {
        didSet { defaults.set(customAPIModel, forKey: Keys.customAPIModel); notifySettingChanged("customAPIModel") }
    }

    public var translationMemoryEnabled: Bool {
        didSet { defaults.set(translationMemoryEnabled, forKey: Keys.translationMemoryEnabled); notifySettingChanged("translationMemoryEnabled") }
    }

    public var comicSFXStrategy: ComicSFXStrategy {
        didSet { defaults.set(comicSFXStrategy.rawValue, forKey: Keys.comicSFXStrategy); notifySettingChanged("comicSFXStrategy") }
    }

    public var comicVerticalTypesetting: Bool {
        didSet { defaults.set(comicVerticalTypesetting, forKey: Keys.comicVerticalTypesetting); notifySettingChanged("comicVerticalTypesetting") }
    }

    public var comicPDFCompressionEnabled: Bool {
        didSet { defaults.set(comicPDFCompressionEnabled, forKey: Keys.comicPDFCompressionEnabled); notifySettingChanged("comicPDFCompressionEnabled") }
    }

    public var dismissedUpgradeIDs: Set<String> {
        didSet { defaults.set(Array(dismissedUpgradeIDs).sorted(), forKey: Keys.dismissedUpgradeIDs) }
    }

    public var lastModelUpdateCheckTime: Double {
        didSet { defaults.set(lastModelUpdateCheckTime, forKey: Keys.lastModelUpdateCheckTime) }
    }

    public var computeDeviceMode: ComputeDeviceMode {
        didSet { defaults.set(computeDeviceMode.rawValue, forKey: Keys.computeDeviceMode); notifySettingChanged("computeDeviceMode") }
    }

    public var appLanguage: AppLanguage {
        didSet {
            defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            if isAppInstance { publishLanguage() }
            notifySettingChanged("appLanguage")
        }
    }

    /// Set for the one instance the running app uses; other copies must not change the app's language.
    @ObservationIgnored private var isAppInstance = false

    /// Called once at launch: errors, progress texts and macOS panels follow this instance from here on.
    public func activateForApp() {
        isAppInstance = true
        publishLanguage()
    }

    private func publishLanguage() {
        L10n.setCurrent(appLanguage)
        if let domain = Bundle.main.bundleIdentifier {
            L10n.followInterfaceLanguage(appLanguage, defaults: .standard, domain: domain)
        }
    }

    public var customHotKey: HotKeyBinding? {
        didSet {
            if let customHotKey, let data = try? JSONEncoder().encode(customHotKey) {
                defaults.set(data, forKey: Keys.customHotKey)
            } else {
                defaults.removeObject(forKey: Keys.customHotKey)
            }
            notifySettingChanged("customHotKey")
        }
    }

    public var activeHotKey: HotKeyBinding {
        customHotKey ?? HotKeyBinding.from(preset: hotKeyPreset)
    }

    public var activeHotKeyLabel: String {
        customHotKey?.displayLabel ?? hotKeyPreset.displayLabel
    }

    public var popoverWidgets: [PopoverWidgetID] {
        didSet {
            defaults.set(popoverWidgets.map(\.rawValue), forKey: Keys.popoverWidgets)
            notifySettingChanged("popoverWidgets")
        }
    }

    public var litePopoverWidgets: [PopoverWidgetID] {
        didSet {
            defaults.set(litePopoverWidgets.map(\.rawValue), forKey: Keys.litePopoverWidgets)
            notifySettingChanged("litePopoverWidgets")
        }
    }

    public var popoverCustomWidth: Double {
        didSet {
            let value = popoverCustomWidth
            persistDebounced(key: Keys.popoverCustomWidth) { [defaults] in
                defaults.set(value, forKey: Keys.popoverCustomWidth)
            }
            notifySettingChanged("popoverCustomWidth")
        }
    }

    public var popoverCustomHeight: Double {
        didSet {
            let value = popoverCustomHeight
            persistDebounced(key: Keys.popoverCustomHeight) { [defaults] in
                defaults.set(value, forKey: Keys.popoverCustomHeight)
            }
            notifySettingChanged("popoverCustomHeight")
        }
    }

    public var litePopoverCustomWidth: Double {
        didSet {
            let value = litePopoverCustomWidth
            persistDebounced(key: Keys.litePopoverCustomWidth) { [defaults] in
                defaults.set(value, forKey: Keys.litePopoverCustomWidth)
            }
            notifySettingChanged("litePopoverCustomWidth")
        }
    }

    public var litePopoverCustomHeight: Double {
        didSet {
            let value = litePopoverCustomHeight
            persistDebounced(key: Keys.litePopoverCustomHeight) { [defaults] in
                defaults.set(value, forKey: Keys.litePopoverCustomHeight)
            }
            notifySettingChanged("litePopoverCustomHeight")
        }
    }

    public var popoverWidgetSizes: [String: PopoverWidgetSize] {
        didSet {
            let raw = popoverWidgetSizes.mapValues(\.rawValue)
            defaults.set(raw, forKey: Keys.popoverWidgetSizes)
            notifySettingChanged("popoverWidgetSizes")
        }
    }

    public var litePopoverWidgetSizes: [String: PopoverWidgetSize] {
        didSet {
            let raw = litePopoverWidgetSizes.mapValues(\.rawValue)
            defaults.set(raw, forKey: Keys.litePopoverWidgetSizes)
            notifySettingChanged("litePopoverWidgetSizes")
        }
    }

    public var popoverWidgetSpans: [String: PopoverWidgetSpan] {
        didSet {
            let spans = popoverWidgetSpans
            persistDebounced(key: Keys.popoverWidgetSpans) { [defaults] in
                if let data = try? JSONEncoder().encode(spans) {
                    defaults.set(data, forKey: Keys.popoverWidgetSpans)
                }
            }
            notifySettingChanged("popoverWidgetSpans")
        }
    }

    public var litePopoverWidgetSpans: [String: PopoverWidgetSpan] {
        didSet {
            let spans = litePopoverWidgetSpans
            persistDebounced(key: Keys.litePopoverWidgetSpans) { [defaults] in
                if let data = try? JSONEncoder().encode(spans) {
                    defaults.set(data, forKey: Keys.litePopoverWidgetSpans)
                }
            }
            notifySettingChanged("litePopoverWidgetSpans")
        }
    }

    public var colorPickerHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(colorPickerHotKey) {
                defaults.set(data, forKey: Keys.colorPickerHotKey)
            }
            notifySettingChanged("colorPickerHotKey")
        }
    }

    public var scrollCaptureHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(scrollCaptureHotKey) {
                defaults.set(data, forKey: Keys.scrollCaptureHotKey)
            }
            notifySettingChanged("scrollCaptureHotKey")
        }
    }

    public var meetingRecordingHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(meetingRecordingHotKey) {
                defaults.set(data, forKey: Keys.meetingRecordingHotKey)
            }
            notifySettingChanged("meetingRecordingHotKey")
        }
    }

    /// The red dot on the status bar icon while a meeting is recorded.
    public var showRecordingDot: Bool {
        didSet { defaults.set(showRecordingDot, forKey: Keys.showRecordingDot); notifySettingChanged("showRecordingDot") }
    }

    public var colorCopyFormat: ColorCopyFormat {
        didSet { defaults.set(colorCopyFormat.rawValue, forKey: Keys.colorCopyFormat); notifySettingChanged("colorCopyFormat") }
    }

    public var scrollCaptureIncludeShadow: Bool {
        didSet { defaults.set(scrollCaptureIncludeShadow, forKey: Keys.scrollCaptureIncludeShadow); notifySettingChanged("scrollCaptureIncludeShadow") }
    }

    public var scrollCaptureOutputDir: String {
        didSet { defaults.set(scrollCaptureOutputDir, forKey: Keys.scrollCaptureOutputDir); notifySettingChanged("scrollCaptureOutputDir") }
    }

    public var scrollCaptureAutoOCR: Bool {
        didSet { defaults.set(scrollCaptureAutoOCR, forKey: Keys.scrollCaptureAutoOCR); notifySettingChanged("scrollCaptureAutoOCR") }
    }

    public var scrollCaptureExportFormats: Set<ScrollExportFormat> {
        didSet {
            defaults.set(scrollCaptureExportFormats.map(\.rawValue).sorted(), forKey: Keys.scrollCaptureExportFormats)
            notifySettingChanged("scrollCaptureExportFormats")
        }
    }

    public var scrollCaptureOutputDirectoryURL: URL {
        URL(fileURLWithPath: (scrollCaptureOutputDir as NSString).expandingTildeInPath, isDirectory: true)
    }

    public var meetingRecordingMode: MeetingRecordingMode {
        didSet { defaults.set(meetingRecordingMode.rawValue, forKey: Keys.meetingRecordingMode); notifySettingChanged("meetingRecordingMode") }
    }

    public var meetingCaptureSystemAudio: Bool {
        didSet { defaults.set(meetingCaptureSystemAudio, forKey: Keys.meetingCaptureSystemAudio); notifySettingChanged("meetingCaptureSystemAudio") }
    }

    public var meetingCaptureMicrophone: Bool {
        didSet { defaults.set(meetingCaptureMicrophone, forKey: Keys.meetingCaptureMicrophone); notifySettingChanged("meetingCaptureMicrophone") }
    }

    /// After a meeting recording is saved, queue it for subtitles right away. On by default; the full app only (Lite has no speech recognition).
    public var meetingAutoTranscribe: Bool {
        didSet { defaults.set(meetingAutoTranscribe, forKey: Keys.meetingAutoTranscribe); notifySettingChanged("meetingAutoTranscribe") }
    }

    /// Text region detector for comic and PDF translation ("" = off, lay out by text lines).
    public var selectedTextRegionsModel: String {
        didSet { defaults.set(selectedTextRegionsModel, forKey: Keys.selectedTextRegionsModel); notifySettingChanged("selectedTextRegionsModel") }
    }

    /// Reader for small crops of lettering and handwriting in comics ("" = off: Apple Vision and fine recognition only).
    public var selectedCropTextModel: String {
        didSet { defaults.set(selectedCropTextModel, forKey: Keys.selectedCropTextModel); notifySettingChanged("selectedCropTextModel") }
    }

    /// A second text-region model whose boxes are added to the first's ("" = off, the default).
    public var secondTextRegionsModel: String {
        didSet { defaults.set(secondTextRegionsModel, forKey: Keys.secondTextRegionsModel); notifySettingChanged("secondTextRegionsModel") }
    }

    /// The user turned the crop reader off (as opposed to never having installed one).
    public var hasTurnedOffCropText: Bool {
        defaults.object(forKey: Keys.selectedCropTextModel) != nil && selectedCropTextModel.isEmpty
    }

    /// Inpainting model that erases text from images ("" = off, fill with the background colour).
    public var selectedInpaintModel: String {
        didSet { defaults.set(selectedInpaintModel, forKey: Keys.selectedInpaintModel); notifySettingChanged("selectedInpaintModel") }
    }

    /// Voice activity model run before transcription ("" = off, transcribe everything).
    public var selectedVADModel: String {
        didSet { defaults.set(selectedVADModel, forKey: Keys.selectedVADModel); notifySettingChanged("selectedVADModel") }
    }

    /// Speaker separation model ("" = off).
    public var selectedSpeakersModel: String {
        didSet { defaults.set(selectedSpeakersModel, forKey: Keys.selectedSpeakersModel); notifySettingChanged("selectedSpeakersModel") }
    }

    /// Put "说话人 1：" in front of subtitle lines (meetings and video subtitles). Off by default.
    public var subtitleSpeakerLabels: Bool {
        didSet { defaults.set(subtitleSpeakerLabels, forKey: Keys.subtitleSpeakerLabels); notifySettingChanged("subtitleSpeakerLabels") }
    }

    /// How many people speak, if the user knows (0 = unknown). Only a hint for merging voices.
    public var subtitleSpeakerCount: Int {
        didSet { defaults.set(subtitleSpeakerCount, forKey: Keys.subtitleSpeakerCount); notifySettingChanged("subtitleSpeakerCount") }
    }

    /// For each role (`ModelRole.rawValue`), the model it used before the last update or switch.
    public var previousModelByRole: [String: String] {
        didSet { defaults.set(previousModelByRole, forKey: Keys.previousModelByRole) }
    }

    public var meetingOutputDir: String {
        didSet { defaults.set(meetingOutputDir, forKey: Keys.meetingOutputDir); notifySettingChanged("meetingOutputDir") }
    }

    public var meetingOutputDirectoryURL: URL {
        URL(fileURLWithPath: (meetingOutputDir as NSString).expandingTildeInPath, isDirectory: true)
    }

    public var appAppearanceMode: AppAppearanceMode {
        didSet { defaults.set(appAppearanceMode.rawValue, forKey: Keys.appAppearanceMode); notifySettingChanged("appAppearanceMode") }
    }

    public var buttonHoverStyle: ButtonHoverStyle {
        didSet { defaults.set(buttonHoverStyle.rawValue, forKey: Keys.buttonHoverStyle); notifySettingChanged("buttonHoverStyle") }
    }

    public var autoCheckAppUpdates: Bool {
        didSet { defaults.set(autoCheckAppUpdates, forKey: Keys.autoCheckAppUpdates); notifySettingChanged("autoCheckAppUpdates") }
    }

    public var autoDownloadAppUpdates: Bool {
        didSet { defaults.set(autoDownloadAppUpdates, forKey: Keys.autoDownloadAppUpdates); notifySettingChanged("autoDownloadAppUpdates") }
    }

    public var lastAppUpdateCheckTime: Double {
        didSet { defaults.set(lastAppUpdateCheckTime, forKey: Keys.lastAppUpdateCheckTime) }
    }

    public var skippedAppUpdateVersion: String {
        didSet { defaults.set(skippedAppUpdateVersion, forKey: Keys.skippedAppUpdateVersion) }
    }

    public var subtitleCustomHotwords: String {
        didSet { defaults.set(subtitleCustomHotwords, forKey: Keys.subtitleCustomHotwords); notifySettingChanged("subtitleCustomHotwords") }
    }

    public var subtitlePhoneticCorrectionEnabled: Bool {
        didSet { defaults.set(subtitlePhoneticCorrectionEnabled, forKey: Keys.subtitlePhoneticCorrectionEnabled); notifySettingChanged("subtitlePhoneticCorrectionEnabled") }
    }

    public var subtitleLLMProofreadMode: SubtitleLLMProofreadMode {
        didSet { defaults.set(subtitleLLMProofreadMode.rawValue, forKey: Keys.subtitleLLMProofreadMode); notifySettingChanged("subtitleLLMProofreadMode") }
    }

    public var subtitleProofreadProvider: SubtitleProofreadProvider {
        didSet { defaults.set(subtitleProofreadProvider.rawValue, forKey: Keys.subtitleProofreadProvider); notifySettingChanged("subtitleProofreadProvider") }
    }

    public var selectedProofreadModel: String {
        didSet { defaults.set(selectedProofreadModel, forKey: Keys.selectedProofreadModel); notifySettingChanged("selectedProofreadModel") }
    }

    // MARK: - Advanced Framework-Layer Tuning

    /// 0 = automatic based on Metal max_recommended_working_set_size.
    public var mlxResidentBudgetMB: Int {
        didSet {
            let clamped = min(65536, max(0, mlxResidentBudgetMB))
            if mlxResidentBudgetMB != clamped { mlxResidentBudgetMB = clamped; return }
            defaults.set(clamped, forKey: Keys.mlxResidentBudgetMB)
            notifySettingChanged("mlxResidentBudgetMB")
        }
    }

    public var mlxWiredLimitEnabled: Bool {
        didSet { defaults.set(mlxWiredLimitEnabled, forKey: Keys.mlxWiredLimitEnabled); notifySettingChanged("mlxWiredLimitEnabled") }
    }

    /// 0 = automatic MLX Metal buffer cache limit.
    public var mlxMetalCacheLimitMB: Int {
        didSet {
            let clamped = min(16384, max(0, mlxMetalCacheLimitMB))
            if mlxMetalCacheLimitMB != clamped { mlxMetalCacheLimitMB = clamped; return }
            defaults.set(clamped, forKey: Keys.mlxMetalCacheLimitMB)
            notifySettingChanged("mlxMetalCacheLimitMB")
        }
    }

    public var mlxCacheClearIntervalPages: Int {
        didSet {
            let clamped = min(32, max(1, mlxCacheClearIntervalPages))
            if mlxCacheClearIntervalPages != clamped { mlxCacheClearIntervalPages = clamped; return }
            defaults.set(clamped, forKey: Keys.mlxCacheClearIntervalPages)
            notifySettingChanged("mlxCacheClearIntervalPages")
        }
    }

    public var mlxWarmImportsEnabled: Bool {
        didSet { defaults.set(mlxWarmImportsEnabled, forKey: Keys.mlxWarmImportsEnabled); notifySettingChanged("mlxWarmImportsEnabled") }
    }

    public var coreMLComputeUnits: CoreMLComputeUnitsMode {
        didSet { defaults.set(coreMLComputeUnits.rawValue, forKey: Keys.coreMLComputeUnits); notifySettingChanged("coreMLComputeUnits") }
    }

    public var coreMLEPCacheEnabled: Bool {
        didSet { defaults.set(coreMLEPCacheEnabled, forKey: Keys.coreMLEPCacheEnabled); notifySettingChanged("coreMLEPCacheEnabled") }
    }

    public var visionRecognitionLevel: VisionRecognitionLevelMode {
        didSet { defaults.set(visionRecognitionLevel.rawValue, forKey: Keys.visionRecognitionLevel); notifySettingChanged("visionRecognitionLevel") }
    }

    public var visionUsesLanguageCorrection: Bool {
        didSet { defaults.set(visionUsesLanguageCorrection, forKey: Keys.visionUsesLanguageCorrection); notifySettingChanged("visionUsesLanguageCorrection") }
    }

    public var visionMinimumTextHeight: Double {
        didSet {
            let clamped = min(0.15, max(0.0, visionMinimumTextHeight))
            if visionMinimumTextHeight != clamped { visionMinimumTextHeight = clamped; return }
            persistDebounced(key: Keys.visionMinimumTextHeight) { [defaults] in
                defaults.set(clamped, forKey: Keys.visionMinimumTextHeight)
            }
            notifySettingChanged("visionMinimumTextHeight")
        }
    }

    public var visionCustomWordsLimit: Int {
        didSet {
            let clamped = min(2000, max(0, visionCustomWordsLimit))
            if visionCustomWordsLimit != clamped { visionCustomWordsLimit = clamped; return }
            defaults.set(clamped, forKey: Keys.visionCustomWordsLimit)
            notifySettingChanged("visionCustomWordsLimit")
        }
    }

    public var whisperVADThreshold: Double {
        didSet {
            let clamped = min(0.90, max(0.10, whisperVADThreshold))
            if whisperVADThreshold != clamped { whisperVADThreshold = clamped; return }
            persistDebounced(key: Keys.whisperVADThreshold) { [defaults] in
                defaults.set(clamped, forKey: Keys.whisperVADThreshold)
            }
            notifySettingChanged("whisperVADThreshold")
        }
    }

    public var speechMaxSegmentSeconds: Double {
        didSet {
            let clamped = min(30.0, max(8.0, speechMaxSegmentSeconds))
            if speechMaxSegmentSeconds != clamped { speechMaxSegmentSeconds = clamped; return }
            persistDebounced(key: Keys.speechMaxSegmentSeconds) { [defaults] in
                defaults.set(clamped, forKey: Keys.speechMaxSegmentSeconds)
            }
            notifySettingChanged("speechMaxSegmentSeconds")
        }
    }

    public var speakerMergeThreshold: Double {
        didSet {
            let clamped = min(0.85, max(0.40, speakerMergeThreshold))
            if speakerMergeThreshold != clamped { speakerMergeThreshold = clamped; return }
            persistDebounced(key: Keys.speakerMergeThreshold) { [defaults] in
                defaults.set(clamped, forKey: Keys.speakerMergeThreshold)
            }
            notifySettingChanged("speakerMergeThreshold")
        }
    }

    // MARK: - Advanced Model-Layer Overrides

    public var vlmMaxTokens: Int {
        didSet {
            let clamped = min(8192, max(512, vlmMaxTokens))
            if vlmMaxTokens != clamped { vlmMaxTokens = clamped; return }
            defaults.set(clamped, forKey: Keys.vlmMaxTokens)
            notifySettingChanged("vlmMaxTokens")
        }
    }

    public var vlmBatchSize: Int {
        didSet {
            let clamped = min(8, max(1, vlmBatchSize))
            if vlmBatchSize != clamped { vlmBatchSize = clamped; return }
            defaults.set(clamped, forKey: Keys.vlmBatchSize)
            notifySettingChanged("vlmBatchSize")
        }
    }

    public var translationTemperature: Double {
        didSet {
            let clamped = min(1.0, max(0.0, translationTemperature))
            if translationTemperature != clamped { translationTemperature = clamped; return }
            persistDebounced(key: Keys.translationTemperature) { [defaults] in
                defaults.set(clamped, forKey: Keys.translationTemperature)
            }
            notifySettingChanged("translationTemperature")
        }
    }

    public var translationTopP: Double {
        didSet {
            let clamped = min(1.0, max(0.5, translationTopP))
            if translationTopP != clamped { translationTopP = clamped; return }
            persistDebounced(key: Keys.translationTopP) { [defaults] in
                defaults.set(clamped, forKey: Keys.translationTopP)
            }
            notifySettingChanged("translationTopP")
        }
    }

    public var translationRepetitionPenalty: Double {
        didSet {
            let clamped = min(1.5, max(1.0, translationRepetitionPenalty))
            if translationRepetitionPenalty != clamped { translationRepetitionPenalty = clamped; return }
            persistDebounced(key: Keys.translationRepetitionPenalty) { [defaults] in
                defaults.set(clamped, forKey: Keys.translationRepetitionPenalty)
            }
            notifySettingChanged("translationRepetitionPenalty")
        }
    }

    public var translationPrefixCacheEnabled: Bool {
        didSet { defaults.set(translationPrefixCacheEnabled, forKey: Keys.translationPrefixCacheEnabled); notifySettingChanged("translationPrefixCacheEnabled") }
    }

    public var translationSpeculativeDraftTokens: Int {
        didSet {
            let clamped = min(8, max(1, translationSpeculativeDraftTokens))
            if translationSpeculativeDraftTokens != clamped { translationSpeculativeDraftTokens = clamped; return }
            defaults.set(clamped, forKey: Keys.translationSpeculativeDraftTokens)
            notifySettingChanged("translationSpeculativeDraftTokens")
        }
    }

    public var textRegionScoreThreshold: Double {
        didSet {
            let clamped = min(0.75, max(0.15, textRegionScoreThreshold))
            if textRegionScoreThreshold != clamped { textRegionScoreThreshold = clamped; return }
            persistDebounced(key: Keys.textRegionScoreThreshold) { [defaults] in
                defaults.set(clamped, forKey: Keys.textRegionScoreThreshold)
            }
            notifySettingChanged("textRegionScoreThreshold")
        }
    }

    public var inpaintMaskDilatePixels: Int {
        didSet {
            let clamped = min(16, max(0, inpaintMaskDilatePixels))
            if inpaintMaskDilatePixels != clamped { inpaintMaskDilatePixels = clamped; return }
            defaults.set(clamped, forKey: Keys.inpaintMaskDilatePixels)
            notifySettingChanged("inpaintMaskDilatePixels")
        }
    }

    // MARK: - Diagnostics & Local Read-Only MCP

    /// Default off; binds strictly to 127.0.0.1 with Bearer auth when enabled.
    public var enableLocalMCPServer: Bool {
        didSet { defaults.set(enableLocalMCPServer, forKey: Keys.enableLocalMCPServer); notifySettingChanged("enableLocalMCPServer") }
    }

    public var diagnosticLogMaxAgeDays: Int {
        didSet {
            let clamped = min(365, max(1, diagnosticLogMaxAgeDays))
            if diagnosticLogMaxAgeDays != clamped { diagnosticLogMaxAgeDays = clamped; return }
            defaults.set(clamped, forKey: Keys.diagnosticLogMaxAgeDays)
            notifySettingChanged("diagnosticLogMaxAgeDays")
        }
    }

    public var diagnosticLogMaxSizeMB: Int {
        didSet {
            let clamped = min(50, max(1, diagnosticLogMaxSizeMB))
            if diagnosticLogMaxSizeMB != clamped { diagnosticLogMaxSizeMB = clamped; return }
            defaults.set(clamped, forKey: Keys.diagnosticLogMaxSizeMB)
            notifySettingChanged("diagnosticLogMaxSizeMB")
        }
    }

    public func advancedRuntimeEnvironmentVariables() -> [String: String] {
        [
            "LOCALOCR_RESIDENT_BUDGET_MB": mlxResidentBudgetMB > 0 ? String(mlxResidentBudgetMB) : "",
            "LOCALOCR_WIRED_LIMIT": mlxWiredLimitEnabled ? "1" : "0",
            "LOCALOCR_MLX_CACHE_MB": mlxMetalCacheLimitMB > 0 ? String(mlxMetalCacheLimitMB) : "",
            "LOCALOCR_CACHE_CLEAR_PAGES": String(mlxCacheClearIntervalPages),
            "LOCALOCR_WARM_IMPORTS": mlxWarmImportsEnabled ? "1" : "0",
            "LOCALOCR_COREML_COMPUTE_UNITS": coreMLComputeUnits.rawValue,
            "LOCALOCR_COREML_CACHE": coreMLEPCacheEnabled ? "1" : "0",
            "LOCALOCR_VLM_MAX_TOKENS": String(vlmMaxTokens),
            "LOCALOCR_VLM_BATCH_SIZE": String(vlmBatchSize),
            "LOCALOCR_TRANSLATION_TEMP": String(format: "%.2f", translationTemperature),
            "LOCALOCR_TRANSLATION_TOP_P": String(format: "%.2f", translationTopP),
            "LOCALOCR_TRANSLATION_REP_PENALTY": String(format: "%.2f", translationRepetitionPenalty),
            "LOCALOCR_PREFIX_CACHE": translationPrefixCacheEnabled ? "1" : "0",
            "LOCALOCR_SPECULATIVE": translationSpeculativeDecoding ? "1" : "0",
            "LOCALOCR_SPECULATIVE_DRAFT_TOKENS": String(translationSpeculativeDraftTokens),
            "LOCALOCR_TEXT_REGION_THRESHOLD": String(format: "%.2f", textRegionScoreThreshold),
            "LOCALOCR_INPAINT_MASK_DILATE": String(inpaintMaskDilatePixels),
        ]
    }

    public func makeVisionOptions(customWords: [String] = []) -> VisionRecognitionOptions {
        let limitedWords = visionCustomWordsLimit > 0 ? Array(customWords.prefix(visionCustomWordsLimit)) : []
        return VisionRecognitionOptions(
            cpuOnly: computeDeviceMode == .cpuOnly,
            recognitionLevel: visionRecognitionLevel,
            usesLanguageCorrection: visionUsesLanguageCorrection,
            minimumTextHeight: visionMinimumTextHeight,
            customWords: limitedWords
        )
    }

    public var effectiveProofreadModel: String {
        let trimmed = selectedProofreadModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? selectedTranslationModel : trimmed
    }

    public func widgetSize(for widget: PopoverWidgetID, isLite: Bool = false) -> PopoverWidgetSize {
        let map = isLite ? litePopoverWidgetSizes : popoverWidgetSizes
        if let saved = map[widget.rawValue], widget.supportedSizes.contains(saved) {
            return saved
        }
        return widget.defaultSize
    }

    public func setWidgetSize(_ size: PopoverWidgetSize, for widget: PopoverWidgetID, isLite: Bool = false) {
        let valid = widget.supportedSizes.contains(size) ? size : widget.defaultSize
        if isLite {
            litePopoverWidgetSizes[widget.rawValue] = valid
        } else {
            popoverWidgetSizes[widget.rawValue] = valid
        }
    }

    public func widgetSpan(for widget: PopoverWidgetID, isLite: Bool = false) -> PopoverWidgetSpan {
        let map = isLite ? litePopoverWidgetSpans : popoverWidgetSpans
        if let saved = map[widget.rawValue] {
            return saved.clamped(minSpan: widget.minSpan, maxSpan: widget.maxSpan)
        }
        return widget.defaultSpan
    }

    public func setWidgetSpan(_ span: PopoverWidgetSpan, for widget: PopoverWidgetID, isLite: Bool = false) {
        let clamped = span.clamped(minSpan: widget.minSpan, maxSpan: widget.maxSpan)
        if isLite {
            litePopoverWidgetSpans[widget.rawValue] = clamped
        } else {
            popoverWidgetSpans[widget.rawValue] = clamped
        }
    }

    public func resolvedWidgetSpansMap(isLite: Bool = false) -> [PopoverWidgetID: PopoverWidgetSpan] {
        var result: [PopoverWidgetID: PopoverWidgetSpan] = [:]
        for widget in PopoverWidgetID.allCases {
            result[widget] = widgetSpan(for: widget, isLite: isLite)
        }
        return result
    }

    public var modelsDirectoryURL: URL {
        URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
    }

    public var customModelsDirectoryURL: URL {
        modelsDirectoryURL.appendingPathComponent("custom", isDirectory: true)
    }

    public var hubModelsDirectoryURL: URL {
        modelsDirectoryURL.appendingPathComponent("hub", isDirectory: true)
    }

    public var whisperModelsDirectoryURL: URL {
        URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
    }

    /// MLX idle-unload default by unified memory: small Macs give memory back sooner,
    /// big Macs keep models resident longer so the next request skips the reload.
    public static func defaultIdleTimeoutMinutes(memoryGB: Int) -> Int {
        if memoryGB <= 8 { return 5 }
        if memoryGB <= 16 { return 10 }
        if memoryGB <= 36 { return 20 }
        return 30
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.persistenceDebounceMilliseconds = (defaults === UserDefaults.standard) ? 150 : 0
        let fm = FileManager.default
        let homeDir = fm.homeDirectoryForCurrentUser
        let appSupportRoot = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? homeDir.appendingPathComponent("Library/Application Support", isDirectory: true)
        let appSupportLocalOCR = appSupportRoot.appendingPathComponent("LocalOCR", isDirectory: true)
        let legacyOCR = homeDir.appendingPathComponent("OCR", isDirectory: true)
        let defaultOCRPath = fm.fileExists(atPath: legacyOCR.appendingPathComponent("ocr_server.py").path)
            ? legacyOCR.path
            : appSupportLocalOCR.appendingPathComponent("runtime", isDirectory: true).path
        self.ocrBasePath = defaults.string(forKey: Keys.ocrBasePath) ?? defaultOCRPath
        if let rawRouting = defaults.string(forKey: Keys.routingMode),
           let mode = RoutingMode(rawValue: rawRouting) {
            self.routingMode = mode
        } else {
            self.routingMode = .auto
        }
        if defaults.object(forKey: Keys.freezeScreenOnCapture) != nil {
            self.freezeScreenOnCapture = defaults.bool(forKey: Keys.freezeScreenOnCapture)
        } else {
            self.freezeScreenOnCapture = true
        }
        if defaults.object(forKey: Keys.mlxIdleTimeoutMinutes) != nil {
            self.mlxIdleTimeoutMinutes = defaults.integer(forKey: Keys.mlxIdleTimeoutMinutes)
        } else {
            self.mlxIdleTimeoutMinutes = Self.defaultIdleTimeoutMinutes(memoryGB: HardwareProfile.detect().memoryGB)
        }
        if let rawPreset = defaults.string(forKey: Keys.hotKeyPreset),
           let preset = HotKeyPreset(rawValue: rawPreset) {
            self.hotKeyPreset = preset
        } else {
            self.hotKeyPreset = .cmdShift2
        }
        if defaults.object(forKey: Keys.playSound) != nil {
            self.playSound = defaults.bool(forKey: Keys.playSound)
        } else {
            self.playSound = true
        }
        self.selectedVLMModel = defaults.string(forKey: Keys.selectedVLMModel) ?? Self.defaultVLMModel
        if let storedLayout = defaults.string(forKey: Keys.selectedLayoutModel) {
            self.selectedLayoutModel = storedLayout
        } else {
            self.selectedLayoutModel = Self.defaultLayoutModel
        }
        if defaults.object(forKey: Keys.prewarmMLXOnLaunch) != nil {
            self.prewarmMLXOnLaunch = defaults.bool(forKey: Keys.prewarmMLXOnLaunch)
        } else {
            self.prewarmMLXOnLaunch = false
        }
        self.translationSpeculativeDecoding = defaults.bool(forKey: Keys.translationSpeculativeDecoding)
        self.lanWebEnabled = defaults.bool(forKey: Keys.lanWebEnabled)
        let savedPort = defaults.integer(forKey: Keys.lanWebPort)
        self.lanWebPort = savedPort > 0 ? savedPort : 8766
        self.lanWebOutputDir = defaults.string(forKey: Keys.lanWebOutputDir)
            ?? ("~/Downloads/LocalOCR-Web" as NSString).expandingTildeInPath
        self.lanShowQRCode = defaults.bool(forKey: Keys.lanShowQRCode)
        if let code = defaults.string(forKey: Keys.lanAccessCode), code.count == 6, code.allSatisfy(\.isNumber) {
            self.lanAccessCode = code
        } else {
            let code = LANAccessGate.newCode()
            self.lanAccessCode = code
            defaults.set(code, forKey: Keys.lanAccessCode)
        }
        self.lanRequireAccessCode = defaults.object(forKey: Keys.lanRequireAccessCode) as? Bool ?? true
        self.useHFMirror = defaults.bool(forKey: Keys.useHFMirror)
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        if let rawFormats = defaults.stringArray(forKey: Keys.batchFormats) {
            let parsed = Set(rawFormats.compactMap(BatchExportFormat.init(rawValue:)))
            self.batchFormats = parsed.isEmpty ? [.searchablePDF, .markdown] : parsed
        } else {
            self.batchFormats = [.searchablePDF, .markdown]
        }
        if let rawEngine = defaults.string(forKey: Keys.batchEngineMode),
           let mode = BatchEngineMode(rawValue: rawEngine) {
            self.batchEngineMode = mode
        } else {
            self.batchEngineMode = .auto
        }
        self.batchUseCustomOutputDir = defaults.bool(forKey: Keys.batchUseCustomOutputDir)
        self.batchCustomOutputDir = defaults.string(forKey: Keys.batchCustomOutputDir)
            ?? ("~/Downloads/LocalOCR-Output" as NSString).expandingTildeInPath
        let legacyTranscribe = homeDir.appendingPathComponent("Transcribe", isDirectory: true)
        var transIsDir: ObjCBool = false
        let defaultTranscribePath = (fm.fileExists(atPath: legacyTranscribe.path, isDirectory: &transIsDir) && transIsDir.boolValue)
            ? legacyTranscribe.path
            : appSupportLocalOCR.appendingPathComponent("transcribe", isDirectory: true).path
        self.transcribeBasePath = defaults.string(forKey: Keys.transcribeBasePath) ?? defaultTranscribePath
        self.subtitleModel = defaults.string(forKey: Keys.subtitleModel)
            ?? Self.unchosenTranscribeModel(transcribeBasePath: defaults.string(forKey: Keys.transcribeBasePath) ?? defaultTranscribePath)
        if let rawLang = defaults.string(forKey: Keys.subtitleLanguage),
           let lang = SubtitleLanguage(rawValue: rawLang) {
            self.subtitleLanguage = lang
        } else {
            self.subtitleLanguage = .zh
        }
        if let rawSubFmts = defaults.stringArray(forKey: Keys.subtitleFormats) {
            let parsed = Set(rawSubFmts.compactMap(SubtitleExportFormat.init(rawValue:)))
            self.subtitleFormats = parsed.isEmpty ? [.srt] : parsed
        } else {
            self.subtitleFormats = [.srt]
        }
        if defaults.object(forKey: Keys.subtitleAutoStartOnDrop) != nil {
            self.subtitleAutoStartOnDrop = defaults.bool(forKey: Keys.subtitleAutoStartOnDrop)
        } else {
            self.subtitleAutoStartOnDrop = true
        }
        self.subtitleUseCustomOutputDir = defaults.bool(forKey: Keys.subtitleUseCustomOutputDir)
        self.subtitleCustomOutputDir = defaults.string(forKey: Keys.subtitleCustomOutputDir)
            ?? ("~/Downloads/LocalOCR-Subtitles" as NSString).expandingTildeInPath

        if let rawTrEng = defaults.string(forKey: Keys.translationEngine),
           let trEng = TranslationEngine(rawValue: rawTrEng) {
            self.translationEngine = trEng
        } else {
            self.translationEngine = .google
        }
        if let rawTrLang = defaults.string(forKey: Keys.translationTargetLang),
           let trLang = TranslationLanguage(rawValue: rawTrLang) {
            self.translationTargetLang = trLang
        } else {
            self.translationTargetLang = .zhHans
        }
        self.selectedTranslationModel = defaults.string(forKey: Keys.selectedTranslationModel) ?? Self.defaultTranslationModel
        if defaults.object(forKey: Keys.autoTranslateScreenshot) != nil {
            self.autoTranslateScreenshot = defaults.bool(forKey: Keys.autoTranslateScreenshot)
        } else {
            self.autoTranslateScreenshot = true
        }
        self.copyTranslationToClipboard = defaults.bool(forKey: Keys.copyTranslationToClipboard)
        self.batchTranslateEnabled = defaults.bool(forKey: Keys.batchTranslateEnabled)

        if let rawSubTrMode = defaults.string(forKey: Keys.subtitleTranslateMode),
           let subTrMode = SubtitleTranslateMode(rawValue: rawSubTrMode) {
            self.subtitleTranslateMode = subTrMode
        } else {
            self.subtitleTranslateMode = .none
        }

        if let rawPersona = defaults.string(forKey: Keys.translationPersona),
           let persona = TranslationPersona(rawValue: rawPersona) {
            self.translationPersona = persona
        } else {
            self.translationPersona = .general
        }
        self.customPersonaPrompt = defaults.string(forKey: Keys.customPersonaPrompt) ?? ""
        self.customAPIBaseURL = defaults.string(forKey: Keys.customAPIBaseURL) ?? BYOKProviderPreset.deepseek.defaultBaseURL
        self.customAPIModel = defaults.string(forKey: Keys.customAPIModel) ?? BYOKProviderPreset.deepseek.defaultModel
        if defaults.object(forKey: Keys.translationMemoryEnabled) != nil {
            self.translationMemoryEnabled = defaults.bool(forKey: Keys.translationMemoryEnabled)
        } else {
            self.translationMemoryEnabled = true
        }

        if let rawSFX = defaults.string(forKey: Keys.comicSFXStrategy),
           let sfx = ComicSFXStrategy(rawValue: rawSFX) {
            self.comicSFXStrategy = sfx
        } else {
            self.comicSFXStrategy = .sideNote
        }
        if defaults.object(forKey: Keys.comicVerticalTypesetting) != nil {
            self.comicVerticalTypesetting = defaults.bool(forKey: Keys.comicVerticalTypesetting)
        } else {
            self.comicVerticalTypesetting = true
        }
        if defaults.object(forKey: Keys.comicPDFCompressionEnabled) != nil {
            self.comicPDFCompressionEnabled = defaults.bool(forKey: Keys.comicPDFCompressionEnabled)
        } else {
            self.comicPDFCompressionEnabled = true
        }

        self.dismissedUpgradeIDs = Set(defaults.stringArray(forKey: Keys.dismissedUpgradeIDs) ?? [])
        self.lastModelUpdateCheckTime = defaults.double(forKey: Keys.lastModelUpdateCheckTime)
        if let rawCompute = defaults.string(forKey: Keys.computeDeviceMode),
           let mode = ComputeDeviceMode(rawValue: rawCompute) {
            self.computeDeviceMode = mode
        } else {
            self.computeDeviceMode = .autoHardware
        }
        if let rawLang = defaults.string(forKey: Keys.appLanguage),
           let lang = AppLanguage(rawValue: rawLang) {
            self.appLanguage = lang
        } else {
            self.appLanguage = .system
        }

        if let data = defaults.data(forKey: Keys.customHotKey),
           let decoded = try? JSONDecoder().decode(HotKeyBinding.self, from: data) {
            self.customHotKey = decoded
        } else {
            self.customHotKey = nil
        }

        if let rawWidgets = defaults.stringArray(forKey: Keys.popoverWidgets) {
            let parsed = rawWidgets.compactMap(PopoverWidgetID.init(rawValue:))
            self.popoverWidgets = parsed.isEmpty ? PopoverLayoutPreset.fullStudio.widgets : parsed
        } else {
            self.popoverWidgets = PopoverLayoutPreset.fullStudio.widgets
        }

        if let rawLite = defaults.stringArray(forKey: Keys.litePopoverWidgets) {
            let parsed = rawLite.compactMap(PopoverWidgetID.init(rawValue:)).filter(\.isLiteSupported)
            self.litePopoverWidgets = parsed.isEmpty ? PopoverWidgetID.liteDefaultWidgets : parsed
        } else {
            self.litePopoverWidgets = PopoverWidgetID.liteDefaultWidgets
        }

        self.popoverCustomWidth = defaults.double(forKey: Keys.popoverCustomWidth)
        self.popoverCustomHeight = defaults.double(forKey: Keys.popoverCustomHeight)
        self.litePopoverCustomWidth = defaults.double(forKey: Keys.litePopoverCustomWidth)
        self.litePopoverCustomHeight = defaults.double(forKey: Keys.litePopoverCustomHeight)

        if let rawSizes = defaults.dictionary(forKey: Keys.popoverWidgetSizes) as? [String: String] {
            var parsed: [String: PopoverWidgetSize] = [:]
            for (k, v) in rawSizes {
                if let size = PopoverWidgetSize(rawValue: v) { parsed[k] = size }
            }
            self.popoverWidgetSizes = parsed
        } else {
            self.popoverWidgetSizes = [:]
        }

        if let rawLiteSizes = defaults.dictionary(forKey: Keys.litePopoverWidgetSizes) as? [String: String] {
            var parsed: [String: PopoverWidgetSize] = [:]
            for (k, v) in rawLiteSizes {
                if let size = PopoverWidgetSize(rawValue: v) { parsed[k] = size }
            }
            self.litePopoverWidgetSizes = parsed
        } else {
            self.litePopoverWidgetSizes = [:]
        }

        if let data = defaults.data(forKey: Keys.popoverWidgetSpans),
           let decoded = try? JSONDecoder().decode([String: PopoverWidgetSpan].self, from: data) {
            self.popoverWidgetSpans = decoded
        } else {
            self.popoverWidgetSpans = [:]
        }

        if let data = defaults.data(forKey: Keys.litePopoverWidgetSpans),
           let decoded = try? JSONDecoder().decode([String: PopoverWidgetSpan].self, from: data) {
            self.litePopoverWidgetSpans = decoded
        } else {
            self.litePopoverWidgetSpans = [:]
        }

        if let data = defaults.data(forKey: Keys.colorPickerHotKey),
           let decoded = try? JSONDecoder().decode(HotKeyBinding.self, from: data) {
            self.colorPickerHotKey = decoded
        } else {
            self.colorPickerHotKey = .defaultColorPicker
        }

        if let data = defaults.data(forKey: Keys.scrollCaptureHotKey),
           let decoded = try? JSONDecoder().decode(HotKeyBinding.self, from: data) {
            self.scrollCaptureHotKey = decoded
        } else {
            self.scrollCaptureHotKey = .defaultScrollCapture
        }

        self.meetingRecordingHotKey = defaults.data(forKey: Keys.meetingRecordingHotKey)
            .flatMap { try? JSONDecoder().decode(HotKeyBinding.self, from: $0) } ?? .defaultMeetingRecording
        self.showRecordingDot = defaults.object(forKey: Keys.showRecordingDot) as? Bool ?? true

        if let rawColorFmt = defaults.string(forKey: Keys.colorCopyFormat),
           let colorFmt = ColorCopyFormat(rawValue: rawColorFmt) {
            self.colorCopyFormat = colorFmt
        } else {
            self.colorCopyFormat = .hex
        }

        if defaults.object(forKey: Keys.scrollCaptureIncludeShadow) != nil {
            self.scrollCaptureIncludeShadow = defaults.bool(forKey: Keys.scrollCaptureIncludeShadow)
        } else {
            self.scrollCaptureIncludeShadow = true
        }

        let picturesDir = fm.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? homeDir.appendingPathComponent("Pictures", isDirectory: true)
        let defaultScrollDir = picturesDir.appendingPathComponent("LocalOCR", isDirectory: true).path
        self.scrollCaptureOutputDir = defaults.string(forKey: Keys.scrollCaptureOutputDir) ?? defaultScrollDir

        if defaults.object(forKey: Keys.scrollCaptureAutoOCR) != nil {
            self.scrollCaptureAutoOCR = defaults.bool(forKey: Keys.scrollCaptureAutoOCR)
        } else {
            self.scrollCaptureAutoOCR = true
        }

        if let rawScrollFmts = defaults.stringArray(forKey: Keys.scrollCaptureExportFormats) {
            let parsed = Set(rawScrollFmts.compactMap(ScrollExportFormat.init(rawValue:)))
            self.scrollCaptureExportFormats = parsed.isEmpty ? [.png] : parsed
        } else {
            self.scrollCaptureExportFormats = [.png]
        }

        if let rawMeetingMode = defaults.string(forKey: Keys.meetingRecordingMode),
           let mode = MeetingRecordingMode(rawValue: rawMeetingMode) {
            self.meetingRecordingMode = mode
        } else {
            self.meetingRecordingMode = .audioOnly
        }

        if defaults.object(forKey: Keys.meetingCaptureSystemAudio) != nil {
            self.meetingCaptureSystemAudio = defaults.bool(forKey: Keys.meetingCaptureSystemAudio)
        } else {
            self.meetingCaptureSystemAudio = true
        }

        self.meetingAutoTranscribe = defaults.object(forKey: Keys.meetingAutoTranscribe) as? Bool ?? true
        self.selectedTextRegionsModel = defaults.string(forKey: Keys.selectedTextRegionsModel) ?? ModelCatalog.defaultModelID(for: .textRegions)
        self.selectedInpaintModel = defaults.string(forKey: Keys.selectedInpaintModel) ?? ModelCatalog.defaultModelID(for: .inpaint)
        self.selectedCropTextModel = defaults.string(forKey: Keys.selectedCropTextModel) ?? ModelCatalog.defaultModelID(for: .cropText)
        self.secondTextRegionsModel = defaults.string(forKey: Keys.secondTextRegionsModel) ?? ""
        self.selectedVADModel = defaults.string(forKey: Keys.selectedVADModel) ?? ModelCatalog.defaultModelID(for: .voiceActivity)
        self.selectedSpeakersModel = defaults.string(forKey: Keys.selectedSpeakersModel) ?? ModelCatalog.defaultModelID(for: .speakers)
        self.selectedWordTimesModel = defaults.string(forKey: Keys.selectedWordTimesModel) ?? ModelCatalog.defaultModelID(for: .wordTimes)
        self.subtitleSpeakerLabels = defaults.bool(forKey: Keys.subtitleSpeakerLabels)
        self.subtitleSpeakerCount = max(0, defaults.integer(forKey: Keys.subtitleSpeakerCount))
        self.previousModelByRole = (defaults.dictionary(forKey: Keys.previousModelByRole) as? [String: String]) ?? [:]
        if defaults.object(forKey: Keys.meetingCaptureMicrophone) != nil {
            self.meetingCaptureMicrophone = defaults.bool(forKey: Keys.meetingCaptureMicrophone)
        } else {
            self.meetingCaptureMicrophone = true
        }

        let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? homeDir.appendingPathComponent("Documents", isDirectory: true)
        let defaultMeetingDir = docsDir.appendingPathComponent("LocalOCR Meetings", isDirectory: true).path
        self.meetingOutputDir = defaults.string(forKey: Keys.meetingOutputDir) ?? defaultMeetingDir

        if let rawAppearance = defaults.string(forKey: Keys.appAppearanceMode),
           let appearance = AppAppearanceMode(rawValue: rawAppearance) {
            self.appAppearanceMode = appearance
        } else {
            self.appAppearanceMode = .system
        }

        if let rawHover = defaults.string(forKey: Keys.buttonHoverStyle),
           let hover = ButtonHoverStyle(rawValue: rawHover) {
            self.buttonHoverStyle = hover
        } else {
            self.buttonHoverStyle = .appleTVParallax
        }

        if defaults.object(forKey: Keys.autoCheckAppUpdates) != nil {
            self.autoCheckAppUpdates = defaults.bool(forKey: Keys.autoCheckAppUpdates)
        } else {
            self.autoCheckAppUpdates = true
        }

        self.autoDownloadAppUpdates = defaults.bool(forKey: Keys.autoDownloadAppUpdates)
        self.lastAppUpdateCheckTime = defaults.double(forKey: Keys.lastAppUpdateCheckTime)
        self.skippedAppUpdateVersion = defaults.string(forKey: Keys.skippedAppUpdateVersion) ?? ""
        self.subtitleCustomHotwords = defaults.string(forKey: Keys.subtitleCustomHotwords) ?? ""

        if defaults.object(forKey: Keys.subtitlePhoneticCorrectionEnabled) != nil {
            self.subtitlePhoneticCorrectionEnabled = defaults.bool(forKey: Keys.subtitlePhoneticCorrectionEnabled)
        } else {
            self.subtitlePhoneticCorrectionEnabled = true
        }

        if let rawProofMode = defaults.string(forKey: Keys.subtitleLLMProofreadMode),
           let proofMode = SubtitleLLMProofreadMode(rawValue: rawProofMode) {
            self.subtitleLLMProofreadMode = proofMode
        } else {
            self.subtitleLLMProofreadMode = .onDemand
        }

        if let rawProofProvider = defaults.string(forKey: Keys.subtitleProofreadProvider),
           let proofProvider = SubtitleProofreadProvider(rawValue: rawProofProvider) {
            self.subtitleProofreadProvider = proofProvider
        } else {
            self.subtitleProofreadProvider = .localMLX
        }

        self.selectedProofreadModel = defaults.string(forKey: Keys.selectedProofreadModel) ?? ""

        // Advanced framework-layer tuning
        self.mlxResidentBudgetMB = min(65536, max(0, defaults.integer(forKey: Keys.mlxResidentBudgetMB)))
        self.mlxWiredLimitEnabled = defaults.object(forKey: Keys.mlxWiredLimitEnabled) as? Bool ?? true
        self.mlxMetalCacheLimitMB = min(16384, max(0, defaults.integer(forKey: Keys.mlxMetalCacheLimitMB)))
        if defaults.object(forKey: Keys.mlxCacheClearIntervalPages) != nil {
            self.mlxCacheClearIntervalPages = min(32, max(1, defaults.integer(forKey: Keys.mlxCacheClearIntervalPages)))
        } else {
            self.mlxCacheClearIntervalPages = 8
        }
        self.mlxWarmImportsEnabled = defaults.object(forKey: Keys.mlxWarmImportsEnabled) as? Bool ?? true
        if let rawUnits = defaults.string(forKey: Keys.coreMLComputeUnits),
           let units = CoreMLComputeUnitsMode(rawValue: rawUnits) {
            self.coreMLComputeUnits = units
        } else {
            self.coreMLComputeUnits = .all
        }
        self.coreMLEPCacheEnabled = defaults.object(forKey: Keys.coreMLEPCacheEnabled) as? Bool ?? true
        if let rawLevel = defaults.string(forKey: Keys.visionRecognitionLevel),
           let level = VisionRecognitionLevelMode(rawValue: rawLevel) {
            self.visionRecognitionLevel = level
        } else {
            self.visionRecognitionLevel = .accurate
        }
        self.visionUsesLanguageCorrection = defaults.object(forKey: Keys.visionUsesLanguageCorrection) as? Bool ?? true
        if defaults.object(forKey: Keys.visionMinimumTextHeight) != nil {
            self.visionMinimumTextHeight = min(0.15, max(0.0, defaults.double(forKey: Keys.visionMinimumTextHeight)))
        } else {
            self.visionMinimumTextHeight = 0.0
        }
        if defaults.object(forKey: Keys.visionCustomWordsLimit) != nil {
            self.visionCustomWordsLimit = min(2000, max(0, defaults.integer(forKey: Keys.visionCustomWordsLimit)))
        } else {
            self.visionCustomWordsLimit = 500
        }
        if defaults.object(forKey: Keys.whisperVADThreshold) != nil {
            self.whisperVADThreshold = min(0.90, max(0.10, defaults.double(forKey: Keys.whisperVADThreshold)))
        } else {
            self.whisperVADThreshold = 0.50
        }
        if defaults.object(forKey: Keys.speechMaxSegmentSeconds) != nil {
            self.speechMaxSegmentSeconds = min(30.0, max(8.0, defaults.double(forKey: Keys.speechMaxSegmentSeconds)))
        } else {
            self.speechMaxSegmentSeconds = 20.0
        }
        if defaults.object(forKey: Keys.speakerMergeThreshold) != nil {
            self.speakerMergeThreshold = min(0.85, max(0.40, defaults.double(forKey: Keys.speakerMergeThreshold)))
        } else {
            self.speakerMergeThreshold = 0.60
        }

        // Advanced model-layer overrides
        if defaults.object(forKey: Keys.vlmMaxTokens) != nil {
            self.vlmMaxTokens = min(8192, max(512, defaults.integer(forKey: Keys.vlmMaxTokens)))
        } else {
            self.vlmMaxTokens = 4096
        }
        if defaults.object(forKey: Keys.vlmBatchSize) != nil {
            self.vlmBatchSize = min(8, max(1, defaults.integer(forKey: Keys.vlmBatchSize)))
        } else {
            self.vlmBatchSize = 2
        }
        if defaults.object(forKey: Keys.translationTemperature) != nil {
            self.translationTemperature = min(1.0, max(0.0, defaults.double(forKey: Keys.translationTemperature)))
        } else {
            self.translationTemperature = 0.0
        }
        if defaults.object(forKey: Keys.translationTopP) != nil {
            self.translationTopP = min(1.0, max(0.5, defaults.double(forKey: Keys.translationTopP)))
        } else {
            self.translationTopP = 1.0
        }
        if defaults.object(forKey: Keys.translationRepetitionPenalty) != nil {
            self.translationRepetitionPenalty = min(1.5, max(1.0, defaults.double(forKey: Keys.translationRepetitionPenalty)))
        } else {
            self.translationRepetitionPenalty = 1.0
        }
        self.translationPrefixCacheEnabled = defaults.object(forKey: Keys.translationPrefixCacheEnabled) as? Bool ?? true
        if defaults.object(forKey: Keys.translationSpeculativeDraftTokens) != nil {
            self.translationSpeculativeDraftTokens = min(8, max(1, defaults.integer(forKey: Keys.translationSpeculativeDraftTokens)))
        } else {
            self.translationSpeculativeDraftTokens = 3
        }
        if defaults.object(forKey: Keys.textRegionScoreThreshold) != nil {
            self.textRegionScoreThreshold = min(0.75, max(0.15, defaults.double(forKey: Keys.textRegionScoreThreshold)))
        } else {
            self.textRegionScoreThreshold = 0.35
        }
        if defaults.object(forKey: Keys.inpaintMaskDilatePixels) != nil {
            self.inpaintMaskDilatePixels = min(16, max(0, defaults.integer(forKey: Keys.inpaintMaskDilatePixels)))
        } else {
            self.inpaintMaskDilatePixels = 0
        }

        self.enableLocalMCPServer = defaults.bool(forKey: Keys.enableLocalMCPServer)
        if defaults.object(forKey: Keys.diagnosticLogMaxAgeDays) != nil {
            self.diagnosticLogMaxAgeDays = min(365, max(1, defaults.integer(forKey: Keys.diagnosticLogMaxAgeDays)))
        } else {
            self.diagnosticLogMaxAgeDays = 14
        }
        if defaults.object(forKey: Keys.diagnosticLogMaxSizeMB) != nil {
            self.diagnosticLogMaxSizeMB = min(50, max(1, defaults.integer(forKey: Keys.diagnosticLogMaxSizeMB)))
        } else {
            self.diagnosticLogMaxSizeMB = 5
        }
    }
}
