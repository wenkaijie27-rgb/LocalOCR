import AppKit
import Foundation

public enum StatusBarProgressRenderer {
    public static func renderProgressPie(progress: Double, size: CGFloat = 16) -> NSImage {
        let clamped = min(1.0, max(0.0, progress))
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1.5, dy: 1.5)
            let center = NSPoint(x: insetRect.midX, y: insetRect.midY)
            let radius = min(insetRect.width, insetRect.height) * 0.5

            // Subtle track
            NSColor.black.withAlphaComponent(0.25).setStroke()
            let track = NSBezierPath(ovalIn: insetRect)
            track.lineWidth = 1.4
            track.stroke()

            // Active outer ring
            NSColor.black.setStroke()
            track.lineWidth = 1.4
            track.stroke()

            // Filled pie sector clockwise from 12 o'clock
            if clamped > 0.01 {
                let innerR = max(2.0, radius - 2.0)
                let slice = NSBezierPath()
                slice.move(to: center)
                let endAngle = 90.0 - 360.0 * clamped
                slice.appendArc(
                    withCenter: center,
                    radius: innerR,
                    startAngle: 90.0,
                    endAngle: endAngle,
                    clockwise: true
                )
                slice.close()
                NSColor.black.setFill()
                slice.fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "progress-pie"
        return img
    }

    private static let spinnerCacheLock = NSLock()
    private static let spinnerCacheCount = 12
    nonisolated(unsafe) private static var spinnerFrameCache: [Int: [NSImage]] = [:]

    public static func renderProcessingSpinner(phase: Double, size: CGFloat = 16) -> NSImage {
        let normPhase = phase.truncatingRemainder(dividingBy: 1.0)
        let positivePhase = normPhase < 0 ? normPhase + 1.0 : normPhase
        let bucket = Int((positivePhase * Double(spinnerCacheCount)).rounded()) % spinnerCacheCount
        let quantizedSize = max(12, Int(size.rounded()))

        spinnerCacheLock.lock()
        if let frames = spinnerFrameCache[quantizedSize], frames.count == spinnerCacheCount {
            let cached = frames[bucket]
            spinnerCacheLock.unlock()
            return cached
        }
        spinnerCacheLock.unlock()

        let generatedFrames: [NSImage] = (0..<spinnerCacheCount).map { idx in
            let p = Double(idx) / Double(spinnerCacheCount)
            return renderUncachedSpinnerFrame(phase: p, size: CGFloat(quantizedSize))
        }

        spinnerCacheLock.lock()
        spinnerFrameCache[quantizedSize] = generatedFrames
        spinnerCacheLock.unlock()
        return generatedFrames[bucket]
    }

    private static func renderUncachedSpinnerFrame(phase: Double, size: CGFloat) -> NSImage {
        let normPhase = phase.truncatingRemainder(dividingBy: 1.0)
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 2.0, dy: 2.0)
            let center = NSPoint(x: insetRect.midX, y: insetRect.midY)
            let radius = min(insetRect.width, insetRect.height) * 0.5

            // Soft circular track
            NSColor.black.withAlphaComponent(0.22).setStroke()
            let track = NSBezierPath(ovalIn: insetRect)
            track.lineWidth = 1.7
            track.stroke()

            // Rotating arc
            let startAngle = 90.0 - normPhase * 360.0
            let endAngle = startAngle - 235.0
            let arc = NSBezierPath()
            arc.appendArc(
                withCenter: center,
                radius: radius,
                startAngle: startAngle,
                endAngle: endAngle,
                clockwise: true
            )
            arc.lineWidth = 1.9
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            arc.stroke()

            // Center dot
            let dotRect = NSRect(x: center.x - 1.5, y: center.y - 1.5, width: 3.0, height: 3.0)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "processing-spinner"
        return img
    }
}
