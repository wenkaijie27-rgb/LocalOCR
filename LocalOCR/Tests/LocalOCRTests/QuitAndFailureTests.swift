import AppKit
import AVFoundation
import Foundation
import Testing
@testable import LocalOCRCore

@MainActor
private func makeSettings() -> (AppSettings, () -> Void) {
    let name = "localocr-gap-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    return (AppSettings(defaults: defaults), { defaults.removePersistentDomain(forName: name) })
}

@Suite("Quit and update guard")
@MainActor
struct QuitGuardTests {
    @Test("Nothing running: no question")
    func noQuestion() {
        #expect(QuitPrompt.make(blockers: [], reason: .quit, lang: .zhHans) == nil)
        var asked = false
        let guardian = QuitGuard(blockers: { [] }, language: { .zhHans }, finishRecording: { nil }, ask: { _ in asked = true; return .cancel })
        #expect(guardian.begin(.quit) { _ in } == .proceed)
        #expect(!asked)
    }

    @Test("The prompt names what is lost, and offers to stop and save")
    func wording() throws {
        let all: [QuitBlocker] = [.recording(elapsed: "00:12:03"), .task("批量识别"), .unsavedEdits(fileName: "会议.srt")]
        let quit = try #require(QuitPrompt.make(blockers: all, reason: .quit, lang: .zhHans))
        #expect(quit.message.contains("00:12:03") && quit.message.contains("批量识别") && quit.message.contains("会议.srt"))
        #expect(quit.buttons.map(\.choice) == [.saveAndContinue, .cancel, .discardEditsAndContinue])
        #expect(quit.buttons[0].title == "停止并保存后退出")
        let update = try #require(QuitPrompt.make(blockers: [.task("Batch OCR")], reason: .update, lang: .en))
        #expect(update.buttons.map(\.title) == ["Stop & Update", "Cancel"])
    }

    @Test("Cancel keeps the recording and the edits untouched")
    func cancel() {
        var touched = false
        let guardian = QuitGuard(
            blockers: { [.recording(elapsed: "1"), .unsavedEdits(fileName: "a")] }, language: { .zhHans },
            finishRecording: { touched = true; return nil }, saveEdits: { touched = true }, ask: { _ in .cancel }
        )
        #expect(guardian.begin(.update) { _ in } == .cancelled)
        #expect(!touched)
    }

    @Test("A recording is written first; the app only goes on when that worked", arguments: [nil, "disk full"])
    func recording(failure: String?) async {
        var reported: String?
        let guardian = QuitGuard(
            blockers: { [.recording(elapsed: "1")] }, language: { .zhHans },
            finishRecording: { try? await Task.sleep(for: .milliseconds(20)); return failure },
            ask: { _ in .saveAndContinue }, reportFailure: { reported = $0 }
        )
        let ok = await withCheckedContinuation { done in
            #expect(guardian.begin(.quit) { done.resume(returning: $0) } == .saving)
        }
        #expect(ok == (failure == nil))
        #expect(reported == failure)
    }

    @Test("Edits that cannot be saved stop the quit; Don't Save skips saving")
    func edits() {
        struct Failed: Error {}
        var choice = QuitChoice.saveAndContinue
        var reports = 0
        let guardian = QuitGuard(
            blockers: { [.unsavedEdits(fileName: "a.srt")] }, language: { .zhHans }, finishRecording: { nil },
            saveEdits: { throw Failed() }, ask: { _ in choice }, reportFailure: { _ in reports += 1 }
        )
        #expect(guardian.begin(.quit) { _ in } == .cancelled)
        #expect(reports == 1)
        choice = .discardEditsAndContinue
        #expect(guardian.begin(.quit) { _ in } == .proceed)
        #expect(reports == 1)
    }

    @Test("A confirmed update restart does not ask a second time")
    func confirmedOnce() {
        let guardian = QuitGuard(blockers: { [.task("x")] }, language: { .zhHans }, finishRecording: { nil }, ask: { _ in .cancel })
        guardian.markConfirmed()
        #expect(guardian.begin(.quit) { _ in } == .proceed)
    }

    @Test("A line still being typed counts as unsaved")
    func draftIsDirty() {
        let session = SubtitleProofreadSession()
        session.commitDelay = .seconds(60)
        session.open(SubtitleEditDocument(cues: [SubtitleCue(index: "1", timing: "00:00:00,000 --> 00:00:01,000", text: "你好")], fileURL: URL(fileURLWithPath: "/tmp/none.srt")))
        #expect(!session.isDirty)
        session.drafts[0] = "你好吗"
        session.draftChanged(0)
        #expect(session.isDirty)
    }
}

private final class FakeTranslator: ScreenshotTranslating, @unchecked Sendable {
    struct Failed: LocalizedError { var errorDescription: String? { "断网了" } }
    private let lock = NSLock()
    private var steps: [(delay: Duration, result: Result<String, Failed>)]
    init(_ steps: [(Duration, Result<String, Failed>)]) { self.steps = steps.map { ($0.0, $0.1) } }

    func translate(text: String, targetLang: TranslationLanguage, engine: TranslationEngine, mlxManager: MLXServerManager?, options: TranslationRequestOptions) async throws -> TranslationResult {
        let step = lock.withLock { steps.removeFirst() }
        // Ignores cancellation on purpose: a late answer must not win either.
        await Task.detached { try? await Task.sleep(for: step.delay) }.value
        return TranslationResult(translatedText: try step.result.get(), engineLabel: "Fake", targetLang: targetLang, elapsedMs: 1)
    }
}

@Suite("Translation errors are not translations")
@MainActor
struct TranslationFailureTests {
    private func make(_ translator: FakeTranslator) -> (OCRCoordinator, UUID, NSPasteboard, () -> Void) {
        let (settings, cleanup) = makeSettings()
        let board = NSPasteboard(name: .init("localocr-test-\(UUID().uuidString)"))
        let coordinator = OCRCoordinator(
            settings: settings, mlxManager: MLXServerManager(settings: settings),
            translationService: translator, clipboard: ClipboardService(pasteboard: board)
        )
        let item = OCRHistoryItem(sourceImagePath: "/nonexistent", visionText: "hello", engineLabel: "Vision", routingReasons: [], elapsedMs: 1)
        coordinator.insertHistoryItem(item)
        return (coordinator, item.id, board, { cleanup(); board.releaseGlobally() })
    }

    private func settle(_ coordinator: OCRCoordinator) async {
        for _ in 0..<200 where coordinator.latestItem?.isTranslating == true { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("A failed re-translation drops the old text, keeps the error apart, and cannot be copied")
    func failure() async {
        let (coordinator, id, board, cleanup) = make(FakeTranslator([(.zero, .success("你好")), (.zero, .failure(.init()))]))
        defer { cleanup() }
        coordinator.translateHistoryItem(id: id)
        await settle(coordinator)
        #expect(coordinator.latestItem?.translatedText == "你好")

        var said: [TranslationAnnouncement] = []
        coordinator.onTranslationAnnounced = { said.append($1) }
        coordinator.translateHistoryItem(id: id, overwriteClipboardIfConfigured: true, origin: .automatic)
        await settle(coordinator)
        #expect(coordinator.latestItem?.translatedText == nil)
        #expect(coordinator.latestItem?.translationError == "断网了")
        #expect(said == [.failed(message: "断网了")])
        let before = board.changeCount
        coordinator.copyTranslation(itemID: id)
        #expect(board.changeCount == before)
    }

    @Test("A late answer of an older run does not replace the newer one, and the HUD is told")
    func lateAnswer() async {
        let (coordinator, id, _, cleanup) = make(FakeTranslator([(.milliseconds(150), .success("旧")), (.zero, .success("新"))]))
        defer { cleanup() }
        var said: [TranslationAnnouncement] = []
        coordinator.onTranslationAnnounced = { said.append($1) }
        coordinator.translateHistoryItem(id: id, origin: .hud)
        try? await Task.sleep(for: .milliseconds(30))
        coordinator.translateHistoryItem(id: id)
        await settle(coordinator)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(coordinator.latestItem?.translatedText == "新")
        #expect(coordinator.latestItem?.isTranslating == false)
        #expect(said == [.translating, .superseded])
    }

    @Test("The HUD offers retry on failure, copy when nothing was copied, and stays long enough")
    func notices() {
        func notice(_ said: TranslationAnnouncement, _ lang: AppLanguage = .zhHans) -> HUDNotice? {
            HUDNotice.translation(said, lang: lang, retry: {}, copy: {})
        }
        let failed = notice(.failed(message: "x"))
        #expect(failed?.actions.map(\.title) == ["重试"])
        #expect((failed?.dwell ?? .zero) >= .seconds(8))
        let copied = notice(.done(text: "a", engineLabel: "G", copied: true))
        #expect(copied?.actions.isEmpty == true)
        let uncopied = notice(.done(text: "a", engineLabel: "G", copied: false), .en)
        #expect(uncopied?.actions.map(\.title) == ["Copy Translation"])
        #expect(HUDTiming.dwell(.seconds(2), actionCount: 0, failed: true) == .seconds(2))
    }

    @Test("A file that cannot be read can be retried; a dropped file does not offer another screenshot")
    func retrySource() async throws {
        let (coordinator, _, _, cleanup) = make(FakeTranslator([]))
        defer { cleanup() }
        coordinator.settings.playSound = false
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("localocr-broken-\(UUID().uuidString).png")
        try Data("not an image".utf8).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        coordinator.processDroppedFile(broken)
        for _ in 0..<300 {
            if case .error = coordinator.status { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard case .error = coordinator.status else { Issue.record("expected an error, got \(coordinator.status)"); return }
        #expect(coordinator.canRetryLast)
        #expect(!coordinator.lastInputWasCapture)
    }
}

@Suite("Meeting recording endings")
@MainActor
struct MeetingEndingTests {
    private func tempURL() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("localocr-rec-\(UUID().uuidString).m4a") }

    /// Two seconds of a quiet tone, written the way a recording is stored.
    private func writeAudio(to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2])
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 96_000)!
        buffer.frameLength = 96_000
        for channel in 0..<2 { for i in 0..<96_000 { buffer.floatChannelData![channel][i] = 0.1 * sin(Float(i) * 0.05) } }
        try file.write(from: buffer)
    }

    @Test("Only a file that opens and has a length counts as saved")
    func playable() async throws {
        let good = tempURL(), junk = tempURL(), empty = tempURL()
        defer { for u in [good, junk, empty] { try? FileManager.default.removeItem(at: u) } }
        try writeAudio(to: good)
        try Data(repeating: 7, count: 4096).write(to: junk)
        try Data().write(to: empty)
        #expect(await MeetingRecordingFile.isPlayable(good))
        #expect(await !MeetingRecordingFile.isPlayable(junk))
        #expect(await !MeetingRecordingFile.isPlayable(empty))
        #expect(await !MeetingRecordingFile.isPlayable(tempURL()))
    }

    @Test("Interrupted: what was recorded is kept, the user is told, and subtitles still start")
    func interrupted() async throws {
        let (settings, cleanup) = makeSettings()
        defer { cleanup() }
        settings.playSound = false
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try writeAudio(to: url)
        let recorder = MeetingRecorderService()
        var saved: [URL] = [], notices: [String] = []
        recorder.onRecordingSaved = { saved.append($0) }
        recorder.onAttentionNeeded = { _, detail in notices.append(detail) }
        recorder.simulateRecordingForTesting(to: url)
        await recorder.finishRecording(settings: settings, ending: .interrupted("显示器断开"))
        #expect(recorder.state == .idle)
        #expect(saved == [url])
        #expect(notices.count == 1 && notices[0].contains("显示器断开") && notices[0].contains(url.lastPathComponent))
    }

    @Test("No playable file: an error, never 已保存, and no subtitle job")
    func notWritten() async {
        let (settings, cleanup) = makeSettings()
        defer { cleanup() }
        settings.playSound = false
        let recorder = MeetingRecorderService()
        var saved = 0, notices = 0
        recorder.onRecordingSaved = { _ in saved += 1 }
        recorder.onAttentionNeeded = { _, _ in notices += 1 }
        recorder.simulateRecordingForTesting(to: tempURL())
        let failure = await recorder.stopForQuit(settings: settings)
        #expect(failure != nil)
        #expect(recorder.statusMessage == nil)
        if case .error = recorder.state {} else { Issue.record("expected .error, got \(recorder.state)") }
        #expect(saved == 0 && notices == 1)
    }
}

@Suite("Settings backup covers the newer settings")
@MainActor
struct BackupCompletenessTests {
    @Test("Word timing, second region model and access-code switch survive a round trip; the code does not leave")
    func roundTrip() throws {
        let (a, cleanA) = makeSettings(), (b, cleanB) = makeSettings()
        defer { cleanA(); cleanB() }
        a.selectedWordTimesModel = ""
        a.secondTextRegionsModel = "some/second-model"
        a.lanRequireAccessCode = false
        let data = try a.exportBackupData(edition: "full", appVersion: "1")
        #expect(!String(decoding: data, as: UTF8.self).contains(a.lanAccessCode))
        b.selectedWordTimesModel = "other/aligner"
        let result = try b.importBackupData(data, pathValidator: { _ in true })
        #expect(b.selectedWordTimesModel == "")
        #expect(b.secondTextRegionsModel == "some/second-model")
        #expect(b.lanRequireAccessCode == false)
        #expect(result.restoredFieldCount == a.makeSnapshot().fieldCount)
    }

    @Test("A backup without the new keys keeps the current values and counts fewer settings")
    func olderBackup() throws {
        let (a, cleanA) = makeSettings(), (b, cleanB) = makeSettings()
        defer { cleanA(); cleanB() }
        let full = try a.exportBackupData(edition: "full", appVersion: "1")
        var root = try #require(JSONSerialization.jsonObject(with: full) as? [String: Any])
        var snap = try #require(root["snapshot"] as? [String: Any])
        snap["lanRequireAccessCode"] = nil
        snap["secondTextRegionsModel"] = nil
        var models = try #require(snap["extraModelSelections"] as? [String: String])
        models[ModelRole.wordTimes.rawValue] = nil
        snap["extraModelSelections"] = models
        root["snapshot"] = snap
        b.lanRequireAccessCode = false
        b.secondTextRegionsModel = "keep/me"
        b.selectedWordTimesModel = "keep/aligner"
        let result = try b.importBackupData(try JSONSerialization.data(withJSONObject: root), pathValidator: { _ in true })
        #expect(b.lanRequireAccessCode == false)
        #expect(b.secondTextRegionsModel == "keep/me")
        #expect(b.selectedWordTimesModel == "keep/aligner")
        #expect(result.restoredFieldCount == a.makeSnapshot().fieldCount - 3)
    }
}
