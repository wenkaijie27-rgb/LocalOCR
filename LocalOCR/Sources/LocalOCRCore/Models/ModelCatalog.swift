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

public enum ModelCompatibilityStatus: Equatable, Sendable {
    case recommended
    case compatible
    case insufficientMemory(requiredGB: Int, currentGB: Int)

    public var isInstallable: Bool {
        switch self {
        case .recommended, .compatible: return true
        case .insufficientMemory: return false
        }
    }

    public var sortRank: Int {
        switch self {
        case .recommended: return 0
        case .compatible: return 1
        case .insufficientMemory: return 2
        }
    }

    public func localizedReason(_ lang: AppLanguage) -> String? {
        switch self {
        case .recommended, .compatible:
            return nil
        case .insufficientMemory(let requiredGB, let currentGB):
            return L10n.t(
                "需要 ≥ \(requiredGB) GB 统一内存（当前 Mac 为 \(currentGB) GB）",
                "Requires ≥ \(requiredGB) GB unified memory (this Mac has \(currentGB) GB)",
                lang
            )
        }
    }
}

public enum ModelVendor: String, CaseIterable, Identifiable, Sendable {
    case all
    case tencentHYMT
    case paddleOCR
    case qwen
    case deepSeek
    case glm
    case googleGemma
    case comicVision
    case other

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all: L10n.t("全部厂商", "All Vendors", lang)
        case .tencentHYMT: L10n.t("腾讯混元 (HY-MT)", "Tencent (HY-MT)", lang)
        case .paddleOCR: L10n.t("百度飞桨 (PaddleOCR)", "PaddleOCR", lang)
        case .qwen: L10n.t("阿里通义 (Qwen)", "Alibaba (Qwen)", lang)
        case .deepSeek: "DeepSeek"
        case .glm: L10n.t("智谱 (GLM-OCR)", "Zhipu (GLM)", lang)
        case .googleGemma: "Google (Gemma)"
        case .comicVision: L10n.t("漫画视觉 (LaMa/DETR)", "Comic Vision", lang)
        case .other: L10n.t("其他 / 自定义", "Other / Custom", lang)
        }
    }

    public static func detect(from repoID: String) -> ModelVendor {
        let low = repoID.lowercased()
        if low.contains("hy-mt") || low.contains("hy_mt") || low.contains("hunyuan") {
            return .tencentHYMT
        }
        if low.contains("paddle") || low.contains("doclayout") {
            return .paddleOCR
        }
        if low.contains("qwen") {
            return .qwen
        }
        if low.contains("deepseek") {
            return .deepSeek
        }
        if low.contains("glm") {
            return .glm
        }
        if low.contains("gemma") {
            return .googleGemma
        }
        if low.contains("comic-text") || low.contains("bubble-detector") || low.contains("lama") {
            return .comicVision
        }
        return .other
    }
}

public enum ModelSourceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case mlxCommunity
    case official
    case installed
    case upgradable

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all: L10n.t("全部来源", "All Sources", lang)
        case .mlxCommunity: "HF · mlx-community"
        case .official: L10n.t("原厂 / 社区作者", "Official / Other HF", lang)
        case .installed: L10n.t("仅已安装", "Installed Only", lang)
        case .upgradable: L10n.t("有直系升级", "Upgradable", lang)
        }
    }
}

public enum ModelParamBucket: String, CaseIterable, Identifiable, Sendable {
    case all
    case compact
    case balanced
    case large

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all: L10n.t("全部参数量", "All Sizes", lang)
        case .compact: L10n.t("轻量 ≤ 4B", "Compact ≤ 4B", lang)
        case .balanced: L10n.t("均衡 5B–14B", "Mid 5B–14B", lang)
        case .large: L10n.t("旗舰 ≥ 24B", "Flagship ≥ 24B", lang)
        }
    }

    public static func parseBillions(from text: String) -> Double? {
        let pattern = #"(\d+(?:\.\d+)?)\s*([bm])\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let numRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text),
              let val = Double(text[numRange]) else {
            return nil
        }
        return text[unitRange].lowercased() == "m" ? val / 1000.0 : val
    }

    public func matches(billions: Double?) -> Bool {
        switch self {
        case .all: return true
        case .compact:
            guard let billions else { return false }
            return billions <= 4.5
        case .balanced:
            guard let billions else { return false }
            return billions > 4.5 && billions <= 16.0
        case .large:
            guard let billions else { return false }
            return billions > 16.0
        }
    }
}

public enum ModelDiskBucket: String, CaseIterable, Identifiable, Sendable {
    case all
    case under2GB
    case twoToEightGB
    case over8GB

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all: L10n.t("全部空间占用", "All Disk Sizes", lang)
        case .under2GB: L10n.t("< 2 GB", "< 2 GB", lang)
        case .twoToEightGB: "2 – 8 GB"
        case .over8GB: "> 8 GB"
        }
    }

    public static func parseDiskGB(from sizeDesc: String) -> Double? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(gb|mb)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(sizeDesc.startIndex..., in: sizeDesc)
        guard let match = regex.firstMatch(in: sizeDesc, range: range),
              match.numberOfRanges >= 3,
              let numRange = Range(match.range(at: 1), in: sizeDesc),
              let unitRange = Range(match.range(at: 2), in: sizeDesc),
              let val = Double(sizeDesc[numRange]) else {
            return nil
        }
        return sizeDesc[unitRange].lowercased() == "mb" ? val / 1024.0 : val
    }

    public func matches(diskGB: Double?) -> Bool {
        switch self {
        case .all: return true
        case .under2GB:
            guard let diskGB else { return false }
            return diskGB < 2.0
        case .twoToEightGB:
            guard let diskGB else { return false }
            return diskGB >= 2.0 && diskGB <= 8.0
        case .over8GB:
            guard let diskGB else { return false }
            return diskGB > 8.0
        }
    }
}

public struct ModelFilterCriteria: Equatable, Sendable {
    public var searchText: String
    public var source: ModelSourceFilter
    public var vendor: ModelVendor
    public var paramBucket: ModelParamBucket
    public var diskBucket: ModelDiskBucket
    public var onlyCompatible: Bool

    public init(
        searchText: String = "",
        source: ModelSourceFilter = .all,
        vendor: ModelVendor = .all,
        paramBucket: ModelParamBucket = .all,
        diskBucket: ModelDiskBucket = .all,
        onlyCompatible: Bool = false
    ) {
        self.searchText = searchText
        self.source = source
        self.vendor = vendor
        self.paramBucket = paramBucket
        self.diskBucket = diskBucket
        self.onlyCompatible = onlyCompatible
    }

    public var isActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || source != .all
            || vendor != .all
            || paramBucket != .all
            || diskBucket != .all
            || onlyCompatible
    }

    public mutating func reset() {
        self = ModelFilterCriteria()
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
    public let minimumMemoryGB: Int
    public let recommendedMinMemoryGB: Int
    public let parameterLabel: String
    public let tierLabelZH: String
    public let tierLabelEN: String
    public let allowPatterns: [String]
    public let isLiveDiscovered: Bool
    public let isLocalCustomOnly: Bool
    public let downloadsCount: Int?

    public init(
        id: String,
        displayName: String,
        englishDisplayName: String? = nil,
        kind: ModelKind,
        sizeDescription: String,
        description: String,
        englishDescription: String? = nil,
        isRecommendedDefault: Bool = false,
        minimumMemoryGB: Int? = nil,
        recommendedMinMemoryGB: Int = 8,
        parameterLabel: String = "",
        tierLabelZH: String = "",
        tierLabelEN: String = "",
        allowPatterns: [String] = [],
        isLiveDiscovered: Bool = false,
        isLocalCustomOnly: Bool = false,
        downloadsCount: Int? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.englishDisplayName = englishDisplayName ?? displayName
        self.kind = kind
        self.sizeDescription = sizeDescription
        self.description = description
        self.englishDescription = englishDescription ?? description
        self.isRecommendedDefault = isRecommendedDefault
        self.minimumMemoryGB = minimumMemoryGB ?? recommendedMinMemoryGB
        self.recommendedMinMemoryGB = recommendedMinMemoryGB
        self.parameterLabel = parameterLabel
        self.tierLabelZH = tierLabelZH
        self.tierLabelEN = tierLabelEN
        self.allowPatterns = allowPatterns
        self.isLiveDiscovered = isLiveDiscovered
        self.isLocalCustomOnly = isLocalCustomOnly
        self.downloadsCount = downloadsCount
    }

    public var category: ModelDownloadCategory {
        switch kind {
        case .vlm, .layout: return .ocr
        case .translation: return .translation
        case .comicVision: return .manga
        }
    }

    public var vendor: ModelVendor {
        ModelVendor.detect(from: id)
    }

    public var organization: String {
        if id.hasPrefix("/") { return "local" }
        return id.split(separator: "/").first.map(String.init) ?? "huggingface"
    }

    public var paramBillions: Double? {
        ModelParamBucket.parseBillions(from: parameterLabel)
            ?? ModelParamBucket.parseBillions(from: id)
    }

    public var estimatedDiskGB: Double? {
        ModelDiskBucket.parseDiskGB(from: sizeDescription)
    }

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.isEnglish(lang) ? englishDisplayName : displayName
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        L10n.isEnglish(lang) ? englishDescription : description
    }

    public func localizedTierLabel(_ lang: AppLanguage) -> String {
        L10n.isEnglish(lang) ? tierLabelEN : tierLabelZH
    }

    public func withUpdatedSize(_ newSizeDescription: String, isLocalCustomOnly: Bool? = nil) -> CatalogModelItem {
        CatalogModelItem(
            id: id,
            displayName: displayName,
            englishDisplayName: englishDisplayName,
            kind: kind,
            sizeDescription: newSizeDescription,
            description: description,
            englishDescription: englishDescription,
            isRecommendedDefault: isRecommendedDefault,
            minimumMemoryGB: minimumMemoryGB,
            recommendedMinMemoryGB: recommendedMinMemoryGB,
            parameterLabel: parameterLabel,
            tierLabelZH: tierLabelZH,
            tierLabelEN: tierLabelEN,
            allowPatterns: allowPatterns,
            isLiveDiscovered: isLiveDiscovered,
            isLocalCustomOnly: isLocalCustomOnly ?? self.isLocalCustomOnly,
            downloadsCount: downloadsCount
        )
    }

    public func matches(
        criteria: ModelFilterCriteria,
        isInstalled: Bool,
        hasUpgrade: Bool,
        hardware: HardwareProfile
    ) -> Bool {
        let query = criteria.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            let haystack = "\(id) \(displayName) \(englishDisplayName) \(description) \(englishDescription) \(parameterLabel)".lowercased()
            let tokens = query.split(separator: " ").map(String.init)
            if !tokens.allSatisfy({ haystack.contains($0) }) {
                return false
            }
        }

        switch criteria.source {
        case .all:
            break
        case .mlxCommunity:
            if organization.lowercased() != "mlx-community" { return false }
        case .official:
            if organization.lowercased() == "mlx-community" || isLocalCustomOnly { return false }
        case .installed:
            if !isInstalled { return false }
        case .upgradable:
            if !hasUpgrade { return false }
        }

        if criteria.vendor != .all && vendor != criteria.vendor {
            return false
        }
        if !criteria.paramBucket.matches(billions: paramBillions) {
            return false
        }
        if !criteria.diskBucket.matches(diskGB: estimatedDiskGB) {
            return false
        }
        if criteria.onlyCompatible && !ModelCatalog.compatibility(for: self, hardware: hardware).isInstallable {
            return false
        }
        return true
    }
}

public struct WhisperCatalogItem: Identifiable, Hashable, Sendable {
    public let id: String // .bin filename
    public let displayName: String
    public let englishDisplayName: String
    public let encoderZipName: String?
    public let sizeDescription: String
    public let description: String
    public let englishDescription: String
    public let minimumMemoryGB: Int
    public let recommendedMinMemoryGB: Int
    public let isRecommendedDefault: Bool

    public init(
        id: String,
        displayName: String,
        englishDisplayName: String? = nil,
        encoderZipName: String?,
        sizeDescription: String,
        description: String,
        englishDescription: String? = nil,
        minimumMemoryGB: Int = 8,
        recommendedMinMemoryGB: Int = 8,
        isRecommendedDefault: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.englishDisplayName = englishDisplayName ?? displayName
        self.encoderZipName = encoderZipName
        self.sizeDescription = sizeDescription
        self.description = description
        self.englishDescription = englishDescription ?? description
        self.minimumMemoryGB = minimumMemoryGB
        self.recommendedMinMemoryGB = recommendedMinMemoryGB
        self.isRecommendedDefault = isRecommendedDefault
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
        // MARK: Document OCR (VLM & Layout) — 8GB Entry to 128GB Flagship
        CatalogModelItem(
            id: "mlx-community/PaddleOCR-VL-1.6-5bit",
            displayName: "PaddleOCR-VL-1.6-5bit (主力识别)",
            englishDisplayName: "PaddleOCR-VL-1.6-5bit (Default OCR)",
            kind: .vlm,
            sizeDescription: "~774 MB",
            description: "默认主力 OCR 模型：中英日混排、复杂表格、公式识别与推理速度最均衡。",
            englishDescription: "Default flagship VLM OCR: best speed/accuracy balance for CJK/EN/JP text, tables, and formulas.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "0.9B · 5-bit",
            tierLabelZH: "轻量主力",
            tierLabelEN: "Balanced"
        ),
        CatalogModelItem(
            id: "HashNuke/pp-doclayout-v3-mlx",
            displayName: "PP-DocLayoutV3 (版面分析)",
            englishDisplayName: "PP-DocLayoutV3 (Layout Analysis)",
            kind: .layout,
            sizeDescription: "~127 MB",
            description: "默认版面切块与阅读顺序模型：多栏论文、表格定位与防重叠必备组件。",
            englishDescription: "Default layout detector & reading-order model: essential for multi-column PDFs and tables.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "Layout · MLX",
            tierLabelZH: "版面必需",
            tierLabelEN: "Layout Core"
        ),
        CatalogModelItem(
            id: "PaddlePaddle/PaddleOCR-VL-1.6",
            displayName: "PaddleOCR-VL-1.6 (bf16 全精度原版)",
            englishDisplayName: "PaddleOCR-VL-1.6 (bf16 Full Precision)",
            kind: .vlm,
            sizeDescription: "~1.9 GB",
            description: "未量化原版高精度权重：适合极小字号、古籍文献与模糊学术论文扫描件。",
            englishDescription: "Unquantized bf16 precision: ideal for tiny fonts, archival scans, and dense academic papers.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "0.9B · bf16",
            tierLabelZH: "无损高精度",
            tierLabelEN: "Full Precision"
        ),
        CatalogModelItem(
            id: "mlx-community/PaddleOCR-VL-1.8-bf16",
            displayName: "PaddleOCR-VL-1.8 (bf16 新一代 MLX)",
            englishDisplayName: "PaddleOCR-VL-1.8 (bf16 Latest MLX)",
            kind: .vlm,
            sizeDescription: "~1.9 GB",
            description: "PaddleOCR-VL 1.8 代 MLX 原精度权重：进一步提升多语混排与公式/印章细节召回率。",
            englishDescription: "PaddleOCR-VL 1.8 MLX full-precision weights with improved formula & stamp recognition.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "0.9B · bf16",
            tierLabelZH: "新版原精",
            tierLabelEN: "Latest v1.8"
        ),
        CatalogModelItem(
            id: "mlx-community/GLM-OCR-4bit",
            displayName: "GLM-OCR-4bit (轻量多语 OCR)",
            englishDisplayName: "GLM-OCR-4bit (Compact Multilingual OCR)",
            kind: .vlm,
            sizeDescription: "~1.1 GB",
            description: "4-bit 量化轻量多语言文档模型：8GB–16GB Mac 网页长截图与笔记识别流畅。",
            englishDescription: "Quantized compact multilingual document OCR tailored for 8–16 GB Macs.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "GLM · 4-bit",
            tierLabelZH: "轻量极速",
            tierLabelEN: "Compact"
        ),
        CatalogModelItem(
            id: "mlx-community/GLM-OCR-8bit",
            displayName: "GLM-OCR-8bit (高精量化多语 OCR)",
            englishDisplayName: "GLM-OCR-8bit (High Precision GLM-OCR)",
            kind: .vlm,
            sizeDescription: "~1.5 GB",
            description: "8-bit 高精量化多语文档模型：体积仅 1.5 GB 却保留接近 bf16 的细小文字识别率。",
            englishDescription: "8-bit GLM-OCR balancing a compact 1.5 GB footprint with near-bf16 text fidelity.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "GLM · 8-bit",
            tierLabelZH: "8-bit 高精",
            tierLabelEN: "8-bit High"
        ),
        CatalogModelItem(
            id: "mlx-community/GLM-OCR-bf16",
            displayName: "GLM-OCR (bf16 多语言原版)",
            englishDisplayName: "GLM-OCR (bf16 Multilingual)",
            kind: .vlm,
            sizeDescription: "~2.2 GB",
            description: "未量化多语言文档识别候选模型：适合多语种混排网页截图与高保真版面。",
            englishDescription: "Unquantized multilingual document OCR for mixed-language screenshots and notes.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "GLM · bf16",
            tierLabelZH: "全精候选",
            tierLabelEN: "Full Precision"
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-4bit",
            displayName: "DeepSeek-OCR-4bit (轻量版)",
            englishDisplayName: "DeepSeek-OCR-4bit (Compact)",
            kind: .vlm,
            sizeDescription: "~2.0 GB",
            description: "DeepSeek-OCR 4-bit 量化版本：16GB Mac 可整页直出复杂公式与英文长文档。",
            englishDescription: "4-bit quantized DeepSeek-OCR: full-page recognition for formulas and documents on 16 GB Macs.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3B · 4-bit",
            tierLabelZH: "进阶整页",
            tierLabelEN: "Compact VLM"
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-8bit",
            displayName: "DeepSeek-OCR-8bit (高精版)",
            englishDisplayName: "DeepSeek-OCR-8bit (High Precision)",
            kind: .vlm,
            sizeDescription: "~3.6 GB",
            description: "DeepSeek-OCR 8-bit 高精度量化：兼顾内存占用与接近原版的整页 Markdown 输出质量。",
            englishDescription: "8-bit DeepSeek-OCR balancing memory footprint with near-bf16 Markdown fidelity.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3B · 8-bit",
            tierLabelZH: "高精整页",
            tierLabelEN: "High Precision"
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-2-4bit",
            displayName: "DeepSeek-OCR-2-4bit (二代轻量整页)",
            englishDisplayName: "DeepSeek-OCR-2-4bit (2nd-Gen Compact)",
            kind: .vlm,
            sizeDescription: "~2.1 GB",
            description: "DeepSeek-OCR 二代 4-bit 版本：仅 2.1 GB 即可享受新一代整页版面理解与 LaTeX 公式还原。",
            englishDescription: "2nd-gen DeepSeek-OCR quantized to 4-bit: 2.1 GB footprint with upgraded layout & LaTeX.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3.4B · 4-bit",
            tierLabelZH: "二代轻量",
            tierLabelEN: "Gen-2 4-bit"
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-2-8bit",
            displayName: "DeepSeek-OCR-2-8bit (二代高精整页)",
            englishDisplayName: "DeepSeek-OCR-2-8bit (2nd-Gen 8-bit)",
            kind: .vlm,
            sizeDescription: "~3.8 GB",
            description: "DeepSeek-OCR 二代 8-bit 版本：比 bf16 节省近半内存，复杂图表与论文 Markdown 精度极高。",
            englishDescription: "8-bit 2nd-gen DeepSeek-OCR offering near-bf16 document & table accuracy at half the RAM.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3.4B · 8-bit",
            tierLabelZH: "二代 8-bit",
            tierLabelEN: "Gen-2 8-bit"
        ),
        CatalogModelItem(
            id: "mlx-community/DeepSeek-OCR-2-bf16",
            displayName: "DeepSeek-OCR-2 (bf16 原版整页大模型)",
            englishDisplayName: "DeepSeek-OCR-2 (bf16 Full-Page VLM)",
            kind: .vlm,
            sizeDescription: "~6.5 GB",
            description: "二代整页直出原版大模型：无需版面切块即可直接理解超复杂混合排版与公式。",
            englishDescription: "2nd-gen unquantized full-page VLM handling complex mixed layouts without crop segmentation.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "3.4B · bf16",
            tierLabelZH: "原版重型",
            tierLabelEN: "Full-Page Pro"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-VL-7B-Instruct-4bit",
            displayName: "Qwen2.5-VL-7B-4bit (全能视觉理解)",
            englishDisplayName: "Qwen2.5-VL-7B-Instruct-4bit",
            kind: .vlm,
            sizeDescription: "~4.8 GB",
            description: "通义千问 7B 视觉语言大模型：适合手写体、发票表单、多语种截图与复杂语义理解。",
            englishDescription: "Versatile 7B VLM excelling at handwriting, forms, invoices, and complex visual layouts.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "7B · 4-bit",
            tierLabelZH: "中大型 VLM",
            tierLabelEN: "Mid-Tier VLM"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-VL-8B-Instruct-4bit",
            displayName: "Qwen3-VL-8B-4bit (新一代视觉主力)",
            englishDisplayName: "Qwen3-VL-8B-Instruct-4bit",
            kind: .vlm,
            sizeDescription: "~5.5 GB",
            description: "Qwen3 新一代 8B 视觉大模型：细小印刷字、日文竖排、图表与公式 OCR 精度大幅提升。",
            englishDescription: "Next-gen Qwen3 8B VLM with strong tiny-font OCR, vertical CJK, and chart comprehension.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "8B · 4-bit",
            tierLabelZH: "新一代主力",
            tierLabelEN: "Next-Gen VLM"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-VL-7B-Instruct-8bit",
            displayName: "Qwen2.5-VL-7B-8bit (高精无损量化)",
            englishDisplayName: "Qwen2.5-VL-7B-Instruct-8bit",
            kind: .vlm,
            sizeDescription: "~8.8 GB",
            description: "8-bit 高精度 7B 视觉大模型：为 24GB+ Mac 提供更低的密集数字/符号错识率。",
            englishDescription: "8-bit precision 7B VLM for 24 GB+ Macs seeking lower character error rates on dense scans.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "7B · 8-bit",
            tierLabelZH: "高精 8-bit",
            tierLabelEN: "8-bit Precision"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-VL-30B-A3B-Instruct-4bit",
            displayName: "Qwen3-VL-30B-A3B-4bit (MoE 旗舰)",
            englishDisplayName: "Qwen3-VL-30B-A3B-4bit (MoE Flagship)",
            kind: .vlm,
            sizeDescription: "~17 GB",
            description: "30B 混合专家视觉旗舰（每次仅激活 3B 参数）：M3/M4/M5 Pro & Max 上兼得超大知识量与高帧速。",
            englishDescription: "30B MoE VLM (3B active params): massive OCR & diagram reasoning at high throughput on 36 GB+ Macs.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "30B-A3B · MoE",
            tierLabelZH: "Pro/Max 旗舰",
            tierLabelEN: "MoE Flagship"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-VL-32B-Instruct-4bit",
            displayName: "Qwen2.5-VL-32B-4bit (工作站重器)",
            englishDisplayName: "Qwen2.5-VL-32B-Instruct-4bit",
            kind: .vlm,
            sizeDescription: "~19 GB",
            description: "32B 稠密视觉大模型：针对 48GB–64GB Pro/Max 工作站的多栏科研文献与手写古籍精识。",
            englishDescription: "32B dense VLM built for 48–64 GB workstations handling complex scientific papers and manuscripts.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "工作站 32B",
            tierLabelEN: "Workstation 32B"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-VL-32B-Instruct-4bit",
            displayName: "Qwen3-VL-32B-4bit (新一代 32B 旗舰)",
            englishDisplayName: "Qwen3-VL-32B-Instruct-4bit",
            kind: .vlm,
            sizeDescription: "~20 GB",
            description: "Qwen3 32B 稠密视觉旗舰：超密集表格、微缩文字、手写日漫拟声词与复杂工程图纸顶级识别。",
            englishDescription: "Qwen3 32B dense flagship for extreme micro-text, handwritten manga SFX, and dense schematics.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "工作站旗舰",
            tierLabelEN: "Dense Flagship"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-VL-72B-Instruct-4bit",
            displayName: "Qwen2.5-VL-72B-4bit (Ultra 128GB 终极版)",
            englishDisplayName: "Qwen2.5-VL-72B-Instruct-4bit (Ultra 72B)",
            kind: .vlm,
            sizeDescription: "~42 GB",
            description: "72B 终极开源视觉大模型：专为 64GB–128GB+ Max / Ultra 芯片设计，顶配本地文档与视觉理解上限。",
            englishDescription: "72B ultimate open VLM for 64–128 GB+ Max / Ultra systems — ceiling-grade local OCR accuracy.",
            minimumMemoryGB: 64,
            recommendedMinMemoryGB: 96,
            parameterLabel: "72B · 4-bit",
            tierLabelZH: "Ultra 终极",
            tierLabelEN: "Ultra 72B"
        ),

        // MARK: Local Translation Models (MLX) — Hy-MT2, HY-MT1.5, Qwen3, TranslateGemma, Gemma-3
        CatalogModelItem(
            id: "mlx-community/Hy-MT2-1.8B-4bit",
            displayName: "Hy-MT2-1.8B-4bit (最新二代推荐翻译)",
            englishDisplayName: "Hy-MT2-1.8B-4bit (Latest Gen-2 Recommended)",
            kind: .translation,
            sizeDescription: "~1.0 GB",
            description: "腾讯混元翻译 2.0 轻量旗舰：相比 1.5 代显著提升上下文连贯度、中英日俚语及 Markdown/SRT 结构保真。",
            englishDescription: "Tencent Hunyuan-MT 2.0 specialist model: upgraded context coherence, idiom fidelity & format preservation.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "1.8B · 4-bit",
            tierLabelZH: "二代首选",
            tierLabelEN: "Gen-2 Default"
        ),
        CatalogModelItem(
            id: "mlx-community/Hy-MT2-1.8B-8bit",
            displayName: "Hy-MT2-1.8B-8bit (二代轻量高精)",
            englishDisplayName: "Hy-MT2-1.8B-8bit (Gen-2 High Precision)",
            kind: .translation,
            sizeDescription: "~1.9 GB",
            description: "混元翻译 2.0 8-bit 高精量化：在 1.8B 超快响应基础上大幅降低专业词汇与小语种量化误差。",
            englishDescription: "8-bit Hy-MT2 1.8B preserving full term precision with minimal memory footprint.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "1.8B · 8-bit",
            tierLabelZH: "二代 8-bit",
            tierLabelEN: "Gen-2 8-bit"
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-1.8B-4bit",
            displayName: "HY-MT1.5-1.8B-4bit (经典轻量翻译)",
            englishDisplayName: "HY-MT1.5-1.8B-4bit (Classic Specialist)",
            kind: .translation,
            sizeDescription: "~1.1 GB",
            description: "混元 1.5 经典轻量专项翻译模型：M1–M6 全系极速流畅，可直接通过「检查直系更新」平滑升级至 Hy-MT2。",
            englishDescription: "Classic HY-MT1.5 1.8B specialist translator — upgradable to Hy-MT2 via Update Check.",
            isRecommendedDefault: false,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "1.8B · 4-bit",
            tierLabelZH: "经典轻量",
            tierLabelEN: "Classic Fast"
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-1.8B-8bit",
            displayName: "HY-MT1.5-1.8B-8bit (轻量高精版)",
            englishDisplayName: "HY-MT1.5-1.8B-8bit (High Precision)",
            kind: .translation,
            sizeDescription: "~2.0 GB",
            description: "混元翻译 1.5 8-bit 量化版：兼容旧版流程的轻量高精专项模型。",
            englishDescription: "8-bit quantized HY-MT1.5 1.8B delivering steady terminology precision.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "1.8B · 8-bit",
            tierLabelZH: "轻量高精",
            tierLabelEN: "8-bit Fast"
        ),
        CatalogModelItem(
            id: "mlx-community/Hy-MT2-7B-4bit",
            displayName: "Hy-MT2-7B-4bit (二代旗舰专项翻译)",
            englishDisplayName: "Hy-MT2-7B-4bit (Gen-2 Flagship 7B)",
            kind: .translation,
            sizeDescription: "~4.2 GB",
            description: "腾讯混元 2.0 7B 旗舰翻译模型：论文 PDF、复杂技术文档与双语长字幕翻译质量远超 1.8B 与 1.5 代。",
            englishDescription: "Tencent Hy-MT2 7B flagship translator for scholarly PDFs, manuals, and long subtitles.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "7B · 4-bit",
            tierLabelZH: "二代 7B",
            tierLabelEN: "Gen-2 7B"
        ),
        CatalogModelItem(
            id: "mlx-community/Hy-MT2-7B-8bit",
            displayName: "Hy-MT2-7B-8bit (二代无损量化顶配)",
            englishDisplayName: "Hy-MT2-7B-8bit (Gen-2 Near-Lossless)",
            kind: .translation,
            sizeDescription: "~7.8 GB",
            description: "混元 2.0 7B 8-bit 精度版：适合 24GB+ Pro/Max 设备零妥协高精度本地专业翻译。",
            englishDescription: "8-bit Hy-MT2 7B for 24 GB+ Pro/Max Macs demanding near-lossless specialist translation.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "7B · 8-bit",
            tierLabelZH: "二代顶配",
            tierLabelEN: "Gen-2 8-bit"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-1.7B-4bit",
            displayName: "Qwen3-1.7B-4bit (极速字幕精校 & 轻量译)",
            englishDisplayName: "Qwen3-1.7B-4bit (Fast Proofread & Compact LLM)",
            kind: .translation,
            sizeDescription: "~1.1 GB",
            description: "超轻量 Qwen3 指令小模型（8GB 内存秒跑）：专为「字幕同音错词与人名上下文精校」及轻量翻译打造，低延迟几乎不拖慢转写。",
            englishDescription: "Ultra-fast 1.7B Qwen3 LLM ideal for low-latency Whisper subtitle terminology proofreading and compact translation.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "1.7B · 4-bit",
            tierLabelZH: "极速精校小模型",
            tierLabelEN: "Fast Proofread"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-3B-Instruct-4bit",
            displayName: "Qwen2.5-3B-4bit (稳健字幕精校 & 译)",
            englishDisplayName: "Qwen2.5-3B-Instruct-4bit (Proofread & MT)",
            kind: .translation,
            sizeDescription: "~1.9 GB",
            description: "3B 指令模型：严格遵守格式编号不输出多余废话，适合 8–16GB Mac 做字幕专业术语精校与中英日互译。",
            englishDescription: "Deterministic 3B instruction model for clean numbered subtitle proofreading and CJK/EN translation.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "3B · 4-bit",
            tierLabelZH: "精校/翻译 3B",
            tierLabelEN: "Proofread 3B"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-4B-4bit",
            displayName: "Qwen3-4B-4bit (字幕精校 & 轻量精翻)",
            englishDisplayName: "Qwen3-4B-4bit (Proofread & Compact LLM MT)",
            kind: .translation,
            sizeDescription: "~2.4 GB",
            description: "新一代轻量全能模型：8GB Mac 也可驾驭「字幕专业术语上下文精校」、人设风格化漫画对白与多语互译。",
            englishDescription: "Compact Qwen3 LLM enabling subtitle terminology proofreading, persona-driven manga & subtitle localization on 8–16 GB Macs.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "4B · 4-bit",
            tierLabelZH: "轻量全能/精校",
            tierLabelEN: "Compact LLM"
        ),
        CatalogModelItem(
            id: "mlx-community/translategemma-4b-it-4bit",
            displayName: "TranslateGemma-4B-4bit (55 语种)",
            englishDisplayName: "TranslateGemma-4B-4bit (55 Languages)",
            kind: .translation,
            sizeDescription: "~2.5 GB",
            description: "Google TranslateGemma MLX 4-bit：专为 55 种语言互译优化，小语种覆盖广。",
            englishDescription: "Google TranslateGemma MLX 4-bit supporting high-quality translation across 55 languages.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "4B · 55 Langs",
            tierLabelZH: "55 语专项",
            tierLabelEN: "55-Lang MT"
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-7B-4bit",
            displayName: "HY-MT1.5-7B-4bit (旗舰高精翻译)",
            englishDisplayName: "HY-MT1.5-7B-4bit (Flagship Specialist MT)",
            kind: .translation,
            sizeDescription: "~4.2 GB",
            description: "混元 7B 专项翻译大模型：长篇学术论文 PDF、专业培训视频与严谨商业文本首选。",
            englishDescription: "High-precision 7B specialist translator for scholarly PDFs and professional training videos.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "7B · 4-bit",
            tierLabelZH: "专项精翻",
            tierLabelEN: "Specialist 7B"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-8B-4bit",
            displayName: "Qwen3-8B-4bit (漫画/多语精翻)",
            englishDisplayName: "Qwen3-8B-4bit (Manga & Multilingual LLM)",
            kind: .translation,
            sizeDescription: "~4.5 GB",
            description: "通义千问 8B 多语模型：日漫俚语、语气词、文化梗本地化与滑动窗口上下文表现优异。",
            englishDescription: "Versatile 8B LLM excelling at Japanese manga slang, tone localization, and subtitle context.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "8B · 4-bit",
            tierLabelZH: "漫画人设",
            tierLabelEN: "Manga Tone"
        ),
        CatalogModelItem(
            id: "mlx-community/HY-MT1.5-7B-8bit",
            displayName: "HY-MT1.5-7B-8bit (无损量化专项)",
            englishDisplayName: "HY-MT1.5-7B-8bit (Near-Lossless MT)",
            kind: .translation,
            sizeDescription: "~7.8 GB",
            description: "7B 专项翻译模型 8-bit 精度版：适合 24GB+ Mac 跑大型专业学术文献零失真翻译。",
            englishDescription: "8-bit specialist 7B translator for 24 GB+ Macs prioritizing terminology accuracy.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "7B · 8-bit",
            tierLabelZH: "专项 8-bit",
            tierLabelEN: "8-bit MT"
        ),
        CatalogModelItem(
            id: "mlx-community/translategemma-12b-it-4bit",
            displayName: "TranslateGemma-12B-4bit (高阶多语)",
            englishDisplayName: "TranslateGemma-12B-4bit (Pro Multilingual)",
            kind: .translation,
            sizeDescription: "~7.0 GB",
            description: "Google 12B 专项多语翻译模型：日/韩/欧亚全语种长句文风显著优于 4B 版本。",
            englishDescription: "12B Google specialist translator delivering markedly stronger fluency across 55 languages.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "12B · 4-bit",
            tierLabelZH: "12B 专项",
            tierLabelEN: "12B Specialist"
        ),
        CatalogModelItem(
            id: "mlx-community/gemma-3-12b-it-4bit",
            displayName: "Gemma-3-12B-4bit (140 语种文风润色)",
            englishDisplayName: "Gemma-3-12B-Instruct-4bit",
            kind: .translation,
            sizeDescription: "~7.2 GB",
            description: "Google Gemma 3 12B 指令模型：超强英文与欧洲语种文学润色与自然口语化字幕翻译。",
            englishDescription: "Gemma 3 12B offering crisp literary prose and natural conversational subtitle localization.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "12B · 4-bit",
            tierLabelZH: "多语润色",
            tierLabelEN: "Pro Fluency"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-14B-4bit",
            displayName: "Qwen3-14B-4bit (中英日主力旗舰)",
            englishDisplayName: "Qwen3-14B-4bit (CJK Flagship LLM)",
            kind: .translation,
            sizeDescription: "~8.5 GB",
            description: "14B 中英日高阶翻译模型：在 24GB–36GB Mac 上完美兼顾长句语序、专有名词与人物性格一致。",
            englishDescription: "14B CJK/EN powerhouse ideal for 24–36 GB Macs with rich persona & terminology adherence.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "14B · 4-bit",
            tierLabelZH: "24G 黄金档",
            tierLabelEN: "14B Sweet Spot"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-14B-Instruct-4bit",
            displayName: "Qwen2.5-14B-4bit (经典稳定版)",
            englishDisplayName: "Qwen2.5-14B-Instruct-4bit",
            kind: .translation,
            sizeDescription: "~8.5 GB",
            description: "极稳定输出格式的 14B 指令模型：Markdown/LaTeX 复杂技术文档批处理零跑偏。",
            englishDescription: "Rock-solid structured output translator for technical docs with LaTeX and Markdown.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "14B · 4-bit",
            tierLabelZH: "工程文档",
            tierLabelEN: "Structured 14B"
        ),
        CatalogModelItem(
            id: "mlx-community/translategemma-27b-it-4bit",
            displayName: "TranslateGemma-27B-4bit (专业专项顶配)",
            englishDisplayName: "TranslateGemma-27B-4bit (Flagship Specialist)",
            kind: .translation,
            sizeDescription: "~15.5 GB",
            description: "27B 专项翻译天花板：针对 32GB–128GB Pro/Max 机型，55 国语言出版级翻译水准。",
            englishDescription: "27B dedicated translation powerhouse for 36 GB+ Macs — publication-grade across 55 languages.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "27B · 4-bit",
            tierLabelZH: "32G+ 专项王",
            tierLabelEN: "27B Specialist"
        ),
        CatalogModelItem(
            id: "mlx-community/gemma-3-27b-it-4bit",
            displayName: "Gemma-3-27B-4bit (文学与字幕顶配)",
            englishDisplayName: "Gemma-3-27B-Instruct-4bit",
            kind: .translation,
            sizeDescription: "~15.8 GB",
            description: "Google Gemma 3 旗舰 27B：长对话影视字幕与文学漫画译文自然度接近母语译者。",
            englishDescription: "Flagship Gemma 3 27B approaching human-level idiom and stylistic nuance in subtitles and books.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "27B · 4-bit",
            tierLabelZH: "文学级 27B",
            tierLabelEN: "Literary 27B"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-30B-A3B-4bit",
            displayName: "Qwen3-30B-A3B-4bit (MoE 极速大杯)",
            englishDisplayName: "Qwen3-30B-A3B-4bit (MoE High-Speed)",
            kind: .translation,
            sizeDescription: "~17 GB",
            description: "30B 混合专家模型（仅激活 3B 参数）：大内存芯片上拥有极高的生成 tokens/s 与整本漫画一致性。",
            englishDescription: "30B MoE (3B active params) achieving blistering generation speed alongside flagship 30B quality.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "30B-A3B · MoE",
            tierLabelZH: "MoE 高速大杯",
            tierLabelEN: "MoE Flagship"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen3-32B-4bit",
            displayName: "Qwen3-32B-4bit (工作站日漫/学术王牌)",
            englishDisplayName: "Qwen3-32B-4bit (Workstation Flagship)",
            kind: .translation,
            sizeDescription: "~18.5 GB",
            description: "32B 稠密大模型：M3/M4/M5/M6 Max 标配，精准拿捏双关语、古文典故与前沿跨学科术语。",
            englishDescription: "32B dense flagship for Pro/Max Macs — handles wordplay, classical idioms, and dense papers.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "工作站 32B",
            tierLabelEN: "Dense 32B"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-32B-Instruct-4bit",
            displayName: "Qwen2.5-32B-4bit (高稳定 32B)",
            englishDisplayName: "Qwen2.5-32B-Instruct-4bit",
            kind: .translation,
            sizeDescription: "~18.5 GB",
            description: "无冗余思考输出的 32B 指令翻译引擎，适合 48GB+ 大内存主机批量翻译超长 PDF 与字幕。",
            englishDescription: "Direct, deterministic 32B instruction model ideal for unattended batch PDF & subtitle pipelines.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "批处理 32B",
            tierLabelEN: "Batch 32B"
        ),
        CatalogModelItem(
            id: "mlx-community/Qwen2.5-72B-Instruct-4bit",
            displayName: "Qwen2.5-72B-4bit (Ultra 128GB 终极精翻)",
            englishDisplayName: "Qwen2.5-72B-Instruct-4bit (Ultra 72B)",
            kind: .translation,
            sizeDescription: "~41 GB",
            description: "72B 开源翻译模型顶峰：专为 64GB–128GB+ Max / Ultra 打造，本地离线可媲美顶级云端商用模型。",
            englishDescription: "72B pinnacle offline translator for 64–128 GB+ Max / Ultra systems, rivaling frontier cloud APIs.",
            minimumMemoryGB: 64,
            recommendedMinMemoryGB: 96,
            parameterLabel: "72B · 4-bit",
            tierLabelZH: "Ultra 终极",
            tierLabelEN: "Ultra 72B"
        ),

        // MARK: Manga Vision Models (CoreML / ONNX)
        CatalogModelItem(
            id: "ogkalu/comic-text-and-bubble-detector",
            displayName: "Comic Text & Bubble Detector (GPU/NPU)",
            englishDisplayName: "Comic Text & Bubble Detector (GPU/NPU)",
            kind: .comicVision,
            sizeDescription: "~44 MB",
            description: "漫画气泡与浮字实例分割（RT-DETRv2 · CoreML GPU/NPU 加速）：精确区分对话气泡与背景拟声词。",
            englishDescription: "RT-DETRv2 comic bubble & floating text detector via CoreML GPU/NPU for speech/SFX separation.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "ONNX · CoreML",
            tierLabelZH: "气泡分割",
            tierLabelEN: "Bubble Seg",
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
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "CoreML · ANE",
            tierLabelZH: "无痕擦除",
            tierLabelEN: "LaMa Inpaint",
            allowPatterns: ["LaMa.mlpackage/*"]
        ),
    ]

    public static let whisperItems: [WhisperCatalogItem] = [
        WhisperCatalogItem(
            id: "ggml-large-v3-turbo-q5_0.bin",
            displayName: "Whisper large-v3-turbo-q5_0 (主力推荐)",
            englishDisplayName: "Whisper large-v3-turbo-q5_0 (Recommended)",
            encoderZipName: "ggml-large-v3-turbo-encoder.mlmodelc.zip",
            sizeDescription: "~547 MB + ANE",
            description: "默认主力视频转录模型：速度最快、多语高精度且带 CoreML ANE 神经网络引擎编码器加速。",
            englishDescription: "Default flagship subtitle model: fastest speed, high multilingual accuracy & CoreML ANE encoder.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            isRecommendedDefault: true
        ),
        WhisperCatalogItem(
            id: "ggml-large-v3-turbo-q8_0.bin",
            displayName: "Whisper large-v3-turbo-q8_0 (高精量化)",
            englishDisplayName: "Whisper large-v3-turbo-q8_0 (High Precision)",
            encoderZipName: "ggml-large-v3-turbo-encoder.mlmodelc.zip",
            sizeDescription: "~874 MB + ANE",
            description: "Turbo 架构 8-bit 量化版本：专业学术讲座、多语混合名词识别率更稳。",
            englishDescription: "8-bit quantized Turbo for stronger academic terminology and mixed-language accuracy.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16
        ),
        WhisperCatalogItem(
            id: "ggml-large-v3-turbo.bin",
            displayName: "Whisper large-v3-turbo (fp16 全精原版)",
            englishDisplayName: "Whisper large-v3-turbo (Full fp16)",
            encoderZipName: "ggml-large-v3-turbo-encoder.mlmodelc.zip",
            sizeDescription: "~1.6 GB + ANE",
            description: "未量化完整 fp16 Turbo 模型：16GB–128GB Apple Silicon 满血跑 Whisper 首选无损版。",
            englishDescription: "Full unquantized fp16 Turbo weights for maximum subtitle accuracy on 16 GB+ Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24
        ),
        WhisperCatalogItem(
            id: "ggml-large-v3-q5_0.bin",
            displayName: "Whisper large-v3-q5_0 (完整大模型量化)",
            englishDisplayName: "Whisper large-v3-q5_0 (Full Architecture)",
            encoderZipName: "ggml-large-v3-encoder.mlmodelc.zip",
            sizeDescription: "~1.1 GB + ANE",
            description: "完整 32 层 Decoder 的 Large-V3 量化版：强噪音背景、音乐混音、方言口音抗干扰能力更强。",
            englishDescription: "Full 32-layer decoder Large-V3 (q5_0) excelling in noisy audio, music, and heavy accents.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16
        ),
        WhisperCatalogItem(
            id: "ggml-large-v3.bin",
            displayName: "Whisper large-v3 (fp16 终极完全体)",
            englishDisplayName: "Whisper large-v3 (Ultimate Full fp16)",
            encoderZipName: "ggml-large-v3-encoder.mlmodelc.zip",
            sizeDescription: "~3.1 GB + ANE",
            description: "最高精度的 1.55B 参数无损原版：适合大内存 Mac 追求极致的难听清日文/英文学术语音字幕。",
            englishDescription: "Full unquantized 1.55B Large-V3 flagship for ultimate transcription fidelity on 24 GB+ Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24
        ),
        WhisperCatalogItem(
            id: "ggml-medium-q5_0.bin",
            displayName: "Whisper medium-q5_0 (均衡轻量)",
            englishDisplayName: "Whisper medium-q5_0 (Compact)",
            encoderZipName: "ggml-medium-encoder.mlmodelc.zip",
            sizeDescription: "~539 MB + ANE",
            description: "经典 Medium 量化版：适合 8GB 入门机型运行轻量多语听写。",
            englishDescription: "Classic Medium q5_0 balancing size and multilingual fidelity for 8 GB Macs.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8
        ),
        WhisperCatalogItem(
            id: "ggml-medium.bin",
            displayName: "Whisper medium (fp16 原版)",
            englishDisplayName: "Whisper medium (Full fp16)",
            encoderZipName: "ggml-medium-encoder.mlmodelc.zip",
            sizeDescription: "~1.5 GB + ANE",
            description: "Medium fp16 原版模型：比 Large-V3 更低的推理耗时与稳定标点输出。",
            englishDescription: "Unquantized Medium weights offering steady punctuation and moderate memory usage.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16
        ),
        WhisperCatalogItem(
            id: "ggml-small-q5_1.bin",
            displayName: "Whisper small-q5_1 (超快轻量)",
            englishDisplayName: "Whisper small-q5_1 (Fast Lightweight)",
            encoderZipName: "ggml-small-encoder.mlmodelc.zip",
            sizeDescription: "~190 MB + ANE",
            description: "仅 190 MB 的超轻量模型：清晰人声会议录音、英语课程视频极速生成字幕。",
            englishDescription: "Ultra-compact 190 MB model for rapid transcription of clear speech and lectures.",
            minimumMemoryGB: 4,
            recommendedMinMemoryGB: 8
        ),
        WhisperCatalogItem(
            id: "ggml-small.bin",
            displayName: "Whisper small (fp16 原版)",
            englishDisplayName: "Whisper small (Full fp16)",
            encoderZipName: "ggml-small-encoder.mlmodelc.zip",
            sizeDescription: "~488 MB + ANE",
            description: "Small 原版模型：兼顾体积与清晰中文/英文人声断句。",
            englishDescription: "Unquantized Small weights for quick, lightweight bilingual captioning.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8
        ),
        WhisperCatalogItem(
            id: "ggml-base-q5_1.bin",
            displayName: "Whisper base-q5_1 (极速草稿)",
            englishDisplayName: "Whisper base-q5_1 (Ultra-Fast Draft)",
            encoderZipName: "ggml-base-encoder.mlmodelc.zip",
            sizeDescription: "~60 MB + ANE",
            description: "60 MB 极简快速模型：超长数小时录屏秒级出粗略时间轴草稿。",
            englishDescription: "60 MB draft model for ultra-fast rough timeline generation on hours-long recordings.",
            minimumMemoryGB: 4,
            recommendedMinMemoryGB: 8
        ),
        WhisperCatalogItem(
            id: "ggml-tiny-q5_1.bin",
            displayName: "Whisper tiny-q5_1 (极微测试版)",
            englishDisplayName: "Whisper tiny-q5_1 (Tiny Test)",
            encoderZipName: "ggml-tiny-encoder.mlmodelc.zip",
            sizeDescription: "~32 MB + ANE",
            description: "仅 32 MB：低硬盘占用验证流程或极快速清晰英文音频转录。",
            englishDescription: "Tiny 32 MB model for minimal disk footprint or rapid English speech drafts.",
            minimumMemoryGB: 4,
            recommendedMinMemoryGB: 8
        ),
    ]

    public static func items(for category: ModelDownloadCategory) -> [CatalogModelItem] {
        recommendedItems.filter { $0.category == category }
    }

    public static func compatibility(for item: CatalogModelItem, hardware: HardwareProfile) -> ModelCompatibilityStatus {
        let mem = max(4, hardware.memoryGB)
        if mem < item.minimumMemoryGB {
            return .insufficientMemory(requiredGB: item.minimumMemoryGB, currentGB: mem)
        }
        if item.isRecommendedDefault {
            return .recommended
        }
        if mem >= 64 && item.recommendedMinMemoryGB >= 48 {
            return .recommended
        }
        if mem >= 36 && mem < 64 && (item.recommendedMinMemoryGB == 36 || item.recommendedMinMemoryGB == 48) {
            return .recommended
        }
        if mem >= 24 && mem < 36 && item.recommendedMinMemoryGB == 24 {
            return .recommended
        }
        return .compatible
    }

    public static func sortedItems(for category: ModelDownloadCategory, hardware: HardwareProfile) -> [CatalogModelItem] {
        let base = items(for: category)
        return base.enumerated().sorted { lhs, rhs in
            let lCompat = compatibility(for: lhs.element, hardware: hardware)
            let rCompat = compatibility(for: rhs.element, hardware: hardware)
            if lCompat.sortRank != rCompat.sortRank {
                return lCompat.sortRank < rCompat.sortRank
            }
            // Within recommended: defaults first, then higher recommendedMinMemoryGB
            if lCompat == .recommended {
                if lhs.element.isRecommendedDefault != rhs.element.isRecommendedDefault {
                    return lhs.element.isRecommendedDefault
                }
                if lhs.element.recommendedMinMemoryGB != rhs.element.recommendedMinMemoryGB {
                    return lhs.element.recommendedMinMemoryGB > rhs.element.recommendedMinMemoryGB
                }
            }
            // Within compatible/insufficient: sort smaller required memory first
            if lhs.element.minimumMemoryGB != rhs.element.minimumMemoryGB {
                return lhs.element.minimumMemoryGB < rhs.element.minimumMemoryGB
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    public static func compatibility(forWhisper item: WhisperCatalogItem, hardware: HardwareProfile) -> ModelCompatibilityStatus {
        let mem = max(4, hardware.memoryGB)
        if mem < item.minimumMemoryGB {
            return .insufficientMemory(requiredGB: item.minimumMemoryGB, currentGB: mem)
        }
        if item.isRecommendedDefault {
            return .recommended
        }
        if mem >= 24 && item.recommendedMinMemoryGB >= 24 {
            return .recommended
        }
        return .compatible
    }

    public static func sortedWhisperItems(hardware: HardwareProfile) -> [WhisperCatalogItem] {
        whisperItems.enumerated().sorted { lhs, rhs in
            let lCompat = compatibility(forWhisper: lhs.element, hardware: hardware)
            let rCompat = compatibility(forWhisper: rhs.element, hardware: hardware)
            if lCompat.sortRank != rCompat.sortRank {
                return lCompat.sortRank < rCompat.sortRank
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    public static func whisperRecommendedDescription(lang: AppLanguage) -> String {
        L10n.t(
            "Whisper + CoreML ANE 编码器加速包 + 自动配置 whisper-cli / ffmpeg，视频音轨转录毫秒级响应。",
            "Whisper + CoreML ANE encoder + auto-configured whisper-cli / ffmpeg for fast bilingual video subtitles.",
            lang
        )
    }

    public static let defaultBundleRepoIDs: [String] = [
        "mlx-community/PaddleOCR-VL-1.6-5bit",
        "HashNuke/pp-doclayout-v3-mlx",
    ]

    /// Infers rich `CatalogModelItem` metadata for any HuggingFace Repo ID or installed model ID
    /// not yet in the static catalog (e.g. live HF refreshes, `Hy-MT2` upgrades, or custom downloads).
    public static func inferCatalogItem(
        fromRepoID rawID: String,
        downloads: Int? = nil,
        sizeMB: Int? = nil,
        preferredKind: ModelKind? = nil,
        isLiveDiscovered: Bool = false,
        isLocalCustomOnly: Bool = false
    ) -> CatalogModelItem {
        let low = rawID.lowercased()
        let leaf = rawID.hasPrefix("/")
            ? URL(fileURLWithPath: rawID).lastPathComponent
            : (rawID.split(separator: "/").last.map(String.init) ?? rawID)

        let kind: ModelKind = preferredKind ?? {
            if low.contains("doclayout") || low.contains("layout") { return .layout }
            if low.contains("comic-text") || low.contains("bubble-detector") || low.contains("lama") { return .comicVision }
            if low.contains("-vl") || low.contains("_vl") || low.contains("ocr") || low.contains("vlm") { return .vlm }
            return .translation
        }()

        let quant: String? = {
            for token in ["4bit", "5bit", "6bit", "8bit", "bf16", "bfloat16", "fp16"] {
                if low.contains(token) { return token == "bfloat16" ? "bf16" : token }
            }
            return nil
        }()

        let paramB = ModelParamBucket.parseBillions(from: leaf)
        var paramParts: [String] = []
        if let paramB {
            if paramB >= 1.0 {
                let text = paramB.rounded() == paramB ? "\(Int(paramB))B" : String(format: "%.1fB", paramB)
                paramParts.append(text)
            } else {
                paramParts.append("\(Int((paramB * 1000).rounded()))M")
            }
        }
        if low.contains("a3b") || low.contains("moe") {
            paramParts.append("MoE")
        }
        if let quant {
            paramParts.append(quant)
        }
        let paramLabel = paramParts.joined(separator: " · ")

        let estimatedGB: Double = {
            if let sizeMB, sizeMB > 0 {
                return Double(sizeMB) / 1024.0
            }
            let b = paramB ?? (kind == .layout ? 0.15 : 2.0)
            let bytesPerParam: Double
            switch quant {
            case "4bit": bytesPerParam = 0.56
            case "5bit": bytesPerParam = 0.68
            case "6bit": bytesPerParam = 0.80
            case "8bit": bytesPerParam = 1.08
            default: bytesPerParam = 2.05
            }
            return max(0.2, b * bytesPerParam)
        }()

        let sizeDesc: String = {
            if let sizeMB, sizeMB > 0 {
                return sizeMB >= 1024 ? String(format: "%.1f GB", Double(sizeMB) / 1024.0) : "\(sizeMB) MB"
            }
            return estimatedGB >= 1.0 ? String(format: "~%.1f GB", estimatedGB) : "~\(Int((estimatedGB * 1024).rounded())) MB"
        }()

        let minMemGB: Int
        let recMemGB: Int
        if estimatedGB >= 34 {
            minMemGB = 64; recMemGB = 96
        } else if estimatedGB >= 16 {
            minMemGB = 32; recMemGB = 36
        } else if estimatedGB >= 7.0 {
            minMemGB = 16; recMemGB = 24
        } else if estimatedGB >= 3.2 {
            minMemGB = 16; recMemGB = 16
        } else {
            minMemGB = 8; recMemGB = 8
        }

        let tagZH = isLocalCustomOnly ? "本地自装" : (isLiveDiscovered ? "在线最新" : "社区扩展")
        let tagEN = isLocalCustomOnly ? "Local Installed" : (isLiveDiscovered ? "Live HF" : "HF Hub")
        let descZH = isLocalCustomOnly
            ? "本地已安装模型（未收录在内置固定清单，可正常启用、查看位置或卸载）。"
            : "HuggingFace 在线发现模型，支持一键下载、启用与硬件内存匹配检测。"
        let descEN = isLocalCustomOnly
            ? "Locally installed model discovered on disk — ready to activate, reveal, or uninstall."
            : "Live-discovered HuggingFace model with hardware memory check and one-click install."

        return CatalogModelItem(
            id: rawID,
            displayName: leaf,
            englishDisplayName: leaf,
            kind: kind,
            sizeDescription: sizeDesc,
            description: descZH,
            englishDescription: descEN,
            isRecommendedDefault: false,
            minimumMemoryGB: minMemGB,
            recommendedMinMemoryGB: recMemGB,
            parameterLabel: paramLabel,
            tierLabelZH: tagZH,
            tierLabelEN: tagEN,
            isLiveDiscovered: isLiveDiscovered,
            isLocalCustomOnly: isLocalCustomOnly,
            downloadsCount: downloads
        )
    }

    public static func mergedAndSortedItems(
        for category: ModelDownloadCategory,
        hardware: HardwareProfile,
        installedModels: DiscoveredModels,
        liveItems: [CatalogModelItem],
        upgrades: [ModelUpgradeSuggestion],
        criteria: ModelFilterCriteria
    ) -> [CatalogModelItem] {
        var byLowerID: [String: CatalogModelItem] = [:]
        var orderedKeys: [String] = []

        func upsert(_ item: CatalogModelItem, preferIncoming: Bool = false) {
            let key = item.id.lowercased()
            if let existing = byLowerID[key] {
                if preferIncoming {
                    byLowerID[key] = item
                } else if existing.downloadsCount == nil, let dl = item.downloadsCount {
                    byLowerID[key] = CatalogModelItem(
                        id: existing.id,
                        displayName: existing.displayName,
                        englishDisplayName: existing.englishDisplayName,
                        kind: existing.kind,
                        sizeDescription: existing.sizeDescription,
                        description: existing.description,
                        englishDescription: existing.englishDescription,
                        isRecommendedDefault: existing.isRecommendedDefault,
                        minimumMemoryGB: existing.minimumMemoryGB,
                        recommendedMinMemoryGB: existing.recommendedMinMemoryGB,
                        parameterLabel: existing.parameterLabel,
                        tierLabelZH: existing.tierLabelZH,
                        tierLabelEN: existing.tierLabelEN,
                        allowPatterns: existing.allowPatterns,
                        isLiveDiscovered: existing.isLiveDiscovered || item.isLiveDiscovered,
                        isLocalCustomOnly: existing.isLocalCustomOnly,
                        downloadsCount: dl
                    )
                }
            } else {
                byLowerID[key] = item
                orderedKeys.append(key)
            }
        }

        // 1. Curated built-in catalog items for this category
        for item in items(for: category) {
            upsert(item)
        }

        // 2. Any installed local models in this category (guarantees Hy-MT2 / custom models always appear)
        let installedForCategory: [DiscoveredModel]
        switch category {
        case .ocr:
            installedForCategory = installedModels.vlmModels + installedModels.layoutModels
        case .translation:
            installedForCategory = installedModels.translationModels
        case .manga:
            installedForCategory = installedModels.comicVisionModels
        case .subtitle:
            installedForCategory = []
        }

        var installedLowerIDs = Set<String>()
        for model in installedForCategory {
            let lowID = model.id.lowercased()
            installedLowerIDs.insert(lowID)
            let sizeText = model.sizeMB > 0
                ? (model.sizeMB >= 1024 ? String(format: "%.1f GB", Double(model.sizeMB) / 1024.0) : "\(model.sizeMB) MB")
                : nil
            if let existing = byLowerID[lowID] {
                if let sizeText {
                    byLowerID[lowID] = existing.withUpdatedSize(sizeText)
                }
            } else {
                let inferred = inferCatalogItem(
                    fromRepoID: model.id,
                    sizeMB: model.sizeMB,
                    preferredKind: model.kind,
                    isLiveDiscovered: false,
                    isLocalCustomOnly: true
                )
                upsert(inferred)
            }
        }

        // 3. Upgradable candidates discovered by ModelUpdateChecker (guarantees lineage upgrades appear in list too)
        var upgradableInstalledLowerIDs = Set<String>()
        for upg in upgrades {
            let cat: ModelDownloadCategory = {
                switch upg.kind {
                case .vlm, .layout: return .ocr
                case .translation: return .translation
                case .comicVision: return .manga
                }
            }()
            guard cat == category else { continue }
            upgradableInstalledLowerIDs.insert(upg.installedID.lowercased())
            let lowCand = upg.candidateID.lowercased()
            if byLowerID[lowCand] == nil {
                upsert(inferCatalogItem(
                    fromRepoID: upg.candidateID,
                    preferredKind: upg.kind,
                    isLiveDiscovered: true
                ))
            }
        }

        // 4. Live HF discovered items for this category
        for live in liveItems where live.category == category {
            upsert(live)
        }

        let indexMap = Dictionary(uniqueKeysWithValues: orderedKeys.enumerated().map { ($0.element, $0.offset) })
        let allMerged = orderedKeys.compactMap { byLowerID[$0] }

        let filtered = allMerged.filter { item in
            let low = item.id.lowercased()
            return item.matches(
                criteria: criteria,
                isInstalled: installedLowerIDs.contains(low),
                hasUpgrade: upgradableInstalledLowerIDs.contains(low),
                hardware: hardware
            )
        }

        return filtered.sorted { lhs, rhs in
            let lCompat = compatibility(for: lhs, hardware: hardware)
            let rCompat = compatibility(for: rhs, hardware: hardware)
            if lCompat.sortRank != rCompat.sortRank {
                return lCompat.sortRank < rCompat.sortRank
            }
            let lInstalled = installedLowerIDs.contains(lhs.id.lowercased())
            let rInstalled = installedLowerIDs.contains(rhs.id.lowercased())
            if lInstalled != rInstalled {
                return lInstalled
            }
            if lhs.isRecommendedDefault != rhs.isRecommendedDefault {
                return lhs.isRecommendedDefault
            }
            // Prefer curated items ahead of live-discovered items within same compatibility tier
            if lhs.isLiveDiscovered != rhs.isLiveDiscovered {
                return !lhs.isLiveDiscovered
            }
            if lCompat == .recommended && lhs.recommendedMinMemoryGB != rhs.recommendedMinMemoryGB {
                return lhs.recommendedMinMemoryGB > rhs.recommendedMinMemoryGB
            }
            if lhs.minimumMemoryGB != rhs.minimumMemoryGB {
                return lhs.minimumMemoryGB < rhs.minimumMemoryGB
            }
            let lIdx = indexMap[lhs.id.lowercased()] ?? Int.max
            let rIdx = indexMap[rhs.id.lowercased()] ?? Int.max
            if lIdx != rIdx { return lIdx < rIdx }
            return (lhs.downloadsCount ?? 0) > (rhs.downloadsCount ?? 0)
        }
    }

    public static func mergedAndSortedWhisperItems(
        hardware: HardwareProfile,
        installedWhisper: [DiscoveredWhisperModel],
        liveWhisper: [WhisperCatalogItem],
        criteria: ModelFilterCriteria
    ) -> [WhisperCatalogItem] {
        var byID: [String: WhisperCatalogItem] = [:]
        var ordered: [String] = []
        for item in whisperItems {
            byID[item.id] = item
            ordered.append(item.id)
        }
        for item in liveWhisper {
            if byID[item.id] == nil {
                byID[item.id] = item
                ordered.append(item.id)
            }
        }
        for installed in installedWhisper {
            if byID[installed.id] == nil {
                let sizeDesc = installed.sizeMB > 0
                    ? (installed.sizeMB >= 1024 ? String(format: "%.1f GB", Double(installed.sizeMB) / 1024.0) : "\(installed.sizeMB) MB")
                    : "Custom"
                byID[installed.id] = WhisperCatalogItem(
                    id: installed.id,
                    displayName: installed.displayName,
                    englishDisplayName: installed.displayName,
                    encoderZipName: nil,
                    sizeDescription: installed.hasCoreML ? "\(sizeDesc) + ANE" : sizeDesc,
                    description: "本地已安装的自定义 Whisper ggml 模型。",
                    englishDescription: "Locally installed custom Whisper ggml model.",
                    minimumMemoryGB: 8,
                    recommendedMinMemoryGB: 8
                )
                ordered.append(installed.id)
            }
        }

        let installedSet = Set(installedWhisper.map(\.id))
        let query = criteria.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = ordered.compactMap { byID[$0] }.filter { item in
            let isInstalled = installedSet.contains(item.id)
            if !query.isEmpty {
                let hay = "\(item.id) \(item.displayName) \(item.englishDisplayName) \(item.description)".lowercased()
                if !hay.contains(query) { return false }
            }
            if criteria.source == .installed && !isInstalled { return false }
            let diskGB = ModelDiskBucket.parseDiskGB(from: item.sizeDescription)
            if !criteria.diskBucket.matches(diskGB: diskGB) { return false }
            if criteria.onlyCompatible && !compatibility(forWhisper: item, hardware: hardware).isInstallable {
                return false
            }
            return true
        }

        let idxMap = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })
        return filtered.sorted { lhs, rhs in
            let lCompat = compatibility(forWhisper: lhs, hardware: hardware)
            let rCompat = compatibility(forWhisper: rhs, hardware: hardware)
            if lCompat.sortRank != rCompat.sortRank { return lCompat.sortRank < rCompat.sortRank }
            let li = installedSet.contains(lhs.id)
            let ri = installedSet.contains(rhs.id)
            if li != ri { return li }
            if lhs.isRecommendedDefault != rhs.isRecommendedDefault { return lhs.isRecommendedDefault }
            return (idxMap[lhs.id] ?? Int.max) < (idxMap[rhs.id] ?? Int.max)
        }
    }
}
