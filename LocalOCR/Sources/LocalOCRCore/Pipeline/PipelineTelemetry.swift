import CoreGraphics
import Foundation
import Observation

// MARK: - Live Pipeline Telemetry Store

@MainActor
@Observable
public final class PipelineTelemetryStore {
    public var snapshots: [PipelineKind: PipelineRunSnapshot] = [:]
    @ObservationIgnored private var stageStartedAt: [PipelineKind: [PipelineStageID: CFAbsoluteTime]] = [:]

    public init() {}

    public func snapshot(for kind: PipelineKind) -> PipelineRunSnapshot {
        snapshots[kind] ?? .idle
    }

    public func reset(_ kind: PipelineKind) {
        snapshots[kind] = .idle
        stageStartedAt[kind] = [:]
    }

    public func beginRun(_ kind: PipelineKind, blueprint: PipelineBlueprint, inputCount: Int) {
        var snap = PipelineRunSnapshot()
        snap.begin(blueprint: blueprint, inputCount: inputCount)
        snapshots[kind] = snap
        stageStartedAt[kind] = [:]
    }

    public func enterStage(
        _ kind: PipelineKind,
        stage: PipelineStageID,
        blueprint: PipelineBlueprint,
        progress: Double? = nil,
        detail: String? = nil
    ) {
        var snap = snapshots[kind] ?? .idle
        let now = CFAbsoluteTimeGetCurrent()
        let prevElapsed: Double? = {
            guard let prev = snap.activeStage, prev != stage,
                  let started = stageStartedAt[kind]?[prev] else { return nil }
            return max(0, now - started)
        }()
        if stageStartedAt[kind] == nil {
            stageStartedAt[kind] = [:]
        }
        if stageStartedAt[kind]?[stage] == nil || snap.activeStage != stage {
            stageStartedAt[kind]?[stage] = now
        }
        snap.markStageRunning(stage, progress: progress, detail: detail, blueprint: blueprint, elapsedForPrevious: prevElapsed)
        snapshots[kind] = snap
    }

    public func updateStageProgress(
        _ kind: PipelineKind,
        stage: PipelineStageID,
        progress: Double?,
        detail: String?
    ) {
        var snap = snapshots[kind] ?? .idle
        snap.nodeStates[stage] = .running(progress: progress, detail: detail)
        if let detail {
            snap.headline = detail
        }
        snapshots[kind] = snap
    }

    public func completeStage(_ kind: PipelineKind, stage: PipelineStageID, summary: String? = nil) {
        var snap = snapshots[kind] ?? .idle
        let elapsed = stageStartedAt[kind]?[stage].map { max(0, CFAbsoluteTimeGetCurrent() - $0) }
        snap.markStageDone(stage, elapsedSeconds: elapsed, summary: summary)
        snapshots[kind] = snap
    }

    public func markFallback(_ kind: PipelineKind, stage: PipelineStageID, reason: String) {
        var snap = snapshots[kind] ?? .idle
        snap.markStageFallback(stage, reason: reason)
        snapshots[kind] = snap
    }

    public func failStage(_ kind: PipelineKind, stage: PipelineStageID, message: String) {
        var snap = snapshots[kind] ?? .idle
        snap.markStageFailed(stage, message: message)
        snapshots[kind] = snap
    }

    public func finishRun(_ kind: PipelineKind, blueprint: PipelineBlueprint, outputCount: Int) {
        var snap = snapshots[kind] ?? .idle
        let activeElapsed = snap.activeStage.flatMap { active in
            stageStartedAt[kind]?[active].map { max(0, CFAbsoluteTimeGetCurrent() - $0) }
        }
        snap.markAllCompleted(blueprint: blueprint, outputCount: outputCount, elapsedForActive: activeElapsed)
        snapshots[kind] = snap
    }
}

// MARK: - Strip UI Interaction State (zero @State required in views)

@MainActor
@Observable
public final class PipelineStripUIState {
    public nonisolated static let dropThresholdY: CGFloat = 46

    public var isCollapsed: Bool = false
    public var isExpandedDetail: Bool = false
    public var hoveredNodeID: PipelineStageID? = nil
    public var configuredNodeID: PipelineStageID? = nil
    public var draggingNodeID: PipelineStageID? = nil
    public var dragOffsetY: CGFloat = 0
    public var shakingNodeID: PipelineStageID? = nil
    public var shakePhase: Int = 0
    public var lockNoticeMessage: String? = nil
    public var isInputDropTargeted: Bool = false
    public let parallaxStore = ParallaxHoverStore(hoverStyle: .appleTVParallax)

    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    public init(isCollapsed: Bool = false, isExpandedDetail: Bool = false) {
        self.isCollapsed = isCollapsed
        self.isExpandedDetail = isExpandedDetail
    }

    public nonisolated static func shouldDropNode(offsetY: CGFloat, isOptional: Bool) -> Bool {
        isOptional && offsetY >= dropThresholdY
    }

    public func handleHover(_ id: PipelineStageID, inside: Bool) {
        guard draggingNodeID == nil, configuredNodeID == nil else {
            if !inside && hoveredNodeID == id {
                hoverTask?.cancel()
                hoveredNodeID = nil
            }
            return
        }
        hoverTask?.cancel()
        if inside {
            guard hoveredNodeID != id else { return }
            hoverTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self, self.draggingNodeID == nil, self.configuredNodeID == nil else { return }
                self.hoveredNodeID = id
            }
        } else if hoveredNodeID == id {
            hoverTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, let self else { return }
                if self.hoveredNodeID == id {
                    self.hoveredNodeID = nil
                }
            }
        }
    }

    public func openConfig(_ id: PipelineStageID) {
        hoverTask?.cancel()
        hoveredNodeID = nil
        configuredNodeID = id
    }

    public func closeConfig() {
        configuredNodeID = nil
    }

    public func triggerMandatoryShake(_ id: PipelineStageID, message: String) {
        shakingNodeID = id
        shakePhase &+= 1
        lockNoticeMessage = message
        noticeTask?.cancel()
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2400))
            guard !Task.isCancelled, let self else { return }
            if self.lockNoticeMessage == message {
                self.lockNoticeMessage = nil
            }
            if self.shakingNodeID == id {
                self.shakingNodeID = nil
            }
        }
    }
}

// MARK: - Deterministic Conveyor Track Layout Metrics

public struct PipelineTrackLayoutMetrics: Equatable, Sendable {
    public struct SlotFrame: Equatable, Sendable {
        public let index: Int
        public let stageID: PipelineStageID?
        public let minX: CGFloat
        public let width: CGFloat
        public let isBypassed: Bool

        public var midX: CGFloat { minX + width * 0.5 }
        public var maxX: CGFloat { minX + width }
    }

    public struct Segment: Equatable, Sendable {
        public let fromX: CGFloat
        public let toX: CGFloat
        public let isBypassArc: Bool
        public let targetStageID: PipelineStageID?
    }

    public let horizontalPadding: CGFloat
    public let endpointWidth: CGFloat
    public let activeNodeWidth: CGFloat
    public let bypassedNodeWidth: CGFloat
    public let spacing: CGFloat
    public let trackHeight: CGFloat
    public let railCenterY: CGFloat
    public let bypassArcLift: CGFloat
    public let cardHeight: CGFloat
    public let bypassedCardHeight: CGFloat

    public let inputFrame: SlotFrame
    public let nodeFrames: [SlotFrame]
    public let outputFrame: SlotFrame
    public let segments: [Segment]
    public let totalWidth: CGFloat

    public init(nodes: [PipelineNodeSpec], expanded: Bool) {
        let pad: CGFloat = 12
        let epW: CGFloat = expanded ? 104 : 92
        let activeW: CGFloat = expanded ? 142 : 114
        let bypassedW: CGFloat = 68
        let gap: CGFloat = 24
        let height: CGFloat = expanded ? 98 : 74
        let centerY: CGFloat = expanded ? 56 : 42
        let arcLift: CGFloat = 26
        let cHeight: CGFloat = expanded ? 72 : 54
        let bHeight: CGFloat = 34

        self.horizontalPadding = pad
        self.endpointWidth = epW
        self.activeNodeWidth = activeW
        self.bypassedNodeWidth = bypassedW
        self.spacing = gap
        self.trackHeight = height
        self.railCenterY = centerY
        self.bypassArcLift = arcLift
        self.cardHeight = cHeight
        self.bypassedCardHeight = bHeight

        var cursorX = pad
        let inFrame = SlotFrame(index: -1, stageID: nil, minX: cursorX, width: epW, isBypassed: false)
        cursorX += epW + gap

        var slots: [SlotFrame] = []
        slots.reserveCapacity(nodes.count)
        for (idx, node) in nodes.enumerated() {
            let w = node.isEnabled ? activeW : bypassedW
            slots.append(SlotFrame(index: idx, stageID: node.id, minX: cursorX, width: w, isBypassed: !node.isEnabled))
            cursorX += w + gap
        }

        let outFrame = SlotFrame(index: nodes.count, stageID: nil, minX: cursorX, width: epW, isBypassed: false)
        self.inputFrame = inFrame
        self.nodeFrames = slots
        self.outputFrame = outFrame
        self.totalWidth = outFrame.maxX + pad

        // Build straight rails between adjacent active slots and single smooth bypass arcs
        // spanning each contiguous run of bypassed nodes.
        var builtSegments: [Segment] = []
        var anchor = inFrame
        var skippedSinceAnchor = false
        for slot in slots {
            if slot.isBypassed {
                skippedSinceAnchor = true
            } else {
                builtSegments.append(Segment(
                    fromX: anchor.maxX,
                    toX: slot.minX,
                    isBypassArc: skippedSinceAnchor,
                    targetStageID: slot.stageID
                ))
                anchor = slot
                skippedSinceAnchor = false
            }
        }
        builtSegments.append(Segment(
            fromX: anchor.maxX,
            toX: outFrame.minX,
            isBypassArc: skippedSinceAnchor,
            targetStageID: nil
        ))
        self.segments = builtSegments
    }

    public func frame(for stageID: PipelineStageID) -> SlotFrame? {
        nodeFrames.first { $0.stageID == stageID }
    }
}
