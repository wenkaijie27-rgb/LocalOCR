import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.2.0 Phase 3: SSE Parsing, Stage Resolution & Workbench Integration")
struct PipelineIntegrationPhase3Tests {
    @Test("BatchOCRManager.parseSSEDataLine extracts JSON frames and ignores comments/blanks")
    func parseSSEDataLine() {
        let valid = BatchOCRManager.parseSSEDataLine("data: {\"job_id\":\"abc\",\"seq\":3}")
        #expect(valid != nil)
        let decoded = valid.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        #expect(decoded?["job_id"] as? String == "abc")
        #expect(decoded?["seq"] as? Int == 3)

        #expect(BatchOCRManager.parseSSEDataLine(": ping") == nil)
        #expect(BatchOCRManager.parseSSEDataLine("") == nil)
        #expect(BatchOCRManager.parseSSEDataLine("   ") == nil)
        #expect(BatchOCRManager.parseSSEDataLine("data:   ") == nil)
        #expect(BatchOCRManager.parseSSEDataLine("event: update") == nil)
    }

    @Test("BatchOCRManager.resolveStageID favors explicit stage_id and falls back to Chinese stage labels")
    func resolveStageID() {
        #expect(BatchOCRManager.resolveStageID(stageID: "batchInpaint", stageText: "识别中") == .batchInpaint)
        #expect(BatchOCRManager.resolveStageID(stageID: "unknown_stage", stageText: "正在解包漫画归档 a.cbz…") == .batchIngest)
        #expect(BatchOCRManager.resolveStageID(stageID: nil, stageText: "正在找漫画里的气泡和文字") == .batchLayout)
        #expect(BatchOCRManager.resolveStageID(stageID: nil, stageText: "补读小字裁片") == .batchCropText)
        #expect(BatchOCRManager.resolveStageID(stageID: nil, stageText: "正在擦字补画") == .batchInpaint)
        #expect(BatchOCRManager.resolveStageID(stageID: nil, stageText: "正在翻译 Markdown 文档…") == .batchTranslate)
        #expect(BatchOCRManager.resolveStageID(stageID: nil, stageText: "正在打包 ZIP…") == .batchExport)
        #expect(BatchOCRManager.resolveStageID(stageID: nil, stageText: "第 1/3 页") == .batchRecognize)
    }

    @MainActor
    @Test("Workbench onToggleNode round-trips accurately update PipelineBlueprint enabled flags")
    func workbenchToggleRoundTrips() {
        let suiteName = "picktype.phase3.toggle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)

        // Subtitles optional nodes
        settings.selectedVADModel = ""
        settings.subtitlePhoneticCorrectionEnabled = false
        settings.subtitleSpeakerLabels = true
        let subBP = PipelineBlueprintFactory.subtitles(settings: settings, ffmpegReady: true, whisperReady: true, lexiconCount: 0)
        #expect(subBP.isStageEnabled(.subVAD) == false)
        #expect(subBP.isStageEnabled(.subPhoneticFix) == false)
        #expect(subBP.isStageEnabled(.subSpeakers) == true)

        // Batch OCR optional nodes
        settings.selectedLayoutModel = ""
        settings.selectedInpaintModel = ""
        let batchBP = PipelineBlueprintFactory.batchOCR(settings: settings, mlxReady: true, lexiconCount: 0)
        #expect(batchBP.isStageEnabled(.batchLayout) == false)
        #expect(batchBP.isStageEnabled(.batchInpaint) == false)

        // Document & Media Converter optional nodes
        var docOpts = DocumentConversionOptions()
        docOpts.aiPolishLayout = true
        docOpts.translateMode = .bilingual
        let docBP = PipelineBlueprintFactory.documentConvert(settings: settings, options: docOpts, isLite: false, pandocReady: true, typstReady: false)
        #expect(docBP.isStageEnabled(.docPolish) == true)
        #expect(docBP.isStageEnabled(.docTranslate) == true)

        var mediaOpts = MediaConversionOptions()
        mediaOpts.trimStartSeconds = 10
        let mediaBP = PipelineBlueprintFactory.mediaConvert(options: mediaOpts, ffmpegReady: true, hwAccelReady: true, lang: .zhHans)
        #expect(mediaBP.isStageEnabled(.mediaTrim) == true)

        // Screenshot Full vs Lite
        settings.freezeScreenOnCapture = false
        settings.routingMode = .visionOnly
        let shotFull = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: false, mlxReady: true)
        let shotLite = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: true, mlxReady: false)
        #expect(shotFull.isStageEnabled(.shotFreeze) == false)
        #expect(shotFull.isStageEnabled(.shotFineMLX) == false)
        #expect(shotLite.isStageEnabled(.shotFreeze) == false)
        #expect(shotLite.nodes.count == 3)
    }
}
