import Foundation

/// The `speaker-diarize` tool (FluidAudio) run on a model folder the app installed. It is the runtime adapter of the
/// "区分说话人" role: the role's contract is "turns + voices for an audio file", so another tool or model family can
/// take its place without the subtitle pipeline changing.
public struct SpeakerDiarizerTool: Sendable {
    public let executable: String
    public let models: URL

    public init(executable: String, models: URL) {
        self.executable = executable
        self.models = models
    }

    /// The tool next to the other helper tools in the runtime folder, or inside the app.
    public static func locate(ocrBasePath: String) -> String? {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let candidates = [
            base.appendingPathComponent("bin/speaker-diarize").path,
            Bundle.main.resourceURL?.appendingPathComponent("runtime/bin/speaker-diarize").path,
        ].compactMap { $0 }
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// Loads the models and runs them once on a short sample.
    public func check(timeout: TimeInterval = 120) async -> ModelCheckResult {
        let result = await ProcessRunner.run(executable: executable, arguments: ["check", "--models", models.path], timeout: timeout)
        if result.timedOut { return .failed(L10n.now("试运行超时", "The test run timed out")) }
        guard let reply = Self.reply(result.output) else { return .failed(L10n.now("试运行没有结果：\(result.outputTail)", "The test run gave no result: \(result.outputTail)")) }
        if reply["ok"] as? Bool == true { return .passed }
        // A tone has no speech in it: the models loaded and ran, which is what the check is for.
        if (reply["error"] as? String)?.contains("noSpeechDetected") == true { return .passed }
        return .failed((reply["error"] as? String) ?? L10n.now("试运行失败", "The test run failed"))
    }

    /// Who spoke when, plus each cluster's average voice.
    public func diarize(wavPath: String, timeout: TimeInterval = 3600) async throws -> (turns: [SpeakerTurn], centroids: [String: [Float]]) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("speakers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: out) }
        try await call(["diarize", "--models", models.path, "--audio", wavPath, "--out", out.path], timeout: timeout)
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any] else {
            throw SpeakerDiarizerError.message(L10n.now("区分说话人没有结果", "Telling speakers apart gave no result"))
        }
        let turns = ((root["segments"] as? [[String: Any]]) ?? []).compactMap { seg -> SpeakerTurn? in
            guard let id = seg["speaker"] as? String,
                  let start = (seg["start"] as? NSNumber)?.doubleValue,
                  let end = (seg["end"] as? NSNumber)?.doubleValue else { return nil }
            return SpeakerTurn(speaker: id, start: start, end: end)
        }
        var centroids: [String: [Float]] = [:]
        for (id, value) in (root["centroids"] as? [String: Any]) ?? [:] {
            if let numbers = value as? [NSNumber] { centroids[id] = numbers.map(\.floatValue) }
        }
        return (turns, centroids)
    }

    /// The voice (embedding) of each time span.
    public func embed(wavPath: String, spans: [(start: Double, end: Double)], timeout: TimeInterval = 900) async throws -> [[Float]] {
        guard !spans.isEmpty else { return [] }
        let dir = FileManager.default.temporaryDirectory
        let input = dir.appendingPathComponent("spans-\(UUID().uuidString).json")
        let out = dir.appendingPathComponent("voices-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: out)
        }
        try JSONSerialization.data(withJSONObject: spans.map { [$0.start, $0.end] }).write(to: input)
        try await call(["embed", "--models", models.path, "--audio", wavPath, "--spans", input.path, "--out", out.path], timeout: timeout)
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any],
              let vectors = root["embeddings"] as? [[NSNumber]], vectors.count == spans.count else {
            throw SpeakerDiarizerError.message(L10n.now("声音特征没有结果", "No voice features were found"))
        }
        return vectors.map { $0.map(\.floatValue) }
    }

    private func call(_ arguments: [String], timeout: TimeInterval) async throws {
        let result = await ProcessRunner.run(executable: executable, arguments: arguments, timeout: timeout)
        if result.timedOut { throw SpeakerDiarizerError.message(L10n.now("区分说话人超时", "Telling speakers apart timed out")) }
        guard let reply = Self.reply(result.output) else {
            throw SpeakerDiarizerError.message(result.outputTail.isEmpty ? L10n.now("区分说话人失败（\(result.exitCode)）", "Telling speakers apart failed (\(result.exitCode))") : result.outputTail)
        }
        if reply["ok"] as? Bool != true {
            throw SpeakerDiarizerError.message((reply["error"] as? String) ?? L10n.now("区分说话人失败", "Telling speakers apart failed"))
        }
    }

    static func reply(_ output: String) -> [String: Any]? {
        let line = output.split(separator: "\n").last { $0.hasPrefix("{") }.map(String.init) ?? ""
        return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
}

public enum SpeakerDiarizerError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let m): m }
    }
}

/// What the speaker step found for one recording, ready to put on the final cues.
public struct SpeakerAttributionResult: Sendable {
    public let words: [TimedWord]
    public let tags: [SpeakerTag?]
    public let turns: [SpeakerTurn]
    /// Talk time per cluster before and after merging clusters that are one person (seconds).
    public let talkBefore: [String: Double]
    public let talkAfter: [String: Double]
    public let uncertainWords: Int

    /// Labels and splits the cues (after tidying, term correction and proofreading, so their text is final).
    public func apply(to cues: [SubtitleCue], chinese: Bool) -> (cues: [SubtitleCue], names: [String]) {
        let turns = turns
        return SpeakerCueLabeler.label(cues: cues, words: words, tags: tags, chinese: chinese) { start, end in
            var overlap: [String: Double] = [:]
            for turn in turns where turn.end > start && turn.start < end {
                overlap[turn.speaker, default: 0] += min(end, turn.end) - max(start, turn.start)
            }
            return overlap.max { $0.value < $1.value }.map { .speaker($0.key) }
        }
    }
}

public enum SpeakerAttributionPipeline {
    /// Up to this many turns per cluster are sampled for its voice.
    static let samplesPerCluster = 30

    /// Diarizes the recording and gives every whisper word a speaker.
    public static func run(
        tool: SpeakerDiarizerTool,
        wavPath: String,
        whisperJSON: URL,
        chinese: Bool,
        countHint: Int?,
        mergeThreshold: Double = 0.60
    ) async throws -> SpeakerAttributionResult {
        var words = WhisperWordTimings.words(fromJSON: try Data(contentsOf: whisperJSON))
        guard !words.isEmpty else { throw SpeakerDiarizerError.message(L10n.now("转写结果里没有逐词时间", "The transcript has no word times")) }
        if chinese {
            words = words.map { $0.with(text: SubtitleManager.simplifiedChinese($0.text)) }
        }
        let (rawTurns, diarizerCentroids) = try await tool.diarize(wavPath: wavPath)
        guard !rawTurns.isEmpty else { throw SpeakerDiarizerError.message(L10n.now("录音里没有找到人声", "No voices found in the recording")) }

        var labels = SpeakerAttribution.smoothIslands(SpeakerAttribution.assign(words: words, turns: rawTurns), words: words)
        let gaps = SpeakerAttribution.gaps(in: labels)
        let gapSpans = gaps.map { gap -> (start: Double, end: Double) in
            let start = words[gap.lowerBound].start, end = words[gap.upperBound - 1].end
            let pad = max(0, 0.6 - (end - start)) / 2  // a voice needs a little sound around a one-word reply
            return (max(0, start - pad), end + pad)
        }
        // Voice samples: each cluster's longer turns, spread over the recording.
        var sampleSpans: [(start: Double, end: Double)] = []
        var sampleOwner: [String] = []
        for id in Set(rawTurns.map(\.speaker)).sorted() {
            let long = rawTurns.filter { $0.speaker == id && $0.end - $0.start >= 1.0 }
            let step = max(1, long.count / samplesPerCluster)
            for turn in stride(from: 0, to: long.count, by: step).map({ long[$0] }).prefix(samplesPerCluster) {
                sampleSpans.append((turn.start, turn.end))
                sampleOwner.append(id)
            }
        }
        let voices = try await tool.embed(wavPath: wavPath, spans: sampleSpans + gapSpans)
        let sampleVoices = Array(voices.prefix(sampleSpans.count))
        let gapVoices = Array(voices.dropFirst(sampleSpans.count))

        var talk: [String: Double] = [:]
        for turn in rawTurns { talk[turn.speaker, default: 0] += turn.end - turn.start }
        let clusters = talk.keys.sorted().map { id -> SpeakerCluster in
            let samples = zip(sampleOwner, sampleVoices).filter { $0.0 == id }.map(\.1)
            return SpeakerCluster(id: id, talkSeconds: talk[id] ?? 0, centroid: mean(samples) ?? diarizerCentroids[id] ?? [], samples: samples)
        }
        var mergePolicy = MergePolicy()
        let clampedThreshold = min(0.85, max(0.40, mergeThreshold))
        mergePolicy.centroidSimilarity = clampedThreshold
        mergePolicy.centroidOnlySimilarity = min(0.95, clampedThreshold + 0.15)
        let mapping = SpeakerClusterMerger.plan(clusters, countHint: countHint, policy: mergePolicy)
        func merged(_ id: String) -> String { mapping[id] ?? id }
        let turns = rawTurns.map { SpeakerTurn(speaker: merged($0.speaker), start: $0.start, end: $0.end) }
        labels = labels.map { $0.map(merged) }
        var talkAfter: [String: Double] = [:]
        for turn in turns { talkAfter[turn.speaker, default: 0] += turn.end - turn.start }
        var centroids: [String: [Float]] = [:]
        for id in Set(talkAfter.keys) {
            let members = clusters.filter { merged($0.id) == id }
            centroids[id] = mean(members.flatMap(\.samples)) ?? members.first?.centroid
        }

        var tags: [SpeakerTag?] = labels.map { $0.map(SpeakerTag.speaker) }
        var uncertain = 0
        for (g, gap) in gaps.enumerated() {
            let context = SpeakerAttribution.context(of: gap, labels: labels)
            let tag = GapResolver.resolve(
                duration: gapSpans[g].end - gapSpans[g].start,
                previous: context.previous,
                next: context.next,
                embedding: gapVoices.indices.contains(g) ? gapVoices[g] : nil,
                centroids: centroids,
                continuation: SpeakerAttribution.isContinuation(gap, labels: labels, words: words)
            )
            if tag == .uncertain { uncertain += gap.count }
            for i in gap { tags[i] = tag }
        }
        tags = SpeakerAttribution.unifyPhrases(tags, words: words)
        uncertain = tags.filter { $0 == .uncertain }.count
        return SpeakerAttributionResult(words: words, tags: tags, turns: turns, talkBefore: talk, talkAfter: talkAfter, uncertainWords: uncertain)
    }

    static func mean(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first, !first.isEmpty else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        var n: Float = 0
        for v in vectors where v.count == first.count {
            let norm = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 0 else { continue }
            for i in v.indices { sum[i] += v[i] / norm }
            n += 1
        }
        return n > 0 ? sum.map { $0 / n } : nil
    }
}

// MARK: - In the subtitle pipeline

/// What the speaker step did for one file.
public enum SpeakerOutcome: Sendable {
    case off
    /// Labelled; with a notice when an earlier model failed and another one did the work.
    case labelled(SpeakerAttributionResult, notice: ModelFallbackNotice?)
    /// No labels: the subtitles are kept as they are and the notice says why.
    case failed(ModelFallbackNotice)
}

/// The speaker step of a subtitle job: the models to try in order (the selected one, then the version it replaced).
public struct SpeakerJob: Sendable {
    public struct Attempt: Sendable {
        public let id: String
        public let tool: SpeakerDiarizerTool
    }

    public let attempts: [Attempt]
    public let selectedID: String
    public let unavailableReason: String?
    public let countHint: Int?
    public let mergeThreshold: Double

    public var isRunnable: Bool { !attempts.isEmpty }

    /// nil when speaker labels are off.
    @MainActor
    public static func prepare(settings: AppSettings) -> SpeakerJob? {
        guard settings.subtitleSpeakerLabels else { return nil }
        let selected = settings.selectedModelID(for: .speakers)
        let hint = settings.subtitleSpeakerCount > 0 ? settings.subtitleSpeakerCount : nil
        let mergeThreshold = settings.speakerMergeThreshold
        guard let executable = SpeakerDiarizerTool.locate(ocrBasePath: settings.ocrBasePath) else {
            return SpeakerJob(attempts: [], selectedID: selected, unavailableReason: L10n.now("缺少 speaker-diarize 小工具，重新安装 App 可以补上", "The speaker-diarize tool is missing; reinstalling the app restores it"), countHint: hint, mergeThreshold: mergeThreshold)
        }
        guard let resolved = ModelResolver.resolve(.speakers, settings: settings, postNotice: false), let path = resolved.path else {
            let reason = selected.isEmpty ? L10n.now("模型页里「区分说话人」设成了不使用", "Speaker labels are set to “not used” on the Models page") : L10n.now("模型没有安装", "the model is not installed")
            return SpeakerJob(attempts: [], selectedID: selected, unavailableReason: reason, countHint: hint, mergeThreshold: mergeThreshold)
        }
        var attempts = [Attempt(id: resolved.id, tool: SpeakerDiarizerTool(executable: executable, models: path))]
        if resolved.origin == .selected, let previous = settings.previousModelID(for: .speakers),
           previous.lowercased() != resolved.id.lowercased(),
           let url = ModelLocator.locate(id: previous, role: .speakers, settings: settings),
           ModelRuntimeAdapters.adapter(for: .coreML)?.validate(url).ok == true {
            attempts.append(Attempt(id: previous, tool: SpeakerDiarizerTool(executable: executable, models: url)))
        }
        let notice = resolved.origin == .previousVersion ? L10n.now("已安装的版本用不了", "the installed version does not work") : nil
        return SpeakerJob(attempts: attempts, selectedID: resolved.origin == .selected ? resolved.id : selected, unavailableReason: notice, countHint: hint, mergeThreshold: mergeThreshold)
    }

    /// Runs the attempts in order; the first that works labels the file.
    public func run(wavPath: String, whisperJSON: URL, chinese: Bool) async -> SpeakerOutcome {
        guard let first = attempts.first else {
            return .failed(ModelFallbackNotice(role: .speakers, failedID: selectedID, usedID: nil, reason: unavailableReason ?? L10n.now("用不了", "not usable")))
        }
        var firstError: String?
        for attempt in attempts {
            do {
                let result = try await SpeakerAttributionPipeline.run(
                    tool: attempt.tool,
                    wavPath: wavPath,
                    whisperJSON: whisperJSON,
                    chinese: chinese,
                    countHint: countHint,
                    mergeThreshold: mergeThreshold
                )
                if let firstError, attempt.id != first.id {
                    return .labelled(result, notice: ModelFallbackNotice(role: .speakers, failedID: first.id, usedID: attempt.id, reason: firstError))
                }
                if let unavailableReason, attempt.id != selectedID {
                    return .labelled(result, notice: ModelFallbackNotice(role: .speakers, failedID: selectedID, usedID: attempt.id, reason: unavailableReason))
                }
                return .labelled(result, notice: nil)
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        return .failed(ModelFallbackNotice(role: .speakers, failedID: first.id, usedID: nil, reason: firstError ?? L10n.now("区分说话人失败", "Telling speakers apart failed")))
    }
}

/// The speaker names of a transcript, kept next to it (`<name>.speakers.json`) so the editor can rename them.
public enum SpeakerNamesFile {
    public static func url(for subtitle: URL) -> URL {
        subtitle.deletingPathExtension().appendingPathExtension("speakers.json")
    }

    public static func load(for subtitle: URL) -> [String]? {
        guard let data = try? Data(contentsOf: url(for: subtitle)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["speakers"] as? [String]
    }

    public static func save(_ names: [String], for subtitle: URL) {
        let object: [String: Any] = ["version": 1, "speakers": names]
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]) {
            try? data.write(to: url(for: subtitle), options: .atomic)
        }
    }
}
