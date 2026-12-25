import Foundation

public enum CoreMLComputeUnitsMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "ALL"
    case cpuAndGPU = "CPU_AND_GPU"
    case cpuAndNeuralEngine = "CPU_AND_NE"
    case cpuOnly = "CPU_ONLY"

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all:
            L10n.t("全部单元（GPU + 神经网络引擎 + CPU）", "All units (GPU + Neural Engine + CPU)", lang)
        case .cpuAndGPU:
            L10n.t("CPU + GPU", "CPU + GPU", lang)
        case .cpuAndNeuralEngine:
            L10n.t("CPU + 神经网络引擎", "CPU + Neural Engine", lang)
        case .cpuOnly:
            L10n.t("仅 CPU（跳过 CoreML 编译）", "CPU only (skip CoreML compilation)", lang)
        }
    }
}

public enum VisionRecognitionLevelMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case accurate
    case fast

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .accurate:
            L10n.t("高精度（推荐）", "Accurate (recommended)", lang)
        case .fast:
            L10n.t("快速识别", "Fast", lang)
        }
    }
}

public struct VisionRecognitionOptions: Equatable, Sendable {
    public var cpuOnly: Bool
    public var recognitionLevel: VisionRecognitionLevelMode
    public var usesLanguageCorrection: Bool
    public var minimumTextHeight: Double
    public var customWords: [String]

    public init(
        cpuOnly: Bool = false,
        recognitionLevel: VisionRecognitionLevelMode = .accurate,
        usesLanguageCorrection: Bool = true,
        minimumTextHeight: Double = 0.0,
        customWords: [String] = []
    ) {
        self.cpuOnly = cpuOnly
        self.recognitionLevel = recognitionLevel
        self.usesLanguageCorrection = usesLanguageCorrection
        self.minimumTextHeight = min(0.15, max(0.0, minimumTextHeight))
        self.customWords = customWords
    }
}

public struct RuntimeDiagnosticsReport: Codable, Equatable, Sendable {
    public struct MemorySnapshot: Codable, Equatable, Sendable {
        public let budgetMB: Int
        public let residentMB: Int
        public let models: [String: Int]
        public let evictions: Int

        public init(budgetMB: Int, residentMB: Int, models: [String: Int], evictions: Int) {
            self.budgetMB = budgetMB
            self.residentMB = residentMB
            self.models = models
            self.evictions = evictions
        }

        enum CodingKeys: String, CodingKey {
            case budgetMB = "budget_mb"
            case residentMB = "resident_mb"
            case models
            case evictions
        }
    }

    public let mlx: String
    public let mlxVLM: String
    public let mlxLM: String
    public let macos: String
    public let gpuArchitecture: String
    public let deviceName: String
    public let memoryGB: Double
    public let recommendedWorkingSetGB: Double
    public let neuralAccelerators: Bool
    public let wiredLimitMB: Int
    public let memory: MemorySnapshot

    public init(
        mlx: String,
        mlxVLM: String,
        mlxLM: String,
        macos: String,
        gpuArchitecture: String,
        deviceName: String,
        memoryGB: Double,
        recommendedWorkingSetGB: Double,
        neuralAccelerators: Bool,
        wiredLimitMB: Int,
        memory: MemorySnapshot
    ) {
        self.mlx = mlx
        self.mlxVLM = mlxVLM
        self.mlxLM = mlxLM
        self.macos = macos
        self.gpuArchitecture = gpuArchitecture
        self.deviceName = deviceName
        self.memoryGB = memoryGB
        self.recommendedWorkingSetGB = recommendedWorkingSetGB
        self.neuralAccelerators = neuralAccelerators
        self.wiredLimitMB = wiredLimitMB
        self.memory = memory
    }

    enum CodingKeys: String, CodingKey {
        case mlx
        case mlxVLM = "mlx_vlm"
        case mlxLM = "mlx_lm"
        case macos
        case gpuArchitecture = "gpu_architecture"
        case deviceName = "device_name"
        case memoryGB = "memory_gb"
        case recommendedWorkingSetGB = "recommended_working_set_gb"
        case neuralAccelerators = "neural_accelerators"
        case wiredLimitMB = "wired_limit_mb"
        case memory
    }
}

public enum CoreMLCacheManager {
    public static var cacheRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/LocalOCR", isDirectory: true)
    }

    public static var cacheDirectoryURL: URL {
        cacheRootURL.appendingPathComponent("coreml_ep", isDirectory: true)
    }

    public static var inpaintConventionsURL: URL {
        cacheRootURL.appendingPathComponent("inpaint-conventions.json", isDirectory: false)
    }

    public static func cacheSizeBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        if let attrs = try? fm.attributesOfItem(atPath: inpaintConventionsURL.path),
           let size = attrs[.size] as? NSNumber {
            total += size.int64Value
        }
        guard let enumerator = fm.enumerator(
            at: cacheDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return total
        }
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    public static func formattedCacheSize() -> String {
        let bytes = cacheSizeBytes()
        if bytes <= 0 { return "0 KB" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    public static func clearCache() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: cacheDirectoryURL.path) {
            try fm.removeItem(at: cacheDirectoryURL)
        }
        if fm.fileExists(atPath: inpaintConventionsURL.path) {
            try fm.removeItem(at: inpaintConventionsURL)
        }
    }
}
