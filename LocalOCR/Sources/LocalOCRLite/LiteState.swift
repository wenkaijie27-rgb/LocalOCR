import AppKit
import Foundation
import LocalOCRCore
import Observation
import SwiftUI

public enum LiteTranslationEngine: String, CaseIterable, Identifiable, Sendable {
    case google
    case microsoft
    case appleOffline
    case customAPI = "custom_api"

    public var id: String { rawValue }

    public init(from engine: TranslationEngine) {
        switch engine {
        case .google: self = .google
        case .microsoft: self = .microsoft
        case .appleOffline: self = .appleOffline
        case .customAPI: self = .customAPI
        case .localMLX: self = .google
        }
    }

    public var coreEngine: TranslationEngine {
        switch self {
        case .google: .google
        case .microsoft: .microsoft
        case .appleOffline: .appleOffline
        case .customAPI: .customAPI
        }
    }

    public func localizedName(_ lang: AppLanguage) -> String {
        coreEngine.localizedDisplayName(lang)
    }

    public func localizedShortLabel(_ lang: AppLanguage) -> String {
        coreEngine.localizedShortLabel(lang)
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        coreEngine.localizedTierDescription(lang)
    }
}

public enum LiteOCRStatus: Equatable, Sendable {
    case idle
    case capturing
    case analyzing
    case completed(elapsedMs: Int, charCount: Int, isVerticalJP: Bool)
    case emptyCapture
    case error(String)
}

public struct LiteOCRItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sourceText: String
    public let elapsedMs: Int
    public let isVerticalJapanese: Bool
    public var translatedText: String?
    public var translationEngineLabel: String?
    public var targetLangBadge: String?
    public var isTranslating: Bool
    /// Why the last translation failed. Kept apart from `translatedText` so it can never be copied as a translation.
    public var translationError: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceText: String,
        elapsedMs: Int,
        isVerticalJapanese: Bool,
        translatedText: String? = nil,
        translationEngineLabel: String? = nil,
        targetLangBadge: String? = nil,
        isTranslating: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceText = sourceText
        self.elapsedMs = elapsedMs
        self.isVerticalJapanese = isVerticalJapanese
        self.translatedText = translatedText
        self.translationEngineLabel = translationEngineLabel
        self.targetLangBadge = targetLangBadge
        self.isTranslating = isTranslating
    }
}

public enum LiteMainWindowTab: String, CaseIterable, Identifiable, Sendable {
    case capture
    case convert
    case meeting

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("截屏与工具", "Capture & Tools", lang)
        case .convert: L10n.t("格式转换", "Convert Media", lang)
        case .meeting: L10n.t("会议录制", "Meeting Rec", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("Vision 截屏识别、即时翻译、长截屏与像素取色", "Vision OCR, live translate, scroll stitch & color loupe", lang)
        case .convert: L10n.t("音视频转码与文档格式互转", "Media transcode & document format conversion", lang)
        case .meeting: L10n.t("底层直录系统声音与麦克风（零注入）", "Stealth ScreenCaptureKit system + mic capture", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .capture: "viewfinder"
        case .convert: "arrow.triangle.2.circlepath"
        case .meeting: "waveform.badge.mic"
        }
    }
}

public enum LiteSettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case appearance
    case ocr
    case translation
    case diagnostics

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .general: L10n.t("通用与快捷键", "General & Keys", lang)
        case .appearance: L10n.t("界面与外观", "Appearance & Layout", lang)
        case .ocr: L10n.t("OCR 与 Vision", "OCR & Vision", lang)
        case .translation: L10n.t("翻译引擎", "Translation", lang)
        case .diagnostics: L10n.t("排障与日志", "Diagnostics & Logs", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .general: L10n.t("语言、快捷键、取色长截屏、更新和备份", "Language, shortcuts, capture tools, updates and backup", lang)
        case .appearance: L10n.t("主题、按钮动效和菜单栏弹窗布局", "Theme, hover effects and menu bar layout", lang)
        case .ocr: L10n.t("冻屏截屏、计算设备与系统识别参数", "Freeze capture, compute and Vision parameters", lang)
        case .translation: L10n.t("在线、离线与自定义接口翻译", "Online, offline and custom API translation", lang)
        case .diagnostics: L10n.t("AI 排障提示词、诊断日志、修复提案与只读调试接口", "AI prompts, diagnostic logs, fix patches and local debug interfaces", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.pointed.fill"
        case .ocr: "text.viewfinder"
        case .translation: "character.bubble.fill"
        case .diagnostics: "stethoscope"
        }
    }
}

@MainActor
@Observable
public final class LiteInteractionState {
    var hoveredID: String?
    var copiedID: String?
    var mainDropTargeted: Bool = false
    var selectedMainTab: LiteMainWindowTab = .capture
    var selectedSettingsTab: LiteSettingsTab = .general
    var settingsSearchQuery: String = ""
    var settingsSearchSelection: Int = 0
    var settingsScrollTarget: String? = nil
    var settingsHighlight: String? = nil
    var envStatusFFmpegOK: Bool = LocalModelScanner.findExecutable("ffmpeg") != nil
    var onboardingStepRaw: Int = 0
    var byokAPIKeyDraft: String = ""
    var byokKeySavedHint: String?
    var screenRecordingGranted: Bool = EnvironmentSetupManager.isScreenRecordingGranted()
    var accessibilityGranted: Bool = EnvironmentSetupManager.isAccessibilityGranted()
    let hardwareProfile: HardwareProfile = HardwareProfile.detect()
    let parallaxStore = ParallaxHoverStore()
    let hotKeyRecorder = HotKeyRecorderState()
    let colorHotKeyRecorder = HotKeyRecorderState()
    let scrollHotKeyRecorder = HotKeyRecorderState()
    let meetingHotKeyRecorder = HotKeyRecorderState()
    let popoverStudio = PopoverStudioState()
    /// The undo toast after 「清空」, in the main window and the popover.
    let historyActions = DestructiveActionCenter()
    /// Undo toast & reset sheet state for Lite settings.
    let settingsActions = DestructiveActionCenter()
    var showingResetChoiceSheet: Bool = false
    // Phase 4 Diagnostics, AI Prompts, Safe Patch & Local MCP UI state
    var selectedDiagnosticDomain: PicktypeFailureDomain = .captureAndPermissions
    var selectedPromptTemplate: AIDiagnosticPromptTemplate = .conversationalGuide
    var diagnosticUserDescription: String = ""
    var diagnosticStorageStats: DiagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
    var diagnosticStatusMessage: String? = nil
    var showingFixImportSheet: Bool = false
    var fixImportDraftText: String = ""
    var fixImportError: String? = nil
    var pendingFixPatchPreview: PicktypeFixPatchPreview? = nil
    var localMCPStatus: LocalMCPStatus = LocalMCPStatus()
    var showingMCPTokenPlaintext: Bool = false
    var draftLiteWidgets: [PopoverWidgetID] = []
    var popoverSaveNotice: String? = nil
    var translationTestInput: String = "君の名は。Quick Vision OCR & Live Translation test."
    var translationTestOutput: String = ""
    var translationTestMeta: String = ""
    var isTestingTranslation: Bool = false

    let appearancePreviewParallax = ParallaxHoverStore()
    let pipelineTelemetry = PipelineTelemetryStore()
    let capturePipelineUI = PipelineStripUIState()
    let mediaPipelineUI = PipelineStripUIState()
    let documentPipelineUI = PipelineStripUIState()
    var backupIncludePresets: Bool = true
    var backupStatusMessage: String? = nil
    var backupErrorMessage: String? = nil

    private var copiedClearTask: Task<Void, Never>?

    public init() {}

    func refreshPermissions() {
        screenRecordingGranted = EnvironmentSetupManager.isScreenRecordingGranted()
        accessibilityGranted = EnvironmentSetupManager.isAccessibilityGranted()
    }

    func flashCopied(_ id: String) {
        copiedClearTask?.cancel()
        copiedID = id
        copiedClearTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                if self?.copiedID == id {
                    self?.copiedID = nil
                }
            } catch {
                // Cancelled
            }
        }
    }
}

@MainActor
@Observable
public final class LiteOCRCoordinator {
    public private(set) var status: LiteOCRStatus = .idle
    public private(set) var history: [LiteOCRItem] = []

    public let settings: AppSettings
    public var onStatusChanged: ((LiteOCRStatus) -> Void)?
    /// A translation started or ended: the status bar redraws, the HUD does not start over.
    public var onTranslatingChanged: (() -> Void)?
    public var onTranslationAnnounced: ((_ itemID: UUID, _ announcement: TranslationAnnouncement) -> Void)?
    public var telemetry: PipelineTelemetryStore?
    /// The last run started from a screenshot (not a dropped file), so capturing again makes sense.
    public private(set) var lastInputWasCapture = false

    private let captureProvider: any ScreenCaptureProviding
    private let visionEngine = VisionOCREngine()
    private let translationService = TranslationService()
    private let clipboard = ClipboardService()

    private var activeTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var idleResetTask: Task<Void, Never>?
    /// Only the newest translation run may write its outcome.
    private var translateRun = 0
    /// What the last 「清空」 removed, kept for its undo.
    private var clearedHistory: [LiteOCRItem] = []
    private var clearRun = 0
    private var translatingItemID: UUID?
    /// The item whose translation the HUD is waiting for.
    private var hudTranslationID: UUID?
    /// The original of a failed run. `owned` files are our own captures and are deleted when no longer needed.
    private var retrySource: (url: URL, owned: Bool)?

    public init(settings: AppSettings, captureProvider: any ScreenCaptureProviding = SystemScreenCaptureProvider()) {
        self.settings = settings
        self.captureProvider = captureProvider
        if settings.translationEngine == .localMLX {
            settings.translationEngine = .google
        }
    }

    public var latestItem: LiteOCRItem? {
        history.first
    }

    public var isAnyBusy: Bool {
        if case .capturing = status { return true }
        if case .analyzing = status { return true }
        return history.contains(where: \.isTranslating)
    }

    public func warmupVision() {
        let cpuOnly = settings.computeDeviceMode == .cpuOnly
        Task.detached(priority: .utility) {
            await VisionOCREngine().warmup(cpuOnly: cpuOnly)
        }
    }

    /// The original of the failed run is still there.
    public var canRetryLast: Bool {
        retrySource.map { FileManager.default.fileExists(atPath: $0.url.path) } ?? false
    }

    /// Runs the failed recognition again on the same original.
    public func retryLast() {
        guard canRetryLast, let source = retrySource else { return }
        retrySource = nil
        activeTask?.cancel()
        idleResetTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.recognize(source.url, owned: source.owned)
        }
    }

    private func dropRetrySource() {
        if let source = retrySource, source.owned { try? FileManager.default.removeItem(at: source.url) }
        retrySource = nil
    }

    public func startScreenshotOCR() {
        activeTask?.cancel()
        idleResetTask?.cancel()
        dropRetrySource()
        lastInputWasCapture = true

        activeTask = Task { [weak self] in
            guard let self else { return }
            self.setStatus(.capturing)
            DiagnosticSessionStore.shared.record(
                level: .info,
                domain: .captureAndPermissions,
                source: "LiteOCRCoordinator",
                message: "Started interactive screenshot capture (freeze=\(self.settings.freezeScreenOnCapture))"
            )
            do {
                guard let captured = try await self.captureProvider.captureInteractive(excludeOwnApp: false) else {
                    self.setStatus(.idle)
                    return
                }
                SoundFeedbackService.shared.play(.captureShutter, enabled: self.settings.playSound)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: captured.fileURL)
                    return
                }
                await self.recognize(captured.fileURL, owned: true, cgImage: captured.cgImage)
            } catch is CancellationError {
                self.setStatus(.idle)
            } catch {
                self.setStatus(.error(error.localizedDescription))
                self.scheduleIdleReset(after: .seconds(3.0))
            }
        }
    }

    public func recognizeImageFile(_ url: URL) {
        activeTask?.cancel()
        idleResetTask?.cancel()
        dropRetrySource()
        lastInputWasCapture = false

        activeTask = Task { [weak self] in
            await self?.recognize(url, owned: false)
        }
    }

    private func recognize(_ url: URL, owned: Bool, cgImage: CGImage? = nil) async {
        let shotBP = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: true, mlxReady: false)
        telemetry?.beginRun(.screenshotOCR, blueprint: shotBP, inputCount: 1)
        if settings.freezeScreenOnCapture {
            telemetry?.enterStage(.screenshotOCR, stage: .shotFreeze, blueprint: shotBP, progress: 0.25, detail: nil)
        }
        telemetry?.enterStage(.screenshotOCR, stage: .shotVision, blueprint: shotBP, progress: 0.55, detail: nil)
        setStatus(.analyzing)
        do {
            let res: VisionAnalysisResult
            let visionOptions = settings.makeVisionOptions()
            if let cgImage {
                res = try await visionEngine.recognize(
                    cgImage: cgImage,
                    options: visionOptions
                )
            } else {
                res = try await visionEngine.recognize(
                    imageURL: url,
                    options: visionOptions
                )
            }
            if owned { try? FileManager.default.removeItem(at: url) }
            guard !Task.isCancelled else { return }

            let cleaned = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                setStatus(.emptyCapture)
                scheduleIdleReset(after: .seconds(1.8))
                return
            }

            clipboard.write(cleaned)
            SoundFeedbackService.shared.play(.ocrComplete, enabled: settings.playSound)

            let item = LiteOCRItem(
                sourceText: cleaned,
                elapsedMs: res.elapsedMs,
                isVerticalJapanese: res.isVerticalJapanese
            )
            history.insert(item, at: 0)
            if history.count > 10 {
                history.removeLast()
            }

            let chars = cleaned.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
            DiagnosticSessionStore.shared.record(
                level: .info,
                domain: .ocrAndModels,
                source: "LiteOCRCoordinator",
                message: "Vision OCR completed in \(res.elapsedMs) ms (\(chars) chars, verticalJP=\(res.isVerticalJapanese))"
            )
            setStatus(.completed(elapsedMs: res.elapsedMs, charCount: chars, isVerticalJP: res.isVerticalJapanese))

            if settings.autoTranslateScreenshot {
                telemetry?.enterStage(.screenshotOCR, stage: .shotTranslate, blueprint: shotBP, progress: 0.85, detail: nil)
                translateItem(id: item.id, overwriteClipboardIfConfigured: true, origin: .automatic)
            } else {
                telemetry?.finishRun(.screenshotOCR, blueprint: shotBP, outputCount: 1)
            }
            scheduleIdleReset(after: .seconds(2.4))
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else {
                if owned { try? FileManager.default.removeItem(at: url) }
                return
            }
            retrySource = (url, owned)
            setStatus(.error(error.localizedDescription))
            scheduleIdleReset(after: .seconds(3.0))
        }
    }

    public func translateItem(id: UUID, overwriteClipboardIfConfigured: Bool = false, origin: TranslationOrigin = .window) {
        guard let item = history.first(where: { $0.id == id }) else { return }
        let source = item.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }

        translateTask?.cancel()
        if let previous = translatingItemID, previous != id {
            mutateItem(id: previous) { $0.isTranslating = false }
        }
        if let waiting = hudTranslationID, origin != .hud { onTranslationAnnounced?(waiting, .superseded) }
        hudTranslationID = origin == .hud ? id : nil
        translateRun += 1
        let run = translateRun
        translatingItemID = id
        mutateItem(id: id) { entry in
            // The old translation goes away now, so a failure can never leave it looking like the new one.
            entry.translatedText = nil
            entry.translationEngineLabel = nil
            entry.targetLangBadge = nil
            entry.translationError = nil
            entry.isTranslating = true
        }
        onTranslatingChanged?()
        if origin == .hud { onTranslationAnnounced?(id, .translating) }

        let liteEngine = LiteTranslationEngine(from: settings.translationEngine)
        let targetLang = settings.translationTargetLang
        let options = TranslationRequestOptions(
            persona: settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: nil,
            mlxModel: nil,
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: KeychainStore.loadAPIKey() ?? "",
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled,
            fallbackToOnlineOnAppleUnavailable: true
        )
        let service = self.translationService

        translateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await service.translate(
                    text: source,
                    targetLang: targetLang,
                    engine: liteEngine.coreEngine,
                    mlxManager: nil,
                    options: options
                )
                guard self.translateRun == run else { return }
                self.hudTranslationID = nil
                if Task.isCancelled {
                    self.mutateItem(id: id) { $0.isTranslating = false }
                    self.onTranslatingChanged?()
                    return
                }
                self.mutateItem(id: id) { entry in
                    entry.translatedText = res.translatedText
                    entry.translationEngineLabel = res.engineLabel
                    entry.targetLangBadge = targetLang.shortBadge
                    entry.isTranslating = false
                }
                self.onTranslatingChanged?()
                let shotBP = PipelineBlueprintFactory.screenshotOCR(settings: self.settings, isLite: true, mlxReady: false)
                self.telemetry?.finishRun(.screenshotOCR, blueprint: shotBP, outputCount: 1)
                DiagnosticSessionStore.shared.record(
                    level: .info,
                    domain: .translationAndComic,
                    source: "LiteOCRCoordinator",
                    message: "Translated via \(res.engineLabel) in \(res.elapsedMs) ms"
                )

                let copied = overwriteClipboardIfConfigured && self.settings.copyTranslationToClipboard && !res.translatedText.isEmpty
                if copied {
                    self.clipboard.write(res.translatedText)
                    SoundFeedbackService.shared.play(.copyClick, enabled: self.settings.playSound)
                }
                if copied || origin == .hud {
                    self.onTranslationAnnounced?(id, .done(text: res.translatedText, engineLabel: res.engineLabel, copied: copied))
                }
            } catch {
                guard self.translateRun == run else { return }
                self.hudTranslationID = nil
                // A cancelled request surfaces as CancellationError or as URLError.cancelled.
                let cancelled = Task.isCancelled || error is CancellationError
                self.mutateItem(id: id) { entry in
                    entry.isTranslating = false
                    entry.translationError = cancelled ? nil : error.localizedDescription
                }
                self.onTranslatingChanged?()
                if !cancelled {
                    DiagnosticSessionStore.shared.record(
                        level: .error,
                        domain: .translationAndComic,
                        source: "LiteOCRCoordinator",
                        message: "Translation failed (\(liteEngine.rawValue))",
                        detail: error.localizedDescription
                    )
                    if origin != .window {
                        self.onTranslationAnnounced?(id, .failed(message: error.localizedDescription))
                    }
                }
            }
        }
    }

    public func copyOriginal(id: UUID) {
        guard let item = history.first(where: { $0.id == id }), !item.sourceText.isEmpty else { return }
        clipboard.write(item.sourceText)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
    }

    public func copyTranslation(id: UUID) {
        guard let item = history.first(where: { $0.id == id }),
              let tr = item.translatedText,
              !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        clipboard.write(tr)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
    }

    @discardableResult
    public func clearHistory() -> UndoableDeletion? {
        guard !history.isEmpty else { return nil }
        clearedHistory = history
        history.removeAll()
        clearRun += 1
        let run = clearRun
        let message = L10n.t("已清空 \(clearedHistory.count) 条记录", "Cleared \(clearedHistory.count) captures", settings.appLanguage)
        return UndoableDeletion(message: message) { [weak self] in
            guard let self, self.clearRun == run, !self.clearedHistory.isEmpty else { return false }
            // Captures made since then stay on top.
            self.history = Array((self.history + self.clearedHistory).prefix(10))
            self.clearedHistory = []
            return true
        }
    }

    private func mutateItem(id: UUID, _ update: (inout LiteOCRItem) -> Void) {
        if let idx = history.firstIndex(where: { $0.id == id }) {
            update(&history[idx])
        } else if let idx = clearedHistory.firstIndex(where: { $0.id == id }) {
            // Work that ends after 「清空」 still reaches the item, in case the user undoes it.
            update(&clearedHistory[idx])
        }
    }

    private func setStatus(_ newStatus: LiteOCRStatus) {
        status = newStatus
        if case .error(let msg) = newStatus {
            DiagnosticSessionStore.shared.record(level: .error, domain: .captureAndPermissions, source: "LiteOCRCoordinator", message: msg)
            SoundFeedbackService.shared.play(.error, enabled: settings.playSound)
        }
        onStatusChanged?(newStatus)
    }

    private func scheduleIdleReset(after duration: Duration) {
        idleResetTask?.cancel()
        idleResetTask = Task { [weak self] in
            do {
                try await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                self?.setStatus(.idle)
            } catch {
                // Cancelled
            }
        }
    }
}

struct LiteGlassPillButton: View {
    let id: String
    let title: String
    let copiedTitle: String?
    let systemImage: String?
    let uiState: LiteInteractionState
    let compact: Bool
    let action: () -> Void

    init(
        id: String,
        title: String,
        copiedTitle: String? = "✓",
        systemImage: String? = nil,
        uiState: LiteInteractionState,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.copiedTitle = copiedTitle
        self.systemImage = systemImage
        self.uiState = uiState
        self.compact = compact
        self.action = action
    }

    private var isHovered: Bool { uiState.hoveredID == id }
    private var isCopied: Bool { uiState.copiedID == id }

    var body: some View {
        Button {
            if copiedTitle != nil { uiState.flashCopied(id) }
            action()
        } label: {
            HStack(spacing: 4) {
                if isCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: compact ? 9.5 : 11, weight: .bold))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10 : 11.5, weight: .medium))
                }
                if !title.isEmpty || isCopied {
                    Text(isCopied ? (copiedTitle ?? title) : title)
                        .font(.system(size: compact ? 11 : 12, weight: .medium))
                }
            }
            .foregroundStyle(isCopied ? Color.green : (isHovered ? Color.primary : Color.primary.opacity(0.88)))
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 4.5 : 6)
            .background(isCopied ? Color.green.opacity(0.18) : (isHovered ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08)), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(isCopied ? Color.green.opacity(0.45) : (isHovered ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.12)), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                uiState.hoveredID = id
                NSCursor.pointingHand.push()
            } else {
                if uiState.hoveredID == id { uiState.hoveredID = nil }
                NSCursor.pop()
            }
        }
    }
}
