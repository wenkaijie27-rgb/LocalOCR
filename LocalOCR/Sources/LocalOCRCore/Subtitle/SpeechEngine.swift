import Foundation

/// How speech models other than whisper.cpp are stored and recognized.
public enum SpeechModelKind {
    /// Folder name of an MLX speech model in the speech model folder: "mlx-community/Qwen3-ASR" → "mlx-community--Qwen3-ASR".
    public static func folderName(for repoID: String) -> String {
        repoID.replacingOccurrences(of: "/", with: "--")
    }

    /// The repository id a folder name stands for ("org--name" → "org/name"); other names stay as they are.
    public static func repoID(forFolder name: String) -> String {
        guard let range = name.range(of: "--") else { return name }
        return name.replacingCharacters(in: range, with: "/")
    }

    /// Forced aligners (Qwen3-ForcedAligner) give word times for a known text; they do not transcribe.
    public static func isAligner(_ id: String) -> Bool {
        let flat = id.lowercased().replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
        return flat.contains("forcedaligner") || flat.contains("forcealign")
    }

    /// A folder holding an MLX model (config.json and safetensors), as opposed to a whisper.cpp file.
    public static func isMLXFolder(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        return MLXRuntimeAdapter().accepts(fileNames: ModelRuntimeAdapters.fileNames(in: url))
    }

    /// An installed aligner in the speech model folder, used to add word times for engines that give only text.
    public static func installedAligner(transcribeBasePath: String) -> URL? {
        let dir = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.sorted().lazy
            .filter { isAligner($0) }
            .map { dir.appendingPathComponent($0, isDirectory: true) }
            .first { isMLXFolder($0) }
    }

    /// Whether an installed MLX speech model reports word times itself, from its config's model_type and the
    /// architecture list the app saved (`architectures.audioFeatures`); nil when either is unknown.
    public static func reportsWordTimes(folder: URL, snapshot: URL = ModelCatalogDiscoveryService.defaultSnapshotURL) -> Bool? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("config.json")),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let saved = try? Data(contentsOf: snapshot),
              let root = try? JSONSerialization.jsonObject(with: saved) as? [String: Any],
              let archData = root["architectures"].flatMap({ try? JSONSerialization.data(withJSONObject: $0) }),
              let arch = try? JSONDecoder().decode(MLXArchitectures.self, from: archData),
              let module = arch.audioModule(modelType: config["model_type"] as? String, name: folder.lastPathComponent),
              arch.audioFeatures?[module] != nil else { return nil }
        return arch.audioFeatures(for: module).contains("words")
    }

    /// Copies a downloaded snapshot (whose files are links into the download's blob store) into a plain folder.
    public static func materialize(snapshot: URL, into dest: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        guard let walker = fm.enumerator(at: snapshot, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return }
        let base = snapshot.standardizedFileURL.path
        for case let item as URL in walker {
            let relative = String(item.standardizedFileURL.path.dropFirst(base.count + 1))
            let target = dest.appendingPathComponent(relative)
            let real = item.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            fm.fileExists(atPath: real.path, isDirectory: &isDir)
            if isDir.boolValue {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(at: real, to: target)) == nil {
                try fm.copyItem(at: real, to: target)
            }
        }
    }
}

/// What a speech model offers beyond plain text, for its row and for the run.
public struct SpeechModelFeatures: Equatable, Sendable {
    /// The term list reaches the model (whisper's prompt, or hotwords).
    public var takesTerms: Bool
    /// The engine reports word times itself.
    public var wordTimes: Bool

    public static let whisperCpp = SpeechModelFeatures(takesTerms: true, wordTimes: true)

    public static func mlx(module: String?, architectures: MLXArchitectures?) -> SpeechModelFeatures? {
        guard let module, let architectures else { return nil }
        let f = architectures.audioFeatures(for: module)
        return SpeechModelFeatures(takesTerms: f.contains("terms"), wordTimes: f.contains("words"))
    }

    /// One short line for the model row: what works with the term list and speaker labels.
    public func note(alignerInstalled: Bool, _ lang: AppLanguage) -> String {
        let terms = takesTerms
            ? L10n.t("术语表会交给模型", "Uses the term list", lang)
            : L10n.t("术语表只在识别后纠错", "Term list only corrects afterwards", lang)
        let words: String
        if wordTimes {
            words = L10n.t("自带逐词时间", "Gives word times", lang)
        } else if alignerInstalled {
            words = L10n.t("逐词时间由对齐模型补上", "Word times from the aligner", lang)
        } else {
            words = L10n.t("没有逐词时间：区分说话人时改用 Whisper", "No word times: Whisper is used when labelling speakers", lang)
        }
        return terms + " · " + words
    }
}

/// Runs `speech_worker.py` for MLX speech models. It writes the same files as whisper-cli (srt, vtt, txt and
/// the full JSON with word times) and prints `progress = N%`, so the rest of the subtitle pipeline is shared.
public enum SpeechWorkerRunner {
    public struct Summary: Sendable, Equatable {
        public var wordTimes: String
        public var lexicon: Bool
    }

    public static func arguments(
        script: String, model: String, wav: String, outPrefix: String, formats: [String],
        language: String, prompt: String, aligner: String?, maxSegmentSeconds: Double? = nil
    ) -> [String] {
        var args = ["-I", script, "--model", model, "--wav", wav, "--out-prefix", outPrefix,
                    "--formats", formats.joined(separator: ","), "--language", language]
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { args += ["--prompt", trimmed] }
        if let aligner, !aligner.isEmpty { args += ["--aligner", aligner] }
        if let maxSegmentSeconds {
            let clamped = min(30.0, max(8.0, maxSegmentSeconds))
            args += ["--max-segment", String(format: "%.1f", clamped)]
        }
        return args
    }

    /// The worker's last JSON line.
    public static func summary(fromOutput output: String) -> Summary? {
        guard let line = output.split(separator: "\n").last(where: { $0.hasPrefix("{") }),
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              obj["ok"] as? Bool == true else { return nil }
        return Summary(wordTimes: obj["wordTimes"] as? String ?? "", lexicon: obj["lexicon"] as? Bool ?? false)
    }
}

/// What the subtitle pipeline transcribes with: the resolved model, then the models to try if it fails at run
/// time (the previous version, then a whisper.cpp model), so a broken update never leaves a job without text.
public struct TranscribeChain: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        public let id: String
        public let path: String
        public let isMLX: Bool
        /// The model gives word times (whisper.cpp always does; an MLX model when its architecture is known to).
        public let wordTimes: Bool

        public init(id: String, path: String, isMLX: Bool, wordTimes: Bool = true) {
            self.id = id
            self.path = path
            self.isMLX = isMLX
            self.wordTimes = wordTimes
        }
    }

    public var steps: [Step]
    public var python: String?
    public var workerScript: String?
    public var aligner: String?

    public init(steps: [Step], python: String? = nil, workerScript: String? = nil, aligner: String? = nil) {
        self.steps = steps
        self.python = python
        self.workerScript = workerScript
        self.aligner = aligner
    }

    public var primary: Step? { steps.first }

    /// The chain for a job that labels speakers, which needs word times: with no aligner installed, models that give
    /// only text move behind those that give word times (in practice the whisper.cpp fallback). Unchanged otherwise.
    public func forWordTimes() -> TranscribeChain {
        guard aligner == nil, steps.contains(where: \.wordTimes), steps.contains(where: { !$0.wordTimes }) else { return self }
        var copy = self
        copy.steps = steps.filter(\.wordTimes) + steps.filter { !$0.wordTimes }
        return copy
    }

    /// Steps that can run here: MLX steps need the Python environment, whisper.cpp steps need whisper-cli.
    public func runnable(whisperCLI: String?) -> [Step] {
        steps.filter { $0.isMLX ? (python != nil && workerScript != nil) : (whisperCLI?.isEmpty == false) }
    }

    /// Job languages the aligner handles in this runtime. Japanese and Korean need word splitters (nagisa, soynlp) the
    /// runtime does not ship, and "auto" could turn out to be either, so those jobs keep the other models' word times.
    public static let alignerLanguages: Set<String> = ["zh", "en", "yue", "fr", "de", "it", "pt", "ru", "es"]

    /// The selected word-timing model, when it is installed and works; "" in settings turns it off.
    @MainActor
    static func alignerPath(settings: AppSettings) -> String? {
        if settings.hasTurnedOffWordTimes { return nil }
        if let resolved = ModelResolver.resolve(.wordTimes, settings: settings, postNotice: false), let path = resolved.path,
           SpeechModelKind.isMLXFolder(path) {
            return path.path
        }
        // Another aligner installed earlier (before this role had its own selection) still helps.
        return SpeechModelKind.installedAligner(transcribeBasePath: settings.transcribeBasePath)?.path
    }

    /// This chain for a job in `language`: drops the aligner when it does not know the language.
    public func forLanguage(_ language: String) -> TranscribeChain {
        guard aligner != nil, !Self.alignerLanguages.contains(language.lowercased()) else { return self }
        var copy = self
        copy.aligner = nil
        return copy
    }

    @MainActor
    public static func make(settings: AppSettings) -> TranscribeChain {
        var steps: [Step] = []
        func add(_ id: String, _ url: URL?) {
            guard let url, !steps.contains(where: { $0.path == url.path }) else { return }
            let isMLX = SpeechModelKind.isMLXFolder(url)
            if isMLX, SpeechModelKind.isAligner(id) { return }
            if !isMLX, WhisperCppRuntimeAdapter().validate(url).ok == false { return }
            let words = isMLX ? (SpeechModelKind.reportsWordTimes(folder: url) ?? true) : true
            steps.append(Step(id: id, path: url.path, isMLX: isMLX, wordTimes: words))
        }
        if let resolved = ModelResolver.resolve(.transcribe, settings: settings), let path = resolved.path {
            add(resolved.id, path)
        }
        if let previous = settings.previousModelID(for: .transcribe) {
            add(previous, ModelLocator.locate(id: previous, role: .transcribe, settings: settings))
        }
        // Last resort: a whisper.cpp model, the default one first.
        let whisper = LocalModelScanner.scanSpeechModels(transcribeBasePath: settings.transcribeBasePath)
            .filter { $0.role == .transcribe && $0.runtime == .whisperCpp && $0.location == .speechFolder }
        for model in whisper.sorted(by: { ($0.id == AppSettings.defaultWhisperModel ? 0 : 1) < ($1.id == AppSettings.defaultWhisperModel ? 0 : 1) }).prefix(1) {
            add(model.id, URL(fileURLWithPath: model.path))
        }
        let base = URL(fileURLWithPath: (settings.ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let python = base.appendingPathComponent(".venv/bin/python")
        let script = base.appendingPathComponent("speech_worker.py")
        let fm = FileManager.default
        return TranscribeChain(
            steps: steps,
            python: fm.isExecutableFile(atPath: python.path) ? python.path : nil,
            workerScript: fm.fileExists(atPath: script.path) ? script.path : nil,
            aligner: alignerPath(settings: settings)
        )
    }
}
