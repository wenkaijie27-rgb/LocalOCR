import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Advanced Settings, Undo/Redo & Scoped Reset")
struct AdvancedSettingsAndUndoTests {
    @MainActor
    private func makeIsolatedSettings() -> (AppSettings, UserDefaults, String) {
        let suiteName = "local.wenkaijie.picktype.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = AppSettings(defaults: defaults)
        return (settings, defaults, suiteName)
    }

    @Test("Undo/Redo basic stack, coalescing window, and history cap")
    @MainActor
    func undoRedoAndCoalescing() {
        let (settings, defaults, suiteName) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = AppConfigurationUndoManager(maxHistoryCount: 3, coalesceWindowSeconds: 0.8)
        manager.attach(to: settings)

        let base = Date(timeIntervalSince1970: 1_000_000)
        let s0 = settings.makeSnapshot()
        var s1 = s0; s1.mlxResidentBudgetMB = 2048
        var s2 = s1; s2.mlxResidentBudgetMB = 4096
        var s3 = s2; s3.mlxResidentBudgetMB = 8192

        // Same scope + key within 0.8s coalesces into one entry
        manager.record(scope: .advancedMLX, coalesceKey: "mlxResidentBudgetMB", titleZh: "调整显存", titleEn: "Budget", before: s0, after: s1, at: base)
        manager.record(scope: .advancedMLX, coalesceKey: "mlxResidentBudgetMB", titleZh: "调整显存", titleEn: "Budget", before: s1, after: s2, at: base.addingTimeInterval(0.4))
        #expect(manager.undoCount == 1)

        // Outside coalescing window creates a second entry
        manager.record(scope: .advancedMLX, coalesceKey: "mlxResidentBudgetMB", titleZh: "调整显存", titleEn: "Budget", before: s2, after: s3, at: base.addingTimeInterval(2.0))
        #expect(manager.undoCount == 2)

        // Max history cap of 3 drops oldest entry
        var s4 = s3; s4.vlmBatchSize = 4
        var s5 = s4; s5.inpaintMaskDilatePixels = 6
        manager.record(scope: .advancedVLM, coalesceKey: "vlmBatchSize", titleZh: "批处理", titleEn: "Batch", before: s3, after: s4, at: base.addingTimeInterval(3.0))
        manager.record(scope: .advancedInpaint, coalesceKey: "inpaintMaskDilatePixels", titleZh: "外扩", titleEn: "Dilate", before: s4, after: s5, at: base.addingTimeInterval(4.0))
        #expect(manager.undoCount == 3)

        // Undo & redo round-trip on live AppSettings
        let undone = manager.undo()
        #expect(undone != nil)
        #expect(manager.canRedo)
        #expect(settings.vlmBatchSize == 4)
        let redone = manager.redo()
        #expect(redone != nil)
        #expect(settings.inpaintMaskDilatePixels == 6)
    }

    @Test("Automatic tracking, performTransaction, and withoutRecordingUndo suppression")
    @MainActor
    func transactionsAndSuppression() {
        let (settings, defaults, suiteName) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = AppConfigurationUndoManager()
        manager.attach(to: settings)

        settings.withoutRecordingUndo {
            settings.vlmMaxTokens = 6144
        }
        manager.syncBaseline()
        #expect(!manager.canUndo)

        let changed = manager.performTransaction(scope: .advancedTranslationModel, titleZh: "调整翻译采样", titleEn: "Tune translation") {
            settings.translationTemperature = 0.35
            settings.translationTopP = 0.90
            settings.translationRepetitionPenalty = 1.15
        }
        #expect(changed)
        #expect(manager.undoCount == 1)

        manager.undo()
        #expect(settings.translationTemperature == 0.0)
        #expect(settings.translationTopP == 1.0)
        #expect(settings.translationRepetitionPenalty == 1.0)

        manager.redo()
        #expect(abs(settings.translationTemperature - 0.35) < 0.001)
        #expect(abs(settings.translationTopP - 0.90) < 0.001)
        #expect(abs(settings.translationRepetitionPenalty - 1.15) < 0.001)
    }

    @Test("Scoped reset affects only target fields, preserves paths, and is undoable")
    @MainActor
    func scopedResetAndUndo() {
        let (settings, defaults, suiteName) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let customOCRPath = "/tmp/custom-picktype-ocr-\(UUID().uuidString)"
        let customTranscribePath = "/tmp/custom-picktype-transcribe-\(UUID().uuidString)"
        settings.ocrBasePath = customOCRPath
        settings.transcribeBasePath = customTranscribePath
        settings.appAppearanceMode = .dark
        settings.mlxResidentBudgetMB = 4096
        settings.mlxWiredLimitEnabled = false
        settings.vlmMaxTokens = 8192

        let manager = AppConfigurationUndoManager()
        manager.attach(to: settings)

        // Reset MLX only: appearance & VLM must remain unchanged
        #expect(manager.resetScope(.advancedMLX, titleZh: "恢复 MLX 默认", titleEn: "Reset MLX"))
        #expect(settings.mlxResidentBudgetMB == 0)
        #expect(settings.mlxWiredLimitEnabled == true)
        #expect(settings.appAppearanceMode == .dark)
        #expect(settings.vlmMaxTokens == 8192)

        // Undo brings MLX values back
        manager.undo()
        #expect(settings.mlxResidentBudgetMB == 4096)
        #expect(settings.mlxWiredLimitEnabled == false)

        // Reset ALL preserves ocrBasePath & transcribeBasePath
        #expect(manager.resetScope(.allSettings, titleZh: "恢复全部默认", titleEn: "Reset all"))
        #expect(settings.appAppearanceMode == .system)
        #expect(settings.vlmMaxTokens == 4096)
        #expect(settings.ocrBasePath == customOCRPath)
        #expect(settings.transcribeBasePath == customTranscribePath)

        // And resetting all is undoable too!
        manager.undo()
        #expect(settings.appAppearanceMode == .dark)
        #expect(settings.vlmMaxTokens == 8192)
        #expect(settings.mlxResidentBudgetMB == 4096)
    }

    @Test("Backup codec round-trips advanced fields and remains compatible with legacy v1 backups")
    @MainActor
    func backupCompatibility() throws {
        let (src, srcDefaults, srcSuite) = makeIsolatedSettings()
        let (dst, dstDefaults, dstSuite) = makeIsolatedSettings()
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        src.coreMLComputeUnits = .cpuAndNeuralEngine
        src.coreMLEPCacheEnabled = false
        src.visionRecognitionLevel = .fast
        src.visionMinimumTextHeight = 0.04
        src.visionCustomWordsLimit = 250
        src.whisperVADThreshold = 0.65
        src.speechMaxSegmentSeconds = 15.0
        src.speakerMergeThreshold = 0.72
        src.textRegionScoreThreshold = 0.45
        src.inpaintMaskDilatePixels = 4

        let data = try src.exportBackupData(edition: "Picktype", appVersion: "2.0.0", includeGlossariesAndPresets: false)
        _ = try dst.importBackupData(data)

        #expect(dst.coreMLComputeUnits == .cpuAndNeuralEngine)
        #expect(dst.coreMLEPCacheEnabled == false)
        #expect(dst.visionRecognitionLevel == .fast)
        #expect(abs(dst.visionMinimumTextHeight - 0.04) < 0.001)
        #expect(dst.visionCustomWordsLimit == 250)
        #expect(abs(dst.whisperVADThreshold - 0.65) < 0.001)
        #expect(abs(dst.speechMaxSegmentSeconds - 15.0) < 0.001)
        #expect(abs(dst.speakerMergeThreshold - 0.72) < 0.001)
        #expect(abs(dst.textRegionScoreThreshold - 0.45) < 0.001)
        #expect(dst.inpaintMaskDilatePixels == 4)

        // Strip one new key from JSON to verify legacy v1 backups without advanced keys still decode cleanly
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var snap = try #require(json["snapshot"] as? [String: Any])
        snap.removeValue(forKey: "mlxResidentBudgetMB")
        snap.removeValue(forKey: "coreMLComputeUnits")
        snap.removeValue(forKey: "inpaintMaskDilatePixels")
        json["snapshot"] = snap
        let legacyData = try JSONSerialization.data(withJSONObject: json)
        let decoded = try SettingsBackupCodec.decodeBackup(from: legacyData)
        #expect(decoded.snapshot.mlxResidentBudgetMB == nil)
        #expect(decoded.snapshot.coreMLComputeUnits == nil)
        #expect(decoded.snapshot.inpaintMaskDilatePixels == nil)
    }

    @Test("Clamping, environment export, Vision options slicing, and RuntimeDiagnostics decoding")
    @MainActor
    func envAndDiagnostics() throws {
        let (settings, defaults, suiteName) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        settings.mlxResidentBudgetMB = 999_999
        #expect(settings.mlxResidentBudgetMB == 65536)
        settings.vlmMaxTokens = 100
        #expect(settings.vlmMaxTokens == 512)
        settings.inpaintMaskDilatePixels = 99
        #expect(settings.inpaintMaskDilatePixels == 16)
        settings.visionCustomWordsLimit = 2
        let opts = settings.makeVisionOptions(customWords: ["Alpha", "Beta", "Gamma"])
        #expect(opts.customWords == ["Alpha", "Beta"])

        let env = settings.advancedRuntimeEnvironmentVariables()
        #expect(env["LOCALOCR_RESIDENT_BUDGET_MB"] == "65536")
        #expect(env["LOCALOCR_VLM_MAX_TOKENS"] == "512")
        #expect(env["LOCALOCR_INPAINT_MASK_DILATE"] == "16")
        #expect(env["LOCALOCR_COREML_COMPUTE_UNITS"] == "ALL")

        let sampleJSON = """
        {
          "mlx": "0.30.1",
          "mlx_vlm": "0.3.2",
          "mlx_lm": "0.28.4",
          "macos": "26.2",
          "gpu_architecture": "applegpu_g17g",
          "device_name": "Apple M5",
          "memory_gb": 32.0,
          "recommended_working_set_gb": 24.0,
          "neural_accelerators": true,
          "wired_limit_mb": 4096,
          "memory": {
            "budget_mb": 16384,
            "resident_mb": 2048,
            "models": {"ocr:PaddleOCR": 1024},
            "evictions": 1
          }
        }
        """
        let report = try JSONDecoder().decode(RuntimeDiagnosticsReport.self, from: Data(sampleJSON.utf8))
        #expect(report.mlx == "0.30.1")
        #expect(report.neuralAccelerators == true)
        #expect(report.wiredLimitMB == 4096)
        #expect(report.memory.budgetMB == 16384)
        #expect(report.memory.residentMB == 2048)
        #expect(report.memory.evictions == 1)
    }
}
