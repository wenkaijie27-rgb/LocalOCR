import Foundation

// MARK: - Interactive Pipeline Core Models (Full & Lite shared)

public enum PipelineKind: String, CaseIterable, Identifiable, Sendable {
    case subtitles
    case batchOCR
    case documentConvert
    case mediaConvert
    case screenshotOCR
    case lexiconLayers

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .subtitles: "captions.bubble"
        case .batchOCR: "doc.viewfinder"
        case .documentConvert: "doc.richtext"
        case .mediaConvert: "film"
        case .screenshotOCR: "viewfinder"
        case .lexiconLayers: "books.vertical"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .subtitles: L10n.t("视频字幕流水线", "Subtitle pipeline", lang)
        case .batchOCR: L10n.t("批量识别与漫画流水线", "Batch OCR & comic pipeline", lang)
        case .documentConvert: L10n.t("文档转换流水线", "Document conversion pipeline", lang)
        case .mediaConvert: L10n.t("音视频转码流水线", "Media conversion pipeline", lang)
        case .screenshotOCR: L10n.t("截屏识别流水线", "Screenshot OCR pipeline", lang)
        case .lexiconLayers: L10n.t("领域词库六层管道", "Lexicon 6-layer pipeline", lang)
        }
    }
}

public enum PipelineStageID: String, CaseIterable, Codable, Hashable, Sendable {
    // Subtitles
    case subExtractAudio
    case subVAD
    case subTranscribe
    case subLexiconPrompt
    case subSpeakers
    case subPhoneticFix
    case subLLMProofread
    case subTranslate

    // Batch OCR & Comic
    case batchIngest
    case batchLayout
    case batchRecognize
    case batchCropText
    case batchLexiconTM
    case batchInpaint
    case batchTranslate
    case batchExport

    // Document Convert
    case docParse
    case docPolish
    case docTranslate
    case docExport

    // Media Convert
    case mediaProbe
    case mediaTrim
    case mediaTranscode
    case mediaMux

    // Screenshot OCR
    case shotFreeze
    case shotVision
    case shotFineMLX
    case shotTranslate

    // Lexicon 6-layer
    case lexSessionTerms
    case lexLearned
    case lexPinned
    case lexDomainPacks
    case lexBudgetGate
    case lexPostCorrect
}

public enum PipelineNodeCategory: String, Sendable {
    case tool
    case model
    case lexicon
    case output
}

public enum PipelineNodeStatus: Equatable, Sendable {
    case idle
    case pending
    case running(progress: Double?, detail: String?)
    case done(elapsedSeconds: Double?, summary: String?)
    case bypassed
    case fallback(reason: String)
    case failed(message: String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var isDone: Bool {
        if case .done = self { return true }
        return false
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    public var isBypassed: Bool {
        if case .bypassed = self { return true }
        return false
    }

    public var progressFraction: Double? {
        if case .running(let progress, _) = self {
            return progress.map { min(1.0, max(0.0, $0)) }
        }
        return nil
    }

    public var elapsedLabel: String? {
        guard case .done(let elapsed, _) = self, let elapsed else { return nil }
        let clamped = max(0, elapsed)
        if clamped < 60 {
            return String(format: "%.1fs", clamped)
        }
        let total = Int(clamped.rounded())
        return "\(total / 60)m \(total % 60)s"
    }

    public func localizedBadge(_ lang: AppLanguage) -> String {
        switch self {
        case .idle: L10n.t("待命", "Idle", lang)
        case .pending: L10n.t("等待中", "Waiting", lang)
        case .running(let progress, _):
            if let progress {
                "\(Int((min(1.0, max(0.0, progress)) * 100).rounded()))%"
            } else {
                L10n.t("处理中", "Running", lang)
            }
        case .done:
            elapsedLabel ?? L10n.t("已完成", "Done", lang)
        case .bypassed: L10n.t("已跳过", "Skipped", lang)
        case .fallback: L10n.t("已降级", "Fallback", lang)
        case .failed: L10n.t("失败", "Failed", lang)
        }
    }
}

public struct PipelineEndpointDescriptor: Equatable, Sendable {
    public let titleZh: String
    public let titleEn: String
    public let subtitleZh: String
    public let subtitleEn: String
    public let systemImage: String
    public let acceptsFileDrop: Bool

    public init(
        titleZh: String,
        titleEn: String,
        subtitleZh: String,
        subtitleEn: String,
        systemImage: String,
        acceptsFileDrop: Bool = true
    ) {
        self.titleZh = titleZh
        self.titleEn = titleEn
        self.subtitleZh = subtitleZh
        self.subtitleEn = subtitleEn
        self.systemImage = systemImage
        self.acceptsFileDrop = acceptsFileDrop
    }

    public func localizedTitle(_ lang: AppLanguage) -> String { L10n.t(titleZh, titleEn, lang) }
    public func localizedSubtitle(_ lang: AppLanguage) -> String { L10n.t(subtitleZh, subtitleEn, lang) }
}

public struct PipelineNodeSpec: Identifiable, Equatable, Sendable {
    public let id: PipelineStageID
    public let titleZh: String
    public let titleEn: String
    public let summaryZh: String
    public let summaryEn: String
    public let detailZh: String
    public let detailEn: String
    public let bypassEffectZh: String
    public let bypassEffectEn: String
    public let systemImage: String
    public let category: PipelineNodeCategory
    public let modelRole: ModelRole?
    public let isOptional: Bool
    public let engineLabel: String
    public let isReady: Bool
    public let isEnabled: Bool
    public let costHint: String?

    public init(
        id: PipelineStageID,
        titleZh: String,
        titleEn: String,
        summaryZh: String,
        summaryEn: String,
        detailZh: String,
        detailEn: String,
        bypassEffectZh: String,
        bypassEffectEn: String,
        systemImage: String,
        category: PipelineNodeCategory,
        modelRole: ModelRole? = nil,
        isOptional: Bool,
        engineLabel: String,
        isReady: Bool = true,
        isEnabled: Bool = true,
        costHint: String? = nil
    ) {
        self.id = id
        self.titleZh = titleZh
        self.titleEn = titleEn
        self.summaryZh = summaryZh
        self.summaryEn = summaryEn
        self.detailZh = detailZh
        self.detailEn = detailEn
        self.bypassEffectZh = bypassEffectZh
        self.bypassEffectEn = bypassEffectEn
        self.systemImage = systemImage
        self.category = category
        self.modelRole = modelRole
        self.isOptional = isOptional
        self.engineLabel = engineLabel
        self.isReady = isReady
        self.isEnabled = isEnabled
        self.costHint = costHint
    }

    public func localizedTitle(_ lang: AppLanguage) -> String { L10n.t(titleZh, titleEn, lang) }
    public func localizedSummary(_ lang: AppLanguage) -> String { L10n.t(summaryZh, summaryEn, lang) }
    public func localizedDetail(_ lang: AppLanguage) -> String { L10n.t(detailZh, detailEn, lang) }
    public func localizedBypassEffect(_ lang: AppLanguage) -> String { L10n.t(bypassEffectZh, bypassEffectEn, lang) }
}

public struct PipelineBlueprint: Equatable, Sendable {
    public let kind: PipelineKind
    public let titleZh: String
    public let titleEn: String
    public let input: PipelineEndpointDescriptor
    public let nodes: [PipelineNodeSpec]
    public let output: PipelineEndpointDescriptor

    public init(
        kind: PipelineKind,
        titleZh: String,
        titleEn: String,
        input: PipelineEndpointDescriptor,
        nodes: [PipelineNodeSpec],
        output: PipelineEndpointDescriptor
    ) {
        self.kind = kind
        self.titleZh = titleZh
        self.titleEn = titleEn
        self.input = input
        self.nodes = nodes
        self.output = output
    }

    public func localizedTitle(_ lang: AppLanguage) -> String { L10n.t(titleZh, titleEn, lang) }
    public var activeNodes: [PipelineNodeSpec] { nodes.filter(\.isEnabled) }
    public var bypassedNodes: [PipelineNodeSpec] { nodes.filter { !$0.isEnabled } }
    public var readyActiveCount: Int { nodes.filter { $0.isEnabled && $0.isReady }.count }

    public func isStageEnabled(_ id: PipelineStageID) -> Bool {
        nodes.first(where: { $0.id == id })?.isEnabled ?? false
    }
}

public struct PipelineRunSnapshot: Equatable, Sendable {
    public var isRunning: Bool
    public var activeStage: PipelineStageID?
    public var nodeStates: [PipelineStageID: PipelineNodeStatus]
    public var inputCount: Int
    public var outputCount: Int
    public var overallProgress: Double
    public var headline: String?

    public init(
        isRunning: Bool = false,
        activeStage: PipelineStageID? = nil,
        nodeStates: [PipelineStageID: PipelineNodeStatus] = [:],
        inputCount: Int = 0,
        outputCount: Int = 0,
        overallProgress: Double = 0,
        headline: String? = nil
    ) {
        self.isRunning = isRunning
        self.activeStage = activeStage
        self.nodeStates = nodeStates
        self.inputCount = inputCount
        self.outputCount = outputCount
        self.overallProgress = overallProgress
        self.headline = headline
    }

    public static let idle = PipelineRunSnapshot()

    public mutating func begin(blueprint: PipelineBlueprint, inputCount: Int) {
        isRunning = true
        activeStage = nil
        self.inputCount = max(0, inputCount)
        outputCount = 0
        overallProgress = 0.02
        headline = nil
        var next: [PipelineStageID: PipelineNodeStatus] = [:]
        for node in blueprint.nodes {
            next[node.id] = node.isEnabled ? .pending : .bypassed
        }
        nodeStates = next
    }

    public mutating func markStageRunning(
        _ id: PipelineStageID,
        progress: Double? = nil,
        detail: String? = nil,
        blueprint: PipelineBlueprint,
        elapsedForPrevious: Double? = nil
    ) {
        guard let targetIdx = blueprint.nodes.firstIndex(where: { $0.id == id }) else { return }
        let previousActive = activeStage
        isRunning = true
        activeStage = id
        headline = detail

        for (idx, node) in blueprint.nodes.enumerated() {
            if !node.isEnabled {
                nodeStates[node.id] = .bypassed
                continue
            }
            if idx < targetIdx {
                switch nodeStates[node.id] {
                case .done, .fallback, .failed:
                    break
                default:
                    let elapsed = (node.id == previousActive) ? elapsedForPrevious : nil
                    nodeStates[node.id] = .done(elapsedSeconds: elapsed, summary: nil)
                }
            } else if idx == targetIdx {
                nodeStates[node.id] = .running(progress: progress, detail: detail)
            } else {
                if case .idle = nodeStates[node.id] ?? .idle {
                    nodeStates[node.id] = .pending
                }
            }
        }
        recomputeOverallProgress(blueprint: blueprint)
    }

    public mutating func markStageDone(
        _ id: PipelineStageID,
        elapsedSeconds: Double? = nil,
        summary: String? = nil
    ) {
        nodeStates[id] = .done(elapsedSeconds: elapsedSeconds, summary: summary)
        if activeStage == id {
            activeStage = nil
        }
    }

    public mutating func markStageFallback(_ id: PipelineStageID, reason: String) {
        nodeStates[id] = .fallback(reason: reason)
        if activeStage == id {
            activeStage = nil
        }
    }

    public mutating func markStageFailed(_ id: PipelineStageID, message: String) {
        nodeStates[id] = .failed(message: message)
        isRunning = false
        activeStage = nil
        headline = message
    }

    public mutating func markAllCompleted(
        blueprint: PipelineBlueprint,
        outputCount: Int,
        elapsedForActive: Double? = nil
    ) {
        let prev = activeStage
        for node in blueprint.nodes {
            if !node.isEnabled {
                nodeStates[node.id] = .bypassed
                continue
            }
            switch nodeStates[node.id] {
            case .done, .fallback, .failed:
                break
            default:
                let elapsed = (node.id == prev) ? elapsedForActive : nil
                nodeStates[node.id] = .done(elapsedSeconds: elapsed, summary: nil)
            }
        }
        isRunning = false
        activeStage = nil
        self.outputCount = max(0, outputCount)
        overallProgress = 1.0
    }

    public func status(for node: PipelineNodeSpec) -> PipelineNodeStatus {
        if let state = nodeStates[node.id] {
            if !node.isEnabled {
                switch state {
                case .done, .failed: return state
                default: return .bypassed
                }
            }
            return state
        }
        if !node.isEnabled { return .bypassed }
        return isRunning ? .pending : .idle
    }

    private mutating func recomputeOverallProgress(blueprint: PipelineBlueprint) {
        let enabled = blueprint.activeNodes
        guard !enabled.isEmpty else {
            overallProgress = 0
            return
        }
        var sum: Double = 0
        for node in enabled {
            switch nodeStates[node.id] ?? .pending {
            case .done, .fallback:
                sum += 1.0
            case .running(let progress, _):
                sum += min(0.95, max(0.08, progress ?? 0.35))
            default:
                break
            }
        }
        overallProgress = min(0.99, max(0.02, sum / Double(enabled.count)))
    }
}
