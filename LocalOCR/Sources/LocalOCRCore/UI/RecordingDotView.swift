import AppKit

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
