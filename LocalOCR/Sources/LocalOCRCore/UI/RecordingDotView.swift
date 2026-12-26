import AppKit

/// Keeps the status bar icon in step with the meeting recorder: the red dot (if the setting is on)
/// and, always, the words VoiceOver reads.
@MainActor
public final class RecordingMark {
    private weak var button: NSStatusBarButton?
    private let recorder: MeetingRecorderService
    private let settings: AppSettings
    /// What the icon says apart from the recording.
    public var label = "" { didSet { if label != oldValue { apply() } } }
    public var onRecordingStateChanged: ((Bool) -> Void)?
    private var lastRecordingState: Bool?

    public init(button: NSStatusBarButton?, recorder: MeetingRecorderService, settings: AppSettings) {
        self.button = button
        self.recorder = recorder
        self.settings = settings
        follow()
    }

    private func follow() {
        withObservationTracking {
            apply()
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func apply() {
        let recording = recorder.state.isRecording
        let showDot = settings.showRecordingDot
        let words = Self.spoken(label, recording: recording, lang: settings.appLanguage)
        guard let button else { return }
        RecordingDotView.set(recording && showDot, on: button)
        button.setAccessibilityLabel(words)
        if lastRecordingState != recording {
            let hadPrevious = (lastRecordingState != nil)
            lastRecordingState = recording
            if hadPrevious {
                onRecordingStateChanged?(recording)
            }
        }
    }

    static func spoken(_ label: String, recording: Bool, lang: AppLanguage) -> String {
        guard recording else { return label }
        return label + L10n.t("，正在录制会议", ", recording a meeting", lang)
    }
}

/// The small red dot on the status bar icon while a meeting is being recorded.
@MainActor
public final class RecordingDotView: NSView {
    private static let side: CGFloat = 6

    /// Shows or removes the dot on `button`; calling it again with the same state changes nothing.
    public static func set(_ recording: Bool, on button: NSStatusBarButton) {
        let existing = button.subviews.first { $0 is RecordingDotView }
        if !recording {
            existing?.removeFromSuperview()
        } else if existing == nil {
            button.addSubview(RecordingDotView(frame: frame(in: button)))
        }
    }

    /// Upper right corner of the icon, which is the first ~20 pt of the button.
    static func frame(in button: NSView) -> NSRect {
        let right = min(button.bounds.maxX, 24)
        let y = button.isFlipped ? 3 : button.bounds.maxY - side - 3
        return NSRect(x: right - side - 1, y: y, width: side, height: side)
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    /// Clicks go to the status bar button.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    public override func isAccessibilityElement() -> Bool { false }
}
