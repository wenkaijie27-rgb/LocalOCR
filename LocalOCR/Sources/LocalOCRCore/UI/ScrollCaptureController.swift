import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Observation
@preconcurrency import ScreenCaptureKit
import SwiftUI

@MainActor
@Observable
public final class ScrollCaptureSessionState {
    public enum Phase: Equatable, Sendable {
        case idle
        case selectingRegion
        case recording
        case reviewing
    }

    public var phase: Phase = .idle
    public var pixelWidth: Int = 0
    public var pixelHeight: Int = 0
    public var frameCount: Int = 0
    public var isTrackingLost: Bool = false
    public var stickyTopDetected: Int = 0
    public var stickyBottomDetected: Int = 0

    public var stitchedPreviewImage: NSImage?
    public var rawStitchedCGImage: CGImage?
    public var croppedPreviewImage: NSImage?

    public var supportsMarkdownOCR: Bool = false
    public var autoOCRWhileScrolling: Bool = true
    public var ocrCompletedChunks: Int = 0
    public var isRunningFinalOCR: Bool = false
    public var mergedMarkdown: String = ""

    public var cropInsets: ScrollCropInsets = .zero
    public var includeShadow: Bool = true
    public var selectedFormats: Set<ScrollExportFormat> = [.png]
    public var outputDirectoryPath: String = ""
    public var saveResultMessage: String?
    public var savedURLs: [URL] = []
    public var errorMessage: String?
    public var hasSavedExport: Bool = false
    public var saveAnimationToken: Int = 0
    public var hasUnsavedChangesAfterExport: Bool = false

    public init() {}

    public func resetForNewSession(settings: AppSettings, supportsMarkdownOCR: Bool) {
        phase = .idle
        pixelWidth = 0
        pixelHeight = 0
        frameCount = 0
        isTrackingLost = false
        stickyTopDetected = 0
        stickyBottomDetected = 0
        stitchedPreviewImage = nil
        rawStitchedCGImage = nil
        croppedPreviewImage = nil
        self.supportsMarkdownOCR = supportsMarkdownOCR
        autoOCRWhileScrolling = settings.scrollCaptureAutoOCR
        ocrCompletedChunks = 0
        isRunningFinalOCR = false
        mergedMarkdown = ""
        cropInsets = .zero
        includeShadow = settings.scrollCaptureIncludeShadow
        var initialFormats = settings.scrollCaptureExportFormats
        if !supportsMarkdownOCR {
            initialFormats.remove(.markdown)
        } else if settings.scrollCaptureAutoOCR {
            initialFormats.insert(.markdown)
        }
        if initialFormats.isEmpty { initialFormats = [.png] }
        selectedFormats = initialFormats
        outputDirectoryPath = settings.scrollCaptureOutputDir
        saveResultMessage = nil
        savedURLs = []
        errorMessage = nil
        hasSavedExport = false
        saveAnimationToken = 0
        hasUnsavedChangesAfterExport = false
    }
}

public typealias ScrollSliceOCRHandler = @Sendable (_ sliceImage: CGImage) async -> String?

private final class ScrollCapturePipeline: @unchecked Sendable {
    let stitchEngine = ScrollStitchEngine()
    let stitchQueue = DispatchQueue(label: "localocr.scrollcapture.stitch", qos: .userInitiated)
    let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    var lastPreviewTime: CFAbsoluteTime = 0
}

@MainActor
public final class ScrollCaptureController {
    public let state = ScrollCaptureSessionState()
    private let settings: AppSettings
    private let streamingOCRHandler: ScrollSliceOCRHandler?

    private let pipeline = ScrollCapturePipeline()

    private var selectionWindows: [ScrollSelectionOverlayWindow] = []
    private var selectionKeyMonitor: Any?
    private var frameBorderWindow: NSWindow?
    private var printerPreviewWindow: NSWindow?
    private var reviewWindow: NSWindow?

    private var activeStream: SCStream?
    private var streamOutput: ScrollStreamOutput?
    private var streamDelegate: ScrollStreamDelegate?
    private var activeScreen: NSScreen?
    private var activeGlobalRect: NSRect = .zero

    private var lastOCRCommittedY: Int = 0
    private var ocrChunks: [ScrollOCRChunk] = []
    private var ocrPendingTasks = 0
    private var isFinishingCapture = false

    public init(settings: AppSettings, streamingOCRHandler: ScrollSliceOCRHandler? = nil) {
        self.settings = settings
        self.streamingOCRHandler = streamingOCRHandler
    }

    public func startScrollCapture() {
        cancelSession()
        state.resetForNewSession(settings: settings, supportsMarkdownOCR: streamingOCRHandler != nil)
        state.phase = .selectingRegion
        presentSelectionOverlays()
    }

    public func resetCurrentRecording() {
        let pipe = self.pipeline
        pipe.stitchQueue.async {
            pipe.stitchEngine.reset()
            pipe.lastPreviewTime = 0
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastOCRCommittedY = 0
            self.ocrChunks.removeAll()
            self.state.pixelWidth = 0
            self.state.pixelHeight = 0
            self.state.frameCount = 0
            self.state.isTrackingLost = false
            self.state.stickyTopDetected = 0
            self.state.stickyBottomDetected = 0
            self.state.ocrCompletedChunks = 0
            self.state.stitchedPreviewImage = nil
        }
    }

    public func cancelSession() {
        Task { await stopSCStreamIfNeeded() }
        closeSelectionOverlays()
        closeWindowSafely(frameBorderWindow)
        frameBorderWindow = nil
        closeWindowSafely(printerPreviewWindow)
        printerPreviewWindow = nil
        let pipe = self.pipeline
        pipe.stitchQueue.async {
            pipe.stitchEngine.reset()
            pipe.lastPreviewTime = 0
        }
        ocrChunks.removeAll()
        lastOCRCommittedY = 0
        ocrPendingTasks = 0
        isFinishingCapture = false
        if state.phase != .reviewing {
            state.phase = .idle
        }
    }

    public func finishRecordingAndOpenReview(optionKeyHeld: Bool) {
        guard state.phase == .recording, !isFinishingCapture else { return }
        isFinishingCapture = true
        if optionKeyHeld {
            state.includeShadow = false
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stopSCStreamIfNeeded()
            self.closeWindowSafely(self.frameBorderWindow)
            self.frameBorderWindow = nil
            self.closeWindowSafely(self.printerPreviewWindow)
            self.printerPreviewWindow = nil

            let pipe = self.pipeline
            let finalCG: CGImage? = await withCheckedContinuation { cont in
                pipe.stitchQueue.async {
                    cont.resume(returning: pipe.stitchEngine.buildStitchedImage())
                }
            }

            self.isFinishingCapture = false
            guard let finalCG else {
                self.state.phase = .idle
                self.state.errorMessage = L10n.t("未能生成长截图图像", "Failed to build stitched image", self.settings.appLanguage)
                SoundFeedbackService.shared.play(.error, enabled: self.settings.playSound)
                return
            }

            self.state.rawStitchedCGImage = finalCG
            self.state.pixelWidth = finalCG.width
            self.state.pixelHeight = finalCG.height
            self.state.stitchedPreviewImage = NSImage(cgImage: finalCG, size: NSSize(width: finalCG.width, height: finalCG.height))
            self.refreshCroppedPreview()
            self.state.phase = .reviewing
            SoundFeedbackService.shared.play(.captureShutter, enabled: self.settings.playSound)

            self.presentReviewWindow()

            if self.state.supportsMarkdownOCR && self.state.autoOCRWhileScrolling {
                await self.finalizeRemainingOCR(fullImage: finalCG)
            }
        }
    }

    public func refreshCroppedPreview() {
        if state.hasSavedExport {
            state.hasUnsavedChangesAfterExport = true
        }
        recomputeMergedMarkdownForCrop()
    }

    public func copyFinalImageToClipboard() {
        guard let raw = state.rawStitchedCGImage,
              let finalCG = ScrollCaptureRenderer.renderFinalImage(
                  from: raw,
                  cropInsets: state.cropInsets,
                  includeShadow: state.includeShadow
              ) else {
            return
        }
        ScrollCaptureRenderer.copyToPasteboard(finalCG)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
        state.saveResultMessage = L10n.t("长图已复制到剪贴板 ✓", "Stitched image copied to clipboard ✓", settings.appLanguage)
    }

    public func copyMarkdownToClipboard() {
        let md = state.mergedMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !md.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(md, forType: .string)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
        state.saveResultMessage = L10n.t("Markdown 文本已复制到剪贴板 ✓", "Markdown text copied to clipboard ✓", settings.appLanguage)
    }

    public func saveSelectedExports() {
        guard let raw = state.rawStitchedCGImage else { return }
        settings.scrollCaptureIncludeShadow = state.includeShadow
        settings.scrollCaptureExportFormats = state.selectedFormats

        var formatsToExport = state.selectedFormats
        if formatsToExport.isEmpty {
            formatsToExport = [.png]
        }
        let outDir = URL(fileURLWithPath: (state.outputDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
        let mdText = state.mergedMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let urls = try ScrollCaptureRenderer.export(
                stitchedImage: raw,
                includeShadow: state.includeShadow,
                cropInsets: state.cropInsets,
                formats: formatsToExport,
                outputDirectory: outDir,
                markdownText: mdText.isEmpty ? nil : mdText
            )
            state.savedURLs = urls
            SoundFeedbackService.shared.play(.ocrComplete, enabled: settings.playSound)
            let names = urls.map(\.lastPathComponent).joined(separator: ", ")
            state.saveResultMessage = L10n.t("已保存：\(names)", "Saved: \(names)", settings.appLanguage)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) {
                state.hasSavedExport = true
                state.hasUnsavedChangesAfterExport = false
                state.saveAnimationToken += 1
            }
        } catch {
            SoundFeedbackService.shared.play(.error, enabled: settings.playSound)
            state.saveResultMessage = L10n.t("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)", settings.appLanguage)
        }
    }

    // MARK: - Phase A: Selection Overlay

    private func presentSelectionOverlays() {
        closeSelectionOverlays()

        for screen in NSScreen.screens {
            let win = ScrollSelectionOverlayWindow(
                screen: screen,
                lang: settings.appLanguage,
                onSelected: { [weak self] globalRect, selectedScreen in
                    self?.closeSelectionOverlays()
                    self?.beginRecording(globalRect: globalRect, on: selectedScreen)
                },
                onCancel: { [weak self] in
                    self?.cancelSession()
                }
            )
            selectionWindows.append(win)
            win.orderFrontRegardless()
        }
        if let firstMouseScreen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }),
           let target = selectionWindows.first(where: { $0.screen == firstMouseScreen }) {
            target.makeKey()
        }
        selectionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.selectionWindows.isEmpty else { return event }
            if event.keyCode == 53 {
                self.cancelSession()
                return nil
            }
            return event
        }
    }

    private func closeWindowSafely(_ window: NSWindow?) {
        guard let window else { return }
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    private func closeSelectionOverlays() {
        if let selectionKeyMonitor {
            NSEvent.removeMonitor(selectionKeyMonitor)
            self.selectionKeyMonitor = nil
        }
        let windowsToClose = selectionWindows
        selectionWindows.removeAll()
        for win in windowsToClose {
            closeWindowSafely(win)
        }
    }

    // MARK: - Phase B: ScreenCaptureKit Stream & Live Printer Preview

    private func beginRecording(globalRect: NSRect, on screen: NSScreen) {
        activeScreen = screen
        activeGlobalRect = globalRect
        let pipe = self.pipeline
        pipe.stitchQueue.async {
            pipe.stitchEngine.reset()
            pipe.lastPreviewTime = 0
        }
        ocrChunks.removeAll()
        lastOCRCommittedY = 0
        ocrPendingTasks = 0
        state.phase = .recording

        presentHollowFrameWindow(for: globalRect)
        presentPrinterPreviewWindow(beside: globalRect, on: screen)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                    throw NSError(domain: "LocalOCR.ScrollCapture", code: 10, userInfo: [NSLocalizedDescriptionKey: "No capture display available"])
                }

                let bundleID = Bundle.main.bundleIdentifier
                let selfPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = content.applications.filter {
                    $0.processID == selfPID || (bundleID != nil && $0.bundleIdentifier == bundleID)
                }

                let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])

                let scale = max(1.0, screen.backingScaleFactor)
                let relX = max(0, globalRect.minX - screen.frame.minX)
                let relY = max(0, screen.frame.maxY - globalRect.maxY)
                let clampedW = max(16.0, min(globalRect.width, max(16.0, screen.frame.width - relX)))
                let clampedH = max(16.0, min(globalRect.height, max(16.0, screen.frame.height - relY)))
                let srcRect = CGRect(x: relX, y: relY, width: clampedW, height: clampedH)

                let cfg = SCStreamConfiguration()
                cfg.sourceRect = srcRect
                cfg.width = max(120, Int((srcRect.width * scale).rounded()) & ~1)
                cfg.height = max(120, Int((srcRect.height * scale).rounded()) & ~1)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 15)
                cfg.queueDepth = 4
                cfg.showsCursor = false
                cfg.pixelFormat = kCVPixelFormatType_32BGRA

                let output = ScrollStreamOutput(ciContext: pipe.ciContext) { [weak self] cgImage in
                    self?.handleIncomingFrame(cgImage, pipeline: pipe)
                }
                let delegate = ScrollStreamDelegate { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self, self.state.phase == .recording, !self.isFinishingCapture else { return }
                        self.cancelSession()
                        self.state.errorMessage = error.localizedDescription
                        SoundFeedbackService.shared.play(.error, enabled: self.settings.playSound)
                    }
                }
                let stream = SCStream(filter: filter, configuration: cfg, delegate: delegate)
                try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: pipe.stitchQueue)
                try await stream.startCapture()

                self.streamDelegate = delegate
                self.streamOutput = output
                self.activeStream = stream
                SoundFeedbackService.shared.play(.captureShutter, enabled: self.settings.playSound)
            } catch {
                self.cancelSession()
                let msg = L10n.t(
                    "长截屏启动失败（请确认已授予屏幕录制权限）：\(error.localizedDescription)",
                    "Scroll capture failed (check Screen Recording permission): \(error.localizedDescription)",
                    self.settings.appLanguage
                )
                self.state.errorMessage = msg
                SoundFeedbackService.shared.play(.error, enabled: self.settings.playSound)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.t("无法启动滚动长截屏", "Cannot Start Scroll Capture", self.settings.appLanguage)
                alert.informativeText = msg
                alert.addButton(withTitle: L10n.t("好的", "OK", self.settings.appLanguage))
                alert.runModal()
            }
        }
    }

    private nonisolated func handleIncomingFrame(_ cgImage: CGImage, pipeline: ScrollCapturePipeline) {
        let update = pipeline.stitchEngine.ingest(frame: cgImage)
        let now = CFAbsoluteTimeGetCurrent()

        switch update {
        case .initialized(let w, let h):
            pipeline.lastPreviewTime = now
            let preview = NSImage(cgImage: cgImage, size: NSSize(width: w, height: h))
            Task { @MainActor [weak self] in
                guard let self, self.state.phase == .recording else { return }
                self.state.pixelWidth = w
                self.state.pixelHeight = h
                self.state.frameCount = 1
                self.state.isTrackingLost = false
                self.state.stitchedPreviewImage = preview
            }
        case .unchanged:
            break
        case .lostTracking:
            Task { @MainActor [weak self] in
                guard let self, self.state.phase == .recording else { return }
                self.state.isTrackingLost = true
            }
        case .appended(_, let totalHeight, let stickyTop, let stickyBottom):
            emitCanvasProgress(
                totalHeight: totalHeight,
                stickyTop: stickyTop,
                stickyBottom: stickyBottom,
                now: now,
                pipeline: pipeline
            )
        case .limitReached(let totalHeight):
            let sticky = pipeline.stitchEngine.stickyInsets
            emitCanvasProgress(
                totalHeight: totalHeight,
                stickyTop: sticky.top,
                stickyBottom: sticky.bottom,
                now: now,
                pipeline: pipeline
            )
        }
    }

    private nonisolated func emitCanvasProgress(
        totalHeight: Int,
        stickyTop: Int,
        stickyBottom: Int,
        now: CFAbsoluteTime,
        pipeline: ScrollCapturePipeline
    ) {
        let width = pipeline.stitchEngine.currentWidth
        var previewImage: NSImage? = nil
        if (now - pipeline.lastPreviewTime) >= 0.16, let full = pipeline.stitchEngine.buildStitchedImage() {
            pipeline.lastPreviewTime = now
            previewImage = NSImage(cgImage: full, size: NSSize(width: full.width, height: full.height))
        }

        Task { @MainActor [weak self] in
            guard let self, self.state.phase == .recording else { return }
            self.state.pixelWidth = width
            self.state.pixelHeight = totalHeight
            self.state.frameCount += 1
            self.state.isTrackingLost = false
            self.state.stickyTopDetected = stickyTop
            self.state.stickyBottomDetected = stickyBottom
            if let previewImage {
                self.state.stitchedPreviewImage = previewImage
            }
            self.maybeScheduleStreamingOCR(totalHeight: totalHeight)
        }
    }

    private func maybeScheduleStreamingOCR(totalHeight: Int) {
        guard state.supportsMarkdownOCR, state.autoOCRWhileScrolling else { return }
        let safeFrontierY = totalHeight - max(120, state.stickyBottomDetected + 80)
        guard safeFrontierY - lastOCRCommittedY >= 900 else { return }

        let sliceStart = max(0, lastOCRCommittedY - 60)
        let sliceEnd = safeFrontierY
        lastOCRCommittedY = sliceEnd

        dispatchOCRSlice(startY: sliceStart, endY: sliceEnd)
    }

    private func dispatchOCRSlice(startY: Int, endY: Int) {
        guard let handler = streamingOCRHandler, endY > startY + 20 else { return }
        ocrPendingTasks += 1
        let pipe = self.pipeline
        pipe.stitchQueue.async { [weak self] in
            guard let sliceCG = pipe.stitchEngine.extractSlice(fromY: startY, toY: endY) else {
                Task { @MainActor [weak self] in
                    self?.ocrPendingTasks = max(0, (self?.ocrPendingTasks ?? 1) - 1)
                }
                return
            }
            Task { @MainActor [weak self] in
                let text = await handler(sliceCG)
                guard let self else { return }
                self.ocrPendingTasks = max(0, self.ocrPendingTasks - 1)
                if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.ocrChunks.append(ScrollOCRChunk(startY: startY, endY: endY, text: text))
                    self.state.ocrCompletedChunks = self.ocrChunks.count
                    self.recomputeMergedMarkdownForCrop()
                }
            }
        }
    }

    private func finalizeRemainingOCR(fullImage: CGImage) async {
        guard let handler = streamingOCRHandler else { return }
        state.isRunningFinalOCR = true
        defer { state.isRunningFinalOCR = false }

        // Wait briefly for in-flight slices
        for _ in 0..<40 where ocrPendingTasks > 0 {
            try? await Task.sleep(for: .milliseconds(100))
        }

        if lastOCRCommittedY < fullImage.height - 20 {
            let startY = max(0, lastOCRCommittedY - 60)
            let endY = fullImage.height
            lastOCRCommittedY = endY
            let rect = CGRect(x: 0, y: startY, width: fullImage.width, height: max(2, endY - startY))
            if let sliceCG = fullImage.cropping(to: rect),
               let text = await handler(sliceCG),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ocrChunks.append(ScrollOCRChunk(startY: startY, endY: endY, text: text))
                state.ocrCompletedChunks = ocrChunks.count
            }
        }
        recomputeMergedMarkdownForCrop()
    }

    private func recomputeMergedMarkdownForCrop() {
        guard !ocrChunks.isEmpty else { return }
        let h = max(1, state.rawStitchedCGImage?.height ?? state.pixelHeight)
        let rect = state.cropInsets.croppedPixelRect(width: max(1, state.pixelWidth), height: h)
        let lo = Int(rect.minY)
        let hi = Int(rect.maxY)
        state.mergedMarkdown = ScrollCaptureRenderer.mergeOCRChunks(ocrChunks, keptPixelRange: lo...max(lo, hi))
    }

    private func stopSCStreamIfNeeded() async {
        if let activeStream {
            self.activeStream = nil
            self.streamOutput = nil
            self.streamDelegate = nil
            try? await activeStream.stopCapture()
        }
    }

    // MARK: - Windows: Hollow Frame, Printer Preview, Review Window

    private func presentHollowFrameWindow(for globalRect: NSRect) {
        let padded = globalRect.insetBy(dx: -4, dy: -4)
        let win = NSWindow(
            contentRect: padded,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .floating
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentView = NSHostingView(rootView: ScrollCaptureBorderView(state: state))
        win.orderFrontRegardless()
        self.frameBorderWindow = win
    }

    private func presentPrinterPreviewWindow(beside rect: NSRect, on screen: NSScreen) {
        let panelW: CGFloat = 290
        let panelH: CGFloat = 430
        let visible = screen.visibleFrame

        let xPos: CGFloat
        if rect.maxX + 16 + panelW <= visible.maxX {
            xPos = rect.maxX + 16
        } else if rect.minX - 16 - panelW >= visible.minX {
            xPos = rect.minX - 16 - panelW
        } else {
            xPos = max(visible.minX + 12, visible.maxX - panelW - 14)
        }
        let yPos = max(visible.minY + 14, min(visible.maxY - panelH - 14, rect.maxY - panelH))

        let panel = NSPanel(
            contentRect: NSRect(x: xPos, y: yPos, width: panelW, height: panelH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ScrollPrinterPreviewView(
            state: state,
            lang: settings.appLanguage,
            onReset: { [weak self] in self?.resetCurrentRecording() },
            onCancel: { [weak self] in self?.cancelSession() },
            onFinish: { [weak self] optionHeld in self?.finishRecordingAndOpenReview(optionKeyHeld: optionHeld) }
        ))
        panel.orderFrontRegardless()
        self.printerPreviewWindow = panel
    }

    private func presentReviewWindow() {
        reviewWindow?.close()
        let winW: CGFloat = 940
        let winH: CGFloat = 680
        let visible = (activeScreen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = NSPoint(x: visible.midX - winW / 2, y: visible.midY - winH / 2)

        let win = NSWindow(
            contentRect: NSRect(origin: origin, size: NSSize(width: winW, height: winH)),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.t("长截屏预览、裁切与导出", "Scroll Capture Preview, Crop & Export", settings.appLanguage)
        win.minSize = NSSize(width: 780, height: 540)
        win.isReleasedWhenClosed = false
        win.contentView = NSHostingView(rootView: ScrollCaptureReviewView(
            state: state,
            settings: settings,
            onCropOrShadowChanged: { [weak self] in self?.refreshCroppedPreview() },
            onCopyImage: { [weak self] in self?.copyFinalImageToClipboard() },
            onCopyMarkdown: { [weak self] in self?.copyMarkdownToClipboard() },
            onSave: { [weak self] in self?.saveSelectedExports() },
            onClose: { [weak self] in
                self?.reviewWindow?.close()
                self?.state.phase = .idle
            }
        ))
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.reviewWindow = win
    }
}

private final class ScrollStreamDelegate: NSObject, SCStreamDelegate, @unchecked Sendable {
    private let onError: @Sendable (any Error) -> Void

    init(onError: @escaping @Sendable (any Error) -> Void) {
        self.onError = onError
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onError(error)
    }
}

private final class ScrollStreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let ciContext: CIContext
    private let onFrame: @Sendable (CGImage) -> Void

    init(ciContext: CIContext, onFrame: @escaping @Sendable (CGImage) -> Void) {
        self.ciContext = ciContext
        self.onFrame = onFrame
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              sampleBuffer.isValid,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cg = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }
        onFrame(cg)
    }
}

// MARK: - Phase A Selection Overlay Window

@MainActor
private final class ScrollSelectionOverlayWindow: NSPanel {
    private let targetScreen: NSScreen

    init(
        screen: NSScreen,
        lang: AppLanguage,
        onSelected: @escaping (NSRect, NSScreen) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.targetScreen = screen
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.level = .screenSaver
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ScrollSelectionCanvasNSView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            lang: lang,
            onCommitLocalRect: { [weak self] localRect in
                guard let self else { return }
                let globalRect = NSRect(
                    x: self.targetScreen.frame.minX + localRect.minX,
                    y: self.targetScreen.frame.minY + localRect.minY,
                    width: localRect.width,
                    height: localRect.height
                )
                onSelected(globalRect, self.targetScreen)
            },
            onCancel: onCancel
        )
        self.contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class ScrollSelectionCanvasNSView: NSView {
    private let lang: AppLanguage
    private let onCommitLocalRect: (NSRect) -> Void
    private let onCancel: () -> Void
    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?
    private var hasFinished = false

    init(frame: NSRect, lang: AppLanguage, onCommitLocalRect: @escaping (NSRect) -> Void, onCancel: @escaping () -> Void) {
        self.lang = lang
        self.onCommitLocalRect = onCommitLocalRect
        self.onCancel = onCancel
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !hasFinished {
            hasFinished = true
            let cancel = onCancel
            Task { @MainActor in cancel() }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !hasFinished else { return }
        hasFinished = true
        let cancel = onCancel
        Task { @MainActor in cancel() }
    }

    override func mouseDown(with event: NSEvent) {
        guard !hasFinished else { return }
        let p = convert(event.locationInWindow, from: nil)
        dragStart = p
        dragCurrent = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !hasFinished else { return }
        dragCurrent = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard !hasFinished else { return }
        dragCurrent = convert(event.locationInWindow, from: nil)
        guard let rect = normalizedRect, rect.width >= 60, rect.height >= 60 else {
            dragStart = nil
            dragCurrent = nil
            needsDisplay = true
            return
        }
        hasFinished = true
        let commit = onCommitLocalRect
        Task { @MainActor in commit(rect) }
    }

    private var normalizedRect: NSRect? {
        guard let s = dragStart, let c = dragCurrent else { return nil }
        return NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()

        if let rect = normalizedRect, rect.width > 4, rect.height > 4 {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSColor.clear.setFill()
            rect.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.systemCyan.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 2.0
            path.stroke()

            let dim = "\(Int(rect.width)) × \(Int(rect.height))" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white,
                .backgroundColor: NSColor.black.withAlphaComponent(0.72),
            ]
            dim.draw(at: NSPoint(x: rect.minX + 6, y: max(8, rect.minY - 22)), withAttributes: attrs)
        } else {
            let hint = L10n.t("请框选要滚动长截屏的区域（按 Esc 取消）", "Drag to select region for Scroll Capture (Esc cancels)", lang) as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let size = hint.size(withAttributes: attrs)
            hint.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

// MARK: - Phase B Hollow Frame & Side Printer Preview

private struct ScrollCaptureBorderView: View {
    @Bindable var state: ScrollCaptureSessionState

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(
                state.isTrackingLost ? Color.orange : Color.green.opacity(0.9),
                style: StrokeStyle(lineWidth: 2.5, dash: state.isTrackingLost ? [6, 4] : [])
            )
            .padding(0)
    }
}

private struct ScrollPrinterPreviewView: View {
    @Bindable var state: ScrollCaptureSessionState
    let lang: AppLanguage
    let onReset: () -> Void
    let onCancel: () -> Void
    let onFinish: (Bool) -> Void

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(state.isTrackingLost ? Color.orange : Color.green)
                        .frame(width: 8, height: 8)
                    Text(
                        state.isTrackingLost
                            ? t("滚动过快，请微幅回滚", "Too fast — scroll back slightly")
                            : t("正在拼接长图…", "Stitching…")
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.isTrackingLost ? Color.orange : Color.primary)
                    Spacer()
                    Text("\(state.pixelWidth)×\(state.pixelHeight)")
                        .font(.caption2.monospaced().weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if state.stickyTopDetected > 0 || state.stickyBottomDetected > 0 || (state.supportsMarkdownOCR && state.ocrCompletedChunks > 0) {
                    HStack(spacing: 8) {
                        if state.stickyTopDetected > 0 || state.stickyBottomDetected > 0 {
                            Text(t("已过滤固定顶/底栏", "Sticky chrome filtered"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.cyan.opacity(0.18), in: Capsule())
                        }
                        if state.supportsMarkdownOCR && state.ocrCompletedChunks > 0 {
                            Text("OCR \(state.ocrCompletedChunks)")
                                .font(.caption2.monospaced().weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.18), in: Capsule())
                        }
                        Spacer()
                    }
                }

                // Live "Printer" rolling viewport
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            if let preview = state.stitchedPreviewImage {
                                Image(nsImage: preview)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text(t("请缓慢向下滚动屏幕区域…", "Slowly scroll downward inside the box…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 210)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("printer-bottom")
                        }
                    }
                    .macOSInnerTextScrollGutter(trailing: 8, indicatorTrailing: 2)
                    .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onChange(of: state.pixelHeight) { _, _ in
                        proxy.scrollTo("printer-bottom", anchor: .bottom)
                    }
                }
                .frame(maxHeight: .infinity)

                HStack(spacing: 8) {
                    Button(t("取消", "Cancel")) {
                        onCancel()
                    }
                    .controlSize(.small)

                    Button(t("重录", "Reset")) {
                        onReset()
                    }
                    .controlSize(.small)

                    Spacer()

                    Button(t("完成并裁切", "Done & Crop")) {
                        let optionHeld = NSEvent.modifierFlags.contains(.option)
                        onFinish(optionHeld)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(state.pixelHeight == 0)
                }

                Text(t("提示：按住 ⌥ Option 点击「完成」可临时去除阴影", "Tip: Hold ⌥ Option on Done to skip drop shadow once"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(width: 286, height: 424)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

// MARK: - Phase C Review, Crop & Multi-Format Export Window

private struct ScrollCaptureReviewView: View {
    @Bindable var state: ScrollCaptureSessionState
    @Bindable var settings: AppSettings
    let onCropOrShadowChanged: () -> Void
    let onCopyImage: () -> Void
    let onCopyMarkdown: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void

    @Namespace private var saveSplitNamespace

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        HStack(spacing: 0) {
            cropCanvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.12))

            Divider().opacity(0.3)

            rightSidebar
                .frame(width: 315)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var cropCanvasArea: some View {
        VStack(spacing: 12) {
            HStack {
                let rect = state.cropInsets.croppedPixelRect(
                    width: max(1, state.pixelWidth),
                    height: max(1, state.pixelHeight)
                )
                Label(
                    t("裁切后尺寸: \(Int(rect.width)) × \(Int(rect.height)) px", "Cropped Size: \(Int(rect.width)) × \(Int(rect.height)) px"),
                    systemImage: "crop"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                Spacer()
                if !state.cropInsets.isZero {
                    Button(t("重置裁切", "Reset Crop")) {
                        state.cropInsets = .zero
                        onCropOrShadowChanged()
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            ScrollView([.vertical]) { // ui-lint: allow image preview, no text column
                ZStack {
                    if let rawImg = state.stitchedPreviewImage {
                        GeometryReader { geo in
                            let w = geo.size.width
                            let h = geo.size.height
                            let topY = h * state.cropInsets.top
                            let botY = h * (1.0 - state.cropInsets.bottom)
                            let leftX = w * state.cropInsets.left
                            let rightX = w * (1.0 - state.cropInsets.right)

                            ZStack(alignment: .topLeading) {
                                Image(nsImage: rawImg)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: state.includeShadow ? 8 : 0, style: .continuous))
                                    .shadow(
                                        color: state.includeShadow ? .black.opacity(0.42) : .clear,
                                        radius: state.includeShadow ? 14 : 0,
                                        y: state.includeShadow ? 6 : 0
                                    )

                                // Shaded masked-out crop margins
                                Color.black.opacity(0.45)
                                    .frame(width: w, height: max(0, topY))
                                Color.black.opacity(0.45)
                                    .frame(width: w, height: max(0, h - botY))
                                    .offset(y: botY)
                                Color.black.opacity(0.45)
                                    .frame(width: max(0, leftX), height: max(0, botY - topY))
                                    .offset(y: topY)
                                Color.black.opacity(0.45)
                                    .frame(width: max(0, w - rightX), height: max(0, botY - topY))
                                    .offset(x: rightX, y: topY)

                                // Active crop outline
                                Rectangle()
                                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                                    .frame(width: max(4, rightX - leftX), height: max(4, botY - topY))
                                    .offset(x: leftX, y: topY)

                                // Draggable Top Handle
                                cropHandlePill(isHorizontal: true)
                                    .position(x: (leftX + rightX) / 2, y: topY)
                                    .gesture(
                                        DragGesture()
                                            .onChanged { val in
                                                let next = min(0.45, max(0.0, val.location.y / max(1, h)))
                                                if next + state.cropInsets.bottom < 0.90 {
                                                    state.cropInsets.top = next
                                                }
                                            }
                                            .onEnded { _ in onCropOrShadowChanged() }
                                    )

                                // Draggable Bottom Handle
                                cropHandlePill(isHorizontal: true)
                                    .position(x: (leftX + rightX) / 2, y: botY)
                                    .gesture(
                                        DragGesture()
                                            .onChanged { val in
                                                let next = min(0.45, max(0.0, 1.0 - val.location.y / max(1, h)))
                                                if state.cropInsets.top + next < 0.90 {
                                                    state.cropInsets.bottom = next
                                                }
                                            }
                                            .onEnded { _ in onCropOrShadowChanged() }
                                    )

                                // Draggable Left Handle
                                cropHandlePill(isHorizontal: false)
                                    .position(x: leftX, y: (topY + botY) / 2)
                                    .gesture(
                                        DragGesture()
                                            .onChanged { val in
                                                let next = min(0.45, max(0.0, val.location.x / max(1, w)))
                                                if next + state.cropInsets.right < 0.90 {
                                                    state.cropInsets.left = next
                                                }
                                            }
                                            .onEnded { _ in onCropOrShadowChanged() }
                                    )

                                // Draggable Right Handle
                                cropHandlePill(isHorizontal: false)
                                    .position(x: rightX, y: (topY + botY) / 2)
                                    .gesture(
                                        DragGesture()
                                            .onChanged { val in
                                                let next = min(0.45, max(0.0, 1.0 - val.location.x / max(1, w)))
                                                if state.cropInsets.left + next < 0.90 {
                                                    state.cropInsets.right = next
                                                }
                                            }
                                            .onEnded { _ in onCropOrShadowChanged() }
                                    )
                            }
                        }
                        .aspectRatio(
                            CGSize(width: max(1, state.pixelWidth), height: max(1, state.pixelHeight)),
                            contentMode: .fit
                        )
                        .frame(maxWidth: 540)
                        .padding(24)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .macOSScrollGutter(leading: 8, trailing: 12, top: 4, bottom: 16)
        }
    }

    private func cropHandlePill(isHorizontal: Bool) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .overlay { Capsule().strokeBorder(Color.white, lineWidth: 1) }
            .frame(width: isHorizontal ? 38 : 10, height: isHorizontal ? 10 : 38)
            .shadow(radius: 3)
    }

    private var rightSidebar: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("视觉效果", "Appearance"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Toggle(t("添加 macOS 原生窗口阴影", "Add Native macOS Drop Shadow"), isOn: $state.includeShadow)
                        .font(.callout)
                        .onChange(of: state.includeShadow) { _, _ in onCropOrShadowChanged() }
                    Text(t("含圆角与立体柔光投影，可直接关闭以输出纯平贴边长图。", "Adds macOS-style rounded corners and drop shadow; toggle off for flat edge-to-edge output."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text(t("导出格式 (可多选)", "Export Formats"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    let formatCases = state.supportsMarkdownOCR ? ScrollExportFormat.allCases : ScrollExportFormat.liteCases
                    ForEach(formatCases) { fmt in
                        let checked = state.selectedFormats.contains(fmt)
                        Button {
                            if checked && state.selectedFormats.count > 1 {
                                state.selectedFormats.remove(fmt)
                            } else {
                                state.selectedFormats.insert(fmt)
                            }
                            if state.hasSavedExport {
                                state.hasUnsavedChangesAfterExport = true
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                                Text(fmt.localizedTitle(lang))
                                    .font(.caption)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text(t("保存目录", "Output Folder"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(state.outputDirectoryPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button(t("更改位置…", "Choose Folder…")) {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            panel.canCreateDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                state.outputDirectoryPath = url.path
                                settings.scrollCaptureOutputDir = url.path
                                if state.hasSavedExport {
                                    state.hasUnsavedChangesAfterExport = true
                                }
                            }
                        }
                        .controlSize(.small)

                        Button(t("打开目录", "Open")) {
                            let url = URL(fileURLWithPath: (state.outputDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
                            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(url)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if state.supportsMarkdownOCR {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(t("流式 OCR Markdown", "Streaming OCR Markdown"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if state.isRunningFinalOCR {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        if state.mergedMarkdown.isEmpty {
                            Text(state.isRunningFinalOCR ? t("正在识别底部尾段…", "Finishing trailing slice…") : t("滚动时已自动开启实时 OCR 分段缓存", "Streaming OCR active during scroll"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            ScrollView {
                                Text(state.mergedMarkdown)
                                    .font(.caption.monospaced())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .macOSInnerTextScrollGutter()
                            .frame(height: 110)

                            Button(t("复制 Markdown 文本", "Copy Markdown Text")) {
                                onCopyMarkdown()
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                VStack(spacing: 8) {
                    Button {
                        onCopyImage()
                    } label: {
                        Label(t("复制长图到剪贴板", "Copy Image to Clipboard"), systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    saveActionMorphBar

                    if let msg = state.saveResultMessage {
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(msg.contains("失败") || msg.contains("failed") ? Color.red : Color.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !state.savedURLs.isEmpty {
                        Button(t("在 Finder 中显示已保存文件", "Reveal Saved in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting(state.savedURLs)
                        }
                        .controlSize(.small)
                    }

                    if !state.hasSavedExport {
                        Button(t("关闭预览", "Close")) {
                            onClose()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .macOSScrollGutter(leading: 14, trailing: 18, top: 14, bottom: 16, indicatorTrailing: 3, indicatorVertical: 6)
    }

    private var saveActionMorphBar: some View {
        GeometryReader { geo in
            let totalW = max(180, geo.size.width)
            let gap: CGFloat = 8
            let doneW = state.hasSavedExport ? max(100, (totalW - gap) * 0.58) : totalW
            let reexportW = max(72, totalW - gap - doneW)

            HStack(spacing: state.hasSavedExport ? gap : 0) {
                if !state.hasSavedExport {
                    Button {
                        onSave()
                    } label: {
                        Label(t("导出并保存所选格式", "Save Selected Formats"), systemImage: "square.and.arrow.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: totalW, height: 36)
                            .background(
                                LinearGradient(
                                    colors: [Color.accentColor, Color.accentColor.opacity(0.84)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .matchedGeometryEffect(id: "scroll-primary-action", in: saveSplitNamespace)
                } else {
                    // Highlighted "Done" button with animated checkmark
                    Button {
                        onClose()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14, weight: .bold))
                                .symbolEffect(.bounce.up, value: state.saveAnimationToken)
                            Text(t("完成", "Done"))
                                .font(.body.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .frame(width: doneW, height: 36)
                        .background(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.38), lineWidth: 1.1)
                        }
                        .shadow(color: Color.accentColor.opacity(0.38), radius: 8, y: 2)
                    }
                    .buttonStyle(.plain)
                    .matchedGeometryEffect(id: "scroll-primary-action", in: saveSplitNamespace)

                    // Neutral gray "Re-export" button for tweaking formats/crop
                    Button {
                        onSave()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                            Text(t("再次导出", "Re-export"))
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.primary.opacity(0.88))
                        .frame(width: reexportW, height: 36)
                        .background(Color.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.9)
                        }
                        .overlay(alignment: .topTrailing) {
                            if state.hasUnsavedChangesAfterExport {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 7, height: 7)
                                    .offset(x: -4, y: 4)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .trailing)
                                .combined(with: .opacity)
                                .combined(with: .scale(scale: 0.86)),
                            removal: .opacity
                        )
                    )
                }
            }
        }
        .frame(height: 36)
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: state.hasSavedExport)
    }
}
