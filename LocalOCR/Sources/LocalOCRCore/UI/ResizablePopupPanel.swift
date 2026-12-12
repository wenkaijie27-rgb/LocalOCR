import AppKit
import Foundation
import SwiftUI

public enum PopoverResizeEdge: Equatable, Sendable {
    case none
    case left
    case right
    case bottom
    case bottomLeft
    case bottomRight

    var cursor: NSCursor {
        switch self {
        case .none: .arrow
        case .left, .right: .resizeLeftRight
        case .bottom: .resizeUpDown
        case .bottomLeft, .bottomRight: .crosshair
        }
    }
}

@MainActor
open class ResizablePopupPanel: NSPanel {
    open override var canBecomeKey: Bool { true }
    open override var canBecomeMain: Bool { false }

    public var minPopupSize = NSSize(width: 280, height: 300)
    public var maxPopupSize = NSSize(width: 700, height: 780)
    public var onUserResized: ((NSSize) -> Void)?
    public private(set) var isActivelyResizing = false

    private var activeCursorPushed = false

    public func configureResizableDefaults(min: NSSize, max: NSSize) {
        self.minPopupSize = min
        self.maxPopupSize = max
        self.acceptsMouseMovedEvents = true
    }

    open override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved:
            if !isActivelyResizing {
                let edge = detectResizeEdge(atWindowPoint: event.locationInWindow)
                updateCursor(for: edge)
            }
            super.sendEvent(event)

        case .mouseExited:
            if !isActivelyResizing {
                updateCursor(for: .none)
            }
            super.sendEvent(event)

        case .leftMouseDown:
            let edge = detectResizeEdge(atWindowPoint: event.locationInWindow)
            if edge != .none {
                trackResizeDrag(edge: edge)
                return
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }

    private func detectResizeEdge(atWindowPoint pt: NSPoint) -> PopoverResizeEdge {
        guard let bounds = contentView?.bounds, bounds.width > 40, bounds.height > 40 else {
            return .none
        }
        let edgeInset: CGFloat = 6.5
        let cornerInset: CGFloat = 15.0

        let nearLeft = pt.x >= -2 && pt.x <= edgeInset
        let nearRight = pt.x >= bounds.width - edgeInset && pt.x <= bounds.width + 2
        let nearBottom = pt.y >= -2 && pt.y <= edgeInset

        if pt.x >= bounds.width - cornerInset && pt.y <= cornerInset && pt.x <= bounds.width + 2 && pt.y >= -2 {
            return .bottomRight
        }
        if pt.x <= cornerInset && pt.y <= cornerInset && pt.x >= -2 && pt.y >= -2 {
            return .bottomLeft
        }
        if nearLeft { return .left }
        if nearRight { return .right }
        if nearBottom { return .bottom }
        return .none
    }

    private func updateCursor(for edge: PopoverResizeEdge) {
        if edge == .none {
            if activeCursorPushed {
                NSCursor.pop()
                activeCursorPushed = false
            }
        } else {
            if activeCursorPushed {
                NSCursor.pop()
            }
            edge.cursor.push()
            activeCursorPushed = true
        }
    }

    private func trackResizeDrag(edge: PopoverResizeEdge) {
        isActivelyResizing = true
        updateCursor(for: edge)
        let startMouse = NSEvent.mouseLocation
        let startFrame = self.frame
        let screenVisible = self.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var didResize = false
        var latestFrame = startFrame
        var lastApplyTime: CFAbsoluteTime = 0
        while true {
            guard let nextEvent = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) else {
                break
            }

            if nextEvent.type == .leftMouseUp {
                break
            }

            let curMouse = NSEvent.mouseLocation
            let dx = curMouse.x - startMouse.x
            let dy = curMouse.y - startMouse.y

            var newFrame = startFrame
            switch edge {
            case .left:
                let proposedW = startFrame.width - dx
                let clampedW = max(minPopupSize.width, min(maxPopupSize.width, proposedW))
                newFrame.origin.x = startFrame.maxX - clampedW
                newFrame.size.width = clampedW

            case .right:
                let proposedW = startFrame.width + dx
                let clampedW = max(minPopupSize.width, min(maxPopupSize.width, proposedW))
                newFrame.size.width = clampedW

            case .bottom:
                let proposedH = startFrame.height - dy
                let clampedH = max(minPopupSize.height, min(maxPopupSize.height, proposedH))
                newFrame.origin.y = startFrame.maxY - clampedH
                newFrame.size.height = clampedH

            case .bottomLeft:
                let proposedW = startFrame.width - dx
                let clampedW = max(minPopupSize.width, min(maxPopupSize.width, proposedW))
                let proposedH = startFrame.height - dy
                let clampedH = max(minPopupSize.height, min(maxPopupSize.height, proposedH))
                newFrame.origin.x = startFrame.maxX - clampedW
                newFrame.origin.y = startFrame.maxY - clampedH
                newFrame.size = NSSize(width: clampedW, height: clampedH)

            case .bottomRight:
                let proposedW = startFrame.width + dx
                let clampedW = max(minPopupSize.width, min(maxPopupSize.width, proposedW))
                let proposedH = startFrame.height - dy
                let clampedH = max(minPopupSize.height, min(maxPopupSize.height, proposedH))
                newFrame.origin.y = startFrame.maxY - clampedH
                newFrame.size = NSSize(width: clampedW, height: clampedH)

            case .none:
                break
            }

            // Keep inside screen visible frame
            if newFrame.origin.x < screenVisible.minX + 6 {
                newFrame.origin.x = screenVisible.minX + 6
            }
            if newFrame.maxX > screenVisible.maxX - 6 {
                let overflow = newFrame.maxX - (screenVisible.maxX - 6)
                newFrame.size.width = max(minPopupSize.width, newFrame.size.width - overflow)
            }
            if newFrame.origin.y < screenVisible.minY + 6 {
                newFrame.size.height = max(minPopupSize.height, startFrame.maxY - (screenVisible.minY + 6))
                newFrame.origin.y = startFrame.maxY - newFrame.size.height
            }

            latestFrame = newFrame
            didResize = true
            let now = CFAbsoluteTimeGetCurrent()
            if (now - lastApplyTime) >= 0.008 {
                lastApplyTime = now
                setFrame(newFrame, display: false)
            }
        }

        if didResize {
            setFrame(latestFrame, display: true)
        }
        isActivelyResizing = false
        updateCursor(for: .none)
        if didResize {
            onUserResized?(self.frame.size)
        }
    }
}

public struct PopoverResizeGrip: View {
    public init() {}

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Path { p in
                p.move(to: CGPoint(x: 3, y: 11))
                p.addLine(to: CGPoint(x: 11, y: 3))
                p.move(to: CGPoint(x: 7, y: 11))
                p.addLine(to: CGPoint(x: 11, y: 7))
            }
            .stroke(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
            .frame(width: 12, height: 12)
        }
        .padding(4)
        .allowsHitTesting(false)
    }
}
