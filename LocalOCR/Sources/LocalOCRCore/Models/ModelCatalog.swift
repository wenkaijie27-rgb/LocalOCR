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
/// A small file from another repository that a model needs beside its own files (class names for a
/// converted detector, say), pinned to a commit and checked by SHA-256.
public struct ModelExtraFile: Codable, Hashable, Sendable {
    public var repo: String
    public var revision: String
    public var file: String
    public var sha256: String

    public init(repo: String, revision: String, file: String, sha256: String) {
        self.repo = repo
        self.revision = revision
        self.file = file
        self.sha256 = sha256
    }
}

public struct ModelEntry: Identifiable, Hashable, Sendable {
    public var id: String
    public let displayName: String
    public let englishDisplayName: String
    public let role: ModelRole
    public let runtime: ModelRuntime
    public var source: ModelSource
    public var sizeDescription: String
    public var description: String
    public var englishDescription: String
    public let isRecommendedDefault: Bool
    public let minimumMemoryGB: Int
    public let recommendedMinMemoryGB: Int
    public var parameterLabel: String
    public let tierLabelZH: String
    public let tierLabelEN: String
    public var allowPatterns: [String]
    public var isLiveDiscovered: Bool
    public var isLocalCustomOnly: Bool
    public var downloadsCount: Int?
    /// Set when the weights' license limits how they may be used (AGPL, or unclear). Such a model is never
    /// recommended or downloaded by default: the page shows the notice and asks before downloading it.
    public var licenseNotice: String?
    /// Credit the weights' license asks for (CC-BY), shown with the model.
    public let attribution: String?
    /// Whether the app can run it, and why not. Curated entries are always runnable.
    public var support: ModelSupport = .available
    /// The license as the repository declares it ("apache-2.0"), when known.
    public var licenseName: String?
    /// When the repository last changed (ISO 8601), when known.
    public var lastModified: String?
    /// Puts this entry in a given family instead of the one its name gives.
    public var familyOverride: String?
    /// For MLX speech models: the mlx-audio architecture that runs it (what it offers is read from the package).
    public var speechModule: String?
    /// A general model that can also do this task (a vision model reading text), as opposed to one made for it.
    public var generalPurpose = false
    /// Download this commit instead of the newest one (a file checked by hand).
    public var pinnedRevision: String?
    /// Expected SHA-256 of downloaded files, by path in the repository; a mismatch fails the install.
    public var fileHashes: [String: String] = [:]
    /// Files from other repositories placed beside the model's own.
    public var extraFiles: [ModelExtraFile] = []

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

    /// The Hugging Face repository the files come from.
    public var sourceRepoID: String {
        if case .hfFile(let repo, _, _) = source { return repo }
        return id
    }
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
        switch licenseNotice {
        case "许可证待确认": return L10n.t(licenseNotice, "license unclear", lang)
        case "仅限非商用": return L10n.t(licenseNotice, "non-commercial use only", lang)
        case "许可证未注明": return L10n.t(licenseNotice, "no license stated", lang)
        default: return licenseNotice
        }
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

    public func with(allowPatterns: [String], licenseNotice: String?) -> ModelEntry {
        var copy = self
        if !allowPatterns.isEmpty { copy.allowPatterns = allowPatterns }
        copy.licenseNotice = licenseNotice ?? copy.licenseNotice
        if copy.licenseNotice != nil && copy.support == .available { copy.support = .licenseRestricted }
        return copy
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

    /// pyannote Community-1 (CC-BY-4.0) converted to Core ML by FluidInference; the app must show this attribution.
    public static let speakerDiarizationRepo = "FluidInference/speaker-diarization-coreml"
    public static let speakerModelAttribution = "pyannote/speaker-diarization-community-1 © pyannoteAI, CC-BY-4.0; Core ML conversion by FluidInference"

    // Curated entries live in Resources/models/catalog.json (CuratedModelCatalog), not in code.

    /// Curated recognition, translation, text-region and inpainting models.
    public static var recommendedItems: [ModelEntry] {
        CuratedModelCatalog.entries.filter { [.fineOCR, .layout, .textRegions, .cropText, .translateLocal, .inpaint].contains($0.role) }
    }

    public static var whisperItems: [ModelEntry] { CuratedModelCatalog.entries.filter { $0.role == .transcribe && $0.runtime == .whisperCpp } }

    /// Silero voice activity models for whisper.cpp (`--vad`): only the parts with speech are transcribed.
    public static var voiceActivityItems: [ModelEntry] { CuratedModelCatalog.entries.filter { $0.role == .voiceActivity } }

    public static var speakerItems: [ModelEntry] { CuratedModelCatalog.entries.filter { $0.role == .speakers } }

    /// Every curated downloadable entry, all roles.
    public static var downloadableEntries: [ModelEntry] {
        CuratedModelCatalog.entries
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
        case .transcribe: AppSettings.defaultTranscribeModel
        case .textRegions, .cropText, .voiceActivity, .speakers, .wordTimes, .inpaint:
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
            if low.contains("forcedaligner") || low.contains("forced-aligner") || low.contains("forcealign") { return .wordTimes }
            if low.contains("hayai") || low.contains("manga-ocr") || low.contains("manga_ocr") || low.contains("mangaocr") { return .cropText }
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
            // Among found models: made for the task first, then by how many people download them.
            if lhs.isLiveDiscovered && rhs.isLiveDiscovered {
                if lhs.generalPurpose != rhs.generalPurpose { return !lhs.generalPurpose }
                if (lhs.downloadsCount ?? 0) != (rhs.downloadsCount ?? 0) { return (lhs.downloadsCount ?? 0) > (rhs.downloadsCount ?? 0) }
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
