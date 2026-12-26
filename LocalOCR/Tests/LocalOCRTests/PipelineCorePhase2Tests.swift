import CoreGraphics
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.2.0 Phase 2: Interactive Pipeline Core")
struct PipelineCorePhase2Tests {
    @MainActor
    @Test("PipelineRunSnapshot transitions preserve bypassed stages and compute progress")
    func snapshotStateMachine() {
        let suiteName = "picktype.phase2.snap.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.selectedVADModel = ""
        settings.subtitleSpeakerLabels = false
        settings.subtitlePhoneticCorrectionEnabled = true
        settings.subtitleLLMProofreadMode = .off
        settings.subtitleTranslateMode = .bilingual

        let bp = PipelineBlueprintFactory.subtitles(
            settings: settings,
            ffmpegReady: true,
            whisperReady: true,
            lexiconCount: 0
        )

        var snap = PipelineRunSnapshot()
        snap.begin(blueprint: bp, inputCount: 2)
        #expect(snap.isRunning == true)
        #expect(snap.inputCount == 2)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subExtractAudio }!) == .pending)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subVAD }!) == .bypassed)

        snap.markStageRunning(.subTranscribe, progress: 0.5, detail: "50%", blueprint: bp, elapsedForPrevious: 0.4)
        #expect(snap.activeStage == .subTranscribe)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subExtractAudio }!).isDone == true)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subVAD }!) == .bypassed)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subTranscribe }!).isRunning == true)
        #expect(snap.overallProgress > 0 && snap.overallProgress < 1.0)

        snap.markStageFailed(.subTranscribe, message: "disk full")
        #expect(snap.isRunning == false)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subTranscribe }!).isFailed == true)

        snap.begin(blueprint: bp, inputCount: 1)
        snap.markAllCompleted(blueprint: bp, outputCount: 3, elapsedForActive: 1.2)
        #expect(snap.isRunning == false)
        #expect(snap.outputCount == 3)
        #expect(snap.overallProgress == 1.0)
        #expect(snap.status(for: bp.nodes.first { $0.id == .subVAD }!) == .bypassed)
    }

    @MainActor
    @Test("PipelineTelemetryStore isolates kinds and tracks elapsed times")
    func telemetryStoreIsolation() {
        let suiteName = "picktype.phase2.store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let store = PipelineTelemetryStore()
        let shotBP = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: true, mlxReady: false)
        let mediaBP = PipelineBlueprintFactory.mediaConvert(
            options: MediaConversionOptions(),
            ffmpegReady: true,
            hwAccelReady: true,
            lang: .zhHans
        )

        store.beginRun(.screenshotOCR, blueprint: shotBP, inputCount: 1)
        store.enterStage(.screenshotOCR, stage: .shotVision, blueprint: shotBP, progress: 0.4, detail: "Reading")
        #expect(store.snapshot(for: .screenshotOCR).isRunning == true)
        #expect(store.snapshot(for: .mediaConvert).isRunning == false)

        store.beginRun(.mediaConvert, blueprint: mediaBP, inputCount: 2)
        store.finishRun(.screenshotOCR, blueprint: shotBP, outputCount: 1)
        #expect(store.snapshot(for: .screenshotOCR).overallProgress == 1.0)
        #expect(store.snapshot(for: .mediaConvert).isRunning == true)
    }

    @MainActor
    @Test("PipelineTrackLayoutMetrics creates single contiguous bypass arcs over skipped nodes")
    func trackLayoutBypassArcs() {
        let suiteName = "picktype.phase2.layout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.selectedLayoutModel = ""
        settings.selectedCropTextModel = ""
        settings.selectedInpaintModel = ""
        settings.batchTranslateEnabled = false
        settings.batchFormats = [.searchablePDF]
        settings.translationMemoryEnabled = false

        let bp = PipelineBlueprintFactory.batchOCR(settings: settings, mlxReady: true, lexiconCount: 0)
        let compact = PipelineTrackLayoutMetrics(nodes: bp.nodes, expanded: false)
        let expanded = PipelineTrackLayoutMetrics(nodes: bp.nodes, expanded: true)

        #expect(expanded.totalWidth > compact.totalWidth)
        #expect(compact.segments.allSatisfy { $0.toX > $0.fromX })
        // Skipping cropText + lexiconTM + inpaint + translate creates ONE contiguous bypass arc directly to batchExport.
        let arcSegments = compact.segments.filter(\.isBypassArc)
        #expect(arcSegments.contains(where: { $0.targetStageID == .batchRecognize }))
        #expect(arcSegments.contains(where: { $0.targetStageID == .batchExport }))
    }

    @Test("PipelineStripUIState.shouldDropNode enforces optionality and threshold")
    func dragDropThreshold() {
        #expect(PipelineStripUIState.shouldDropNode(offsetY: 45, isOptional: true) == false)
        #expect(PipelineStripUIState.shouldDropNode(offsetY: 46, isOptional: true) == true)
        #expect(PipelineStripUIState.shouldDropNode(offsetY: 120, isOptional: false) == false)
        #expect(PipelineStripUIState.shouldDropNode(offsetY: -20, isOptional: true) == false)
    }

    @MainActor
    @Test("PipelineBlueprintFactory builds all 6 pipelines with accurate Full vs Lite parity")
    func factoryAllSixBlueprints() {
        let suiteName = "picktype.phase2.factory.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.selectedVADModel = "ggml-silero-v5.1.2.bin"
        settings.selectedInpaintModel = "lama.mlpackage"
        settings.subtitlePhoneticCorrectionEnabled = false
        settings.subtitleLLMProofreadMode = .off
        settings.autoTranslateScreenshot = false

        let fullShot = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: false, mlxReady: true)
        let liteShot = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: true, mlxReady: false)
        #expect(fullShot.nodes.count == 4)
        #expect(fullShot.nodes.contains(where: { $0.id == .shotFineMLX }))
        #expect(liteShot.nodes.count == 3)
        #expect(!liteShot.nodes.contains(where: { $0.id == .shotFineMLX }))
        #expect(fullShot.isStageEnabled(.shotTranslate) == false)

        let subs = PipelineBlueprintFactory.subtitles(settings: settings, ffmpegReady: true, whisperReady: true, lexiconCount: 12)
        #expect(subs.nodes.count == 8)
        #expect(subs.isStageEnabled(.subVAD) == true)
        #expect(subs.isStageEnabled(.subPhoneticFix) == false)
        #expect(subs.isStageEnabled(.subLLMProofread) == false)
        #expect(subs.isStageEnabled(.subExtractAudio) == true)
        #expect(subs.nodes.first(where: { $0.id == .subExtractAudio })?.isOptional == false)

        let docs = PipelineBlueprintFactory.documentConvert(
            settings: settings,
            options: DocumentConversionOptions(),
            isLite: false,
            pandocReady: true,
            typstReady: false
        )
        #expect(docs.nodes.count == 4)

        let media = PipelineBlueprintFactory.mediaConvert(
            options: MediaConversionOptions(),
            ffmpegReady: true,
            hwAccelReady: true,
            lang: .en
        )
        #expect(media.nodes.count == 4)
        #expect(media.isStageEnabled(.mediaTrim) == false)

        let lex = PipelineBlueprintFactory.lexiconLayers(
            sessionTermCount: 3,
            learnedCount: 5,
            pinnedCount: 0,
            domainCount: 120,
            budgetUsed: 68,
            budgetLimit: 180,
            postCorrectEnabled: true,
            lang: .zhHans
        )
        #expect(lex.nodes.count == 6)
        #expect(lex.isStageEnabled(.lexSessionTerms) == true)
        #expect(lex.isStageEnabled(.lexPinned) == false)
        #expect(lex.nodes.first(where: { $0.id == .lexBudgetGate })?.isOptional == false)

        // All 6 pipelines produce valid positive track widths.
        for bp in [fullShot, liteShot, subs, docs, media, lex] {
            let m = PipelineTrackLayoutMetrics(nodes: bp.nodes, expanded: false)
            #expect(m.totalWidth > 200)
            #expect(m.segments.count >= 2)
        }
    }
}
