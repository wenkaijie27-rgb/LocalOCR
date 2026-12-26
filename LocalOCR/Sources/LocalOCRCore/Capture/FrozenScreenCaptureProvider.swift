import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Pure, unit-testable coordinate math for the T=0 frozen screen capture overlay.
public enum FrozenCaptureGeometry {
    /// Converts a drag start/end pair in AppKit bottom-left view coordinates into a clamped normalized rect.
    public static func normalizedRect(from start: CGPoint, to end: CGPoint, clampedTo bounds: CGRect) -> CGRect {
        let minX = max(bounds.minX, min(start.x, end.x))
        let maxX = min(bounds.maxX, max(start.x, end.x))
        let minY = max(bounds.minY, min(start.y, end.y))
        let maxY = min(bounds.maxY, max(start.y, end.y))
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// Moves a selection rect by `delta` while keeping its full size inside `bounds`.
    public static func translatedRect(_ rect: CGRect, by delta: CGSize, clampedTo bounds: CGRect) -> CGRect {
        let clampedW = min(rect.width, bounds.width)
        let clampedH = min(rect.height, bounds.height)
        let maxX = max(bounds.minX, bounds.maxX - clampedW)
        let maxY = max(bounds.minY, bounds.maxY - clampedH)
        let nextX = max(bounds.minX, min(maxX, rect.origin.x + delta.width))
        let nextY = max(bounds.minY, min(maxY, rect.origin.y + delta.height))
        return CGRect(x: nextX, y: nextY, width: clampedW, height: clampedH)
    }

    /// Converts an AppKit bottom-left view rect to a top-left pixel rect for `CGImage.cropping(to:)`.
    public static func cropRectInPixels(
        localSelection: CGRect,
        viewBounds: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> CGRect {
        guard viewBounds.width > 0, viewBounds.height > 0, imageWidth > 0, imageHeight > 0 else {
            return .zero
        }
        let scaleX = CGFloat(imageWidth) / viewBounds.width
        let scaleY = CGFloat(imageHeight) / viewBounds.height

        let clampedLocal = localSelection.intersection(viewBounds)
        guard !clampedLocal.isNull, clampedLocal.width > 0, clampedLocal.height > 0 else {
            return .zero
        }

        let pxX = max(0, floor((clampedLocal.minX - viewBounds.minX) * scaleX))
        let pxTop = max(0, floor((viewBounds.maxY - clampedLocal.maxY) * scaleY))
        let pxRight = min(CGFloat(imageWidth), ceil((clampedLocal.maxX - viewBounds.minX) * scaleX))
        let pxBottom = min(CGFloat(imageHeight), ceil((viewBounds.maxY - clampedLocal.minY) * scaleY))
        return CGRect(
            x: pxX,
            y: pxTop,
            width: max(0, pxRight - pxX),
            height: max(0, pxBottom - pxTop)
        )
    }
}

/// Uses ScreenCaptureKit at T=0 to freeze all displays so open menus, context menus,
/// and hover tooltips stay visible while selecting, without activating the app.
public struct FrozenScreenCaptureProvider: ScreenCaptureProviding {
    public init() {}

    public func captureInteractive() async throws -> CapturedImage? {
        try await captureInteractive(excludeOwnApp: false)
    }

    public func captureInteractive(excludeOwnApp: Bool) async throws -> CapturedImage? {
        let snapshots = try await Self.captureAllDisplays(excludeOwnApp: excludeOwnApp)
        guard !snapshots.isEmpty else {
            throw ScreenCaptureError.launchFailed(L10n.now("未能获取屏幕画面", "No display image was available"))
        }

        let lang = L10n.currentLanguage
        let selection: FrozenCropOutcome? = await FrozenCaptureOverlayCoordinator.shared.present(
            snapshots: snapshots,
            lang: lang
        )
        guard let selection else { return nil }

        let fileURL = try Self.saveTemporaryPNG(selection.cgImage)
        return CapturedImage(
            fileURL: fileURL,
            pixelWidth: selection.cgImage.width,
            pixelHeight: selection.cgImage.height,
            cgImage: selection.cgImage
        )
    }

    private struct DisplaySnapshot: @unchecked Sendable {
        let frame: CGRect
        let image: CGImage
    }

    private struct FrozenCropOutcome: @unchecked Sendable {
        let cgImage: CGImage
    }

    private struct DisplayJob: Sendable {
        let displayID: CGDirectDisplayID
        let frame: CGRect
        let width: Int
        let height: Int
    }

    private static func captureAllDisplays(excludeOwnApp: Bool) async throws -> [DisplaySnapshot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = excludeOwnApp ? content.applications.filter { $0.processID == ownPID } : []

        // When keeping our own normal windows capturable (hotkey/popover), still hide floating/transient overlays & popups.
        let excludedWindows: [SCWindow]
        if excludeOwnApp {
            excludedWindows = []
        } else {
            let statusBarLevel = Int(NSWindow.Level.statusBar.rawValue)
            excludedWindows = content.windows.filter { win in
                win.owningApplication?.processID == ownPID && win.windowLayer >= statusBarLevel
            }
        }

        let screenMetas: [(displayID: CGDirectDisplayID, frame: CGRect, scale: CGFloat)] = await MainActor.run {
            NSScreen.screens.compactMap { screen in
                guard let idNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return nil
                }
                return (CGDirectDisplayID(idNumber.uint32Value), screen.frame, screen.backingScaleFactor)
            }
        }

        var jobs: [(job: DisplayJob, display: SCDisplay)] = []
        for meta in screenMetas {
            guard let scDisplay = content.displays.first(where: { $0.displayID == meta.displayID }) else {
                continue
            }
            let width = max(64, Int((meta.frame.width * meta.scale).rounded()))
            let height = max(64, Int((meta.frame.height * meta.scale).rounded()))
            jobs.append((DisplayJob(displayID: meta.displayID, frame: meta.frame, width: width, height: height), scDisplay))
        }

        var results: [DisplaySnapshot] = []
        results.reserveCapacity(jobs.count)
        for entry in jobs {
            let filter = SCContentFilter(
                display: entry.display,
                excludingApplications: ownApps,
                exceptingWindows: excludedWindows
            )
            let config = SCStreamConfiguration()
            config.width = entry.job.width
            config.height = entry.job.height
            config.showsCursor = false
            config.capturesAudio = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                results.append(DisplaySnapshot(frame: entry.job.frame, image: cg))
            }
        }
        return results
    }

    private static func saveTemporaryPNG(_ cgImage: CGImage) throws -> URL {
        let capturesDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalOCR/captures", isDirectory: true)
        try FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)
        let outURL = capturesDir.appendingPathComponent("\(UUID().uuidString).png")

        guard let dest = CGImageDestinationCreateWithURL(
            outURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ScreenCaptureError.launchFailed(L10n.now("无法创建临时图片文件", "Could not create temporary image file"))
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: outURL)
            throw ScreenCaptureError.launchFailed(L10n.now("无法写入临时图片文件", "Could not save temporary image file"))
        }
        return outURL
    }

    // MARK: - Non-Activating Frozen Selection Overlay

    @MainActor
    private final class FrozenCaptureOverlayCoordinator {
        static let shared = FrozenCaptureOverlayCoordinator()

        private var panels: [FrozenCaptureOverlayPanel] = []
        private var continuation: CheckedContinuation<FrozenCropOutcome?, Never>?
        private var keyMonitor: Any?
        private var cursorPushed = false

        func present(snapshots: [DisplaySnapshot], lang: AppLanguage) async -> FrozenCropOutcome? {
            // Cancel any stale session cleanly before starting a new one.
            finish(with: nil)

            return await withCheckedContinuation { (cont: CheckedContinuation<FrozenCropOutcome?, Never>) in
                self.continuation = cont

                NSCursor.crosshair.push()
                self.cursorPushed = true

                for snap in snapshots {
                    let panel = FrozenCaptureOverlayPanel(
                        frame: snap.frame,
                        image: snap.image,
                        lang: lang,
                        onCommit: { [weak self] cropped in
                            self?.finish(with: FrozenCropOutcome(cgImage: cropped))
                        },
                        onCancel: { [weak self] in
                            self?.finish(with: nil)
                        }
                    )
                    self.panels.append(panel)
                    panel.orderFrontRegardless()
                }

                let mouseLoc = NSEvent.mouseLocation
                if let active = self.panels.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? self.panels.first {
                    active.makeKey()
                }

                self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                    guard let self else { return event }
                    if event.type == .keyDown, event.keyCode == 53 {
                        self.finish(with: nil)
                        return nil
                    }
                    if event.keyCode == 49 { // Space bar moves the active selection rect
                        for panel in self.panels {
                            panel.canvasView.setSpaceHeld(event.type == .keyDown)
                        }
                        return nil
                    }
                    return event
                }
            }
        }

        private func finish(with outcome: FrozenCropOutcome?) {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
            let toClose = panels
            panels.removeAll()
            for panel in toClose {
                panel.orderOut(nil)
                panel.contentView = nil
                panel.close()
            }
            if let cont = continuation {
                continuation = nil
                cont.resume(returning: outcome)
            }
        }
    }

    @MainActor
    private final class FrozenCaptureOverlayPanel: NSPanel {
        let canvasView: FrozenCaptureCanvasView

        init(
            frame: CGRect,
            image: CGImage,
            lang: AppLanguage,
            onCommit: @escaping (CGImage) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.canvasView = FrozenCaptureCanvasView(
                frame: NSRect(origin: .zero, size: frame.size),
                frozenImage: image,
                lang: lang,
                onCommit: onCommit,
                onCancel: onCancel
            )
            super.init(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            self.isReleasedWhenClosed = false
            self.level = .screenSaver
            self.isOpaque = true
            self.backgroundColor = .black
            self.hasShadow = false
            self.hidesOnDeactivate = false
            self.ignoresMouseEvents = false
            self.acceptsMouseMovedEvents = true
            self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.contentView = canvasView
        }

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    @MainActor
    private final class FrozenCaptureSelectionOverlayView: NSView {
        var hoverPoint: CGPoint?
        var selectionRect: CGRect = .zero
        var isDragging = false
        var frozenImageSize: CGSize = .zero
        var lang: AppLanguage = .zhHans

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            ctx.clear(dirtyRect)

            if isDragging, selectionRect.width > 1, selectionRect.height > 1 {
                // Darken outside the selected region using even-odd fill so the inside remains razor-sharp.
                let scrim = CGMutablePath()
                scrim.addRect(bounds)
                scrim.addRect(selectionRect)
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.36).cgColor)
                ctx.addPath(scrim)
                ctx.fillPath(using: .evenOdd)

                // Selection border with soft outer dark outline for bright backgrounds
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.50).cgColor)
                ctx.setLineWidth(2.4)
                ctx.stroke(selectionRect.insetBy(dx: -0.5, dy: -0.5))

                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1.4)
                ctx.stroke(selectionRect)

                let pxRect = FrozenCaptureGeometry.cropRectInPixels(
                    localSelection: selectionRect,
                    viewBounds: bounds,
                    imageWidth: Int(frozenImageSize.width),
                    imageHeight: Int(frozenImageSize.height)
                )
                let label = "\(Int(pxRect.width)) × \(Int(pxRect.height)) px"
                drawBadge(label, near: CGPoint(x: selectionRect.maxX, y: selectionRect.minY), preferBelow: true)
            } else {
                // Subtle dim so the user sees the screen is frozen and ready.
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.12).cgColor)
                ctx.fill(bounds)

                if let pt = hoverPoint {
                    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.setLineDash(phase: 0, lengths: [4, 4])
                    ctx.move(to: CGPoint(x: pt.x, y: bounds.minY))
                    ctx.addLine(to: CGPoint(x: pt.x, y: bounds.maxY))
                    ctx.move(to: CGPoint(x: bounds.minX, y: pt.y))
                    ctx.addLine(to: CGPoint(x: bounds.maxX, y: pt.y))
                    ctx.strokePath()

                    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.82).cgColor)
                    ctx.setLineWidth(0.9)
                    ctx.setLineDash(phase: 0, lengths: [4, 4])
                    ctx.move(to: CGPoint(x: pt.x, y: bounds.minY))
                    ctx.addLine(to: CGPoint(x: pt.x, y: bounds.maxY))
                    ctx.move(to: CGPoint(x: bounds.minX, y: pt.y))
                    ctx.addLine(to: CGPoint(x: bounds.maxX, y: pt.y))
                    ctx.strokePath()
                    ctx.setLineDash(phase: 0, lengths: [])

                    let hint = L10n.t("拖动框选识别 · 空格移动选区 · Esc / 右键取消", "Drag to capture · Space moves selection · Esc / right-click cancels", lang)
                    drawBadge(hint, near: CGPoint(x: pt.x + 16, y: pt.y - 26), preferBelow: false)
                }
            }
        }

        private func drawBadge(_ text: String, near anchor: CGPoint, preferBelow: Bool) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor.white,
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let size = attrStr.size()
            let padX: CGFloat = 8
            let padY: CGFloat = 4
            let badgeW = size.width + padX * 2
            let badgeH = size.height + padY * 2

            var x = anchor.x - (preferBelow ? badgeW : 0)
            var y = preferBelow ? anchor.y - badgeH - 8 : anchor.y
            x = max(bounds.minX + 10, min(bounds.maxX - badgeW - 10, x))
            y = max(bounds.minY + 10, min(bounds.maxY - badgeH - 10, y))

            let rect = CGRect(x: x, y: y, width: badgeW, height: badgeH)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            NSColor.black.withAlphaComponent(0.76).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 0.75
            path.stroke()
            attrStr.draw(at: CGPoint(x: rect.minX + padX, y: rect.minY + padY))
        }
    }

    @MainActor
    private final class FrozenCaptureCanvasView: NSView {
        private let frozenImage: CGImage
        private let lang: AppLanguage
        private let onCommit: (CGImage) -> Void
        private let onCancel: () -> Void

        private let imageLayer = CALayer()
        private let selectionOverlayView: FrozenCaptureSelectionOverlayView
        private var trackingAreaRef: NSTrackingArea?
        private var hoverPoint: CGPoint?
        private var dragStart: CGPoint?
        private var selectionRect: CGRect = .zero
        private var isDragging = false
        private var isSpaceHeld = false
        private var lastDragPoint: CGPoint = .zero
        private var finished = false

        init(
            frame: NSRect,
            frozenImage: CGImage,
            lang: AppLanguage,
            onCommit: @escaping (CGImage) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.frozenImage = frozenImage
            self.lang = lang
            self.onCommit = onCommit
            self.onCancel = onCancel
            self.selectionOverlayView = FrozenCaptureSelectionOverlayView(frame: NSRect(origin: .zero, size: frame.size))
            super.init(frame: frame)

            wantsLayer = true
            imageLayer.frame = bounds
            imageLayer.zPosition = -1
            imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            imageLayer.contents = frozenImage
            imageLayer.contentsGravity = .resize
            layer?.addSublayer(imageLayer)

            selectionOverlayView.autoresizingMask = [.width, .height]
            selectionOverlayView.frozenImageSize = CGSize(width: frozenImage.width, height: frozenImage.height)
            selectionOverlayView.lang = lang
            addSubview(selectionOverlayView)
        }

        private func refreshOverlay() {
            selectionOverlayView.hoverPoint = hoverPoint
            selectionOverlayView.selectionRect = selectionRect
            selectionOverlayView.isDragging = isDragging
            selectionOverlayView.needsDisplay = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let win = window {
                let winPt = win.convertPoint(fromScreen: NSEvent.mouseLocation)
                let localPt = convert(winPt, from: nil)
                if bounds.contains(localPt) {
                    hoverPoint = localPt
                }
            }
            refreshOverlay()
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingAreaRef {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        func setSpaceHeld(_ held: Bool) {
            isSpaceHeld = held
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseMoved(with event: NSEvent) {
            hoverPoint = convert(event.locationInWindow, from: nil)
            refreshOverlay()
        }

        override func mouseDown(with event: NSEvent) {
            guard !finished else { return }
            let pt = convert(event.locationInWindow, from: nil)
            isDragging = true
            dragStart = pt
            lastDragPoint = pt
            hoverPoint = pt
            selectionRect = CGRect(origin: pt, size: .zero)
            refreshOverlay()
        }

        override func mouseDragged(with event: NSEvent) {
            guard !finished, isDragging, let start = dragStart else { return }
            let pt = convert(event.locationInWindow, from: nil)
            if isSpaceHeld {
                let delta = CGSize(width: pt.x - lastDragPoint.x, height: pt.y - lastDragPoint.y)
                selectionRect = FrozenCaptureGeometry.translatedRect(selectionRect, by: delta, clampedTo: bounds)
                dragStart = CGPoint(x: start.x + delta.width, y: start.y + delta.height)
            } else {
                selectionRect = FrozenCaptureGeometry.normalizedRect(from: start, to: pt, clampedTo: bounds)
            }
            lastDragPoint = pt
            hoverPoint = pt
            refreshOverlay()
        }

        override func mouseUp(with event: NSEvent) {
            guard !finished, isDragging else { return }
            isDragging = false
            finished = true
            refreshOverlay()

            let pixelRect = FrozenCaptureGeometry.cropRectInPixels(
                localSelection: selectionRect,
                viewBounds: bounds,
                imageWidth: frozenImage.width,
                imageHeight: frozenImage.height
            )
            guard selectionRect.width >= 4, selectionRect.height >= 4,
                  pixelRect.width >= 4, pixelRect.height >= 4,
                  let cropped = frozenImage.cropping(to: pixelRect) else {
                onCancel()
                return
            }
            onCommit(cropped)
        }

        override func rightMouseDown(with event: NSEvent) {
            guard !finished else { return }
            finished = true
            onCancel()
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53, !finished {
                finished = true
                onCancel()
            } else {
                super.keyDown(with: event)
            }
        }
    }
}

/// Chooses the T=0 frozen ScreenCaptureKit capture when enabled and permitted,
/// otherwise falls back cleanly to macOS native `screencapture -i -x`.
public struct SmartScreenCaptureProvider: ScreenCaptureProviding {
    private let isFreezeEnabled: @MainActor @Sendable () -> Bool
    private let hasScreenPermission: @Sendable () -> Bool
    private let frozenProvider: any ScreenCaptureProviding
    private let fallbackProvider: any ScreenCaptureProviding

    public init(
        isFreezeEnabled: @escaping @MainActor @Sendable () -> Bool,
        hasScreenPermission: @escaping @Sendable () -> Bool = { CGPreflightScreenCaptureAccess() },
        frozenProvider: any ScreenCaptureProviding = FrozenScreenCaptureProvider(),
        fallbackProvider: any ScreenCaptureProviding = SystemScreenCaptureProvider()
    ) {
        self.isFreezeEnabled = isFreezeEnabled
        self.hasScreenPermission = hasScreenPermission
        self.frozenProvider = frozenProvider
        self.fallbackProvider = fallbackProvider
    }

    public func captureInteractive() async throws -> CapturedImage? {
        try await captureInteractive(excludeOwnApp: false)
    }

    public func captureInteractive(excludeOwnApp: Bool) async throws -> CapturedImage? {
        let freezeOn = await MainActor.run { isFreezeEnabled() }
        if freezeOn && hasScreenPermission() {
            do {
                return try await frozenProvider.captureInteractive(excludeOwnApp: excludeOwnApp)
            } catch {
                DiagnosticSessionStore.shared.record(
                    level: .warning,
                    domain: .captureAndPermissions,
                    source: "SmartScreenCaptureProvider",
                    message: "Frozen capture failed; falling back to system screencapture",
                    detail: error.localizedDescription
                )
                // Fall back silently to native screencapture if SCK is temporarily unavailable.
                return try await fallbackProvider.captureInteractive(excludeOwnApp: excludeOwnApp)
            }
        }
        return try await fallbackProvider.captureInteractive(excludeOwnApp: excludeOwnApp)
    }
}
