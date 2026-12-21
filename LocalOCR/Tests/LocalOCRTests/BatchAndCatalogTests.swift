import Foundation
import LocalOCRCore
import Testing

@Suite("Batch & Catalog Tests")
struct BatchAndCatalogTests {
    @Test("Collects supported images and PDFs recursively while ignoring unsupported files")
    @MainActor
    func collectsSupportedFilesRecursively() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_batch_test_\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("nested", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let img1 = root.appendingPathComponent("a.png")
        let pdf1 = sub.appendingPathComponent("b.pdf")
        let txt1 = sub.appendingPathComponent("ignore.txt")
        let hidden = root.appendingPathComponent(".hidden.png")

        try Data([1]).write(to: img1)
        try Data([2]).write(to: pdf1)
        try Data([3]).write(to: txt1)
        try Data([4]).write(to: hidden)

        let files = BatchOCRManager.collectSupportedFiles(from: [root, img1])
        let names = Set(files.map(\.lastPathComponent))
        #expect(files.count == 2)
        #expect(names == ["a.png", "b.pdf"])
    }

    @Test("ModelCatalog defaults match AppSettings defaults")
    func catalogIncludesDefaultModels() {
        let ids = Set(ModelCatalog.recommendedItems.map(\.id))
        #expect(ids.contains(AppSettings.defaultVLMModel))
        #expect(ids.contains(AppSettings.defaultLayoutModel))
    }

    @Test("AppSettings defaults batch formats to searchable PDF and Markdown")
    @MainActor
    func defaultBatchFormats() {
        let suiteName = "localocr.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.batchFormats == [.searchablePDF, .markdown])
        #expect(settings.batchUseCustomOutputDir == false)
        #expect(settings.lanWebEnabled == false)
        #expect(settings.lanShowQRCode == false)
    }

    @Test("ModelCatalog includes M2 on-demand comic vision models and TranslateGemma with allowPatterns")
    func catalogIncludesM2ComicVisionAndTranslationModels() {
        let detector = ModelCatalog.recommendedItems.first { $0.id == "ogkalu/comic-text-and-bubble-detector" }
        let lama = ModelCatalog.recommendedItems.first { $0.id == "mlboydaisuke/LaMa-CoreML" }
        let gemma = ModelCatalog.recommendedItems.first { $0.id == "mlx-community/translategemma-4b-it-4bit" }

        #expect(detector?.role == .textRegions)
        #expect(detector?.runtime == .onnx)
        #expect(detector?.allowPatterns.contains("detector_int8.onnx") == true)
        #expect(lama?.role == .inpaint)
        #expect(lama?.runtime == .coreML)
        #expect(lama?.allowPatterns.contains("LaMa.mlpackage/*") == true)
        #expect(gemma?.role == .translateLocal)
    }

    @MainActor
    @Test("BatchOCRManager collects .cbz archives and BatchExportFormat supports .translatedCBZ")
    func batchCollectsCBZAndSupportsTranslatedCBZ() throws {
        #expect(BatchExportFormat.allCases.contains(.translatedCBZ))

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_cbz_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let cbz = root.appendingPathComponent("vol1.cbz")
        let txt = root.appendingPathComponent("readme.txt")
        try Data([0x50, 0x4B]).write(to: cbz)
        try Data([0x41]).write(to: txt)

        let files = BatchOCRManager.collectSupportedFiles(from: [root])
        #expect(files.map(\.lastPathComponent) == ["vol1.cbz"])
    }

    @Test("LocalModelScanner discovers ONNX and CoreML mlpackage comic vision weights")
    func scannerDiscoversComicVisionWeights() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_scan_comic_\(UUID().uuidString)", isDirectory: true)
        let detSnap = base.appendingPathComponent("models/hub/models--ogkalu--comic-text-and-bubble-detector/snapshots/main", isDirectory: true)
        let lamaSnap = base.appendingPathComponent("models/hub/models--mlboydaisuke--LaMa-CoreML/snapshots/main/LaMa.mlpackage", isDirectory: true)
        try FileManager.default.createDirectory(at: detSnap, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: lamaSnap, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data([0x08]).write(to: detSnap.appendingPathComponent("detector_int8.onnx"))
        try Data("{}".utf8).write(to: detSnap.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: lamaSnap.appendingPathComponent("Manifest.json"))

        let discovered = LocalModelScanner.scan(ocrBasePath: base.path)
        let detector = discovered.models(for: .textRegions).first
        let lama = discovered.models(for: .inpaint).first
        #expect(detector?.id == "ogkalu/comic-text-and-bubble-detector")
        #expect(detector?.runtime == .onnx)
        #expect(lama?.id == "mlboydaisuke/LaMa-CoreML")
        #expect(lama?.runtime == .coreML)
        // The file a pipeline loads comes from the runtime adapter, not a hard-coded name.
        #expect(detector.flatMap { ModelRuntimeAdapters.loadablePath(for: $0) }?.lastPathComponent == "detector_int8.onnx")
        #expect(lama.flatMap { ModelRuntimeAdapters.loadablePath(for: $0) }?.lastPathComponent == "LaMa.mlpackage")
    }
}
