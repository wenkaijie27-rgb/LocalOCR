import Foundation

public struct CatalogModelItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let kind: ModelKind
    public let sizeDescription: String
    public let description: String
    public let isRecommendedDefault: Bool
    public let allowPatterns: [String]

    public init(
        id: String,
        displayName: String,
        kind: ModelKind,
        sizeDescription: String,
        description: String,
        isRecommendedDefault: Bool = false,
        allowPatterns: [String] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.sizeDescription = sizeDescription
        self.description = description
        self.isRecommendedDefault = isRecommendedDefault
        self.allowPatterns = allowPatterns
    }
}

public enum ModelCatalog {
    public static let recommendedItems: [CatalogModelItem] = [
        CatalogModelItem(
            id: "mlx-community/PaddleOCR-VL-1.6-5bit",
            displayName: "PaddleOCR-VL-1.6-5bit",
            kind: .vlm,
            sizeDescription: "~774 MB",
            description: "默认主力识别模型 · 中英混排/表格/公式高精度与速度均衡",
            isRecommendedDefault: true
        ),
        CatalogModelItem(
            id: "HashNuke/pp-doclayout-v3-mlx",
            displayName: "PP-DocLayoutV3 (版面检测)",
            kind: .layout,
            sizeDescription: "~127 MB",
            description: "默认版面切块与阅读顺序模型 · 多栏/表格/公式必备",
            isRecommendedDefault: true
        ),
        CatalogModelItem(
            id: "PaddlePaddle/PaddleOCR-VL-1.6",
            displayName: "PaddleOCR-VL-1.6 (bf16 原版)",
            kind: .vlm,
            sizeDescription: "~1.9 GB",
            description: "未量化原版精度 · 适合极小字号与学术论文扫描件"
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-2-bf16",
            displayName: "DeepSeek-OCR-2 (bf16)",
            kind: .vlm,
            sizeDescription: "~6.5 GB",
            description: "整页直出大模型 · 适合无需版面切块的复杂文档"
        ),
        CatalogModelItem(
            id: "mlx-community/GLM-OCR-bf16",
            displayName: "GLM-OCR (bf16)",
            kind: .vlm,
            sizeDescription: "~2.2 GB",
            description: "轻量多语言文档识别候选模型"
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-1.8B-4bit",
            displayName: "HY-MT1.5-1.8B-4bit (推荐翻译)",
            kind: .translation,
            sizeDescription: "~1.1 GB",
            description: "腾讯轻量专项翻译模型 · M2 极速流畅，术语与 Markdown/SRT 保真优于免费机翻"
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-7B-4bit",
            displayName: "HY-MT1.5-7B-4bit (高精翻译)",
            kind: .translation,
            sizeDescription: "~4.2 GB",
            description: "高阶专项翻译大模型 · 适合长篇学术 PDF 与专业培训字幕整段校对"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-8B-4bit",
            displayName: "Qwen3-8B-4bit (多语精翻)",
            kind: .translation,
            sizeDescription: "~4.5 GB",
            description: "阿里全能多语言模型 · 日漫俚语与跨语言长上下文理解出色"
        ),
        CatalogModelItem(
            id: "mlx-community/translategemma-4b-it-4bit",
            displayName: "TranslateGemma-4B-4bit (多语专项)",
            kind: .translation,
            sizeDescription: "~2.5 GB",
            description: "Google TranslateGemma MLX 4-bit · 55 语种高精度本地翻译"
        ),
        CatalogModelItem(
            id: "ogkalu/comic-text-and-bubble-detector",
            displayName: "Comic Text & Bubble Detector (GPU/NPU)",
            kind: .comicVision,
            sizeDescription: "~44 MB",
            description: "漫画气泡与浮字实例分割 (RT-DETRv2 · CoreML GPU/NPU 加速，不装亦可回退启发式)",
            allowPatterns: ["detector_int8.onnx", "config.json", "preprocessor_config.json"]
        ),
        CatalogModelItem(
            id: "mlboydaisuke/LaMa-CoreML",
            displayName: "LaMa-CoreML (无损背景修补)",
            kind: .comicVision,
            sizeDescription: "~216 MB",
            description: "LaMa 傅里叶卷积无损擦除 (原生 CoreML · Apple GPU & 神经网络引擎 ANE 加速)",
            allowPatterns: ["LaMa.mlpackage/*"]
        ),
    ]

    public static let defaultBundleRepoIDs: [String] = [
        "mlx-community/PaddleOCR-VL-1.6-5bit",
        "HashNuke/pp-doclayout-v3-mlx",
    ]
}
