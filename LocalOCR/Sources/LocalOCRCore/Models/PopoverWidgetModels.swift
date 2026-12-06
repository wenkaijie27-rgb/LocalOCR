import Foundation

public enum PopoverWidgetID: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case captureHero
    case batchEntry
    case subtitleEntry
    case translationControls
    case statusBanner
    case latestResult
    case dropZone
    case recentHistory
    case mlxStatusBar

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .captureHero: "text.viewfinder"
        case .batchEntry: "doc.badge.plus"
        case .subtitleEntry: "captions.bubble.fill"
        case .translationControls: "character.bubble"
        case .statusBanner: "waveform.path.ecg"
        case .latestResult: "rectangle.split.2x1"
        case .dropZone: "arrow.down.doc"
        case .recentHistory: "clock.arrow.circlepath"
        case .mlxStatusBar: "cpu"
        }
    }

    public var isLiteSupported: Bool {
        switch self {
        case .captureHero, .translationControls, .statusBanner, .latestResult, .recentHistory:
            return true
        case .batchEntry, .subtitleEntry, .dropZone, .mlxStatusBar:
            return false
        }
    }

    public static var liteAvailableWidgets: [PopoverWidgetID] {
        allCases.filter(\.isLiteSupported)
    }

    public static var liteDefaultWidgets: [PopoverWidgetID] {
        [.captureHero, .translationControls, .statusBanner, .latestResult, .recentHistory]
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .captureHero: L10n.t("截屏识别按钮", "Screenshot OCR Button", lang)
        case .batchEntry: L10n.t("批量 OCR / 漫画翻译入口", "Batch OCR & Manga PDF", lang)
        case .subtitleEntry: L10n.t("视频生成字幕入口", "Video Subtitles Entry", lang)
        case .translationControls: L10n.t("快捷翻译控制栏", "Translation Control Bar", lang)
        case .statusBanner: L10n.t("实时状态栏", "Live Status Banner", lang)
        case .latestResult: L10n.t("双栏原文与译文卡片", "OCR & Translation Result", lang)
        case .dropZone: L10n.t("文件拖放区", "Drag & Drop Zone", lang)
        case .recentHistory: L10n.t("最近识别记录 (3 条)", "Recent Captures (Last 3)", lang)
        case .mlxStatusBar: L10n.t("MLX 显存与硬件状态条", "MLX Memory Status Bar", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .captureHero: L10n.t("带 Apple TV 视差交互与当前快捷键徽章", "Interactive parallax button with active shortcut badge", lang)
        case .batchEntry: L10n.t("快速选取 PDF / 漫画 CBZ / 文件夹", "Pick PDFs, manga CBZs, or folders", lang)
        case .subtitleEntry: L10n.t("一键导入音视频或 .srt / .ass 字幕", "Open video/audio or .srt/.ass files", lang)
        case .translationControls: L10n.t("开关翻译、切换语言与剪贴板写译文", "Toggle auto-translate, target language & clipboard mode", lang)
        case .statusBanner: L10n.t("显示当前引擎进度与耗时的状态条", "Shows active engine state and timing", lang)
        case .latestResult: L10n.t("展示识别原文、对照译文与一键复制按钮", "Displays recognized text, translation & copy actions", lang)
        case .dropZone: L10n.t("直接把文档/视频拖入弹窗触发处理", "Drop PDFs, images, or videos right onto popover", lang)
        case .recentHistory: L10n.t("快速回溯并一键复制最近几条截图结果", "Quickly revisit and copy recent screenshot results", lang)
        case .mlxStatusBar: L10n.t("显示 MLX 热驻/休眠状态与一键释放内存", "Live MLX warm/sleep state and quick unload button", lang)
        }
    }
}

public enum PopoverLayoutPreset: String, CaseIterable, Identifiable, Sendable {
    case fullStudio
    case minimalOCRTranslate
    case pureScreenshotOCR
    case batchAndSubtitle

    public var id: String { rawValue }

    public var widgets: [PopoverWidgetID] {
        switch self {
        case .fullStudio:
            [.captureHero, .batchEntry, .subtitleEntry, .translationControls, .statusBanner, .latestResult, .dropZone]
        case .minimalOCRTranslate:
            [.captureHero, .translationControls, .latestResult]
        case .pureScreenshotOCR:
            [.captureHero, .statusBanner, .latestResult, .recentHistory]
        case .batchAndSubtitle:
            [.batchEntry, .subtitleEntry, .statusBanner, .dropZone, .mlxStatusBar]
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .fullStudio: L10n.t("全能工作台 (默认)", "Full Studio (Default)", lang)
        case .minimalOCRTranslate: L10n.t("极简截屏 + 翻译", "Minimal OCR + Translate", lang)
        case .pureScreenshotOCR: L10n.t("纯净截屏识字", "Pure Screenshot OCR", lang)
        case .batchAndSubtitle: L10n.t("批量文档 & 视频字幕", "Batch & Subtitles", lang)
        }
    }
}
