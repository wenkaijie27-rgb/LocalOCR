import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Subtitle & Settings Tests")
struct SubtitleAndSettingsTests {
    @Test("Parses whisper-cli stderr progress lines cleanly")
    func parsesWhisperProgressLines() {
        #expect(WhisperProgressParser.parsePercent(from: "whisper_print_progress_callback: progress =   0%") == 0)
        #expect(WhisperProgressParser.parsePercent(from: "whisper_print_progress_callback: progress =  42%") == 42)
        #expect(WhisperProgressParser.parsePercent(from: "whisper_print_progress_callback: progress = 100%") == 100)
        #expect(WhisperProgressParser.parsePercent(from: "whisper_init_from_file_with_params_no_state: loading model") == nil)
    }

    @MainActor
    @Test("Collects supported video and audio files recursively while ignoring docs and images")
    func collectsSupportedMediaRecursively() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_sub_test_\(UUID().uuidString)", isDirectory: true)
        let subDir = tmpRoot.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let vid1 = tmpRoot.appendingPathComponent("b_clip.MOV")
        let vid2 = subDir.appendingPathComponent("a_intro.mp4")
        let aud1 = subDir.appendingPathComponent("c_voice.mp3")
        let pdfFile = tmpRoot.appendingPathComponent("doc.pdf")
        let pngFile = tmpRoot.appendingPathComponent("shot.png")
        let txtFile = tmpRoot.appendingPathComponent("notes.txt")

        for f in [vid1, vid2, aud1, pdfFile, pngFile, txtFile] {
            FileManager.default.createFile(atPath: f.path, contents: Data([0x01]))
        }

        let collected = SubtitleManager.collectSupportedMedia(from: [tmpRoot, vid1])
        let names = collected.map(\.lastPathComponent)
        #expect(names.count == 3)
        #expect(names.contains("b_clip.MOV"))
        #expect(names.contains("a_intro.mp4"))
        #expect(names.contains("c_voice.mp3"))
    }

    @Test("Scans speech models: transcription with its encoder, voice activity, and a kept previous version")
    func scansSpeechModels() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_speech_\(UUID().uuidString)", isDirectory: true)
        let models = root.appendingPathComponent("models", isDirectory: true)
        let previous = models.appendingPathComponent("previous", isDirectory: true)
        try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ggml = Data("lmgg".utf8) + Data(count: 2 * 1024 * 1024)
        try ggml.write(to: models.appendingPathComponent("ggml-large-v3-turbo-q5_0.bin"))
        try FileManager.default.createDirectory(at: models.appendingPathComponent("ggml-large-v3-turbo-encoder.mlmodelc"), withIntermediateDirectories: true)
        try ggml.write(to: models.appendingPathComponent("ggml-silero-v6.2.0.bin"))
        try ggml.write(to: previous.appendingPathComponent("ggml-large-v3-turbo-q5_0@1a2b3c4.bin"))

        let found = LocalModelScanner.scanSpeechModels(transcribeBasePath: root.path)
        let turbo = found.first { $0.id == "ggml-large-v3-turbo-q5_0.bin" }
        #expect(turbo?.role == .transcribe)
        #expect(turbo?.hasAccelerator == true)
        #expect((turbo?.sizeMB ?? 0) >= 2)
        #expect(found.first { $0.id == "ggml-silero-v6.2.0.bin" }?.role == .voiceActivity)
        let kept = found.first { $0.location == .previousVersion }
        #expect(kept?.role == .transcribe)
        #expect(kept?.id.hasPrefix("/") == true)
    }

    @MainActor
    @Test("Default subtitle settings match unattended workflow")
    func defaultSubtitleSettings() {
        let suiteName = "localocr.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.subtitleAutoStartOnDrop == true)
        #expect(settings.subtitleLanguage == .zh)
        #expect(settings.subtitleFormats == [.srt])
        #expect(settings.subtitleUseCustomOutputDir == false)
        #expect(settings.subtitleModel == AppSettings.unchosenTranscribeModel(transcribeBasePath: settings.transcribeBasePath))
        #expect(settings.subtitleTranslateMode == .none)
    }

    @MainActor
    @Test("SubtitleExportFormat.ass uses post-processing and collectSupportedInputs includes standalone subtitles")
    func subtitleFormatASSAndStandaloneSubtitleCollection() throws {
        #expect(SubtitleExportFormat.allCases.contains(.ass))
        #expect(SubtitleExportFormat.ass.cliFlag == nil)
        #expect(SubtitleExportFormat.srt.cliFlag == "-osrt")

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_sub_inputs_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let mp4 = tmpRoot.appendingPathComponent("clip.mp4")
        let srt = tmpRoot.appendingPathComponent("ep1.srt")
        let ass = tmpRoot.appendingPathComponent("ep2.ass")
        let vtt = tmpRoot.appendingPathComponent("ep3.vtt")
        let txt = tmpRoot.appendingPathComponent("ignore.txt")
        for u in [mp4, srt, ass, vtt, txt] {
            FileManager.default.createFile(atPath: u.path, contents: Data([0x41]))
        }

        let mediaOnly = SubtitleManager.collectSupportedMedia(from: [tmpRoot])
        let allInputs = SubtitleManager.collectSupportedInputs(from: [tmpRoot])
        #expect(mediaOnly.map(\.lastPathComponent) == ["clip.mp4"])
        #expect(Set(allInputs.map(\.lastPathComponent)) == Set(["clip.mp4", "ep1.srt", "ep2.ass", "ep3.vtt"]))
    }

    @Test("EnvironmentSetupManager diagnoses network errors cleanly and suggests China mirror auto-repair")
    func setupErrorDiagnostics() {
        let netDiag = EnvironmentSetupManager.diagnoseSetupError("curl: (28) Connection timed out after 10000 ms", usedChinaMirror: false)
        #expect(netDiag.canAutoRepair == true)
        #expect(netDiag.suggestChinaMirror == true)

        let archDiag = EnvironmentSetupManager.diagnoseSetupError("Building for x86_64 on macOS is not supported", usedChinaMirror: false)
        #expect(archDiag.canAutoRepair == false)
    }

    @Test("LocalModelScanner.findWhisperCLI locates executable in custom transcribe dir")
    func findWhisperCLICustomDir() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_whisper_find_\(UUID().uuidString)", isDirectory: true)
        let binDir = tmpRoot.appendingPathComponent("whisper.cpp/build/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let fakeCLI = binDir.appendingPathComponent("whisper-cli")
        try "#!/bin/sh\necho ok\n".write(to: fakeCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)

        let found = LocalModelScanner.findWhisperCLI(transcribeBasePath: tmpRoot.path)
        #expect(found == fakeCLI.path)
    }
}
