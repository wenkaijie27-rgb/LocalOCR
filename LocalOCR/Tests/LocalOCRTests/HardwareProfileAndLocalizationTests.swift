import Foundation
import Testing
@testable import LocalOCRCore

@Suite("HardwareProfile, Compute Mode & Localization Tests")
struct HardwareProfileAndLocalizationTests {
    @Test("HardwareProfile parses M1–M6 tiers and Intel x86_64 accurately")
    func parsesChipFamiliesAndTiers() {
        let m2 = HardwareProfile.parse(
            brandString: "Apple M2",
            architecture: "arm64",
            memoryGB: 16,
            performanceCores: 4,
            efficiencyCores: 4
        )
        #expect(m2.chipFamily == .m2)
        #expect(m2.chipTier == .base)
        #expect(!m2.hasDynamicCaching)
        #expect(!m2.hasGPUNeuralAccelerators)
        #expect(m2.recommendedMLXCacheLimitMB == 1536)
        #expect(m2.recommendedVLMBatchSize == 2)
        #expect(m2.recommendedComicWorkers == 1)

        let m3Pro = HardwareProfile.parse(
            brandString: "Apple M3 Pro",
            architecture: "arm64",
            memoryGB: 36,
            performanceCores: 6,
            efficiencyCores: 6
        )
        #expect(m3Pro.chipFamily == .m3)
        #expect(m3Pro.chipTier == .pro)
        #expect(m3Pro.hasDynamicCaching)
        #expect(!m3Pro.hasGPUNeuralAccelerators)
        #expect(m3Pro.recommendedVLMBatchSize == 6)
        #expect(m3Pro.recommendedComicWorkers == 2)

        let m5Max = HardwareProfile.parse(
            brandString: "Apple M5 Max",
            architecture: "arm64",
            memoryGB: 64,
            performanceCores: 12,
            efficiencyCores: 4
        )
        #expect(m5Max.chipFamily == .m5)
        #expect(m5Max.chipTier == .max)
        #expect(m5Max.hasGPUNeuralAccelerators)
        #expect(m5Max.hasDualANEOrMultiDie)
        #expect(m5Max.recommendedVLMBatchSize == 8)
        #expect(m5Max.recommendedLaMaWorkers == 2)

        let m6 = HardwareProfile.parse(
            brandString: "Apple M6",
            architecture: "arm64",
            memoryGB: 32,
            performanceCores: 6,
            efficiencyCores: 4
        )
        #expect(m6.chipFamily == .m6)
        #expect(m6.hasGPUNeuralAccelerators)
        #expect(m6.hasDualANEOrMultiDie)
        #expect(m6.recommendedLaMaWorkers == 2)

        let intel = HardwareProfile.parse(
            brandString: "Intel(R) Core(TM) i9-9980HK CPU @ 2.40GHz",
            architecture: "x86_64",
            memoryGB: 32,
            performanceCores: 8,
            efficiencyCores: 0
        )
        #expect(intel.chipFamily == .intel)
        #expect(!intel.isAppleSilicon)
        #expect(intel.recommendedComicWorkers == 1)
    }

    @Test("AppSettings persists computeDeviceMode and appLanguage")
    @MainActor
    func persistsComputeAndLanguageSettings() {
        let suite = "localocr.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.computeDeviceMode == .autoHardware)
        #expect(settings.appLanguage == .system)

        settings.computeDeviceMode = .cpuOnly
        settings.appLanguage = .en

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.computeDeviceMode == .cpuOnly)
        #expect(reloaded.appLanguage == .en)
    }

    @Test("L10n switches between Chinese and English accurately")
    func localizationSwitchesCleanly() {
        #expect(L10n.t("设置", "Settings", .zhHans) == "设置")
        #expect(L10n.t("设置", "Settings", .en) == "Settings")
    }

    @Test("ModelCatalog cleanly groups models into OCR, translation, and manga categories")
    func catalogCategoriesArePopulated() {
        #expect(ModelCatalog.items(for: .ocr).contains(where: { $0.id == "mlx-community/PaddleOCR-VL-1.6-5bit" }))
        #expect(ModelCatalog.items(for: .translation).contains(where: { $0.id == "mlx-community/HY-MT1.5-1.8B-4bit" }))
        #expect(ModelCatalog.items(for: .manga).contains(where: { $0.id == "mlboydaisuke/LaMa-CoreML" }))
    }
}
