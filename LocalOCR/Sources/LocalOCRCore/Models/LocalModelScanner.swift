import Darwin
import Foundation

/// Where an installed model was found.
public enum InstalledModelLocation: String, Sendable, Hashable {
    /// `models/hub/models--org--name` (downloaded through Hugging Face).
    case hfCache
    /// A folder the user put in `models/` or `models/custom/`.
    case localFolder
    /// A version kept after an update replaced it (`models/previous/`, or `previous/` in the speech folder).
    case previousVersion
    /// A file in the speech model folder (`~/Transcribe/models`).
    case speechFolder

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .hfCache: L10n.t("下载的模型", "Downloaded", lang)
        case .localFolder: L10n.t("本地目录", "Local folder", lang)
        case .previousVersion: L10n.t("上一个版本", "Previous version", lang)
        case .speechFolder: L10n.t("语音模型目录", "Speech folder", lang)
        }
    }
}

/// A model found on disk, for any role and runtime.
public struct DiscoveredModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let role: ModelRole
    public let runtime: ModelRuntime
    public let location: InstalledModelLocation
    /// The snapshot folder (HF cache, local folder) or the model file (speech models).
    public let path: String
    public let sizeMB: Int
    /// A whisper model with its CoreML encoder next to it.
    public let hasAccelerator: Bool

    public init(
        id: String,
        displayName: String,
        role: ModelRole,
        runtime: ModelRuntime? = nil,
        location: InstalledModelLocation,
        path: String,
        sizeMB: Int,
        hasAccelerator: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.role = role
        self.runtime = runtime ?? role.defaultRuntime
        self.location = location
        self.path = path
        self.sizeMB = sizeMB
        self.hasAccelerator = hasAccelerator
    }

    public var pickerLabel: String {
        let accel = hasAccelerator ? " ⚡︎" : ""
        if sizeMB > 0 {
            return "\(displayName) (\(sizeMB) MB\(accel))"
        }
        return "\(displayName)\(accel)"
    }
}

/// Everything installed, by role.
public struct InstalledModels: Sendable, Equatable {
    public let modelsDirectory: URL
    public let customDirectory: URL
    public private(set) var byRole: [ModelRole: [DiscoveredModel]]

    public init(modelsDirectory: URL, customDirectory: URL, models: [DiscoveredModel] = []) {
        self.modelsDirectory = modelsDirectory
        self.customDirectory = customDirectory
        self.byRole = Dictionary(grouping: models, by: \.role)
    }

    public static func empty(ocrBasePath: String) -> InstalledModels {
        let base = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let models = base.appendingPathComponent("models", isDirectory: true)
        return InstalledModels(modelsDirectory: models, customDirectory: models.appendingPathComponent("custom", isDirectory: true))
    }

    public func models(for role: ModelRole) -> [DiscoveredModel] {
        byRole[role] ?? []
    }

    public func models(for capability: ModelCapability) -> [DiscoveredModel] {
        capability.roles.flatMap { models(for: $0) }
    }

    public var all: [DiscoveredModel] {
        ModelRole.allCases.flatMap { models(for: $0) }
    }

    public func model(id: String) -> DiscoveredModel? {
        let low = id.lowercased()
        return all.first { $0.id.lowercased() == low }
    }

    public func contains(id: String) -> Bool { model(id: id) != nil }

    /// Speech models live in another folder and are scanned on their own; this swaps them in.
    public func replacingSpeechModels(_ speech: [DiscoveredModel]) -> InstalledModels {
        var copy = self
        for role in ModelRole.allCases where role.storesInSpeechFolder {
            copy.byRole[role] = speech.filter { $0.role == role }
        }
        return copy
    }

    public func replacingFolderModels(with other: InstalledModels) -> InstalledModels {
        var copy = other
        for role in ModelRole.allCases where role.storesInSpeechFolder {
            copy.byRole[role] = byRole[role]
        }
        return copy
    }
}

public enum LocalModelScanner {
    private static let excludedTopFolders: Set<String> = ["hub", "custom", "blobs", ".locks", "previous", ".staging"]

    /// Folder of the versions kept after an update, next to the role's own folder.
    public static let previousFolderName = "previous"
    public static let stagingFolderName = ".staging"

    public static func scan(ocrBasePath: String) -> InstalledModels {
        let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsDir = baseURL.appendingPathComponent("models", isDirectory: true)
        let customDir = modelsDir.appendingPathComponent("custom", isDirectory: true)
        var found: [DiscoveredModel] = []

        // 1. HF cache: models/hub/models--*
        let hubDir = modelsDir.appendingPathComponent("hub", isDirectory: true)
        for entry in children(of: hubDir) where entry.lastPathComponent.hasPrefix("models--") && isDirectory(entry) {
            guard let latest = latestSnapshot(in: entry) else { continue }
            let rawName = String(entry.lastPathComponent.dropFirst("models--".count))
            let repoID = rawName.replacingOccurrences(of: "--", with: "/")
            guard let (role, runtime) = classify(at: latest, nameHint: repoID) else { continue }
            found.append(DiscoveredModel(
                id: repoID,
                displayName: repoID.split(separator: "/").last.map(String.init) ?? repoID,
                role: role,
                runtime: runtime,
                location: .hfCache,
                path: latest.path,
                sizeMB: directorySizeMB(at: entry)
            ))
        }

        // 2. Versions kept after an update: models/previous/models--org--name@abc1234
        let previousDir = modelsDir.appendingPathComponent(previousFolderName, isDirectory: true)
        for entry in children(of: previousDir) where isDirectory(entry) {
            let folder = latestSnapshot(in: entry) ?? entry
            guard ModelRuntimeAdapters.hasLoadableFiles(at: folder) else { continue }
            let raw = entry.lastPathComponent.hasPrefix("models--")
                ? String(entry.lastPathComponent.dropFirst("models--".count)).replacingOccurrences(of: "--", with: "/")
                : entry.lastPathComponent
            guard let (role, runtime) = classify(at: folder, nameHint: raw) else { continue }
            found.append(DiscoveredModel(
                id: folder.path,
                displayName: raw.split(separator: "/").last.map(String.init) ?? raw,
                role: role,
                runtime: runtime,
                location: .previousVersion,
                path: folder.path,
                sizeMB: directorySizeMB(at: entry)
            ))
        }

        // 3. Folders the user put in models/ or models/custom/
        let localCandidates = children(of: modelsDir).filter { isDirectory($0) && !excludedTopFolders.contains($0.lastPathComponent) }
            + children(of: customDir).filter { isDirectory($0) }
        for folder in localCandidates where ModelRuntimeAdapters.hasLoadableFiles(at: folder) {
            guard let (role, runtime) = classify(at: folder, nameHint: folder.lastPathComponent) else { continue }
            found.append(DiscoveredModel(
                id: folder.path,
                displayName: folder.lastPathComponent,
                role: role,
                runtime: runtime,
                location: .localFolder,
                path: folder.path,
                sizeMB: directorySizeMB(at: folder)
            ))
        }

        return InstalledModels(modelsDirectory: modelsDir, customDirectory: customDir, models: sortedByDefault(found))
    }

    /// whisper.cpp files (transcription and voice activity) in the speech model folder.
    public static func scanSpeechModels(transcribeBasePath: String) -> [DiscoveredModel] {
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsDir = baseURL.appendingPathComponent("models", isDirectory: true)
        let previousDir = modelsDir.appendingPathComponent(previousFolderName, isDirectory: true)
        let fm = FileManager.default

        var result: [DiscoveredModel] = []
        let current = children(of: modelsDir).map { ($0, false) }
        let kept = children(of: previousDir).map { ($0, true) }
        for (fileURL, isPrevious) in current + kept where fileURL.pathExtension.lowercased() == "bin" && !isDirectory(fileURL) {
            let fileName = fileURL.lastPathComponent
            let size = ((try? fm.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber)?.uint64Value ?? 0
            let sizeMB = size > 0 ? max(1, Int((Double(size) / (1024.0 * 1024.0)).rounded())) : 0
            let role: ModelRole = fileName.lowercased().contains("silero") || fileName.lowercased().contains("-vad") ? .voiceActivity : .transcribe
            result.append(DiscoveredModel(
                id: isPrevious ? fileURL.path : fileName,
                displayName: fileName,
                role: role,
                runtime: .whisperCpp,
                location: isPrevious ? .previousVersion : .speechFolder,
                path: fileURL.path,
                sizeMB: sizeMB,
                hasAccelerator: role == .transcribe && hasMatchingCoreMLEncoder(for: fileURL)
            ))
        }
        // MLX speech models: folders named after their repository ("mlx-community--Qwen3-ASR-0.6B-8bit").
        let skip: Set<String> = [previousFolderName, stagingFolderName]
        for (folder, isPrevious) in current + kept where isDirectory(folder) && !skip.contains(folder.lastPathComponent) {
            guard MLXRuntimeAdapter().accepts(fileNames: ModelRuntimeAdapters.fileNames(in: folder)) else { continue }
            let name = folder.lastPathComponent
            let repoID = SpeechModelKind.repoID(forFolder: name.components(separatedBy: "@").first ?? name)
            result.append(DiscoveredModel(
                id: isPrevious ? folder.path : repoID,
                displayName: repoID.split(separator: "/").last.map(String.init) ?? repoID,
                role: SpeechModelKind.isAligner(repoID) ? .wordTimes : .transcribe,
                runtime: .mlx,
                location: isPrevious ? .previousVersion : .speechFolder,
                path: folder.path,
                sizeMB: directorySizeMB(at: folder)
            ))
        }
        result.sort {
            let lhsDefault = ([AppSettings.defaultTranscribeModel, AppSettings.defaultWhisperModel, ModelCatalog.defaultModelID(for: .voiceActivity)].contains($0.id)) ? 0 : 1
            let rhsDefault = ([AppSettings.defaultTranscribeModel, AppSettings.defaultWhisperModel, ModelCatalog.defaultModelID(for: .voiceActivity)].contains($1.id)) ? 0 : 1
            if lhsDefault != rhsDefault { return lhsDefault < rhsDefault }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        return result
    }

    /// Both folders at once.
    public static func scanAll(ocrBasePath: String, transcribeBasePath: String) -> InstalledModels {
        scan(ocrBasePath: ocrBasePath).replacingSpeechModels(scanSpeechModels(transcribeBasePath: transcribeBasePath))
    }

    private static func sortedByDefault(_ models: [DiscoveredModel]) -> [DiscoveredModel] {
        models.sorted { lhs, rhs in
            if lhs.role != rhs.role { return lhs.role.rawValue < rhs.role.rawValue }
            let lDefault = lhs.id == ModelCatalog.defaultModelID(for: lhs.role) ? 0 : 1
            let rDefault = rhs.id == ModelCatalog.defaultModelID(for: rhs.role) ? 0 : 1
            if lDefault != rDefault { return lDefault < rDefault }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func children(of dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    /// The newest snapshot of an HF cache repo folder that holds loadable files.
    static func latestSnapshot(in repoFolder: URL) -> URL? {
        let snaps = children(of: repoFolder.appendingPathComponent("snapshots", isDirectory: true))
            .filter { isDirectory($0) && ModelRuntimeAdapters.hasLoadableFiles(at: $0) }
        return snaps.max { modDate($0) < modDate($1) }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func modDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Role and runtime of an installed folder: the catalog first, then the file format, then the name and config.
    static func classify(at dir: URL, nameHint: String) -> (ModelRole, ModelRuntime)? {
        let lowRepo = nameHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let hit = ModelCatalog.downloadableEntries.first(where: { $0.id.lowercased() == lowRepo }) {
            return (hit.role, hit.runtime)
        }
        let names = ModelRuntimeAdapters.fileNames(in: dir)
        guard let runtime = ModelRuntimeAdapters.detectRuntime(fileNames: names) else { return nil }

        var hint = lowRepo
        if let data = try? Data(contentsOf: dir.appendingPathComponent("config.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let modelType = obj["model_type"] as? String {
                hint += " " + modelType.lowercased()
            }
            if let archs = obj["architectures"] as? [String] {
                hint += " " + archs.joined(separator: " ").lowercased()
            }
        }
        if runtime == .mlx {
            if hint.contains("doclayout") || hint.contains("objectdetection") || hint.contains("layout") {
                return (.layout, .mlx)
            }
            // VL markers before general LLM family names (Qwen3-VL must be a recognizer, not a translator).
            if hint.contains("-vl") || hint.contains("_vl") || hint.contains("ocr")
                || hint.contains("vlm") || hint.contains("pixtral") || hint.contains("internvl")
                || hint.contains("vl_chat") || hint.contains("vision") {
                return (.fineOCR, .mlx)
            }
            if hint.contains("hy-mt") || hint.contains("hy_mt") || hint.contains("hunyuan")
                || hint.contains("translategemma") || hint.contains("nllb")
                || hint.contains("qwen3") || hint.contains("qwen2.5") || hint.contains("gemma-3")
                || hint.contains("gemma3") || hint.contains("llama") || hint.contains("mistral") {
                return (.translateLocal, .mlx)
            }
            return (.fineOCR, .mlx)
        }
        // Crop readers are recognized by their files (see crop_reader.py), whatever the folder is called.
        if runtime == .onnx, CropReaderFormat.detect(fileNames: names) != nil {
            return (.cropText, .onnx)
        }
        guard let role = ModelCatalog.inferRole(fromRepoID: hint, runtime: runtime) else { return nil }
        return (role, runtime)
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

    public static func performanceCoreCount() -> Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.logicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return min(12, max(2, Int(count)))
        }
        return min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    static func hasMatchingCoreMLEncoder(for modelURL: URL) -> Bool {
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
