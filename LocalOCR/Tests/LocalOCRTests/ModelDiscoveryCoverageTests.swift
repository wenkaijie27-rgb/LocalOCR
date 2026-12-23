import Foundation
@testable import LocalOCRCore
import Testing

/// Discovery decides from facts (files, config, shapes), not from a list of names: models from many vendors,
/// and names nobody wrote down, must come out right for every role.
@Suite("Model discovery coverage")
struct ModelDiscoveryCoverageTests {
    static let architectures = MLXArchitectures(
        vlmTypes: ["qwen2_vl", "qwen2_5_vl", "qwen3_vl", "unlimited_ocr", "dots_ocr", "paddleocr_vl", "mistral3", "hunyuan_vl", "pp_doclayout_v3", "gemma3"],
        vlmRemap: ["unlimited-ocr": "unlimited_ocr"],
        lmTypes: ["qwen3", "llama", "gemma3_text", "hunyuan_v1_dense"],
        versions: "mlx-vlm test · mlx-lm test"
    )

    /// A Hugging Face API record, as `/api/models?expand[]=…` returns it.
    static func repo(
        _ id: String,
        files: [String],
        modelType: String? = nil,
        pipeline: String? = nil,
        tags: [String] = [],
        library: String? = nil,
        license: String? = "apache-2.0",
        downloads: Int = 5000,
        gated: Bool = false
    ) -> HFModelSummary {
        var json: [String: Any] = [
            "id": id,
            "downloads": downloads,
            "likes": 10,
            "tags": tags,
            "gated": gated ? "auto" : false,
            "siblings": files.map { ["rfilename": $0] },
            "cardData": license.map { ["license": $0] } ?? [:],
        ]
        if let modelType { json["config"] = ["model_type": modelType] }
        if let pipeline { json["pipeline_tag"] = pipeline }
        if let library { json["library_name"] = library }
        return HFModelSummary(json: json)!
    }

    static let mlxFiles = ["config.json", "model.safetensors", "tokenizer.json", "preprocessor_config.json"]

    static func judge(_ model: HFModelSummary, _ role: ModelRole) -> ModelJudgement {
        ModelSupportJudge.judge(model, role: role, architectures: architectures, rules: CuratedModelCatalog.document.discovery.rules(for: role))
    }

    // MARK: Several vendors per role

    @Test("fine OCR: models from several vendors run when MLX knows their architecture")
    func fineOCRVendors() {
        let cases: [(String, String)] = [
            ("baidu/Unlimited-OCR", "unlimited-ocr"),
            ("dots-studio/dots.mocr", "dots_ocr"),
            ("tencent/HunyuanOCR", "hunyuan_vl"),
            ("lightonai/LightOnOCR-2-1B", "mistral3"),
            ("mlx-community/PaddleOCR-VL-1.6-4bit", "paddleocr_vl"),
            ("opendatalab/MinerU2.5-2509-1.2B", "qwen2_vl"),
        ]
        for (id, type) in cases {
            let j = Self.judge(Self.repo(id, files: Self.mlxFiles, modelType: type, pipeline: "image-text-to-text"), .fineOCR)
            #expect(!j.belongsElsewhere, "\(id) belongs to fine OCR")
            #expect(j.runtime == .mlx && j.support.isInstallable, "\(id) should be usable")
        }
    }

    @Test("an unknown name with a supported layout shows as usable")
    func unknownNameSupportedLayout() {
        let ocr = Self.repo("someone-new/Zephyr-OCR-3B", files: Self.mlxFiles, modelType: "qwen2_5_vl", pipeline: "image-text-to-text", downloads: 12)
        #expect(Self.judge(ocr, .fineOCR).support == .available)

        let translator = Self.repo("newlab/Mira-Translate-2B-MLX", files: Self.mlxFiles, modelType: "qwen3", pipeline: "translation", downloads: 3)
        #expect(Self.judge(translator, .translateLocal).support == .available)

        let inpaint = Self.repo("anyone/clean-pages-inpaint-onnx", files: ["model.onnx", "README.md"], tags: ["inpainting", "onnx"])
        let j = Self.judge(inpaint, .inpaint)
        #expect(j.runtime == .onnx && j.support == .available)

        let detector = Self.repo("anyone/manga-bubble-detr", files: ["best.onnx"], pipeline: "object-detection")
        #expect(Self.judge(detector, .textRegions).support == .available)
        // Trained with Ultralytics: usable, but under AGPL whatever the card says; no license stated is flagged too.
        let yolo = Self.repo("anyone/manga-bubble-yolo", files: ["onnx/yolo26n.onnx"], pipeline: "object-detection", library: "ultralytics")
        #expect(Self.judge(yolo, .textRegions).support == .licenseRestricted)
        #expect(ModelSupportJudge.licenseNotice(for: yolo) == "AGPL")
        #expect(ModelSupportJudge.licenseNotice(nil) == "许可证未注明")

        let whisper = Self.repo("anyone/whisper-cantonese-ggml", files: ["ggml-small-yue-q5_0.bin"], pipeline: "automatic-speech-recognition")
        #expect(Self.judge(whisper, .transcribe).runtime == .whisperCpp)
    }

    @Test("translation: several vendors, and VLMs are not translators")
    func translateVendors() {
        for (id, type) in [("mlx-community/HY-MT1.5-1.8B-4bit", "hunyuan_v1_dense"), ("mlx-community/translategemma-4b-it-4bit", "gemma3_text"), ("pfnet/plamo-translate-mlx", "llama")] {
            let j = Self.judge(Self.repo(id, files: Self.mlxFiles, modelType: type, pipeline: "translation"), .translateLocal)
            #expect(j.support.isInstallable, "\(id)")
        }
        let marian = Self.judge(Self.repo("Helsinki-NLP/opus-mt-en-zh", files: ["config.json", "model.safetensors"], modelType: "marian", pipeline: "translation"), .translateLocal)
        #expect(!marian.support.isInstallable && marian.support.localizedReason(.zhHans) != nil)
    }

    @Test("image repair: LaMa, MI-GAN, AOT-GAN exports run; diffusion editors are listed with the memory they need")
    func inpaintFamilies() {
        let onnx: [(String, [String])] = [
            ("Carve/LaMa-ONNX", ["lama_fp32.onnx"]),
            ("andraniksargsyan/migan", ["migan_pipeline_v2.onnx", "migan.onnx"]),
            ("cwxue/aotgan-onnx-float", ["aotgan.onnx"]),
            ("mayocream/lama-manga-onnx", ["lama-manga.onnx"]),
        ]
        for (id, files) in onnx {
            let j = Self.judge(Self.repo(id, files: files, tags: ["inpainting"]), .inpaint)
            #expect(j.runtime == .onnx && j.support.isInstallable, "\(id)")
        }
        let coreml = Self.judge(Self.repo("mlboydaisuke/LaMa-CoreML", files: ["LaMa.mlpackage/Manifest.json", "LaMa.mlpackage/Data/com.apple.CoreML/model.mlmodel"], tags: ["inpainting"]), .inpaint)
        #expect(coreml.runtime == .coreML && coreml.support.isInstallable)

        for id in ["stable-diffusion-v1-5/stable-diffusion-inpainting", "black-forest-labs/FLUX.1-Fill-dev", "Sanster/PowerPaint-V1-stable-diffusion-inpainting"] {
            let j = Self.judge(Self.repo(id, files: ["model_index.json", "unet/diffusion_pytorch_model.safetensors"], tags: ["diffusers", "inpainting"], library: "diffusers"), .inpaint)
            #expect(!j.belongsElsewhere && !j.support.isInstallable, "\(id)")
            #expect(j.support.localizedReason(.zhHans)?.contains("GB") == true, "\(id) names its memory")
        }
        // Converted diffusion models (UNet + VAE as ONNX or Core ML) are still diffusion editors.
        let moebius = Self.judge(Self.repo("simonw/Moebius-ONNX", files: ["unet.onnx", "vae_decoder.onnx", "vae_encoder.onnx"], tags: ["inpainting"]), .inpaint)
        #expect(!moebius.support.isInstallable)
    }

    @Test("other roles: layout, voice detection, speakers")
    func otherRoles() {
        let layout = Self.judge(Self.repo("PaddlePaddle/PP-DocLayoutV3_safetensors", files: Self.mlxFiles, modelType: "pp_doclayout_v3", pipeline: "object-detection"), .layout)
        #expect(layout.support.isInstallable)
        let vad = Self.judge(Self.repo("ggml-org/whisper-vad", files: ["ggml-silero-v5.1.2.bin"], tags: ["vad"]), .voiceActivity)
        #expect(vad.runtime == .whisperCpp)
        let speakers = Self.judge(Self.repo("FluidInference/speaker-diarization-coreml", files: ["Segmentation.mlmodelc/model.mil", "Embedding.mlmodelc/model.mil"], tags: ["speaker-diarization"]), .speakers)
        #expect(speakers.runtime == .coreML && speakers.support.isInstallable)
        let gated = Self.judge(Self.repo("pyannote/speaker-diarization-3.1", files: ["config.yaml"], tags: ["speaker-diarization"], gated: true), .speakers)
        #expect(gated.support == .gated)
    }

    // MARK: Status, reasons, licenses

    @Test("unsupported formats say why; GPU-only packings are not offered")
    func reasons() {
        let gguf = Self.judge(Self.repo("someone/Unlimited-OCR-GGUF", files: ["model-q4_k_m.gguf"], pipeline: "image-text-to-text"), .fineOCR)
        #expect(!gguf.support.isInstallable && gguf.support.localizedReason(.zhHans)?.contains("GGUF") == true)
        let gptq = Self.judge(Self.repo("someone/dots.mocr-W4A16-GPTQ", files: Self.mlxFiles, modelType: "dots_ocr", pipeline: "image-text-to-text"), .fineOCR)
        #expect(!gptq.support.isInstallable)
        let unknownType = Self.judge(Self.repo("someone/Fancy-OCR", files: Self.mlxFiles, modelType: "fancy_vlm", pipeline: "image-text-to-text"), .fineOCR)
        #expect(!unknownType.support.isInstallable && unknownType.support.localizedReason(.zhHans)?.contains("fancy_vlm") == true)
        let parakeet = Self.judge(Self.repo("handy-computer/parakeet-ggml", files: ["ggml-parakeet-tdt-0.6b.bin"], pipeline: "automatic-speech-recognition"), .transcribe)
        #expect(!parakeet.support.isInstallable, "a Parakeet file packed as ggml is not a Whisper model")
    }

    @Test("restricted licenses are tagged and never recommended")
    func licenses() {
        #expect(ModelSupportJudge.licenseNotice("agpl-3.0") != nil)
        #expect(ModelSupportJudge.licenseNotice("cc-by-nc-4.0") != nil)
        #expect(ModelSupportJudge.licenseNotice("apache-2.0") == nil)
        let model = Self.repo("lab/Some-OCR", files: Self.mlxFiles, modelType: "qwen2_vl", pipeline: "image-text-to-text", license: "cc-by-nc-4.0")
        let judgement = Self.judge(model, .fineOCR)
        let entry = DiscoveredEntryBuilder.entries(for: model, role: .fineOCR, judgement: judgement).first
        #expect(entry?.support == .licenseRestricted)
        #expect(entry?.licenseNotice != nil)
        #expect(entry?.isRecommendedDefault == false)
    }

    @Test("results from another task are left out")
    func otherTasks() {
        let upscaler = Self.judge(Self.repo("someone/real-esrgan-onnx", files: ["model.onnx"], pipeline: "image-to-image"), .inpaint)
        #expect(upscaler.belongsElsewhere)
        let tts = Self.judge(Self.repo("someone/whisper-voice-tts", files: Self.mlxFiles, pipeline: "text-to-speech"), .transcribe)
        #expect(tts.belongsElsewhere)
    }

    // MARK: Families

    @Test("quantizations and re-uploads share one family; sizes do not")
    func families() {
        let key = { (id: String, role: ModelRole) in ModelFamily.key(for: id, role: role) }
        #expect(key("Qwen/Qwen3-4B-Instruct-2507", .translateLocal) == key("mlx-community/Qwen3-4B-Instruct-2507-4bit", .translateLocal))
        #expect(key("baidu/Unlimited-OCR", .fineOCR) == key("mlx-community/Unlimited-OCR-8bit", .fineOCR))
        #expect(key("mlx-community/Qwen3-4B-4bit", .translateLocal) != key("mlx-community/Qwen3-8B-4bit", .translateLocal))
        #expect(key("ggml-small-q5_0.bin", .transcribe) == key("ggml-small.bin", .transcribe))
        #expect(key("ggml-small.bin", .transcribe) != key("ggml-medium.bin", .transcribe))
        // The curated file's patterns join re-uploads with other names, only within their role.
        let lama1 = ModelEntry.discovered("anyisalin/big-lama-onnx", role: .inpaint)
        let lama2 = ModelEntry.discovered("someone/removeit-lama-coreml", role: .inpaint)
        let manga = ModelEntry.discovered("mayocream/lama-manga-onnx", role: .inpaint)
        let llama = ModelEntry.discovered("mlx-community/Llama-3.2-1B-Instruct-4bit", role: .translateLocal)
        #expect(lama1.familyKey() == lama2.familyKey())
        #expect(manga.familyKey() != lama1.familyKey())
        #expect(llama.familyKey() != "lama")
    }

    @Test("families keep usable variants first")
    func groupOrder() {
        var gguf = ModelEntry.discovered("someone/Unlimited-OCR-GGUF", role: .fineOCR)
        gguf.support = .unsupported(zh: "GGUF", en: "GGUF")
        let mlx = ModelEntry.discovered("mlx-community/Unlimited-OCR-4bit", role: .fineOCR)
        let groups = ModelFamilyGroup.group([gguf, mlx]) { _, _ in false }
        #expect(groups.count == 1)
        #expect(groups[0].representative.id == mlx.id)
        #expect(groups[0].isUsable)
    }

    // MARK: Filtering a whole role

    @Test("a role keeps low-download usable families but drops unknown unsupported ones")
    func roleFiltering() {
        let models = [
            Self.repo("big/Popular-OCR", files: Self.mlxFiles, modelType: "qwen2_vl", pipeline: "image-text-to-text", downloads: 900_000),
            Self.repo("small/Rare-OCR", files: Self.mlxFiles, modelType: "qwen2_vl", pipeline: "image-text-to-text", downloads: 40),
            Self.repo("nobody/Odd-OCR-GGUF", files: ["x.gguf"], pipeline: "image-text-to-text", downloads: 3),
        ]
        let entries = ModelCatalogDiscoveryService.entries(
            for: .fineOCR, models: models, rules: CuratedModelCatalog.document.discovery.rules(for: .fineOCR), architectures: Self.architectures
        )
        let ids = Set(entries.map(\.id))
        #expect(ids.contains("big/Popular-OCR"))
        #expect(ids.contains("small/Rare-OCR"))
        #expect(!ids.contains("nobody/Odd-OCR-GGUF"))
    }

    // MARK: Curated file and links

    @Test("the bundled curated file is valid and covers every role")
    func curatedFile() {
        let doc = CuratedModelCatalog.document
        #expect(doc.validationErrors().isEmpty, "\(doc.validationErrors())")
        for role in ModelRole.allCases where role.defaultRuntime != .system && !role.isComingSoon {
            #expect(doc.discovery.rules(for: role) != nil, "\(role.rawValue) has discovery rules")
        }
        #expect(doc.models.contains { $0.id == "andraniksargsyan/migan" })
    }

    @Test("a broken curated file is refused")
    func curatedValidation() throws {
        var doc = CuratedModelCatalog.document
        doc.models[0].role = "nonsense"
        #expect(!doc.validationErrors().isEmpty)
        doc = CuratedModelCatalog.document
        doc.discovery.familyPatterns = [.init(pattern: "([", family: "x", roles: nil)]
        #expect(!doc.validationErrors().isEmpty)
    }

    @Test("a pinned model keeps its commit, file hashes and extra files, and bad ones are refused")
    func pinnedFiles() throws {
        let doc = CuratedModelCatalog.document
        let koharu = try #require(doc.models.first { $0.id == "erdeneetemp/koharu-layout-highres-onnx" })
        let entry = try #require(koharu.entry)
        #expect(entry.role == .textRegions)
        #expect(entry.pinnedRevision?.count == 40)
        #expect(entry.fileHashes["model.onnx"]?.count == 64)
        #expect(entry.extraFiles.first?.file == "config.json")
        #expect(CuratedModelRecord(entry).extraFiles == koharu.extraFiles)
        var bad = doc
        let idx = try #require(bad.models.firstIndex { $0.id == koharu.id })
        bad.models[idx].revision = "main"
        #expect(!bad.validationErrors().isEmpty)
        bad = doc
        bad.models[idx].sha256 = ["model.onnx": "abc"]
        #expect(!bad.validationErrors().isEmpty)
        bad = doc
        bad.models[idx].extraFiles = [ModelExtraFile(repo: "a/b", revision: String(repeating: "0", count: 40), file: "../x", sha256: String(repeating: "0", count: 64))]
        #expect(!bad.validationErrors().isEmpty)
    }

    @Test("repository names and links")
    func repoIDs() {
        #expect(ModelCatalogDiscoveryService.repoID(from: "baidu/Unlimited-OCR") == "baidu/Unlimited-OCR")
        #expect(ModelCatalogDiscoveryService.repoID(from: "https://huggingface.co/tencent/HunyuanOCR/tree/main") == "tencent/HunyuanOCR")
        #expect(ModelCatalogDiscoveryService.repoID(from: "hf-mirror.com/lightonai/LightOnOCR-2-1B") == "lightonai/LightOnOCR-2-1B")
        #expect(ModelCatalogDiscoveryService.repoID(from: "https://example.com/a/b") == nil)
        #expect(ModelCatalogDiscoveryService.repoID(from: "not a repo") == nil)
    }

    @Test("a model folder on this Mac is recognised")
    func localFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("disc-\(UUID().uuidString)/My-OCR", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        try #"{"model_type": "qwen2_vl"}"#.write(to: dir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data([0]).write(to: dir.appendingPathComponent("model.safetensors"))
        let candidate = ModelCatalogDiscoveryService.resolveLocal(dir, architectures: Self.architectures, lang: .zhHans)
        #expect(candidate.localURL == dir)
        #expect(candidate.entry != nil && candidate.support.isInstallable)
        #expect(LocalModelFetcher.localID(for: dir) == "local/My-OCR")
    }
}

private extension ModelEntry {
    static func discovered(_ id: String, role: ModelRole) -> ModelEntry {
        ModelCatalog.inferEntry(fromRepoID: id, role: role, isLiveDiscovered: true)
    }
}
