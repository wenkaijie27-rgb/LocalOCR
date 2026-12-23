import Foundation
@testable import LocalOCRCore
import Testing

/// Speech models beside whisper.cpp: which ones run (from mlx-audio's own architecture list), where they are kept,
/// and how a job falls back when one fails.
@Suite("Speech engines")
struct SpeechEngineTests {
    static let architectures = MLXArchitectures(
        vlmTypes: [], lmTypes: [], versions: "",
        audioTypes: ["qwen3_asr", "sensevoice", "fireredasr2", "parakeet", "fun_asr_nano", "whisper"],
        audioRemap: ["parakeet_tdt": "parakeet"],
        audioFeatures: ["qwen3_asr": ["terms"], "parakeet": ["words"], "fun_asr_nano": ["terms"]],
        audioVersion: "mlx-audio test"
    )

    static func judge(_ model: HFModelSummary, architectures: MLXArchitectures? = Self.architectures) -> ModelJudgement {
        ModelSupportJudge.judge(model, role: .transcribe, architectures: architectures, rules: CuratedModelCatalog.document.discovery.rules(for: .transcribe))
    }

    static let mlxSpeechFiles = ["config.json", "model.safetensors", "tokenizer.json", "preprocessor_config.json"]

    @Test("MLX speech models of known architectures are usable, by config or by name")
    func knownArchitectures() {
        let cases: [(String, String?, String)] = [
            ("mlx-community/Qwen3-ASR-0.6B-8bit", "qwen3_asr", "qwen3_asr"),
            ("mlx-community/SenseVoiceSmall", "sensevoice", "sensevoice"),
            ("mlx-community/FireRedASR2-AED-mlx", nil, "fireredasr2"),
            ("mlx-community/parakeet-tdt-0.6b-v3", nil, "parakeet"),
            ("debdut/fun-asr-nano-2512-mixed_4_8_tight", "fun_asr_nano", "fun_asr_nano"),
        ]
        for (id, type, module) in cases {
            let j = Self.judge(ModelDiscoveryCoverageTests.repo(id, files: Self.mlxSpeechFiles, modelType: type, pipeline: "automatic-speech-recognition", library: "mlx"))
            #expect(j.runtime == .mlx, "\(id)")
            #expect(j.support.isInstallable, "\(id)")
            #expect(j.speechModule == module, "\(id)")
        }
    }

    @Test("an architecture the package lacks, a missing package and original weights each get a reason")
    func reasons() {
        // Declares a type the package does not know: another conversion format, though the name matches (it fails to load).
        let funasr = Self.judge(ModelDiscoveryCoverageTests.repo("mlx-community/Fun-ASR-Nano-2512-8bit", files: Self.mlxSpeechFiles, modelType: "funasr", pipeline: "automatic-speech-recognition", library: "mlx"))
        #expect(funasr.runtime == nil)
        let unknown = Self.judge(ModelDiscoveryCoverageTests.repo("mlx-community/NewASR-1B", files: Self.mlxSpeechFiles, modelType: "brand_new_asr", pipeline: "automatic-speech-recognition", library: "mlx"))
        #expect(unknown.runtime == nil)
        #expect(unknown.support.localizedReason(.zhHans)?.contains("mlx-audio test") == true)

        let noPackage = Self.judge(
            ModelDiscoveryCoverageTests.repo("mlx-community/Qwen3-ASR-0.6B-8bit", files: Self.mlxSpeechFiles, modelType: "qwen3_asr", pipeline: "automatic-speech-recognition", library: "mlx"),
            architectures: MLXArchitectures(vlmTypes: [], lmTypes: [])
        )
        #expect(noPackage.support.localizedReason(.zhHans)?.contains("mlx-audio") == true)

        let original = Self.judge(ModelDiscoveryCoverageTests.repo("Qwen/Qwen3-ASR-1.7B", files: Self.mlxSpeechFiles, modelType: "qwen3_asr", pipeline: "automatic-speech-recognition"))
        #expect(original.runtime == nil)
        #expect(original.support.localizedReason(.zhHans)?.contains("MLX") == true)
    }

    @Test("an aligner is listed under word timing, not under transcription")
    func aligner() {
        #expect(SpeechModelKind.isAligner("mlx-community/Qwen3-ForcedAligner-0.6B-4bit"))
        #expect(!SpeechModelKind.isAligner("mlx-community/Qwen3-ASR-0.6B-8bit"))
        let repo = ModelDiscoveryCoverageTests.repo("mlx-community/Qwen3-ForcedAligner-0.6B-4bit", files: Self.mlxSpeechFiles, modelType: "qwen3_asr", pipeline: "automatic-speech-recognition", library: "mlx")
        #expect(Self.judge(repo).belongsElsewhere)
        let asTiming = ModelSupportJudge.judge(repo, role: .wordTimes, architectures: Self.architectures, rules: CuratedModelCatalog.document.discovery.rules(for: .wordTimes))
        #expect(asTiming.runtime == .mlx)
        let asr = ModelDiscoveryCoverageTests.repo("mlx-community/Qwen3-ASR-0.6B-8bit", files: Self.mlxSpeechFiles, modelType: "qwen3_asr", pipeline: "automatic-speech-recognition", library: "mlx")
        #expect(ModelSupportJudge.judge(asr, role: .wordTimes, architectures: Self.architectures, rules: nil).belongsElsewhere)
    }

    @Test("features come from the package: terms and word times")
    func features() {
        let qwen = SpeechModelFeatures.mlx(module: "qwen3_asr", architectures: Self.architectures)
        #expect(qwen == SpeechModelFeatures(takesTerms: true, wordTimes: false))
        #expect(qwen?.note(alignerInstalled: false, .zhHans).contains("改用 Whisper") == true)
        #expect(qwen?.note(alignerInstalled: true, .zhHans).contains("对齐") == true)
        let parakeet = SpeechModelFeatures.mlx(module: "parakeet", architectures: Self.architectures)
        #expect(parakeet == SpeechModelFeatures(takesTerms: false, wordTimes: true))
        #expect(Self.architectures.audioModule(modelType: "parakeet_tdt", name: "x") == "parakeet")
        #expect(Self.architectures.audioModule(modelType: nil, name: "FireRedASR2-AED-mlx") == "fireredasr2")
        #expect(Self.architectures.audioModule(modelType: "llama", name: "llama-3") == nil)
    }

    @Test("folders named after the repository, found again by id, listed with the speech models")
    func storage() throws {
        #expect(SpeechModelKind.folderName(for: "mlx-community/Qwen3-ASR-0.6B-8bit") == "mlx-community--Qwen3-ASR-0.6B-8bit")
        #expect(SpeechModelKind.repoID(forFolder: "mlx-community--Qwen3-ASR-0.6B-8bit") == "mlx-community/Qwen3-ASR-0.6B-8bit")
        #expect(SpeechModelKind.repoID(forFolder: "my-model") == "my-model")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let models = root.appendingPathComponent("models")
        let folder = models.appendingPathComponent("mlx-community--Qwen3-ASR-0.6B-8bit")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("config.json"))
        try Data(count: 10).write(to: folder.appendingPathComponent("model.safetensors"))
        try Data(count: 200_000).write(to: models.appendingPathComponent("ggml-small.bin"))

        let found = LocalModelScanner.scanSpeechModels(transcribeBasePath: root.path)
        let mlx = try #require(found.first { $0.runtime == .mlx })
        #expect(mlx.id == "mlx-community/Qwen3-ASR-0.6B-8bit")
        #expect(mlx.role == .transcribe)
        #expect(found.contains { $0.runtime == .whisperCpp })
        #expect(ModelLocator.locate(id: mlx.id, role: .transcribe, ocrBasePath: "/nonexistent", transcribeBasePath: root.path)?.path == folder.path)
        #expect(SpeechModelKind.isMLXFolder(folder))
        #expect(ModelRuntimeAdapters.runtime(for: .transcribe, fileNames: ["config.json", "model.safetensors"]) == .mlx)
        #expect(ModelRuntimeAdapters.runtime(for: .transcribe, fileNames: ["ggml-small.bin"]) == .whisperCpp)
    }

    @Test("a downloaded snapshot is committed as a plain folder, and an update keeps the old one")
    func commit() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("speech-commit-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let paths = ModelInstallPaths(ocrBasePath: root.appendingPathComponent("ocr").path, transcribeBasePath: root.appendingPathComponent("speech").path)
        let entry = ModelEntry(id: "mlx-community/Qwen3-ASR-0.6B-8bit", displayName: "Qwen3-ASR", role: .transcribe, runtime: .mlx, source: .hfRepo, sizeDescription: "", description: "")

        func stage(_ marker: String) throws -> (URL, URL) {
            let staging = paths.stagingRoot(for: .transcribe).appendingPathComponent(UUID().uuidString)
            let repo = staging.appendingPathComponent("hub/models--mlx-community--Qwen3-ASR-0.6B-8bit")
            let blobs = repo.appendingPathComponent("blobs")
            let snapshot = repo.appendingPathComponent("snapshots/abc123")
            try fm.createDirectory(at: blobs, withIntermediateDirectories: true)
            try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
            try Data(marker.utf8).write(to: blobs.appendingPathComponent("b1"))
            try Data("{}".utf8).write(to: blobs.appendingPathComponent("b2"))
            try fm.createSymbolicLink(atPath: snapshot.appendingPathComponent("model.safetensors").path, withDestinationPath: "../../blobs/b1")
            try fm.createSymbolicLink(atPath: snapshot.appendingPathComponent("config.json").path, withDestinationPath: "../../blobs/b2")
            return (snapshot, staging)
        }

        let (first, staging1) = try stage("v1")
        let (dest, kept) = try ModelInstallPipeline.commit(entry, staged: first, staging: staging1, paths: paths)
        #expect(dest.lastPathComponent == "mlx-community--Qwen3-ASR-0.6B-8bit")
        #expect(kept == nil)
        let link = try? fm.destinationOfSymbolicLink(atPath: dest.appendingPathComponent("model.safetensors").path)
        #expect(link == nil)
        #expect(try String(contentsOf: dest.appendingPathComponent("model.safetensors"), encoding: .utf8) == "v1")

        let (second, staging2) = try stage("v2")
        let (dest2, kept2) = try ModelInstallPipeline.commit(entry, staged: second, staging: staging2, paths: paths)
        #expect(try String(contentsOf: dest2.appendingPathComponent("model.safetensors"), encoding: .utf8) == "v2")
        let previous = try #require(kept2)
        #expect(previous.lastPathComponent.hasPrefix("mlx-community--Qwen3-ASR-0.6B-8bit@"))
        #expect(try String(contentsOf: previous.appendingPathComponent("model.safetensors"), encoding: .utf8) == "v1")
    }

    @Test("a chain step runs only where its engine is present")
    func chain() {
        let chain = TranscribeChain(
            steps: [
                .init(id: "mlx-community/Qwen3-ASR-0.6B-8bit", path: "/m/q", isMLX: true),
                .init(id: "ggml-large-v3-turbo-q5_0.bin", path: "/m/g.bin", isMLX: false),
            ],
            python: "/py", workerScript: "/w.py"
        )
        #expect(chain.runnable(whisperCLI: nil).map(\.isMLX) == [true])
        #expect(chain.runnable(whisperCLI: "/bin/whisper-cli").count == 2)
        var noPython = chain
        noPython.python = nil
        #expect(noPython.runnable(whisperCLI: "/bin/whisper-cli").map(\.isMLX) == [false])
    }

    @Test("worker arguments and summary")
    func worker() {
        let args = SpeechWorkerRunner.arguments(script: "/s.py", model: "/m", wav: "/a.wav", outPrefix: "/o", formats: ["srt", "json"], language: "zh", prompt: " 术语 ", aligner: "/al")
        #expect(args.starts(with: ["-I", "/s.py"]))
        #expect(args.contains("srt,json"))
        #expect(args.split(separator: "--prompt").count == 2)
        #expect(args.last == "/al")
        #expect(SpeechWorkerRunner.summary(fromOutput: "progress\n{\"ok\": true, \"wordTimes\": \"aligner\", \"lexicon\": true}\n")
                == .init(wordTimes: "aligner", lexicon: true))
        #expect(SpeechWorkerRunner.summary(fromOutput: "{\"ok\": false}") == nil)
    }

    @Test("an aligner is never switched in as the transcription model")
    @MainActor
    func alignerSelection() {
        let suite = "speech-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let before = settings.subtitleModel
        ModelInstaller.applySelection(role: .transcribe, newID: "mlx-community/Qwen3-ForcedAligner-0.6B-4bit", keptPreviousID: nil, replacing: nil, activation: .always, settings: settings)
        #expect(settings.subtitleModel == before)
    }
}

@Suite("Default transcription model")
struct DefaultTranscribeModelTests {
    @Test("Qwen3-ASR once it is installed, Whisper until then")
    func unchosen() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(AppSettings.unchosenTranscribeModel(transcribeBasePath: base.path) == AppSettings.defaultWhisperModel)
        let folder = base.appendingPathComponent("models/" + SpeechModelKind.folderName(for: AppSettings.defaultTranscribeModel), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("config.json"))
        try Data().write(to: folder.appendingPathComponent("model.safetensors"))
        #expect(AppSettings.unchosenTranscribeModel(transcribeBasePath: base.path) == AppSettings.defaultTranscribeModel)
    }

    @Test("the catalog recommends the pinned Qwen3-ASR; setup still installs a whisper.cpp model")
    func catalog() throws {
        #expect(ModelCatalog.defaultModelID(for: .transcribe) == AppSettings.defaultTranscribeModel)
        let entry = try #require(ModelCatalog.entry(id: AppSettings.defaultTranscribeModel))
        #expect(entry.isRecommendedDefault && entry.runtime == .mlx && entry.pinnedRevision?.count == 40)
        #expect(entry.fileHashes["model.safetensors"]?.count == 64)
        #expect(!ModelCatalog.whisperItems.isEmpty && ModelCatalog.whisperItems.allSatisfy { $0.runtime == .whisperCpp })
        #expect(ModelCatalog.whisperItems.first?.id == AppSettings.defaultWhisperModel)
        #expect(ModelCatalog.entries(for: .transcribe).filter(\.isRecommendedDefault).map(\.id) == [AppSettings.defaultTranscribeModel])
    }

    @Test("speaker jobs without an aligner put a model with word times first")
    func wordTimeOrder() throws {
        let q = TranscribeChain.Step(id: "q", path: "/q", isMLX: true, wordTimes: false)
        let w = TranscribeChain.Step(id: "w", path: "/w.bin", isMLX: false)
        let chain = TranscribeChain(steps: [q, w], python: "/py", workerScript: "/s")
        #expect(chain.forWordTimes().steps.map(\.id) == ["w", "q"])
        #expect(TranscribeChain(steps: [q, w], aligner: "/al").forWordTimes().steps.map(\.id) == ["q", "w"])
        #expect(TranscribeChain(steps: [q]).forWordTimes().steps.map(\.id) == ["q"])

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("wt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("mlx-community--Qwen3-ASR-0.6B-8bit", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"model_type": "qwen3_asr"}"#.utf8).write(to: folder.appendingPathComponent("config.json"))
        let snapshot = base.appendingPathComponent("snap.json")
        #expect(SpeechModelKind.reportsWordTimes(folder: folder, snapshot: snapshot) == nil)
        try Data(#"{"architectures": {"vlmTypes": [], "vlmRemap": {}, "lmTypes": [], "lmRemap": {}, "versions": "", "audioTypes": ["qwen3_asr", "parakeet"], "audioFeatures": {"qwen3_asr": ["terms"], "parakeet": ["words"]}}}"#.utf8).write(to: snapshot)
        #expect(SpeechModelKind.reportsWordTimes(folder: folder, snapshot: snapshot) == false)
    }

    @Test("installing the default switches someone who never picked a model; a picked model stays")
    @MainActor
    func selection() {
        let suite = "tx-default-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.hasChosenTranscribeModel)
        ModelInstaller.applySelection(role: .transcribe, newID: AppSettings.defaultTranscribeModel, keptPreviousID: nil, replacing: nil, activation: .never, settings: settings)
        #expect(settings.subtitleModel == AppSettings.defaultTranscribeModel)

        let suite2 = "tx-chosen-\(UUID().uuidString)"
        let chosen = UserDefaults(suiteName: suite2)!
        defer { chosen.removePersistentDomain(forName: suite2) }
        chosen.set("ggml-medium.bin", forKey: "localocr.subtitleModel")
        let picked = AppSettings(defaults: chosen)
        #expect(picked.hasChosenTranscribeModel)
        ModelInstaller.applySelection(role: .transcribe, newID: AppSettings.defaultTranscribeModel, keptPreviousID: nil, replacing: nil, activation: .never, settings: picked)
        #expect(picked.subtitleModel == "ggml-medium.bin")
        picked.adoptDefaultTranscribeModelIfUnchosen()
        #expect(picked.subtitleModel == "ggml-medium.bin")
    }
}

@Suite("Word timing role")
struct WordTimesRoleTests {
    @Test("the aligner has its own optional role in the speech folder, pinned in the catalog")
    func role() throws {
        let role = ModelRole.wordTimes
        #expect(role.isOptional && role.storesInSpeechFolder && role.runtimes == [.mlx])
        #expect(ModelFeature.meetings.chain.map(\.role).contains(.wordTimes))
        let recommended = ModelCatalog.entries(for: .wordTimes).first { $0.isRecommendedDefault }
        let entry = try #require(recommended)
        #expect(entry.id == "mlx-community/Qwen3-ForcedAligner-0.6B-8bit")
        let revision = entry.pinnedRevision ?? ""
        let hash = entry.fileHashes["model.safetensors"] ?? ""
        #expect(revision.count == 40)
        #expect(hash.count == 64)
        #expect(ModelCatalog.defaultModelID(for: .wordTimes) == entry.id)
        #expect(ModelCatalog.inferRole(fromRepoID: "Qwen/Qwen3-ForcedAligner-0.6B") == .wordTimes)
    }

    @Test("the aligner is dropped for languages it cannot split into words")
    func languages() {
        let chain = TranscribeChain(steps: [], aligner: "/al")
        #expect(chain.forLanguage("zh").aligner == "/al")
        #expect(chain.forLanguage("en").aligner == "/al")
        #expect(chain.forLanguage("ja").aligner == nil)
        #expect(chain.forLanguage("auto").aligner == nil)
    }

    @Test("an installed aligner is used unless word timing was turned off")
    @MainActor
    func selection() {
        let suite = "wt-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.selectedWordTimesModel = ""
        #expect(settings.hasTurnedOffWordTimes)
        ModelInstaller.applySelection(role: .wordTimes, newID: "a/Qwen3-ForcedAligner-x", keptPreviousID: nil, replacing: nil, activation: .always, settings: settings)
        #expect(settings.selectedWordTimesModel == "")
        settings.selectedWordTimesModel = "a/old-ForcedAligner"
        ModelInstaller.applySelection(role: .wordTimes, newID: "a/Qwen3-ForcedAligner-x", keptPreviousID: nil, replacing: nil, activation: .never, settings: settings)
        #expect(settings.selectedWordTimesModel == "a/Qwen3-ForcedAligner-x")
        #expect(settings.previousModelID(for: .wordTimes) == "a/old-ForcedAligner")
    }
}

@Suite("Models tried on this Mac")
struct ModelTrialRecordTests {
    @Test("a failed test run marks the row, a later install clears it; known issues come from the curated file")
    func record() {
        let suite = "trials-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let entry = ModelEntry(id: "someone/Broken-Inpaint", displayName: "x", role: .inpaint, runtime: .onnx, source: .hfRepo, sizeDescription: "", description: "")
        #expect(ModelTrialRecord.applied(to: entry, installed: false, defaults: defaults).support == .available)
        ModelTrialRecord.recordFailure(id: entry.id, reason: "INVALID_GRAPH", defaults: defaults)
        #expect(ModelTrialRecord.applied(to: entry, installed: false, defaults: defaults).support.localizedReason(.zhHans)?.contains("INVALID_GRAPH") == true)
        #expect(ModelTrialRecord.applied(to: entry, installed: true, defaults: defaults).support == .available)
        ModelTrialRecord.clear(id: "someone/broken-inpaint", defaults: defaults)
        #expect(ModelTrialRecord.failure(for: entry.id, defaults: defaults) == nil)

        let deepfill = ModelDiscoveryCoverageTests.repo("ford442/deepfillv2-inpainting", files: ["onnx/deepfillv2.onnx", "config.json"], tags: ["inpainting", "onnx"])
        let j = ModelDiscoveryCoverageTests.judge(deepfill, .inpaint)
        #expect(j.runtime == nil)
        #expect(j.support.localizedReason(.zhHans)?.contains("ExtractImagePatches") == true)
        let copy = ModelDiscoveryCoverageTests.repo("aoiandroid/rtdetrv4-x-manga109s", files: ["model.onnx"], tags: ["object-detection", "manga", "onnx"])
        #expect(ModelDiscoveryCoverageTests.judge(copy, .textRegions).runtime == nil)
    }
}
