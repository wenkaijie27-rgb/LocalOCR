import Foundation
import LocalOCRCore
import Testing

@Suite("LocalModelScanner Tests")
struct LocalModelScannerTests {
    @Test("Discovers HF hub cache snapshots and custom local model folders")
    func scansHubAndCustomModels() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_models_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let fm = FileManager.default

        let hubVlmSnap = tempRoot
            .appendingPathComponent("models/hub/models--mlx-community--DeepSeek-OCR-2-bf16/snapshots/abc123", isDirectory: true)
        try fm.createDirectory(at: hubVlmSnap, withIntermediateDirectories: true)
        try #"{"architectures":["DeepSeekOCRForCausalLM"],"model_type":"deepseek_ocr"}"#
            .write(to: hubVlmSnap.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data(count: 2048).write(to: hubVlmSnap.appendingPathComponent("model.safetensors"))

        let hubLayoutSnap = tempRoot
            .appendingPathComponent("models/hub/models--HashNuke--pp-doclayout-v3-mlx/snapshots/def456", isDirectory: true)
        try fm.createDirectory(at: hubLayoutSnap, withIntermediateDirectories: true)
        try #"{"architectures":["PPDocLayoutV3ForObjectDetection"],"model_type":"pp_doclayout_v3"}"#
            .write(to: hubLayoutSnap.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data(count: 1024).write(to: hubLayoutSnap.appendingPathComponent("model.safetensors"))

        let customVlm = tempRoot.appendingPathComponent("models/custom/My-GLM-OCR-4bit", isDirectory: true)
        try fm.createDirectory(at: customVlm, withIntermediateDirectories: true)
        try #"{"architectures":["GlmOcrForConditionalGeneration"],"model_type":"glm_ocr"}"#
            .write(to: customVlm.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data(count: 4096).write(to: customVlm.appendingPathComponent("model.safetensors"))

        let incomplete = tempRoot.appendingPathComponent("models/custom/IncompleteFolder", isDirectory: true)
        try fm.createDirectory(at: incomplete, withIntermediateDirectories: true)
        try #"{}"#.write(to: incomplete.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let discovered = LocalModelScanner.scan(ocrBasePath: tempRoot.path)

        let fine = discovered.models(for: .fineOCR)
        #expect(fine.count == 2)
        #expect(fine.contains { $0.id == "mlx-community/DeepSeek-OCR-2-bf16" && $0.location == .hfCache && $0.runtime == .mlx })
        #expect(fine.contains { $0.displayName == "My-GLM-OCR-4bit" && $0.location == .localFolder && URL(fileURLWithPath: $0.id).standardizedFileURL.path == customVlm.standardizedFileURL.path })

        let layout = discovered.models(for: .layout)
        #expect(layout.count == 1)
        #expect(layout.first?.id == "HashNuke/pp-doclayout-v3-mlx")
    }
}
