import Foundation
import Observation

private struct BatchStartPayload: Encodable {
    let inputs: [String]
    let formats: [String]
    let out_dir: String?
    let model: String
    let layout_model: String?
    let mode: String
    let engine_mode: String
    let dpi: Int
    let recursive: Bool
    let translate_enabled: Bool
    let translate_target_lang: String
    let translate_engine: String
    let translate_model: String
    let translate_persona: String?
    let custom_persona_prompt: String?
    let glossary: String?
    let api_base_url: String?
    let api_key: String?
    let api_model: String?
    let comic_sfx_strategy: String?
    let comic_vertical_typesetting: Bool?
    let comic_pdf_compression: Bool?
    /// Paths of the models the comic / PDF translation chain uses (nil = step skipped, simpler fallback).
    let text_regions_model: String?
    let inpaint_model: String?
    let crop_reader_model: String?
    let second_text_regions_model: String?
}

private struct BatchStartResponse: Decodable {
    let job_id: String
    let total: Int
    let files: [String]
}

private struct BatchPollResponse: Decodable {
    struct OutputMeta: Decodable {
        let name: String
        let path: String
    }
    struct ItemMeta: Decodable {
        let name: String
        let source_path: String
        let status: String
        let elapsed_sec: Double?
        let current_page: Int?
        let total_pages: Int?
        let outputs: [OutputMeta]?
        let error: String?
    }

    let job_id: String
    let status: String
    let stage: String?
    let stage_id: String?
    let total: Int
    let completed: Int
    let current_file: String?
    let current_page: Int?
    let total_pages: Int?
    let overall_percent: Int?
    let current_engine: String?
    let vision_pages: Int?
    let mlx_pages: Int?
    let elapsed_sec: Double?
    let eta_sec: Double?
    let output_dir: String?
    let items: [ItemMeta]
    let error: String?
}

@MainActor
@Observable
public final class BatchOCRManager {
    public private(set) var items: [BatchQueueItem] = []
    public private(set) var jobState: BatchJobState = .idle
    public private(set) var activeJobID: String?
    public var onProgressChanged: ((BatchJobState) -> Void)?
    public var telemetry: PipelineTelemetryStore?

    private let settings: AppSettings
    private let mlxManager: MLXServerManager
    private let lexiconStore: LexiconStore?
    private var pollTask: Task<Void, Never>?

    public init(settings: AppSettings, mlxManager: MLXServerManager, lexiconStore: LexiconStore? = nil) {
        self.settings = settings
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
    }

    public nonisolated static func collectSupportedFiles(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var collected: [URL] = []
        var seen = Set<String>()

        func appendIfSupported(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard OCRCoordinator.supportedDropExtensions.contains(ext) else { return }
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
                    if OCRCoordinator.supportedDropExtensions.contains(item.pathExtension.lowercased()) {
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

    public func addInputs(_ urls: [URL]) {
        let files = Self.collectSupportedFiles(from: urls)
        appendCollectedFiles(files)
    }

    public func addInputsAsync(_ urls: [URL], onComplete: (@MainActor () -> Void)? = nil) {
        guard !urls.isEmpty else {
            onComplete?()
            return
        }
        let hasDirectory = urls.contains { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if !hasDirectory {
            addInputs(urls)
            onComplete?()
            return
        }
        Task.detached(priority: .userInitiated) {
            let files = Self.collectSupportedFiles(from: urls)
            await MainActor.run { [weak self] in
                self?.appendCollectedFiles(files)
                onComplete?()
            }
        }
    }

    private func appendCollectedFiles(_ files: [URL]) {
        guard !files.isEmpty else { return }

        if !jobState.isRunning {
            var existing = Set(items.map(\.id))
            for file in files where existing.insert(file.path).inserted {
                items.append(BatchQueueItem(sourceURL: file, status: .queued))
            }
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

    public func toggleFormat(_ format: BatchExportFormat) {
        var next = settings.batchFormats
        if next.contains(format) {
            if next.count > 1 {
                next.remove(format)
            }
        } else {
            next.insert(format)
        }
        settings.batchFormats = next
    }

    public func startBatch() {
        guard !items.isEmpty, !jobState.isRunning else { return }
        for idx in items.indices {
            items[idx].status = .queued
        }

        setJobState(.starting)
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            await self?.runBatchFlow()
        }
    }

    public func cancelBatch() {
        guard let jobID = activeJobID else {
            pollTask?.cancel()
            setJobState(.cancelled)
            return
        }
        let baseURL = mlxManager.baseURL
        Task {
            var req = URLRequest(url: baseURL.appendingPathComponent("api/batch/\(jobID)/cancel"))
            BackendAuth.authorize(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 3
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    public nonisolated static func matchingItemIndex(
        forSourcePath rawPath: String,
        in items: [BatchQueueItem]
    ) -> Int? {
        if let exact = items.firstIndex(where: { $0.sourceURL.path == rawPath }) {
            return exact
        }
        let targetResolved = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL.path
        if let resolved = items.firstIndex(where: {
            $0.sourceURL.resolvingSymlinksInPath().standardizedFileURL.path == targetResolved
        }) {
            return resolved
        }
        let targetName = URL(fileURLWithPath: rawPath).lastPathComponent
        let matchesByName = items.indices.filter { items[$0].fileName == targetName }
        return matchesByName.count == 1 ? matchesByName[0] : nil
    }

    public nonisolated static func parseSSEDataLine(_ line: String) -> Data? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return nil }
        return payload.data(using: .utf8)
    }

    public nonisolated static func resolveStageID(stageID: String?, stageText: String?) -> PipelineStageID {
        if let raw = stageID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let parsed = PipelineStageID(rawValue: raw) {
            return parsed
        }
        let s = (stageText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("解包") || s.contains("准备") || s.contains("排队") { return .batchIngest }
        if s.contains("气泡") || s.contains("版面") || s.contains("文字区域") { return .batchLayout }
        if s.contains("小字") || s.contains("补读") { return .batchCropText }
        if s.contains("擦字") || s.contains("补画") || s.contains("合成") { return .batchInpaint }
        if s.contains("翻译") || s.contains("精翻") { return .batchTranslate }
        if s.contains("导出") || s.contains("打包") || s.contains("ZIP") || s.contains("已完成") { return .batchExport }
        return .batchRecognize
    }

    private func applyBatchPollResponse(_ status: BatchPollResponse, blueprint: PipelineBlueprint) -> Bool {
        for meta in status.items {
            guard let idx = Self.matchingItemIndex(forSourcePath: meta.source_path, in: items) else { continue }
            switch meta.status {
            case "running":
                items[idx].status = .running(
                    currentPage: meta.current_page ?? 0,
                    totalPages: max(1, meta.total_pages ?? 1)
                )
            case "done":
                let outs = (meta.outputs ?? []).map { BatchOutputFile(name: $0.name, path: $0.path) }
                items[idx].status = .done(elapsedSec: meta.elapsed_sec ?? 0, outputs: outs)
            case "error":
                items[idx].status = .error(meta.error ?? L10n.now("失败", "Failed"))
            default:
                items[idx].status = .queued
            }
        }

        let stageID = Self.resolveStageID(stageID: status.stage_id, stageText: status.stage)

        switch status.status {
        case "completed":
            let outputCount = items.reduce(0) { acc, item in
                if case .done(_, let outs) = item.status { return acc + outs.count }
                return acc
            }
            telemetry?.finishRun(.batchOCR, blueprint: blueprint, outputCount: max(status.completed, outputCount))
            activeJobID = nil
            setJobState(.completed(
                completed: status.completed,
                total: status.total,
                elapsedSec: status.elapsed_sec ?? 0,
                visionPages: status.vision_pages ?? 0,
                mlxPages: status.mlx_pages ?? 0,
                outputSummary: status.output_dir ?? L10n.now("原文件所在目录", "the folder of each original")
            ))
            return true
        case "cancelled":
            telemetry?.reset(.batchOCR)
            activeJobID = nil
            setJobState(.cancelled)
            return true
        case "error":
            let msg = status.error ?? L10n.now("批量任务失败", "The batch job failed")
            telemetry?.failStage(.batchOCR, stage: stageID, message: msg)
            activeJobID = nil
            setJobState(.failed(msg))
            return true
        default:
            let frac = Double(status.overall_percent ?? 0) / 100.0
            telemetry?.enterStage(
                .batchOCR,
                stage: stageID,
                blueprint: blueprint,
                progress: min(0.99, max(0.02, frac)),
                detail: status.stage
            )
            setJobState(.running(BatchRunningProgress(
                completedFiles: status.completed,
                totalFiles: status.total,
                currentFile: status.current_file ?? "",
                currentPage: status.current_page ?? 0,
                totalPages: max(1, status.total_pages ?? 1),
                overallPercent: status.overall_percent ?? 0,
                currentEngine: status.current_engine ?? "vision",
                stage: status.stage ?? L10n.now("识别中", "Recognising"),
                elapsedSec: status.elapsed_sec ?? 0,
                etaSec: status.eta_sec
            )))
            return false
        }
    }

    private func runBatchFlow() async {
        let blueprint = PipelineBlueprintFactory.batchOCR(
            settings: settings,
            mlxReady: true,
            lexiconCount: lexiconStore?.selectedCount(scope: .ocr) ?? 0
        )
        telemetry?.beginRun(.batchOCR, blueprint: blueprint, inputCount: items.count)
        telemetry?.enterStage(.batchOCR, stage: .batchIngest, blueprint: blueprint, progress: 0.05, detail: L10n.now("准备中", "Preparing"))
        do {
            let baseURL = try await mlxManager.ensureRunning()
            mlxManager.touchActivity()

            // Each step of the chain reads its role's current model (fallbacks included).
            let effectiveLayout = ModelResolver.modelArgument(.layout, settings: settings)
            let mode = effectiveLayout.isEmpty ? "fullpage" : "layout"
            let vlmModel = ModelResolver.modelArgument(.fineOCR, settings: settings)
            let outDir: String? = settings.batchUseCustomOutputDir ? settings.batchCustomOutputDir : nil
            let formats = BatchExportFormat.allCases
                .filter { settings.batchFormats.contains($0) }
                .map(\.rawValue)

            let activeGlossary = lexiconStore?.translationGlossaryPayload() ?? ""

            let payload = BatchStartPayload(
                inputs: items.map { $0.sourceURL.path },
                formats: formats.isEmpty ? ["searchable_pdf", "md"] : formats,
                out_dir: outDir,
                model: vlmModel.isEmpty ? settings.selectedVLMModel : vlmModel,
                layout_model: effectiveLayout.isEmpty ? nil : effectiveLayout,
                mode: mode,
                engine_mode: settings.batchEngineMode.rawValue,
                dpi: 180,
                recursive: true,
                translate_enabled: settings.batchTranslateEnabled,
                translate_target_lang: settings.translationTargetLang.rawValue,
                translate_engine: settings.translationEngine.backendKey,
                translate_model: ModelResolver.modelArgument(.translateLocal, settings: settings),
                translate_persona: settings.translationPersona.rawValue,
                custom_persona_prompt: settings.customPersonaPrompt,
                glossary: activeGlossary.isEmpty ? nil : activeGlossary,
                api_base_url: settings.customAPIBaseURL,
                api_key: KeychainStore.loadAPIKey() ?? "",
                api_model: settings.customAPIModel,
                comic_sfx_strategy: settings.comicSFXStrategy.rawValue,
                comic_vertical_typesetting: settings.comicVerticalTypesetting,
                comic_pdf_compression: settings.comicPDFCompressionEnabled,
                text_regions_model: ModelResolver.loadablePath(.textRegions, settings: settings)?.path ?? "",
                inpaint_model: ModelResolver.loadablePath(.inpaint, settings: settings)?.path ?? "",
                crop_reader_model: ModelResolver.loadablePath(.cropText, settings: settings)?.path ?? "",
                second_text_regions_model: ModelResolver.secondTextRegionsPath(settings: settings)?.path ?? ""
            )

            var req = URLRequest(url: baseURL.appendingPathComponent("api/batch_local"))
            BackendAuth.authorize(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(payload)

            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let msg = String(data: data, encoding: .utf8) ?? L10n.now("批量任务启动失败", "The batch job could not start")
                setJobState(.failed(msg))
                return
            }

            let started = try JSONDecoder().decode(BatchStartResponse.self, from: data)
            activeJobID = started.job_id
            setJobState(.running(BatchRunningProgress(
                completedFiles: 0,
                totalFiles: started.total,
                currentFile: items.first?.fileName ?? "",
                currentPage: 0,
                totalPages: 1,
                overallPercent: 1,
                currentEngine: settings.batchEngineMode.rawValue,
                stage: L10n.now("准备中", "Preparing"),
                elapsedSec: 0,
                etaSec: nil
            )))

            // Prefer real-time SSE events from /api/batch/{job_id}/events; fall back cleanly to 400ms polling.
            var sseReq = BackendAuth.authorizedRequest(url: baseURL.appendingPathComponent("api/batch/\(started.job_id)/events"))
            sseReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            sseReq.timeoutInterval = 300
            if let (byteStream, sseResp) = try? await URLSession.shared.bytes(for: sseReq),
               let sseHTTP = sseResp as? HTTPURLResponse,
               (200...299).contains(sseHTTP.statusCode) {
                for try await line in byteStream.lines {
                    if Task.isCancelled { break }
                    guard let jsonData = Self.parseSSEDataLine(line),
                          let status = try? JSONDecoder().decode(BatchPollResponse.self, from: jsonData) else {
                        continue
                    }
                    mlxManager.touchActivity()
                    if applyBatchPollResponse(status, blueprint: blueprint) {
                        return
                    }
                }
            }

            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(400))
                mlxManager.touchActivity()

                let pollURL = baseURL.appendingPathComponent("api/batch/\(started.job_id)")
                let (pollData, pollResp) = try await URLSession.shared.data(for: BackendAuth.authorizedRequest(url: pollURL))
                guard let pollHTTP = pollResp as? HTTPURLResponse, (200...299).contains(pollHTTP.statusCode) else {
                    continue
                }
                let status = try JSONDecoder().decode(BatchPollResponse.self, from: pollData)
                if applyBatchPollResponse(status, blueprint: blueprint) {
                    return
                }
            }
        } catch is CancellationError {
            telemetry?.reset(.batchOCR)
            activeJobID = nil
            setJobState(.cancelled)
        } catch {
            telemetry?.failStage(.batchOCR, stage: .batchRecognize, message: error.localizedDescription)
            activeJobID = nil
            setJobState(.failed(error.localizedDescription))
        }
    }

    private func setJobState(_ newState: BatchJobState) {
        jobState = newState
        if case .failed(let msg) = newState {
            DiagnosticSessionStore.shared.record(level: .error, domain: .translationAndComic, source: "BatchOCRManager", message: msg)
        }
        onProgressChanged?(newState)
    }
}
