import Darwin
import Foundation

public enum ChipFamily: String, Sendable, Codable, Equatable {
    case m1
    case m2
    case m3
    case m4
    case m5
    case m6
    case appleSiliconOther
    case intel
    case unknown

    public func displayName(lang: AppLanguage) -> String {
        switch self {
        case .m1: "Apple M1"
        case .m2: "Apple M2"
        case .m3: "Apple M3"
        case .m4: "Apple M4"
        case .m5: "Apple M5"
        case .m6: "Apple M6"
        case .appleSiliconOther: "Apple Silicon"
        case .intel: "Intel x86_64"
        case .unknown: L10n.t("未知处理器", "Unknown CPU", lang)
        }
    }
}

public enum ChipTier: String, Sendable, Codable, Equatable {
    case base
    case pro
    case max
    case ultra
    case intel
    case unknown

    public var label: String {
        switch self {
        case .base: "Standard"
        case .pro: "Pro"
        case .max: "Max"
        case .ultra: "Ultra"
        case .intel: "Intel"
        case .unknown: "Standard"
        }
    }
}

public enum ComputeDeviceMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case autoHardware = "auto"
    case cpuOnly = "cpu"

    public var id: String { rawValue }

    public var displayName: String {
        displayName(lang: .zhHans)
    }

    public func displayName(lang: AppLanguage) -> String {
        switch self {
        case .autoHardware:
            L10n.t("自动硬件加速 (GPU / ANE / NAX)", "Auto Hardware (GPU / ANE / NAX)", lang)
        case .cpuOnly:
            L10n.t("纯 CPU 软解模式 (禁用 GPU/ANE)", "Pure CPU Software Mode (No GPU/ANE)", lang)
        }
    }

    public func description(lang: AppLanguage) -> String {
        switch self {
        case .autoHardware:
            L10n.t(
                "默认满血模式：自动调度 MLX Metal GPU、M5/M6 神经网络加速器、CoreML ANE 与双引擎并发，速度最快且能耗最低。",
                "Default full-speed mode: dispatches MLX Metal GPU, M5/M6 Neural Accelerators, CoreML ANE, and concurrent pipelines for best speed and efficiency.",
                lang
            )
        case .cpuOnly:
            L10n.t(
                "软件兼容性验证模式：强制 Vision、MLX VLM/翻译、ONNX 气泡检测、CoreML LaMa 修补与 Whisper 字幕全部仅在 CPU 运算，速度明显较慢且发热更高。",
                "Software compatibility mode: forces Vision, MLX VLM/MT, ONNX bubble detection, CoreML LaMa inpainting, and Whisper onto CPU only. Noticeably slower with higher power draw.",
                lang
            )
        }
    }
}

public struct HardwareProfile: Sendable, Equatable {
    public let brandString: String
    public let architecture: String
    public let chipFamily: ChipFamily
    public let chipTier: ChipTier
    public let memoryGB: Int
    public let performanceCores: Int
    public let efficiencyCores: Int

    public init(
        brandString: String,
        architecture: String,
        chipFamily: ChipFamily,
        chipTier: ChipTier,
        memoryGB: Int,
        performanceCores: Int,
        efficiencyCores: Int
    ) {
        self.brandString = brandString
        self.architecture = architecture
        self.chipFamily = chipFamily
        self.chipTier = chipTier
        self.memoryGB = max(1, memoryGB)
        self.performanceCores = max(1, performanceCores)
        self.efficiencyCores = max(0, efficiencyCores)
    }

    public var isAppleSilicon: Bool {
        architecture == "arm64" && chipFamily != .intel
    }

    public var hasDynamicCaching: Bool {
        [.m3, .m4, .m5, .m6].contains(chipFamily)
    }

    public var hasGPUNeuralAccelerators: Bool {
        [.m5, .m6].contains(chipFamily)
    }

    public var hasDualANEOrMultiDie: Bool {
        chipFamily == .m6
            || chipTier == .ultra
            || (chipFamily == .m5 && (chipTier == .pro || chipTier == .max))
    }

    public var recommendedMLXCacheLimitMB: Int {
        if memoryGB <= 8 { return 768 }
        if memoryGB <= 16 { return 1536 }
        if memoryGB <= 36 { return 3072 }
        if memoryGB <= 96 { return 6144 }
        return 12288
    }

    public var recommendedVLMBatchSize: Int {
        switch chipFamily {
        case .m1, .m2:
            return 2
        case .m3, .m4:
            return chipTier == .base ? 4 : 6
        case .m5, .m6:
            return chipTier == .base ? 6 : 8
        case .appleSiliconOther:
            return 2
        case .intel, .unknown:
            return 1
        }
    }

    public var recommendedComicWorkers: Int {
        if hasDualANEOrMultiDie || (chipTier != .base && chipTier != .intel && memoryGB >= 24) {
            return 2
        }
        return 1
    }

    public var recommendedLaMaWorkers: Int {
        (hasDualANEOrMultiDie && memoryGB >= 24) ? 2 : 1
    }

    public var recommendedCacheClearIntervalPages: Int {
        if memoryGB <= 16 { return 4 }
        if memoryGB <= 36 { return 8 }
        return 16
    }

    public var environmentVariables: [String: String] {
        [
            "LOCALOCR_CHIP_FAMILY": chipFamily.rawValue,
            "LOCALOCR_CHIP_TIER": chipTier.rawValue,
            "LOCALOCR_MEM_GB": String(memoryGB),
            "LOCALOCR_MLX_CACHE_MB": String(recommendedMLXCacheLimitMB),
            "LOCALOCR_VLM_BATCH_SIZE": String(recommendedVLMBatchSize),
            "LOCALOCR_COMIC_WORKERS": String(recommendedComicWorkers),
            "LOCALOCR_LAMA_WORKERS": String(recommendedLaMaWorkers),
            "LOCALOCR_CACHE_CLEAR_PAGES": String(recommendedCacheClearIntervalPages),
        ]
    }

    public func summaryBadge(lang: AppLanguage) -> String {
        let chipText: String
        if !brandString.isEmpty {
            chipText = brandString
        } else if chipFamily == .intel {
            chipText = "Intel x86_64"
        } else {
            let fam = chipFamily.displayName(lang: lang)
            chipText = chipTier == .base || chipTier == .unknown ? fam : "\(fam) \(chipTier.label)"
        }
        let memUnit = L10n.t("GB 统一内存", "GB Unified RAM", lang)
        let intelMem = L10n.t("GB 内存", "GB RAM", lang)
        let memStr = isAppleSilicon ? "\(memoryGB) \(memUnit)" : "\(memoryGB) \(intelMem)"
        return "\(chipText) · \(memStr) · \(performanceCores)P+\(efficiencyCores)E"
    }

    public func optimizationDetail(lang: AppLanguage) -> String {
        if !isAppleSilicon {
            return L10n.t(
                "Intel x86_64 架构：仅启用 Apple Vision 即时截图与轻量在线/系统翻译，不调度本地 MLX 模型。",
                "Intel x86_64 architecture: uses Apple Vision screenshot OCR and lightweight online/system translation without local MLX models.",
                lang
            )
        }

        var tags: [String] = []
        if hasGPUNeuralAccelerators {
            tags.append(L10n.t("M5/M6 GPU 神经网络加速器 (NAX)", "M5/M6 GPU Neural Accelerators (NAX)", lang))
        }
        if hasDynamicCaching {
            tags.append(L10n.t("M3+ 动态缓存并发批处理", "M3+ Dynamic Caching Batching", lang))
        }
        if hasDualANEOrMultiDie {
            tags.append(L10n.t("双 ANE / Multi-Die 2 路流水线", "Dual-ANE / Multi-Die 2-Way Pipeline", lang))
        }
        if tags.isEmpty {
            tags.append(L10n.t("Metal GPU + 16核 ANE + P/E 核 QoS 分流", "Metal GPU + 16-Core ANE + QoS Split", lang))
        }

        let tuning = L10n.t(
            "MLX 缓存上限 \(recommendedMLXCacheLimitMB) MB · VLM 批大小 \(recommendedVLMBatchSize) · 漫画并发 \(recommendedComicWorkers)x · LaMa \(recommendedLaMaWorkers)x",
            "MLX Cache \(recommendedMLXCacheLimitMB) MB · VLM Batch \(recommendedVLMBatchSize) · Comic Workers \(recommendedComicWorkers)x · LaMa \(recommendedLaMaWorkers)x",
            lang
        )
        return tags.joined(separator: " · ") + "\n" + tuning
    }

    public static func parse(
        brandString: String,
        architecture: String,
        memoryGB: Int,
        performanceCores: Int,
        efficiencyCores: Int
    ) -> HardwareProfile {
        let lower = brandString.lowercased()
        let archLower = architecture.lowercased()

        let family: ChipFamily
        if archLower == "x86_64" || lower.contains("intel") {
            family = .intel
        } else if lower.contains("apple m6") || lower.contains(" m6") {
            family = .m6
        } else if lower.contains("apple m5") || lower.contains(" m5") {
            family = .m5
        } else if lower.contains("apple m4") || lower.contains(" m4") {
            family = .m4
        } else if lower.contains("apple m3") || lower.contains(" m3") {
            family = .m3
        } else if lower.contains("apple m2") || lower.contains(" m2") {
            family = .m2
        } else if lower.contains("apple m1") || lower.contains(" m1") {
            family = .m1
        } else if archLower == "arm64" {
            family = .appleSiliconOther
        } else {
            family = .unknown
        }

        let tier: ChipTier
        if family == .intel {
            tier = .intel
        } else if lower.contains("ultra") {
            tier = .ultra
        } else if lower.contains("max") {
            tier = .max
        } else if lower.contains("pro") {
            tier = .pro
        } else if family != .unknown {
            tier = .base
        } else {
            tier = .unknown
        }

        return HardwareProfile(
            brandString: brandString.trimmingCharacters(in: .whitespacesAndNewlines),
            architecture: architecture,
            chipFamily: family,
            chipTier: tier,
            memoryGB: memoryGB,
            performanceCores: performanceCores,
            efficiencyCores: efficiencyCores
        )
    }

    public static func detect() -> HardwareProfile {
        let brand = readSysctlString("machdep.cpu.brand_string")
        let pCores = readSysctlInt("hw.perflevel0.logicalcpu") ?? max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        let eCores = readSysctlInt("hw.perflevel1.logicalcpu") ?? max(0, ProcessInfo.processInfo.activeProcessorCount - pCores)
        let memGB = max(1, Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0).rounded()))
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return parse(
            brandString: brand,
            architecture: arch,
            memoryGB: memGB,
            performanceCores: pCores,
            efficiencyCores: eCores
        )
    }

    private static func readSysctlString(_ key: String) -> String {
        var size = 0
        sysctlbyname(key, nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return "" }
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readSysctlInt(_ key: String) -> Int? {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(key, &val, &size, nil, 0) == 0, val > 0 else { return nil }
        return Int(val)
    }
}
