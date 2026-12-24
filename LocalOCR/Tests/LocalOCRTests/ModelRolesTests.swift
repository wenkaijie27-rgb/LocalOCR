import Foundation
@testable import LocalOCRCore
import Testing

/// Puts a fake model into the staging folder in HF cache layout, the way download_model.py does.
private struct FakeRepoFetcher: ModelFetching {
    let snapshot: String
    let weights: String

    func fetch(
        _ entry: ModelEntry,
        into staging: URL,
        paths: ModelInstallPaths,
        useMirror: Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL {
        let snap = staging.appendingPathComponent("hub/models--" + entry.id.replacingOccurrences(of: "/", with: "--") + "/snapshots/" + snapshot, isDirectory: true)
        try FileManager.default.createDirectory(at: snap, withIntermediateDirectories: true)
        try #"{"model_type":"paddleocr_vl"}"#.write(to: snap.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data(weights.utf8).write(to: snap.appendingPathComponent("model.safetensors"))
        progress(1, "model.safetensors")
        return snap
    }
}

@Suite("Model roles, adapters, installs and fallbacks")
struct ModelRolesTests {
    // MARK: Roles

    @Test("Every role belongs to exactly one capability, and features are chains of roles")
    func roleMapping() {
        let fromCapabilities = ModelCapability.allCases.flatMap(\.roles)
        #expect(fromCapabilities.count == ModelRole.allCases.count)
        #expect(Set(fromCapabilities) == Set(ModelRole.allCases))
        for role in ModelRole.allCases {
            #expect(role.capability.roles.contains(role))
            #expect(role.runtimes.contains(role.defaultRuntime))
        }
        #expect(!ModelRole.speakers.isComingSoon)  // installable since the speaker model joined the catalog
        #expect(ModelRole.fineOCR.systemFallbackID == ModelCatalog.appleVisionID)
        #expect(ModelRole.translateLocal.systemFallbackID == ModelCatalog.appleTranslationID)
        #expect(ModelCatalog.systemEntry(for: .fineOCR)?.isSystem == true)

        let manga = ModelFeature.comicTranslation.chain
        #expect(manga.map(\.role) == [.textRegions, .fineOCR, .cropText, .translateLocal, .inpaint])
        #expect(manga.filter(\.optional).map(\.role) == [.textRegions, .cropText, .inpaint])
        #expect(ModelFeature.subtitles.chain.first?.role == .voiceActivity)
        #expect(ModelRole.voiceActivity.isOptional && ModelRole.inpaint.isOptional && !ModelRole.transcribe.isOptional)
        #expect(ModelRole.textRegions.localizedUsedIn(.zhHans).contains("漫画"))

        // Each curated entry sits in a role and a runtime that role can run.
        for entry in ModelCatalog.downloadableEntries {
            #expect(entry.role.runtimes.contains(entry.runtime), "\(entry.id)")
        }
        #expect(!ModelCatalog.entries(for: .voiceActivity).isEmpty)
    }

    @MainActor
    @Test("Each role reads and writes its own selection key; switching remembers the previous model")
    func selectionPerRole() {
        let suite = "localocr.test.roles.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)

        for role in ModelRole.allCases {
            settings.setSelectedModelID("test/\(role.rawValue)", for: role)
        }
        #expect(settings.selectedVLMModel == "test/recognizeText.fineOCR")
        #expect(settings.subtitleModel == "test/speechToText.transcribe")
        for role in ModelRole.allCases {
            #expect(settings.selectedModelID(for: role) == "test/\(role.rawValue)")
        }

        settings.switchModel("test/new", for: .inpaint)
        #expect(settings.selectedInpaintModel == "test/new")
        #expect(settings.previousModelID(for: .inpaint) == "test/imageRepair.inpaint")
        // The system model is a fallback, not something to roll back to.
        settings.switchModel(ModelCatalog.appleVisionID, for: .fineOCR)
        settings.switchModel("test/other", for: .fineOCR)
        #expect(settings.previousModelID(for: .fineOCR) == "test/recognizeText.fineOCR")
    }

    // MARK: Adapters

    @Test("Adapters recognise their formats and refuse others")
    func adapterFormatDetection() {
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["config.json", "model.safetensors", "tokenizer.json"]) == .mlx)
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["config.json", "model.safetensors.index.json"]) == .mlx)
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["config.json", "model.safetensors", "detector_int8.onnx"]) == .onnx)
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["LaMa.mlpackage/Manifest.json", "README.md"]) == .coreML)
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["ggml-base.bin"]) == .whisperCpp)
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["config.json", "pytorch_model.bin"]) == nil)
        #expect(ModelRuntimeAdapters.detectRuntime(fileNames: ["model.gguf"]) == nil)
        // A role only takes runtimes it can run.
        #expect(ModelRuntimeAdapters.runtime(for: .inpaint, fileNames: ["LaMa.mlpackage/Manifest.json"]) == .coreML)
        #expect(ModelRuntimeAdapters.runtime(for: .voiceActivity, fileNames: ["config.json", "model.safetensors"]) == nil)
        #expect(ModelRuntimeAdapters.runtime(for: .transcribe, fileNames: ["config.json", "model.safetensors"]) == .mlx)
    }

    @Test("Adapters validate files on disk and pick the file to load")
    func adapterValidation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_adapters_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let good = root.appendingPathComponent("ggml-tiny.bin")
        try (Data("lmgg".utf8) + Data(count: 200_000)).write(to: good)
        let bad = root.appendingPathComponent("ggml-broken.bin")
        try Data("<html>not found</html>".utf8).write(to: bad)
        #expect(WhisperCppRuntimeAdapter().validate(good).ok)
        #expect(!WhisperCppRuntimeAdapter().validate(bad).ok)

        let onnxDir = root.appendingPathComponent("detector", isDirectory: true)
        try FileManager.default.createDirectory(at: onnxDir, withIntermediateDirectories: true)
        try Data(count: 16).write(to: onnxDir.appendingPathComponent("detector.onnx"))
        try Data(count: 8).write(to: onnxDir.appendingPathComponent("detector_int8.onnx"))
        #expect(ONNXRuntimeAdapter().loadablePath(in: onnxDir)?.lastPathComponent == "detector_int8.onnx")

        let mlxDir = root.appendingPathComponent("mlx", isDirectory: true)
        try FileManager.default.createDirectory(at: mlxDir, withIntermediateDirectories: true)
        try "{}".write(to: mlxDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        #expect(!MLXRuntimeAdapter().validate(mlxDir).ok)
        try Data(count: 8).write(to: mlxDir.appendingPathComponent("model.safetensors"))
        #expect(MLXRuntimeAdapter().validate(mlxDir).ok)
    }

    // MARK: Install pipeline

    /// Temporary folders are reached through /var and /private/var; compare real paths.
    private static func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func makeInstalledRepo(_ paths: ModelInstallPaths, repo: String, snapshot: String, weights: String) throws -> URL {
        let snap = paths.hubDir.appendingPathComponent("models--" + repo.replacingOccurrences(of: "/", with: "--") + "/snapshots/" + snapshot, isDirectory: true)
        try FileManager.default.createDirectory(at: snap, withIntermediateDirectories: true)
        try #"{"model_type":"paddleocr_vl"}"#.write(to: snap.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data(weights.utf8).write(to: snap.appendingPathComponent("model.safetensors"))
        return snap
    }

    @Test("An update that fails its test run is discarded and the installed version stays untouched")
    func updateSmokeFailRollsBack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_install_fail_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ModelInstallPaths(ocrBasePath: root.path, transcribeBasePath: root.appendingPathComponent("speech").path)
        let repo = "mlx-community/PaddleOCR-VL-1.6-5bit"
        let old = try makeInstalledRepo(paths, repo: repo, snapshot: "oldsha1234567", weights: "old")
        let entry = try #require(ModelCatalog.entry(id: repo))

        let outcome = await ModelInstallPipeline.run(
            entry,
            paths: paths,
            fetcher: FakeRepoFetcher(snapshot: "newsha7654321", weights: "new"),
            useMirror: false,
            smokeTest: { _ in .failed("加载失败") },
            progress: { _, _ in }
        )

        #expect(outcome == .smokeTestFailed("加载失败"))
        #expect(try String(contentsOf: old.appendingPathComponent("model.safetensors"), encoding: .utf8) == "old")
        #expect(!FileManager.default.fileExists(atPath: paths.previousDir(for: .fineOCR).path))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: paths.stagingRoot(for: .fineOCR).path)) ?? []
        #expect(leftovers.isEmpty)
        let scanned = LocalModelScanner.scan(ocrBasePath: root.path)
        #expect(scanned.models(for: .fineOCR).map { Self.real($0.path) } == [Self.real(old.path)])
    }

    @Test("A passing update switches atomically and keeps the old copy as the previous version")
    func updateKeepsPreviousVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_install_ok_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ModelInstallPaths(ocrBasePath: root.path, transcribeBasePath: root.appendingPathComponent("speech").path)
        let repo = "mlx-community/PaddleOCR-VL-1.6-5bit"
        _ = try makeInstalledRepo(paths, repo: repo, snapshot: "oldsha1234567", weights: "old")
        let entry = try #require(ModelCatalog.entry(id: repo))

        let outcome = await ModelInstallPipeline.run(
            entry,
            paths: paths,
            fetcher: FakeRepoFetcher(snapshot: "newsha7654321", weights: "new"),
            useMirror: false,
            smokeTest: { url in MLXRuntimeAdapter().validate(url) },
            progress: { _, _ in }
        )

        guard case .installed(let id, let path, let kept) = outcome else {
            Issue.record("expected installed, got \(outcome)")
            return
        }
        #expect(id == repo)
        #expect(try String(contentsOf: path.appendingPathComponent("model.safetensors"), encoding: .utf8) == "new")
        let keptPath = try #require(kept)
        #expect(keptPath.path.contains("/models/previous/"))
        #expect(try String(contentsOf: keptPath.appendingPathComponent("model.safetensors"), encoding: .utf8) == "old")

        let scanned = LocalModelScanner.scan(ocrBasePath: root.path)
        let fine = scanned.models(for: .fineOCR)
        #expect(fine.contains { $0.id == repo && $0.location == .hfCache })
        #expect(fine.contains { $0.location == .previousVersion && Self.real($0.path) == Self.real(keptPath.path) })
    }

    @Test("Formats without an adapter for the role are refused before downloading")
    func unsupportedRuntimeRefused() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_install_refuse_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ModelInstallPaths(ocrBasePath: root.path, transcribeBasePath: root.path)
        let entry = ModelEntry(id: "someone/vad-mlx", displayName: "x", role: .voiceActivity, runtime: .mlx, source: .hfRepo, sizeDescription: "", description: "")
        let outcome = await ModelInstallPipeline.run(
            entry, paths: paths, fetcher: FakeRepoFetcher(snapshot: "a", weights: "b"), useMirror: false,
            smokeTest: { _ in .passed }, progress: { _, _ in }
        )
        guard case .unsupportedFormat = outcome else {
            Issue.record("expected unsupportedFormat, got \(outcome)")
            return
        }
    }

    // MARK: Fallback chain

    @Test("A model that fails to load falls back to the previous version, then the system one")
    func loadFailureFallbackChain() {
        let broken = URL(fileURLWithPath: "/models/new")
        let previous = URL(fileURLWithPath: "/models/previous/old")
        let locate: (String) -> URL? = { id in
            switch id {
            case "org/new": broken
            case "org/old": previous
            default: nil
            }
        }
        let validate: (URL, String) -> ModelCheckResult = { url, _ in url == broken ? .failed("文件损坏") : .passed }

        // 1. Broken selection, previous version available.
        let first = ModelResolver.resolve(role: .fineOCR, selectedID: "org/new", previousID: "org/old", locate: locate, validate: validate)
        #expect(first.model?.origin == .previousVersion)
        #expect(first.model?.path == previous)
        #expect(first.notice?.usedID == "org/old")

        // 2. Broken selection, no previous: the system model.
        let second = ModelResolver.resolve(role: .fineOCR, selectedID: "org/new", previousID: nil, locate: locate, validate: validate)
        #expect(second.model?.origin == .systemBuiltIn)
        #expect(second.model?.id == ModelCatalog.appleVisionID)
        #expect(second.notice != nil)

        let translate = ModelResolver.resolve(role: .translateLocal, selectedID: "org/new", previousID: "org/missing", locate: locate, validate: validate)
        #expect(translate.model?.id == ModelCatalog.appleTranslationID)

        // 3. Optional role with nothing usable: skipped, with a notice; turned off: skipped silently.
        let skipped = ModelResolver.resolve(role: .inpaint, selectedID: "org/new", previousID: nil, locate: locate, validate: validate)
        #expect(skipped.model == nil)
        #expect(skipped.notice?.usedID == nil)
        let off = ModelResolver.resolve(role: .textRegions, selectedID: "", previousID: "org/old", locate: locate, validate: validate)
        #expect(off.model == nil && off.notice == nil)

        // 4. Healthy selection; a not-yet-downloaded MLX model still runs by id.
        #expect(ModelResolver.resolve(role: .layout, selectedID: "org/old", previousID: nil, locate: locate, validate: validate).model?.origin == .selected)
        #expect(ModelResolver.resolve(role: .fineOCR, selectedID: "org/notdownloaded", previousID: nil, locate: locate, validate: validate).model?.origin == .byIDOnly)
    }

    // MARK: Lineage for speech models

    @Test("Whisper and Silero file names parse into families and only same-family upgrades match")
    func whisperLineage() {
        let turbo = ModelLineageMatcher.parseIdentity(from: "ggml-large-v3-turbo-q5_0.bin")
        #expect(turbo?.family == "whisper-large-turbo")
        #expect(turbo?.version == [3])
        #expect(turbo?.quantization == "q5_0")
        #expect(ModelLineageMatcher.parseIdentity(from: "ggml-base.en.bin")?.family == "whisper-base.en")
        #expect(ModelLineageMatcher.parseIdentity(from: "ggml-silero-v6.2.0.bin")?.version == [6, 2, 0])

        #expect(ModelLineageMatcher.isStrictUpgrade(installed: "ggml-large-v2.bin", candidate: "ggml-large-v3.bin"))
        #expect(ModelLineageMatcher.isStrictUpgrade(installed: "ggml-large-v3-turbo-q5_0.bin", candidate: "ggml-large-v4-turbo-q5_0.bin"))
        #expect(!ModelLineageMatcher.isStrictUpgrade(installed: "ggml-large-v3-turbo-q5_0.bin", candidate: "ggml-large-v3-q5_0.bin"))
        #expect(!ModelLineageMatcher.isStrictUpgrade(installed: "ggml-large-v3-turbo-q5_0.bin", candidate: "ggml-large-v4-turbo-q8_0.bin"))
        #expect(!ModelLineageMatcher.isStrictUpgrade(installed: "ggml-small.bin", candidate: "ggml-medium.bin"))
        #expect(ModelLineageMatcher.isStrictUpgrade(installed: "ggml-silero-v5.1.2.bin", candidate: "ggml-silero-v6.2.0.bin"))

        let installed = DiscoveredModel(id: "ggml-silero-v5.1.2.bin", displayName: "silero", role: .voiceActivity, location: .speechFolder, path: "/x/ggml-silero-v5.1.2.bin", sizeMB: 1)
        let suggestion = ModelUpdateChecker.bestLineageUpgrade(
            for: installed,
            candidates: ["ggml-silero-v6.2.0.bin", "ggml-large-v3.bin", "ggml-silero-v6.1.0.bin"],
            installedLowerIDs: ["ggml-silero-v5.1.2.bin"],
            dismissed: []
        )
        #expect(suggestion?.candidateID == "ggml-silero-v6.2.0.bin")
        #expect(suggestion?.role == .voiceActivity)
    }

    // MARK: Second choices for the comic roles

    @Test("Every role with downloads has at least two choices; license-limited ones are never recommended")
    func secondChoices() {
        for role in [ModelRole.fineOCR, .layout, .textRegions, .translateLocal, .transcribe, .voiceActivity, .inpaint] where role != .layout {
            let count = ModelCatalog.entries(for: role).count + (role.systemFallbackID == nil ? 0 : 1)
            #expect(count >= 2, "\(role.rawValue) has \(count) choices")
        }
        let limited = ModelCatalog.downloadableEntries.filter { $0.licenseNotice != nil }
        #expect(limited.map(\.id).sorted() == ["ImSakushi/typer-text-detect", "Kiuyha/Manga-Bubble-YOLO", "mayocream/comic-text-detector-onnx"])
        let hardware = HardwareProfile(brandString: "Apple M4 Max", architecture: "arm64", chipFamily: .m4, chipTier: .max, memoryGB: 128, performanceCores: 12, efficiencyCores: 4)
        for entry in limited {
            #expect(!entry.isRecommendedDefault)
            #expect(ModelCatalog.compatibility(for: entry, hardware: hardware) != .recommended)
        }
        #expect(ModelCatalog.defaultModelID(for: .textRegions) == "ogkalu/comic-text-and-bubble-detector")
        #expect(ModelCatalog.defaultModelID(for: .inpaint) == "mlboydaisuke/LaMa-CoreML")
        #expect(ModelCatalog.entry(id: "mayocream/lama-manga-onnx")?.runtime == .onnx)
        #expect(ModelRole.inpaint.runtimes.contains(.onnx))
        #expect(ModelCatalog.inferRole(fromRepoID: "someone/migan-onnx", runtime: .onnx) == .inpaint)
        #expect(ModelCatalog.inferRole(fromRepoID: "someone/lama-manga-onnx", runtime: .onnx) == .inpaint)
        #expect(ModelCatalog.inferRole(fromRepoID: "someone/manga-bubble-yolo", runtime: .onnx) == .textRegions)
    }

    @Test("Catalog descriptions use plain words, not chip or framework names")
    func plainDescriptions() {
        let jargon = ["CoreML", "Core ML", "ANE", "NPU", "GPU", "MLX", "神经网络引擎"]
        for entry in ModelCatalog.systemEntries + ModelCatalog.downloadableEntries {
            for word in jargon {
                #expect(!entry.description.contains(word), "\(entry.id): \(word)")
                #expect(!entry.sizeDescription.contains(word), "\(entry.id): \(word)")
            }
        }
    }

    @Test("ONNX exports one folder down are found, classified and loadable")
    func onnxInSubfolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("onnx-sub-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sub = root.appendingPathComponent("onnx", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: sub.appendingPathComponent("yolo26s.onnx"))
        #expect(ModelRuntimeAdapters.hasLoadableFiles(at: root))
        #expect(ONNXRuntimeAdapter().loadablePath(in: root)?.lastPathComponent == "yolo26s.onnx")
        #expect(ONNXRuntimeAdapter().validate(root).ok)
        #expect(LocalModelScanner.classify(at: root, nameHint: "Kiuyha/Manga-Bubble-YOLO")?.0 == .textRegions)
        #expect(LocalModelScanner.classify(at: root, nameHint: "someone/migan")?.0 == .inpaint)
    }
}
