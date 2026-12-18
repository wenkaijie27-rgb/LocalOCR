import Foundation

/// Silero VAD support for whisper.cpp (`--vad -vm <model>`).
///
/// Only speech segments are sent to Whisper: faster on videos/meetings with silence or music, and
/// far fewer hallucinated subtitles on silent stretches. Enabled only when the installed whisper-cli
/// advertises `--vad` (whisper.cpp ≥ 1.7.6). The ~1 MB VAD model is fetched once from the official
/// ggml-org repo next to the Whisper models; any failure silently falls back to the old behaviour.
public enum WhisperVADSupport {
    public static let modelFileName = "ggml-silero-v6.2.0.bin"
    public static let downloadURL = URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin")!

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var support: [String: Bool] = [:]
        private var failedDownloads: Set<String> = []

        func supported(_ key: String) -> Bool? {
            lock.lock(); defer { lock.unlock() }
            return support[key]
        }

        func setSupported(_ key: String, _ value: Bool) {
            lock.lock(); defer { lock.unlock() }
            support[key] = value
        }

        func downloadFailed(_ path: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return failedDownloads.contains(path)
        }

        func markDownloadFailed(_ path: String) {
            lock.lock(); defer { lock.unlock() }
            failedDownloads.insert(path)
        }
    }

    private static let cache = Cache()

    /// Returns any `ggml-silero-*.bin` already present in `modelsDir` (newest name first).
    public static func existingModel(in modelsDir: URL) -> URL? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: modelsDir.path) else { return nil }
        let hits = names
            .filter { $0.hasPrefix("ggml-silero-") && $0.hasSuffix(".bin") }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        for name in hits {
            let url = modelsDir.appendingPathComponent(name)
            if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? NSNumber, size.intValue > 100_000 {
                return url
            }
        }
        return nil
    }

    /// Whether this whisper-cli build understands `--vad` (cached per binary path + mtime).
    public static func cliSupportsVAD(whisperBin: String) -> Bool {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: whisperBin)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let key = "\(whisperBin)#\(mtime)"
        if let hit = cache.supported(key) { return hit }
        let helpText = runHelp(whisperBin: whisperBin)
        let ok = helpText.contains("--vad") && helpText.contains("--vad-model")
        cache.setSupported(key, ok)
        return ok
    }

    /// Extra whisper-cli arguments enabling VAD, or `[]` when unsupported / unavailable.
    public static func arguments(whisperBin: String, whisperModelPath: String, allowDownload: Bool = true) async -> [String] {
        guard cliSupportsVAD(whisperBin: whisperBin) else { return [] }
        let modelsDir = URL(fileURLWithPath: whisperModelPath).deletingLastPathComponent()
        if let existing = existingModel(in: modelsDir) {
            return ["--vad", "--vad-model", existing.path]
        }
        guard allowDownload else { return [] }
        let target = modelsDir.appendingPathComponent(modelFileName)
        if cache.downloadFailed(target.path) { return [] }
        do {
            try await download(to: target)
            return ["--vad", "--vad-model", target.path]
        } catch {
            cache.markDownloadFailed(target.path)
            return []
        }
    }

    private static func download(to target: URL) async throws {
        var request = URLRequest(url: downloadURL)
        request.timeoutInterval = 30
        let (tmpURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tmpURL)
            throw URLError(.badServerResponse)
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: tmpURL.path)[.size]) as? NSNumber)?.intValue ?? 0
        guard size > 100_000 else {
            try? FileManager.default.removeItem(at: tmpURL)
            throw URLError(.cannotDecodeContentData)
        }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.removeItem(at: tmpURL)
            return
        }
        try FileManager.default.moveItem(at: tmpURL, to: target)
    }

    private static func runHelp(whisperBin: String) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: whisperBin)
        proc.arguments = ["--help"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
