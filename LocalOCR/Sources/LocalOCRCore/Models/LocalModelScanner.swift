import Darwin
import Foundation

public enum ModelKind: String, Sendable, Equatable {
    case vlm
    case layout
    case translation
    case comicVision
}

public struct DiscoveredModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let kind: ModelKind
    public let source: String
    public let path: String
    public let sizeMB: Int

    public init(
        id: String,
        displayName: String,
        kind: ModelKind,
        source: String,
        path: String,
        sizeMB: Int
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.source = source
        self.path = path
        self.sizeMB = sizeMB
    }

    public var pickerLabel: String {
        if sizeMB > 0 {
            return "\(displayName) (\(sizeMB) MB · \(source))"
        }
        return "\(displayName) (\(source))"
    }
}

public struct DiscoveredModels: Sendable, Equatable {
    public let modelsDirectory: URL
    public let customDirectory: URL
    public let vlmModels: [DiscoveredModel]
    public let layoutModels: [DiscoveredModel]
    public let translationModels: [DiscoveredModel]
    public let comicVisionModels: [DiscoveredModel]

    public init(
        modelsDirectory: URL,
        customDirectory: URL,
        vlmModels: [DiscoveredModel],
        layoutModels: [DiscoveredModel],
        translationModels: [DiscoveredModel] = [],
        comicVisionModels: [DiscoveredModel] = []
    ) {
        self.modelsDirectory = modelsDirectory
        self.customDirectory = customDirectory
        self.vlmModels = vlmModels
        self.layoutModels = layoutModels
        self.translationModels = translationModels
        self.comicVisionModels = comicVisionModels
    }
}

public enum LocalModelScanner {
    private static let excludedTopFolders: Set<String> = ["hub", "custom", "blobs", ".locks"]

    public static func scan(ocrBasePath: String) -> DiscoveredModels {
        let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsDir = baseURL.appendingPathComponent("models", isDirectory: true)
        let customDir = modelsDir.appendingPathComponent("custom", isDirectory: true)
        let fm = FileManager.default

        var vlm: [DiscoveredModel] = []
        var layout: [DiscoveredModel] = []
        var translation: [DiscoveredModel] = []
        var comicVision: [DiscoveredModel] = []

        // 1. Scan HuggingFace cache: models/hub/models--*
        let hubDir = modelsDir.appendingPathComponent("hub", isDirectory: true)
        if let hubEntries = try? fm.contentsOfDirectory(
            at: hubDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in hubEntries where entry.lastPathComponent.hasPrefix("models--") {
                guard isDirectory(entry) else { continue }
                let snapshotsDir = entry.appendingPathComponent("snapshots", isDirectory: true)
                guard let snaps = try? fm.contentsOfDirectory(
                    at: snapshotsDir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                let validSnaps = snaps.filter { isDirectory($0) && hasModelWeights(at: $0) }
                guard let latest = validSnaps.max(by: { modDate($0) < modDate($1) }) else { continue }

                let rawName = String(entry.lastPathComponent.dropFirst("models--".count))
                let repoID = rawName.replacingOccurrences(of: "--", with: "/")
                let displayName = repoID.split(separator: "/").last.map(String.init) ?? repoID
                let kind = classifyModel(at: latest, nameHint: repoID)
                let sizeMB = directorySizeMB(at: entry)

                let model = DiscoveredModel(
                    id: repoID,
                    displayName: displayName,
                    kind: kind,
                    source: "HF 缓存",
                    path: latest.path,
                    sizeMB: sizeMB
                )
                if kind == .layout {
                    layout.append(model)
                } else if kind == .translation {
                    translation.append(model)
                } else if kind == .comicVision {
                    comicVision.append(model)
                } else {
                    vlm.append(model)
                }
            }
        }

        // 2. Scan models/custom/* and direct subdirectories of models/*
        var localCandidates: [URL] = []
        if let topEntries = try? fm.contentsOfDirectory(
            at: modelsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in topEntries where isDirectory(child) && !excludedTopFolders.contains(child.lastPathComponent) {
                localCandidates.append(child)
            }
        }
        if let customEntries = try? fm.contentsOfDirectory(
            at: customDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in customEntries where isDirectory(child) {
                localCandidates.append(child)
            }
        }

        for folder in localCandidates where hasModelWeights(at: folder) {
            let name = folder.lastPathComponent
            let kind = classifyModel(at: folder, nameHint: name)
            let sizeMB = directorySizeMB(at: folder)
            let model = DiscoveredModel(
                id: folder.path,
                displayName: name,
                kind: kind,
                source: "本地目录",
                path: folder.path,
                sizeMB: sizeMB
            )
            if kind == .layout {
                layout.append(model)
            } else if kind == .translation {
                translation.append(model)
            } else if kind == .comicVision {
                comicVision.append(model)
            } else {
                vlm.append(model)
            }
        }

        vlm.sort { sortOrder($0, defaultID: "mlx-community/PaddleOCR-VL-1.6-5bit") < sortOrder($1, defaultID: "mlx-community/PaddleOCR-VL-1.6-5bit") }
        layout.sort { sortOrder($0, defaultID: "HashNuke/pp-doclayout-v3-mlx") < sortOrder($1, defaultID: "HashNuke/pp-doclayout-v3-mlx") }
        translation.sort { sortOrder($0, defaultID: "mlx-community/HY-MT1.5-1.8B-4bit") < sortOrder($1, defaultID: "mlx-community/HY-MT1.5-1.8B-4bit") }
        comicVision.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }

        return DiscoveredModels(
            modelsDirectory: modelsDir,
            customDirectory: customDir,
            vlmModels: vlm,
            layoutModels: layout,
            translationModels: translation,
            comicVisionModels: comicVision
        )
    }

    private static func sortOrder(_ model: DiscoveredModel, defaultID: String) -> (Int, String) {
        (model.id == defaultID ? 0 : 1, model.displayName.lowercased())
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func modDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private static func hasModelWeights(at dir: URL) -> Bool {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(atPath: dir.path) {
            if items.contains(where: {
                let low = $0.lowercased()
                return low.hasSuffix(".onnx") || low.hasSuffix(".mlpackage") || low.hasSuffix(".mlmodelc")
            }) {
                return true
            }
            let configURL = dir.appendingPathComponent("config.json")
            guard fm.fileExists(atPath: configURL.path) else { return false }
            let indexURL = dir.appendingPathComponent("model.safetensors.index.json")
            if fm.fileExists(atPath: indexURL.path) { return true }
            return items.contains { $0.hasSuffix(".safetensors") }
        }
        return false
    }

    private static func classifyModel(at dir: URL, nameHint: String) -> ModelKind {
        let lowRepo = nameHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let catalogHit = ModelCatalog.recommendedItems.first(where: { $0.id.lowercased() == lowRepo }) {
            return catalogHit.kind
        }

        let fm = FileManager.default
        let configURL = dir.appendingPathComponent("config.json")
        var hint = lowRepo
        if let items = try? fm.contentsOfDirectory(atPath: dir.path) {
            let lowItems = items.map { $0.lowercased() }
            if lowItems.contains(where: { $0.hasSuffix(".onnx") || $0.hasSuffix(".mlpackage") || $0.hasSuffix(".mlmodelc") }) {
                hint += " comic-vision"
            }
        }
        if let data = try? Data(contentsOf: configURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let modelType = obj["model_type"] as? String {
                hint += " " + modelType.lowercased()
            }
            if let archs = obj["architectures"] as? [String] {
                hint += " " + archs.joined(separator: " ").lowercased()
            }
        }
        if hint.contains("comic-text") || hint.contains("bubble-detector") || hint.contains("lama") || hint.contains("comic-vision") {
            return .comicVision
        }
        if hint.contains("doclayout") || hint.contains("objectdetection") || hint.contains("layout") {
            return .layout
        }
        // Check explicit VLM markers BEFORE general LLM family names (e.g. Qwen3-VL / Qwen2.5-VL must map to .vlm)
        if hint.contains("-vl") || hint.contains("_vl") || hint.contains("ocr")
            || hint.contains("vlm") || hint.contains("pixtral") || hint.contains("internvl")
            || hint.contains("vl_chat") || hint.contains("vision") {
            return .vlm
        }
        if hint.contains("hy-mt") || hint.contains("hy_mt") || hint.contains("hunyuan")
            || hint.contains("translategemma") || hint.contains("nllb")
            || hint.contains("qwen3") || hint.contains("qwen2.5") || hint.contains("gemma-3")
            || hint.contains("gemma3") || hint.contains("llama") || hint.contains("mistral") {
            return .translation
        }
        return .vlm
    }

    public static func findComicDetectorONNX(ocrBasePath: String) -> URL? {
        let discovered = scan(ocrBasePath: ocrBasePath).comicVisionModels
        let fm = FileManager.default
        for item in discovered {
            let folder = URL(fileURLWithPath: item.path, isDirectory: true)
            for candidate in ["detector_int8.onnx", "detector.onnx", "comic-text-detector.onnx"] {
                let url = folder.appendingPathComponent(candidate)
                if fm.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    public static func findLaMaCoreMLPackage(ocrBasePath: String) -> URL? {
        let discovered = scan(ocrBasePath: ocrBasePath).comicVisionModels
        let fm = FileManager.default
        for item in discovered {
            let folder = URL(fileURLWithPath: item.path, isDirectory: true)
            for candidate in ["LaMa.mlpackage", "LaMa.mlmodelc"] {
                let url = folder.appendingPathComponent(candidate)
                if fm.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    private static func directorySizeMB(at root: URL) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var totalBytes: UInt64 = 0
        var visitedRealPaths = Set<String>()

        for case let fileURL as URL in enumerator {
            let resolved = fileURL.resolvingSymlinksInPath()
            guard !visitedRealPaths.contains(resolved.path) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            visitedRealPaths.insert(resolved.path)
            if let attrs = try? fm.attributesOfItem(atPath: resolved.path),
               let size = attrs[.size] as? NSNumber {
                totalBytes += size.uint64Value
            }
        }
        guard totalBytes > 0 else { return 0 }
        return max(1, Int((Double(totalBytes) / (1024.0 * 1024.0)).rounded()))
    }

    public static func scanWhisperModels(transcribeBasePath: String) -> [DiscoveredWhisperModel] {
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsDir = baseURL.appendingPathComponent("models", isDirectory: true)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: modelsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result: [DiscoveredWhisperModel] = []
        for fileURL in entries where fileURL.pathExtension.lowercased() == "bin" && !isDirectory(fileURL) {
            let fileName = fileURL.lastPathComponent
            let sizeMB: Int
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? NSNumber {
                sizeMB = max(1, Int((Double(size.uint64Value) / (1024.0 * 1024.0)).rounded()))
            } else {
                sizeMB = 0
            }
            let hasCoreML = hasMatchingCoreMLEncoder(for: fileURL)
            result.append(DiscoveredWhisperModel(
                id: fileName,
                displayName: fileName,
                path: fileURL.path,
                sizeMB: sizeMB,
                hasCoreML: hasCoreML
            ))
        }
        result.sort {
            let lhsDefault = $0.id == "ggml-large-v3-turbo-q5_0.bin" ? 0 : 1
            let rhsDefault = $1.id == "ggml-large-v3-turbo-q5_0.bin" ? 0 : 1
            if lhsDefault != rhsDefault { return lhsDefault < rhsDefault }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        return result
    }

    public static func findExecutable(_ name: String, extraCandidates: [String] = []) -> String? {
        let fm = FileManager.default
        let candidates = extraCandidates + [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
            return candidate
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    public static func findWhisperCLI(transcribeBasePath: String) -> String? {
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let extra = [
            baseURL.appendingPathComponent("whisper.cpp/build/bin/whisper-cli").path,
            baseURL.appendingPathComponent("bin/whisper-cli").path,
        ]
        return findExecutable("whisper-cli", extraCandidates: extra)
    }

    private final class TermsPromptCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entry: (path: String, mtime: Date, text: String)?

        func get(path: String, mtime: Date) -> String? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry, entry.path == path, entry.mtime == mtime else { return nil }
            return entry.text
        }

        func set(path: String, mtime: Date, text: String) {
            lock.lock()
            entry = (path, mtime, text)
            lock.unlock()
        }

        func invalidate() {
            lock.lock()
            entry = nil
            lock.unlock()
        }
    }

    private static let termsCache = TermsPromptCache()

    public static func performanceCoreCount() -> Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.logicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return min(12, max(2, Int(count)))
        }
        return min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    public static func loadTermsPrompt(transcribeBasePath: String) -> String {
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let termsURL = baseURL.appendingPathComponent("terms.txt")
        let mtime = modDate(termsURL)
        if let hit = termsCache.get(path: termsURL.path, mtime: mtime) {
            return hit
        }

        guard let raw = try? String(contentsOf: termsURL, encoding: .utf8) else { return "" }
        let joined = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        termsCache.set(path: termsURL.path, mtime: mtime, text: joined)
        return joined
    }

    public static func saveTermsPrompt(_ text: String, transcribeBasePath: String) throws {
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        let termsURL = baseURL.appendingPathComponent("terms.txt")
        try text.write(to: termsURL, atomically: true, encoding: .utf8)
        termsCache.invalidate()
    }

    private static func hasMatchingCoreMLEncoder(for modelURL: URL) -> Bool {
        let stem = modelURL.deletingPathExtension().lastPathComponent
        let parent = modelURL.deletingLastPathComponent()
        let stripped = stem.replacingOccurrences(
            of: #"-q\d+(_\d+)?$"#,
            with: "",
            options: .regularExpression
        )
        var candidates = [
            parent.appendingPathComponent("\(stem)-encoder.mlmodelc"),
            parent.appendingPathComponent("\(stripped)-encoder.mlmodelc"),
        ]
        if stem.hasPrefix("ggml-large-v3-turbo") {
            candidates.append(parent.appendingPathComponent("ggml-large-v3-turbo-encoder.mlmodelc"))
        }
        return candidates.contains { isDirectory($0) }
    }
}
