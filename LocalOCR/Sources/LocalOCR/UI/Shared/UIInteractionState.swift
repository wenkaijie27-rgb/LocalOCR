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
    case lan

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
        case .models: L10n.t("模型管理", "Models", lang)
        case .lan: L10n.t("局域网服务", "LAN Web", lang)
        case .translation: L10n.t("翻译与漫画", "Translate & Manga", lang)
        }
    }

    public var subtitle: String {
        localizedSubtitle(.zhHans)
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .general: L10n.t("界面语言、自定义快捷键、自动更新、设置备份与环境自检", "Language, shortcuts, updates, settings backup & diagnostics", lang)
        case .appearance: L10n.t("浅色/深色主题、按钮悬停动效与控制中心状态栏弹窗工作室", "Light/Dark theme, button hover effects & Control Center popover studio", lang)
        case .ocr: L10n.t("Apple Vision 与本地 MLX 调度策略、纯 CPU 软解及内存释放", "Vision/MLX hybrid routing, Pure CPU software mode, and memory management", lang)
        case .subtitle: L10n.t("Whisper CoreML 视频字幕、开源专业术语包、只言片语与 AI 精校", "Whisper subtitles, open-source term packs, custom names & AI proofreading", lang)
        case .lexicon: L10n.t("一份词库同时喂给字幕、截图 OCR、翻译与漫画：分栏词库树、每个模型的前置预算、场景预设与纠错学习", "One lexicon for subtitles, OCR, translation & manga: column tree, per-model budgets, presets & learning", lang)
        case .models: L10n.t("按本机内存智能排序的全部 OCR / 翻译 / 漫画 / Whisper 模型目录", "Complete hardware-sorted OCR, translation, manga & Whisper catalog", lang)
        case .lan: L10n.t("同一 Wi-Fi 下手机/平板/电脑免密上传文档与视频", "Zero-login LAN workspace for phones, tablets, and computers on the same Wi-Fi", lang)
        case .translation: L10n.t("全局翻译引擎、AI 人设、专业术语库、漫画引擎 2.0 与 SQLite TM", "Global MT engine, AI personas, glossaries, Manga Engine 2.0 & SQLite TM", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.pointed.fill"
        case .ocr: "text.viewfinder"
        case .subtitle: "captions.bubble.fill"
        case .lexicon: "books.vertical.fill"
        case .models: "cpu.fill"
        case .lan: "network"
        case .translation: "character.bubble.fill"
        }
    }
}

public enum MainWindowTab: String, CaseIterable, Identifiable, Sendable {
    case capture
    case batch
    case subtitle
    case meeting

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("截屏与工具", "Capture & Tools", lang)
        case .batch: L10n.t("批量 OCR / 漫画", "Batch OCR", lang)
        case .subtitle: L10n.t("视频生成字幕", "Subtitles", lang)
        case .meeting: L10n.t("会议录制", "Meeting Rec", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("截屏 OCR、长截屏、取色与即时翻译", "Screenshot OCR, scroll stitch, color picker & translate", lang)
        case .batch: L10n.t("PDF / 漫画 CBZ / 图片批量识别与原位翻译", "Batch PDF, manga CBZ & image recognition/translation", lang)
        case .subtitle: L10n.t("Whisper 音频/视频转录与双语时间轴", "Whisper transcription & bilingual subtitles", lang)
        case .meeting: L10n.t("底层直录系统声音与麦克风（零注入）", "Stealth ScreenCaptureKit system + mic capture", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .capture: "viewfinder"
        case .batch: "doc.on.doc.fill"
        case .subtitle: "captions.bubble.fill"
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
    var discoveredModels: DiscoveredModels
    var discoveredWhisperModels: [DiscoveredWhisperModel] = []
    var selectedMainTab: MainWindowTab = .capture
    var selectedSettingsTab: SettingsTab = .general
    var selectedModelCategory: ModelDownloadCategory = .ocr
    let catalogDiscovery = ModelCatalogDiscoveryService()
    var modelFilter = ModelFilterCriteria()
    var modelUninstallMessage: String? = nil
    let hardwareProfile: HardwareProfile = HardwareProfile.detect()
    let parallaxStore = ParallaxHoverStore()
    let hotKeyRecorder = HotKeyRecorderState()
    let colorHotKeyRecorder = HotKeyRecorderState()
    let scrollHotKeyRecorder = HotKeyRecorderState()
    let popoverStudio = PopoverStudioState()
    var draftPopoverWidgets: [PopoverWidgetID] = []
    var popoverSaveNotice: String? = nil

    // v1.4.0 Appearance preview, Backup & Subtitle Term Pack UI state
    let appearancePreviewParallax = ParallaxHoverStore()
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
    let subtitleProofread = SubtitleProofreadSession()
    var newTermSource: String = ""
    var newTermTarget: String = ""
    var glossaryStatusMessage: String?
    var tmStatsText: String = "读取中…"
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
        let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsDir = baseURL.appendingPathComponent("models", isDirectory: true)
        let customDir = modelsDir.appendingPathComponent("custom", isDirectory: true)
        self.discoveredModels = DiscoveredModels(
            modelsDirectory: modelsDir,
            customDirectory: customDir,
            vlmModels: [],
            layoutModels: [],
            translationModels: []
        )
    }

    func applyScannedState(
        models: DiscoveredModels,
        whisperModels: [DiscoveredWhisperModel],
        pythonOK: Bool,
        whisperOK: Bool,
        ffmpegOK: Bool
    ) {
        discoveredModels = models
        discoveredWhisperModels = whisperModels
        envStatusPythonOK = pythonOK
        envStatusWhisperOK = whisperOK
        envStatusFFmpegOK = ffmpegOK
        envStatusVisionOK = true
    }

    func refreshModels(ocrBasePath: String) {
        discoveredModels = LocalModelScanner.scan(ocrBasePath: ocrBasePath)
    }

    func refreshWhisperModels(transcribeBasePath: String) {
        discoveredWhisperModels = LocalModelScanner.scanWhisperModels(transcribeBasePath: transcribeBasePath)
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
            HStack(spacing: 10) {
                leading()
                Spacer(minLength: 6)
                trailing()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(backgroundFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        copiedTitle: String? = "✓ 已复制",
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
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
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
