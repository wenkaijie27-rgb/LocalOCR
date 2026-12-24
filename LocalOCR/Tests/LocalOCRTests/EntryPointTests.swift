import AppKit
import Carbon
import Foundation
import Testing
@testable import LocalOCRCore

@MainActor
private func makeSettings() -> (AppSettings, () -> Void) {
    let name = "localocr-entry-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    return (AppSettings(defaults: defaults), { defaults.removePersistentDomain(forName: name) })
}

@MainActor
private final class RecordingNotifier: JobNotifying {
    var permissionRequests = 0
    var posted: [(job: LongJob, title: String, body: String)] = []
    func requestPermissionIfNeeded() { permissionRequests += 1 }
    func post(job: LongJob, title: String, body: String) { posted.append((job, title, body)) }
}

@Suite("Long jobs: failures stay visible, finished ones are announced")
@MainActor
struct JobWatcherTests {
    @Test("A failure stays until it is seen or the job starts again")
    func failureStays() {
        let notifier = RecordingNotifier()
        var showing = false
        let watcher = JobWatcher(notifier: notifier, language: { .zhHans }, isAppActive: { true }, isShowing: { _ in showing })
        watcher.update(.subtitle, .failed("未找到 ffmpeg"))
        #expect(watcher.firstUnseenFailure?.job == .subtitle)
        #expect(watcher.firstUnseenFailure?.message == "未找到 ffmpeg")
        #expect(notifier.posted.isEmpty, "the app is in front")
        #expect(notifier.permissionRequests == 0, "nothing ran, so nothing to ask for")
        watcher.markShownJobsSeen()
        #expect(watcher.firstUnseenFailure != nil, "its window is not in front")
        showing = true
        watcher.markShownJobsSeen()
        #expect(watcher.firstUnseenFailure == nil)

        showing = false
        watcher.update(.subtitle, .failed("again"))
        watcher.update(.subtitle, .running)
        #expect(watcher.firstUnseenFailure == nil)
    }

    @Test("In the background a finished or failed job is announced once, with permission asked once per run")
    func background() {
        let notifier = RecordingNotifier()
        let watcher = JobWatcher(notifier: notifier, language: { .zhHans }, isAppActive: { false }, isShowing: { _ in true })
        watcher.update(.batch, .running)
        watcher.update(.batch, .running)
        #expect(notifier.permissionRequests == 1)
        watcher.update(.batch, .finished(failed: 0, total: 3))
        watcher.update(.batch, .finished(failed: 0, total: 3))
        #expect(notifier.posted.map(\.title) == ["批量识别完成"])
        #expect(watcher.firstUnseenFailure == nil)
        watcher.update(.batch, .running)
        watcher.update(.batch, .finished(failed: 2, total: 5))
        #expect(notifier.posted.last?.body == "5 个文件里有 2 个失败")
        #expect(watcher.firstUnseenFailure?.job == .batch, "nobody was looking, even with the window open")
    }

    @Test("Stopping a job is not a failure")
    func cancelled() {
        let notifier = RecordingNotifier()
        let watcher = JobWatcher(notifier: notifier, language: { .en }, isAppActive: { false }, isShowing: { _ in false })
        watcher.update(.batch, .running)
        watcher.update(.batch, .cancelled)
        #expect(notifier.posted.isEmpty && watcher.firstUnseenFailure == nil)
    }

    @Test("Job states map to phases, counting the files that failed")
    func mapping() {
        let watcher = JobWatcher(notifier: RecordingNotifier(), language: { .en }, isAppActive: { true }, isShowing: { _ in false })
        let bad = BatchQueueItem(sourceURL: URL(fileURLWithPath: "/a.pdf"), status: .error("x"))
        let good = BatchQueueItem(sourceURL: URL(fileURLWithPath: "/b.pdf"), status: .done(elapsedSec: 1, outputs: []))
        watcher.update(batch: .starting, items: [bad, good])
        watcher.update(batch: .completed(completed: 2, total: 2, elapsedSec: 1, visionPages: 0, mlxPages: 0, outputSummary: ""), items: [bad, good])
        #expect(watcher.unseenFailures[.batch] == "1 of 2 files failed")
        watcher.update(subtitle: .failed("no model"))
        #expect(watcher.unseenFailures[.subtitle] == "no model")
    }
}

@Suite("Shortcuts that are taken")
@MainActor
struct HotKeyFailureTests {
    /// Registers everything except the key codes in `taken`.
    private func manager(taken: Set<UInt32>) -> HotKeyManager {
        var next = 1
        return HotKeyManager(system: HotKeySystem(
            register: { binding, _ in
                guard !taken.contains(binding.keyCode) else { return nil }
                next += 1
                return OpaquePointer(bitPattern: next)
            },
            unregister: { _ in }
        ))
    }

    private func key(_ code: Int) -> HotKeyBinding { HotKeyBinding(keyCode: UInt32(code), carbonModifiers: UInt32(cmdKey | optionKey)) }

    @Test("Launch and import name each one that failed, with a way to the settings")
    func names() throws {
        let manager = manager(taken: [UInt32(kVK_ANSI_8)])
        defer { manager.unregister() }
        let failures = manager.registerAll([
            (.screenshotOCR, key(kVK_ANSI_7), {}), (.colorPicker, key(kVK_ANSI_8), {}), (.scrollCapture, key(kVK_ANSI_7), {}),
        ])
        #expect(failures.map(\.action) == [.colorPicker, .scrollCapture])
        var opened = false
        let notice = try #require(HotKeyFailure.notice(failures, lang: .zhHans) { opened = true })
        #expect(notice.detail.contains("屏幕取色 \(key(kVK_ANSI_8).displayLabel)"))
        #expect(notice.detail.contains("滚动长截屏"))
        notice.actions.first?.perform()
        #expect(opened)
        #expect(HotKeyFailure.notice([], lang: .zhHans) {} == nil)
    }

    @Test("Importing swapped shortcuts is not a conflict")
    func swap() {
        let manager = manager(taken: [])
        defer { manager.unregister() }
        #expect(manager.registerAll([(.screenshotOCR, key(kVK_ANSI_7), {}), (.colorPicker, key(kVK_ANSI_8), {})]).isEmpty)
        #expect(manager.registerAll([(.screenshotOCR, key(kVK_ANSI_8), {}), (.colorPicker, key(kVK_ANSI_7), {})]).isEmpty)
        #expect(manager.binding(for: .screenshotOCR) == key(kVK_ANSI_8))
    }

    @Test("A preset that is taken leaves the old shortcut working and says so")
    func preset() throws {
        let (settings, cleanup) = makeSettings()
        defer { cleanup() }
        let old = key(kVK_ANSI_9)
        settings.customHotKey = old
        let preset = try #require(HotKeyPreset.allCases.last)
        let manager = manager(taken: [HotKeyBinding.from(preset: preset).keyCode])
        defer { manager.unregister() }
        #expect(manager.register(action: .screenshotOCR, binding: old) {})
        let recorder = HotKeyRecorderState()
        recorder.choosePreset(preset, settings: settings, hotKeyManager: manager, lang: .zhHans) {}
        #expect(settings.customHotKey == old)
        #expect(manager.binding(for: .screenshotOCR) == old)
        #expect(recorder.isError && recorder.hintMessage?.isEmpty == false)

        // Recording released the old one first: it comes back too.
        manager.pauseActionForRecording(.screenshotOCR)
        recorder.choosePreset(preset, settings: settings, hotKeyManager: manager, lang: .zhHans) {}
        #expect(manager.binding(for: .screenshotOCR) == old)
    }
}

@Suite("Clearing the history can be undone")
@MainActor
struct ClearHistoryTests {
    private func item(_ text: String) throws -> OCRHistoryItem {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clear-\(UUID().uuidString).png")
        try Data([1]).write(to: url)
        return OCRHistoryItem(sourceImagePath: url.path, visionText: text, activeFormat: .plainText, engineLabel: "Vision", routingReasons: [], elapsedMs: 1)
    }

    @Test("Undo brings the items and their images back, under newer captures; without undo the images go")
    func undo() throws {
        let (settings, cleanup) = makeSettings()
        defer { cleanup() }
        let coordinator = OCRCoordinator(settings: settings, mlxManager: MLXServerManager(settings: settings))
        #expect(coordinator.clearHistory() == nil)
        let old = try item("old"), new = try item("new")
        coordinator.insertHistoryItem(old)
        let deletion = try #require(coordinator.clearHistory())
        #expect(coordinator.history.isEmpty && deletion.message.contains("1"))
        #expect(FileManager.default.fileExists(atPath: old.sourceImagePath))
        coordinator.insertHistoryItem(new)
        #expect(deletion.undo())
        #expect(coordinator.history.map(\.id) == [new.id, old.id])
        #expect(!deletion.undo(), "only once")

        let second = try #require(coordinator.clearHistory())
        coordinator.purgeClearedHistory()
        #expect(!FileManager.default.fileExists(atPath: old.sourceImagePath))
        #expect(!second.undo())
    }
}

@Suite("Small shared pieces")
@MainActor
struct EntryPointPiecesTests {
    @Test("Windows are found by scene id, not by a name that contains it", arguments: [
        ("main", "main", true), ("main-AppWindow-1", "main", true), ("subtitleEditor-AppWindow-1", "subtitle", false),
        ("subtitle-AppWindow-1", "subtitle", true), ("com_apple_SwiftUI_Settings_window", "settings", false),
    ])
    func windowIdentity(identifier: String, scene: String, expected: Bool) {
        #expect(WindowIdentity.matches(identifier, sceneID: scene) == expected)
    }

    @Test("A new version has a one-line hint; other states have none")
    func updateHint() throws {
        let release = AppReleaseInfo(tagName: "v1.5.0", version: try #require(SemanticVersion(parsing: "1.5.0")), releaseNotes: "", publishedAt: "",
                                     htmlURL: AppUpdateManager.releasesWebURL, assetName: nil, assetDownloadURL: nil, assetSizeBytes: 0)
        #expect(AppUpdateState.available(release).hint(.zhHans) == "有新版本 1.5.0")
        #expect(AppUpdateState.downloading(release, progress: 0.42).hint(.en) == "Downloading version 1.5.0 (42%)")
        #expect(AppUpdateState.upToDate(currentVersion: "1.4.0").hint(.zhHans) == nil)
        #expect(PopoverNotice.update(.idle, lang: .en) {} == nil)
    }

    @Test("The red dot shows only while recording, once, inside the icon")
    func recordingDot() {
        let item = NSStatusBar.system.statusItem(withLength: 40)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return }
        RecordingDotView.set(true, on: button)
        RecordingDotView.set(true, on: button)
        let dots = button.subviews.filter { $0 is RecordingDotView }
        #expect(dots.count == 1)
        #expect(button.bounds.contains(dots.first?.frame ?? .zero))
        RecordingDotView.set(false, on: button)
        #expect(!button.subviews.contains { $0 is RecordingDotView })
    }

    @Test("The recording menu item follows the state")
    func recordingTitle() {
        let recorder = MeetingRecorderService()
        #expect(recorder.menuTitle(.en).hasPrefix("Start") && recorder.canToggle)
        recorder.simulateRecordingForTesting(to: URL(fileURLWithPath: "/tmp/none.m4a"))
        #expect(recorder.menuTitle(.zhHans) == "停止会议录制" && recorder.canToggle)
    }
}
