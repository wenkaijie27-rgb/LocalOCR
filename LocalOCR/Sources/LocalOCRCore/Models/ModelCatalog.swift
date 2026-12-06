import Foundation

public enum ModelDownloadCategory: String, CaseIterable, Identifiable, Sendable {
    case ocr
    case translation
    case manga
    case subtitle

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .ocr: "doc.text.viewfinder"
        case .translation: "character.bubble"
        case .manga: "sparkles.rectangle.stack"
        case .subtitle: "captions.bubble"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .ocr: L10n.t("文档 OCR", "Document OCR", lang)
        case .translation: L10n.t("本地翻译", "Local MT", lang)
        case .manga: L10n.t("漫画视觉", "Manga Vision", lang)
        case .subtitle: L10n.t("视频字幕", "Subtitles", lang)
        }
    }
}

public struct CatalogModelItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let englishDisplayName: String
    public let kind: ModelKind
    public let sizeDescription: String
    public let description: String
    public let englishDescription: String
    public let isRecommendedDefault: Bool
    public let recommendedMinMemoryGB: Int
    public let allowPatterns: [String]

    public init(
        id: String,
        displayName: String,
        englishDisplayName: String? = nil,
        kind: ModelKind,
        sizeDescription: String,
        description: String,
        englishDescription: String? = nil,
        isRecommendedDefault: Bool = false,
        recommendedMinMemoryGB: Int = 8,
        allowPatterns: [String] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.englishDisplayName = englishDisplayName ?? displayName
        self.kind = kind
        self.sizeDescription = sizeDescription
        self.description = description
        self.englishDescription = englishDescription ?? description
        self.isRecommendedDefault = isRecommendedDefault
        self.recommendedMinMemoryGB = recommendedMinMemoryGB
        self.allowPatterns = allowPatterns
    }

    public var category: ModelDownloadCategory {
        switch kind {
        case .vlm, .layout: return .ocr
        case .translation: return .translation
        case .comicVision: return .manga
        }
    }

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.isEnglish(lang) ? englishDisplayName : displayName
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        L10n.isEnglish(lang) ? englishDescription : description
    }
}

public enum ModelCatalog {
    public static let recommendedItems: [CatalogModelItem] = [
        CatalogModelItem(
            id: "mlx-community/PaddleOCR-VL-1.6-5bit",
            displayName: "PaddleOCR-VL-1.6-5bit (主力识别)",
            englishDisplayName: "PaddleOCR-VL-1.6-5bit (Default OCR)",
            kind: .vlm,
            sizeDescription: "~774 MB",
            description: "默认主力 OCR 模型：中英日混排、复杂表格、公式识别与推理速度最均衡。",
            englishDescription: "Default flagship VLM OCR: best balance of speed & accuracy for bilingual text, tables, and formulas.",
            isRecommendedDefault: true,
            recommendedMinMemoryGB: 8
        ),
        CatalogModelItem(
            id: "HashNuke/pp-doclayout-v3-mlx",
            displayName: "PP-DocLayoutV3 (版面分析)",
            englishDisplayName: "PP-DocLayoutV3 (Layout Analysis)",
            kind: .layout,
            sizeDescription: "~127 MB",
            description: "默认版面切块与阅读顺序模型：多栏论文、表格定位与防重叠必备组件。",
            englishDescription: "Default layout detector & reading-order model: essential for multi-column PDFs, tables, and formulas.",
            isRecommendedDefault: true,
            recommendedMinMemoryGB: 8
        ),
        CatalogModelItem(
            id: "PaddlePaddle/PaddleOCR-VL-1.6",
            displayName: "PaddleOCR-VL-1.6 (bf16 全精度原版)",
            englishDisplayName: "PaddleOCR-VL-1.6 (bf16 Full Precision)",
            kind: .vlm,
            sizeDescription: "~1.9 GB",
            description: "未量化原版高精度权重：适合极小字号、古籍文献与模糊学术论文扫描件。",
            englishDescription: "Unquantized bf16 precision: ideal for tiny fonts, archival scans, and dense academic papers.",
            recommendedMinMemoryGB: 16
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-2-bf16",
            displayName: "DeepSeek-OCR-2 (bf16 整页大模型)",
            englishDisplayName: "DeepSeek-OCR-2 (bf16 Full-Page VLM)",
            kind: .vlm,
            sizeDescription: "~6.5 GB",
            description: "高容量整页直出大模型：无需版面切块即可直接理解超复杂混合排版。",
            englishDescription: "Large full-page VLM: handles complex mixed layouts directly without crop segmentation (16GB+ RAM).",
            recommendedMinMemoryGB: 16
        ),
        CatalogModelItem(
            id: "mlx-community/GLM-OCR-bf16",
            displayName: "GLM-OCR (bf16 多语言轻量)",
            englishDisplayName: "GLM-OCR (bf16 Multilingual)",
            kind: .vlm,
            sizeDescription: "~2.2 GB",
            description: "轻量多语言文档识别候选模型：适合多语种混排网页截图与笔记识别。",
            englishDescription: "Lightweight multilingual document OCR alternative for mixed-language screenshots and notes.",
            recommendedMinMemoryGB: 16
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-1.8B-4bit",
            displayName: "HY-MT1.5-1.8B-4bit (推荐本地翻译)",
            englishDisplayName: "HY-MT1.5-1.8B-4bit (Recommended MT)",
            kind: .translation,
            sizeDescription: "~1.1 GB",
            description: "腾讯轻量专项翻译模型：M1/M2/M5 均极速流畅，术语与 Markdown/SRT 保真优于在线机翻。",
            englishDescription: "Tencent specialist MT model: blazingly fast offline translation that preserves Markdown, SRT, and glossary terms.",
            isRecommendedDefault: true,
            recommendedMinMemoryGB: 8
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-7B-4bit",
            displayName: "HY-MT1.5-7B-4bit (旗舰高精翻译)",
            englishDisplayName: "HY-MT1.5-7B-4bit (Flagship MT)",
            kind: .translation,
            sizeDescription: "~4.2 GB",
            description: "高阶专项翻译大模型：适合长篇学术论文 PDF 与专业培训视频整段上下文精翻。",
            englishDescription: "High-precision 7B specialist translator for scholarly PDFs and nuanced multi-paragraph context.",
            recommendedMinMemoryGB: 16
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-8B-4bit",
            displayName: "Qwen3-8B-4bit (漫画/多语精翻)",
            englishDisplayName: "Qwen3-8B-4bit (Manga & Multilingual LLM)",
            kind: .translation,
            sizeDescription: "~4.5 GB",
            description: "通义千问全能多语言模型：日漫俚语、语气词与文化梗本地化表现优异（建议 16GB+ 内存）。",
            englishDescription: "All-round multilingual LLM excelling at Japanese manga slang, tone localization, and long context (16GB+ RAM).",
            recommendedMinMemoryGB: 16
        ),
        CatalogModelItem(
            id: "mlx-community/translategemma-4b-it-4bit",
            displayName: "TranslateGemma-4B-4bit (55 语种)",
            englishDisplayName: "TranslateGemma-4B-4bit (55 Languages)",
            kind: .translation,
            sizeDescription: "~2.5 GB",
            description: "Google TranslateGemma MLX 4-bit：支持 55 种语言高质量互译。",
            englishDescription: "Google TranslateGemma MLX 4-bit supporting high-quality translation across 55 languages.",
            recommendedMinMemoryGB: 16
        ),
        CatalogModelItem(
            id: "ogkalu/comic-text-and-bubble-detector",
            displayName: "Comic Text & Bubble Detector (GPU/NPU)",
            englishDisplayName: "Comic Text & Bubble Detector (GPU/NPU)",
            kind: .comicVision,
            sizeDescription: "~44 MB",
            description: "漫画气泡与浮字实例分割（RT-DETRv2 · CoreML GPU/NPU 加速）：精确区分对话气泡与背景拟声词。",
            englishDescription: "RT-DETRv2 comic bubble & floating text detector via CoreML GPU/NPU for clean speech/SFX separation.",
            allowPatterns: ["detector_int8.onnx", "config.json", "preprocessor_config.json"]
        ),
        CatalogModelItem(
            id: "mlboydaisuke/LaMa-CoreML",
            displayName: "LaMa-CoreML (无损背景修补)",
            englishDisplayName: "LaMa-CoreML (Neural Inpainting)",
            kind: .comicVision,
            sizeDescription: "~216 MB",
            description: "LaMa 傅里叶卷积神经网络修补（原生 CoreML · GPU/ANE 加速）：无痕抹除画外文字与网点背景。",
            englishDescription: "Fourier-convolution LaMa neural inpainter on CoreML GPU/ANE for seamless manga text removal.",
            allowPatterns: ["LaMa.mlpackage/*"]
        ),
    ]

    public static func items(for category: ModelDownloadCategory) -> [CatalogModelItem] {
        recommendedItems.filter { $0.category == category }
    }

    public static func whisperRecommendedDescription(lang: AppLanguage) -> String {
        L10n.t(
            "Whisper large-v3-turbo-q5_0 (~547 MB) + CoreML ANE 编码器加速包 + 自动检测 whisper-cli/ffmpeg，视频音轨转录毫秒级响应。",
            "Whisper large-v3-turbo-q5_0 (~547 MB) + CoreML ANE encoder + whisper-cli/ffmpeg auto-setup for fast bilingual video subtitles.",
            lang
        )
    }

    public static let defaultBundleRepoIDs: [String] = [
        "mlx-community/PaddleOCR-VL-1.6-5bit",
        "HashNuke/pp-doclayout-v3-mlx",
    ]
}
