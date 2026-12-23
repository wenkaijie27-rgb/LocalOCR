import Foundation

// MARK: - What Hugging Face says about a repository

/// One repository as the Hugging Face model list describes it (only the fields discovery needs).
public struct HFModelSummary: Codable, Hashable, Sendable {
    public var id: String
    public var downloads: Int?
    public var likes: Int?
    public var tags: [String]
    /// False, or how access is granted ("auto", "manual"): either way it needs an account and an accepted request.
    public var gated: Bool
    public var libraryName: String?
    public var pipelineTag: String?
    public var lastModified: String?
    public var license: String?
    public var modelType: String?
    public var architectures: [String]
    public var files: [String]
    /// Bytes per file, when a file listing with sizes was read.
    public var fileSizes: [String: Int64]
    /// Stored tensor elements per dtype ("BF16", "U32"…), from the safetensors header.
    public var tensorCounts: [String: Int64]
    /// Found only by a general-purpose query (see `DiscoveryRules.Query.generic`).
    public var fromGenericQuery: Bool?
    /// Total size of the safetensors files and the parameter count, as Hugging Face reports them.
    public var weightsBytes: Int64?
    public var totalParameters: Int64?

    public init(
        id: String, downloads: Int? = nil, likes: Int? = nil, tags: [String] = [], gated: Bool = false,
        libraryName: String? = nil, pipelineTag: String? = nil, lastModified: String? = nil, license: String? = nil,
        modelType: String? = nil, architectures: [String] = [], files: [String] = [], fileSizes: [String: Int64] = [:],
        tensorCounts: [String: Int64] = [:]
    ) {
        self.id = id
        self.downloads = downloads
        self.likes = likes
        self.tags = tags
        self.gated = gated
        self.libraryName = libraryName
        self.pipelineTag = pipelineTag
        self.lastModified = lastModified
        self.license = license
        self.modelType = modelType
        self.architectures = architectures
        self.files = files
        self.fileSizes = fileSizes
        self.tensorCounts = tensorCounts
    }

    /// Decodes the `/api/models` list (with `expand[]` fields) or a single `/api/models/{id}` answer.
    public static func decodeList(_ data: Data) -> [HFModelSummary]? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let array = raw as? [[String: Any]] { return array.compactMap(Self.init(json:)) }
        if let one = raw as? [String: Any], let model = Self(json: one) { return [model] }
        return nil
    }

    public init?(json: [String: Any]) {
        guard let id = (json["id"] as? String) ?? (json["modelId"] as? String) else { return nil }
        self.id = id
        downloads = json["downloads"] as? Int
        likes = json["likes"] as? Int
        tags = json["tags"] as? [String] ?? []
        if let flag = json["gated"] as? Bool { gated = flag } else { gated = (json["gated"] as? String).map { !$0.isEmpty } ?? false }
        libraryName = json["library_name"] as? String
        pipelineTag = json["pipeline_tag"] as? String
        lastModified = json["lastModified"] as? String
        let card = json["cardData"] as? [String: Any]
        if let text = card?["license"] as? String {
            license = text
        } else if let list = card?["license"] as? [String] {
            license = list.first
        } else {
            license = tags.first { $0.hasPrefix("license:") }.map { String($0.dropFirst("license:".count)) }
        }
        let config = json["config"] as? [String: Any]
        modelType = config?["model_type"] as? String
        architectures = config?["architectures"] as? [String] ?? []
        let siblings = json["siblings"] as? [[String: Any]] ?? []
        files = siblings.compactMap { $0["rfilename"] as? String }
        var sizes: [String: Int64] = [:]
        for sibling in siblings {
            if let name = sibling["rfilename"] as? String, let size = (sibling["size"] as? NSNumber)?.int64Value { sizes[name] = size }
        }
        fileSizes = sizes
        var counts: [String: Int64] = [:]
        let safetensors = json["safetensors"] as? [String: Any]
        if let params = safetensors?["parameters"] as? [String: Any] {
            for (dtype, value) in params { counts[dtype] = (value as? NSNumber)?.int64Value ?? 0 }
        }
        tensorCounts = counts
        weightsBytes = (safetensors?["totalFileSize"] as? NSNumber)?.int64Value
        totalParameters = (safetensors?["total"] as? NSNumber)?.int64Value
    }

    public var organization: String { id.split(separator: "/").first.map(String.init) ?? "" }
    public var leafName: String { id.split(separator: "/").last.map(String.init) ?? id }

    /// Size of the weights as Hugging Face reports it, or from the file sizes when those were read.
    public var estimatedBytes: Int64? {
        if let weightsBytes, weightsBytes > 0 { return weightsBytes }
        let weights = fileSizes.filter { name, _ in
            let low = name.lowercased()
            return [".safetensors", ".onnx", ".bin", ".gguf", ".mlmodel", ".weight"].contains { low.hasSuffix($0) } || low.contains(".mlpackage/") || low.contains(".mlmodelc/")
        }
        let total = weights.values.reduce(0, +)
        return total > 0 ? total : nil
    }

    public var parameterCount: Int64? { totalParameters ?? (tensorCounts.isEmpty ? nil : tensorCounts.values.reduce(0, +)) }

    static func bytes(perElement dtype: String) -> Int64 {
        switch dtype.uppercased() {
        case "F64", "I64", "U64": 8
        case "F32", "I32", "U32": 4
        case "F16", "BF16", "I16", "U16": 2
        default: 1
        }
    }
}

// MARK: - Whether the app can run it

/// One status per model row.
public enum ModelSupport: Hashable, Sendable {
    case available
    /// The app cannot run it yet; the reason is plain language.
    case unsupported(zh: String, en: String)
    /// Runs, but its license limits use: never recommended, and the user is asked before downloading.
    case licenseRestricted
    /// The repository asks for an account and an accepted request before files can be downloaded.
    case gated

    public var isInstallable: Bool {
        switch self {
        case .available, .licenseRestricted: true
        case .unsupported, .gated: false
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .available: L10n.t("可用", "Works", lang)
        case .unsupported: L10n.t("暂不支持", "Not supported yet", lang)
        case .licenseRestricted: L10n.t("许可证受限", "License limits use", lang)
        case .gated: L10n.t("需要登录申请", "Needs a sign-in request", lang)
        }
    }

    public func localizedReason(_ lang: AppLanguage) -> String? {
        switch self {
        case .available, .licenseRestricted: nil
        case .unsupported(let zh, let en): L10n.t(zh, en, lang)
        case .gated: L10n.t(
            "作者要求先登录 Hugging Face 并申请使用，App 不会替你登录，所以不能直接下载。",
            "The author asks you to sign in to Hugging Face and request access first; the app does not sign in for you, so it cannot download it directly.",
            lang
        )
        }
    }
}

/// Architectures the installed MLX packages can load, read from the packages themselves so the list
/// grows when they are updated (`model_smoke.py --list-architectures`).
public struct MLXArchitectures: Codable, Hashable, Sendable {
    public var vlmTypes: Set<String>
    public var vlmRemap: [String: String]
    public var lmTypes: Set<String>
    public var lmRemap: [String: String]
    /// "mlx-vlm 0.8.1 · mlx-lm 0.32.2", for the page.
    public var versions: String
    /// Speech-to-text architectures of mlx-audio (optional: lists saved before speech models were read lack them).
    public var audioTypes: Set<String>?
    public var audioRemap: [String: String]?
    /// Per architecture: "terms" (takes the term list), "words" (reports word times).
    public var audioFeatures: [String: [String]]?
    public var audioVersion: String?

    public init(vlmTypes: Set<String>, vlmRemap: [String: String] = [:], lmTypes: Set<String>, lmRemap: [String: String] = [:], versions: String = "",
                audioTypes: Set<String>? = nil, audioRemap: [String: String]? = nil, audioFeatures: [String: [String]]? = nil, audioVersion: String? = nil) {
        self.vlmTypes = vlmTypes
        self.vlmRemap = vlmRemap
        self.lmTypes = lmTypes
        self.lmRemap = lmRemap
        self.versions = versions
        self.audioTypes = audioTypes
        self.audioRemap = audioRemap
        self.audioFeatures = audioFeatures
        self.audioVersion = audioVersion
    }

    /// The mlx-audio module for a speech model: its config's model_type, else (when the config names none, as in
    /// Parakeet conversions) an architecture its name spells out. Mirrors `speech_worker.resolve_type`.
    public func audioModule(modelType: String?, name: String) -> String? {
        guard let types = audioTypes, !types.isEmpty else { return nil }
        let low = (modelType ?? "").lowercased()
        if !low.isEmpty {
            for candidate in [audioRemap?[low] ?? low, low, low.replacingOccurrences(of: "-", with: "_")] where types.contains(candidate) {
                return candidate
            }
            // A declared type the package does not know is another conversion format, even when the name matches.
            return nil
        }
        let flat = name.lowercased().replacingOccurrences(of: #"[^a-z0-9]+"#, with: "_", options: .regularExpression)
        for type in types.sorted(by: { $0.count > $1.count }) {
            if flat.contains(type) || flat.replacingOccurrences(of: "_", with: "").contains(type.replacingOccurrences(of: "_", with: "")) {
                return type
            }
        }
        return nil
    }

    public func audioFeatures(for module: String) -> Set<String> {
        Set(audioFeatures?[module] ?? [])
    }

    private static func normalized(_ type: String) -> String { type.lowercased() }

    public func vlmModule(for modelType: String) -> String? {
        let low = Self.normalized(modelType)
        for candidate in [vlmRemap[low] ?? low, low, low.replacingOccurrences(of: "-", with: "_")] where vlmTypes.contains(candidate) {
            return candidate
        }
        return nil
    }

    public func lmModule(for modelType: String) -> String? {
        let low = Self.normalized(modelType)
        for candidate in [lmRemap[low] ?? low, low, low.replacingOccurrences(of: "-", with: "_")] where lmTypes.contains(candidate) {
            return candidate
        }
        return nil
    }
}

public struct ModelJudgement: Sendable, Equatable {
    public var runtime: ModelRuntime?
    public var support: ModelSupport
    /// Files to download (empty means the whole repository).
    public var allowPatterns: [String]
    /// When set the result does not belong to this role at all and is left out.
    public var belongsElsewhere: Bool
    /// For MLX speech models: the mlx-audio architecture that runs it.
    public var speechModule: String? = nil
    /// Found by a general search and nothing in its name or tags says it is made for this task (a general
    /// vision model that can also read text): listed after the dedicated ones.
    public var generalPurpose: Bool = false

    public static func elsewhere() -> ModelJudgement {
        ModelJudgement(runtime: nil, support: .unsupported(zh: "", en: ""), allowPatterns: [], belongsElsewhere: true)
    }
}

/// Decides what a repository is and whether this app can run it, from its files and config, never its name.
public enum ModelSupportJudge {
    static let restrictedLicenses = ["agpl", "gpl-", "gpl", "cc-by-nc", "nc-", "non-commercial", "noncommercial", "research"]

    /// The notice for a repository. Weights trained with Ultralytics (YOLOv5 … YOLO26) fall under its AGPL
    /// whatever the card says, so they are treated as AGPL.
    public static func licenseNotice(for model: HFModelSummary) -> String? {
        let leaf = model.leafName.lowercased()
        let ultralytics = model.libraryName?.lowercased() == "ultralytics" || model.tags.contains("ultralytics")
            || leaf.range(of: #"yolo(v?5|v?8|v?9|v?10|v?11|v?12|26)"#, options: .regularExpression) != nil
            || model.files.contains { ($0 as NSString).lastPathComponent.lowercased().range(of: #"^yolo(v?5|v?8|v?9|v?10|v?11|v?12|26)"#, options: .regularExpression) != nil }
        return ultralytics ? "AGPL" : licenseNotice(model.license)
    }

    /// "AGPL", "仅限非商用", "许可证未注明", "许可证待确认", or nil when the license allows normal use.
    public static func licenseNotice(_ license: String?) -> String? {
        guard let raw = license?.lowercased().trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return "许可证未注明" }
        if raw.contains("agpl") { return "AGPL" }
        if raw.hasPrefix("gpl") || raw.hasPrefix("lgpl") { return "GPL" }
        if raw.contains("-nc") || raw.contains("noncommercial") || raw.contains("non-commercial") || raw.contains("research") { return "仅限非商用" }
        if raw == "other" || raw == "unknown" { return "许可证待确认" }
        return nil
    }

    public static func judge(
        _ model: HFModelSummary,
        role: ModelRole,
        architectures: MLXArchitectures?,
        rules: DiscoveryRules.Role?
    ) -> ModelJudgement {
        if let tag = model.pipelineTag, rules?.dropPipelineTags?.contains(tag) == true { return .elsewhere() }
        let lowID = model.id.lowercased()
        let lowLeaf = model.leafName.lowercased()
        if let words = rules?.dropNameWords, words.contains(where: { lowLeaf.contains($0) }) { return .elsewhere() }
        if model.fromGenericQuery != true, let rules, !hasTaskEvidence(model, rules: rules) { return .elsewhere() }
        if let issue = rules?.knownIssues?.first(where: { $0.applies(to: lowID) }) {
            return ModelJudgement(runtime: nil, support: .unsupported(zh: issue.zh, en: issue.en), allowPatterns: [], belongsElsewhere: false)
        }
        var judgement = judgeFiles(model, role: role, architectures: architectures, rules: rules)
        if model.fromGenericQuery == true, let rules, !hasTaskEvidence(model, rules: rules) {
            judgement.generalPurpose = true
        }
        return judgement
    }

    private static func judgeFiles(
        _ model: HFModelSummary,
        role: ModelRole,
        architectures: MLXArchitectures?,
        rules: DiscoveryRules.Role?
    ) -> ModelJudgement {
        let lowID = model.id.lowercased()
        let lowLeaf = model.leafName.lowercased()

        let files = model.files
        let lowFiles = files.map { $0.lowercased() }
        let top = Set(lowFiles.filter { !$0.contains("/") })
        let hasConfig = top.contains("config.json")
        let hasSafetensors = lowFiles.contains { $0.hasSuffix(".safetensors") && !$0.contains("/") } || top.contains("model.safetensors.index.json")
        let hasGGUF = lowFiles.contains { $0.hasSuffix(".gguf") }
        let onnxFiles = files.filter { $0.lowercased().hasSuffix(".onnx") }
        let hasCoreML = lowFiles.contains { $0.contains(".mlpackage") || $0.contains(".mlmodelc") }
        // Diffusion editors, also when converted to Core ML or ONNX (their parts are a UNet or transformer, text encoder and VAE).
        let diffusionParts = ["unet", "textencoder", "text_encoder", "vaedecoder", "vae_decoder", "vaeencoder", "vae_encoder"]
        let diffusionNames = ["stable-diffusion", "stablediffusion", "sdxl", "sd-v1", "sd15", "sd-1", "sd2", "sd3", "flux", "lcm-", "dreamshaper", "realistic", "kandinsky", "powerpaint", "brushnet", "qwen-image", "krea"]
        let isDiffusion = top.contains("model_index.json") || model.libraryName == "diffusers" || model.tags.contains("diffusers")
            || lowFiles.filter { file in diffusionParts.contains { file.contains($0) } }.count >= 2
            || diffusionNames.contains { lowLeaf.contains($0) }
        let torchOnly = !hasSafetensors && !hasGGUF && onnxFiles.isEmpty && !hasCoreML
            && lowFiles.contains { $0.hasSuffix(".bin") || $0.hasSuffix(".pt") || $0.hasSuffix(".pth") || $0.hasSuffix(".ckpt") || $0.hasSuffix(".ptl") }
        let otherFormat: String? = {
            if lowFiles.contains(where: { $0.hasSuffix(".tflite") }) || (model.libraryName?.lowercased() ?? "").contains("litert") { return "LiteRT" }
            if (model.libraryName?.lowercased() ?? "") == "executorch" || lowFiles.contains(where: { $0.hasSuffix(".pte") }) { return "ExecuTorch" }
            if (model.libraryName?.lowercased() ?? "") == "openvino" { return "OpenVINO" }
            if lowFiles.contains(where: { $0.hasSuffix(".mnn") }) { return "MNN" }
            if lowFiles.contains(where: { $0.hasSuffix(".pdiparams") || $0.hasSuffix(".pdmodel") }) || (model.libraryName?.lowercased() ?? "").contains("paddle") && !hasSafetensors && onnxFiles.isEmpty { return "PaddlePaddle" }
            if lowFiles.contains(where: { $0.hasSuffix(".ckpt") || $0.hasSuffix(".pt") }) && (model.libraryName?.lowercased() ?? "") == "ctranslate2" { return "CTranslate2" }
            return nil
        }()
        let sizeGB = Double(model.estimatedBytes ?? 0) / 1_073_741_824

        func unsupported(_ zh: String, _ en: String) -> ModelJudgement {
            ModelJudgement(runtime: nil, support: .unsupported(zh: zh, en: en), allowPatterns: [], belongsElsewhere: false)
        }
        func available(_ runtime: ModelRuntime, allow: [String] = []) -> ModelJudgement {
            let support: ModelSupport = model.gated ? .gated : (licenseNotice(for: model) == nil ? .available : .licenseRestricted)
            return ModelJudgement(runtime: runtime, support: support, allowPatterns: allow, belongsElsewhere: false)
        }
        func formatReason() -> ModelJudgement {
            if hasGGUF && !hasSafetensors {
                if role.runtimes.contains(.mlx) {
                    return unsupported("只有 GGUF 格式，App 用 MLX 运行；有同名 MLX 版本时那一行可以用。", "GGUF only; the app runs MLX. Where an MLX version with the same name exists, that row works.")
                }
                return unsupported("GGUF 格式，这一步 App 还不会用这种格式。", "GGUF format, which this step cannot use yet.")
            }
            if hasSafetensors && (model.libraryName == "mlx" || model.tags.contains("mlx")) && !role.runtimes.contains(.mlx) {
                return unsupported("MLX 版本；这一步 App 还不会用 MLX 运行。", "An MLX version; this step does not run MLX models yet.")
            }
            if let otherFormat {
                return unsupported("\(otherFormat) 格式，App 还不会运行这种格式。", "\(otherFormat) format, which the app cannot run yet.")
            }
            if !onnxFiles.isEmpty && !role.runtimes.contains(.onnx) {
                return role.runtimes.contains(.mlx)
                    ? unsupported("ONNX 格式；这一步 App 用的是 MLX 模型。", "ONNX format; this step uses MLX models.")
                    : unsupported("ONNX 格式，这一步 App 还不会用这种格式。", "ONNX format, which this step cannot use yet.")
            }
            if torchOnly {
                return unsupported("只有 PyTorch 权重，要先转换成 App 能运行的格式。", "PyTorch weights only; they need converting to a format the app runs.")
            }
            if hasSafetensors && !hasConfig && role.runtimes.contains(.mlx) {
                return unsupported("缺少 config.json，没法按 MLX 模型加载。", "No config.json, so it cannot load as an MLX model.")
            }
            return unsupported("没有 App 能加载的模型文件。", "No model files the app can load.")
        }

        switch role {
        case .fineOCR, .layout, .translateLocal:
            if hasConfig && hasSafetensors {
                // Quantized for NVIDIA cards (GPTQ, AWQ, bitsandbytes, AutoRound, FP8, EXL): MLX cannot read these weights.
                let gpuQuant = ["gptq", "awq", "bnb", "bitsandbytes", "autoround", "w4a16", "w8a8", "w8a16", "exl2", "exl3", "nvfp4", "fp8", "compressed-tensors", "int4", "int8"]
                let leafWords = lowLeaf.split(whereSeparator: { "-_. ".contains($0) }).map(String.init)
                if !lowID.contains("mlx"), gpuQuant.contains(where: { word in leafWords.contains(word) || model.tags.contains(word) || (word.count > 4 && lowLeaf.contains(word)) }) {
                    return unsupported(
                        "这是给 NVIDIA 显卡用的压缩格式（GPTQ、AWQ 这类），MLX 读不了；同一家族里的原版或 MLX 版可以用。",
                        "Compressed for NVIDIA cards (GPTQ, AWQ and the like), which MLX cannot read; the original or MLX version in the same family works."
                    )
                }
                guard let type = model.modelType else {
                    return unsupported("config.json 里没写模型结构，没法判断能不能运行。", "config.json does not name the architecture, so it cannot be checked.")
                }
                guard let architectures else {
                    // Without the MLX packages to ask, trust the files (the install test still checks them),
                    // except where the app's own code reads only some architectures.
                    if role == .layout, let readable = rules?.modelTypes, !readable.isEmpty,
                       !readable.contains(type.lowercased().replacingOccurrences(of: "-", with: "_")) {
                        return unsupported("App 的版面分析还读不懂这种检测结果（\(type)）。", "The app's page layout step cannot read this kind of detection output (\(type)) yet.")
                    }
                    return available(.mlx)
                }
                let vlm = architectures.vlmModule(for: type)
                let lm = architectures.lmModule(for: type)
                switch role {
                case .translateLocal:
                    if lm != nil { return available(.mlx) }
                    if vlm != nil { return .elsewhere() }
                    return unsupported(
                        "模型结构 \(type) 还不受支持；本机的 MLX 语言模型包（\(architectures.versions)）更新后会自动重新判断。",
                        "Architecture \(type) is not supported yet; it is checked again when the MLX language package (\(architectures.versions)) is updated."
                    )
                case .layout:
                    let readable = Set(rules?.modelTypes ?? [])
                    if let vlm, readable.isEmpty || readable.contains(vlm) { return available(.mlx) }
                    if vlm != nil {
                        return unsupported("能加载，但 App 的版面分析还读不懂这种检测结果（\(type)）。", "It loads, but the app's page layout step cannot read this kind of detection output (\(type)) yet.")
                    }
                    return unsupported("模型结构 \(type) 还不受支持。", "Architecture \(type) is not supported yet.")
                default:
                    if vlm != nil { return available(.mlx) }
                    if lm != nil { return .elsewhere() }
                    return unsupported(
                        "模型结构 \(type) 还不受支持；本机的 MLX 看图模型包（\(architectures.versions)）更新后会自动重新判断。",
                        "Architecture \(type) is not supported yet; it is checked again when the MLX vision package (\(architectures.versions)) is updated."
                    )
                }
            }
            if role == .layout && !onnxFiles.isEmpty {
                return unsupported("ONNX 格式的版面模型 App 还不会用，目前只用 MLX 版本。", "ONNX layout models are not used yet; the app uses MLX ones.")
            }
            return formatReason()

        case .textRegions:
            if isDiffusion || (hasGGUF && !hasSafetensors && onnxFiles.isEmpty) { return .elsewhere() }
            if CropReaderFormat.detect(fileNames: files) != nil || Self.isCropReaderFamily(lowID) { return .elsewhere() }  // listed under 读小块文字
            if !onnxFiles.isEmpty {
                // The app reads detectors that output boxes (YOLO, RT-DETR style), not text-outline maps.
                let words = ["yolo", "detr", "ultralytics", "object-detection", "bubble-detector"]
                let boxes = model.pipelineTag == "object-detection" || model.libraryName == "ultralytics"
                    || model.tags.contains { tag in words.contains { tag.lowercased().contains($0) } }
                    || words.contains { lowLeaf.contains($0) }
                if boxes { return available(.onnx, allow: preferredONNX(onnxFiles) + smallSidecars(files)) }
                return unsupported(
                    "App 读得懂输出方框的检测模型（YOLO、RT-DETR 这类）；这个模型没写明是这种，可能输出的是文字轮廓图。",
                    "The app reads detectors that output boxes (YOLO, RT-DETR style); this one does not say so and may output text outlines."
                )
            }
            return formatReason()

        case .cropText:
            if let format = CropReaderFormat.detect(fileNames: files) { return available(.onnx, allow: format.allowPatterns) }
            if lowID.contains("paddleocr-vl") || lowID.contains("paddleocr_vl") {
                return unsupported(
                    "这是整页识别的看图模型（PaddleOCR-VL），一次读整页而不是一小块；MLX 版本可以放到「精细识别」里用。",
                    "A whole-page vision model (PaddleOCR-VL) that reads pages, not small crops; an MLX version can be used under Fine recognition."
                )
            }
            if lowID.contains("pp-ocr") || lowID.contains("pp_ocr") || lowID.contains("ppocr") {
                return unsupported(
                    "PaddleOCR 的单行识别模型，要配它自己的检测模型和字表才能用；App 还不会运行这一套。",
                    "A PaddleOCR line recognizer, which needs its own detector and character list; the app cannot run that set yet."
                )
            }
            if lowID.contains("manga-ocr") || lowID.contains("manga_ocr") || lowID.contains("mangaocr") {
                return unsupported(
                    "manga-ocr 这一类（图像编码器加文字解码器，分成几个文件）App 还不会运行；目前只会运行 Hayai 导出的格式。",
                    "manga-ocr style models (an image encoder and a text decoder in separate files) cannot run yet; the app runs the Hayai export format."
                )
            }
            if lowID.contains("hayai") && onnxFiles.isEmpty {
                return unsupported(
                    "原版权重，不是 App 能运行的 ONNX 格式；列表里转好的 ONNX 版可以用。",
                    "Original weights, not in the ONNX format the app runs; the converted ONNX version in the list works."
                )
            }
            if !onnxFiles.isEmpty {
                return unsupported(
                    "ONNX 文件，但组成和 App 会运行的格式（Hayai 导出：两个 ONNX 图、分词表、位置表）不一样。",
                    "ONNX files, but not laid out like the format the app runs (the Hayai export: two ONNX graphs, a tokenizer and a position table)."
                )
            }
            return formatReason()

        case .inpaint:
            if hasGGUF && !hasSafetensors && !isDiffusion && onnxFiles.isEmpty && !hasCoreML { return .elsewhere() }
            if isDiffusion {
                let need = sizeGB > 0.5 ? max(8, Int((sizeGB * 1.6).rounded(.up))) : diffusionMemoryGB(lowLeaf)
                return unsupported(
                    "这是要写文字提示的扩散模型，大约需要 \(need) GB 内存，一页要算很多步；App 擦字用的是专门的补画模型。",
                    "A prompt-driven diffusion model needing about \(need) GB of memory and many steps per page; the app erases text with dedicated inpainting models."
                )
            }
            if hasCoreML {
                let packages = Set(files.compactMap { name -> String? in
                    let parts = name.split(separator: "/")
                    guard let idx = parts.firstIndex(where: { $0.lowercased().hasSuffix(".mlpackage") || $0.lowercased().hasSuffix(".mlmodelc") }) else { return nil }
                    return parts[...idx].joined(separator: "/")
                })
                if packages.count == 1, let only = packages.first { return available(.coreML, allow: ["\(only)/*"] + smallSidecars(files)) }
                if packages.isEmpty { return available(.coreML) }
                let pick = packages.sorted { $0.count < $1.count }.first!
                return available(.coreML, allow: ["\(pick)/*"] + smallSidecars(files))
            }
            if !onnxFiles.isEmpty { return available(.onnx, allow: preferredONNX(onnxFiles) + smallSidecars(files)) }
            if hasSafetensors && (model.libraryName == "mlx" || model.tags.contains("mlx")) {
                return unsupported("MLX 版的补画模型 App 还不会运行；同名的 ONNX 版可以用。", "MLX inpainting models cannot run yet; an ONNX version with the same name works.")
            }
            return formatReason()

        case .transcribe:
            let ggml = files.filter { ($0 as NSString).lastPathComponent.lowercased().hasPrefix("ggml-") && $0.lowercased().hasSuffix(".bin") }
            if ggml.contains(where: { DiscoveredEntryBuilder.isWhisperFile(($0 as NSString).lastPathComponent.lowercased()) }) { return available(.whisperCpp) }
            let type = model.modelType?.lowercased() ?? ""
            let isMLX = model.libraryName == "mlx" || model.libraryName == "mlx-audio" || model.tags.contains("mlx") || model.tags.contains("mlx-audio") || lowID.hasPrefix("mlx-community/")
            if hasConfig && hasSafetensors && isMLX {
                guard let architectures, architectures.audioTypes != nil else {
                    return unsupported("需要语音识别包 mlx-audio，运行环境里还没有。", "Needs the mlx-audio speech package, which is not installed yet.")
                }
                if SpeechModelKind.isAligner(model.id) { return .elsewhere() }  // listed under 逐词时间
                let module = architectures.audioModule(modelType: model.modelType, name: model.leafName)
                if module == "whisper" {
                    return unsupported(
                        "Whisper 在 App 里用 whisper.cpp 运行（更快，带逐词时间）；列表里同名的 ggml 版本可以用。",
                        "The app runs Whisper with whisper.cpp (faster, with word times); the ggml version with the same name works."
                    )
                }
                if let module {
                    var judgement = available(.mlx)
                    judgement.speechModule = module
                    return judgement
                }
                let version = architectures.audioVersion ?? "mlx-audio"
                return unsupported(
                    "模型结构 \(type.isEmpty ? model.leafName : type) 还不受支持；本机的语音识别包（\(version)）更新后会自动重新判断。",
                    "Architecture \(type.isEmpty ? model.leafName : type) is not supported yet; it is checked again when the speech package (\(version)) is updated."
                )
            }
            if type == "whisper" || lowID.contains("whisper") {
                return unsupported("原版 Whisper 权重；App 用 whisper.cpp 的 ggml 版本，列表里同名的那一行可以用。", "Original Whisper weights; the app uses whisper.cpp ggml files, and the row with the same name works.")
            }
            if hasConfig && hasSafetensors, let architectures, architectures.audioModule(modelType: model.modelType, name: model.leafName) != nil {
                return unsupported("原版权重，不是 MLX 格式；有同名 MLX 版本时那一行可以用。", "Original weights, not in MLX format; where an MLX version with the same name exists, that row works.")
            }
            return formatReason()

        case .voiceActivity:
            let ggml = files.filter { ($0 as NSString).lastPathComponent.lowercased().hasPrefix("ggml-") && $0.lowercased().hasSuffix(".bin") }
            if !ggml.isEmpty { return available(.whisperCpp) }
            if hasCoreML {
                return unsupported("Core ML 版的语音检测，App 目前通过 whisper.cpp 做这一步，只能用 ggml 版。", "A Core ML voice detector; the app does this step through whisper.cpp, which needs a ggml file.")
            }
            return formatReason()

        case .wordTimes:
            guard SpeechModelKind.isAligner(model.id) else { return .elsewhere() }
            let isMLX = model.libraryName == "mlx" || model.libraryName == "mlx-audio" || model.tags.contains("mlx") || lowID.hasPrefix("mlx-community/")
            if hasConfig && hasSafetensors && isMLX {
                guard let architectures, architectures.audioTypes != nil else {
                    return unsupported("需要语音识别包 mlx-audio，运行环境里还没有。", "Needs the mlx-audio speech package, which is not installed yet.")
                }
                return available(.mlx)
            }
            if hasConfig && hasSafetensors {
                return unsupported("原版权重，不是 MLX 格式；有同名 MLX 版本时那一行可以用。", "Original weights, not in MLX format; where an MLX version with the same name exists, that row works.")
            }
            return formatReason()

        case .speakers:
            if lowFiles.contains(where: { $0.hasPrefix("segmentation.mlmodelc/") }) && lowFiles.contains(where: { $0.hasPrefix("embedding.mlmodelc/") }) {
                return available(.coreML, allow: CoreMLRuntimeAdapter.speakerPipelineFiles.map { $0.hasSuffix(".mlmodelc") ? "\($0)/*" : $0 } + ["config.json", "LICENSE", "NOTICE.md"])
            }
            if model.gated {
                return ModelJudgement(runtime: nil, support: .gated, allowPatterns: [], belongsElsewhere: false)
            }
            if hasCoreML {
                return unsupported("Core ML 格式，但文件组成和 App 的说话人流程不一样。", "Core ML, but its files do not match the app's speaker pipeline.")
            }
            return unsupported("说话人区分目前只用 Core ML 版本；这个是 \(model.libraryName ?? "PyTorch") 版，需要转换后才能用。", "Speaker separation uses Core ML versions; this one is \(model.libraryName ?? "PyTorch") and needs converting first.")
        }
    }

    /// Repositories of models that read small text crops, whatever their format.
    static func isCropReaderFamily(_ lowID: String) -> Bool {
        ["hayai", "manga-ocr", "manga_ocr", "mangaocr", "baberu"].contains { lowID.contains($0) }
    }

    /// Typical memory for a diffusion editor when its size is not listed.
    static func diffusionMemoryGB(_ name: String) -> Int {
        if name.contains("qwen") { return 40 }
        if name.contains("flux") || name.contains("krea") { return 24 }
        if name.contains("sd3") || name.contains("stable-diffusion-3") { return 16 }
        if name.contains("xl") { return 12 }
        if name.contains("kandinsky") { return 10 }
        return 8
    }

    /// Whether anything about the repository (not its author) says it does this role's job.
    static func hasTaskEvidence(_ model: HFModelSummary, rules: DiscoveryRules.Role) -> Bool {
        let words = rules.requireWords ?? []
        let tags = rules.requireTags ?? []
        let pipelines = rules.requirePipelineTags ?? []
        if words.isEmpty && tags.isEmpty && pipelines.isEmpty { return true }
        if let tag = model.pipelineTag, pipelines.contains(tag) { return true }
        if model.tags.contains(where: { tags.contains($0.lowercased()) }) { return true }
        let leaf = model.leafName.lowercased()
        let joined = leaf.filter { $0.isLetter || $0.isNumber }
        let tokens = Set(leaf.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { token in
            String(token).replacingOccurrences(of: #"\d+$"#, with: "", options: .regularExpression)
        })
        // Short words count as a whole word or the end of one ("HunyuanOCR", "dots.mocr"), not inside other words.
        return words.contains { word in
            word.count <= 3 ? tokens.contains { $0 == word || ($0.count > word.count && $0.hasSuffix(word)) } : joined.contains(word)
        }
    }

    /// The smallest ONNX export (quantized first) is what gets downloaded.
    static func preferredONNX(_ files: [String]) -> [String] {
        guard let first = files.sorted(by: { lhs, rhs in
            let lq = lhs.lowercased().contains("int8") || lhs.lowercased().contains("quant")
            let rq = rhs.lowercased().contains("int8") || rhs.lowercased().contains("quant")
            if lq != rq { return lq }
            return lhs.count < rhs.count
        }).first else { return [] }
        return [first]
    }

    static func smallSidecars(_ files: [String]) -> [String] {
        files.filter { name in
            let low = name.lowercased()
            return !low.contains("/") && (low == "config.json" || low == "preprocessor_config.json" || low == "license" || low.hasPrefix("license."))
        }
    }
}

// MARK: - Families: one row for the quantizations and re-uploads of one model

public enum ModelFamily {
    /// Words that only say how a model was packed, not which model it is.
    static let packingWords: Set<String> = [
        "mlx", "gguf", "onnx", "coreml", "mlpackage", "mlmodelc", "litert", "tflite", "openvino", "executorch", "mnn",
        "bf16", "fp16", "fp32", "f16", "f32", "float16", "float32", "float", "half", "int4", "int8", "uint8",
        "quant", "quantized", "dwq", "mixed", "awq", "gptq", "exl2", "mxfp4", "mxfp8", "nvfp4", "fp8", "fp4",
        "ggml", "bin", "safetensors", "hf", "community", "fixed", "converted", "conversion", "model", "weights",
        "512", "256", "1024", "2048",
        "bnb", "autoround", "w4a16", "w8a8", "w8a16", "exl3", "nvfp4a16", "ov", "npu", "flagos",
    ]

    /// q5_0, q4_k_m are one word each.
    static func joinQuantWords(_ text: String) -> String {
        text.replacingOccurrences(of: #"q(\d)_k(_[msl])?"#, with: "q$1k", options: .regularExpression)
            .replacingOccurrences(of: #"q(\d)_(\d)"#, with: "q$1x$2", options: .regularExpression)
    }

    /// Whether a name says nothing about which model it is ("ggml-model-q5_0.bin").
    public static func isGenericName(_ name: String) -> Bool {
        var leaf = (name as NSString).lastPathComponent.lowercased()
        for ext in [".bin", ".onnx", ".gguf"] where leaf.hasSuffix(ext) { leaf = String(leaf.dropLast(ext.count)) }
        let words = joinQuantWords(leaf).split(whereSeparator: { "-_. ".contains($0) }).map(String.init)
        return words.allSatisfy { isPackingWord($0) || $0.range(of: #"^q\dx\d$"#, options: .regularExpression) != nil }
    }

    static func isPackingWord(_ word: String) -> Bool {
        if packingWords.contains(word) { return true }
        // 4bit, 8bit, q4, q5_0 (joined later), q4_k_m, oq8, 4b-dwq…
        if word.range(of: #"^\d+bits?$"#, options: .regularExpression) != nil { return true }
        if word.range(of: #"^o?q\d+(k|km|ks|kl|x\d)?$"#, options: .regularExpression) != nil { return true }
        if word.range(of: #"^(mx|nv)?fp\d+$"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// A key shared by every packing of one model: "Qwen3-4B-Instruct-2507-4bit" and "Qwen/Qwen3-4B-Instruct-2507"
    /// both give "qwen34binstruct2507"; whisper files get a "whisper:" prefix.
    public static func key(for id: String, role: ModelRole, aliases: [String: String] = [:], patterns: [(String, String)] = []) -> String {
        var leaf = id.hasPrefix("/") ? URL(fileURLWithPath: id).lastPathComponent : (id.split(separator: "/").last.map(String.init) ?? id)
        leaf = leaf.lowercased()
        for ext in [".bin", ".onnx", ".gguf", ".mlpackage", ".mlmodelc"] where leaf.hasSuffix(ext) { leaf = String(leaf.dropLast(ext.count)) }
        leaf = joinQuantWords(leaf)
        let words = leaf.split(whereSeparator: { "-_. ".contains($0) }).map(String.init)
        let kept = words.filter { !isPackingWord($0) && $0.range(of: #"^q\dx\d$"#, options: .regularExpression) == nil }
        var key = (kept.isEmpty ? words : kept).joined()
        key = aliases[key] ?? key
        for (pattern, replacement) in patterns where key.range(of: pattern, options: .regularExpression) != nil {
            key = replacement
            break
        }
        switch role {
        case .transcribe:
            // whisper.cpp files ("ggml-small.bin") and Whisper repos share one namespace; other engines keep their name.
            let isWhisperFile = !id.contains("/") && id.lowercased().hasPrefix("ggml-")
            return isWhisperFile ? "whisper:" + key.replacingOccurrences(of: "whisper", with: "") : key
        case .voiceActivity: return "vad:" + key
        default: return key
        }
    }
}

/// One family with the variant the row shows and every other packing of it.
public struct ModelFamilyGroup: Identifiable, Sendable {
    public let key: String
    public var variants: [ModelEntry]
    public var id: String { key }

    public var representative: ModelEntry { variants[0] }
    public var isUsable: Bool { variants.contains { $0.support.isInstallable } }
}

public extension ModelFamilyGroup {
    /// Groups entries into families. Within a family, usable variants come first, ordered by `rank`.
    static func group(_ entries: [ModelEntry], aliases: [String: String]? = nil, rank: (ModelEntry, ModelEntry) -> Bool) -> [ModelFamilyGroup] {
        var order: [String] = []
        var buckets: [String: [ModelEntry]] = [:]
        for entry in entries {
            let key = entry.familyKey(aliases: aliases)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(entry)
        }
        return order.map { key in
            let sorted = buckets[key]!.sorted { lhs, rhs in
                if lhs.support.isInstallable != rhs.support.isInstallable { return lhs.support.isInstallable }
                return rank(lhs, rhs)
            }
            return ModelFamilyGroup(key: key, variants: sorted)
        }
    }
}

public extension ModelEntry {
    /// The family this entry belongs to, by the curated file's aliases and patterns unless others are given.
    func familyKey(aliases: [String: String]? = nil) -> String {
        if let fixed = familyOverride { return fixed }
        let discovery = CuratedModelCatalog.document.discovery
        let patterns = (discovery.familyPatterns ?? [])
            .filter { $0.roles?.contains(role.rawValue) ?? true }
            .map { ($0.pattern, $0.family) }
        return ModelFamily.key(for: id, role: role, aliases: aliases ?? discovery.familyAliases ?? [:], patterns: patterns)
    }

    /// Short description of what tells this variant apart from its siblings: author, packing, format, size.
    func variantLabel(_ lang: AppLanguage) -> String {
        var parts: [String] = []
        if case .hfFile(let repo, _, _) = source {
            parts.append(repo.split(separator: "/").first.map(String.init) ?? repo)
        } else if !id.hasPrefix("/") && !isSystem {
            parts.append(organization)
        }
        let leaf = (id.split(separator: "/").last.map(String.init) ?? id).lowercased()
        let words = ModelFamily.joinQuantWords(leaf).split(whereSeparator: { "-_. ".contains($0) }).map(String.init)
        let packing = words.filter { ModelFamily.isPackingWord($0) || $0.range(of: #"^q\dx\d$"#, options: .regularExpression) != nil }
            .filter { !["mlx", "bin", "ggml", "onnx", "coreml", "gguf", "hf", "model"].contains($0) }
            .map { $0.replacingOccurrences(of: #"q(\d)x(\d)"#, with: "q$1_$2", options: .regularExpression) }
        if !packing.isEmpty { parts.append(packing.joined(separator: " ")) }
        parts.append(runtime.tagTitle(lang))
        if !sizeDescription.isEmpty { parts.append(sizeDescription) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Turning a repository into catalog entries

public enum DiscoveredEntryBuilder {
    /// Whether a ggml file is a Whisper model; other models packed as ggml (Parakeet, Canary) need their own engine.
    static func isWhisperFile(_ leaf: String) -> Bool {
        let other = ["parakeet", "canary", "sensevoice", "paraformer", "qwen", "voxtral", "cohere", "firered", "moonshine", "silero"]
        if other.contains(where: { leaf.contains($0) }) { return false }
        return ["tiny", "base", "small", "medium", "large", "turbo", "distil", "whisper"].contains { leaf.contains($0) }
    }

    /// Entries for one repository and role: one per ggml file for whisper.cpp roles, otherwise one.
    public static func entries(for model: HFModelSummary, role: ModelRole, judgement: ModelJudgement) -> [ModelEntry] {
        if judgement.runtime == .whisperCpp {
            let ggml = model.files.filter {
                let leaf = ($0 as NSString).lastPathComponent.lowercased()
                return leaf.hasPrefix("ggml-") && leaf.hasSuffix(".bin") && (role == .voiceActivity) == leaf.contains("silero")
                    && !ModelFamily.isGenericName(leaf)
                    && (role == .voiceActivity || isWhisperFile(leaf))
            }
            let encoders = Set(model.files.filter { $0.hasSuffix("-encoder.mlmodelc.zip") })
            return ggml.map { file in
                let stem = String(((file as NSString).lastPathComponent).dropLast(4))
                let base = stem.replacingOccurrences(of: #"-q\d+(_\d+)?$"#, with: "", options: .regularExpression)
                let encoder = encoders.first { ($0 as NSString).lastPathComponent == "\(base)-encoder.mlmodelc.zip" }
                    ?? (stem.hasPrefix("ggml-large-v3-turbo") ? encoders.first { $0.hasSuffix("ggml-large-v3-turbo-encoder.mlmodelc.zip") } : nil)
                let bytes = model.fileSizes[file] ?? 0
                let mb = Int((Double(bytes) / 1_048_576).rounded())
                let size = mb >= 1024 ? String(format: "~%.1f GB", Double(mb) / 1024) : (mb > 0 ? "~\(mb) MB" : "")
                let (minGB, recGB) = mb >= 2400 ? (16, 24) : (mb >= 800 ? (8, 16) : (4, 8))
                let title = role == .voiceActivity
                    ? stem.replacingOccurrences(of: "ggml-", with: "").replacingOccurrences(of: "silero-", with: "Silero VAD ")
                    : "Whisper " + stem.replacingOccurrences(of: "ggml-", with: "")
                var entry = ModelEntry(
                    id: (file as NSString).lastPathComponent,
                    displayName: title,
                    role: role,
                    runtime: .whisperCpp,
                    source: .hfFile(repo: model.id, file: file, companionZip: encoder),
                    sizeDescription: size,
                    description: role == .voiceActivity
                        ? "来自 \(model.id) 的语音检测文件。"
                        : "来自 \(model.id) 的 whisper.cpp 权重\(encoder != nil ? "，附带加速文件" : "")。",
                    englishDescription: role == .voiceActivity
                        ? "Voice detection file from \(model.id)."
                        : "whisper.cpp weights from \(model.id)\(encoder != nil ? ", with an accelerator file" : "").",
                    minimumMemoryGB: minGB,
                    recommendedMinMemoryGB: recGB,
                    isLiveDiscovered: true,
                    downloadsCount: model.downloads,
                    licenseNotice: ModelSupportJudge.licenseNotice(for: model)
                )
                entry.support = judgement.support
                entry.licenseName = model.license
                entry.lastModified = model.lastModified
                return entry
            }
        }

        let sizeMB = model.estimatedBytes.map { Int((Double($0) / 1_048_576).rounded()) }
        var entry = ModelCatalog.inferEntry(
            fromRepoID: model.id,
            downloads: model.downloads,
            sizeMB: sizeMB,
            role: role,
            runtime: judgement.runtime ?? role.defaultRuntime,
            isLiveDiscovered: true
        )
        let notice: String? = judgement.support == .licenseRestricted ? ModelSupportJudge.licenseNotice(for: model) : nil
        entry = entry.with(allowPatterns: judgement.allowPatterns, licenseNotice: notice)
        if sizeMB == nil && ModelParamBucket.parseBillions(from: model.leafName) == nil {
            // Nothing says how big it is; a made-up estimate would mislead.
            entry.sizeDescription = ""
        }
        if entry.parameterLabel.isEmpty, let params = model.parameterCount, params > 0 {
            entry.parameterLabel = params >= 1_000_000_000
                ? String(format: "%.1fB", Double(params) / 1e9)
                : "\(Int((Double(params) / 1e6).rounded()))M"
        }
        entry.support = judgement.support
        entry.licenseName = model.license
        entry.lastModified = model.lastModified
        entry.speechModule = judgement.speechModule
        entry.generalPurpose = judgement.generalPurpose
        (entry.description, entry.englishDescription) = factualDescription(model, runtime: judgement.runtime)
        return [entry]
    }

    /// What is known about a found model, without claims: who uploaded it, its format, license and last update.
    static func factualDescription(_ model: HFModelSummary, runtime: ModelRuntime?) -> (String, String) {
        let author = model.id.split(separator: "/").first.map(String.init) ?? model.id
        var zh = ["\(author) 上传"]
        var en = ["Uploaded by \(author)"]
        if let runtime {
            zh.append(runtime.tagTitle(.zhHans) + " 格式")
            en.append(runtime.tagTitle(.en) + " format")
        }
        if let license = model.license, !license.isEmpty, license != "local" {
            zh.append("许可证 \(license)")
            en.append("license \(license)")
        }
        if let date = model.lastModified?.prefix(10), date.count == 10 {
            zh.append("\(date) 更新")
            en.append("updated \(date)")
        }
        return (zh.joined(separator: " · "), en.joined(separator: " · "))
    }
}
