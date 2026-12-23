import Foundation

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
    case openAIWhisper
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
        case .openAIWhisper: "OpenAI (Whisper)"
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
        if low.contains("whisper") || low.hasPrefix("ggml-") && !low.contains("silero") {
            return .openAIWhisper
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
/// One model the app knows about: in the curated catalog, found online, found on disk, or built into macOS.
/// The same type serves every role and runtime, so the page, the installer and the update check treat
/// an OCR model, a speech model and an inpainting model the same way.
public struct ModelEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let englishDisplayName: String
    public let role: ModelRole
    public let runtime: ModelRuntime
    public let source: ModelSource
    public var sizeDescription: String
    public let description: String
    public let englishDescription: String
    public let isRecommendedDefault: Bool
    public let minimumMemoryGB: Int
    public let recommendedMinMemoryGB: Int
    public let parameterLabel: String
    public let tierLabelZH: String
    public let tierLabelEN: String
    public let allowPatterns: [String]
    public var isLiveDiscovered: Bool
    public var isLocalCustomOnly: Bool
    public var downloadsCount: Int?
    /// Set when the weights' license limits how they may be used (AGPL, or unclear). Such a model is never
    /// recommended or downloaded by default: the page shows the notice and asks before downloading it.
    public let licenseNotice: String?
    /// Credit the weights' license asks for (CC-BY), shown with the model.
    public let attribution: String?

    public init(
        id: String,
        displayName: String,
        englishDisplayName: String? = nil,
        role: ModelRole,
        runtime: ModelRuntime? = nil,
        source: ModelSource = .hfRepo,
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
        downloadsCount: Int? = nil,
        licenseNotice: String? = nil,
        attribution: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.englishDisplayName = englishDisplayName ?? displayName
        self.role = role
        self.runtime = runtime ?? (source == .system ? .system : role.defaultRuntime)
        self.source = source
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
        self.licenseNotice = licenseNotice
        self.attribution = attribution
    }

    /// A whisper.cpp ggml file from the official repository (transcription).
    public static func whisper(
        id: String,
        displayName: String,
        englishDisplayName: String? = nil,
        encoderZipName: String?,
        sizeDescription: String,
        description: String,
        englishDescription: String? = nil,
        minimumMemoryGB: Int = 8,
        recommendedMinMemoryGB: Int = 8,
        isRecommendedDefault: Bool = false,
        isLiveDiscovered: Bool = false
    ) -> ModelEntry {
        ModelEntry(
            id: id,
            displayName: displayName,
            englishDisplayName: englishDisplayName,
            role: .transcribe,
            runtime: .whisperCpp,
            source: .hfFile(repo: ModelCatalog.whisperRepo, file: id, companionZip: encoderZipName),
            sizeDescription: sizeDescription,
            description: description,
            englishDescription: englishDescription,
            isRecommendedDefault: isRecommendedDefault,
            minimumMemoryGB: minimumMemoryGB,
            recommendedMinMemoryGB: recommendedMinMemoryGB,
            isLiveDiscovered: isLiveDiscovered
        )
    }

    public var capability: ModelCapability { role.capability }
    public var isSystem: Bool { runtime == .system }

    /// The CoreML encoder archive that speeds up a whisper model, if it has one.
    public var encoderZipName: String? {
        if case .hfFile(_, _, let zip) = source { return zip }
        return nil
    }

    /// Family and version, used to find newer models of the same line.
    public var lineage: ModelIdentity? { ModelLineageMatcher.parseIdentity(from: id) }

    public var vendor: ModelVendor { ModelVendor.detect(from: id) }

    public var organization: String {
        switch source {
        case .system: return "apple"
        case .hfFile(let repo, _, _): return repo.split(separator: "/").first.map(String.init) ?? repo
        case .hfRepo:
            if id.hasPrefix("/") { return "local" }
            return id.split(separator: "/").first.map(String.init) ?? "huggingface"
        }
    }

    public var paramBillions: Double? {
        ModelParamBucket.parseBillions(from: parameterLabel) ?? ModelParamBucket.parseBillions(from: id)
    }

    public var estimatedDiskGB: Double? {
        ModelDiskBucket.parseDiskGB(from: sizeDescription)
    }

    /// The license notice in the interface language.
    public func localizedLicenseNotice(_ lang: AppLanguage) -> String? {
        guard let licenseNotice else { return nil }
        return licenseNotice == "许可证待确认" ? L10n.t(licenseNotice, "license unclear", lang) : licenseNotice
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

    public func withUpdatedSize(_ newSizeDescription: String, isLocalCustomOnly: Bool? = nil) -> ModelEntry {
        var copy = self
        copy.sizeDescription = newSizeDescription
        if let isLocalCustomOnly { copy.isLocalCustomOnly = isLocalCustomOnly }
        return copy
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

public enum ModelCatalog {
    public static let appleVisionID = "system.appleVision"
    public static let appleTranslationID = "system.appleTranslation"
    public static let whisperRepo = "ggerganov/whisper.cpp"
    public static let vadRepo = "ggml-org/whisper-vad"

    /// Models that come with macOS. They are always present, need no download and cannot be deleted.
    public static let systemEntries: [ModelEntry] = [
        ModelEntry(
            id: appleVisionID,
            displayName: "Apple Vision 文字识别",
            englishDisplayName: "Apple Vision text recognition",
            role: .fineOCR,
            source: .system,
            sizeDescription: "0 MB",
            description: "macOS 自带，截图先用它；下载的识别模型都用不了时也由它接手。",
            englishDescription: "Built into macOS. Screenshots start with it, and it takes over when no downloaded model works.",
            recommendedMinMemoryGB: 4
        ),
        ModelEntry(
            id: appleTranslationID,
            displayName: "Apple 离线翻译",
            englishDisplayName: "Apple on-device translation",
            role: .translateLocal,
            source: .system,
            sizeDescription: "0 MB",
            description: "macOS 自带，语言包在「系统设置 › 通用 › 语言与地区 › 翻译语言」里管理。",
            englishDescription: "Built into macOS. Manage languages in System Settings › General › Language & Region › Translation Languages.",
            recommendedMinMemoryGB: 4
        ),
    ]

    public static func systemEntry(for role: ModelRole) -> ModelEntry? {
        systemEntries.first { $0.role == role }
    }

    public static let recommendedItems: [ModelEntry] = [
        // MARK: Document OCR (VLM & Layout) — 8GB Entry to 128GB Flagship
        ModelEntry(
            id: "mlx-community/PaddleOCR-VL-1.6-5bit",
            displayName: "PaddleOCR-VL-1.6-5bit (主力识别)",
            englishDisplayName: "PaddleOCR-VL-1.6-5bit (Default OCR)",
            role: .fineOCR,
            sizeDescription: "~774 MB",
            description: "默认的识别模型：中英日混排、表格和公式都能认，速度和准确度比较均衡。",
            englishDescription: "Default recognition model: reads mixed Chinese, English and Japanese, tables and formulas, with a good balance of speed and accuracy.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "0.9B · 5-bit",
            tierLabelZH: "轻量主力",
            tierLabelEN: "Balanced"
        ),
        ModelEntry(
            id: "HashNuke/pp-doclayout-v3-mlx",
            displayName: "PP-DocLayoutV3 (版面分析)",
            englishDisplayName: "PP-DocLayoutV3 (Layout Analysis)",
            role: .layout,
            sizeDescription: "~127 MB",
            description: "先把页面分成正文、标题、表格、图片等区块，并排好阅读顺序，多栏论文不容易串行。",
            englishDescription: "Splits a page into text, headings, tables and figures and puts them in reading order, so multi-column papers don't get mixed up.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "Layout",
            tierLabelZH: "版面必需",
            tierLabelEN: "Layout Core"
        ),
        ModelEntry(
            id: "PaddlePaddle/PaddleOCR-VL-1.6",
            displayName: "PaddleOCR-VL-1.6 (bf16 全精度原版)",
            englishDisplayName: "PaddleOCR-VL-1.6 (bf16 Full Precision)",
            role: .fineOCR,
            sizeDescription: "~1.9 GB",
            description: "没有压缩过的原版，比默认版更准，适合很小的字、古籍和模糊的扫描件，占用内存更多。",
            englishDescription: "The uncompressed original: more accurate than the default on tiny print, old books and blurry scans, but uses more memory.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "0.9B · bf16",
            tierLabelZH: "无损高精度",
            tierLabelEN: "Full Precision"
        ),
        ModelEntry(
            id: "mlx-community/PaddleOCR-VL-1.8-bf16",
            displayName: "PaddleOCR-VL-1.8 (bf16 新一代 MLX)",
            englishDisplayName: "PaddleOCR-VL-1.8 (bf16 Latest MLX)",
            role: .fineOCR,
            sizeDescription: "~1.9 GB",
            description: "PaddleOCR-VL 新一代原版，多语混排、公式和印章细节认得更全。",
            englishDescription: "The newer PaddleOCR-VL at full precision: catches more detail in mixed languages, formulas and seals.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "0.9B · bf16",
            tierLabelZH: "新版原精",
            tierLabelEN: "Latest v1.8"
        ),
        ModelEntry(
            id: "mlx-community/GLM-OCR-4bit",
            displayName: "GLM-OCR-4bit (轻量多语 OCR)",
            englishDisplayName: "GLM-OCR-4bit (Compact Multilingual OCR)",
            role: .fineOCR,
            sizeDescription: "~1.1 GB",
            description: "轻量的多语言文档识别，8–16 GB 内存的 Mac 也能流畅识别长截图和笔记。",
            englishDescription: "Light multilingual document recognition that runs smoothly on 8–16 GB Macs for long screenshots and notes.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "GLM · 4-bit",
            tierLabelZH: "轻量快速",
            tierLabelEN: "Compact"
        ),
        ModelEntry(
            id: "mlx-community/GLM-OCR-8bit",
            displayName: "GLM-OCR-8bit (高精量化多语 OCR)",
            englishDisplayName: "GLM-OCR-8bit (High Precision GLM-OCR)",
            role: .fineOCR,
            sizeDescription: "~1.5 GB",
            description: "GLM-OCR 的 8-bit 版，比 4-bit 版更准，小字识别接近原版，体积只有 1.5 GB。",
            englishDescription: "The 8-bit GLM-OCR: more accurate than 4-bit and close to the original on small text, at 1.5 GB.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "GLM · 8-bit",
            tierLabelZH: "8-bit 高精",
            tierLabelEN: "8-bit High"
        ),
        ModelEntry(
            id: "mlx-community/GLM-OCR-bf16",
            displayName: "GLM-OCR (bf16 多语言原版)",
            englishDisplayName: "GLM-OCR (bf16 Multilingual)",
            role: .fineOCR,
            sizeDescription: "~2.2 GB",
            description: "GLM-OCR 原版，适合多语混排的网页截图，排版保留得更好。",
            englishDescription: "The original GLM-OCR, for multilingual web screenshots where layout matters.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "GLM · bf16",
            tierLabelZH: "全精候选",
            tierLabelEN: "Full Precision"
        ),
        ModelEntry(
            id: "mlx-community/DeepSeek-OCR-4bit",
            displayName: "DeepSeek-OCR-4bit (轻量版)",
            englishDisplayName: "DeepSeek-OCR-4bit (Compact)",
            role: .fineOCR,
            sizeDescription: "~2.0 GB",
            description: "整页直接输出，16 GB 的 Mac 就能处理带公式的长英文文档。",
            englishDescription: "Reads a whole page in one go; a 16 GB Mac can handle long English documents with formulas.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3B · 4-bit",
            tierLabelZH: "进阶整页",
            tierLabelEN: "Compact VLM"
        ),
        ModelEntry(
            id: "mlx-community/DeepSeek-OCR-8bit",
            displayName: "DeepSeek-OCR-8bit (高精版)",
            englishDisplayName: "DeepSeek-OCR-8bit (High Precision)",
            role: .fineOCR,
            sizeDescription: "~3.6 GB",
            description: "DeepSeek-OCR 的 8-bit 版，整页 Markdown 输出更接近原版，内存占用适中。",
            englishDescription: "The 8-bit DeepSeek-OCR: whole-page Markdown closer to the original, with moderate memory use.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3B · 8-bit",
            tierLabelZH: "高精整页",
            tierLabelEN: "High Precision"
        ),
        ModelEntry(
            id: "mlx-community/DeepSeek-OCR-2-4bit",
            displayName: "DeepSeek-OCR-2-4bit (二代轻量整页)",
            englishDisplayName: "DeepSeek-OCR-2-4bit (2nd-Gen Compact)",
            role: .fineOCR,
            sizeDescription: "~2.1 GB",
            description: "DeepSeek-OCR 第二代的 4-bit 版，2.1 GB，整页理解版面，能还原 LaTeX 公式。",
            englishDescription: "Second-generation DeepSeek-OCR at 4-bit: 2.1 GB, understands whole-page layout and restores LaTeX formulas.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3.4B · 4-bit",
            tierLabelZH: "二代轻量",
            tierLabelEN: "Gen-2 4-bit"
        ),
        ModelEntry(
            id: "mlx-community/DeepSeek-OCR-2-8bit",
            displayName: "DeepSeek-OCR-2-8bit (二代高精整页)",
            englishDisplayName: "DeepSeek-OCR-2-8bit (2nd-Gen 8-bit)",
            role: .fineOCR,
            sizeDescription: "~3.8 GB",
            description: "DeepSeek-OCR 第二代的 8-bit 版，内存比原版省一半左右，复杂图表和论文更准。",
            englishDescription: "Second-generation DeepSeek-OCR at 8-bit: about half the memory of the original, more accurate on charts and papers.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "3.4B · 8-bit",
            tierLabelZH: "二代 8-bit",
            tierLabelEN: "Gen-2 8-bit"
        ),
        ModelEntry(
            id: "mlx-community/DeepSeek-OCR-2-bf16",
            displayName: "DeepSeek-OCR-2 (bf16 原版整页大模型)",
            englishDisplayName: "DeepSeek-OCR-2 (bf16 Full-Page VLM)",
            role: .fineOCR,
            sizeDescription: "~6.5 GB",
            description: "DeepSeek-OCR 第二代原版，不用先分版面，直接看懂复杂排版和公式，需要大内存。",
            englishDescription: "Second-generation DeepSeek-OCR at full precision: reads complex layouts and formulas without a layout step; needs a lot of memory.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "3.4B · bf16",
            tierLabelZH: "原版重型",
            tierLabelEN: "Full-Page Pro"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-VL-7B-Instruct-4bit",
            displayName: "Qwen2.5-VL-7B-4bit (全能视觉理解)",
            englishDisplayName: "Qwen2.5-VL-7B-Instruct-4bit",
            role: .fineOCR,
            sizeDescription: "~4.8 GB",
            description: "通用的看图模型，手写字、发票表单、多语截图都能认，也能理解内容。",
            englishDescription: "General image model that reads handwriting, invoices and forms, and multilingual screenshots, and understands what they say.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "7B · 4-bit",
            tierLabelZH: "中大型 VLM",
            tierLabelEN: "Mid-Tier VLM"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-VL-8B-Instruct-4bit",
            displayName: "Qwen3-VL-8B-4bit (新一代视觉主力)",
            englishDisplayName: "Qwen3-VL-8B-Instruct-4bit",
            role: .fineOCR,
            sizeDescription: "~5.5 GB",
            description: "Qwen3 一代的看图模型，小字、日文竖排、图表和公式比上一代认得更准。",
            englishDescription: "Qwen3-generation image model: more accurate than the last on small print, vertical Japanese, charts and formulas.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "8B · 4-bit",
            tierLabelZH: "新一代主力",
            tierLabelEN: "Next-Gen VLM"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-VL-7B-Instruct-8bit",
            displayName: "Qwen2.5-VL-7B-8bit (高精无损量化)",
            englishDisplayName: "Qwen2.5-VL-7B-Instruct-8bit",
            role: .fineOCR,
            sizeDescription: "~8.8 GB",
            description: "7B 看图模型的 8-bit 版，密集数字和符号错得更少，适合 24 GB 以上的 Mac。",
            englishDescription: "8-bit version of the 7B image model: fewer mistakes on dense numbers and symbols; for 24 GB+ Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "7B · 8-bit",
            tierLabelZH: "高精 8-bit",
            tierLabelEN: "8-bit Precision"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-VL-30B-A3B-Instruct-4bit",
            displayName: "Qwen3-VL-30B-A3B-4bit (MoE 旗舰)",
            englishDisplayName: "Qwen3-VL-30B-A3B-4bit (MoE Flagship)",
            role: .fineOCR,
            sizeDescription: "~17 GB",
            description: "30B 的混合专家模型，每次只用 3B，在 Pro / Max 芯片上又大又快。",
            englishDescription: "30B mixture-of-experts model that uses only 3B at a time: large yet fast on Pro and Max chips.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "30B-A3B · MoE",
            tierLabelZH: "Pro/Max 旗舰",
            tierLabelEN: "MoE Flagship"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-VL-32B-Instruct-4bit",
            displayName: "Qwen2.5-VL-32B-4bit (工作站重器)",
            englishDisplayName: "Qwen2.5-VL-32B-Instruct-4bit",
            role: .fineOCR,
            sizeDescription: "~19 GB",
            description: "32B 看图模型，适合 48–64 GB 内存的 Mac 识别多栏文献和手写古籍。",
            englishDescription: "32B image model for 48–64 GB Macs: multi-column papers and handwritten old texts.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "工作站 32B",
            tierLabelEN: "Workstation 32B"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-VL-32B-Instruct-4bit",
            displayName: "Qwen3-VL-32B-4bit (新一代 32B 旗舰)",
            englishDisplayName: "Qwen3-VL-32B-Instruct-4bit",
            role: .fineOCR,
            sizeDescription: "~20 GB",
            description: "Qwen3 一代的 32B 看图模型，密集表格、极小的字、手写拟声字和工程图纸都认得好。",
            englishDescription: "Qwen3-generation 32B image model: good on dense tables, tiny print, hand-drawn sound effects and engineering drawings.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "工作站旗舰",
            tierLabelEN: "Dense Flagship"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-VL-72B-Instruct-4bit",
            displayName: "Qwen2.5-VL-72B-4bit (Ultra 128GB 终极版)",
            englishDisplayName: "Qwen2.5-VL-72B-Instruct-4bit (Ultra 72B)",
            role: .fineOCR,
            sizeDescription: "~42 GB",
            description: "72B 看图模型，需要 64 GB 以上内存，本机能做到的识别和理解上限。",
            englishDescription: "72B image model for 64 GB+ Macs: the most this machine can do for recognition and understanding.",
            minimumMemoryGB: 64,
            recommendedMinMemoryGB: 96,
            parameterLabel: "72B · 4-bit",
            tierLabelZH: "Ultra 终极",
            tierLabelEN: "Ultra 72B"
        ),

        // MARK: Local Translation Models (MLX) — Hy-MT2, HY-MT1.5, Qwen3, TranslateGemma, Gemma-3
        ModelEntry(
            id: "mlx-community/Hy-MT2-1.8B-4bit",
            displayName: "Hy-MT2-1.8B-4bit (最新二代推荐翻译)",
            englishDisplayName: "Hy-MT2-1.8B-4bit (Latest Gen-2 Recommended)",
            role: .translateLocal,
            sizeDescription: "~1.0 GB",
            description: "默认的本机翻译模型（腾讯混元 2.0）：上下文更连贯，俚语和 Markdown、字幕格式保得更好。",
            englishDescription: "Default on-device translator (Tencent Hunyuan 2.0): more coherent across sentences, keeps slang and Markdown or subtitle formatting.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "1.8B · 4-bit",
            tierLabelZH: "二代首选",
            tierLabelEN: "Gen-2 Default"
        ),
        ModelEntry(
            id: "mlx-community/Hy-MT2-1.8B-8bit",
            displayName: "Hy-MT2-1.8B-8bit (二代轻量高精)",
            englishDisplayName: "Hy-MT2-1.8B-8bit (Gen-2 High Precision)",
            role: .translateLocal,
            sizeDescription: "~1.9 GB",
            description: "混元 2.0 的 8-bit 版，专业词和小语种比 4-bit 版译得更准。",
            englishDescription: "8-bit Hunyuan 2.0: more accurate than 4-bit on technical terms and less common languages.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "1.8B · 8-bit",
            tierLabelZH: "二代 8-bit",
            tierLabelEN: "Gen-2 8-bit"
        ),
        ModelEntry(
            id: "mlx-community/HY-MT1.5-1.8B-4bit",
            displayName: "HY-MT1.5-1.8B-4bit (经典轻量翻译)",
            englishDisplayName: "HY-MT1.5-1.8B-4bit (Classic Specialist)",
            role: .translateLocal,
            sizeDescription: "~1.1 GB",
            description: "混元 1.5 轻量翻译模型，各代 Apple 芯片都能流畅运行，可以通过更新换成 2.0。",
            englishDescription: "Hunyuan 1.5 light translator that runs smoothly on every Apple chip; an update moves it to 2.0.",
            isRecommendedDefault: false,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "1.8B · 4-bit",
            tierLabelZH: "经典轻量",
            tierLabelEN: "Classic Fast"
        ),
        ModelEntry(
            id: "mlx-community/HY-MT1.5-1.8B-8bit",
            displayName: "HY-MT1.5-1.8B-8bit (轻量高精版)",
            englishDisplayName: "HY-MT1.5-1.8B-8bit (High Precision)",
            role: .translateLocal,
            sizeDescription: "~2.0 GB",
            description: "混元 1.5 的 8-bit 版，和旧流程兼容。",
            englishDescription: "8-bit Hunyuan 1.5, compatible with older workflows.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "1.8B · 8-bit",
            tierLabelZH: "轻量高精",
            tierLabelEN: "8-bit Fast"
        ),
        ModelEntry(
            id: "mlx-community/Hy-MT2-7B-4bit",
            displayName: "Hy-MT2-7B-4bit (二代旗舰专项翻译)",
            englishDisplayName: "Hy-MT2-7B-4bit (Gen-2 Flagship 7B)",
            role: .translateLocal,
            sizeDescription: "~4.2 GB",
            description: "混元 2.0 的 7B 版，论文 PDF、技术文档和长字幕比 1.8B 译得更好。",
            englishDescription: "Hunyuan 2.0 at 7B: better than 1.8B on paper PDFs, technical documents and long subtitles.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "7B · 4-bit",
            tierLabelZH: "二代 7B",
            tierLabelEN: "Gen-2 7B"
        ),
        ModelEntry(
            id: "mlx-community/Hy-MT2-7B-8bit",
            displayName: "Hy-MT2-7B-8bit (二代无损量化顶配)",
            englishDisplayName: "Hy-MT2-7B-8bit (Gen-2 Near-Lossless)",
            role: .translateLocal,
            sizeDescription: "~7.8 GB",
            description: "混元 2.0 7B 的 8-bit 版，适合 24 GB 以上的 Mac 做要求高的专业翻译。",
            englishDescription: "8-bit Hunyuan 2.0 7B for demanding professional translation on 24 GB+ Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "7B · 8-bit",
            tierLabelZH: "二代顶配",
            tierLabelEN: "Gen-2 8-bit"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-1.7B-4bit",
            displayName: "Qwen3-1.7B-4bit （快速字幕校对和轻量翻译）",
            englishDisplayName: "Qwen3-1.7B-4bit (Fast Proofread & Compact LLM)",
            role: .translateLocal,
            sizeDescription: "~1.1 GB",
            description: "很小的通用模型，8 GB 内存也能跑，适合校对字幕里的同音错字和人名，也能做简单翻译。",
            englishDescription: "Very small general model that runs on 8 GB: fixes homophone and name mistakes in subtitles, and does simple translation.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "1.7B · 4-bit",
            tierLabelZH: "快速校对小模型",
            tierLabelEN: "Fast Proofread"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-3B-Instruct-4bit",
            displayName: "Qwen2.5-3B-4bit (稳健字幕精校 & 译)",
            englishDisplayName: "Qwen2.5-3B-Instruct-4bit (Proofread & MT)",
            role: .translateLocal,
            sizeDescription: "~1.9 GB",
            description: "3B 通用模型，严格按格式和编号输出，适合 8–16 GB 的 Mac 校对字幕术语和中英日互译。",
            englishDescription: "3B general model that keeps formats and numbering exactly; for proofreading subtitle terms and Chinese–English–Japanese translation on 8–16 GB Macs.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "3B · 4-bit",
            tierLabelZH: "精校/翻译 3B",
            tierLabelEN: "Proofread 3B"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-4B-4bit",
            displayName: "Qwen3-4B-4bit (字幕精校 & 轻量精翻)",
            englishDisplayName: "Qwen3-4B-4bit (Proofread & Compact LLM MT)",
            role: .translateLocal,
            sizeDescription: "~2.4 GB",
            description: "4B 通用模型，8 GB 的 Mac 也能用来校对字幕术语、翻漫画对白和多语互译。",
            englishDescription: "4B general model; even on 8 GB it can proofread subtitle terms, translate comic dialogue and translate between languages.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "4B · 4-bit",
            tierLabelZH: "轻量全能/精校",
            tierLabelEN: "Compact LLM"
        ),
        ModelEntry(
            id: "mlx-community/translategemma-4b-it-4bit",
            displayName: "TranslateGemma-4B-4bit (55 语种)",
            englishDisplayName: "TranslateGemma-4B-4bit (55 Languages)",
            role: .translateLocal,
            sizeDescription: "~2.5 GB",
            description: "Google 的翻译专用模型，支持 55 种语言，小语种覆盖广。",
            englishDescription: "Google's translation model for 55 languages, with wide coverage of less common ones.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16,
            parameterLabel: "4B · 55 Langs",
            tierLabelZH: "55 语专项",
            tierLabelEN: "55-Lang MT"
        ),
        ModelEntry(
            id: "mlx-community/HY-MT1.5-7B-4bit",
            displayName: "HY-MT1.5-7B-4bit (旗舰高精翻译)",
            englishDisplayName: "HY-MT1.5-7B-4bit (Flagship Specialist MT)",
            role: .translateLocal,
            sizeDescription: "~4.2 GB",
            description: "混元 1.5 的 7B 翻译模型，适合长篇论文 PDF、培训视频和商务文本。",
            englishDescription: "Hunyuan 1.5 7B translator for long paper PDFs, training videos and business text.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "7B · 4-bit",
            tierLabelZH: "专项精翻",
            tierLabelEN: "Specialist 7B"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-8B-4bit",
            displayName: "Qwen3-8B-4bit (漫画/多语精翻)",
            englishDisplayName: "Qwen3-8B-4bit (Manga & Multilingual LLM)",
            role: .translateLocal,
            sizeDescription: "~4.5 GB",
            description: "8B 多语模型，日漫俚语、语气词和文化梗翻得自然，前后文连贯。",
            englishDescription: "8B multilingual model: natural with manga slang, interjections and cultural references, consistent across pages.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16,
            parameterLabel: "8B · 4-bit",
            tierLabelZH: "漫画人设",
            tierLabelEN: "Manga Tone"
        ),
        ModelEntry(
            id: "mlx-community/HY-MT1.5-7B-8bit",
            displayName: "HY-MT1.5-7B-8bit (无损量化专项)",
            englishDisplayName: "HY-MT1.5-7B-8bit (Near-Lossless MT)",
            role: .translateLocal,
            sizeDescription: "~7.8 GB",
            description: "混元 1.5 7B 的 8-bit 版，适合 24 GB 以上的 Mac 翻译大型专业文献。",
            englishDescription: "8-bit Hunyuan 1.5 7B for large professional documents on 24 GB+ Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "7B · 8-bit",
            tierLabelZH: "专项 8-bit",
            tierLabelEN: "8-bit MT"
        ),
        ModelEntry(
            id: "mlx-community/translategemma-12b-it-4bit",
            displayName: "TranslateGemma-12B-4bit (高阶多语)",
            englishDisplayName: "TranslateGemma-12B-4bit (Pro Multilingual)",
            role: .translateLocal,
            sizeDescription: "~7.0 GB",
            description: "Google 12B 翻译专用模型，日韩和欧亚语言的长句比 4B 版通顺。",
            englishDescription: "Google's 12B translation model: smoother long sentences than 4B in Japanese, Korean and other Eurasian languages.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "12B · 4-bit",
            tierLabelZH: "12B 专项",
            tierLabelEN: "12B Specialist"
        ),
        ModelEntry(
            id: "mlx-community/gemma-3-12b-it-4bit",
            displayName: "Gemma-3-12B-4bit (140 语种文风润色)",
            englishDisplayName: "Gemma-3-12B-Instruct-4bit",
            role: .translateLocal,
            sizeDescription: "~7.2 GB",
            description: "Google Gemma 3 12B 通用模型，擅长英文和欧洲语言的润色，以及口语化的字幕翻译。",
            englishDescription: "Google Gemma 3 12B general model: good at polishing English and European languages and at conversational subtitles.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "12B · 4-bit",
            tierLabelZH: "多语润色",
            tierLabelEN: "Pro Fluency"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-14B-4bit",
            displayName: "Qwen3-14B-4bit (中英日主力旗舰)",
            englishDisplayName: "Qwen3-14B-4bit (CJK Flagship LLM)",
            role: .translateLocal,
            sizeDescription: "~8.5 GB",
            description: "14B 中英日翻译模型，24–36 GB 的 Mac 上长句语序、专有名词和人物口吻都更稳。",
            englishDescription: "14B Chinese–English–Japanese model: steadier word order, names and character voice on 24–36 GB Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "14B · 4-bit",
            tierLabelZH: "24G 黄金档",
            tierLabelEN: "14B Sweet Spot"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-14B-Instruct-4bit",
            displayName: "Qwen2.5-14B-4bit (经典稳定版)",
            englishDisplayName: "Qwen2.5-14B-Instruct-4bit",
            role: .translateLocal,
            sizeDescription: "~8.5 GB",
            description: "14B 通用模型，输出格式很稳，适合批量翻译带 Markdown 和 LaTeX 的技术文档。",
            englishDescription: "14B general model with very steady output format, for batch-translating technical documents with Markdown and LaTeX.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24,
            parameterLabel: "14B · 4-bit",
            tierLabelZH: "工程文档",
            tierLabelEN: "Structured 14B"
        ),
        ModelEntry(
            id: "mlx-community/translategemma-27b-it-4bit",
            displayName: "TranslateGemma-27B-4bit (专业专项顶配)",
            englishDisplayName: "TranslateGemma-27B-4bit (Flagship Specialist)",
            role: .translateLocal,
            sizeDescription: "~15.5 GB",
            description: "Google 27B 翻译专用模型，需要 32 GB 以上内存，55 种语言都能译得很好。",
            englishDescription: "Google's 27B translation model for 32 GB+ Macs, strong across 55 languages.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "27B · 4-bit",
            tierLabelZH: "32G+ 专项王",
            tierLabelEN: "27B Specialist"
        ),
        ModelEntry(
            id: "mlx-community/gemma-3-27b-it-4bit",
            displayName: "Gemma-3-27B-4bit (文学与字幕顶配)",
            englishDisplayName: "Gemma-3-27B-Instruct-4bit",
            role: .translateLocal,
            sizeDescription: "~15.8 GB",
            description: "Google Gemma 3 27B 通用模型，长对话字幕和文学、漫画译文读起来更自然。",
            englishDescription: "Google Gemma 3 27B general model: more natural long-dialogue subtitles and literary or comic translations.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "27B · 4-bit",
            tierLabelZH: "文学级 27B",
            tierLabelEN: "Literary 27B"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-30B-A3B-4bit",
            displayName: "Qwen3-30B-A3B-4bit （MoE，大而快）",
            englishDisplayName: "Qwen3-30B-A3B-4bit (MoE High-Speed)",
            role: .translateLocal,
            sizeDescription: "~17 GB",
            description: "30B 的混合专家模型，每次只用 3B，大内存 Mac 上又快又能保持整本漫画用词一致。",
            englishDescription: "30B mixture-of-experts model that uses only 3B at a time: fast on large-memory Macs and consistent across a whole comic.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 36,
            parameterLabel: "30B-A3B · MoE",
            tierLabelZH: "MoE 高速大杯",
            tierLabelEN: "MoE Flagship"
        ),
        ModelEntry(
            id: "mlx-community/Qwen3-32B-4bit",
            displayName: "Qwen3-32B-4bit (工作站日漫/学术王牌)",
            englishDisplayName: "Qwen3-32B-4bit (Workstation Flagship)",
            role: .translateLocal,
            sizeDescription: "~18.5 GB",
            description: "32B 通用模型，适合 Max 芯片，双关语、古文典故和跨学科术语处理得好。",
            englishDescription: "32B general model for Max chips: handles puns, classical allusions and cross-discipline terms well.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "工作站 32B",
            tierLabelEN: "Dense 32B"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-32B-Instruct-4bit",
            displayName: "Qwen2.5-32B-4bit (高稳定 32B)",
            englishDisplayName: "Qwen2.5-32B-Instruct-4bit",
            role: .translateLocal,
            sizeDescription: "~18.5 GB",
            description: "32B 通用模型，不输出多余的思考过程，适合 48 GB 以上的 Mac 批量翻译长 PDF 和字幕。",
            englishDescription: "32B general model that outputs no extra reasoning, for batch-translating long PDFs and subtitles on 48 GB+ Macs.",
            minimumMemoryGB: 32,
            recommendedMinMemoryGB: 48,
            parameterLabel: "32B · 4-bit",
            tierLabelZH: "批处理 32B",
            tierLabelEN: "Batch 32B"
        ),
        ModelEntry(
            id: "mlx-community/Qwen2.5-72B-Instruct-4bit",
            displayName: "Qwen2.5-72B-4bit (Ultra 128GB 终极精翻)",
            englishDisplayName: "Qwen2.5-72B-Instruct-4bit (Ultra 72B)",
            role: .translateLocal,
            sizeDescription: "~41 GB",
            description: "72B 通用模型，需要 64 GB 以上内存，离线翻译质量接近云端服务。",
            englishDescription: "72B general model for 64 GB+ Macs, with offline translation close to cloud services.",
            minimumMemoryGB: 64,
            recommendedMinMemoryGB: 96,
            parameterLabel: "72B · 4-bit",
            tierLabelZH: "Ultra 终极",
            tierLabelEN: "Ultra 72B"
        ),

        // MARK: Text regions and inpainting (comics)
        ModelEntry(
            id: "ogkalu/comic-text-and-bubble-detector",
            displayName: "漫画气泡与文字检测",
            englishDisplayName: "Comic Text & Bubble Detector",
            role: .textRegions,
            sizeDescription: "~44 MB",
            description: "找出漫画页里的对话气泡、气泡里的文字和画面上的拟声字，分开处理。",
            englishDescription: "Finds speech bubbles, the text inside them and sound effects on the artwork, so each is handled its own way.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "RT-DETR",
            tierLabelZH: "气泡分割",
            tierLabelEN: "Bubble Seg",
            allowPatterns: ["detector_int8.onnx", "config.json", "preprocessor_config.json"]
        ),
        ModelEntry(
            id: "Kiuyha/Manga-Bubble-YOLO",
            displayName: "漫画文字框检测 YOLO26",
            englishDisplayName: "Manga Text Detector (YOLO26)",
            role: .textRegions,
            sizeDescription: "~20 MB",
            description: "体积小，只找文字框，不区分气泡和拟声字。用 Ultralytics 训练，按 AGPL 使用。",
            englishDescription: "Small; finds text boxes only, without telling bubbles from sound effects. Trained with Ultralytics, used under AGPL.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "YOLO26s",
            tierLabelZH: "轻量",
            tierLabelEN: "Light",
            allowPatterns: ["onnx/yolo26s.onnx"],
            licenseNotice: "AGPL"
        ),
        ModelEntry(
            id: "mayocream/comic-text-detector-onnx",
            displayName: "comic-text-detector",
            role: .textRegions,
            sizeDescription: "~95 MB",
            description: "老牌漫画文字检测模型，按文字块找区域。原项目代码是 GPL-3.0，权重的许可证说法不一致。",
            englishDescription: "Long-standing manga text detector that finds text blocks. The original code is GPL-3.0; the weights' license is unclear.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "YOLOv5",
            tierLabelZH: "文字块",
            tierLabelEN: "Text blocks",
            allowPatterns: ["comic-text-detector.onnx"],
            licenseNotice: "许可证待确认"
        ),
        ModelEntry(
            id: "mlboydaisuke/LaMa-CoreML",
            displayName: "LaMa 擦字补画",
            englishDisplayName: "LaMa Inpainting",
            role: .inpaint,
            sizeDescription: "~216 MB",
            description: "擦掉气泡外和网点背景上的原文，按周围的画面把空白补上，几乎看不出痕迹。",
            englishDescription: "Erases text on screentone and artwork and fills the gap from the surrounding picture, leaving almost no trace.",
            isRecommendedDefault: true,
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "Big-LaMa",
            tierLabelZH: "无痕擦除",
            tierLabelEN: "LaMa Inpaint",
            allowPatterns: ["LaMa.mlpackage/*"]
        ),
        ModelEntry(
            id: "mayocream/lama-manga-onnx",
            displayName: "LaMa 漫画版",
            englishDisplayName: "LaMa Manga",
            role: .inpaint,
            runtime: .onnx,
            sizeDescription: "~208 MB",
            description: "用 30 万张漫画和动画图继续训练过的 LaMa，适合线稿和网点多的页面；比标准版慢约 3 倍。",
            englishDescription: "LaMa further trained on 300k manga and anime images, for pages heavy with line art and screentone; about 3× slower than the standard one.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            parameterLabel: "LaMa · manga",
            tierLabelZH: "漫画专用",
            tierLabelEN: "Manga tuned",
            allowPatterns: ["lama-manga.onnx"]
        ),
    ]

    public static let whisperItems: [ModelEntry] = [
        ModelEntry.whisper(
            id: "ggml-large-v3-turbo-q5_0.bin",
            displayName: "Whisper large-v3-turbo-q5_0 (主力推荐)",
            englishDisplayName: "Whisper large-v3-turbo-q5_0 (Recommended)",
            encoderZipName: "ggml-large-v3-turbo-encoder.mlmodelc.zip",
            sizeDescription: "~547 MB",
            description: "默认的转写模型：速度快，多种语言都准，附带让 Apple 芯片转写更快的加速文件。",
            englishDescription: "Default transcription model: fast and accurate in many languages, with an accelerator file that speeds it up on Apple chips.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8,
            isRecommendedDefault: true
        ),
        ModelEntry.whisper(
            id: "ggml-large-v3-turbo-q8_0.bin",
            displayName: "Whisper large-v3-turbo-q8_0 (高精量化)",
            englishDisplayName: "Whisper large-v3-turbo-q8_0 (High Precision)",
            encoderZipName: "ggml-large-v3-turbo-encoder.mlmodelc.zip",
            sizeDescription: "~874 MB",
            description: "Turbo 的 8-bit 版，学术讲座和多语混杂的专有名词认得更稳。",
            englishDescription: "8-bit Turbo: steadier on academic lectures and mixed-language names.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16
        ),
        ModelEntry.whisper(
            id: "ggml-large-v3-turbo.bin",
            displayName: "Whisper large-v3-turbo (fp16 全精原版)",
            englishDisplayName: "Whisper large-v3-turbo (Full fp16)",
            encoderZipName: "ggml-large-v3-turbo-encoder.mlmodelc.zip",
            sizeDescription: "~1.6 GB",
            description: "没有压缩过的 Turbo 原版，16 GB 以上的 Mac 想要最准的字幕时用它。",
            englishDescription: "Uncompressed Turbo, for the most accurate subtitles on 16 GB+ Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24
        ),
        ModelEntry.whisper(
            id: "ggml-large-v3-q5_0.bin",
            displayName: "Whisper large-v3-q5_0 (完整大模型量化)",
            englishDisplayName: "Whisper large-v3-q5_0 (Full Architecture)",
            encoderZipName: "ggml-large-v3-encoder.mlmodelc.zip",
            sizeDescription: "~1.1 GB",
            description: "完整的 Large-V3，压缩过：噪音大、背景音乐、口音重的音频更扛得住。",
            englishDescription: "Full Large-V3, compressed: copes better with noise, background music and heavy accents.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 16
        ),
        ModelEntry.whisper(
            id: "ggml-large-v3.bin",
            displayName: "Whisper large-v3 (fp16 终极完全体)",
            englishDisplayName: "Whisper large-v3 (Ultimate Full fp16)",
            encoderZipName: "ggml-large-v3-encoder.mlmodelc.zip",
            sizeDescription: "~3.1 GB",
            description: "精度最高的 Large-V3 原版，适合大内存 Mac 处理难听清的日文和英文学术语音。",
            englishDescription: "The most accurate Large-V3, uncompressed, for hard-to-hear Japanese and English academic audio on large-memory Macs.",
            minimumMemoryGB: 16,
            recommendedMinMemoryGB: 24
        ),
        ModelEntry.whisper(
            id: "ggml-medium-q5_0.bin",
            displayName: "Whisper medium-q5_0 (均衡轻量)",
            englishDisplayName: "Whisper medium-q5_0 (Compact)",
            encoderZipName: "ggml-medium-encoder.mlmodelc.zip",
            sizeDescription: "~539 MB",
            description: "Medium 压缩版，8 GB 的 Mac 也能做多语听写。",
            englishDescription: "Compressed Medium for multilingual dictation on 8 GB Macs.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8
        ),
        ModelEntry.whisper(
            id: "ggml-medium.bin",
            displayName: "Whisper medium (fp16 原版)",
            englishDisplayName: "Whisper medium (Full fp16)",
            encoderZipName: "ggml-medium-encoder.mlmodelc.zip",
            sizeDescription: "~1.5 GB",
            description: "Medium 原版，比 Large-V3 快，标点比较稳。",
            englishDescription: "Uncompressed Medium: faster than Large-V3, with steady punctuation.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 16
        ),
        ModelEntry.whisper(
            id: "ggml-small-q5_1.bin",
            displayName: "Whisper small-q5_1 (超快轻量)",
            englishDisplayName: "Whisper small-q5_1 (Fast Lightweight)",
            encoderZipName: "ggml-small-encoder.mlmodelc.zip",
            sizeDescription: "~190 MB",
            description: "只有 190 MB，适合清楚的会议录音和英语课程，很快出字幕。",
            englishDescription: "Only 190 MB: quick subtitles for clear meeting recordings and English lectures.",
            minimumMemoryGB: 4,
            recommendedMinMemoryGB: 8
        ),
        ModelEntry.whisper(
            id: "ggml-small.bin",
            displayName: "Whisper small (fp16 原版)",
            englishDisplayName: "Whisper small (Full fp16)",
            encoderZipName: "ggml-small-encoder.mlmodelc.zip",
            sizeDescription: "~488 MB",
            description: "Small 原版，体积小，清楚的中英文人声断句准。",
            englishDescription: "Uncompressed Small: small, with good sentence breaks on clear Chinese and English speech.",
            minimumMemoryGB: 8,
            recommendedMinMemoryGB: 8
        ),
        ModelEntry.whisper(
            id: "ggml-base-q5_1.bin",
            displayName: "Whisper base-q5_1 （快速草稿）",
            englishDisplayName: "Whisper base-q5_1 (Ultra-Fast Draft)",
            encoderZipName: "ggml-base-encoder.mlmodelc.zip",
            sizeDescription: "~60 MB",
            description: "60 MB，几个小时的录屏也能很快出一份粗略的时间轴草稿。",
            englishDescription: "60 MB: a rough timeline draft quickly, even for hours-long recordings.",
            minimumMemoryGB: 4,
            recommendedMinMemoryGB: 8
        ),
        ModelEntry.whisper(
            id: "ggml-tiny-q5_1.bin",
            displayName: "Whisper tiny-q5_1 (极微测试版)",
            englishDisplayName: "Whisper tiny-q5_1 (Tiny Test)",
            encoderZipName: "ggml-tiny-encoder.mlmodelc.zip",
            sizeDescription: "~32 MB",
            description: "只有 32 MB，用来试流程，或者很快转写清楚的英文语音。",
            englishDescription: "Only 32 MB: for trying the workflow, or quick drafts of clear English speech.",
            minimumMemoryGB: 4,
            recommendedMinMemoryGB: 8
        ),
    ]

    /// Silero voice activity models for whisper.cpp (`--vad`): only the parts with speech are transcribed.
    public static let voiceActivityItems: [ModelEntry] = [
        ModelEntry(
            id: "ggml-silero-v6.2.0.bin",
            displayName: "Silero VAD v6.2.0",
            role: .voiceActivity,
            runtime: .whisperCpp,
            source: .hfFile(repo: vadRepo, file: "ggml-silero-v6.2.0.bin", companionZip: nil),
            sizeDescription: "~0.9 MB",
            description: "只把有人说话的片段送去转写：静音和音乐多的视频更快，空白处不会冒出字幕。",
            englishDescription: "Sends only the stretches with speech to transcription: faster on silence or music, no phantom subtitles.",
            isRecommendedDefault: true,
            recommendedMinMemoryGB: 4,
            parameterLabel: "VAD"
        ),
        ModelEntry(
            id: "ggml-silero-v5.1.2.bin",
            displayName: "Silero VAD v5.1.2",
            role: .voiceActivity,
            runtime: .whisperCpp,
            source: .hfFile(repo: vadRepo, file: "ggml-silero-v5.1.2.bin", companionZip: nil),
            sizeDescription: "~0.9 MB",
            description: "上一代 Silero 模型，新版切分有问题时可以换回它。",
            englishDescription: "The previous Silero model, for when the newer one splits speech badly.",
            recommendedMinMemoryGB: 4,
            parameterLabel: "VAD"
        ),
    ]

    /// pyannote Community-1 (CC-BY-4.0) converted to Core ML by FluidInference; the app must show this attribution.
    public static let speakerDiarizationRepo = "FluidInference/speaker-diarization-coreml"
    public static let speakerModelAttribution = "pyannote/speaker-diarization-community-1 © pyannoteAI, CC-BY-4.0; Core ML conversion by FluidInference"

    public static let speakerItems: [ModelEntry] = [
        ModelEntry(
            id: speakerDiarizationRepo,
            displayName: "pyannote Community-1 说话人区分",
            englishDisplayName: "pyannote Community-1 Speakers",
            role: .speakers,
            runtime: .coreML,
            sizeDescription: "~22 MB",
            description: "听出录音里有几个人、每句话是谁说的，给字幕标上「说话人 1」「说话人 2」。不用先告诉它人数。",
            englishDescription: "Hears how many people are in a recording and who said each line, and labels subtitles Speaker 1, Speaker 2. No need to give the number of people.",
            isRecommendedDefault: true,
            recommendedMinMemoryGB: 8,
            parameterLabel: "Community-1",
            tierLabelZH: "会议",
            tierLabelEN: "Meetings",
            allowPatterns: [
                "Segmentation.mlmodelc/*", "FBank.mlmodelc/*", "Embedding.mlmodelc/*", "PldaRho.mlmodelc/*",
                "plda-parameters.json", "config.json", "LICENSE", "NOTICE.md",
            ],
            attribution: speakerModelAttribution
        ),
    ]

    /// Every curated downloadable entry, all roles.
    public static var downloadableEntries: [ModelEntry] {
        recommendedItems + whisperItems + voiceActivityItems + speakerItems
    }

    public static func entries(for role: ModelRole) -> [ModelEntry] {
        downloadableEntries.filter { $0.role == role }
    }

    public static func entry(id: String) -> ModelEntry? {
        let low = id.lowercased()
        return (systemEntries + downloadableEntries).first { $0.id.lowercased() == low }
    }

    /// The model a role uses before the user picks one.
    public static func defaultModelID(for role: ModelRole) -> String {
        switch role {
        case .fineOCR: AppSettings.defaultVLMModel
        case .layout: AppSettings.defaultLayoutModel
        case .translateLocal: AppSettings.defaultTranslationModel
        case .transcribe: AppSettings.defaultWhisperModel
        case .textRegions, .voiceActivity, .speakers, .inpaint:
            entries(for: role).first(where: \.isRecommendedDefault)?.id ?? ""
        }
    }

    public static func compatibility(for item: ModelEntry, hardware: HardwareProfile) -> ModelCompatibilityStatus {
        let mem = max(4, hardware.memoryGB)
        if mem < item.minimumMemoryGB {
            return .insufficientMemory(requiredGB: item.minimumMemoryGB, currentGB: mem)
        }
        if item.isRecommendedDefault {
            return .recommended
        }
        if item.licenseNotice != nil {
            return .compatible
        }
        if item.runtime == .whisperCpp {
            return mem >= 24 && item.recommendedMinMemoryGB >= 24 ? .recommended : .compatible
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

    public static func sortedItems(for role: ModelRole, hardware: HardwareProfile) -> [ModelEntry] {
        entries(for: role).enumerated().sorted { lhs, rhs in
            let lCompat = compatibility(for: lhs.element, hardware: hardware)
            let rCompat = compatibility(for: rhs.element, hardware: hardware)
            if lCompat.sortRank != rCompat.sortRank {
                return lCompat.sortRank < rCompat.sortRank
            }
            if lCompat == .recommended {
                if lhs.element.isRecommendedDefault != rhs.element.isRecommendedDefault {
                    return lhs.element.isRecommendedDefault
                }
                if lhs.element.recommendedMinMemoryGB != rhs.element.recommendedMinMemoryGB {
                    return lhs.element.recommendedMinMemoryGB > rhs.element.recommendedMinMemoryGB
                }
            }
            if lhs.element.minimumMemoryGB != rhs.element.minimumMemoryGB {
                return lhs.element.minimumMemoryGB < rhs.element.minimumMemoryGB
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    public static func whisperRecommendedDescription(lang: AppLanguage) -> String {
        L10n.t(
            "Whisper 转写模型和加速文件，并自动装好转写和音频处理工具，用来给视频生成字幕。",
            "Whisper with its accelerator file, plus the transcription and audio tools set up for you, to make subtitles from video.",
            lang
        )
    }

    public static let defaultBundleRepoIDs: [String] = [
        "mlx-community/PaddleOCR-VL-1.6-5bit",
        "HashNuke/pp-doclayout-v3-mlx",
    ]

    /// Guesses the role of a repository from its name, among the roles that accept `runtime`.
    public static func inferRole(fromRepoID rawID: String, runtime: ModelRuntime? = nil) -> ModelRole? {
        let low = rawID.lowercased()
        let guess: ModelRole = {
            if low.contains("silero") || low.contains("-vad") || low.contains("_vad") { return .voiceActivity }
            if low.contains("whisper") || (low.hasPrefix("ggml-") && low.hasSuffix(".bin")) { return .transcribe }
            if low.contains("diariz") || low.contains("speaker") || low.contains("pyannote") { return .speakers }
            if low.contains("lama") || low.contains("inpaint") || low.contains("migan") || low.contains("mi-gan") { return .inpaint }
            if low.contains("comic-text") || low.contains("bubble") || low.contains("text-region") || low.contains("text-detect") || low.contains("textdet") { return .textRegions }
            if low.contains("doclayout") || low.contains("layout") { return .layout }
            if low.contains("-vl") || low.contains("_vl") || low.contains("ocr") || low.contains("vlm") { return .fineOCR }
            return .translateLocal
        }()
        guard let runtime else { return guess }
        if guess.runtimes.contains(runtime) { return guess }
        // The name and the format disagree: take the first role this format can fill.
        switch runtime {
        case .onnx: return .textRegions
        case .coreML: return .inpaint
        case .whisperCpp: return .transcribe
        case .mlx: return guess.runtimes.contains(.mlx) ? guess : .translateLocal
        case .system: return nil
        }
    }

    /// Builds an entry for a repository or installed model that is not in the curated catalog.
    public static func inferEntry(
        fromRepoID rawID: String,
        downloads: Int? = nil,
        sizeMB: Int? = nil,
        role preferredRole: ModelRole? = nil,
        runtime: ModelRuntime? = nil,
        isLiveDiscovered: Bool = false,
        isLocalCustomOnly: Bool = false
    ) -> ModelEntry {
        let low = rawID.lowercased()
        let leaf = rawID.hasPrefix("/")
            ? URL(fileURLWithPath: rawID).lastPathComponent
            : (rawID.split(separator: "/").last.map(String.init) ?? rawID)

        let role = preferredRole ?? inferRole(fromRepoID: rawID, runtime: runtime) ?? .translateLocal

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
            let b = paramB ?? (role == .layout ? 0.15 : 2.0)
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
            : "HuggingFace 在线发现模型，可以下载、启用，并检查内存是否够用。"
        let descEN = isLocalCustomOnly
            ? "Locally installed model discovered on disk — ready to activate, reveal, or uninstall."
            : "Live-discovered HuggingFace model with hardware memory check and one-click install."

        let source: ModelSource = {
            if role.storesInSpeechFolder && !rawID.hasPrefix("/") && !rawID.contains("/") {
                return .hfFile(repo: role == .voiceActivity ? vadRepo : whisperRepo, file: rawID, companionZip: nil)
            }
            return .hfRepo
        }()

        return ModelEntry(
            id: rawID,
            displayName: leaf,
            englishDisplayName: leaf,
            role: role,
            runtime: runtime ?? role.defaultRuntime,
            source: source,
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

    /// The downloadable models of one role: curated, installed on disk, offered as upgrades and found online,
    /// filtered and sorted for this Mac. System models are not included (the page shows them first).
    public static func mergedAndSortedItems(
        for role: ModelRole,
        hardware: HardwareProfile,
        installedModels: InstalledModels,
        liveItems: [ModelEntry],
        upgrades: [ModelUpgradeSuggestion],
        criteria: ModelFilterCriteria
    ) -> [ModelEntry] {
        var byLowerID: [String: ModelEntry] = [:]
        var orderedKeys: [String] = []

        func upsert(_ item: ModelEntry) {
            let key = item.id.lowercased()
            if let existing = byLowerID[key] {
                if existing.downloadsCount == nil, let dl = item.downloadsCount {
                    var merged = existing
                    merged.downloadsCount = dl
                    merged.isLiveDiscovered = existing.isLiveDiscovered || item.isLiveDiscovered
                    byLowerID[key] = merged
                }
            } else {
                byLowerID[key] = item
                orderedKeys.append(key)
            }
        }

        for item in entries(for: role) {
            upsert(item)
        }

        var installedLowerIDs = Set<String>()
        for model in installedModels.models(for: role) where model.location != .previousVersion {
            let lowID = model.id.lowercased()
            installedLowerIDs.insert(lowID)
            let sizeText = model.sizeMB > 0
                ? (model.sizeMB >= 1024 ? String(format: "%.1f GB", Double(model.sizeMB) / 1024.0) : "\(model.sizeMB) MB")
                : nil
            if let existing = byLowerID[lowID] {
                if let sizeText {
                    byLowerID[lowID] = existing.withUpdatedSize(existing.encoderZipName != nil && model.hasAccelerator ? "\(sizeText) ⚡︎" : sizeText)
                }
            } else {
                upsert(inferEntry(
                    fromRepoID: model.id,
                    sizeMB: model.sizeMB,
                    role: role,
                    runtime: model.runtime,
                    isLocalCustomOnly: true
                ))
            }
        }

        var upgradableInstalledLowerIDs = Set<String>()
        for upg in upgrades where upg.role == role {
            upgradableInstalledLowerIDs.insert(upg.installedID.lowercased())
            if byLowerID[upg.candidateID.lowercased()] == nil {
                upsert(inferEntry(fromRepoID: upg.candidateID, role: role, isLiveDiscovered: true))
            }
        }

        for live in liveItems where live.role == role {
            upsert(live)
        }

        let indexMap = Dictionary(uniqueKeysWithValues: orderedKeys.enumerated().map { ($0.element, $0.offset) })
        let filtered = orderedKeys.compactMap { byLowerID[$0] }.filter { item in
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
}
