import AppKit
import LocalOCRCore
import Observation
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case appearance
    case ocr
    case translation
    case subtitle
    case lexicon
    case models
    case modelLibrary
    case lan
    case advanced
    case diagnostics

    public var id: String { rawValue }

    public var title: String {
        localizedTitle(.zhHans)
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .general: L10n.t("通用与快捷键", "General & Keys", lang)
        case .appearance: L10n.t("界面与外观", "Appearance & Layout", lang)
        case .ocr: L10n.t("OCR 引擎", "OCR Engine", lang)
        case .subtitle: L10n.t("视频字幕", "Subtitles", lang)
        case .lexicon: L10n.t("领域词库", "Lexicon", lang)
        case .models: L10n.t("模型选择", "Model Selection", lang)
        case .modelLibrary: L10n.t("模型下载", "Model Library", lang)
        case .lan: L10n.t("局域网服务", "LAN Web", lang)
        case .advanced: L10n.t("高级设置", "Advanced", lang)
        case .diagnostics: L10n.t("排障与日志", "Diagnostics & Logs", lang)
        case .translation: L10n.t("翻译与漫画", "Translate & Manga", lang)
        }
    }

    public var subtitle: String {
        localizedSubtitle(.zhHans)
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .general: L10n.t("语言、快捷键、更新和备份", "Language, shortcuts, updates and backup", lang)
        case .appearance: L10n.t("主题、按钮动效和菜单栏弹窗布局", "Theme, hover effects and menu bar layout", lang)
        case .ocr: L10n.t("识别方式、计算设备和模型内存", "Recognition, compute and model memory", lang)
        case .subtitle: L10n.t("语音识别、字幕格式和校对", "Speech recognition, formats and proofreading", lang)
        case .lexicon: L10n.t("字幕、截图识别和翻译共用的一份词库", "One lexicon shared by subtitles, OCR and translation", lang)
        case .models: L10n.t("每个环节正在使用的模型与回退", "Active models and fallbacks for each role", lang)
        case .modelLibrary: L10n.t("按能力与角色浏览、对比评分并下载模型", "Browse, compare benchmarks, and download models by role", lang)
        case .lan: L10n.t("同一 Wi-Fi 下的设备用浏览器上传文件", "Upload files from devices on the same Wi-Fi", lang)
        case .advanced: L10n.t("框架底层参数、单模型微调与实时硬件诊断", "Framework tuning, per-model overrides and live diagnostics", lang)
        case .diagnostics: L10n.t("AI 排障提示词、诊断日志、修复提案与只读调试接口", "AI prompts, diagnostic logs, fix patches and local debug interfaces", lang)
        case .translation: L10n.t("翻译引擎、风格、漫画和翻译记忆", "Engine, style, manga and translation memory", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.pointed.fill"
        case .ocr: "text.viewfinder"
        case .subtitle: "captions.bubble.fill"
        case .lexicon: "books.vertical.fill"
        case .models: "slider.horizontal.3"
        case .modelLibrary: "arrow.down.circle.fill"
        case .lan: "network"
        case .advanced: "wrench.and.screwdriver.fill"
        case .diagnostics: "stethoscope"
        case .translation: "character.bubble.fill"
        }
    }
}

public enum AdvancedFrameworkKind: String, CaseIterable, Identifiable, Sendable {
    case mlx
    case coreML
    case vision
    case speech

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .mlx: "MLX"
        case .coreML: "CoreML / ONNX"
        case .vision: "Apple Vision"
        case .speech: L10n.t("语音与音频", "Speech & Audio", lang)
        }
    }
}

public enum AdvancedModelTuningKind: String, CaseIterable, Identifiable, Sendable {
    case fineOCR
    case translation
    case textRegions
    case inpaint

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .fineOCR: L10n.t("精识别 VLM", "Fine OCR VLM", lang)
        case .translation: L10n.t("本地翻译", "Translation", lang)
        case .textRegions: L10n.t("文字区域检测", "Text regions", lang)
        case .inpaint: L10n.t("擦字补画", "Inpainting", lang)
        }
    }
}

public enum MainWindowTab: String, CaseIterable, Identifiable, Sendable {
    case capture
    case batch
    case subtitle
    case convert
    case meeting

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("截屏与工具", "Capture & Tools", lang)
        case .batch: L10n.t("批量 OCR / 漫画", "Batch OCR", lang)
        case .subtitle: L10n.t("视频生成字幕", "Subtitles", lang)
        case .convert: L10n.t("格式转换", "Convert Media", lang)
        case .meeting: L10n.t("会议录制", "Meeting Rec", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("截屏 OCR、长截屏、取色与即时翻译", "Screenshot OCR, scroll stitch, color picker & translate", lang)
        case .batch: L10n.t("PDF / 漫画 CBZ / 图片批量识别与原位翻译", "Batch PDF, manga CBZ & image recognition/translation", lang)
        case .subtitle: L10n.t("Whisper 音频/视频转录与双语时间轴", "Whisper transcription & bilingual subtitles", lang)
        case .convert: L10n.t("音视频转码与文档格式互转", "Media transcode & document format conversion", lang)
        case .meeting: L10n.t("底层直录系统声音与麦克风（零注入）", "Stealth ScreenCaptureKit system + mic capture", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .capture: "viewfinder"
        case .batch: "doc.on.doc.fill"
        case .subtitle: "captions.bubble.fill"
        case .convert: "arrow.triangle.2.circlepath"
        case .meeting: "waveform.badge.mic"
        }
    }
}

@MainActor
@Observable
final class UIInteractionState {
    /// 「这次用的词」 editor in the subtitle window.
    let subtitleTermsEditor = SessionTermsEditorState()
    var hoveredID: String?
    var copiedID: String?
    var mainDropTargeted = false
    var popoverDropTargeted = false
    var batchDropTargeted = false
    var subtitleDropTargeted = false
    var settingsHealthResult: String?
    var customRepoInput: String = ""
    var selectedOnboardingRepos: Set<String> = Set(ModelCatalog.defaultBundleRepoIDs)
    var selectedTranslationAndMangaRepos: Set<String> = [
        "mlx-community/HY-MT1.5-1.8B-4bit",
        "ogkalu/comic-text-and-bubble-detector",
        "mlboydaisuke/LaMa-CoreML",
    ]
    var onboardingStepRaw: Int = 0
    var skippedOnboardingStepsRaw: Set<Int> = []
    var onboardingShowSetupLogs: Bool = false
    var onboardingHealth: EnvironmentHealthReport = .placeholder
    /// Every installed model of every role (HF cache, local folders, kept previous versions, speech folder).
    var installedModels: InstalledModels
    var selectedMainTab: MainWindowTab = .capture
    var selectedSettingsTab: SettingsTab = .general
    /// ⌘F in Settings: the query, the card to scroll to, and the card briefly outlined after a jump.
    var settingsSearchQuery: String = ""
    var settingsSearchSelection: Int = 0
    var settingsScrollTarget: String?
    var settingsHighlight: String?
    var selectedModelCapability: ModelCapability = .recognizeText
    var selectedModelRole: ModelRole = .fineOCR
    var modelSortMode: ModelSortMode = .recommended
    var activeBenchmarkPopoverModelID: String? = nil

    // Phase 3 Advanced Settings & Reset UI state
    var selectedAdvancedFramework: AdvancedFrameworkKind = .mlx
    var selectedAdvancedModelRole: AdvancedModelTuningKind = .fineOCR
    var showingResetChoiceSheet: Bool = false
    var runtimeDiagnostics: RuntimeDiagnosticsReport? = nil
    var isLoadingDiagnostics: Bool = false
    var diagnosticsError: String? = nil
    var coreMLCacheSizeText: String = ""
    var coreMLCacheNotice: String? = nil

    // Phase 4 Diagnostics, AI Prompts, Safe Patch & Local MCP UI state
    var selectedDiagnosticDomain: PicktypeFailureDomain = .ocrAndModels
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

    public func selectModelCapability(_ capability: ModelCapability) {
        selectedModelCapability = capability
        if selectedModelRole.capability != capability {
            selectedModelRole = capability.roles.first ?? .fineOCR
        }
    }

    public func openModelLibrary(role: ModelRole) {
        selectedModelCapability = role.capability
        selectedModelRole = role
        selectedSettingsTab = .modelLibrary
    }
    /// Group filters are keyed by role, shown only when a role group has more than eight models.
    var modelFilters: [ModelRole: ModelFilterCriteria] = [:]
    /// Models page: the variant picked in each family row (family key → model id).
    var modelVariantChoice: [String: String] = [:]
    /// Roles whose "not supported yet" section is open, and roles showing every family instead of the first ones.
    var modelUnsupportedExpanded: Set<ModelRole> = []
    var modelShowAll: Set<ModelRole> = []
    /// What "添加模型" made of the text typed in.
    var modelAddCandidate: ModelCandidate?
    var modelAddChecking = false
    let catalogDiscovery = ModelCatalogDiscoveryService()
    var modelUninstallMessage: String? = nil
    let hardwareProfile: HardwareProfile = HardwareProfile.detect()
    let parallaxStore = ParallaxHoverStore()
    let hotKeyRecorder = HotKeyRecorderState()
    let colorHotKeyRecorder = HotKeyRecorderState()
    let scrollHotKeyRecorder = HotKeyRecorderState()
    let meetingHotKeyRecorder = HotKeyRecorderState()
    let popoverStudio = PopoverStudioState()
    var draftPopoverWidgets: [PopoverWidgetID] = []
    var popoverSaveNotice: String? = nil

    // v1.4.0 Appearance preview, Backup & Subtitle Term Pack UI state
    let appearancePreviewParallax = ParallaxHoverStore()
    let pipelineTelemetry = PipelineTelemetryStore()
    let capturePipelineUI = PipelineStripUIState()
    let batchPipelineUI = PipelineStripUIState()
    let subtitlePipelineUI = PipelineStripUIState()
    let mediaPipelineUI = PipelineStripUIState()
    let documentPipelineUI = PipelineStripUIState()
    let lexiconPipelineUI = PipelineStripUIState()
    var backupIncludeGlossaries: Bool = true
    var backupStatusMessage: String? = nil
    var backupErrorMessage: String? = nil
    var selectedTermPackCategory: TermPackCategory = .all
    var termPackSearchText: String = ""
    var showPasteTermPackComposer: Bool = false
    var pasteTermPackName: String = ""
    var pasteTermPackContent: String = ""
    var newQuickPresetName: String = ""
    var translationTestInput: String = "君の名は。This is an Apple Silicon local OCR & translation test."
    var translationTestOutput: String = ""
    var translationTestMeta: String = ""
    var isTestingTranslation: Bool = false

    // M1 Unified Translation Hub UI state (never use @State in views)
    var byokAPIKeyDraft: String = ""
    var byokKeySavedHint: String?
    var newGlossaryName: String = ""
    var editingGlossaryID: String = ""
    let lexiconBrowser = LexiconBrowserState()
    /// Delete confirmations and the undo toast of the settings window.
    let lexiconActions = DestructiveActionCenter()
    /// The undo toast after 「清空」, in the main window and the popover.
    let historyActions = DestructiveActionCenter()
    var microphoneAccess = MicrophoneAccess.current
    let subtitleProofread = SubtitleProofreadSession()
    var newTermSource: String = ""
    var newTermTarget: String = ""
    var glossaryStatusMessage: String?
    var tmStatsText: String = L10n.now("读取中…", "Reading…")
    var isClearingTM: Bool = false

    var envStatusVisionOK = true
    var envStatusPythonOK = false
    var envStatusWhisperOK = false
    var envStatusFFmpegOK = false

    private var copiedClearTask: Task<Void, Never>?

    init(
        ocrBasePath: String,
        transcribeBasePath: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Transcribe", isDirectory: true).path
    ) {
        self.installedModels = InstalledModels.empty(ocrBasePath: ocrBasePath)
    }

    func applyScannedState(
        models: InstalledModels,
        pythonOK: Bool,
        whisperOK: Bool,
        ffmpegOK: Bool
    ) {
        installedModels = models
        envStatusPythonOK = pythonOK
        envStatusWhisperOK = whisperOK
        envStatusFFmpegOK = ffmpegOK
        envStatusVisionOK = true
    }

    func refreshModels(ocrBasePath: String) {
        installedModels = installedModels.replacingFolderModels(with: LocalModelScanner.scan(ocrBasePath: ocrBasePath))
    }

    func refreshSpeechModels(transcribeBasePath: String) {
        installedModels = installedModels.replacingSpeechModels(LocalModelScanner.scanSpeechModels(transcribeBasePath: transcribeBasePath))
    }

    func refreshAllModels(ocrBasePath: String, transcribeBasePath: String) {
        installedModels = LocalModelScanner.scanAll(ocrBasePath: ocrBasePath, transcribeBasePath: transcribeBasePath)
    }

    func filter(for role: ModelRole) -> ModelFilterCriteria {
        modelFilters[role] ?? ModelFilterCriteria()
    }

    func refreshEnvironmentStatus(ocrBasePath: String, transcribeBasePath: String) {
        let ocrBase = (ocrBasePath as NSString).expandingTildeInPath
        let py = URL(fileURLWithPath: ocrBase, isDirectory: true).appendingPathComponent(".venv/bin/python").path
        envStatusPythonOK = FileManager.default.isExecutableFile(atPath: py)

        envStatusWhisperOK = LocalModelScanner.findWhisperCLI(transcribeBasePath: transcribeBasePath) != nil
        envStatusFFmpegOK = LocalModelScanner.findExecutable("ffmpeg") != nil
        envStatusVisionOK = true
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
                // Cancelled by subsequent copy
            }
        }
    }
}

struct HoverMenuRow<Leading: View, Trailing: View>: View {
    let id: String
    let uiState: UIInteractionState
    let isProminent: Bool
    let action: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    private var isHovered: Bool { uiState.hoveredID == id }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                leading()
                Spacer(minLength: 6)
                trailing()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(backgroundFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.008 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            if hovering {
                uiState.hoveredID = id
                NSCursor.pointingHand.push()
            } else {
                if uiState.hoveredID == id {
                    uiState.hoveredID = nil
                }
                NSCursor.pop()
            }
        }
    }

    private var backgroundFill: Color {
        if isProminent {
            return isHovered ? Color.accentColor.opacity(0.92) : Color.accentColor.opacity(0.78)
        }
        return isHovered ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)
    }

    private var borderColor: Color {
        if isProminent {
            return isHovered ? Color.primary.opacity(0.32) : Color.primary.opacity(0.16)
        }
        return isHovered ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08)
    }
}

struct HoverGlassPillButton: View {
    let id: String
    let title: String
    let copiedTitle: String?
    let systemImage: String?
    let uiState: UIInteractionState
    let compact: Bool
    let action: () -> Void

    init(
        id: String,
        title: String,
        copiedTitle: String? = L10n.now("✓ 已复制", "✓ Copied"),
        systemImage: String? = nil,
        uiState: UIInteractionState,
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
            if copiedTitle != nil {
                uiState.flashCopied(id)
            }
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
                Text(isCopied ? (copiedTitle ?? title) : title)
                    .font((compact ? Font.caption : Font.callout).weight(.medium))
            }
            .foregroundStyle(isCopied ? Color.green : (isHovered ? Color.primary : Color.primary.opacity(0.88)))
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 4.5 : 6)
            .background(pillBackground, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(pillBorder, lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.025 : 1.0)
        .animation(.easeOut(duration: 0.13), value: isHovered)
        .animation(.easeOut(duration: 0.13), value: isCopied)
        .onHover { hovering in
            if hovering {
                uiState.hoveredID = id
                NSCursor.pointingHand.push()
            } else {
                if uiState.hoveredID == id {
                    uiState.hoveredID = nil
                }
                NSCursor.pop()
            }
        }
    }

    private var pillBackground: Color {
        if isCopied {
            return Color.green.opacity(0.18)
        }
        return isHovered ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08)
    }

    private var pillBorder: Color {
        if isCopied {
            return Color.green.opacity(0.45)
        }
        return isHovered ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.12)
    }
}
