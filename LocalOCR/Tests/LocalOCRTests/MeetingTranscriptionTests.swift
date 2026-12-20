import Foundation
import Testing
@testable import LocalOCRCore

@MainActor
@Suite("Meeting recording subtitles")
struct MeetingTranscriptionTests {
    func freshSettings() -> (AppSettings, () -> Void) {
        let name = "localocr.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        return (AppSettings(defaults: defaults), { defaults.removePersistentDomain(forName: name) })
    }

    @Test func onByDefaultAndRemembered() {
        let name = "localocr.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.meetingAutoTranscribe)
        settings.meetingAutoTranscribe = false
        #expect(AppSettings(defaults: defaults).meetingAutoTranscribe == false)
    }

    @Test func snapshotCarriesItAndOldBackupsTurnItOn() throws {
        let (settings, cleanup) = freshSettings()
        defer { cleanup() }
        settings.meetingAutoTranscribe = false
        var snap = settings.makeSnapshot()
        #expect(snap.meetingAutoTranscribe == false)
        snap.meetingAutoTranscribe = nil
        let data = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(AppSettingsSnapshot.self, from: data)
        #expect(decoded.meetingAutoTranscribe == nil)
    }

    @Test func queueProgressForARecording() throws {
        let (settings, cleanup) = freshSettings()
        defer { cleanup() }
        settings.subtitleAutoStartOnDrop = false
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let rec = dir.appendingPathComponent("会议-1.m4a")
        try Data([0]).write(to: rec)

        let manager = SubtitleManager(settings: settings)
        #expect(manager.progressLabel(for: rec, lang: .zhHans) == nil)
        manager.addInputs([rec], autoStart: false)
        #expect(manager.progressLabel(for: rec, lang: .zhHans) == MeetingTranscriptionProgress(text: "等待转字幕", failed: false))
    }

    @Test func subtitleNextToRecordingIsFound() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let rec = dir.appendingPathComponent("会议-2.m4a")
        try Data([0]).write(to: rec)
        let item = MeetingRecordingItem(id: rec.path, url: rec, fileName: rec.lastPathComponent, fileExtension: "m4a", createdAt: Date(), fileSizeBytes: 1, durationSeconds: 1)
        let recorder = MeetingRecorderService()
        #expect(recorder.subtitleFile(for: item) == nil)
        try Data("1\n".utf8).write(to: dir.appendingPathComponent("会议-2.srt"))
        #expect(recorder.subtitleFile(for: item)?.lastPathComponent == "会议-2.srt")
    }

    @Test func savedRecordingIsHandedOn() {
        let recorder = MeetingRecorderService()
        var handed: URL?
        recorder.onRecordingSaved = { handed = $0 }
        recorder.onRecordingSaved?(URL(fileURLWithPath: "/tmp/x.m4a"))
        #expect(handed?.lastPathComponent == "x.m4a")
    }
}
