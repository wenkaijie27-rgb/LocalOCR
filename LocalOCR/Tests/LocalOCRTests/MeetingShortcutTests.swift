import AppKit
import Carbon
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Meeting recording shortcut and red dot")
@MainActor
struct MeetingShortcutTests {
    private func makeSettings() -> (AppSettings, UserDefaults, () -> Void) {
        let name = "localocr-meeting-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let settings = AppSettings(defaults: defaults)
        settings.playSound = false
        settings.appLanguage = .zhHans
        return (settings, defaults, { defaults.removePersistentDomain(forName: name) })
    }

    private func manager(taken: Set<UInt32> = []) -> HotKeyManager {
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

    private let other = HotKeyBinding(keyCode: UInt32(kVK_ANSI_8), carbonModifiers: UInt32(cmdKey | optionKey))

    @Test("Defaults, saving and reading back")
    func stored() {
        let (settings, defaults, cleanup) = makeSettings()
        defer { cleanup() }
        #expect(settings.meetingRecordingHotKey.displayLabel == "⌥⇧R")
        #expect(settings.showRecordingDot)
        settings.meetingRecordingHotKey = other
        settings.showRecordingDot = false
        let again = AppSettings(defaults: defaults)
        #expect(again.meetingRecordingHotKey == other)
        #expect(!again.showRecordingDot)
    }

    @Test("The backup carries both; a backup without them keeps the current values")
    func backup() throws {
        let (source, _, cleanup) = makeSettings()
        let (target, _, cleanup2) = makeSettings()
        defer { cleanup(); cleanup2() }
        source.meetingRecordingHotKey = other
        source.showRecordingDot = false
        let data = try source.exportBackupData(edition: "full", appVersion: "1")
        _ = try target.importBackupData(data)
        #expect(target.meetingRecordingHotKey == other)
        #expect(!target.showRecordingDot)

        var snapshot = source.makeSnapshot()
        snapshot.meetingRecordingHotKey = nil
        snapshot.showRecordingDot = nil
        let old = try SettingsBackupCodec.encodeBackup(envelope: .init(appEdition: "full", appVersion: "1", snapshot: snapshot))
        #expect(!String(decoding: old, as: UTF8.self).contains("meetingRecordingHotKey"))
        _ = try target.importBackupData(old)
        #expect(target.meetingRecordingHotKey == other)
        #expect(!target.showRecordingDot)
    }

    @Test("A combination the user already chose for another action is not taken away")
    func alreadyUsed() throws {
        let manager = manager()
        defer { manager.unregister() }
        let failures = manager.registerAll([
            (.screenshotOCR, .defaultMeetingRecording, {}), (.meetingRecording, .defaultMeetingRecording, {}),
        ])
        #expect(failures.map(\.action) == [.meetingRecording])
        #expect(manager.binding(for: .screenshotOCR) == .defaultMeetingRecording)
        #expect(manager.binding(for: .meetingRecording) == nil)
        #expect(try #require(HotKeyFailure.notice(failures, lang: .zhHans) {}).detail.contains("会议录制 ⌥⇧R"))
        // Choosing another one works although the first never did.
        #expect(manager.rebind(.meetingRecording, to: other))
    }

    @Test("Recording a taken combination restores the old one, also after a pause")
    func rebindFails() {
        let manager = manager(taken: [UInt32(kVK_ANSI_8)])
        defer { manager.unregister() }
        #expect(manager.registerAll([(.meetingRecording, .defaultMeetingRecording, {})]).isEmpty)
        manager.pauseActionForRecording(.meetingRecording)
        #expect(manager.binding(for: .meetingRecording) == nil)
        #expect(!manager.rebind(.meetingRecording, to: other))
        #expect(manager.rebind(.meetingRecording, to: .defaultMeetingRecording))
        #expect(manager.binding(for: .meetingRecording) == .defaultMeetingRecording)
    }

    @Test("One key press that arrives as shortcut and menu item runs once")
    func once() {
        let manager = manager(), now = Date()
        #expect(manager.claim(.meetingRecording, from: .globalShortcut, at: now))
        #expect(!manager.claim(.meetingRecording, from: .menu, at: now.addingTimeInterval(0.05)))
        #expect(manager.claim(.colorPicker, from: .menu, at: now.addingTimeInterval(0.05)))
        #expect(manager.claim(.meetingRecording, from: .globalShortcut, at: now.addingTimeInterval(0.2)))
        #expect(manager.claim(.meetingRecording, from: .menu, at: now.addingTimeInterval(2)))
    }

    @Test("Menus show the same combination as the settings page")
    func menuColumn() {
        let item = NSMenuItem(title: "x", action: nil, keyEquivalent: "")
        item.showGlobalShortcut(.defaultMeetingRecording)
        #expect(item.keyEquivalent == "r")
        #expect(item.keyEquivalentModifierMask == [.option, .shift])
        #expect(HotKeyBinding.defaultMeetingRecording.keyboardShortcut?.key == "r")
        item.showGlobalShortcut(HotKeyBinding(keyCode: UInt32(kVK_F5), carbonModifiers: 0))
        #expect(item.keyEquivalent.unicodeScalars.first?.value == UInt32(NSF5FunctionKey))
        #expect(item.keyEquivalentModifierMask == [])
        #expect(HotKeyBinding(keyCode: 200, carbonModifiers: 0).menuKey == nil)
        item.showGlobalShortcut(nil)
        #expect(item.keyEquivalent.isEmpty)
        #expect(HotKeyPreset.allCases.map(\.displayLabel) == ["⇧⌘2", "⌥⇧S", "⌃⇧O", "⇧⌘X"])
    }

    @Test("The dot follows the setting while recording; VoiceOver hears about the recording either way")
    func dot() async throws {
        let (settings, _, cleanup) = makeSettings()
        defer { cleanup() }
        let item = NSStatusBar.system.statusItem(withLength: 40)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try #require(item.button)
        let recorder = MeetingRecorderService()
        let mark = RecordingMark(button: button, recorder: recorder, settings: settings)
        mark.label = "LocalOCR"
        func hasDot() -> Bool { button.subviews.contains { $0 is RecordingDotView } }
        func settle(_ done: () -> Bool) async { for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

        #expect(!hasDot() && button.accessibilityLabel() == "LocalOCR")
        recorder.simulateRecordingForTesting(to: URL(fileURLWithPath: "/tmp/none.m4a"))
        await settle(hasDot)
        #expect(hasDot() && button.accessibilityLabel() == "LocalOCR，正在录制会议")
        settings.showRecordingDot = false
        await settle { !hasDot() }
        #expect(!hasDot() && button.accessibilityLabel() == "LocalOCR，正在录制会议")
        mark.label = "LocalOCR 2"
        #expect(button.accessibilityLabel() == "LocalOCR 2，正在录制会议")
        settings.showRecordingDot = true
        await settle(hasDot)
        #expect(hasDot())
    }

    @Test("Stopping twice in a row reports once, and only when asked to")
    func stopTwice() async {
        let (settings, _, cleanup) = makeSettings()
        defer { cleanup() }
        let recorder = MeetingRecorderService()
        var notices: [MeetingNotice] = []
        recorder.onNotice = { notices.append($0) }
        recorder.simulateRecordingForTesting(to: URL(fileURLWithPath: NSTemporaryDirectory() + "localocr-none-\(UUID().uuidString).m4a"))
        recorder.toggleRecording(settings: settings)
        recorder.toggleRecording(settings: settings)
        for _ in 0..<200 where notices.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(notices.map(\.kind) == [.failed])
    }

    @Test("Nothing to record: the start fails with a reason in the HUD, on the page only there")
    func nothingToRecord() async {
        let (settings, _, cleanup) = makeSettings()
        defer { cleanup() }
        settings.meetingCaptureSystemAudio = false
        settings.meetingCaptureMicrophone = false
        let recorder = MeetingRecorderService()
        var notices: [MeetingNotice] = []
        recorder.onNotice = { notices.append($0) }
        await recorder.startRecording(settings: settings, announce: false)
        #expect(notices.isEmpty)
        await recorder.startRecording(settings: settings, announce: true)
        #expect(notices.map(\.kind) == [.failed])
    }

    @Test("Notices: how to stop, what was saved, and a button for a missing permission")
    func notices() {
        let started = MeetingNotice(kind: .started, title: "开始", detail: "只录声音")
        #expect(started.hud(shortcut: "⌥⇧R", lang: .zhHans) {}.detail == "只录声音。再按 ⌥⇧R 停止并保存")
        #expect(started.hud(shortcut: nil, lang: .zhHans) {}.detail.contains("右键菜单"))
        let saved = MeetingNotice(kind: .saved, title: "已保存", detail: "a.m4a").hud(shortcut: nil, lang: .zhHans) {}
        #expect(saved.tone == .success && saved.detail == "a.m4a")

        let failure = MeetingRecorderService.startFailure(screenRecordingGranted: false, reason: "declined", lang: .zhHans)
        #expect(failure.permission == .screenRecording && failure.message.contains("屏幕录制"))
        #expect(MeetingRecorderService.startFailure(screenRecordingGranted: true, reason: "x", lang: .en).permission == nil)
        let denied = MeetingNotice(kind: .failed, title: "", detail: failure.message, permission: failure.permission).hud(shortcut: nil, lang: .en) {}
        #expect(denied.tone == .error)
        #expect(denied.actions.map(\.id) == ["openPermission", "openMeeting"])
    }
}
