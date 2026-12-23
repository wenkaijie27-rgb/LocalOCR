import Foundation

/// What a model can do. The model page is grouped by this, never by an app feature.
public enum ModelCapability: String, CaseIterable, Identifiable, Sendable {
    case recognizeText
    case translate
    case speechToText
    case imageRepair

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .recognizeText: "doc.text.viewfinder"
        case .translate: "character.bubble"
        case .speechToText: "waveform"
        case .imageRepair: "wand.and.rays"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .recognizeText: L10n.t("识别文字", "Recognize text", lang)
        case .translate: L10n.t("翻译", "Translate", lang)
        case .speechToText: L10n.t("语音转文字", "Speech to text", lang)
        case .imageRepair: L10n.t("修补图片", "Repair images", lang)
        }
    }

    public var roles: [ModelRole] {
        ModelRole.allCases.filter { $0.capability == self }
    }
}

/// How a model file is loaded. Each runtime has one adapter (`ModelRuntimeAdapters`).
public enum ModelRuntime: String, CaseIterable, Identifiable, Sendable {
    case mlx
    case whisperCpp
    case coreML
    case onnx
    case system

    public var id: String { rawValue }

    /// Short tag shown on every model row.
    public func tagTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .mlx: "MLX"
        case .whisperCpp: "whisper.cpp"
        case .coreML: "Core ML"
        case .onnx: "ONNX"
        case .system: L10n.t("系统自带", "Built in", lang)
        }
    }
}

/// One job a model does inside a feature. A feature is a chain of roles; each role has its own selection,
/// its own updates and its own fallback, so changing the model of one role never touches another.
public enum ModelRole: String, CaseIterable, Identifiable, Sendable {
    case fineOCR = "recognizeText.fineOCR"
    case layout = "recognizeText.layout"
    case textRegions = "recognizeText.textRegions"
    /// Small crops of lettering and handwriting (sound effects, captions) that Apple Vision misreads.
    case cropText = "recognizeText.cropText"
    case translateLocal = "translate.local"
    case transcribe = "speechToText.transcribe"
    case voiceActivity = "speechToText.voiceActivity"
    case speakers = "speechToText.speakers"
    /// Word times for a known text (forced aligners), for speech models that give only text.
    case wordTimes = "speechToText.wordTimes"
    case inpaint = "imageRepair.inpaint"

    public var id: String { rawValue }

    public var capability: ModelCapability {
        switch self {
        case .fineOCR, .layout, .textRegions, .cropText: .recognizeText
        case .translateLocal: .translate
        case .transcribe, .voiceActivity, .speakers, .wordTimes: .speechToText
        case .inpaint: .imageRepair
        }
    }

    /// Runtimes whose models can fill this role. A model in another format is refused before download.
    public var runtimes: [ModelRuntime] {
        switch self {
        case .fineOCR: [.mlx, .system]
        case .layout: [.mlx]
        case .textRegions: [.onnx]
        case .cropText: [.onnx]
        case .translateLocal: [.mlx, .system]
        case .transcribe: [.whisperCpp, .mlx]
        case .voiceActivity: [.whisperCpp]
        case .speakers: [.coreML]
        case .wordTimes: [.mlx]
        case .inpaint: [.coreML, .onnx]
        }
    }

    /// The format a downloaded model of this role normally has.
    public var defaultRuntime: ModelRuntime {
        runtimes.first { $0 != .system } ?? .system
    }

    /// A feature still works without this role (the step is skipped, with a simpler fallback).
    public var isOptional: Bool {
        switch self {
        case .fineOCR, .translateLocal, .transcribe: false
        case .layout, .textRegions, .cropText, .voiceActivity, .speakers, .wordTimes, .inpaint: true
        }
    }

    /// Declared so the chain and the page know about it before any model can be installed.
    public var isComingSoon: Bool { false }

    /// The built-in model that takes over when every downloaded model of this role fails.
    public var systemFallbackID: String? {
        switch self {
        case .fineOCR: ModelCatalog.appleVisionID
        case .translateLocal: ModelCatalog.appleTranslationID
        default: nil
        }
    }

    /// Where the role's files live; each role keeps the folder it always had.
    public var storesInSpeechFolder: Bool {
        self == .transcribe || self == .voiceActivity || self == .wordTimes
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .fineOCR: L10n.t("精细识别", "Fine recognition", lang)
        case .layout: L10n.t("版面分析", "Page layout", lang)
        case .textRegions: L10n.t("找文字区域", "Find text regions", lang)
        case .cropText: L10n.t("读小块文字", "Read small text", lang)
        case .translateLocal: L10n.t("本机翻译", "On-device translation", lang)
        case .transcribe: L10n.t("转写", "Transcribe", lang)
        case .voiceActivity: L10n.t("找出有人说话的片段", "Find speech", lang)
        case .speakers: L10n.t("区分说话人", "Tell speakers apart", lang)
        case .wordTimes: L10n.t("逐词时间", "Word timing", lang)
        case .inpaint: L10n.t("擦字补画", "Erase text", lang)
        }
    }

    /// Title when the user turns the optional role off.
    public func localizedOffTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .layout: L10n.t("不分块，整页识别", "Whole page, no layout split", lang)
        case .textRegions: L10n.t("不使用（按文字行排版）", "Off (use text lines)", lang)
        case .cropText: L10n.t("不使用（只用系统识别和精细识别）", "Off (built-in and fine recognition only)", lang)
        case .voiceActivity: L10n.t("不使用（整段送去转写）", "Off (transcribe everything)", lang)
        case .inpaint: L10n.t("不使用（用底色填充）", "Off (fill with background)", lang)
        case .speakers: L10n.t("不使用（字幕不标说话人）", "Off (no speaker labels)", lang)
        case .wordTimes: L10n.t("不使用（只出文字的模型按整句标说话人）", "Off (text-only models label speakers per sentence)", lang)
        default: L10n.t("不使用", "Off", lang)
        }
    }

    /// Features that read this role, as one line.
    public func localizedUsedIn(_ lang: AppLanguage) -> String {
        let names = ModelFeature.allCases
            .filter { $0.chain.contains { $0.role == self } }
            .map { $0.localizedTitle(lang) }
        return names.joined(separator: L10n.isEnglish(lang) ? ", " : "、")
    }
}

/// An app feature, as the chain of roles it runs through.
public enum ModelFeature: String, CaseIterable, Identifiable, Sendable {
    case screenshotOCR
    case documentOCR
    case pdfTranslation
    case comicTranslation
    case subtitles
    case meetings

    public var id: String { rawValue }

    public struct Step: Equatable, Sendable {
        public let role: ModelRole
        /// The feature still runs when this step has no model (it is skipped with a fallback).
        public let optional: Bool
    }

    public var chain: [Step] {
        switch self {
        case .screenshotOCR:
            [Step(role: .fineOCR, optional: false), Step(role: .translateLocal, optional: true)]
        case .documentOCR:
            [Step(role: .layout, optional: true), Step(role: .fineOCR, optional: false)]
        case .pdfTranslation, .comicTranslation:
            [
                Step(role: .textRegions, optional: true),
                Step(role: .fineOCR, optional: false),
                Step(role: .cropText, optional: true),
                Step(role: .translateLocal, optional: false),
                Step(role: .inpaint, optional: true),
            ]
        case .subtitles:
            [
                Step(role: .voiceActivity, optional: true), Step(role: .transcribe, optional: false),
                Step(role: .wordTimes, optional: true), Step(role: .speakers, optional: true),
                Step(role: .translateLocal, optional: true),
            ]
        case .meetings:
            [
                Step(role: .voiceActivity, optional: true), Step(role: .transcribe, optional: false),
                Step(role: .wordTimes, optional: true), Step(role: .speakers, optional: true),
            ]
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .screenshotOCR: L10n.t("截图识字", "Screenshots", lang)
        case .documentOCR: L10n.t("批量文档", "Batch documents", lang)
        case .pdfTranslation: L10n.t("PDF 翻译", "PDF translation", lang)
        case .comicTranslation: L10n.t("漫画翻译", "Comic translation", lang)
        case .subtitles: L10n.t("视频字幕", "Subtitles", lang)
        case .meetings: L10n.t("会议录音", "Meetings", lang)
        }
    }
}

/// Where a catalog model's files come from.
public enum ModelSource: Hashable, Sendable {
    /// A Hugging Face repository downloaded into the HF cache (`models/hub`).
    case hfRepo
    /// One file of a Hugging Face repository, saved into the speech model folder.
    case hfFile(repo: String, file: String, companionZip: String?)
    /// Ships with macOS.
    case system
}
