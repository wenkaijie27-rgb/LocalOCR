import CoreGraphics
import Foundation

public enum PopoverWidgetSize: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case compact
    case medium
    case large

    public var id: String { rawValue }

    public func localizedShortLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .compact: L10n.t("小", "S", lang)
        case .medium: L10n.t("中", "M", lang)
        case .large: L10n.t("大", "L", lang)
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .compact: L10n.t("小组件 (紧凑)", "Small (Compact)", lang)
        case .medium: L10n.t("中组件 (标准)", "Medium (Standard)", lang)
        case .large: L10n.t("大组件 (展开)", "Large (Expanded)", lang)
        }
    }

    public func nextSize(within supported: [PopoverWidgetSize]) -> PopoverWidgetSize {
        let choices = supported.isEmpty ? [.medium] : supported
        guard let idx = choices.firstIndex(of: self) else { return choices[0] }
        return choices[(idx + 1) % choices.count]
    }
}

/// 2D Control Center tile grid span (`cols` wide × `rows` tall).
public struct PopoverWidgetSpan: Codable, Equatable, Hashable, Sendable {
    public var cols: Int
    public var rows: Int

    public init(cols: Int, rows: Int) {
        self.cols = min(6, max(1, cols))
        self.rows = min(5, max(1, rows))
    }

    public static func gridColumns(forContentWidth width: CGFloat) -> Int {
        if width < 325 { return 3 }
        if width < 460 { return 4 }
        if width < 550 { return 5 }
        return 6
    }

    public func clamped(
        minSpan: PopoverWidgetSpan,
        maxSpan: PopoverWidgetSpan,
        maxColumns: Int = 6
    ) -> PopoverWidgetSpan {
        let effMaxCols = max(minSpan.cols, min(maxColumns, maxSpan.cols))
        let c = min(effMaxCols, max(minSpan.cols, cols))
        let r = min(maxSpan.rows, max(minSpan.rows, rows))
        return PopoverWidgetSpan(cols: c, rows: r)
    }

    public var badgeText: String {
        "\(cols)×\(rows)"
    }
}

public enum PopoverWidgetID: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case captureHero
    case scrollCapture
    case colorPicker
    case meetingRecorder
    case mediaConverter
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
        case .scrollCapture: "rectangle.expand.vertical"
        case .colorPicker: "eyedropper.halffull"
        case .meetingRecorder: "waveform.badge.mic"
        case .mediaConverter: "arrow.triangle.2.circlepath"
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
        case .captureHero, .scrollCapture, .colorPicker, .meetingRecorder, .mediaConverter, .translationControls, .statusBanner, .latestResult, .recentHistory:
            return true
        case .batchEntry, .subtitleEntry, .dropZone, .mlxStatusBar:
            return false
        }
    }

    public var supportedSizes: [PopoverWidgetSize] {
        switch self {
        case .captureHero, .scrollCapture, .colorPicker, .meetingRecorder:
            return [.compact, .medium, .large]
        case .batchEntry, .subtitleEntry, .mediaConverter:
            return [.compact, .medium]
        case .translationControls, .latestResult, .recentHistory, .dropZone:
            return [.medium, .large]
        case .statusBanner, .mlxStatusBar:
            return [.compact, .medium]
        }
    }

    public var defaultSize: PopoverWidgetSize {
        switch self {
        case .scrollCapture, .colorPicker, .meetingRecorder:
            return .compact
        case .captureHero, .batchEntry, .subtitleEntry, .mediaConverter, .translationControls, .statusBanner, .latestResult, .dropZone, .recentHistory, .mlxStatusBar:
            return .medium
        }
    }

    public var isActionTile: Bool {
        switch self {
        case .captureHero, .scrollCapture, .colorPicker, .meetingRecorder, .mediaConverter, .batchEntry, .subtitleEntry:
            return true
        case .translationControls, .statusBanner, .latestResult, .dropZone, .recentHistory, .mlxStatusBar:
            return false
        }
    }

    public var snapsToFullWidthAtMaxCols: Bool {
        !isActionTile
    }

    public var minSpan: PopoverWidgetSpan {
        switch self {
        case .captureHero, .scrollCapture, .colorPicker, .meetingRecorder, .mediaConverter, .batchEntry, .subtitleEntry:
            return PopoverWidgetSpan(cols: 1, rows: 1)
        case .mlxStatusBar:
            return PopoverWidgetSpan(cols: 2, rows: 1)
        case .translationControls, .statusBanner:
            return PopoverWidgetSpan(cols: 3, rows: 1)
        case .latestResult, .dropZone, .recentHistory:
            return PopoverWidgetSpan(cols: 3, rows: 2)
        }
    }

    public var maxSpan: PopoverWidgetSpan {
        switch self {
        case .captureHero, .scrollCapture, .colorPicker, .meetingRecorder, .mediaConverter, .batchEntry, .subtitleEntry:
            return PopoverWidgetSpan(cols: 3, rows: 2)
        case .translationControls:
            return PopoverWidgetSpan(cols: 6, rows: 2)
        case .statusBanner, .mlxStatusBar:
            return PopoverWidgetSpan(cols: 6, rows: 1)
        case .dropZone:
            return PopoverWidgetSpan(cols: 6, rows: 3)
        case .recentHistory:
            return PopoverWidgetSpan(cols: 6, rows: 4)
        case .latestResult:
            return PopoverWidgetSpan(cols: 6, rows: 5)
        }
    }

    public var defaultSpan: PopoverWidgetSpan {
        switch self {
        case .captureHero:
            return PopoverWidgetSpan(cols: 2, rows: 1)
        case .scrollCapture, .colorPicker, .meetingRecorder:
            return PopoverWidgetSpan(cols: 1, rows: 1)
        case .batchEntry, .subtitleEntry, .mediaConverter:
            return PopoverWidgetSpan(cols: 2, rows: 1)
        case .translationControls, .statusBanner, .mlxStatusBar:
            return PopoverWidgetSpan(cols: 6, rows: 1)
        case .dropZone, .recentHistory:
            return PopoverWidgetSpan(cols: 6, rows: 2)
        case .latestResult:
            return PopoverWidgetSpan(cols: 6, rows: 3)
        }
    }

    public static var liteAvailableWidgets: [PopoverWidgetID] {
        allCases.filter(\.isLiteSupported)
    }

    public static var liteDefaultWidgets: [PopoverWidgetID] {
        [.captureHero, .scrollCapture, .colorPicker, .translationControls, .statusBanner, .latestResult, .recentHistory]
    }

    public func compactTileTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .captureHero: L10n.t("截屏", "OCR", lang)
        case .scrollCapture: L10n.t("长截屏", "Scroll", lang)
        case .colorPicker: L10n.t("取色", "Color", lang)
        case .meetingRecorder: L10n.t("会议", "Meet", lang)
        case .mediaConverter: L10n.t("转换", "Convert", lang)
        case .batchEntry: L10n.t("批量", "Batch", lang)
        case .subtitleEntry: L10n.t("字幕", "Sub", lang)
        case .translationControls: L10n.t("翻译", "Translate", lang)
        case .statusBanner: L10n.t("状态", "Status", lang)
        case .latestResult: L10n.t("结果", "Result", lang)
        case .dropZone: L10n.t("拖放", "Drop", lang)
        case .recentHistory: L10n.t("历史", "History", lang)
        case .mlxStatusBar: "MLX"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .captureHero: L10n.t("截屏识别", "Screenshot OCR", lang)
        case .scrollCapture: L10n.t("长截屏拼接", "Scroll Capture", lang)
        case .colorPicker: L10n.t("屏幕取色器", "Color Picker", lang)
        case .meetingRecorder: L10n.t("会议录音/录屏", "Meeting Recorder", lang)
        case .mediaConverter: L10n.t("音视频格式转换", "Convert Media", lang)
        case .batchEntry: L10n.t("批量 OCR / 漫画翻译", "Batch OCR & Manga PDF", lang)
        case .subtitleEntry: L10n.t("视频生成字幕", "Video Subtitles", lang)
        case .translationControls: L10n.t("快捷翻译控制栏", "Translation Controls", lang)
        case .statusBanner: L10n.t("实时状态栏", "Live Status Banner", lang)
        case .latestResult: L10n.t("双栏原文与译文卡片", "OCR & Translation Card", lang)
        case .dropZone: L10n.t("文件拖放区", "Drag & Drop Zone", lang)
        case .recentHistory: L10n.t("最近识别记录", "Recent Captures", lang)
        case .mlxStatusBar: L10n.t("本地模型状态", "Local model status", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .captureHero: L10n.t("可以从小方块拉成大卡片", "Resizes from a small tile to a large card", lang)
        case .scrollCapture: L10n.t("边滚动边拼接，可裁剪、导出和识别", "Stitch while scrolling; crop, export and recognise", lang)
        case .colorPicker: L10n.t("放大镜取色，自动复制，保留最近的颜色", "Loupe picker; copies the value and keeps recent colors", lang)
        case .meetingRecorder: L10n.t("录下会议声音和画面，不给会议软件装插件", "Records meeting audio and screen; no plug-ins in meeting apps", lang)
        case .mediaConverter: L10n.t("批量转码音视频、无损换壳与响度归一化", "Batch transcode video/audio, remux and normalize loudness", lang)
        case .batchEntry: L10n.t("选择 PDF、漫画或文件夹", "Pick PDFs, manga or folders", lang)
        case .subtitleEntry: L10n.t("打开音视频或 .srt / .ass 字幕", "Open video/audio or .srt/.ass files", lang)
        case .translationControls: L10n.t("翻译开关、目标语言、复制译文", "Translation on/off, language, copy translation", lang)
        case .statusBanner: L10n.t("显示进度和用时", "Shows progress and time", lang)
        case .latestResult: L10n.t("显示识别原文和译文，可以复制", "Recognized text and translation, with copy", lang)
        case .dropZone: L10n.t("把文档或视频拖到这里处理", "Drop documents or videos here", lang)
        case .recentHistory: L10n.t("查看并复制最近的结果", "See and copy recent results", lang)
        case .mlxStatusBar: L10n.t("显示本地模型是否已加载，可以释放内存", "Whether local models are loaded; unload them", lang)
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
            [.captureHero, .scrollCapture, .colorPicker, .batchEntry, .subtitleEntry, .translationControls, .statusBanner, .latestResult, .dropZone]
        case .minimalOCRTranslate:
            [.captureHero, .scrollCapture, .colorPicker, .translationControls, .latestResult]
        case .pureScreenshotOCR:
            [.captureHero, .scrollCapture, .colorPicker, .statusBanner, .latestResult, .recentHistory]
        case .batchAndSubtitle:
            [.batchEntry, .subtitleEntry, .statusBanner, .dropZone, .mlxStatusBar]
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .fullStudio: L10n.t("全能工作台 (默认)", "Full Studio (Default)", lang)
        case .minimalOCRTranslate: L10n.t("极简截屏 + 实用工具", "Minimal OCR + Tools", lang)
        case .pureScreenshotOCR: L10n.t("纯净截屏 / 长图 / 取色", "Capture, Scroll & Color", lang)
        case .batchAndSubtitle: L10n.t("批量文档 & 视频字幕", "Batch & Subtitles", lang)
        }
    }
}
