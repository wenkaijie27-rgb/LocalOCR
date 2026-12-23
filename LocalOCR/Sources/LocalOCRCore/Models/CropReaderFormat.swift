import Foundation

/// Crop-reader formats the app can run (crop_reader.py reads them). A format is known by its files, so another
/// reader exported the same way replaces the installed one without code changes.
public enum CropReaderFormat: String, CaseIterable, Sendable {
    /// Two ONNX graphs (first step with the image, then one step at a time), a tokenizer and a position table.
    case hayai

    /// The files a download of this format needs, as allow patterns.
    public var allowPatterns: [String] {
        switch self {
        case .hayai: ["hayai_prefill*.onnx", "hayai_decode*.onnx", "tokenizer.json", "pos_embedding.npy", "LICENSE", "README.md"]
        }
    }

    /// The format of a model given its file names (top level of the folder or repository), or nil.
    public static func detect(fileNames: [String]) -> CropReaderFormat? {
        let low = fileNames.map { ($0 as NSString).lastPathComponent.lowercased() }
        let prefill = low.contains { $0.hasPrefix("hayai_prefill") && $0.hasSuffix(".onnx") }
        let decode = low.contains { $0.hasPrefix("hayai_decode") && $0.hasSuffix(".onnx") }
        if prefill && decode && low.contains("tokenizer.json") && low.contains("pos_embedding.npy") { return .hayai }
        return nil
    }
}
