import Foundation
import Observation

private struct HFLiveModelEntry: Decodable, Sendable {
    let id: String
    let downloads: Int?
}

private struct HFRepoTreeEntry: Decodable, Sendable {
    let path: String
    let size: Int64?
}

private struct HFLiveQuerySpec: Sendable {
    let search: String
    let author: String?
    let limit: Int
    let category: ModelDownloadCategory
    let preferredKind: ModelKind
}

@MainActor
@Observable
public final class ModelCatalogDiscoveryService {
    public private(set) var liveItems: [CatalogModelItem] = []
    public private(set) var liveWhisperItems: [WhisperCatalogItem] = []
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshedAt: Date?
    public private(set) var lastStatusMessage: String?
    public private(set) var lastError: String?

    public init() {}

    public func refreshLiveCatalog(
        useMirror: Bool,
        installedOCR: DiscoveredModels,
        installedWhisper: [DiscoveredWhisperModel],
        updateChecker: ModelUpdateChecker,
        settings: AppSettings
    ) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastError = nil
        let lang = settings.appLanguage
        lastStatusMessage = L10n.t("正在从 HuggingFace 获取最新模型清单并检查直系升级…", "Refreshing live HuggingFace catalog & lineage updates…", lang)
        defer { isRefreshing = false }

        let endpointBase = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        let queries: [HFLiveQuerySpec] = [
            // Document OCR
            HFLiveQuerySpec(search: "PaddleOCR-VL", author: "mlx-community", limit: 20, category: .ocr, preferredKind: .vlm),
            HFLiveQuerySpec(search: "PaddleOCR-VL", author: "PaddlePaddle", limit: 10, category: .ocr, preferredKind: .vlm),
            HFLiveQuerySpec(search: "DeepSeek-OCR", author: "mlx-community", limit: 20, category: .ocr, preferredKind: .vlm),
            HFLiveQuerySpec(search: "GLM-OCR", author: "mlx-community", limit: 15, category: .ocr, preferredKind: .vlm),
            HFLiveQuerySpec(search: "Qwen3-VL", author: "mlx-community", limit: 25, category: .ocr, preferredKind: .vlm),
            HFLiveQuerySpec(search: "Qwen2.5-VL", author: "mlx-community", limit: 20, category: .ocr, preferredKind: .vlm),
            HFLiveQuerySpec(search: "pp-doclayout", author: nil, limit: 10, category: .ocr, preferredKind: .layout),

            // Local Translation (including Hy-MT2, HY-MT1.5, TranslateGemma, Qwen3, Gemma-3)
            HFLiveQuerySpec(search: "Hy-MT2", author: "mlx-community", limit: 20, category: .translation, preferredKind: .translation),
            HFLiveQuerySpec(search: "HY-MT1.5", author: "mlx-community", limit: 20, category: .translation, preferredKind: .translation),
            HFLiveQuerySpec(search: "translategemma", author: "mlx-community", limit: 20, category: .translation, preferredKind: .translation),
            HFLiveQuerySpec(search: "Qwen3-", author: "mlx-community", limit: 30, category: .translation, preferredKind: .translation),
            HFLiveQuerySpec(search: "gemma-3-", author: "mlx-community", limit: 20, category: .translation, preferredKind: .translation),

            // Manga Vision
            HFLiveQuerySpec(search: "comic-text", author: nil, limit: 10, category: .manga, preferredKind: .comicVision),
            HFLiveQuerySpec(search: "LaMa-CoreML", author: nil, limit: 10, category: .manga, preferredKind: .comicVision),
        ]

        async let fetchedModelsTask: ([CatalogModelItem], Int) = fetchLiveHFModels(endpointBase: endpointBase, queries: queries)
        async let fetchedWhisperTask: [WhisperCatalogItem] = fetchLiveWhisperModels(endpointBase: endpointBase)
        async let updatesTask: Void = updateChecker.checkForUpdates(
            installedOCR: installedOCR,
            installedWhisper: installedWhisper,
            settings: settings,
            force: true
        )

        let ((models, failedQueries), whispers, _) = await (fetchedModelsTask, fetchedWhisperTask, updatesTask)

        if !models.isEmpty {
            liveItems = models
        }
        if !whispers.isEmpty {
            liveWhisperItems = whispers
        }
        lastRefreshedAt = Date()

        if models.isEmpty && whispers.isEmpty && failedQueries > 0 {
            lastError = L10n.t("无法连接到 \(endpointBase)，请检查网络或切换国内镜像", "Failed to reach \(endpointBase). Check network or toggle mirror.", lang)
            lastStatusMessage = lastError
        } else {
            let totalLive = models.count + whispers.count
            let upgradeSuffix: String
            if updateChecker.availableUpgrades.isEmpty {
                upgradeSuffix = L10n.t("已安装模型均为最新", "installed models up to date", lang)
            } else {
                upgradeSuffix = L10n.t("发现 \(updateChecker.availableUpgrades.count) 个直系可升级", "\(updateChecker.availableUpgrades.count) lineage upgrade(s)", lang)
            }
            lastStatusMessage = L10n.t(
                "已同步 \(totalLive) 个在线模型 · \(upgradeSuffix)",
                "Synced \(totalLive) online models · \(upgradeSuffix)",
                lang
            )
        }
    }

    private func fetchLiveHFModels(endpointBase: String, queries: [HFLiveQuerySpec]) async -> ([CatalogModelItem], Int) {
        var collected: [String: CatalogModelItem] = [:]
        var failures = 0

        await withTaskGroup(of: (HFLiveQuerySpec, [HFLiveModelEntry]?).self) { group in
            for spec in queries {
                group.addTask {
                    let entries = await Self.queryHFSearch(endpointBase: endpointBase, spec: spec)
                    return (spec, entries)
                }
            }

            for await (spec, maybeEntries) in group {
                guard let entries = maybeEntries else {
                    failures += 1
                    continue
                }
                for entry in entries where Self.shouldIncludeLiveModel(repoID: entry.id, downloads: entry.downloads, preferredKind: spec.preferredKind) {
                    let key = entry.id.lowercased()
                    let item = ModelCatalog.inferCatalogItem(
                        fromRepoID: entry.id,
                        downloads: entry.downloads,
                        preferredKind: spec.preferredKind,
                        isLiveDiscovered: true
                    )
                    if let existing = collected[key] {
                        if (item.downloadsCount ?? 0) > (existing.downloadsCount ?? 0) {
                            collected[key] = item
                        }
                    } else {
                        collected[key] = item
                    }
                }
            }
        }

        let sorted = collected.values.sorted {
            ($0.downloadsCount ?? 0) > ($1.downloadsCount ?? 0)
        }
        return (sorted, failures)
    }

    private func fetchLiveWhisperModels(endpointBase: String) async -> [WhisperCatalogItem] {
        guard let url = URL(string: "\(endpointBase)/api/models/ggerganov/whisper.cpp/tree/main") else {
            return []
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let tree = try? JSONDecoder().decode([HFRepoTreeEntry].self, from: data) else {
            return []
        }

        let encoderZips = Set(tree.map(\.path).filter { $0.hasSuffix("-encoder.mlmodelc.zip") })
        var items: [WhisperCatalogItem] = []

        for entry in tree where entry.path.hasPrefix("ggml-") && entry.path.hasSuffix(".bin") {
            let fileName = entry.path
            let stem = String(fileName.dropLast(4))
            let strippedStem = stem.replacingOccurrences(of: #"-q\d+(_\d+)?$"#, with: "", options: .regularExpression)
            let encoderCandidate = "\(strippedStem)-encoder.mlmodelc.zip"
            let matchedEncoder: String?
            if encoderZips.contains(encoderCandidate) {
                matchedEncoder = encoderCandidate
            } else if stem.hasPrefix("ggml-large-v3-turbo"), encoderZips.contains("ggml-large-v3-turbo-encoder.mlmodelc.zip") {
                matchedEncoder = "ggml-large-v3-turbo-encoder.mlmodelc.zip"
            } else {
                matchedEncoder = nil
            }

            let sizeMB = Int(((Double(entry.size ?? 0)) / (1024.0 * 1024.0)).rounded())
            let sizeText: String = {
                if sizeMB >= 1024 {
                    let gb = String(format: "%.1f GB", Double(sizeMB) / 1024.0)
                    return matchedEncoder != nil ? "~\(gb) + ANE" : "~\(gb)"
                } else if sizeMB > 0 {
                    return matchedEncoder != nil ? "~\(sizeMB) MB + ANE" : "~\(sizeMB) MB"
                }
                return matchedEncoder != nil ? "HF + ANE" : "HF"
            }()

            let (minRAM, recRAM): (Int, Int) = {
                if sizeMB >= 2400 { return (16, 24) }
                if sizeMB >= 800 { return (8, 16) }
                return (4, 8)
            }()

            let shortTitle = "Whisper " + stem.replacingOccurrences(of: "ggml-", with: "")
            items.append(WhisperCatalogItem(
                id: fileName,
                displayName: shortTitle,
                englishDisplayName: shortTitle,
                encoderZipName: matchedEncoder,
                sizeDescription: sizeText,
                description: "来自 ggerganov/whisper.cpp 官方仓库的 ggml 权重\(matchedEncoder != nil ? "（含 CoreML ANE 编码器）" : "")。",
                englishDescription: "Official ggerganov/whisper.cpp weights\(matchedEncoder != nil ? " with CoreML ANE encoder" : "").",
                minimumMemoryGB: minRAM,
                recommendedMinMemoryGB: recRAM
            ))
        }

        return items.sorted { $0.id < $1.id }
    }

    private nonisolated static func queryHFSearch(endpointBase: String, spec: HFLiveQuerySpec) async -> [HFLiveModelEntry]? {
        var comps = URLComponents(string: "\(endpointBase)/api/models")
        var items = [
            URLQueryItem(name: "search", value: spec.search),
            URLQueryItem(name: "limit", value: String(spec.limit)),
            URLQueryItem(name: "sort", value: "downloads"),
            URLQueryItem(name: "direction", value: "-1"),
        ]
        if let author = spec.author, !author.isEmpty {
            items.append(URLQueryItem(name: "author", value: author))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode([HFLiveModelEntry].self, from: data)
    }

    nonisolated static func shouldIncludeLiveModel(repoID: String, downloads: Int?, preferredKind: ModelKind) -> Bool {
        let low = repoID.lowercased()
        // Exclude irrelevant variants that clutter OCR/MT lists
        let blockedTokens = ["abliterated", "gguf", "awq", "gptq", "exl2", "fp8", "heretic", "uncensored", "base-4bit", "base-8bit"]
        if blockedTokens.contains(where: { low.contains($0) }) {
            return false
        }
        // Keep VLM vs LLM cleanly separated even under general queries
        if preferredKind == .translation {
            if low.contains("-vl") || low.contains("_vl") || low.contains("-ocr") || low.contains("vision") || low.contains("coder") || low.contains("embedding") || low.contains("reranker") {
                return false
            }
            if low.hasPrefix("mlx-community/qwen3-") {
                let validMT = low.contains("4bit") || low.contains("8bit")
                if !validMT || low.contains("thinking") && (downloads ?? 0) < 500 {
                    return false
                }
            }
        } else if preferredKind == .vlm {
            let looksOCRorVLM = low.contains("ocr") || low.contains("-vl") || low.contains("_vl")
            if !looksOCRorVLM { return false }
            if low.contains("mxfp4") || low.contains("fp4") || low.contains("thinking") {
                return false
            }
        } else if preferredKind == .comicVision {
            let allowed = low.contains("comic-text-and-bubble-detector") || low.contains("lama-coreml")
            if !allowed { return false }
        }
        if let downloads, downloads < 5 {
            return false
        }
        return true
    }
}
