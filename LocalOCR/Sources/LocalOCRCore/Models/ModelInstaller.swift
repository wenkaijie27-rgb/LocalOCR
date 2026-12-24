import Foundation
import Observation

/// Folders the installer works in. Staging sits next to each final folder (same volume), so the last
/// step is a rename and a half-finished download never shows up as an installed model.
public struct ModelInstallPaths: Sendable, Equatable {
    public let ocrBase: URL
    public let modelsDir: URL
    public let speechModelsDir: URL

    public init(ocrBasePath: String, transcribeBasePath: String) {
        ocrBase = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        modelsDir = ocrBase.appendingPathComponent("models", isDirectory: true)
        speechModelsDir = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
    }

    @MainActor
    public init(settings: AppSettings) {
        self.init(ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath)
    }

    public var hubDir: URL { modelsDir.appendingPathComponent("hub", isDirectory: true) }

    public func finalDir(for role: ModelRole) -> URL {
        role.storesInSpeechFolder ? speechModelsDir : hubDir
    }

    public func previousDir(for role: ModelRole) -> URL {
        (role.storesInSpeechFolder ? speechModelsDir : modelsDir).appendingPathComponent(LocalModelScanner.previousFolderName, isDirectory: true)
    }

    public func stagingRoot(for role: ModelRole) -> URL {
        (role.storesInSpeechFolder ? speechModelsDir : modelsDir).appendingPathComponent(LocalModelScanner.stagingFolderName, isDirectory: true)
    }
}

public enum ModelInstallOutcome: Equatable, Sendable {
    /// Downloaded, checked and in place. `keptPreviousPath` is the copy an update replaced, kept as "上一个版本".
    case installed(id: String, path: URL, keptPreviousPath: URL?)
    case unsupportedFormat(String)
    case downloadFailed(String)
    /// The model loaded badly or could not run the sample: nothing changed, the old selection stays.
    case smokeTestFailed(String)
    case cancelled

    public var isSuccess: Bool {
        if case .installed = self { return true }
        return false
    }

    public func localizedMessage(name: String, _ lang: AppLanguage) -> String {
        switch self {
        case .installed: L10n.t("\(name) 已安装并通过试运行", "\(name) installed and tested", lang)
        case .unsupportedFormat(let why): L10n.t("本 App 暂不支持这种格式：\(why)", "This format is not supported yet: \(why)", lang)
        case .downloadFailed(let why): L10n.t("\(name) 下载失败：\(why)", "\(name) download failed: \(why)", lang)
        case .smokeTestFailed(let why): L10n.t("\(name) 试运行没通过，仍用原来的模型：\(why)", "\(name) failed its test run; keeping the current model: \(why)", lang)
        case .cancelled: L10n.t("已取消", "Cancelled", lang)
        }
    }
}

/// When a finished install becomes the role's model.
public enum ModelActivationPolicy: Sendable {
    case always
    /// Only if the role's current model is missing (a fresh install should be usable right away).
    case ifCurrentUnavailable
    case never
}

/// Gets a model's files into a staging folder.
public protocol ModelFetching: Sendable {
    /// Downloads `entry` into `staging` and returns the staged model (snapshot folder or file).
    func fetch(
        _ entry: ModelEntry,
        into staging: URL,
        paths: ModelInstallPaths,
        useMirror: Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL
}

public struct ModelFetchError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Downloads from Hugging Face: whole repositories through `download_model.py` (HF cache layout), single
/// files (whisper.cpp) over HTTPS.
public struct HuggingFaceModelFetcher: ModelFetching {
    public init() {}

    public func fetch(
        _ entry: ModelEntry,
        into staging: URL,
        paths: ModelInstallPaths,
        useMirror: Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL {
        let host = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        switch entry.source {
        case .system:
            throw ModelFetchError(L10n.now("系统自带，不需要下载", "Built into macOS; no download needed"))
        case .hfFile(let repo, let file, let companionZip):
            let target = staging.appendingPathComponent(file)
            guard let remote = URL(string: "\(host)/\(repo)/resolve/main/\(file)") else { throw ModelFetchError(L10n.now("地址无效", "Invalid address")) }
            try await FileDownloader.download(from: remote, to: target) { progress($0 * (companionZip == nil ? 1 : 0.85), file) }
            if let companionZip, let zipURL = URL(string: "\(host)/\(repo)/resolve/main/\(companionZip)") {
                // The CoreML encoder only speeds whisper up; a failure here is not a failed install.
                let zip = staging.appendingPathComponent(companionZip)
                if (try? await FileDownloader.download(from: zipURL, to: zip, onFraction: { progress(0.85 + $0 * 0.15, companionZip) })) != nil {
                    _ = await ProcessRunner.run(executable: "/usr/bin/ditto", arguments: ["-xk", zip.path, staging.path], timeout: 600)
                    try? FileManager.default.removeItem(at: zip)
                }
            }
            return target
        case .hfRepo:
            let python = paths.ocrBase.appendingPathComponent(".venv/bin/python")
            let script = paths.ocrBase.appendingPathComponent("download_model.py")
            guard FileManager.default.isExecutableFile(atPath: python.path), FileManager.default.fileExists(atPath: script.path) else {
                throw ModelFetchError(L10n.now("未找到 Python 环境或 download_model.py", "Python environment or download_model.py not found"))
            }
            var args = [script.path, entry.id, "--models-dir", staging.path]
            if useMirror { args.append("--mirror") }
            for pattern in entry.allowPatterns where !pattern.isEmpty {
                args += ["--allow-pattern", pattern]
            }
            if let rev = entry.pinnedRevision { args += ["--revision", rev] }
            for (file, hash) in entry.fileHashes.sorted(by: { $0.key < $1.key }) { args += ["--expect-sha256", "\(file)=\(hash)"] }
            for extra in entry.extraFiles { args += ["--extra-file", "\(extra.repo)@\(extra.revision):\(extra.file)=\(extra.sha256)"] }
            let exit = try await StreamingProcess.run(executable: python.path, arguments: args) { line in
                guard let data = line.data(using: .utf8),
                      let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                let file = (event["file"] as? String).map { ($0 as NSString).lastPathComponent } ?? ""
                if let pct = event["percent"] as? Double {
                    progress(min(1, max(0, pct)), file)
                }
            }
            guard exit.code == 0 else {
                throw ModelFetchError(exit.lastError ?? L10n.now("下载 \(entry.id) 失败 (exit \(exit.code))", "Downloading \(entry.id) failed (exit \(exit.code))"))
            }
            let repoFolder = staging.appendingPathComponent("hub/models--" + entry.id.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
            guard let snapshot = LocalModelScanner.latestSnapshot(in: repoFolder) else {
                throw ModelFetchError(L10n.now("下载完成但没有找到可加载的文件", "Downloaded, but no loadable file was found"))
            }
            return snapshot
        }
    }
}

/// Models that downloaded but failed their test run on this Mac. The list shows them as not supported, with
/// the reason, instead of offering the same download again; a later successful install clears the record.
public enum ModelTrialRecord {
    static let key = "localocr.failedModelTrials"

    public static func failure(for id: String, defaults: UserDefaults = .standard) -> String? {
        (defaults.dictionary(forKey: key) as? [String: String])?[id.lowercased()]
    }

    public static func recordFailure(id: String, reason: String, defaults: UserDefaults = .standard) {
        var all = (defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[id.lowercased()] = String(reason.prefix(200))
        defaults.set(all, forKey: key)
    }

    public static func clear(id: String, defaults: UserDefaults = .standard) {
        var all = (defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
        guard all.removeValue(forKey: id.lowercased()) != nil else { return }
        defaults.set(all, forKey: key)
    }

    /// The entry as the list shows it: not supported, with the reason, when it failed here and is not installed.
    public static func applied(to entry: ModelEntry, installed: Bool, defaults: UserDefaults = .standard) -> ModelEntry {
        guard !installed, entry.support.isInstallable, let why = failure(for: entry.id, defaults: defaults) else { return entry }
        var copy = entry
        copy.support = .unsupported(zh: "在本机试运行没通过：\(why)", en: "Failed its test run on this Mac: \(why)")
        return copy
    }
}

/// Copies a model file or folder from this Mac into the staging folder, in the same layout a download has,
/// so a model the user brings goes through the same check and rollback as a downloaded one.
public struct LocalModelFetcher: ModelFetching {
    public let source: URL

    public init(source: URL) { self.source = source }

    /// The id a model brought from disk gets: "local/<name>".
    public static func localID(for url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let safe = stem.replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        return "local/" + (safe.isEmpty ? "model" : safe)
    }

    public func fetch(
        _ entry: ModelEntry,
        into staging: URL,
        paths: ModelInstallPaths,
        useMirror: Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL {
        let fm = FileManager.default
        progress(0.1, source.lastPathComponent)
        if entry.role.storesInSpeechFolder {
            let target = staging.appendingPathComponent(source.lastPathComponent)
            try fm.copyItem(at: source, to: target)
            progress(1, source.lastPathComponent)
            return target
        }
        let name = entry.id.split(separator: "/").last.map(String.init) ?? "model"
        let snapshot = staging.appendingPathComponent("hub/models--local--\(name)/snapshots/local", isDirectory: true)
        try fm.createDirectory(at: snapshot.deletingLastPathComponent(), withIntermediateDirectories: true)
        var isDir: ObjCBool = false
        fm.fileExists(atPath: source.path, isDirectory: &isDir)
        let bundle = ["mlpackage", "mlmodelc"].contains(source.pathExtension.lowercased())
        if isDir.boolValue && !bundle {
            try fm.copyItem(at: source, to: snapshot)
        } else {
            try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: snapshot.appendingPathComponent(source.lastPathComponent))
        }
        progress(1, source.lastPathComponent)
        return snapshot
    }
}

/// Stage → check → commit, with nothing touched on failure. Pure file work, no app state, so it is
/// tested with a fake fetcher and a fake smoke test.
public enum ModelInstallPipeline {
    /// Reported instead of a file name while the downloaded model is being tried out.
    static let testRunStep = "test-run"

    public static func run(
        _ entry: ModelEntry,
        paths: ModelInstallPaths,
        fetcher: any ModelFetching,
        useMirror: Bool,
        smokeTest: @escaping @Sendable (URL) async -> ModelCheckResult,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async -> ModelInstallOutcome {
        guard !entry.isSystem else { return .unsupportedFormat(L10n.now("系统自带", "Built into macOS")) }
        guard entry.role.runtimes.contains(entry.runtime), ModelRuntimeAdapters.adapter(for: entry.runtime) != nil else {
            return .unsupportedFormat(entry.runtime.tagTitle(L10n.currentLanguage))
        }
        let fm = FileManager.default
        let staging = paths.stagingRoot(for: entry.role).appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            return .downloadFailed(error.localizedDescription)
        }

        let staged: URL
        do {
            staged = try await fetcher.fetch(entry, into: staging, paths: paths, useMirror: useMirror) { frac, file in
                progress(frac * 0.9, file)
            }
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled ? .cancelled : .downloadFailed(error.localizedDescription)
        }
        if Task.isCancelled { return .cancelled }

        progress(0.9, testRunStep)
        let check = await smokeTest(staged)
        if Task.isCancelled { return .cancelled }
        guard check.ok else { return .smokeTestFailed(check.message ?? L10n.now("未知原因", "unknown reason")) }

        do {
            let (final, kept) = try commit(entry, staged: staged, staging: staging, paths: paths)
            progress(1, "")
            return .installed(id: entry.id, path: final, keptPreviousPath: kept)
        } catch {
            return .downloadFailed(error.localizedDescription)
        }
    }

    /// Moves the staged model into place. An existing copy of the same model is moved to the role's
    /// `previous/` folder first and returned, so it can still be selected or deleted.
    static func commit(_ entry: ModelEntry, staged: URL, staging: URL, paths: ModelInstallPaths) throws -> (URL, URL?) {
        let fm = FileManager.default
        let previousDir = paths.previousDir(for: entry.role)
        let stamp = Self.stamp()

        if entry.role.storesInSpeechFolder {
            // whisper.cpp files keep their file name; an MLX speech model is a folder named after its repository
            // ("mlx-community--Qwen3-ASR-0.6B-8bit"), with the download's links into the blob store resolved.
            var isDir: ObjCBool = false
            fm.fileExists(atPath: staged.path, isDirectory: &isDir)
            let fromHubCache = isDir.boolValue && staged.deletingLastPathComponent().lastPathComponent == "snapshots"
            let name = fromHubCache ? SpeechModelKind.folderName(for: entry.id) : staged.lastPathComponent
            let dest = paths.speechModelsDir.appendingPathComponent(name)
            try fm.createDirectory(at: paths.speechModelsDir, withIntermediateDirectories: true)
            var kept: URL?
            if fm.fileExists(atPath: dest.path) {
                try fm.createDirectory(at: previousDir, withIntermediateDirectories: true)
                let ext = dest.pathExtension
                let keptName = isDir.boolValue || ext.isEmpty
                    ? "\(name)@\(stamp)"
                    : "\(dest.deletingPathExtension().lastPathComponent)@\(stamp).\(ext)"
                let keptURL = previousDir.appendingPathComponent(keptName)
                try fm.moveItem(at: dest, to: keptURL)
                kept = keptURL
            }
            if fromHubCache {
                try SpeechModelKind.materialize(snapshot: staged, into: dest)
            } else {
                try fm.moveItem(at: staged, to: dest)
            }
            // Encoders extracted next to the staged file: add them if missing (shared between quantizations).
            for item in (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? [] where item.pathExtension == "mlmodelc" {
                let target = paths.speechModelsDir.appendingPathComponent(item.lastPathComponent)
                if !fm.fileExists(atPath: target.path) { try? fm.moveItem(at: item, to: target) }
            }
            return (dest, kept)
        }

        // HF cache layout: staged = <staging>/hub/models--x/snapshots/<sha>; move the whole repo folder.
        let repoFolder = staged.deletingLastPathComponent().deletingLastPathComponent()
        let dest = paths.hubDir.appendingPathComponent(repoFolder.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: paths.hubDir, withIntermediateDirectories: true)
        var kept: URL?
        if fm.fileExists(atPath: dest.path) {
            let oldSnapshot = LocalModelScanner.latestSnapshot(in: dest)
            let tag = oldSnapshot.map { String($0.lastPathComponent.prefix(7)) } ?? stamp
            try fm.createDirectory(at: previousDir, withIntermediateDirectories: true)
            var keptFolder = previousDir.appendingPathComponent("\(dest.lastPathComponent)@\(tag)", isDirectory: true)
            if fm.fileExists(atPath: keptFolder.path) {
                keptFolder = previousDir.appendingPathComponent("\(dest.lastPathComponent)@\(tag)-\(stamp)", isDirectory: true)
            }
            try fm.moveItem(at: dest, to: keptFolder)
            pinSharedBlobLinks(in: keptFolder, hub: paths.hubDir)
            kept = oldSnapshot.map { keptFolder.appendingPathComponent("snapshots/\($0.lastPathComponent)", isDirectory: true) } ?? keptFolder
        }
        // huggingface_hub 2.x keeps large files once per cache, in <hub>/blobs/xx/<sha256>, and links the repo's blobs
        // there ("../../blobs/xx/…"). Those live in the staging cache and must come along.
        mergeSharedBlobs(from: repoFolder.deletingLastPathComponent().appendingPathComponent("blobs", isDirectory: true),
                         into: paths.hubDir.appendingPathComponent("blobs", isDirectory: true))
        try fm.moveItem(at: repoFolder, to: dest)
        return (dest.appendingPathComponent("snapshots/\(staged.lastPathComponent)", isDirectory: true), kept)
    }

    /// Moves the cache-wide blob store of a staging cache into the real one: missing files are moved, reference
    /// lists (`.refs`) are joined.
    static func mergeSharedBlobs(from source: URL, into target: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: source.path) else { return }
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        for name in items {
            let src = source.appendingPathComponent(name)
            let dst = target.appendingPathComponent(name)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: src.path, isDirectory: &isDir)
            if isDir.boolValue {
                mergeSharedBlobs(from: src, into: dst)
            } else if !fm.fileExists(atPath: dst.path) {
                try? fm.moveItem(at: src, to: dst)
            } else if name.hasSuffix(".refs"),
                      let add = try? String(contentsOf: src, encoding: .utf8),
                      let have = try? String(contentsOf: dst, encoding: .utf8) {
                let lines = have.split(separator: "\n").map(String.init)
                let extra = add.split(separator: "\n").map(String.init).filter { !lines.contains($0) }
                if !extra.isEmpty { try? (lines + extra).joined(separator: "\n").appending("\n").write(to: dst, atomically: true, encoding: .utf8) }
            }
        }
    }

    /// A repo folder moved out of the cache (kept as the previous version) points its blobs at the cache-wide
    /// store with relative links; make them absolute so they still resolve from the new place.
    static func pinSharedBlobLinks(in repoFolder: URL, hub: URL) {
        let fm = FileManager.default
        let blobs = repoFolder.appendingPathComponent("blobs", isDirectory: true)
        for name in (try? fm.contentsOfDirectory(atPath: blobs.path)) ?? [] {
            let link = blobs.appendingPathComponent(name)
            guard let target = try? fm.destinationOfSymbolicLink(atPath: link.path), target.hasPrefix("../../blobs/") else { continue }
            let absolute = hub.appendingPathComponent(String(target.dropFirst("../../".count))).path
            try? fm.removeItem(at: link)
            try? fm.createSymbolicLink(atPath: link.path, withDestinationPath: absolute)
        }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }
}

/// Installs models for the app: one at a time, with progress, then switches the role's selection.
@MainActor
@Observable
public final class ModelInstaller {
    public private(set) var isWorking = false
    public private(set) var activeID: String?
    public private(set) var statusMessage: String = ""
    public private(set) var progress: Double?
    public private(set) var lastError: String?
    public private(set) var lastOutcome: ModelInstallOutcome?

    private let fetcher: any ModelFetching
    private let smokeOverride: (@Sendable (ModelEntry, URL) async -> ModelCheckResult)?
    private var task: Task<Void, Never>?

    public init(
        fetcher: any ModelFetching = HuggingFaceModelFetcher(),
        smokeTest: (@Sendable (ModelEntry, URL) async -> ModelCheckResult)? = nil
    ) {
        self.fetcher = fetcher
        self.smokeOverride = smokeTest
    }

    /// Kept for views that only need a yes/no.
    public var isDownloading: Bool { isWorking }

    /// Installs one model and waits for the result.
    @discardableResult
    public func install(
        _ entry: ModelEntry,
        settings: AppSettings,
        activation: ModelActivationPolicy = .ifCurrentUnavailable,
        replacing upgrade: ModelUpgradeSuggestion? = nil
    ) async -> ModelInstallOutcome {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer {
            isWorking = false
            activeID = nil
        }
        return await installOne(entry, index: 0, total: 1, settings: settings, activation: activation, upgrade: upgrade)
    }

    /// Installs several models in order (stops at the first failure) and calls back on the main actor.
    public func start(
        _ entries: [ModelEntry],
        settings: AppSettings,
        activation: ModelActivationPolicy = .ifCurrentUnavailable,
        upgrades: [String: ModelUpgradeSuggestion] = [:],
        onComplete: (@MainActor (ModelInstallOutcome) -> Void)? = nil
    ) {
        guard !entries.isEmpty, !isWorking else { return }
        isWorking = true
        lastError = nil
        task = Task { [weak self] in
            guard let self else { return }
            var last: ModelInstallOutcome = .cancelled
            for (index, entry) in entries.enumerated() {
                if Task.isCancelled { last = .cancelled; break }
                last = await self.installOne(entry, index: index, total: entries.count, settings: settings, activation: activation, upgrade: upgrades[entry.id])
                if !last.isSuccess { break }
            }
            self.isWorking = false
            self.activeID = nil
            self.task = nil
            onComplete?(last)
        }
    }

    /// A model file or folder from this Mac: copied in, test-run and rolled back like a download.
    public func startLocal(
        _ source: URL,
        entry: ModelEntry,
        settings: AppSettings,
        onComplete: (@MainActor (ModelInstallOutcome) -> Void)? = nil
    ) {
        guard !isWorking else { return }
        var local = entry
        local.id = entry.role.storesInSpeechFolder ? source.lastPathComponent : LocalModelFetcher.localID(for: source)
        local.source = .hfRepo
        isWorking = true
        lastError = nil
        task = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.installOne(
                local, index: 0, total: 1, settings: settings, activation: .ifCurrentUnavailable, upgrade: nil,
                fetcher: LocalModelFetcher(source: source)
            )
            self.isWorking = false
            self.activeID = nil
            self.task = nil
            onComplete?(outcome)
        }
    }

    /// Repository ids typed by hand: checks the files first and refuses formats without an adapter.
    public func startRepo(
        _ repoID: String,
        settings: AppSettings,
        onComplete: (@MainActor (ModelInstallOutcome) -> Void)? = nil
    ) {
        let repo = repoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repo.isEmpty, !isWorking else { return }
        if let known = ModelCatalog.entry(id: repo) {
            start([known], settings: settings, onComplete: onComplete)
            return
        }
        isWorking = true
        lastError = nil
        statusMessage = L10n.t("正在查看 \(repo) 的文件格式…", "Checking the files of \(repo)…", settings.appLanguage)
        task = Task { [weak self] in
            guard let self else { return }
            let files = await Self.listRepoFiles(repo, useMirror: settings.useHFMirror)
            self.isWorking = false
            self.task = nil
            guard let files else {
                self.finish(.downloadFailed(L10n.t("找不到这个仓库", "Repository not found", settings.appLanguage)), name: repo, settings: settings)
                onComplete?(.downloadFailed(repo))
                return
            }
            guard let runtime = ModelRuntimeAdapters.detectRuntime(fileNames: files),
                  let role = ModelCatalog.inferRole(fromRepoID: repo, runtime: runtime),
                  !role.isComingSoon else {
                let outcome = ModelInstallOutcome.unsupportedFormat(L10n.t("没有可加载的模型文件", "no loadable model files", settings.appLanguage))
                self.finish(outcome, name: repo, settings: settings)
                onComplete?(outcome)
                return
            }
            let entry = ModelCatalog.inferEntry(fromRepoID: repo, role: role, runtime: runtime, isLiveDiscovered: true)
            self.start([entry], settings: settings, activation: .ifCurrentUnavailable, onComplete: onComplete)
        }
    }

    public func cancel() {
        task?.cancel()
        StreamingProcess.cancelAll()
        task = nil
        isWorking = false
        activeID = nil
        statusMessage = ""
        progress = nil
    }

    private func installOne(
        _ entry: ModelEntry,
        index: Int,
        total: Int,
        settings: AppSettings,
        activation: ModelActivationPolicy,
        upgrade: ModelUpgradeSuggestion?,
        fetcher fetcherOverride: (any ModelFetching)? = nil
    ) async -> ModelInstallOutcome {
        let lang = settings.appLanguage
        let name = entry.localizedName(lang)
        activeID = entry.id
        lastError = nil
        progress = 0
        let prefix = total > 1 ? "(\(index + 1)/\(total)) " : ""
        statusMessage = prefix + L10n.t("正在下载 \(name)…", "Downloading \(name)…", lang)

        let paths = ModelInstallPaths(settings: settings)
        let environment = ModelSmokeEnvironment.current(settings: settings)
        let override = smokeOverride
        let outcome = await ModelInstallPipeline.run(
            entry,
            paths: paths,
            fetcher: fetcherOverride ?? fetcher,
            useMirror: settings.useHFMirror,
            smokeTest: { staged in
                if let override { return await override(entry, staged) }
                guard let adapter = ModelRuntimeAdapters.adapter(for: entry.runtime) else { return .failed(L10n.now("格式不支持", "Format not supported")) }
                return await adapter.smokeTest(staged, role: entry.role, environment: environment)
            },
            progress: { [weak self] frac, file in
                Task { @MainActor in
                    guard let self, self.isWorking else { return }
                    let overall = (Double(index) + frac) / Double(max(1, total))
                    self.progress = min(1, max(0, overall))
                    if frac >= 0.9 && file == ModelInstallPipeline.testRunStep {
                        self.statusMessage = prefix + L10n.t("正在试运行 \(name)…", "Test-running \(name)…", lang)
                    } else if !file.isEmpty {
                        self.statusMessage = prefix + L10n.t("下载 \(name)：\(file)", "Downloading \(name): \(file)", lang)
                    }
                }
            }
        )

        switch outcome {
        case .smokeTestFailed(let why): ModelTrialRecord.recordFailure(id: entry.id, reason: why)
        case .installed: ModelTrialRecord.clear(id: entry.id)
        default: break
        }
        if case .installed(_, _, let kept) = outcome {
            Self.applySelection(
                role: entry.role,
                newID: entry.id,
                keptPreviousID: kept?.path,
                replacing: upgrade?.installedID,
                activation: activation,
                settings: settings
            )
        }
        finish(outcome, name: name, settings: settings)
        return outcome
    }

    private func finish(_ outcome: ModelInstallOutcome, name: String, settings: AppSettings) {
        lastOutcome = outcome
        statusMessage = outcome.localizedMessage(name: name, settings.appLanguage)
        if outcome.isSuccess {
            progress = 1
        } else {
            lastError = statusMessage
            progress = nil
        }
    }

    /// Makes a fresh install the role's model when the policy says so, in one assignment; the model it
    /// replaces is remembered as the previous version.
    public static func applySelection(
        role: ModelRole,
        newID: String,
        keptPreviousID: String?,
        replacing installedID: String?,
        activation: ModelActivationPolicy,
        settings: AppSettings
    ) {
        // An aligner only helps other speech models; it is never the model a job transcribes with.
        if role == .transcribe && SpeechModelKind.isAligner(newID) { return }
        // The word-timing role has one job: a newly installed aligner is used unless the user turned the role off.
        if role == .cropText {
            if settings.selectedCropTextModel.isEmpty && settings.hasTurnedOffCropText { return }
            settings.switchModel(newID, for: role)
            return
        }
        if role == .wordTimes {
            if settings.selectedWordTimesModel.isEmpty && settings.hasTurnedOffWordTimes { return }
            settings.switchModel(newID, for: role)
            return
        }
        // The default transcription model, installed by someone who never picked one, becomes the one in use.
        if role == .transcribe, newID == AppSettings.defaultTranscribeModel, !settings.hasChosenTranscribeModel {
            settings.switchModel(newID, for: role)
            return
        }
        let current = settings.selectedModelID(for: role)
        if current.lowercased() == newID.lowercased() {
            // Same model, newer files: the old files are the previous version.
            if let keptPreviousID { settings.setPreviousModelID(keptPreviousID, for: role) }
            return
        }
        let currentUsable: Bool = {
            if current.isEmpty { return role.isOptional }
            if ModelCatalog.entry(id: current)?.isSystem == true { return true }
            return ModelLocator.locate(id: current, role: role, settings: settings) != nil
        }()
        let replacesCurrent = installedID.map { $0.lowercased() == current.lowercased() } ?? false
        let shouldSwitch: Bool
        switch activation {
        case .always: shouldSwitch = true
        case .never: shouldSwitch = replacesCurrent
        case .ifCurrentUnavailable: shouldSwitch = replacesCurrent || (!currentUsable && !(current.isEmpty && role.isOptional))
        }
        if shouldSwitch {
            settings.switchModel(newID, for: role)
        }
    }

    nonisolated static func listRepoFiles(_ repo: String, useMirror: Bool) async -> [String]? {
        let host = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        guard let url = URL(string: "\(host)/api/models/\(repo)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let siblings = obj["siblings"] as? [[String: Any]] else { return nil }
        return siblings.compactMap { $0["rfilename"] as? String }
    }
}

// MARK: - Download helpers

enum FileDownloader {
    static func download(from remoteURL: URL, to destinationURL: URL, onFraction: @escaping @Sendable (Double) -> Void) async throws {
        final class Delegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
            var continuation: CheckedContinuation<URL, Error>?
            let onFraction: @Sendable (Double) -> Void
            init(onFraction: @escaping @Sendable (Double) -> Void) { self.onFraction = onFraction }
            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
                if totalBytesExpectedToWrite > 0 {
                    onFraction(min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
                }
            }
            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
                if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    continuation?.resume(throwing: ModelFetchError(L10n.now("服务器返回 \(http.statusCode)", "The server returned \(http.statusCode)")))
                    continuation = nil
                    return
                }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent("dl_\(UUID().uuidString)")
                do {
                    try FileManager.default.moveItem(at: location, to: copy)
                    continuation?.resume(returning: copy)
                } catch {
                    continuation?.resume(throwing: error)
                }
                continuation = nil
            }
            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if let error {
                    continuation?.resume(throwing: error)
                    continuation = nil
                }
            }
        }

        let delegate = Delegate(onFraction: onFraction)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let downloadTaskBox = DownloadTaskBox()
        let temp: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                delegate.continuation = cont
                let task = session.downloadTask(with: URLRequest(url: remoteURL, timeoutInterval: 30))
                downloadTaskBox.task = task
                task.resume()
            }
        } onCancel: {
            downloadTaskBox.task?.cancel()
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destinationURL.path) { try fm.removeItem(at: destinationURL) }
        try fm.moveItem(at: temp, to: destinationURL)
    }
}

private final class DownloadTaskBox: @unchecked Sendable {
    var task: URLSessionDownloadTask?
}

/// A child process whose JSON-line output is read as it comes; cancellable from the installer.
enum StreamingProcess {
    struct Exit: Sendable {
        let code: Int32
        let lastError: String?
    }

    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var running: [Process] = []
        func add(_ p: Process) { lock.lock(); running.append(p); lock.unlock() }
        func remove(_ p: Process) { lock.lock(); running.removeAll { $0 === p }; lock.unlock() }
        func terminateAll() {
            lock.lock(); let all = running; lock.unlock()
            all.forEach { if $0.isRunning { $0.terminate() } }
        }
    }

    private static let registry = Registry()

    static func cancelAll() { registry.terminateAll() }

    static func run(executable: String, arguments: [String], onLine: @escaping @Sendable (String) -> Void) async throws -> Exit {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        registry.add(proc)
        defer { registry.remove(proc) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    var buffer = Data()
                    var lastError: String?
                    let handle = pipe.fileHandleForReading
                    while true {
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        buffer.append(chunk)
                        while let nl = buffer.firstIndex(of: 0x0A) {
                            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                            buffer.removeSubrange(buffer.startIndex...nl)
                            if line.contains("\"event\": \"error\"") || line.contains("\"event\":\"error\""),
                               let data = line.data(using: .utf8),
                               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                lastError = obj["message"] as? String
                            }
                            onLine(line)
                        }
                    }
                    proc.waitUntilExit()
                    continuation.resume(returning: Exit(code: proc.terminationStatus, lastError: lastError))
                }
            }
        } onCancel: {
            if proc.isRunning { proc.terminate() }
        }
    }
}
