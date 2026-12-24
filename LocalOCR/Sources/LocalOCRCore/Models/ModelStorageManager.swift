import Foundation

public enum ModelRemovalMode: Sendable, Equatable {
    case permanentDelete
    case moveToTrash
}

public struct ModelStorageTarget: Sendable, Equatable {
    public let displayName: String
    public let modelID: String
    public let revealURL: URL
    public let deleteRootURL: URL
    public let sizeMB: Int
    public let isHFCache: Bool
    public let isWhisper: Bool

    public init(
        displayName: String,
        modelID: String,
        revealURL: URL,
        deleteRootURL: URL,
        sizeMB: Int,
        isHFCache: Bool,
        isWhisper: Bool
    ) {
        self.displayName = displayName
        self.modelID = modelID
        self.revealURL = revealURL
        self.deleteRootURL = deleteRootURL
        self.sizeMB = sizeMB
        self.isHFCache = isHFCache
        self.isWhisper = isWhisper
    }

    public var formattedSize: String {
        if sizeMB >= 1024 {
            return String(format: "%.2f GB", Double(sizeMB) / 1024.0)
        }
        return "\(max(1, sizeMB)) MB"
    }
}

public struct ModelUninstallResult: Sendable, Equatable {
    public let modelID: String
    public let reclaimedMB: Int
    public let removedEncoder: Bool
    public let movedToTrash: Bool

    public var formattedReclaimedSize: String {
        if reclaimedMB >= 1024 {
            return String(format: "%.2f GB", Double(reclaimedMB) / 1024.0)
        }
        return "\(max(1, reclaimedMB)) MB"
    }
}

public enum ModelStorageError: LocalizedError, Sendable {
    case targetNotFound(String)
    case unsafePathOutsideModelsRoot(String)

    public var errorDescription: String? {
        switch self {
        case .targetNotFound(let id):
            return L10n.now("未在磁盘中找到模型文件：\(id)", "Model files not found on disk: \(id)")
        case .unsafePathOutsideModelsRoot(let path):
            return L10n.now("安全保护已拦截卸载操作（目标不在模型目录内）：\(path)", "Not removed: the target is outside the model folders: \(path)")
        }
    }
}

public enum ModelStorageManager {
    /// Where an installed model's files are, for any role.
    public static func resolveTarget(for model: DiscoveredModel, ocrBasePath: String, transcribeBasePath: String) -> ModelStorageTarget? {
        model.role.storesInSpeechFolder
            ? resolveWhisperTarget(for: model, transcribeBasePath: transcribeBasePath)
            : resolveTarget(for: model, ocrBasePath: ocrBasePath)
    }

    /// Deletes or trashes an installed model of any role.
    public static func uninstall(_ model: DiscoveredModel, ocrBasePath: String, transcribeBasePath: String, mode: ModelRemovalMode) throws -> ModelUninstallResult {
        model.role.storesInSpeechFolder
            ? try uninstallWhisperModel(model, transcribeBasePath: transcribeBasePath, mode: mode)
            : try uninstallModel(model, ocrBasePath: ocrBasePath, mode: mode)
    }

    public static func resolveTarget(for model: DiscoveredModel, ocrBasePath: String) -> ModelStorageTarget? {
        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsRoot = baseURL.appendingPathComponent("models", isDirectory: true).standardizedFileURL
        let hubRoot = modelsRoot.appendingPathComponent("hub", isDirectory: true).standardizedFileURL

        if model.location == .previousVersion {
            // models/previous/models--org--name@abc1234/snapshots/<sha>: delete the whole kept folder.
            let previousRoot = modelsRoot.appendingPathComponent(LocalModelScanner.previousFolderName, isDirectory: true).standardizedFileURL
            var cur = URL(fileURLWithPath: model.path, isDirectory: true).standardizedFileURL
            while cur.deletingLastPathComponent().standardizedFileURL.path != previousRoot.path && cur.path.count > previousRoot.path.count {
                cur = cur.deletingLastPathComponent().standardizedFileURL
            }
            guard isStrictChild(cur, of: previousRoot), fm.fileExists(atPath: cur.path) else { return nil }
            return ModelStorageTarget(
                displayName: model.displayName,
                modelID: model.id,
                revealURL: URL(fileURLWithPath: model.path),
                deleteRootURL: cur,
                sizeMB: model.sizeMB,
                isHFCache: false,
                isWhisper: false
            )
        }

        if model.location == .hfCache || model.path.contains("/models/hub/models--") {
            let snapURL = URL(fileURLWithPath: model.path, isDirectory: true).standardizedFileURL
            let repoCacheRoot: URL
            if let found = findHFCacheRepoRoot(from: snapURL, hubRoot: hubRoot) {
                repoCacheRoot = found
            } else {
                let encoded = "models--" + model.id.replacingOccurrences(of: "/", with: "--")
                repoCacheRoot = hubRoot.appendingPathComponent(encoded, isDirectory: true).standardizedFileURL
            }
            guard isStrictChild(repoCacheRoot, of: hubRoot),
                  fm.fileExists(atPath: repoCacheRoot.path) else {
                return nil
            }
            let revealURL = fm.fileExists(atPath: snapURL.path) ? snapURL : repoCacheRoot
            return ModelStorageTarget(
                displayName: model.displayName,
                modelID: model.id,
                revealURL: revealURL,
                deleteRootURL: repoCacheRoot,
                sizeMB: model.sizeMB,
                isHFCache: true,
                isWhisper: false
            )
        }

        let localURL = URL(fileURLWithPath: model.path, isDirectory: true).standardizedFileURL
        let customRoot = modelsRoot.appendingPathComponent("custom", isDirectory: true).standardizedFileURL
        guard isStrictChild(localURL, of: modelsRoot),
              localURL.path != customRoot.path,
              localURL.path != hubRoot.path,
              fm.fileExists(atPath: localURL.path) else {
            return nil
        }

        return ModelStorageTarget(
            displayName: model.displayName,
            modelID: model.id,
            revealURL: localURL,
            deleteRootURL: localURL,
            sizeMB: model.sizeMB,
            isHFCache: false,
            isWhisper: false
        )
    }

    public static func resolveWhisperTarget(for model: DiscoveredModel, transcribeBasePath: String) -> ModelStorageTarget? {
        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let whisperRoot = baseURL.appendingPathComponent("models", isDirectory: true).standardizedFileURL
        let binURL = URL(fileURLWithPath: model.path, isDirectory: false).standardizedFileURL

        guard isStrictChild(binURL, of: whisperRoot),
              fm.fileExists(atPath: binURL.path) else {
            return nil
        }

        return ModelStorageTarget(
            displayName: model.displayName,
            modelID: model.id,
            revealURL: binURL,
            deleteRootURL: binURL,
            sizeMB: model.sizeMB,
            isHFCache: false,
            isWhisper: true
        )
    }

    /// Safely uninstalls an MLX/CoreML/Custom model, including cleaning unreferenced shared HF Xet/hub blobs.
    public static func uninstallModel(
        _ model: DiscoveredModel,
        ocrBasePath: String,
        mode: ModelRemovalMode
    ) throws -> ModelUninstallResult {
        guard let target = resolveTarget(for: model, ocrBasePath: ocrBasePath) else {
            throw ModelStorageError.targetNotFound(model.id)
        }

        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let modelsRoot = baseURL.appendingPathComponent("models", isDirectory: true).standardizedFileURL
        let hubRoot = modelsRoot.appendingPathComponent("hub", isDirectory: true).standardizedFileURL

        guard isStrictChild(target.deleteRootURL, of: modelsRoot) else {
            throw ModelStorageError.unsafePathOutsideModelsRoot(target.deleteRootURL.path)
        }

        let centralBlobsRoot = hubRoot.appendingPathComponent("blobs", isDirectory: true).standardizedFileURL
        let locksDir = hubRoot.appendingPathComponent(".locks", isDirectory: true).standardizedFileURL

        // 1. Collect any shared central blob files (Xet/HF cache) referenced by this repo before deletion.
        var candidateSharedBlobs: Set<String> = []
        if target.isHFCache {
            candidateSharedBlobs = referencedCentralBlobPaths(inside: target.deleteRootURL, centralBlobsRoot: centralBlobsRoot)
        }

        var reclaimedBytes: UInt64 = recursiveAllocatedBytes(at: target.deleteRootURL, followSymlinks: false)

        // 2. Remove or trash the model directory itself
        try removeItem(target.deleteRootURL, mode: mode)

        if target.isHFCache {
            let repoLockDir = locksDir.appendingPathComponent(target.deleteRootURL.lastPathComponent, isDirectory: true)
            if fm.fileExists(atPath: repoLockDir.path) {
                try? fm.removeItem(at: repoLockDir)
            }

            // 3. Garbage-collect only blobs that are NOT referenced by any surviving models--* repository
            if !candidateSharedBlobs.isEmpty {
                var survivingRefs = Set<String>()
                if let entries = try? fm.contentsOfDirectory(at: hubRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                    for entry in entries where entry.lastPathComponent.hasPrefix("models--") {
                        survivingRefs.formUnion(referencedCentralBlobPaths(inside: entry, centralBlobsRoot: centralBlobsRoot))
                    }
                }

                let unreferenced = candidateSharedBlobs.subtracting(survivingRefs)
                for blobPath in unreferenced {
                    let blobURL = URL(fileURLWithPath: blobPath, isDirectory: false)
                    guard isStrictChild(blobURL, of: centralBlobsRoot),
                          fm.fileExists(atPath: blobURL.path) else { continue }
                    reclaimedBytes += singleFileBytes(at: blobURL)
                    try? removeItem(blobURL, mode: mode)
                    cleanupEmptyParentDirs(startingAt: blobURL.deletingLastPathComponent(), stopAt: centralBlobsRoot)
                }
            }
        }

        let reclaimedMB = max(model.sizeMB, Int((Double(reclaimedBytes) / (1024.0 * 1024.0)).rounded()))
        return ModelUninstallResult(
            modelID: model.id,
            reclaimedMB: reclaimedMB,
            removedEncoder: false,
            movedToTrash: mode == .moveToTrash
        )
    }

    /// Safely uninstalls a Whisper `.bin` model and cleans up its CoreML ANE encoder if no sibling quant shares it.
    public static func uninstallWhisperModel(
        _ model: DiscoveredModel,
        transcribeBasePath: String,
        mode: ModelRemovalMode
    ) throws -> ModelUninstallResult {
        guard let target = resolveWhisperTarget(for: model, transcribeBasePath: transcribeBasePath) else {
            throw ModelStorageError.targetNotFound(model.id)
        }

        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let whisperRoot = baseURL.appendingPathComponent("models", isDirectory: true).standardizedFileURL

        guard isStrictChild(target.deleteRootURL, of: whisperRoot) else {
            throw ModelStorageError.unsafePathOutsideModelsRoot(target.deleteRootURL.path)
        }

        var isDir: ObjCBool = false
        fm.fileExists(atPath: target.deleteRootURL.path, isDirectory: &isDir)
        var reclaimedBytes = isDir.boolValue ? recursiveAllocatedBytes(at: target.deleteRootURL, followSymlinks: false) : singleFileBytes(at: target.deleteRootURL)
        try removeItem(target.deleteRootURL, mode: mode)

        var removedEncoder = false
        if let encoderDir = matchingCoreMLEncoderDirectory(for: target.deleteRootURL) {
            let remainingBins = (try? fm.contentsOfDirectory(at: whisperRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?
                .filter { $0.pathExtension.lowercased() == "bin" } ?? []
            let stillInUse = remainingBins.contains { matchingCoreMLEncoderDirectory(for: $0)?.standardizedFileURL.path == encoderDir.standardizedFileURL.path }
            if !stillInUse, fm.fileExists(atPath: encoderDir.path), isStrictChild(encoderDir, of: whisperRoot) {
                reclaimedBytes += recursiveAllocatedBytes(at: encoderDir, followSymlinks: false)
                try? removeItem(encoderDir, mode: mode)
                removedEncoder = true
            }
        }

        let reclaimedMB = max(1, Int((Double(reclaimedBytes) / (1024.0 * 1024.0)).rounded()))
        return ModelUninstallResult(
            modelID: model.id,
            reclaimedMB: reclaimedMB,
            removedEncoder: removedEncoder,
            movedToTrash: mode == .moveToTrash
        )
    }

    // MARK: - Helpers

    private static func removeItem(_ url: URL, mode: ModelRemovalMode) throws {
        let fm = FileManager.default
        switch mode {
        case .permanentDelete:
            try fm.removeItem(at: url)
        case .moveToTrash:
            var trashed: NSURL?
            do {
                try fm.trashItem(at: url, resultingItemURL: &trashed)
            } catch {
                // Fallback if a volume does not support Trash
                try fm.removeItem(at: url)
            }
        }
    }

    private static func findHFCacheRepoRoot(from url: URL, hubRoot: URL) -> URL? {
        var cur = url.standardizedFileURL
        while cur.path != "/" && cur.path.count > hubRoot.path.count {
            let parent = cur.deletingLastPathComponent().standardizedFileURL
            if parent.path == hubRoot.path && cur.lastPathComponent.hasPrefix("models--") {
                return cur
            }
            cur = parent
        }
        return nil
    }

    private static func isStrictChild(_ candidate: URL, of root: URL) -> Bool {
        let candPath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candPath.hasPrefix(prefix) && candPath != rootPath
    }

    private static func referencedCentralBlobPaths(inside repoRoot: URL, centralBlobsRoot: URL) -> Set<String> {
        let fm = FileManager.default
        let centralPrefix = centralBlobsRoot.resolvingSymlinksInPath().path + "/"
        var refs = Set<String>()

        guard let enumerator = fm.enumerator(
            at: repoRoot,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return refs
        }

        for case let itemURL as URL in enumerator {
            let resolved = itemURL.resolvingSymlinksInPath().standardizedFileURL
            if resolved.path.hasPrefix(centralPrefix) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue {
                    refs.insert(resolved.path)
                }
            }
        }
        return refs
    }

    private static func matchingCoreMLEncoderDirectory(for binURL: URL) -> URL? {
        let fm = FileManager.default
        let stem = binURL.deletingPathExtension().lastPathComponent
        let parent = binURL.deletingLastPathComponent()
        let stripped = stem.replacingOccurrences(of: #"-q\d+(_\d+)?$"#, with: "", options: .regularExpression)
        var candidates = [
            parent.appendingPathComponent("\(stem)-encoder.mlmodelc", isDirectory: true),
            parent.appendingPathComponent("\(stripped)-encoder.mlmodelc", isDirectory: true),
        ]
        if stem.hasPrefix("ggml-large-v3-turbo") {
            candidates.append(parent.appendingPathComponent("ggml-large-v3-turbo-encoder.mlmodelc", isDirectory: true))
        }
        for c in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: c.path, isDirectory: &isDir), isDir.boolValue {
                return c
            }
        }
        return nil
    }

    private static func singleFileBytes(at url: URL) -> UInt64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.uint64Value
    }

    private static func recursiveAllocatedBytes(at root: URL, followSymlinks: Bool) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return singleFileBytes(at: root)
        }
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: UInt64 = 0
        var seen = Set<String>()
        for case let fileURL as URL in enumerator {
            let target = followSymlinks ? fileURL.resolvingSymlinksInPath() : fileURL
            guard !seen.contains(target.path) else { continue }
            var dirFlag: ObjCBool = false
            if !followSymlinks {
                if let vals = try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]), vals.isSymbolicLink == true {
                    continue
                }
            }
            guard fm.fileExists(atPath: target.path, isDirectory: &dirFlag), !dirFlag.boolValue else { continue }
            seen.insert(target.path)
            total += singleFileBytes(at: target)
        }
        return total
    }

    private static func cleanupEmptyParentDirs(startingAt dir: URL, stopAt root: URL) {
        let fm = FileManager.default
        let stopPath = root.standardizedFileURL.path
        var cur = dir.standardizedFileURL
        while cur.path != stopPath && cur.path.hasPrefix(stopPath + "/") {
            let contents = (try? fm.contentsOfDirectory(atPath: cur.path)) ?? []
            if contents.isEmpty {
                try? fm.removeItem(at: cur)
                cur = cur.deletingLastPathComponent().standardizedFileURL
            } else {
                break
            }
        }
    }
}
