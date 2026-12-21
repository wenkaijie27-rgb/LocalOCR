import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class OCRCoordinator {
    public private(set) var status: OCRStatus = .idle
    public private(set) var history: [OCRHistoryItem] = []

    public let settings: AppSettings
    public let mlxManager: MLXServerManager
    private let lexiconStore: LexiconStore?
    public var onStatusChanged: ((OCRStatus) -> Void)?
    public var onRequestHideMainWindow: (() -> Bool)?
    public var onClipboardTranslationUpdated: ((_ itemID: UUID, _ translatedText: String) -> Void)?

    private let captureProvider: any ScreenCaptureProviding
    private let visionEngine = VisionOCREngine()
    private let mlxClient = MLXOCRClient()
    private let translationService = TranslationService()
    private let clipboard = ClipboardService()

    private var activeTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var resetStatusTask: Task<Void, Never>?
    private let maxHistoryCount = 12

    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tif", "tiff", "bmp", "gif",
    ]
    public static let supportedDropExtensions: Set<String> = supportedImageExtensions.union(["pdf", "cbz"])

    public init(
        settings: AppSettings,
        mlxManager: MLXServerManager,
        lexiconStore: LexiconStore? = nil,
        captureProvider: any ScreenCaptureProviding = SystemScreenCaptureProvider()
    ) {
        self.settings = settings
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
        self.captureProvider = captureProvider
    }

    public var latestItem: OCRHistoryItem? {
        history.first
    }

    public func startScreenshotOCR(hideMainWindowIfNeeded: Bool = false) {
        activeTask?.cancel()
        resetStatusTask?.cancel()

        activeTask = Task { [weak self] in
            guard let self else { return }
            if hideMainWindowIfNeeded, self.onRequestHideMainWindow?() == true {
                try? await Task.sleep(for: .milliseconds(120))
            }

            self.setStatus(.capturing)
            do {
                guard let captured = try await self.captureProvider.captureInteractive() else {
                    self.setStatus(.idle)
                    return
                }
                SoundFeedbackService.shared.play(.captureShutter, enabled: self.settings.playSound)
                guard !Task.isCancelled else { return }
                await self.runImagePipeline(
                    fileURL: captured.fileURL,
                    pixelWidth: captured.pixelWidth,
                    pixelHeight: captured.pixelHeight
                )
            } catch is CancellationError {
                self.setStatus(.idle)
            } catch {
                self.setStatus(.error(error.localizedDescription))
                self.scheduleIdleReset(after: .seconds(3.0))
            }
        }
    }

    public func processDroppedFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard Self.supportedDropExtensions.contains(ext) else {
            setStatus(.error("不支持的文件格式: .\(ext)"))
            scheduleIdleReset(after: .seconds(2.5))
            return
        }

        activeTask?.cancel()
        resetStatusTask?.cancel()

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stagedURL = try self.stageDroppedFile(url)
                if ext == "pdf" {
                    await self.runPDFPipeline(fileURL: stagedURL, displayName: url.lastPathComponent)
                } else {
                    let dims = SystemScreenCaptureProvider.readImagePixelDimensions(at: stagedURL)
                    await self.runImagePipeline(
                        fileURL: stagedURL,
                        pixelWidth: dims.width,
                        pixelHeight: dims.height
                    )
                }
            } catch is CancellationError {
                self.setStatus(.idle)
            } catch {
                self.setStatus(.error(error.localizedDescription))
                self.scheduleIdleReset(after: .seconds(3.0))
            }
        }
    }

    public func reprocessWithMLX(itemID: UUID) {
        guard let item = history.first(where: { $0.id == itemID }) else { return }
        let fileURL = URL(fileURLWithPath: item.sourceImagePath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            setStatus(.error("原图缓存已清理"))
            scheduleIdleReset(after: .seconds(2.5))
            return
        }

        activeTask?.cancel()
        resetStatusTask?.cancel()

        var expectedChangeCount: Int? = nil
        if !item.visionText.isEmpty {
            expectedChangeCount = clipboard.write(item.visionText)
        }

        updateHistoryItem(id: itemID) { entry in
            entry.isRefiningMLX = true
            entry.engineLabel = "Vision → MLX"
        }

        let preview = Self.makePreview(item.visionText)
        setStatus(.visionCopiedRefiningMLX(preview: preview, reasons: ["手动 MLX 精识别"]))

        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runMLXRefinement(
                itemID: itemID,
                fileURL: fileURL,
                visionText: item.visionText,
                preferMarkdown: true,
                visionClipboardChangeCount: expectedChangeCount
            )
        }
    }

    public func copy(itemID: UUID, format: OutputFormat) {
        guard let index = history.firstIndex(where: { $0.id == itemID }) else { return }
        history[index].activeFormat = format
        let text = history[index].currentText
        guard !text.isEmpty else { return }
        clipboard.write(text)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
    }

    public func copyTranslation(itemID: UUID) {
        guard let item = history.first(where: { $0.id == itemID }),
              let tr = item.translatedText,
              !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        clipboard.write(tr)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
    }

    public func translateHistoryItem(id: UUID, overwriteClipboardIfConfigured: Bool = false) {
        guard let item = history.first(where: { $0.id == id }) else { return }
        let sourceText = item.currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else { return }

        translateTask?.cancel()
        updateHistoryItem(id: id) { entry in
            entry.isTranslating = true
        }

        // The on-device translation role falls back like any role: previous version, then Apple translation.
        let localModel = settings.translationEngine == .localMLX ? ModelResolver.resolve(.translateLocal, settings: settings) : nil
        let engine: TranslationEngine = localModel?.isSystem == true ? .appleOffline : settings.translationEngine
        let targetLang = settings.translationTargetLang
        let mlxManager = self.mlxManager
        let service = self.translationService
        let glossary = lexiconStore?.translationGlossaryPayload() ?? ""
        let options = TranslationRequestOptions(
            persona: settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: glossary.isEmpty ? nil : glossary,
            mlxModel: ModelResolver.modelArgument(.translateLocal, settings: settings),
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: KeychainStore.loadAPIKey() ?? "",
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled
        )

        translateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await service.translate(
                    text: sourceText,
                    targetLang: targetLang,
                    engine: engine,
                    mlxManager: mlxManager,
                    options: options
                )
                guard !Task.isCancelled else { return }
                self.updateHistoryItem(id: id) { entry in
                    entry.translatedText = res.translatedText
                    entry.translationEngineLabel = res.engineLabel
                    entry.translationTargetLang = targetLang.displayName
                    entry.isTranslating = false
                }
                if overwriteClipboardIfConfigured && self.settings.copyTranslationToClipboard && !res.translatedText.isEmpty {
                    self.clipboard.write(res.translatedText)
                    SoundFeedbackService.shared.play(.copyClick, enabled: self.settings.playSound)
                    self.onClipboardTranslationUpdated?(id, res.translatedText)
                }
            } catch is CancellationError {
                self.updateHistoryItem(id: id) { entry in
                    entry.isTranslating = false
                }
            } catch {
                self.updateHistoryItem(id: id) { entry in
                    entry.translatedText = "翻译失败: \(error.localizedDescription)"
                    entry.translationEngineLabel = "错误"
                    entry.translationTargetLang = targetLang.displayName
                    entry.isTranslating = false
                }
            }
        }
    }

    public func unloadMLXMemory() {
        Task { [weak self] in
            await self?.mlxManager.unloadAndSleep()
        }
    }

    public func notifyModelSelectionChanged() {
        guard mlxManager.status.isWarm else { return }
        Task { [weak self] in
            await self?.mlxManager.unloadAndSleep()
        }
    }

    public func clearHistory() {
        for item in history {
            try? FileManager.default.removeItem(atPath: item.sourceImagePath)
        }
        history.removeAll()
    }

    // MARK: - Domain lexicon (two-layer 2.0)

    /// Stage A for Apple Vision. When more OCR terms are selected than `customWords` holds, a `.fast`
    /// pass (tens of ms) first finds which subtree the capture belongs to, so the accurate pass gets
    /// the terms of that domain instead of a static top-N.
    private func domainCustomWords(for fileURL: URL) async -> [String] {
        guard let lexiconStore else { return [] }
        let selectedCount = lexiconStore.selectedEntries(scope: .ocr).count
        guard selectedCount > 0 else { return [] }
        var context: String?
        if selectedCount > TermInjectionSpec.appleVision.capacity, settings.computeDeviceMode != .cpuOnly {
            context = try? await visionEngine.recognizeFast(imageURL: fileURL)
        }
        return lexiconStore.visionCustomWords(contextText: context)
    }

    /// Stage B for OCR text: glyph-confusion "candidate + gate" correction to lexicon spellings.
    private func lexiconCorrected(_ text: String) -> String {
        guard !text.isEmpty, let lexiconStore, let corrector = lexiconStore.ocrCorrector() else { return text }
        let result = corrector.correct(text)
        lexiconStore.recordCorrections(result.applied, source: L10n.t("截图 OCR", "Screenshot OCR", settings.appLanguage))
        return result.text
    }

    /// Stage B for VLM output: glyph correction plus Vision/VLM dual-engine reconciliation.
    private func lexiconReconciled(_ result: MLXOCRResult, visionText: String) -> MLXOCRResult {
        guard let lexiconStore, let corrector = lexiconStore.ocrCorrector() else { return result }
        var copy = result
        var used: [LexiconCorrection] = []
        if !result.plainText.isEmpty {
            let r = corrector.reconcile(primary: result.plainText, reference: visionText)
            copy.plainText = r.text
            used += r.applied
        }
        if !result.markdown.isEmpty {
            let r = corrector.reconcile(primary: result.markdown, reference: visionText)
            copy.markdown = r.text
            used += r.applied
        }
        lexiconStore.recordCorrections(used, source: L10n.t("MLX 精识别", "MLX OCR", settings.appLanguage))
        return copy
    }

    private func runImagePipeline(fileURL: URL, pixelWidth: Int, pixelHeight: Int) async {
        setStatus(.analyzingVision)

        let visionResult: VisionAnalysisResult
        do {
            let customWords = await domainCustomWords(for: fileURL)
            visionResult = try await visionEngine.recognize(
                imageURL: fileURL,
                cpuOnly: settings.computeDeviceMode == .cpuOnly,
                customWords: customWords
            )
        } catch {
            setStatus(.error(error.localizedDescription))
            scheduleIdleReset(after: .seconds(3.0))
            return
        }

        guard !Task.isCancelled else { return }

        let visionText = lexiconCorrected(visionResult.text.trimmingCharacters(in: .whitespacesAndNewlines))
        let geometry = ImageGeometry(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        let decision = OCRRouter.decide(geometry: geometry, vision: visionResult, mode: settings.routingMode)

        if visionText.isEmpty && !decision.useMLX {
            // Escalate once to MLX if Vision saw nothing on a non-tiny capture
            if pixelWidth >= 60 && pixelHeight >= 40 && settings.routingMode != .visionOnly {
                let item = OCRHistoryItem(
                    sourceImagePath: fileURL.path,
                    visionText: "",
                    activeFormat: .markdown,
                    engineLabel: "MLX",
                    routingReasons: ["Vision 未检出文本 · 尝试 MLX"],
                    elapsedMs: visionResult.elapsedMs,
                    isRefiningMLX: true
                )
                insertHistoryItem(item)
                setStatus(.visionCopiedRefiningMLX(preview: "Vision 未检出文字，正在尝试 MLX…", reasons: item.routingReasons))
                await runMLXRefinement(
                    itemID: item.id,
                    fileURL: fileURL,
                    visionText: "",
                    preferMarkdown: true,
                    visionClipboardChangeCount: nil
                )
                return
            }

            setStatus(.emptyCapture)
            scheduleIdleReset(after: .seconds(1.8))
            return
        }

        var visionChangeCount: Int? = nil
        if !visionText.isEmpty {
            visionChangeCount = clipboard.write(visionText)
            SoundFeedbackService.shared.play(.ocrComplete, enabled: settings.playSound)
        }

        let item = OCRHistoryItem(
            sourceImagePath: fileURL.path,
            visionText: visionText,
            activeFormat: .plainText,
            engineLabel: decision.useMLX ? "Vision → MLX" : (visionResult.isVerticalJapanese ? "Vision · 竖排日文" : "Vision"),
            routingReasons: decision.reasons,
            elapsedMs: visionResult.elapsedMs,
            isRefiningMLX: decision.useMLX,
            hasComplexLayout: false,
            isVerticalJapanese: visionResult.isVerticalJapanese
        )
        insertHistoryItem(item)

        if !decision.useMLX {
            let charCount = visionText.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
            setStatus(.completedVision(
                elapsedMs: visionResult.elapsedMs,
                charCount: charCount,
                preview: Self.makePreview(visionText)
            ))
            if settings.autoTranslateScreenshot {
                translateHistoryItem(id: item.id, overwriteClipboardIfConfigured: true)
            }
            scheduleIdleReset(after: .seconds(2.4))
            return
        }

        setStatus(.visionCopiedRefiningMLX(
            preview: visionText.isEmpty ? "正在使用 MLX 识别…" : Self.makePreview(visionText),
            reasons: decision.reasons
        ))

        if settings.autoTranslateScreenshot && !visionText.isEmpty {
            // Speculatively start quick translation in parallel so user sees translated preview immediately
            translateHistoryItem(id: item.id, overwriteClipboardIfConfigured: false)
        }

        await runMLXRefinement(
            itemID: item.id,
            fileURL: fileURL,
            visionText: visionText,
            preferMarkdown: decision.preferMarkdown,
            visionClipboardChangeCount: visionChangeCount
        )
    }

    private func runPDFPipeline(fileURL: URL, displayName: String) async {
        let item = OCRHistoryItem(
            sourceImagePath: fileURL.path,
            isPDFSource: true,
            visionText: "",
            activeFormat: .markdown,
            engineLabel: "MLX",
            routingReasons: ["PDF 文档 · MLX 版面识别"],
            elapsedMs: 0,
            isRefiningMLX: true,
            hasComplexLayout: true
        )
        insertHistoryItem(item)
        setStatus(.visionCopiedRefiningMLX(
            preview: "正在识别 PDF: \(displayName)",
            reasons: ["PDF 文档"]
        ))

        await runMLXRefinement(
            itemID: item.id,
            fileURL: fileURL,
            visionText: "",
            preferMarkdown: true,
            visionClipboardChangeCount: nil
        )
    }

    private func runMLXRefinement(
        itemID: UUID,
        fileURL: URL,
        visionText: String,
        preferMarkdown: Bool,
        visionClipboardChangeCount: Int?
    ) async {
        do {
            // Chain layout -> fineOCR, each from its role's current model (with the fallback chain).
            let vlmModel = ModelResolver.modelArgument(.fineOCR, settings: settings)
            guard !vlmModel.isEmpty else {
                throw ModelFetchError(L10n.t("精细识别模型用不了，已用系统识字", "The recognition model is unavailable; used Apple Vision", settings.appLanguage))
            }
            let layoutModel = ModelResolver.modelArgument(.layout, settings: settings)
            let baseURL = try await mlxManager.ensureRunning()
            try Task.checkCancellation()
            let hints = lexiconStore?.vlmPromptHints(modelID: settings.selectedVLMModel, contextText: visionText) ?? []
            let rawResult: MLXOCRResult
            do {
                rawResult = try await mlxClient.recognize(
                    fileURL: fileURL,
                    serverBaseURL: baseURL,
                    vlmModel: vlmModel,
                    layoutModel: layoutModel,
                    termHints: hints
                )
            } catch let error where !(error is CancellationError) && !(error is URLError) {
                // The model was there but did not run: try the previous version once, else Vision takes over below.
                guard let next = ModelResolver.reportLoadFailure(.fineOCR, failedID: vlmModel, reason: String(error.localizedDescription.prefix(80)), settings: settings),
                      next.origin == .previousVersion, let path = next.path else { throw error }
                rawResult = try await mlxClient.recognize(
                    fileURL: fileURL,
                    serverBaseURL: baseURL,
                    vlmModel: path.path,
                    layoutModel: layoutModel,
                    termHints: hints
                )
            }
            mlxManager.touchActivity()
            try Task.checkCancellation()
            let result = lexiconReconciled(rawResult, visionText: visionText)

            let isMarkdown = result.hasComplexLayout || preferMarkdown
            let chosenText: String
            let chosenFormat: OutputFormat
            if isMarkdown && !result.markdown.isEmpty {
                chosenText = result.markdown
                chosenFormat = .markdown
            } else if !result.plainText.isEmpty {
                chosenText = result.plainText
                chosenFormat = .plainText
            } else if !result.markdown.isEmpty {
                chosenText = result.markdown
                chosenFormat = .markdown
            } else {
                chosenText = visionText
                chosenFormat = .plainText
            }

            guard !chosenText.isEmpty else {
                updateHistoryItem(id: itemID) { entry in
                    entry.isRefiningMLX = false
                }
                setStatus(.emptyCapture)
                scheduleIdleReset(after: .seconds(2.0))
                return
            }

            let overwritten: Bool
            if let expected = visionClipboardChangeCount {
                overwritten = clipboard.overwriteIfUnchanged(chosenText, expectedChangeCount: expected)
            } else {
                clipboard.write(chosenText)
                overwritten = true
            }

            if overwritten {
                SoundFeedbackService.shared.play(.ocrComplete, enabled: settings.playSound)
            }

            let elapsedMs = max(1, Int((result.elapsedSec * 1000).rounded()))
            updateHistoryItem(id: itemID) { entry in
                entry.mlxMarkdown = result.markdown
                entry.mlxPlainText = result.plainText
                entry.activeFormat = chosenFormat
                entry.engineLabel = "MLX"
                entry.elapsedMs = elapsedMs
                entry.isRefiningMLX = false
                entry.hasComplexLayout = result.hasComplexLayout || isMarkdown
            }

            let charCount = chosenText.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
            setStatus(.completedMLX(
                elapsedSec: result.elapsedSec,
                charCount: charCount,
                isMarkdown: chosenFormat == .markdown,
                clipboardOverwritten: overwritten,
                preview: Self.makePreview(chosenText)
            ))
            if settings.autoTranslateScreenshot {
                let normalizedVision = visionText.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedChosen = chosenText.trimmingCharacters(in: .whitespacesAndNewlines)
                let existing = history.first(where: { $0.id == itemID })
                let alreadyTranslatedSame = (existing?.translatedText?.isEmpty == false)
                    && existing?.translationEngineLabel != "错误"
                    && normalizedVision == normalizedChosen
                if alreadyTranslatedSame,
                   let tr = existing?.translatedText,
                   settings.copyTranslationToClipboard {
                    clipboard.write(tr)
                } else {
                    translateHistoryItem(id: itemID, overwriteClipboardIfConfigured: true)
                }
            }
            scheduleIdleReset(after: .seconds(4.0))
        } catch is CancellationError {
            updateHistoryItem(id: itemID) { entry in
                entry.isRefiningMLX = false
            }
            setStatus(.idle)
        } catch {
            updateHistoryItem(id: itemID) { entry in
                entry.isRefiningMLX = false
                entry.engineLabel = visionText.isEmpty ? "MLX 失败" : "Vision (兜底)"
            }
            if visionText.isEmpty {
                setStatus(.error(error.localizedDescription))
            } else {
                setStatus(.fallbackVision(
                    reason: error.localizedDescription,
                    preview: Self.makePreview(visionText)
                ))
            }
            scheduleIdleReset(after: .seconds(3.5))
        }
    }

    private func stageDroppedFile(_ sourceURL: URL) throws -> URL {
        let dropsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalOCR/drops", isDirectory: true)
        try FileManager.default.createDirectory(at: dropsDir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension
        let dest = dropsDir.appendingPathComponent("\(UUID().uuidString).\(ext)")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return dest
    }

    private func insertHistoryItem(_ item: OCRHistoryItem) {
        history.insert(item, at: 0)
        if history.count > maxHistoryCount {
            let dropped = history.removeLast()
            try? FileManager.default.removeItem(atPath: dropped.sourceImagePath)
        }
    }

    private func updateHistoryItem(id: UUID, mutate: (inout OCRHistoryItem) -> Void) {
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        mutate(&history[idx])
    }

    private func setStatus(_ newStatus: OCRStatus) {
        status = newStatus
        if case .error = newStatus {
            SoundFeedbackService.shared.play(.error, enabled: settings.playSound)
        }
        onStatusChanged?(newStatus)
    }

    private func scheduleIdleReset(after duration: Duration) {
        resetStatusTask?.cancel()
        resetStatusTask = Task { [weak self] in
            do {
                try await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                self?.setStatus(.idle)
            } catch {
                // Cancelled when a newer operation begins
            }
        }
    }

    public func playFeedbackSoundIfEnabled() {
        SoundFeedbackService.shared.play(.ocrComplete, enabled: settings.playSound)
    }

    private static func makePreview(_ text: String) -> String {
        let singleLine = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if singleLine.count <= 120 { return singleLine }
        return String(singleLine.prefix(120)) + "…"
    }
}
