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
    }

    nonisolated public static let defaultVLMModel = "mlx-community/PaddleOCR-VL-1.6-5bit"
    nonisolated public static let defaultLayoutModel = "HashNuke/pp-doclayout-v3-mlx"
    /// The whisper.cpp model: installed with the subtitle tools, and the model a job falls back to.
    nonisolated public static let defaultWhisperModel = "ggml-large-v3-turbo-q5_0.bin"
    /// The model new installs transcribe with, once it is installed (until then, the whisper.cpp model).
    nonisolated public static let defaultTranscribeModel = "mlx-community/Qwen3-ASR-0.6B-8bit"
    nonisolated public static let defaultTranslationModel = "mlx-community/HY-MT1.5-1.8B-4bit"

    private let defaults: UserDefaults

    public var ocrBasePath: String {
        didSet { defaults.set(ocrBasePath, forKey: Keys.ocrBasePath) }
    }

    public var routingMode: RoutingMode {
        didSet { defaults.set(routingMode.rawValue, forKey: Keys.routingMode) }
    }

    /// Freeze all displays with ScreenCaptureKit at T=0 so dropdown menus and tooltips stay visible.
    public var freezeScreenOnCapture: Bool {
        didSet { defaults.set(freezeScreenOnCapture, forKey: Keys.freezeScreenOnCapture) }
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

    /// Use the installed 1.8B sibling of a larger Hy-MT model as a speculative-decoding draft (experimental).
    public var translationSpeculativeDecoding: Bool {
        didSet { defaults.set(translationSpeculativeDecoding, forKey: Keys.translationSpeculativeDecoding) }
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

    /// Six digits a browser must enter before it can use the LAN page (see `LANAccessGate`).
    public var lanAccessCode: String {
        didSet { defaults.set(lanAccessCode, forKey: Keys.lanAccessCode) }
    }

    /// On by default; off lets anyone on the same Wi-Fi in, as before.
    public var lanRequireAccessCode: Bool {
        didSet { defaults.set(lanRequireAccessCode, forKey: Keys.lanRequireAccessCode) }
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

    /// Whether the user (or an install they started) picked the transcription model; until then it follows the default.
    public var hasChosenTranscribeModel: Bool {
        defaults.object(forKey: Keys.subtitleModel) != nil
    }

    /// The aligner that adds word times for speech models that give only text ("" = off).
    public var selectedWordTimesModel: String {
        didSet { defaults.set(selectedWordTimesModel, forKey: Keys.selectedWordTimesModel) }
    }

    /// The user switched word timing off (an empty selection that was set, not the empty default).
    public var hasTurnedOffWordTimes: Bool {
        defaults.object(forKey: Keys.selectedWordTimesModel) != nil && selectedWordTimesModel.isEmpty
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

    public var subtitleTranslateMode: SubtitleTranslateMode {
        didSet {
            defaults.set(subtitleTranslateMode.rawValue, forKey: Keys.subtitleTranslateMode)
        }
    }

    public var translationPersona: TranslationPersona {
        didSet { defaults.set(translationPersona.rawValue, forKey: Keys.translationPersona) }
    }

    public var customPersonaPrompt: String {
        didSet { defaults.set(customPersonaPrompt, forKey: Keys.customPersonaPrompt) }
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
        didSet {
            defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            if isAppInstance { publishLanguage() }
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

    public var popoverWidgetSizes: [String: PopoverWidgetSize] {
        didSet {
            let raw = popoverWidgetSizes.mapValues(\.rawValue)
            defaults.set(raw, forKey: Keys.popoverWidgetSizes)
        }
    }

    public var litePopoverWidgetSizes: [String: PopoverWidgetSize] {
        didSet {
            let raw = litePopoverWidgetSizes.mapValues(\.rawValue)
            defaults.set(raw, forKey: Keys.litePopoverWidgetSizes)
        }
    }

    public var popoverWidgetSpans: [String: PopoverWidgetSpan] {
        didSet {
            if let data = try? JSONEncoder().encode(popoverWidgetSpans) {
                defaults.set(data, forKey: Keys.popoverWidgetSpans)
            }
        }
    }

    public var litePopoverWidgetSpans: [String: PopoverWidgetSpan] {
        didSet {
            if let data = try? JSONEncoder().encode(litePopoverWidgetSpans) {
                defaults.set(data, forKey: Keys.litePopoverWidgetSpans)
            }
        }
    }

    public var colorPickerHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(colorPickerHotKey) {
                defaults.set(data, forKey: Keys.colorPickerHotKey)
            }
        }
    }

    public var scrollCaptureHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(scrollCaptureHotKey) {
                defaults.set(data, forKey: Keys.scrollCaptureHotKey)
            }
        }
    }

    public var meetingRecordingHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(meetingRecordingHotKey) {
                defaults.set(data, forKey: Keys.meetingRecordingHotKey)
            }
        }
    }

    /// The red dot on the status bar icon while a meeting is recorded.
    public var showRecordingDot: Bool {
        didSet { defaults.set(showRecordingDot, forKey: Keys.showRecordingDot) }
    }

    public var colorCopyFormat: ColorCopyFormat {
        didSet { defaults.set(colorCopyFormat.rawValue, forKey: Keys.colorCopyFormat) }
    }

    public var scrollCaptureIncludeShadow: Bool {
        didSet { defaults.set(scrollCaptureIncludeShadow, forKey: Keys.scrollCaptureIncludeShadow) }
    }

    public var scrollCaptureOutputDir: String {
        didSet { defaults.set(scrollCaptureOutputDir, forKey: Keys.scrollCaptureOutputDir) }
    }

    public var scrollCaptureAutoOCR: Bool {
        didSet { defaults.set(scrollCaptureAutoOCR, forKey: Keys.scrollCaptureAutoOCR) }
    }

    public var scrollCaptureExportFormats: Set<ScrollExportFormat> {
        didSet { defaults.set(scrollCaptureExportFormats.map(\.rawValue).sorted(), forKey: Keys.scrollCaptureExportFormats) }
    }

    public var scrollCaptureOutputDirectoryURL: URL {
        URL(fileURLWithPath: (scrollCaptureOutputDir as NSString).expandingTildeInPath, isDirectory: true)
    }

    public var meetingRecordingMode: MeetingRecordingMode {
        didSet { defaults.set(meetingRecordingMode.rawValue, forKey: Keys.meetingRecordingMode) }
    }

    public var meetingCaptureSystemAudio: Bool {
        didSet { defaults.set(meetingCaptureSystemAudio, forKey: Keys.meetingCaptureSystemAudio) }
    }

    public var meetingCaptureMicrophone: Bool {
        didSet { defaults.set(meetingCaptureMicrophone, forKey: Keys.meetingCaptureMicrophone) }
    }

    /// After a meeting recording is saved, queue it for subtitles right away. On by default; the full app only (Lite has no speech recognition).
    public var meetingAutoTranscribe: Bool {
        didSet { defaults.set(meetingAutoTranscribe, forKey: Keys.meetingAutoTranscribe) }
    }

    /// Text region detector for comic and PDF translation ("" = off, lay out by text lines).
    public var selectedTextRegionsModel: String {
        didSet { defaults.set(selectedTextRegionsModel, forKey: Keys.selectedTextRegionsModel) }
    }

    /// Reader for small crops of lettering and handwriting in comics ("" = off: Apple Vision and fine recognition only).
    public var selectedCropTextModel: String {
        didSet { defaults.set(selectedCropTextModel, forKey: Keys.selectedCropTextModel) }
    }

    /// A second text-region model whose boxes are added to the first's ("" = off, the default).
    public var secondTextRegionsModel: String {
        didSet { defaults.set(secondTextRegionsModel, forKey: Keys.secondTextRegionsModel) }
    }

    /// The user turned the crop reader off (as opposed to never having installed one).
    public var hasTurnedOffCropText: Bool {
        defaults.object(forKey: Keys.selectedCropTextModel) != nil && selectedCropTextModel.isEmpty
    }

    /// Inpainting model that erases text from images ("" = off, fill with the background colour).
    public var selectedInpaintModel: String {
        didSet { defaults.set(selectedInpaintModel, forKey: Keys.selectedInpaintModel) }
    }

    /// Voice activity model run before transcription ("" = off, transcribe everything).
    public var selectedVADModel: String {
        didSet { defaults.set(selectedVADModel, forKey: Keys.selectedVADModel) }
    }

    /// Speaker separation model ("" = off).
    public var selectedSpeakersModel: String {
        didSet { defaults.set(selectedSpeakersModel, forKey: Keys.selectedSpeakersModel) }
    }

    /// Put "说话人 1：" in front of subtitle lines (meetings and video subtitles). Off by default.
    public var subtitleSpeakerLabels: Bool {
        didSet { defaults.set(subtitleSpeakerLabels, forKey: Keys.subtitleSpeakerLabels) }
    }

    /// How many people speak, if the user knows (0 = unknown). Only a hint for merging voices.
    public var subtitleSpeakerCount: Int {
        didSet { defaults.set(subtitleSpeakerCount, forKey: Keys.subtitleSpeakerCount) }
    }

    /// For each role (`ModelRole.rawValue`), the model it used before the last update or switch.
    public var previousModelByRole: [String: String] {
        didSet { defaults.set(previousModelByRole, forKey: Keys.previousModelByRole) }
    }

    public var meetingOutputDir: String {
        didSet { defaults.set(meetingOutputDir, forKey: Keys.meetingOutputDir) }
    }

    public var meetingOutputDirectoryURL: URL {
        URL(fileURLWithPath: (meetingOutputDir as NSString).expandingTildeInPath, isDirectory: true)
    }

    public var appAppearanceMode: AppAppearanceMode {
        didSet { defaults.set(appAppearanceMode.rawValue, forKey: Keys.appAppearanceMode) }
    }

    public var buttonHoverStyle: ButtonHoverStyle {
        didSet { defaults.set(buttonHoverStyle.rawValue, forKey: Keys.buttonHoverStyle) }
    }

    public var autoCheckAppUpdates: Bool {
        didSet { defaults.set(autoCheckAppUpdates, forKey: Keys.autoCheckAppUpdates) }
    }

    public var autoDownloadAppUpdates: Bool {
        didSet { defaults.set(autoDownloadAppUpdates, forKey: Keys.autoDownloadAppUpdates) }
    }

    public var lastAppUpdateCheckTime: Double {
        didSet { defaults.set(lastAppUpdateCheckTime, forKey: Keys.lastAppUpdateCheckTime) }
    }

    public var skippedAppUpdateVersion: String {
        didSet { defaults.set(skippedAppUpdateVersion, forKey: Keys.skippedAppUpdateVersion) }
    }

    public var subtitleCustomHotwords: String {
        didSet { defaults.set(subtitleCustomHotwords, forKey: Keys.subtitleCustomHotwords) }
    }

    public var subtitlePhoneticCorrectionEnabled: Bool {
        didSet { defaults.set(subtitlePhoneticCorrectionEnabled, forKey: Keys.subtitlePhoneticCorrectionEnabled) }
    }

    public var subtitleLLMProofreadMode: SubtitleLLMProofreadMode {
        didSet { defaults.set(subtitleLLMProofreadMode.rawValue, forKey: Keys.subtitleLLMProofreadMode) }
    }

    public var subtitleProofreadProvider: SubtitleProofreadProvider {
        didSet { defaults.set(subtitleProofreadProvider.rawValue, forKey: Keys.subtitleProofreadProvider) }
    }

    public var selectedProofreadModel: String {
        didSet { defaults.set(selectedProofreadModel, forKey: Keys.selectedProofreadModel) }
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
    }
}
