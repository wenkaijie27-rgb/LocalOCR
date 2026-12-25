import Foundation

/// Voice activity detection for whisper.cpp (`--vad --vad-model <model>`).
///
/// Only speech segments are sent to Whisper: faster on videos/meetings with silence or music, and far
/// fewer hallucinated subtitles on silent stretches. The model is the one selected for the
/// `speechToText.voiceActivity` role (visible, switchable and deletable on the model page); it is used only
/// when the installed whisper-cli advertises `--vad` (whisper.cpp ≥ 1.7.6).
public enum WhisperVADSupport {
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var helpFlags: [String: String] = [:]
        private var failedFetches: Set<String> = []

        func helpText(_ key: String) -> String? {
            lock.lock(); defer { lock.unlock() }
            return helpFlags[key]
        }

        func setHelpText(_ key: String, _ value: String) {
            lock.lock(); defer { lock.unlock() }
            helpFlags[key] = value
        }

        func fetchFailed(_ id: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return failedFetches.contains(id)
        }

        func markFetchFailed(_ id: String) {
            lock.lock(); defer { lock.unlock() }
            failedFetches.insert(id)
        }
    }

    private static let cache = Cache()

    private static func cachedHelpText(whisperBin: String) -> String {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: whisperBin)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let key = "\(whisperBin)#\(mtime)"
        if let hit = cache.helpText(key) { return hit }
        let helpText = runHelp(whisperBin: whisperBin)
        cache.setHelpText(key, helpText)
        return helpText
    }

    /// Whether this whisper-cli build understands `--vad` (cached per binary path + mtime).
    public static func cliSupportsVAD(whisperBin: String) -> Bool {
        let helpText = cachedHelpText(whisperBin: whisperBin)
        return helpText.contains("--vad") && helpText.contains("--vad-model")
    }

    /// Extra whisper-cli arguments for the given voice activity model, or `[]` (role off, or CLI too old).
    public static func arguments(whisperBin: String, vadModel: URL?, threshold: Double = 0.50) -> [String] {
        guard let vadModel, cliSupportsVAD(whisperBin: whisperBin) else { return [] }
        var args = ["--vad", "--vad-model", vadModel.path]
        let clamped = min(0.90, max(0.10, threshold))
        if abs(clamped - 0.50) >= 0.005 {
            let helpText = cachedHelpText(whisperBin: whisperBin)
            let formatted = String(format: "%.2f", clamped)
            if helpText.contains("--vad-threshold") {
                args += ["--vad-threshold", formatted]
            } else if helpText.contains("--vad-thold") {
                args += ["--vad-thold", formatted]
            }
        }
        return args
    }

    /// The selected voice activity model, fetched once if it is a catalog model that is not on disk yet
    /// (it is under 1 MB; earlier versions downloaded it silently, so existing users keep the benefit).
    /// Goes through the same staging and check as any install; a failure leaves the role off for this run.
    @MainActor
    public static func resolvedModel(settings: AppSettings) async -> URL? {
        if let path = ModelResolver.loadablePath(.voiceActivity, settings: settings) {
            return path
        }
        let id = settings.selectedVADModel
        guard !id.isEmpty, !cache.fetchFailed(id),
              let entry = ModelCatalog.entry(id: id), entry.role == .voiceActivity,
              ModelLocator.locate(id: id, role: .voiceActivity, settings: settings) == nil else { return nil }
        let outcome = await ModelInstallPipeline.run(
            entry,
            paths: ModelInstallPaths(settings: settings),
            fetcher: HuggingFaceModelFetcher(),
            useMirror: settings.useHFMirror,
            smokeTest: { WhisperCppRuntimeAdapter().validate($0) },
            progress: { _, _ in }
        )
        guard case .installed(_, let path, _) = outcome else {
            cache.markFetchFailed(id)
            return nil
        }
        return path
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
