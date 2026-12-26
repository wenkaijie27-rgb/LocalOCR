import Foundation
import Observation

private final class ActiveProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func set(_ proc: Process?) {
        lock.lock()
        process = proc
        let shouldTerminate = cancelled
        lock.unlock()
        if shouldTerminate, let proc, proc.isRunning {
            proc.terminate()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let proc = process
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private enum SubtitleRunnerError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let msg): msg
        }
    }
}

@MainActor
@Observable
public final class SubtitleManager {
    public nonisolated static let supportedVideoExtensions: Set<String> = [
        "mp4", "mov", "mkv", "m4v", "avi", "webm", "flv", "ts", "mts", "wmv",
    ]
    public nonisolated static let supportedAudioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "wma", "aiff",
    ]
    public nonisolated static let supportedMediaExtensions: Set<String> =
        supportedVideoExtensions.union(supportedAudioExtensions)
    public nonisolated static let supportedSubtitleFileExtensions: Set<String> = ["srt", "ass", "vtt"]
    public nonisolated static let supportedAllInputExtensions: Set<String> =
        supportedMediaExtensions.union(supportedSubtitleFileExtensions)

    public private(set) var items: [SubtitleQueueItem] = []
    public private(set) var jobState: SubtitleJobState = .idle
    public var onProgressChanged: ((SubtitleJobState) -> Void)?
    public var onCompletedSound: (() -> Void)?
    public var telemetry: PipelineTelemetryStore?

    private let settings: AppSettings
    public let mlxManager: MLXServerManager?
    private let lexiconStore: LexiconStore?
    private let translationService = TranslationService()
    private var runTask: Task<Void, Never>?
    private var processBox: ActiveProcessBox?
    private var prefetchedAudio: (sourcePath: String, task: Task<URL, Error>)?

    public init(
        settings: AppSettings,
        mlxManager: MLXServerManager? = nil,
        lexiconStore: LexiconStore? = nil
    ) {
        self.settings = settings
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
    }

    public nonisolated static func collectSupportedMedia(from urls: [URL]) -> [URL] {
        collectFiles(from: urls, matching: supportedMediaExtensions)
    }

    public nonisolated static func collectSupportedInputs(from urls: [URL]) -> [URL] {
        collectFiles(from: urls, matching: supportedAllInputExtensions)
    }

    private nonisolated static func collectFiles(from urls: [URL], matching extensions: Set<String>) -> [URL] {
        let fm = FileManager.default
        var collected: [URL] = []
        var seen = Set<String>()

        func appendIfSupported(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard extensions.contains(ext) else { return }
            let standardized = fileURL.standardizedFileURL.path
            if seen.insert(standardized).inserted {
                collected.append(fileURL.standardizedFileURL)
            }
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                appendIfSupported(url)
            } else if let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                var dirFiles: [URL] = []
                for case let item as URL in enumerator {
                    if extensions.contains(item.pathExtension.lowercased()) {
                        dirFiles.append(item)
                    }
                }
                dirFiles.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                for file in dirFiles {
                    appendIfSupported(file)
                }
            }
        }
        return collected
    }

    public func addInputs(_ urls: [URL], autoStart: Bool? = nil) {
        let files = Self.collectSupportedInputs(from: urls)
        appendCollectedFiles(files, autoStart: autoStart)
    }

    public func addInputsAsync(_ urls: [URL], autoStart: Bool? = nil, onComplete: (@MainActor () -> Void)? = nil) {
        guard !urls.isEmpty else {
            onComplete?()
            return
        }
        let hasDirectory = urls.contains { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if !hasDirectory {
            addInputs(urls, autoStart: autoStart)
            onComplete?()
            return
        }
        Task.detached(priority: .userInitiated) {
            let files = Self.collectSupportedInputs(from: urls)
            await MainActor.run { [weak self] in
                self?.appendCollectedFiles(files, autoStart: autoStart)
                onComplete?()
            }
        }
    }

    private func appendCollectedFiles(_ files: [URL], autoStart: Bool?) {
        guard !files.isEmpty else { return }

        for file in files {
            let ext = file.pathExtension.lowercased()
            let isAudio = Self.supportedAudioExtensions.contains(ext)
            let isSub = Self.supportedSubtitleFileExtensions.contains(ext)
            if let existingIdx = items.firstIndex(where: { $0.id == file.path }) {
                if items[existingIdx].status.isFinished {
                    items[existingIdx].status = .queued
                }
            } else {
                items.append(SubtitleQueueItem(
                    sourceURL: file,
                    status: .queued,
                    isAudioOnly: isAudio,
                    isSubtitleFile: isSub
                ))
            }
        }

        let shouldStart = autoStart ?? settings.subtitleAutoStartOnDrop
        if shouldStart && !jobState.isRunning && items.contains(where: { if case .queued = $0.status { return true }; return false }) {
            startQueue()
        }
    }

    public func removeItem(id: String) {
        guard !jobState.isRunning else { return }
        items.removeAll { $0.id == id }
    }

    public func clearQueue() {
        guard !jobState.isRunning else { return }
        items.removeAll()
        setJobState(.idle)
    }

    public func toggleFormat(_ format: SubtitleExportFormat) {
        var next = settings.subtitleFormats
        if next.contains(format) {
            if next.count > 1 {
                next.remove(format)
            }
        } else {
            next.insert(format)
        }
        settings.subtitleFormats = next
    }

    public func startQueue() {
        guard !jobState.isRunning, !items.isEmpty else { return }
        if !items.contains(where: { if case .queued = $0.status { return true }; return false }) {
            for idx in items.indices {
                items[idx].status = .queued
            }
        }

        let box = ActiveProcessBox()
        processBox = box
        runTask?.cancel()
        runTask = Task { [weak self] in
            await self?.runQueueLoop(box: box)
        }
    }

    public func cancel() {
        processBox?.cancel()
        runTask?.cancel()
        prefetchedAudio?.task.cancel()
        prefetchedAudio = nil
        if jobState.isRunning {
            setJobState(.cancelled)
        }
    }

    private func runQueueLoop(box: ActiveProcessBox) async {
        let jobStart = CFAbsoluteTimeGetCurrent()
        let basePath = (settings.transcribeBasePath as NSString).expandingTildeInPath
        let whisperBinOpt = LocalModelScanner.findWhisperCLI(transcribeBasePath: basePath)
        let ffmpegBin = LocalModelScanner.findExecutable("ffmpeg")

        // Chain voiceActivity -> transcribe: each step reads its role's current model, with the fallback
        // chain (previous version, then a whisper.cpp model) when the selected one is missing, damaged or fails.
        let chain = TranscribeChain.make(settings: settings)
        guard chain.primary != nil else {
            setJobState(.failed(L10n.now("未找到可用的转写模型：\(settings.subtitleModel)（在设置 › 模型里下载或换一个）", "No usable transcription model: \(settings.subtitleModel) (download or change it in Settings › Models)")))
            return
        }
        guard !chain.runnable(whisperCLI: whisperBinOpt).isEmpty else {
            setJobState(.failed(chain.primary?.isMLX == true
                ? L10n.now("运行环境里缺少语音识别脚本或 Python，请在设置里重新安装运行环境", "The speech scripts or Python are missing; reinstall the runtime in Settings")
                : L10n.now("未找到 whisper-cli，请在设置或引导向导中安装视频字幕引擎", "whisper-cli not found; install the subtitle tools in Settings or the setup guide")))
            return
        }
        let whisperBin = whisperBinOpt ?? ""
        let vadModel = await WhisperVADSupport.resolvedModel(settings: settings)
        guard let ffmpegBin else {
            setJobState(.failed(L10n.now("未找到 ffmpeg，请检查 Homebrew 环境 (/opt/homebrew/bin/ffmpeg)", "ffmpeg not found; check Homebrew (/opt/homebrew/bin/ffmpeg)")))
            return
        }

        let formats = SubtitleExportFormat.allCases.filter { settings.subtitleFormats.contains($0) }
        let effectiveFormats = formats.isEmpty ? [.srt] : formats
        let wantSRT = effectiveFormats.contains(.srt)
        let wantASS = effectiveFormats.contains(.ass)
        let language = settings.subtitleLanguage
        // Domain lexicon 2.0: one selection feeds the Whisper prompt (front, ≤180 tokens) and the
        // phonetic corrector (every selected term, including those that did not fit in front).
        let glossaryPrompt = lexiconStore?.translationGlossaryPayload() ?? ""
        let enabledPackEntries = lexiconStore?.subtitleCorrectionEntries() ?? []
        let customHotwords = settings.subtitleCustomHotwords
        // Feedback loop: "wrong=>right" pairs typed for this job are remembered in the lexicon,
        // so the same mistake is fixed automatically next time without retyping it.
        if let lexiconStore {
            for rule in SubtitleTermProcessor.parseCustomHotwords(customHotwords) {
                for alias in rule.aliases where !(lexiconStore.stats[rule.canonical.lowercased()]?.learnedVariants.contains(alias) ?? false) {
                    lexiconStore.learnCorrection(wrong: alias, right: rule.canonical)
                }
            }
        }
        let prompt = lexiconStore?.whisperPrompt(
            sessionHotwords: customHotwords,
            language: language,
            modelID: settings.subtitleModel
        ) ?? LexiconAllocator.whisperPrompt(
            terms: SubtitleTermProcessor.parseCustomHotwords(customHotwords).map(\.canonical),
            language: language
        )
        let phoneticEnabled = settings.subtitlePhoneticCorrectionEnabled
        let llmProofreadMode = settings.subtitleLLMProofreadMode
        let llmProofreadProvider = settings.subtitleProofreadProvider
        let proofreadMLXModel = settings.effectiveProofreadModel
        let trTargetLang = settings.translationTargetLang
        let trEngine = settings.translationEngine
        let trMode = settings.subtitleTranslateMode
        let speakerJob = SpeakerJob.prepare(settings: settings)
        let needsInternalSRT = wantSRT || wantASS || trMode != .none || phoneticEnabled || llmProofreadMode != .off || speakerJob != nil

        let useCustomOut = settings.subtitleUseCustomOutputDir
        let customOutDir = (settings.subtitleCustomOutputDir as NSString).expandingTildeInPath
        let apiKey = KeychainStore.loadAPIKey() ?? ""
        let trOptions = TranslationRequestOptions(
            persona: settings.translationPersona == .general ? .subtitle : settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: glossaryPrompt.isEmpty ? nil : glossaryPrompt,
            mlxModel: ModelResolver.modelArgument(.translateLocal, settings: settings),
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: apiKey,
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled
        )
        let trService = self.translationService
        let mlxMgr = self.mlxManager
        let cpuOnly = (settings.computeDeviceMode == .cpuOnly)
        let vadThreshold = settings.whisperVADThreshold
        let maxSegmentSeconds = settings.speechMaxSegmentSeconds

        var completedCount = 0
        var totalOutputsCount = 0
        var lastOutputDirSummary = L10n.now("原视频所在目录", "the folder of each video")
        let pCores = LocalModelScanner.performanceCoreCount()
        let blueprint = PipelineBlueprintFactory.subtitles(
            settings: settings,
            ffmpegReady: true,
            whisperReady: true,
            lexiconCount: lexiconStore?.selectedCount(scope: .subtitle) ?? 0
        )
        telemetry?.beginRun(.subtitles, blueprint: blueprint, inputCount: items.count)

        defer {
            prefetchedAudio?.task.cancel()
            prefetchedAudio = nil
        }

        while let nextIdx = items.firstIndex(where: { if case .queued = $0.status { return true }; return false }) {
            if Task.isCancelled || box.isCancelled {
                setJobState(.cancelled)
                return
            }

            let item = items[nextIdx]
            let totalCount = max(1, items.count)
            let itemID = item.id
            let fileStart = CFAbsoluteTimeGetCurrent()
            let outDirURL = useCustomOut
                ? URL(fileURLWithPath: customOutDir, isDirectory: true)
                : item.sourceURL.deletingLastPathComponent()
            lastOutputDirSummary = useCustomOut ? outDirURL.path : L10n.now("原视频所在目录", "the folder of each video")

            let preloadedWavTask: Task<URL, Error>?
            if let cached = prefetchedAudio, cached.sourcePath == item.sourceURL.path {
                preloadedWavTask = cached.task
                prefetchedAudio = nil
            } else {
                prefetchedAudio?.task.cancel()
                prefetchedAudio = nil
                preloadedWavTask = nil
            }

            // Look ahead to next queued video so ffmpeg runs concurrently while whisper-cli runs on current video
            if !item.isSubtitleFile, let peekIdx = items.indices.first(where: { idx in
                guard idx > nextIdx, !items[idx].isSubtitleFile else { return false }
                if case .queued = items[idx].status { return true }
                return false
            }) {
                let peekURL = items[peekIdx].sourceURL
                let peekTask = Task.detached(priority: .utility) { () throws -> URL in
                    let preDir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("localocr_sub_pre_\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: preDir, withIntermediateDirectories: true)
                    let wavURL = preDir.appendingPathComponent("audio_16k.wav")
                    try await Self.runFFmpeg(
                        ffmpegBin: ffmpegBin,
                        inputPath: peekURL.path,
                        outputWavPath: wavURL.path,
                        box: box
                    )
                    return wavURL
                }
                prefetchedAudio = (peekURL.path, peekTask)
            }

            items[nextIdx].status = item.isSubtitleFile ? .transcribing(percent: 25) : .extractingAudio
            telemetry?.enterStage(
                .subtitles,
                stage: item.isSubtitleFile ? .subTranslate : .subExtractAudio,
                blueprint: blueprint,
                progress: item.isSubtitleFile ? 0.25 : 0.05,
                detail: item.fileName
            )
            updateRunningProgress(
                completedFiles: completedCount,
                totalFiles: totalCount,
                currentFile: item.fileName,
                filePercent: item.isSubtitleFile ? 25 : 2,
                stage: item.isSubtitleFile ? L10n.now("翻译字幕", "Translating subtitles") : L10n.now("提取音轨", "Extracting audio"),
                jobStart: jobStart
            )

            do {
                let doneSoFar = completedCount
                var outputs: [BatchOutputFile]

                if item.isSubtitleFile {
                    let effSubMode: SubtitleTranslateMode = (trMode == .none) ? .bilingual : trMode
                    updateRunningProgress(
                        completedFiles: doneSoFar,
                        totalFiles: totalCount,
                        currentFile: item.fileName,
                        filePercent: 25,
                        stage: L10n.now("翻译字幕 (\(trTargetLang.shortBadge))…", "Translating subtitles (\(trTargetLang.shortBadge))…"),
                        jobStart: jobStart
                    )
                    let trURLs = try await trService.translateSubtitleFile(
                        subtitleURL: item.sourceURL,
                        outDir: outDirURL,
                        targetLang: trTargetLang,
                        engine: trEngine,
                        mode: effSubMode,
                        exportSRT: wantSRT || !wantASS,
                        exportASS: wantASS,
                        mlxManager: mlxMgr,
                        options: trOptions
                    )
                    outputs = trURLs.map { BatchOutputFile(name: $0.lastPathComponent, path: $0.path) }
                } else {
                    let (rawOutputs, internalSRT, speakerOutcome) = try await Self.processSingleMedia(
                        sourceURL: item.sourceURL,
                        outDirURL: outDirURL,
                        ffmpegBin: ffmpegBin,
                        whisperBin: whisperBin,
                        chain: chain,
                        vadModel: vadModel,
                        language: language.rawValue,
                        formats: effectiveFormats,
                        forceInternalSRT: needsInternalSRT,
                        prompt: prompt,
                        threads: pCores,
                        cpuOnly: cpuOnly,
                        vadThreshold: vadThreshold,
                        maxSegmentSeconds: maxSegmentSeconds,
                        preloadedWavTask: preloadedWavTask,
                        speakerJob: speakerJob,
                        box: box,
                        onStageProgress: { [weak self] pct, stage in
                            Task { @MainActor in
                                guard let self,
                                      let idx = self.items.firstIndex(where: { $0.id == itemID }) else { return }
                                // Below 10 the audio is still being extracted; from 10 on whisper is running.
                                if pct < 10 {
                                    self.items[idx].status = .extractingAudio
                                    let isVAD = stage.contains("VAD") || stage.contains("人声") || stage.lowercased().contains("speech")
                                    self.telemetry?.enterStage(
                                        .subtitles,
                                        stage: isVAD ? .subVAD : .subExtractAudio,
                                        blueprint: blueprint,
                                        progress: Double(pct) / 100.0,
                                        detail: stage
                                    )
                                } else {
                                    self.items[idx].status = .transcribing(percent: pct)
                                    self.telemetry?.enterStage(
                                        .subtitles,
                                        stage: .subTranscribe,
                                        blueprint: blueprint,
                                        progress: Double(pct) / 100.0,
                                        detail: stage
                                    )
                                }
                                self.updateRunningProgress(
                                    completedFiles: doneSoFar,
                                    totalFiles: max(1, self.items.count),
                                    currentFile: item.fileName,
                                    filePercent: pct,
                                    stage: stage,
                                    jobStart: jobStart
                                )
                            }
                        }
                    )
                    outputs = rawOutputs

                    if Task.isCancelled || box.isCancelled {
                        setJobState(.cancelled)
                        return
                    }

                    // Stage B & C: Two-stage terminology correction (instant phonetic + optional LLM proofreading)
                    if let srtURL = internalSRT,
                       (phoneticEnabled || llmProofreadMode != .off),
                       let rawSRTText = try? String(contentsOf: srtURL, encoding: .utf8) {
                        var cues = TranslationService.parseSubtitleCues(rawSRTText, fileExtension: "srt")
                        var cuesModified = false
                        var suspectIndices = Set<Int>()
                        var candidateTerms: [String] = []

                        if phoneticEnabled && !cues.isEmpty {
                            telemetry?.enterStage(.subtitles, stage: .subPhoneticFix, blueprint: blueprint, progress: 0.92, detail: L10n.now("同音纠错中", "Sound-alike fix"))
                            updateRunningProgress(
                                completedFiles: doneSoFar,
                                totalFiles: max(1, items.count),
                                currentFile: item.fileName,
                                filePercent: 98,
                                stage: L10n.now("同音专业术语纠错中…", "Correcting terms that sound alike…"),
                                jobStart: jobStart
                            )
                            let cuesSnapshot = cues
                            let report = await Task.detached(priority: .userInitiated) {
                                SubtitleTermProcessor.applyLocalPhoneticCorrection(
                                    cues: cuesSnapshot,
                                    customHotwords: customHotwords,
                                    enabledPackEntries: enabledPackEntries
                                )
                            }.value
                            if report.directReplacementCount > 0 {
                                cues = report.correctedCues
                                cuesModified = true
                            }
                            suspectIndices = report.suspectCueIndices
                            candidateTerms = report.matchedCandidateTerms
                        }

                        if llmProofreadMode != .off && !cues.isEmpty {
                            let shouldRunLLM = (llmProofreadMode == .always) || !suspectIndices.isEmpty
                            if shouldRunLLM {
                                telemetry?.enterStage(.subtitles, stage: .subLLMProofread, blueprint: blueprint, progress: 0.95, detail: L10n.now("上下文精校中", "Proofreading"))
                                updateRunningProgress(
                                    completedFiles: doneSoFar,
                                    totalFiles: max(1, items.count),
                                    currentFile: item.fileName,
                                    filePercent: 99,
                                    stage: L10n.now("AI 上下文术语精校中…", "Proofreading terms with a language model…"),
                                    jobStart: jobStart
                                )
                                var activeMLXBaseURL: URL? = nil
                                if llmProofreadProvider == .localMLX, let mlxMgr {
                                    activeMLXBaseURL = try? await mlxMgr.ensureRunning()
                                }
                                let proofRes = await SubtitleTermProcessor.proofreadWithLLM(
                                    cues: cues,
                                    mode: llmProofreadMode,
                                    provider: llmProofreadProvider,
                                    suspectCueIndices: suspectIndices,
                                    candidateTerms: candidateTerms,
                                    customHotwords: customHotwords,
                                    enabledPackEntries: enabledPackEntries,
                                    mlxBaseURL: activeMLXBaseURL,
                                    mlxModel: proofreadMLXModel,
                                    apiBaseURL: settings.customAPIBaseURL,
                                    apiKey: apiKey,
                                    apiModel: settings.customAPIModel
                                )
                                if proofRes.editedCount > 0 {
                                    cues = proofRes.cues
                                    cuesModified = true
                                }
                            }
                        }

                        if cuesModified {
                            let stemURL = srtURL.deletingPathExtension()
                            try? SubtitleTermProcessor.renderSRT(cues: cues).write(to: srtURL, atomically: true, encoding: .utf8)
                            if effectiveFormats.contains(.vtt) {
                                let vttURL = URL(fileURLWithPath: stemURL.path + ".vtt")
                                try? SubtitleTermProcessor.renderVTT(cues: cues).write(to: vttURL, atomically: true, encoding: .utf8)
                            }
                            if effectiveFormats.contains(.txt) {
                                let txtURL = URL(fileURLWithPath: stemURL.path + ".txt")
                                try? SubtitleTermProcessor.renderTXT(cues: cues).write(to: txtURL, atomically: true, encoding: .utf8)
                            }
                            if wantASS {
                                let assURL = URL(fileURLWithPath: stemURL.path + ".ass")
                                try? TranslationService.writeASSFile(cues: cues, translations: nil, to: assURL, mode: .none)
                            }
                        }
                    }

                    var speakerNames: [String] = []
                    switch speakerOutcome {
                    case .labelled(let result, let notice):
                        telemetry?.enterStage(.subtitles, stage: .subSpeakers, blueprint: blueprint, progress: 0.90, detail: L10n.now("标注说话人", "Labelling speakers"))
                        if let srtURL = internalSRT {
                            speakerNames = Self.applySpeakers(result, to: srtURL, formats: effectiveFormats, chinese: language == .zh)
                        }
                        if let notice { ModelNoticeCenter.shared.post(notice) } else { ModelNoticeCenter.shared.clear(role: .speakers) }
                    case .failed(let notice):
                        ModelNoticeCenter.shared.post(notice)
                    case .off:
                        break
                    }

                    if trMode != .none, let srtURL = internalSRT {
                        telemetry?.enterStage(.subtitles, stage: .subTranslate, blueprint: blueprint, progress: 0.97, detail: L10n.now("翻译字幕中", "Translating"))
                        updateRunningProgress(
                            completedFiles: doneSoFar,
                            totalFiles: max(1, items.count),
                            currentFile: item.fileName,
                            filePercent: 99,
                            stage: L10n.now("正在翻译字幕 (\(trTargetLang.shortBadge))…", "Translating subtitles (\(trTargetLang.shortBadge))…"),
                            jobStart: jobStart
                        )
                        let trURLs = try await trService.translateSubtitleFile(
                            subtitleURL: srtURL,
                            outDir: outDirURL,
                            targetLang: trTargetLang,
                            engine: trEngine,
                            mode: trMode,
                            exportSRT: wantSRT || !wantASS,
                            exportASS: wantASS,
                            mlxManager: mlxMgr,
                            options: trOptions
                        )
                        for trURL in trURLs {
                            outputs.append(BatchOutputFile(name: trURL.lastPathComponent, path: trURL.path))
                        }
                    }

                    if let internalSRT {
                        let editable = wantSRT ? internalSRT : Self.stashForProofreading(internalSRT)
                        if let editable, !speakerNames.isEmpty {
                            SpeakerNamesFile.save(speakerNames, for: editable)
                        }
                        if let idx = items.firstIndex(where: { $0.id == itemID }) {
                            items[idx].editableSubtitlePath = editable?.path
                        }
                    }
                }

                let fileElapsed = CFAbsoluteTimeGetCurrent() - fileStart
                if let idx = items.firstIndex(where: { $0.id == itemID }) {
                    items[idx].status = .done(elapsedSec: fileElapsed, outputs: outputs)
                }
                totalOutputsCount += outputs.count
                completedCount += 1
            } catch is CancellationError {
                telemetry?.reset(.subtitles)
                setJobState(.cancelled)
                return
            } catch {
                telemetry?.failStage(.subtitles, stage: .subTranscribe, message: error.localizedDescription)
                if let idx = items.firstIndex(where: { $0.id == itemID }) {
                    items[idx].status = .error(error.localizedDescription)
                }
                completedCount += 1
            }
        }

        let totalElapsed = CFAbsoluteTimeGetCurrent() - jobStart
        let doneCount = items.filter { if case .done = $0.status { return true }; return false }.count
        if doneCount > 0 {
            telemetry?.finishRun(.subtitles, blueprint: blueprint, outputCount: max(doneCount, totalOutputsCount))
        }
        setJobState(.completed(
            completed: doneCount,
            total: items.count,
            elapsedSec: totalElapsed,
            outputSummary: lastOutputDirSummary
        ))
        if doneCount > 0 {
            onCompletedSound?()
        }
    }

    private func updateRunningProgress(
        completedFiles: Int,
        totalFiles: Int,
        currentFile: String,
        filePercent: Int,
        stage: String,
        jobStart: CFAbsoluteTime
    ) {
        let elapsed = CFAbsoluteTimeGetCurrent() - jobStart
        let overallFrac = (Double(completedFiles) + Double(filePercent) / 100.0) / Double(max(1, totalFiles))
        let overallPct = min(99, max(1, Int((overallFrac * 100.0).rounded())))
        let eta: Double? = overallFrac > 0.04 ? max(0, elapsed * (1.0 - overallFrac) / overallFrac) : nil
        setJobState(.running(SubtitleRunningProgress(
            completedFiles: completedFiles,
            totalFiles: totalFiles,
            currentFile: currentFile,
            filePercent: filePercent,
            overallPercent: overallPct,
            stage: stage,
            elapsedSec: elapsed,
            etaSec: eta
        )))
    }

    public nonisolated static func resolveRetranslateMode(
        requested: SubtitleTranslateMode?,
        configured: SubtitleTranslateMode
    ) -> SubtitleTranslateMode {
        if let requested, requested != .none { return requested }
        return configured == .none ? .bilingual : configured
    }

    /// Re-translates a proofread subtitle file using the current translation engine, lexicon, and API settings.
    @MainActor
    public func retranslateSubtitle(
        fileURL: URL,
        mode: SubtitleTranslateMode? = nil
    ) async throws -> [URL] {
        let effectiveMode = Self.resolveRetranslateMode(requested: mode, configured: settings.subtitleTranslateMode)
        let glossaryPayload = lexiconStore?.translationGlossaryPayload() ?? ""
        let apiKey = KeychainStore.loadAPIKey() ?? ""
        let options = TranslationRequestOptions(
            persona: settings.translationPersona == .general ? .subtitle : settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: glossaryPayload.isEmpty ? nil : glossaryPayload,
            mlxModel: ModelResolver.modelArgument(.translateLocal, settings: settings),
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: apiKey,
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled
        )
        let exportASS = settings.subtitleFormats.contains(.ass)
        let exportSRT = settings.subtitleFormats.contains(.srt) || !exportASS
        return try await translationService.translateSubtitleFile(
            subtitleURL: fileURL,
            outDir: fileURL.deletingLastPathComponent(),
            targetLang: settings.translationTargetLang,
            engine: settings.translationEngine,
            mode: effectiveMode,
            exportSRT: exportSRT,
            exportASS: exportASS,
            mlxManager: mlxManager,
            options: options
        )
    }

    private func setJobState(_ newState: SubtitleJobState) {
        jobState = newState
        if case .failed(let msg) = newState {
            DiagnosticSessionStore.shared.record(level: .error, domain: .subtitlesAndAudio, source: "SubtitleManager", message: msg)
        }
        onProgressChanged?(newState)
    }

    private nonisolated static func is16kMonoPCMWav(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "wav",
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 44), data.count >= 44 else { return false }
        let riff = String(decoding: data[0..<4], as: UTF8.self)
        let wave = String(decoding: data[8..<12], as: UTF8.self)
        let fmt = String(decoding: data[12..<16], as: UTF8.self)
        guard riff == "RIFF", wave == "WAVE", fmt == "fmt " else { return false }
        let audioFmt = UInt16(data[20]) | (UInt16(data[21]) << 8)
        let channels = UInt16(data[22]) | (UInt16(data[23]) << 8)
        let sampleRate = UInt32(data[24]) | (UInt32(data[25]) << 8) | (UInt32(data[26]) << 16) | (UInt32(data[27]) << 24)
        let bitsPerSample = UInt16(data[34]) | (UInt16(data[35]) << 8)
        return audioFmt == 1 && channels == 1 && sampleRate == 16000 && bitsPerSample == 16
    }

    /// Moves an internal-only transcript into Application Support so it can still be proofread later.
    nonisolated static func stashForProofreading(_ srt: URL) -> URL? {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            try? fm.removeItem(at: srt)
            return nil
        }
        let dir = base.appendingPathComponent("LocalOCR/SubtitleProofread/\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(srt.lastPathComponent)
            try fm.moveItem(at: srt, to: dest)
            return dest
        } catch {
            try? fm.removeItem(at: srt)
            return nil
        }
    }

    /// Re-recognises individual cues of `mediaURL` with `extraTerms` put first in the Whisper prompt.
    /// Returns one text per range (empty when Whisper heard nothing). Used by the proofreading editor
    /// after the user fixes a term. All ranges go through Whisper in one run: the clips are joined with
    /// 1.5 s of silence between them and the result is split back by timestamps. The prompt holds only
    /// the corrected word, 本次专属词 and pinned terms, so the scored long tail cannot pull the result
    /// towards unrelated words.
    public func retranscribe(
        mediaURL: URL,
        ranges: [(start: Double, end: Double)],
        extraTerms: [String],
        onProgress: ((Int, Int) -> Void)? = nil
    ) async throws -> [String] {
        let basePath = (settings.transcribeBasePath as NSString).expandingTildeInPath
        let whisperBin = LocalModelScanner.findWhisperCLI(transcribeBasePath: basePath) ?? ""
        let chain = TranscribeChain.make(settings: settings)
        guard chain.primary != nil else {
            throw SubtitleRunnerError.message(L10n.now("未找到可用的转写模型：\(settings.subtitleModel)", "No usable transcription model: \(settings.subtitleModel)"))
        }
        guard !chain.runnable(whisperCLI: whisperBin).isEmpty else {
            throw SubtitleRunnerError.message(L10n.now("未找到 whisper-cli", "whisper-cli not found"))
        }
        guard let ffmpegBin = LocalModelScanner.findExecutable("ffmpeg") else {
            throw SubtitleRunnerError.message(L10n.now("未找到 ffmpeg", "ffmpeg not found"))
        }
        guard !ranges.isEmpty else { return [] }
        let language = settings.subtitleLanguage
        let hotwords = (extraTerms + [settings.subtitleCustomHotwords]).joined(separator: "\n")
        let prompt = lexiconStore?.whisperPrompt(sessionHotwords: hotwords, language: language, modelID: settings.subtitleModel, essentialsOnly: true)
            ?? LexiconAllocator.whisperPrompt(terms: extraTerms, language: language)
        let cpuOnly = settings.computeDeviceMode == .cpuOnly
        let threads = LocalModelScanner.performanceCoreCount()

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_resub_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let box = ActiveProcessBox()
        // 1. Cut each cue (with a little margin) to 16 kHz mono PCM.
        var clips: [Data] = []
        for (i, range) in ranges.enumerated() {
            try Task.checkCancellation()
            onProgress?(i, ranges.count + 1)
            let wav = tmpDir.appendingPathComponent("seg\(i).wav")
            let start = max(0, range.start - 0.15)
            let duration = max(0.6, range.end - range.start + 0.3)
            try await Self.runFFmpeg(
                ffmpegBin: ffmpegBin,
                inputPath: mediaURL.path,
                outputWavPath: wav.path,
                box: box,
                segment: (start, duration)
            )
            clips.append(Self.pcmSamples(ofWav: wav))
        }
        // 2. Join them with silence and remember where each clip sits.
        let joined = Self.joinClips(clips, gapSeconds: 1.5)
        let combined = tmpDir.appendingPathComponent("joined.wav")
        try Self.writeWav(pcm: joined.pcm, to: combined)

        // 3. One Whisper run with timestamps, split back by clip.
        onProgress?(ranges.count, ranges.count + 1)
        let prefix = tmpDir.appendingPathComponent("joined").path
        try await Self.runTranscription(
            chain: chain,
            whisperBin: whisperBin,
            language: language.rawValue,
            formats: [.srt],
            forceSRT: true,
            outPrefix: prefix,
            prompt: prompt,
            threads: threads,
            cpuOnly: cpuOnly,
            wavPath: combined.path,
            box: box,
            onWhisperPercent: { _ in }
        )
        var raw = (try? String(contentsOfFile: prefix + ".srt", encoding: .utf8)) ?? ""
        if language == .zh { raw = Self.simplifiedChinese(raw) }
        let cues = TranslationService.parseSubtitleCues(raw, fileExtension: "srt")
        var buckets = Array(repeating: [String](), count: ranges.count)
        for cue in cues {
            guard let timing = SubtitleTiming.parse(cue.timing) else { continue }
            let mid = (timing.start + timing.end) / 2
            guard let slot = joined.spans.firstIndex(where: { mid >= $0.start - 0.75 && mid <= $0.end + 0.75 }) else { continue }
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { buckets[slot].append(text) }
        }
        onProgress?(ranges.count + 1, ranges.count + 1)
        return buckets.map { parts in
            let cjk = parts.contains { $0.contains(where: SubtitleEditDiff.isHan) }
            return parts.joined(separator: cjk ? "" : " ")
        }
    }

    /// Puts speaker names on the finished transcript and rewrites the text exports from it. Returns the names.
    nonisolated static func applySpeakers(_ result: SpeakerAttributionResult, to srtURL: URL, formats: [SubtitleExportFormat], chinese: Bool) -> [String] {
        guard let raw = try? String(contentsOf: srtURL, encoding: .utf8) else { return [] }
        let cues = TranslationService.parseSubtitleCues(raw, fileExtension: "srt")
        guard !cues.isEmpty else { return [] }
        let (labelled, names) = result.apply(to: cues, chinese: chinese)
        let stem = srtURL.deletingPathExtension().path
        try? SubtitleTermProcessor.renderSRT(cues: labelled).write(to: srtURL, atomically: true, encoding: .utf8)
        if formats.contains(.vtt) {
            try? SubtitleTermProcessor.renderVTT(cues: labelled).write(toFile: stem + ".vtt", atomically: true, encoding: .utf8)
        }
        if formats.contains(.txt) {
            try? SubtitleTermProcessor.renderTXT(cues: labelled).write(toFile: stem + ".txt", atomically: true, encoding: .utf8)
        }
        if formats.contains(.ass) {
            try? TranslationService.writeASSFile(cues: labelled, translations: nil, to: URL(fileURLWithPath: stem + ".ass"), mode: .none)
        }
        return names
    }

    /// Whisper often answers Chinese in Traditional characters; the app's Chinese output is Simplified.
    public nonisolated static func simplifiedChinese(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    /// Converts Whisper's text outputs (`<prefix>.srt/.vtt/.txt/.lrc/.json…`) to Simplified Chinese in place.
    nonisolated static func simplifyOutputs(prefix: String) {
        for ext in ["srt", "vtt", "txt", "lrc", "json", "csv", "tsv"] {
            let path = "\(prefix).\(ext)"
            guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let converted = simplifiedChinese(raw)
            if converted != raw { try? converted.write(toFile: path, atomically: true, encoding: .utf8) }
        }
    }

    /// The 16-bit PCM payload of a WAV file written by `runFFmpeg` (its `data` chunk).
    nonisolated static func pcmSamples(ofWav url: URL) -> Data {
        guard let data = try? Data(contentsOf: url), data.count > 12 else { return Data() }
        var offset = 12
        while offset + 8 <= data.count {
            let id = String(decoding: data[offset..<offset + 4], as: UTF8.self)
            let size = data[offset + 4..<offset + 8].enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
            let body = offset + 8
            if id == "data" { return data.subdata(in: body..<min(data.count, body + size)) }
            offset = body + size + (size & 1)
        }
        return Data()
    }

    /// Joins 16 kHz mono clips with `gapSeconds` of silence; spans are each clip's place in seconds.
    nonisolated static func joinClips(_ clips: [Data], gapSeconds: Double) -> (pcm: Data, spans: [(start: Double, end: Double)]) {
        let bytesPerSecond = 16_000 * 2
        let gap = Data(count: Int(gapSeconds * Double(bytesPerSecond)) & ~1)
        var pcm = Data()
        var spans: [(start: Double, end: Double)] = []
        for (i, clip) in clips.enumerated() {
            if i > 0 { pcm.append(gap) }
            let start = Double(pcm.count) / Double(bytesPerSecond)
            pcm.append(clip)
            spans.append((start, Double(pcm.count) / Double(bytesPerSecond)))
        }
        pcm.append(gap)
        return (pcm, spans)
    }

    nonisolated static func writeWav(pcm: Data, to url: URL) throws {
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        var out = Data("RIFF".utf8)
        out.append(le32(36 + pcm.count))
        out.append(Data("WAVEfmt ".utf8))
        out.append(le32(16))
        out.append(le16(1))
        out.append(le16(1))
        out.append(le32(16_000))
        out.append(le32(32_000))
        out.append(le16(2))
        out.append(le16(16))
        out.append(Data("data".utf8))
        out.append(le32(pcm.count))
        out.append(pcm)
        try out.write(to: url)
    }

    private nonisolated static func processSingleMedia(
        sourceURL: URL,
        outDirURL: URL,
        ffmpegBin: String,
        whisperBin: String,
        chain: TranscribeChain,
        vadModel: URL?,
        language: String,
        formats: [SubtitleExportFormat],
        forceInternalSRT: Bool,
        prompt: String,
        threads: Int,
        cpuOnly: Bool,
        vadThreshold: Double = 0.50,
        maxSegmentSeconds: Double = 20.0,
        preloadedWavTask: Task<URL, Error>?,
        speakerJob: SpeakerJob? = nil,
        box: ActiveProcessBox,
        onStageProgress: @escaping @Sendable (Int, String) -> Void
    ) async throws -> ([BatchOutputFile], URL?, SpeakerOutcome) {
        try FileManager.default.createDirectory(at: outDirURL, withIntermediateDirectories: true)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_sub_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        var cleanupDirs: [URL] = [tmpDir]
        defer {
            for dir in cleanupDirs {
                try? FileManager.default.removeItem(at: dir)
            }
        }

        let wavPath: String
        if is16kMonoPCMWav(sourceURL) {
            wavPath = sourceURL.path
            onStageProgress(10, L10n.now("直通 16kHz WAV", "Using the 16 kHz WAV directly"))
        } else if let preloadedWavTask, let preWav = try? await preloadedWavTask.value {
            cleanupDirs.append(preWav.deletingLastPathComponent())
            wavPath = preWav.path
            onStageProgress(10, L10n.now("已预提取音轨，开始识别", "Audio ready; transcribing"))
        } else {
            let tmpWav = tmpDir.appendingPathComponent("audio_16k.wav")
            onStageProgress(3, L10n.now("正在提取音轨", "Extracting audio"))
            try await runFFmpeg(
                ffmpegBin: ffmpegBin,
                inputPath: sourceURL.path,
                outputWavPath: tmpWav.path,
                box: box
            )
            wavPath = tmpWav.path
        }

        if box.isCancelled || Task.isCancelled {
            throw CancellationError()
        }

        // 2. Run whisper-cli with CoreML + Metal + -pp progress streaming
        let rawStem = sourceURL.deletingPathExtension().lastPathComponent
        let safeOutSample = TranslationService.safeOutputURL(in: outDirURL, stem: rawStem, suffix: "_bilingual.srt")
        let effectiveStem: String
        if safeOutSample.lastPathComponent.hasPrefix(rawStem) && rawStem.utf8.count <= 216 {
            effectiveStem = rawStem
        } else {
            let suffix = "_bilingual.srt"
            let name = safeOutSample.lastPathComponent
            effectiveStem = name.hasSuffix(suffix) ? String(name.dropLast(suffix.count)) : rawStem
        }
        let outPrefix = outDirURL.appendingPathComponent(effectiveStem).path
        onStageProgress(10, cpuOnly ? L10n.now("正在用处理器识别语音", "Transcribing on the CPU") : L10n.now("正在加速识别语音", "Transcribing"))
        let vadArgs = whisperBin.isEmpty ? [] : WhisperVADSupport.arguments(whisperBin: whisperBin, vadModel: vadModel, threshold: vadThreshold)

        try await runTranscription(
            chain: chain,
            whisperBin: whisperBin,
            language: language,
            formats: formats,
            forceSRT: forceInternalSRT,
            outPrefix: outPrefix,
            prompt: prompt,
            threads: threads,
            cpuOnly: cpuOnly,
            vadArgs: vadArgs,
            maxSegmentSeconds: maxSegmentSeconds,
            extraArgs: speakerJob?.isRunnable == true ? ["-ojf"] : [],
            wavPath: wavPath,
            box: box,
            onWhisperPercent: { pct in
                let mapped = 10 + Int((Double(pct) * (speakerJob?.isRunnable == true ? 0.84 : 0.88)).rounded())
                onStageProgress(mapped, L10n.now("生成字幕中 (\(pct)%)", "Making subtitles (\(pct)%)"))
            }
        )

        if box.isCancelled || Task.isCancelled {
            throw CancellationError()
        }
        if language == SubtitleLanguage.zh.rawValue {
            simplifyOutputs(prefix: outPrefix)
        }

        // Who spoke when: word times come from whisper's JSON, which the user did not ask for and is moved away.
        var speakerOutcome = SpeakerOutcome.off
        if let speakerJob {
            let json = tmpDir.appendingPathComponent("words.json")
            try? FileManager.default.moveItem(atPath: "\(outPrefix).json", toPath: json.path)
            if speakerJob.isRunnable { onStageProgress(95, L10n.now("正在区分说话人", "Telling speakers apart")) }
            speakerOutcome = await speakerJob.run(wavPath: wavPath, whisperJSON: json, chinese: language == SubtitleLanguage.zh.rawValue)
            if box.isCancelled || Task.isCancelled { throw CancellationError() }
        }

        let tidySRTPath = "\(outPrefix).srt"
        if let rawSRT = try? String(contentsOfFile: tidySRTPath, encoding: .utf8) {
            let tidy = SubtitleTidy.tidySRT(rawSRT, chinese: language == SubtitleLanguage.zh.rawValue ? true : nil)
            if tidy != rawSRT {
                try? tidy.write(toFile: tidySRTPath, atomically: true, encoding: .utf8)
                // Keep the other text formats whisper wrote in step with the tidied cues.
                let cues = TranslationService.parseSubtitleCues(tidy, fileExtension: "srt")
                if FileManager.default.fileExists(atPath: "\(outPrefix).vtt") {
                    try? SubtitleTermProcessor.renderVTT(cues: cues).write(toFile: "\(outPrefix).vtt", atomically: true, encoding: .utf8)
                }
                if FileManager.default.fileExists(atPath: "\(outPrefix).txt") {
                    try? SubtitleTermProcessor.renderTXT(cues: cues).write(toFile: "\(outPrefix).txt", atomically: true, encoding: .utf8)
                }
            }
        }

        var written: [BatchOutputFile] = []
        let srtURL = outDirURL.appendingPathComponent("\(effectiveStem).srt")
        let wantASS = formats.contains(.ass)
        let wantSRT = formats.contains(.srt)

        if wantASS, FileManager.default.fileExists(atPath: srtURL.path),
           let rawSRT = try? String(contentsOf: srtURL, encoding: .utf8) {
            let cues = TranslationService.parseSubtitleCues(rawSRT, fileExtension: "srt")
            if !cues.isEmpty {
                let assURL = outDirURL.appendingPathComponent("\(effectiveStem).ass")
                try? TranslationService.writeASSFile(cues: cues, translations: nil, to: assURL, mode: .none)
                if FileManager.default.fileExists(atPath: assURL.path) {
                    written.append(BatchOutputFile(name: assURL.lastPathComponent, path: assURL.path))
                }
            }
        }

        for fmt in formats where fmt != .ass {
            let outURL = outDirURL.appendingPathComponent("\(effectiveStem).\(fmt.rawValue)")
            if FileManager.default.fileExists(atPath: outURL.path) {
                written.append(BatchOutputFile(name: outURL.lastPathComponent, path: outURL.path))
            }
        }
        guard !written.isEmpty else {
            throw SubtitleRunnerError.message(L10n.now("未生成字幕文件，请检查音轨或模型配置", "No subtitle file was written; check the audio track or the model"))
        }
        let internalSRT = (wantSRT || wantASS || forceInternalSRT) && FileManager.default.fileExists(atPath: srtURL.path) ? srtURL : nil
        return (written, internalSRT, speakerOutcome)
    }

    public nonisolated static func friendlyFFmpegError(_ raw: String, lang: AppLanguage) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return L10n.t("无法提取音轨，请检查文件是否有效", "Could not extract audio; check if the file is valid", lang)
        }
        let cleaned = trimmed
            .replacingOccurrences(of: #"\[[^\]]*@\s*0x[0-9a-fA-F]+\]\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()
        if lower.contains("moov atom not found")
            || lower.contains("invalid data found when processing input")
            || lower.contains("error opening input") {
            return L10n.t(
                "无法读取音视频轨：文件可能已损坏或并非有效媒体文件",
                "Could not read media track: file may be corrupted or invalid",
                lang
            )
        }
        if lower.contains("does not contain any stream") || lower.contains("matches no streams") {
            return L10n.t(
                "该文件不包含音频轨，无法生成字幕",
                "This file contains no audio track for transcription",
                lang
            )
        }
        if lower.contains("no such file or directory") {
            return L10n.t(
                "找不到原文件，可能已被移动或删除",
                "Original file not found; it may have been moved or deleted",
                lang
            )
        }
        if lower.contains("permission denied") {
            return L10n.t(
                "没有读取该文件的权限",
                "Permission denied when reading this file",
                lang
            )
        }
        let firstLine = cleaned.split(whereSeparator: \.isNewline).first.map(String.init) ?? cleaned
        return String(firstLine.prefix(180))
    }

    private nonisolated static func runFFmpeg(
        ffmpegBin: String,
        inputPath: String,
        outputWavPath: String,
        box: ActiveProcessBox,
        segment: (start: Double, duration: Double)? = nil
    ) async throws {
        try await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpegBin)
            var args = ["-y", "-threads", "0"]
            if let segment {
                args += ["-ss", String(format: "%.3f", segment.start), "-t", String(format: "%.3f", segment.duration)]
            }
            args += [
                "-i", inputPath,
                "-map", "0:a:0?", "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le",
                outputWavPath, "-loglevel", "error",
            ]
            proc.arguments = args
            let errPipe = Pipe()
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            box.set(proc)
            try proc.run()
            proc.waitUntilExit()
            box.set(nil)
            if box.isCancelled { throw CancellationError() }
            if proc.terminationStatus != 0 {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                throw SubtitleRunnerError.message(msg?.isEmpty == false ? msg! : L10n.now("ffmpeg 提取音轨失败", "ffmpeg could not extract the audio"))
            }
        }.value
    }

    /// Transcribes with the chain's first model that runs: whisper.cpp through whisper-cli, other models through
    /// `speech_worker.py`. Both write the same files. A failure moves on to the next model and posts a notice;
    /// cancelling stops at once.
    private nonisolated static func runTranscription(
        chain: TranscribeChain,
        whisperBin: String,
        language: String,
        formats: [SubtitleExportFormat],
        forceSRT: Bool,
        outPrefix: String,
        prompt: String,
        threads: Int,
        cpuOnly: Bool,
        vadArgs: [String] = [],
        maxSegmentSeconds: Double = 20.0,
        extraArgs: [String] = [],
        wavPath: String,
        box: ActiveProcessBox,
        onWhisperPercent: @escaping @Sendable (Int) -> Void
    ) async throws {
        // Speaker labels need word times ("-ojf"): without an aligner, a model that gives only text goes after one that does.
        let chain = chain.forLanguage(language)
        let steps = (extraArgs.contains("-ojf") ? chain.forWordTimes() : chain).runnable(whisperCLI: whisperBin)
        var lastError: Error = SubtitleRunnerError.message(L10n.now("没有能运行的转写模型", "No transcription model can run"))
        for (index, step) in steps.enumerated() {
            do {
                if step.isMLX, let python = chain.python, let script = chain.workerScript {
                    var wanted = formats.compactMap { $0 == .ass ? nil : $0.rawValue }
                    if (formats.contains(.ass) || forceSRT) && !wanted.contains("srt") { wanted.append("srt") }
                    if extraArgs.contains("-ojf") { wanted.append("json") }
                    try await runSpeechWorker(
                        python: python,
                        arguments: SpeechWorkerRunner.arguments(
                            script: script, model: step.path, wav: wavPath, outPrefix: outPrefix, formats: wanted,
                            language: language, prompt: prompt, aligner: extraArgs.contains("-ojf") ? chain.aligner : nil,
                            maxSegmentSeconds: maxSegmentSeconds
                        ),
                        box: box,
                        onPercent: onWhisperPercent
                    )
                } else {
                    try await runWhisperCLI(
                        whisperBin: whisperBin, modelPath: step.path, language: language, formats: formats, forceSRT: forceSRT,
                        outPrefix: outPrefix, prompt: prompt, threads: threads, cpuOnly: cpuOnly, vadArgs: vadArgs,
                        extraArgs: extraArgs, wavPath: wavPath, box: box, onWhisperPercent: onWhisperPercent
                    )
                }
                return
            } catch {
                if box.isCancelled || Task.isCancelled || error is CancellationError { throw error }
                lastError = error
                if index + 1 < steps.count {
                    let notice = ModelFallbackNotice(role: .transcribe, failedID: step.id, usedID: steps[index + 1].id, reason: error.localizedDescription)
                    Task { @MainActor in ModelNoticeCenter.shared.post(notice) }
                }
            }
        }
        throw lastError
    }

    private nonisolated static func runSpeechWorker(
        python: String,
        arguments: [String],
        box: ActiveProcessBox,
        onPercent: @escaping @Sendable (Int) -> Void
    ) async throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: python)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        box.set(proc)
        try proc.run()
        let stdout = Task.detached(priority: .utility) { () -> String in
            String(decoding: (try? outPipe.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
        }
        var lastLines: [String] = []
        do {
            for try await line in errPipe.fileHandleForReading.bytes.lines {
                if box.isCancelled { break }
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if let pct = WhisperProgressParser.parsePercent(from: trimmed) {
                    onPercent(pct)
                } else if !trimmed.isEmpty {
                    lastLines.append(trimmed)
                    if lastLines.count > 20 { lastLines.removeFirst() }
                }
            }
        } catch {
            if !box.isCancelled { throw error }
        }
        await Task.detached(priority: .utility) { proc.waitUntilExit() }.value
        box.set(nil)
        if box.isCancelled { throw CancellationError() }
        let output = await stdout.value
        if proc.terminationStatus != 0 || SpeechWorkerRunner.summary(fromOutput: output) == nil {
            let tail = lastLines.suffix(2).joined(separator: " | ")
            throw SubtitleRunnerError.message(tail.isEmpty ? L10n.now("语音识别失败 (code \(proc.terminationStatus))", "Transcription failed (code \(proc.terminationStatus))") : tail)
        }
    }

    private nonisolated static func runWhisperCLI(
        whisperBin: String,
        modelPath: String,
        language: String,
        formats: [SubtitleExportFormat],
        forceSRT: Bool,
        outPrefix: String,
        prompt: String,
        threads: Int,
        cpuOnly: Bool,
        vadArgs: [String] = [],
        maxSegmentSeconds: Double = 20.0,
        extraArgs: [String] = [],
        wavPath: String,
        box: ActiveProcessBox,
        onWhisperPercent: @escaping @Sendable (Int) -> Void
    ) async throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: whisperBin)
        var args = [
            "-m", modelPath,
            "-l", language,
            "-t", String(max(2, threads)),
            "-pp",
            "-of", outPrefix,
        ]
        if cpuOnly {
            args.append("-ng")
        }
        for fmt in formats {
            if let flag = fmt.cliFlag {
                args.append(flag)
            }
        }
        if (formats.contains(.ass) || forceSRT) && !formats.contains(.srt) {
            args.append("-osrt")
        }
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--prompt", prompt])
        }
        args.append(contentsOf: vadArgs)
        args.append(contentsOf: extraArgs)
        args.append(wavPath)
        proc.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        box.set(proc)
        try proc.run()

        // Drain stdout in background so pipe never fills
        Task.detached(priority: .utility) {
            _ = try? outPipe.fileHandleForReading.readToEnd()
        }

        var lastLines: [String] = []
        do {
            for try await line in errPipe.fileHandleForReading.bytes.lines {
                if box.isCancelled { break }
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    lastLines.append(trimmed)
                    if lastLines.count > 20 { lastLines.removeFirst() }
                }
                if let pct = WhisperProgressParser.parsePercent(from: trimmed) {
                    onWhisperPercent(pct)
                }
            }
        } catch {
            if !box.isCancelled {
                throw error
            }
        }

        await Task.detached(priority: .utility) {
            proc.waitUntilExit()
        }.value
        box.set(nil)

        if box.isCancelled {
            throw CancellationError()
        }
        if proc.terminationStatus != 0 {
            let tail = lastLines.suffix(3).joined(separator: " | ")
            throw SubtitleRunnerError.message(tail.isEmpty ? L10n.now("whisper-cli 执行失败 (code \(proc.terminationStatus))", "whisper-cli failed (code \(proc.terminationStatus))") : tail)
        }
    }
}

public extension SubtitleManager {
    /// Short progress text for a file in the subtitle queue (used on meeting recording rows); nil when not queued or finished.
    func progressLabel(for url: URL, lang: AppLanguage) -> MeetingTranscriptionProgress? {
        guard let item = items.first(where: { $0.id == url.path }) else { return nil }
        switch item.status {
        case .queued: return .init(text: L10n.t("等待转字幕", "Waiting", lang), failed: false)
        case .extractingAudio: return .init(text: L10n.t("准备音频…", "Preparing audio…", lang), failed: false)
        case .transcribing(let pct): return .init(text: L10n.t("转字幕 \(pct)%", "Subtitles \(pct)%", lang), failed: false)
        case .error(let message): return .init(text: L10n.t("转字幕失败", "Subtitles failed", lang), failed: true, detail: message)
        case .done: return nil
        }
    }
}
