import Foundation

extension AppSettings {
    /// The transcription model for someone who never picked one: the default MLX model when it is installed in the
    /// speech model folder, else the whisper.cpp model (which the subtitle tools install), so nothing points at a
    /// model that is not on disk.
    nonisolated public static func unchosenTranscribeModel(transcribeBasePath: String) -> String {
        let folder = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(SpeechModelKind.folderName(for: defaultTranscribeModel), isDirectory: true)
        return SpeechModelKind.isMLXFolder(folder) ? defaultTranscribeModel : defaultWhisperModel
    }
}
