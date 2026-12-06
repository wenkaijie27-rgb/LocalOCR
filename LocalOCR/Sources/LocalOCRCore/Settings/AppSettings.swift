import Foundation
import Observation

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let ocrBasePath = "localocr.ocrBasePath"
        static let routingMode = "localocr.routingMode"
        static let mlxIdleTimeoutMinutes = "localocr.mlxIdleTimeoutMinutes"
        static let hotKeyPreset = "localocr.hotKeyPreset"
        static let playSound = "localocr.playSound"
        static let selectedVLMModel = "localocr.selectedVLMModel"
        static let selectedLayoutModel = "localocr.selectedLayoutModel"
        static let prewarmMLXOnLaunch = "localocr.prewarmMLXOnLaunch"
        static let lanWebEnabled = "localocr.lanWebEnabled"
        static let lanWebPort = "localocr.lanWebPort"
        static let lanWebOutputDir = "localocr.lanWebOutputDir"
        static let lanShowQRCode = "localocr.lanShowQRCode"
        static let useHFMirror = "localocr.useHFMirror"
        static let hasCompletedOnboarding = "localocr.hasCompletedOnboarding"
        static let batchFormats = "localocr.batchFormats"
        static let batchEngineMode = "localocr.batchEngineMode"
        static let batchUseCustomOutputDir = "localocr.batchUseCustomOutputDir"
        static let batchCustomOutputDir = "localocr.batchCustomOutputDir"
        static let transcribeBasePath = "localocr.transcribeBasePath"
        static let subtitleModel = "localocr.subtitleModel"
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
        static let subtitleTranslateEnabled = "localocr.subtitleTranslateEnabled"
        static let subtitleTranslateMode = "localocr.subtitleTranslateMode"
        static let translationPersona = "localocr.translationPersona"
        static let customPersonaPrompt = "localocr.customPersonaPrompt"
        static let activeGlossaryID = "localocr.activeGlossaryID"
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
    }

    nonisolated public static let defaultVLMModel = "mlx-community/PaddleOCR-VL-1.6-5bit"
    nonisolated public static let defaultLayoutModel = "HashNuke/pp-doclayout-v3-mlx"
    nonisolated public static let defaultWhisperModel = "ggml-large-v3-turbo-q5_0.bin"
    nonisolated public static let defaultTranslationModel = "mlx-community/HY-MT1.5-1.8B-4bit"

    private let defaults: UserDefaults

    public var ocrBasePath: String {
        didSet { defaults.set(ocrBasePath, forKey: Keys.ocrBasePath) }
    }

    public var routingMode: RoutingMode {
        didSet { defaults.set(routingMode.rawValue, forKey: Keys.routingMode) }
    }

    /// 0 means never auto-unload
    public var mlxIdleTimeoutMinutes: Int {
        didSet { defaults.set(mlxIdleTimeoutMinutes, forKey: Keys.mlxIdleTimeoutMinutes) }
    }

    public var hotKeyPreset: HotKeyPreset {
        didSet { defaults.set(hotKeyPreset.rawValue, forKey: Keys.hotKeyPreset) }
    }

    public var playSound: Bool {
        didSet { defaults.set(playSound, forKey: Keys.playSound) }
    }

    public var selectedVLMModel: String {
        didSet { defaults.set(selectedVLMModel, forKey: Keys.selectedVLMModel) }
    }

    /// Empty string disables layout cropping (fullpage mode)
    public var selectedLayoutModel: String {
        didSet { defaults.set(selectedLayoutModel, forKey: Keys.selectedLayoutModel) }
    }

    public var prewarmMLXOnLaunch: Bool {
        didSet { defaults.set(prewarmMLXOnLaunch, forKey: Keys.prewarmMLXOnLaunch) }
    }

    public var lanWebEnabled: Bool {
        didSet { defaults.set(lanWebEnabled, forKey: Keys.lanWebEnabled) }
    }

    public var lanWebPort: Int {
        didSet { defaults.set(lanWebPort, forKey: Keys.lanWebPort) }
    }

    public var lanWebOutputDir: String {
        didSet { defaults.set(lanWebOutputDir, forKey: Keys.lanWebOutputDir) }
    }

    public var lanShowQRCode: Bool {
        didSet { defaults.set(lanShowQRCode, forKey: Keys.lanShowQRCode) }
    }

    public var useHFMirror: Bool {
        didSet { defaults.set(useHFMirror, forKey: Keys.useHFMirror) }
    }

    public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    public var batchFormats: Set<BatchExportFormat> {
        didSet {
            defaults.set(batchFormats.map(\.rawValue).sorted(), forKey: Keys.batchFormats)
        }
    }

    public var batchEngineMode: BatchEngineMode {
        didSet { defaults.set(batchEngineMode.rawValue, forKey: Keys.batchEngineMode) }
    }

    public var batchUseCustomOutputDir: Bool {
        didSet { defaults.set(batchUseCustomOutputDir, forKey: Keys.batchUseCustomOutputDir) }
    }

    public var batchCustomOutputDir: String {
        didSet { defaults.set(batchCustomOutputDir, forKey: Keys.batchCustomOutputDir) }
    }

    public var transcribeBasePath: String {
        didSet { defaults.set(transcribeBasePath, forKey: Keys.transcribeBasePath) }
    }

    public var subtitleModel: String {
        didSet { defaults.set(subtitleModel, forKey: Keys.subtitleModel) }
    }

    public var subtitleLanguage: SubtitleLanguage {
        didSet { defaults.set(subtitleLanguage.rawValue, forKey: Keys.subtitleLanguage) }
    }

    public var subtitleFormats: Set<SubtitleExportFormat> {
        didSet {
            defaults.set(subtitleFormats.map(\.rawValue).sorted(), forKey: Keys.subtitleFormats)
        }
    }

    public var subtitleAutoStartOnDrop: Bool {
        didSet { defaults.set(subtitleAutoStartOnDrop, forKey: Keys.subtitleAutoStartOnDrop) }
    }

    public var subtitleUseCustomOutputDir: Bool {
        didSet { defaults.set(subtitleUseCustomOutputDir, forKey: Keys.subtitleUseCustomOutputDir) }
    }

    public var subtitleCustomOutputDir: String {
        didSet { defaults.set(subtitleCustomOutputDir, forKey: Keys.subtitleCustomOutputDir) }
    }

    public var translationEngine: TranslationEngine {
        didSet { defaults.set(translationEngine.rawValue, forKey: Keys.translationEngine) }
    }

    public var translationTargetLang: TranslationLanguage {
        didSet { defaults.set(translationTargetLang.rawValue, forKey: Keys.translationTargetLang) }
    }

    public var selectedTranslationModel: String {
        didSet { defaults.set(selectedTranslationModel, forKey: Keys.selectedTranslationModel) }
    }

    public var autoTranslateScreenshot: Bool {
        didSet { defaults.set(autoTranslateScreenshot, forKey: Keys.autoTranslateScreenshot) }
    }

    public var copyTranslationToClipboard: Bool {
        didSet { defaults.set(copyTranslationToClipboard, forKey: Keys.copyTranslationToClipboard) }
    }

    public var batchTranslateEnabled: Bool {
        didSet { defaults.set(batchTranslateEnabled, forKey: Keys.batchTranslateEnabled) }
    }

    public var subtitleTranslateEnabled: Bool {
        get { subtitleTranslateMode != .none }
        set {
            if newValue {
                if subtitleTranslateMode == .none {
                    subtitleTranslateMode = .bilingual
                }
            } else {
                subtitleTranslateMode = .none
            }
            defaults.set(newValue, forKey: Keys.subtitleTranslateEnabled)
        }
    }

    public var subtitleTranslateMode: SubtitleTranslateMode {
        didSet {
            defaults.set(subtitleTranslateMode.rawValue, forKey: Keys.subtitleTranslateMode)
            defaults.set(subtitleTranslateMode != .none, forKey: Keys.subtitleTranslateEnabled)
        }
    }

    public var translationPersona: TranslationPersona {
        didSet { defaults.set(translationPersona.rawValue, forKey: Keys.translationPersona) }
    }

    public var customPersonaPrompt: String {
        didSet { defaults.set(customPersonaPrompt, forKey: Keys.customPersonaPrompt) }
    }

    public var activeGlossaryID: String {
        didSet { defaults.set(activeGlossaryID, forKey: Keys.activeGlossaryID) }
    }

    public var customAPIBaseURL: String {
        didSet { defaults.set(customAPIBaseURL, forKey: Keys.customAPIBaseURL) }
    }

    public var customAPIModel: String {
        didSet { defaults.set(customAPIModel, forKey: Keys.customAPIModel) }
    }

    public var translationMemoryEnabled: Bool {
        didSet { defaults.set(translationMemoryEnabled, forKey: Keys.translationMemoryEnabled) }
    }

    public var comicSFXStrategy: ComicSFXStrategy {
        didSet { defaults.set(comicSFXStrategy.rawValue, forKey: Keys.comicSFXStrategy) }
    }

    public var comicVerticalTypesetting: Bool {
        didSet { defaults.set(comicVerticalTypesetting, forKey: Keys.comicVerticalTypesetting) }
    }

    public var comicPDFCompressionEnabled: Bool {
        didSet { defaults.set(comicPDFCompressionEnabled, forKey: Keys.comicPDFCompressionEnabled) }
    }

    public var dismissedUpgradeIDs: Set<String> {
        didSet { defaults.set(Array(dismissedUpgradeIDs).sorted(), forKey: Keys.dismissedUpgradeIDs) }
    }

    public var lastModelUpdateCheckTime: Double {
        didSet { defaults.set(lastModelUpdateCheckTime, forKey: Keys.lastModelUpdateCheckTime) }
    }

    public var computeDeviceMode: ComputeDeviceMode {
        didSet { defaults.set(computeDeviceMode.rawValue, forKey: Keys.computeDeviceMode) }
    }

    public var appLanguage: AppLanguage {
        didSet { defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage) }
    }

    public var customHotKey: HotKeyBinding? {
        didSet {
            if let customHotKey, let data = try? JSONEncoder().encode(customHotKey) {
                defaults.set(data, forKey: Keys.customHotKey)
            } else {
                defaults.removeObject(forKey: Keys.customHotKey)
            }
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
        }
    }

    public var litePopoverWidgets: [PopoverWidgetID] {
        didSet {
            defaults.set(litePopoverWidgets.map(\.rawValue), forKey: Keys.litePopoverWidgets)
        }
    }

    public var popoverCustomWidth: Double {
        didSet { defaults.set(popoverCustomWidth, forKey: Keys.popoverCustomWidth) }
    }

    public var popoverCustomHeight: Double {
        didSet { defaults.set(popoverCustomHeight, forKey: Keys.popoverCustomHeight) }
    }

    public var litePopoverCustomWidth: Double {
        didSet { defaults.set(litePopoverCustomWidth, forKey: Keys.litePopoverCustomWidth) }
    }

    public var litePopoverCustomHeight: Double {
        didSet { defaults.set(litePopoverCustomHeight, forKey: Keys.litePopoverCustomHeight) }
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

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        if defaults.object(forKey: Keys.mlxIdleTimeoutMinutes) != nil {
            self.mlxIdleTimeoutMinutes = defaults.integer(forKey: Keys.mlxIdleTimeoutMinutes)
        } else {
            self.mlxIdleTimeoutMinutes = 10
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
        self.lanWebEnabled = defaults.bool(forKey: Keys.lanWebEnabled)
        let savedPort = defaults.integer(forKey: Keys.lanWebPort)
        self.lanWebPort = savedPort > 0 ? savedPort : 8766
        self.lanWebOutputDir = defaults.string(forKey: Keys.lanWebOutputDir)
            ?? ("~/Downloads/LocalOCR-Web" as NSString).expandingTildeInPath
        self.lanShowQRCode = defaults.bool(forKey: Keys.lanShowQRCode)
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
        self.subtitleModel = defaults.string(forKey: Keys.subtitleModel) ?? Self.defaultWhisperModel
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
        } else if defaults.bool(forKey: Keys.subtitleTranslateEnabled) {
            self.subtitleTranslateMode = .bilingual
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
        self.activeGlossaryID = defaults.string(forKey: Keys.activeGlossaryID) ?? ""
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
    }
}
