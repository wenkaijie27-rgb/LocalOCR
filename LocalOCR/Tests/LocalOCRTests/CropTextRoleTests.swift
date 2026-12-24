import Foundation
@testable import LocalOCRCore
import Testing

/// The crop reader (读小块文字): its own optional role, known by its files, never part of first setup, and a list
/// that shows the other crop readers with the reason each cannot run.
@Suite("Crop text role")
struct CropTextRoleTests {
    static func judge(_ model: HFModelSummary) -> ModelJudgement {
        ModelDiscoveryCoverageTests.judge(model, .cropText)
    }

    static let hayaiFiles = ["hayai_prefill_int4.onnx", "hayai_decode_int8.onnx", "tokenizer.json", "pos_embedding.npy", "LICENSE", "README.md"]

    @Test("optional ONNX role in comic translation, pinned with a hash per file")
    func role() throws {
        let role = ModelRole.cropText
        #expect(role.capability == .recognizeText && role.isOptional && role.runtimes == [.onnx])
        #expect(ModelFeature.comicTranslation.chain.map(\.role).contains(.cropText))
        let recommended = ModelCatalog.entries(for: .cropText).first { $0.isRecommendedDefault }
        let entry = try #require(recommended)
        #expect(entry.id == "artsaraiva/hayai-ocr-v2.7-onnx")
        #expect((entry.pinnedRevision ?? "").count == 40)
        #expect(entry.fileHashes.count == 4)
        #expect(entry.fileHashes.values.allSatisfy { $0.count == 64 })
        #expect(ModelCatalog.inferRole(fromRepoID: "someone/hayai-ocr-v3") == .cropText)
    }

    @Test("the format is known by its files")
    func format() {
        #expect(CropReaderFormat.detect(fileNames: Self.hayaiFiles) == .hayai)
        #expect(CropReaderFormat.detect(fileNames: ["model.onnx", "tokenizer.json"]) == nil)
        let j = Self.judge(ModelDiscoveryCoverageTests.repo("someone/renamed-reader-onnx", files: Self.hayaiFiles, pipeline: "image-to-text", tags: ["ocr", "manga", "onnx"]))
        #expect(j.runtime == .onnx && j.support.isInstallable)
        #expect(j.allowPatterns.contains("pos_embedding.npy"))
        let regions = ModelDiscoveryCoverageTests.judge(ModelDiscoveryCoverageTests.repo("artsaraiva/hayai-ocr-v2.7-onnx", files: Self.hayaiFiles, tags: ["ocr", "manga", "onnx"]), .textRegions)
        #expect(regions.belongsElsewhere)
    }

    @Test("other crop readers are listed with a reason, non-commercial ones with their license")
    func others() {
        let cases: [(String, [String], String?)] = [
            ("kha-white/manga-ocr-base", ["config.json", "pytorch_model.bin", "vocab.txt"], "apache-2.0"),
            ("l0wgear/manga-ocr-2025-onnx", ["encoder_model.onnx", "decoder_model.onnx", "vocab.txt"], "apache-2.0"),
            ("muscgab/manga-ocr-nar-small", ["model.safetensors", "config.json"], "cc-by-nc-sa-4.0"),
            ("jzhang533/PaddleOCR-VL-For-Manga", ["model.safetensors", "config.json"], "apache-2.0"),
            ("fumetodev/PP-OCRv6_small_rec_manga_ONNX", ["rec.onnx", "dict.txt"], "apache-2.0"),
            ("JustANormalTinkerer/hayai-ocr-v2.5-nova", ["model.safetensors", "config.json"], "apache-2.0"),
        ]
        for (id, files, license) in cases {
            let j = Self.judge(ModelDiscoveryCoverageTests.repo(id, files: files, pipeline: "image-to-text", tags: ["ocr", "manga"], license: license))
            #expect(!j.belongsElsewhere, "\(id) is listed")
            #expect(!j.support.isInstallable, "\(id) cannot run")
            #expect(j.support.localizedReason(.zhHans)?.isEmpty == false, "\(id) has a reason")
        }
        #expect(ModelSupportJudge.licenseNotice("cc-by-nc-sa-4.0") != nil)
    }

    @Test("an installed reader is used unless the role was turned off")
    @MainActor
    func selection() {
        let suite = "crop-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.selectedCropTextModel == "artsaraiva/hayai-ocr-v2.7-onnx")
        settings.selectedCropTextModel = ""
        #expect(settings.hasTurnedOffCropText)
        ModelInstaller.applySelection(role: .cropText, newID: "someone/reader", keptPreviousID: nil, replacing: nil, activation: .always, settings: settings)
        #expect(settings.selectedCropTextModel == "")
        settings.selectedCropTextModel = "someone/old-reader"
        ModelInstaller.applySelection(role: .cropText, newID: "someone/reader", keptPreviousID: nil, replacing: nil, activation: .never, settings: settings)
        #expect(settings.selectedCropTextModel == "someone/reader")
    }

    @Test("an ONNX file in the Hugging Face cache (a link to its blob) passes the size check")
    func linkedFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("onnx-link-\(UUID().uuidString)")
        let snap = dir.appendingPathComponent("snapshot")
        try FileManager.default.createDirectory(at: snap, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let blob = dir.appendingPathComponent("blob")
        try Data(repeating: 1, count: 4096).write(to: blob)
        try FileManager.default.createSymbolicLink(at: snap.appendingPathComponent("model_int8.onnx"), withDestinationURL: blob)
        #expect(ONNXRuntimeAdapter().validate(snap).ok)
    }

    @Test("a local folder with the reader's files is classified by them")
    func scanner() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in Self.hayaiFiles { try Data(repeating: 1, count: 2048).write(to: dir.appendingPathComponent(name)) }
        let hit = LocalModelScanner.classify(at: dir, nameHint: "0123456789abcdef0123456789abcdef01234567")
        #expect(hit?.0 == .cropText && hit?.1 == .onnx)
    }
}

@Suite("Second text-region model")
struct SecondRegionModelTests {
    @Test("off by default; the same model as the first, or a missing one, gives nothing")
    @MainActor
    func offByDefault() {
        let suite = "second-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.secondTextRegionsModel == "")
        #expect(ModelResolver.secondTextRegionsPath(settings: settings) == nil)
        settings.secondTextRegionsModel = settings.selectedTextRegionsModel
        #expect(ModelResolver.secondTextRegionsPath(settings: settings) == nil)
        settings.secondTextRegionsModel = "someone/not-installed"
        #expect(ModelResolver.secondTextRegionsPath(settings: settings) == nil)
    }

    @Test("Moji is pinned, carries its AGPL notice and is not recommended")
    func moji() throws {
        let entry = try #require(ModelCatalog.entry(id: "ImSakushi/typer-text-detect"))
        #expect(entry.role == .textRegions && entry.runtime == .onnx)
        #expect(!entry.isRecommendedDefault)
        #expect(entry.licenseNotice == "AGPL")
        #expect((entry.pinnedRevision ?? "").count == 40)
        #expect(entry.fileHashes["typer-text-detect-v5.onnx"]?.count == 64)
        #expect(ModelCatalog.defaultModelID(for: .textRegions) == "ogkalu/comic-text-and-bubble-detector")
    }
}
