import AppKit
import LocalOCRCore
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class StatusPopupPanel: ResizablePopupPanel {}

@MainActor
final class StatusBarController: NSObject {
    private let coordinator: OCRCoordinator
    private let batchManager: BatchOCRManager
    private let subtitleManager: SubtitleManager
    private let mlxManager: MLXServerManager
    private let colorPickerService: ScreenColorPickerService
    private let meetingRecorder: MeetingRecorderService
    private let settings: AppSettings
    private let hotKeyManager: HotKeyManager
    private let recordingMark: RecordingMark
    private let uiState: UIInteractionState
    private let updateChecker: ModelUpdateChecker
    private let appUpdater: AppUpdateManager
    private let lanProxy: LANProxyServer
    private let jobWatcher: JobWatcher
    private let popoverNotices: () -> [PopoverNotice]
    private let checkForAppUpdates: () -> Void
    private let toggleLANService: () -> Void
    private let openJobWindow: (LongJob) -> Void
    private let openMainWindow: () -> Void
    private let openBatchWindow: () -> Void
    private let openSubtitleWindow: () -> Void
    private let openMeetingTab: () -> Void
    private let openConvertTab: () -> Void
    private let openSettings: () -> Void
    private let openPopoverCustomizer: () -> Void
    private let openOnboarding: () -> Void
    private let onStartColorPicker: () -> Void
    private let onStartScrollCapture: () -> Void
    private let onDroppedURLs: ([URL]) -> Void

    private let statusItem: NSStatusItem
    private var popupPanel: StatusPopupPanel?
    private var hostingView: NSHostingView<StatusPopoverView>?
    private var dropOverlay: StatusDropOverlayView?
    private var refiningPulseTimer: Timer?
    private var spinnerPhase: Double = 0
    private var shownSymbol: String?
    private var dragHintMode: DragHintMode = .none
    private var isPopupVisible = false
    private var lastHiddenAt: CFAbsoluteTime = 0
    private var suppressCompletedBadges = false
    private var lastCompletionSignature: String?
    private var completionResetTask: Task<Void, Never>?

    private enum DragHintMode {
        case none
        case batchOCR
        case subtitle
    }

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?

    init(
        coordinator: OCRCoordinator,
        batchManager: BatchOCRManager,
        subtitleManager: SubtitleManager,
        mlxManager: MLXServerManager,
        colorPickerService: ScreenColorPickerService,
        meetingRecorder: MeetingRecorderService,
        settings: AppSettings,
        hotKeyManager: HotKeyManager,
        uiState: UIInteractionState,
        updateChecker: ModelUpdateChecker,
        appUpdater: AppUpdateManager,
        lanProxy: LANProxyServer,
        jobWatcher: JobWatcher,
        popoverNotices: @escaping () -> [PopoverNotice],
        checkForAppUpdates: @escaping () -> Void,
        toggleLANService: @escaping () -> Void,
        openJobWindow: @escaping (LongJob) -> Void,
        openMainWindow: @escaping () -> Void,
        openBatchWindow: @escaping () -> Void,
        openSubtitleWindow: @escaping () -> Void,
        openMeetingTab: @escaping () -> Void,
        openConvertTab: @escaping () -> Void = {},
        openSettings: @escaping () -> Void,
        openPopoverCustomizer: @escaping () -> Void,
        openOnboarding: @escaping () -> Void,
        onStartColorPicker: @escaping () -> Void,
        onStartScrollCapture: @escaping () -> Void,
        onDroppedURLs: @escaping ([URL]) -> Void
    ) {
        self.coordinator = coordinator
        self.batchManager = batchManager
        self.subtitleManager = subtitleManager
        self.mlxManager = mlxManager
        self.colorPickerService = colorPickerService
        self.meetingRecorder = meetingRecorder
        self.settings = settings
        self.hotKeyManager = hotKeyManager
        self.uiState = uiState
        self.updateChecker = updateChecker
        self.appUpdater = appUpdater
        self.lanProxy = lanProxy
        self.jobWatcher = jobWatcher
        self.popoverNotices = popoverNotices
        self.checkForAppUpdates = checkForAppUpdates
        self.toggleLANService = toggleLANService
        self.openJobWindow = openJobWindow
        self.openMainWindow = openMainWindow
        self.openBatchWindow = openBatchWindow
        self.openSubtitleWindow = openSubtitleWindow
        self.openMeetingTab = openMeetingTab
        self.openConvertTab = openConvertTab
        self.openSettings = openSettings
        self.openPopoverCustomizer = openPopoverCustomizer
        self.openOnboarding = openOnboarding
        self.onStartColorPicker = onStartColorPicker
        self.onStartScrollCapture = onStartScrollCapture
        self.onDroppedURLs = onDroppedURLs
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.recordingMark = RecordingMark(button: statusItem.button, recorder: meetingRecorder, settings: settings)
        super.init()

        self.recordingMark.onRecordingStateChanged = { [weak self] _ in
            guard let self else { return }
            self.update(for: self.coordinator.status)
        }
        configureStatusButton()
        configurePopupPanel()
    }

    func update(for status: OCRStatus) {
        stopPulseTimer()
        guard let button = statusItem.button else { return }

        let lang = settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

        switch dragHintMode {
        case .subtitle:
            applySymbol("captions.bubble.fill", title: t("字幕", "SUB"), tooltip: t("松开立即生成字幕", "Release to generate subtitles"), to: button)
            return
        case .batchOCR:
            applySymbol("arrow.down.doc.fill", title: t("批量", "OCR"), tooltip: t("松开即可打开批量 OCR 窗口", "Release to open Batch OCR"), to: button)
            return
        case .none:
            break
        }

        if case .running(let sub) = subtitleManager.jobState {
            clearTransientCompletionSuppression()
            let badge = sub.totalFiles > 1
                ? "\(sub.completedFiles + 1)/\(sub.totalFiles) \(sub.overallPercent)%"
                : "\(sub.overallPercent)%"
            applyRenderedImage(
                StatusBarProgressRenderer.renderProgressPie(progress: Double(sub.overallPercent) / 100.0),
                title: badge,
                tooltip: "\(sub.stage) · \(sub.currentFile) (\(sub.overallPercent)%)",
                to: button
            )
            return
        }

        if batchManager.jobState.isRunning {
            clearTransientCompletionSuppression()
        }

        if meetingRecorder.state.isRecording, case .idle = status, !batchManager.jobState.isRunning {
            applyBrandIcon(
                title: "",
                tooltip: t("正在录制会议 (\(meetingRecorder.formattedElapsed))", "Recording meeting (\(meetingRecorder.formattedElapsed))"),
                to: button
            )
            return
        }

        if !batchManager.jobState.isRunning, case .idle = status, let failure = jobWatcher.firstUnseenFailure {
            let name = failure.job.title(lang)
            applySymbol("exclamationmark.triangle.fill", title: t("失败", "Failed"), tooltip: t("\(name)失败：\(failure.message)", "\(name) failed: \(failure.message)"), to: button)
            return
        }

        switch batchManager.jobState {
        case .starting:
            applySpinnerFrame(title: t("批量…", "OCR…"), tooltip: t("正在启动批量 OCR…", "Starting Batch OCR…"), to: button)
            startSpinnerTimer(title: t("批量…", "OCR…"), tooltip: t("正在启动批量 OCR…", "Starting Batch OCR…"))
            return
        case .running(let p):
            let badge = p.totalPages > 1 ? "\(p.currentPage)/\(p.totalPages)" : "\(p.overallPercent)%"
            applyRenderedImage(
                StatusBarProgressRenderer.renderProgressPie(progress: Double(p.overallPercent) / 100.0),
                title: badge,
                tooltip: "\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages) · \(p.overallPercent)%)",
                to: button
            )
            return
        case .completed(let completed, let total, let elapsed, _, _, _):
            if case .idle = status {
                let sig = "batch-\(completed)-\(total)-\(Int(elapsed * 10))"
                if sig != lastCompletionSignature {
                    lastCompletionSignature = sig
                    suppressCompletedBadges = false
                    scheduleCompletionBadgeReset()
                }
                if !suppressCompletedBadges {
                    if completed == 0 && total > 0 {
                        applySymbol("exclamationmark.triangle.fill", title: t("失败", "Failed"), tooltip: t("批量 OCR 失败 (0/\(total))", "Batch OCR failed (0/\(total))"), to: button)
                    } else {
                        applySymbol("checkmark.circle.fill", title: "\(completed)/\(total)", tooltip: t("批量 OCR 已完成 (\(completed)/\(total))", "Batch OCR completed (\(completed)/\(total))"), to: button)
                    }
                    return
                }
            }
        default:
            break
        }

        if case .completed(let completed, let total, let elapsed, _) = subtitleManager.jobState, case .idle = status {
            let sig = "sub-\(completed)-\(total)-\(Int(elapsed * 10))"
            if sig != lastCompletionSignature {
                lastCompletionSignature = sig
                suppressCompletedBadges = false
                scheduleCompletionBadgeReset()
            }
            if !suppressCompletedBadges {
                if completed == 0 && total > 0 {
                    applySymbol("exclamationmark.triangle.fill", title: t("失败", "Failed"), tooltip: t("视频字幕失败 (0/\(total))", "Subtitles failed (0/\(total))"), to: button)
                } else {
                    applySymbol("checkmark.circle.fill", title: "SRT", tooltip: t("视频字幕已完成 (\(completed)/\(total))", "Subtitles completed (\(completed)/\(total))"), to: button)
                }
                return
            }
        }

        switch status {
        case .idle:
            applyBrandIcon(title: "", tooltip: t("Picktype · 截屏识别和翻译（\(settings.activeHotKeyLabel)）", "Picktype · Capture, recognise & translate (\(settings.activeHotKeyLabel))"), to: button)
        case .capturing:
            applySymbol("crop", title: "", tooltip: t("正在框选截图…", "Selecting capture region…"), to: button)
        case .analyzingVision:
            let tip = t("正在识别…", "Recognizing…")
            applySpinnerFrame(title: "OCR", tooltip: tip, to: button)
            startSpinnerTimer(title: "OCR", tooltip: tip)
        case .visionCopiedRefiningMLX:
            let tip = t("已复制文字，正在精识别…", "Text copied; refining…")
            applySpinnerFrame(title: "MLX", tooltip: tip, to: button)
            startSpinnerTimer(title: "MLX", tooltip: tip)
        case .completedVision(let ms, _, _):
            applySymbol("checkmark.circle.fill", title: "V", tooltip: t("已复制纯文本 · Vision (\(ms) ms)", "Copied text · Vision (\(ms) ms)"), to: button)
        case .completedMLX(let sec, _, let isMarkdown, _, _):
            let symbol = isMarkdown ? "doc.richtext.fill" : "checkmark.seal.fill"
            let tag = isMarkdown ? "MD" : "MLX"
            let tip = isMarkdown
                ? t(String(format: "最终 Markdown 已覆盖剪贴板 · MLX (%.2fs)", sec), String(format: "Updated clipboard with Markdown · MLX (%.2fs)", sec))
                : t(String(format: "MLX 识别完成并已复制 (%.2fs)", sec), String(format: "MLX OCR completed & copied (%.2fs)", sec))
            applySymbol(symbol, title: tag, tooltip: tip, to: button)
        case .fallbackVision:
            applySymbol("exclamationmark.triangle.fill", title: "V", tooltip: t("精识别失败，保留了第一次的文字", "Refining failed; kept the first result"), to: button)
        case .emptyCapture:
            applySymbol("text.viewfinder", title: t("空", "0"), tooltip: t("未识别到文本", "No text detected"), to: button)
        case .error(let msg):
            applySymbol("exclamationmark.triangle.fill", title: "", tooltip: "\(t("识别失败", "OCR failed")): \(msg)", to: button)
        }
    }

    private func configurePopupPanel() {
        let panel = StatusPopupPanel(
            contentRect: NSRect(x: 0, y: 0, width: 372, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.configureResizableDefaults(
            min: NSSize(width: 280, height: 280),
            max: NSSize(width: 700, height: 780)
        )
        panel.onUserResized = { [weak self] size in
            guard let self else { return }
            self.settings.popoverCustomWidth = Double(size.width)
            self.settings.popoverCustomHeight = Double(size.height)
        }

        let root = makePopoverView()
        let hosting = NSHostingView(rootView: root)
        hosting.frame = panel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        self.hostingView = hosting
        self.popupPanel = panel
    }

    private func makePopoverView() -> StatusPopoverView {
        StatusPopoverView(
            coordinator: coordinator,
            batchManager: batchManager,
            subtitleManager: subtitleManager,
            mlxManager: mlxManager,
            colorPickerService: colorPickerService,
            meetingRecorder: meetingRecorder,
            settings: settings,
            updateChecker: updateChecker,
            uiState: uiState,
            notices: { [weak self] in
                (self?.popoverNotices() ?? []).map { notice in
                    PopoverNotice(id: notice.id, symbol: notice.symbol, text: notice.text, tone: notice.tone) { [weak self] in
                        self?.hidePopup()
                        notice.open()
                    }
                }
            },
            closePopover: { [weak self] in self?.hidePopup() },
            closePopoverImmediately: { [weak self] in self?.hidePopupImmediately() },
            openUploadBatch: { [weak self] in
                self?.hidePopup()
                self?.pickFilesForBatch()
            },
            openUploadSubtitle: { [weak self] in
                self?.hidePopup()
                self?.pickMediaForSubtitle()
            },
            openBatchWindow: { [weak self] in
                self?.hidePopup()
                self?.openBatchWindow()
            },
            openSubtitleWindow: { [weak self] in
                self?.hidePopup()
                self?.openSubtitleWindow()
            },
            openMeetingTab: { [weak self] in
                self?.hidePopup()
                self?.openMeetingTab()
            },
            openConvertTab: { [weak self] in
                self?.hidePopup()
                self?.openConvertTab()
            },
            openMainWindow: { [weak self] in
                self?.hidePopup()
                self?.openMainWindow()
            },
            openSettings: { [weak self] in
                self?.hidePopup()
                self?.openSettings()
            },
            onStartColorPicker: { [weak self] in
                self?.hidePopupImmediately()
                self?.onStartColorPicker()
            },
            onStartScrollCapture: { [weak self] in
                self?.hidePopupImmediately()
                self?.onStartScrollCapture()
            },
            onDroppedURLs: { [weak self] urls in
                self?.hidePopup()
                self?.onDroppedURLs(urls)
            },
            onLayoutModeChanged: { [weak self] in
                self?.resizeVisiblePopupIfNeeded()
            }
        )
    }

    func syncAppearance() {
        popupPanel?.appearance = settings.appAppearanceMode.nsAppearance
        uiState.parallaxStore.hoverStyle = settings.buttonHoverStyle
    }

    func syncPopoverSizeFromSettings() {
        guard isPopupVisible, let panel = popupPanel, !panel.isActivelyResizing else { return }
        let target = resolvedPopupSize()
        var frame = panel.frame
        let dy = target.height - frame.height
        frame.origin.y -= dy
        frame.size = target
        panel.setFrame(frame, display: true)
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

        let overlay = StatusDropOverlayView(frame: button.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onLeftClick = { [weak self] in
            self?.togglePopup()
        }
        overlay.onRightClick = { [weak self] in
            self?.showContextMenu()
        }
        overlay.onDragEntered = { [weak self] urls in
            guard let self else { return }
            let hasSubInput = urls.contains { SubtitleManager.supportedAllInputExtensions.contains($0.pathExtension.lowercased()) }
            self.dragHintMode = hasSubInput ? .subtitle : .batchOCR
            self.update(for: self.coordinator.status)
            if hasSubInput {
                self.openSubtitleWindow()
            } else {
                self.openBatchWindow()
            }
        }
        overlay.onDragExited = { [weak self] in
            guard let self else { return }
            self.dragHintMode = .none
            self.update(for: self.coordinator.status)
        }
        overlay.onURLsDropped = { [weak self] urls in
            guard let self else { return }
            self.dragHintMode = .none
            self.update(for: self.coordinator.status)
            self.onDroppedURLs(urls)
        }
        button.addSubview(overlay)
        dropOverlay = overlay
    }

    private func togglePopup() {
        if isPopupVisible {
            hidePopup()
            return
        }
        // Guard against globalMouseMonitor + mouseDown double-trigger within 0.25s
        if CFAbsoluteTimeGetCurrent() - lastHiddenAt < 0.25 {
            return
        }
        showPopup()
    }

    private func resolvedPopupSize() -> NSSize {
        let minW: CGFloat = 280
        let maxW: CGFloat = 700
        let minH: CGFloat = 280
        let maxH: CGFloat = 760

        if settings.popoverCustomWidth > 100 && settings.popoverCustomHeight > 100 {
            let w = max(minW, min(maxW, CGFloat(settings.popoverCustomWidth)))
            let h = max(minH, min(maxH, CGFloat(settings.popoverCustomHeight)))
            return NSSize(width: w, height: h)
        }

        let hasResult = coordinator.latestItem != nil
        let showSplit = hasResult && (settings.autoTranslateScreenshot || coordinator.latestItem?.translatedText != nil || coordinator.latestItem?.isTranslating == true || coordinator.latestItem?.translationError != nil)
        let defaultW: CGFloat = showSplit ? 540 : 368
        let widgetCount = max(2, settings.popoverWidgets.count)
        let estimatedH: CGFloat = min(maxH, max(minH, CGFloat(160 + widgetCount * 52 + (hasResult ? 150 : 0))))
        return NSSize(width: defaultW, height: estimatedH)
    }

    private func resizeVisiblePopupIfNeeded() {
        guard isPopupVisible,
              let panel = popupPanel,
              !panel.isActivelyResizing,
              let button = statusItem.button,
              let btnWindow = button.window else { return }

        // Do not snap back if user manually resized
        if settings.popoverCustomWidth > 100 && settings.popoverCustomHeight > 100 {
            return
        }

        let target = resolvedPopupSize()
        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = btnWindow.convertToScreen(buttonRectInWindow)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = buttonRectOnScreen.midX - target.width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - target.width - 8, x))
        let y = buttonRectOnScreen.minY - target.height - 6
        let nextFrame = NSRect(x: x, y: max(screenFrame.minY + 6, y), width: target.width, height: target.height)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(nextFrame, display: true)
        }
    }

    private func showPopup() {
        guard let panel = popupPanel, let button = statusItem.button, let btnWindow = button.window else { return }
        uiState.hoveredID = nil
        uiState.parallaxStore.clearAll()
        uiState.parallaxStore.hoverStyle = settings.buttonHoverStyle
        panel.appearance = settings.appAppearanceMode.nsAppearance

        if let hostingView {
            hostingView.rootView = makePopoverView()
        }

        let size = resolvedPopupSize()
        panel.setContentSize(size)

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = btnWindow.convertToScreen(buttonRectInWindow)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = buttonRectOnScreen.midX - size.width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - size.width - 8, x))
        let clampedHeight = min(size.height, max(280, buttonRectOnScreen.minY - screenFrame.minY - 12))
        let targetY = buttonRectOnScreen.minY - clampedHeight - 6
        let startFrame = NSRect(x: x, y: targetY + 8, width: size.width, height: clampedHeight)
        let finalFrame = NSRect(x: x, y: targetY, width: size.width, height: clampedHeight)

        panel.setFrame(startFrame, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        isPopupVisible = true
        installDismissMonitors()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.19
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(finalFrame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func hidePopupImmediately() {
        guard isPopupVisible, let panel = popupPanel else { return }
        isPopupVisible = false
        lastHiddenAt = CFAbsoluteTimeGetCurrent()
        uiState.hoveredID = nil
        uiState.parallaxStore.clearAll()
        removeDismissMonitors()
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    func hidePopup() {
        guard isPopupVisible, let panel = popupPanel else { return }
        isPopupVisible = false
        lastHiddenAt = CFAbsoluteTimeGetCurrent()
        uiState.hoveredID = nil
        uiState.parallaxStore.clearAll()
        removeDismissMonitors()

        var endFrame = panel.frame
        endFrame.origin.y += 6

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(endFrame, display: true)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                if self?.isPopupVisible == false {
                    self?.popupPanel?.orderOut(nil)
                }
            }
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPopupVisible else { return }
                // Let the status button's own mouseDown handle clicks inside the status item!
                if let btnFrame = self.statusItem.button?.window?.frame.insetBy(dx: -2, dy: -2),
                   btnFrame.contains(NSEvent.mouseLocation) {
                    return
                }
                self.hidePopup()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isPopupVisible else { return event }
            if event.window !== self.popupPanel && event.window !== self.statusItem.button?.window {
                self.hidePopup()
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isPopupVisible else { return event }
            if event.keyCode == 53 {
                self.hidePopup()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func pickFilesForBatch() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("选择要批量 OCR 的文件或文件夹", "Choose files or folders for batch OCR")
        panel.prompt = L10n.now("加入批量识别", "Add to Batch")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.pdf, .image, .zip]
        if let cbzType = UTType(filenameExtension: "cbz") {
            types.append(cbzType)
        }
        panel.allowedContentTypes = types
        NSApp.activate(ignoringOtherApps: true)

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            batchManager.addInputs(panel.urls)
            openBatchWindow()
        }
    }

    private func pickMediaForSubtitle() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("选择视频、音频或字幕文件 (.srt/.ass/.vtt)", "Choose video, audio or subtitle files (.srt/.ass/.vtt)")
        panel.prompt = L10n.now("开始生成/翻译", "Start")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.movie, .audio, .mpeg4Movie, .quickTimeMovie, .text]
        for ext in ["srt", "ass", "vtt"] {
            if let ut = UTType(filenameExtension: ext) { types.append(ut) }
        }
        panel.allowedContentTypes = types
        NSApp.activate(ignoringOtherApps: true)

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            subtitleManager.addInputs(panel.urls, autoStart: settings.subtitleAutoStartOnDrop)
            openSubtitleWindow()
        }
    }

    private func showContextMenu() {
        hidePopup()
        let lang = settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        let menu = NSMenu()
        let captureItem = NSMenuItem(title: t("截屏识别", "Capture Screen"), action: #selector(triggerCapture), keyEquivalent: "")
        captureItem.showGlobalShortcut(hotKeyManager.binding(for: .screenshotOCR))
        captureItem.target = self
        if let failure = jobWatcher.firstUnseenFailure {
            let name = failure.job.title(lang)
            let failedItem = NSMenuItem(title: t("\(name)失败，查看原因…", "\(name) failed. Show Why…"), action: #selector(triggerShowFailedJob), keyEquivalent: "")
            failedItem.target = self
            menu.addItem(failedItem)
            menu.addItem(.separator())
        }
        menu.addItem(captureItem)

        let scrollItem = NSMenuItem(title: t("滚动长截屏", "Scrolling Screenshot"), action: #selector(triggerScrollCapture), keyEquivalent: "")
        scrollItem.showGlobalShortcut(hotKeyManager.binding(for: .scrollCapture))
        scrollItem.target = self
        menu.addItem(scrollItem)

        let colorItem = NSMenuItem(title: t("屏幕取色器", "Color Picker"), action: #selector(triggerColorPicker), keyEquivalent: "")
        colorItem.showGlobalShortcut(hotKeyManager.binding(for: .colorPicker))
        colorItem.target = self
        menu.addItem(colorItem)

        menu.addItem(.separator())

        let uploadItem = NSMenuItem(title: t("上传文件 / 批量 OCR…", "Upload / Batch OCR…"), action: #selector(triggerUploadBatch), keyEquivalent: "")
        uploadItem.target = self
        menu.addItem(uploadItem)

        let subtitleItem = NSMenuItem(title: t("视频生成字幕…", "Video Subtitles…"), action: #selector(triggerUploadSubtitle), keyEquivalent: "")
        subtitleItem.target = self
        menu.addItem(subtitleItem)

        menu.autoenablesItems = false
        let meetingItem = NSMenuItem(title: meetingRecorder.menuTitle(lang, withElapsed: true), action: #selector(triggerToggleMeetingRecording), keyEquivalent: "")
        meetingItem.showGlobalShortcut(hotKeyManager.binding(for: .meetingRecording))
        meetingItem.isEnabled = meetingRecorder.canToggle
        meetingItem.target = self
        menu.addItem(meetingItem)

        let openItem = NSMenuItem(title: t("打开主窗口", "Open Main Window"), action: #selector(triggerOpenMain), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let convertItem = NSMenuItem(title: t("格式转换…", "Convert Media…"), action: #selector(triggerConvertMedia), keyEquivalent: "")
        convertItem.target = self
        menu.addItem(convertItem)

        if mlxManager.status.isWarm {
            let unloadItem = NSMenuItem(title: t("释放模型内存", "Unload models"), action: #selector(triggerUnloadMLX), keyEquivalent: "")
            unloadItem.target = self
            menu.addItem(unloadItem)
        }

        menu.addItem(.separator())

        let copySourceItem = NSMenuItem(title: t("复制最新原文", "Copy Latest Source"), action: #selector(triggerCopyLatestSource), keyEquivalent: "")
        copySourceItem.target = self
        copySourceItem.isEnabled = coordinator.latestItem?.currentText.isEmpty == false
        menu.addItem(copySourceItem)

        let copyTranslationItem = NSMenuItem(title: t("复制最新译文", "Copy Latest Translation"), action: #selector(triggerCopyLatestTranslation), keyEquivalent: "")
        copyTranslationItem.target = self
        copyTranslationItem.isEnabled = coordinator.latestItem?.translatedText?.isEmpty == false
        menu.addItem(copyTranslationItem)

        let lanItem = NSMenuItem(title: t("局域网服务", "LAN Service"), action: #selector(triggerToggleLAN), keyEquivalent: "")
        lanItem.target = self
        lanItem.state = lanProxy.isRunning ? .on : (settings.lanWebEnabled ? .mixed : .off)
        menu.addItem(lanItem)

        menu.addItem(.separator())

        let customizeItem = NSMenuItem(title: t("自定义弹窗组件…", "Customize Popover Layout…"), action: #selector(triggerCustomizePopover), keyEquivalent: "")
        customizeItem.target = self
        menu.addItem(customizeItem)

        let onboardingItem = NSMenuItem(title: t("权限与持久化签名引导…", "Setup & Persistent Signing…"), action: #selector(triggerOnboarding), keyEquivalent: "")
        onboardingItem.target = self
        menu.addItem(onboardingItem)

        let settingsItem = NSMenuItem(title: t("设置…", "Settings…"), action: #selector(triggerSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(title: appUpdater.state.hint(lang).map { "\($0)…" } ?? t("检查应用更新…", "Check for App Updates…"), action: #selector(triggerCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let quitItem = NSMenuItem(title: t("退出 Picktype", "Quit Picktype"), action: #selector(triggerQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func triggerCapture() {
        hotKeyManager.runFromMenu(.screenshotOCR) { coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false) }
    }

    @objc private func triggerScrollCapture() {
        hotKeyManager.runFromMenu(.scrollCapture) { onStartScrollCapture() }
    }

    @objc private func triggerColorPicker() {
        hotKeyManager.runFromMenu(.colorPicker) { onStartColorPicker() }
    }

    @objc private func triggerUploadBatch() {
        pickFilesForBatch()
    }

    @objc private func triggerUploadSubtitle() {
        pickMediaForSubtitle()
    }

    @objc private func triggerToggleMeetingRecording() {
        hotKeyManager.runFromMenu(.meetingRecording) { meetingRecorder.toggleRecording(settings: settings) }
    }

    @objc private func triggerShowFailedJob() {
        if let job = jobWatcher.firstUnseenFailure?.job { openJobWindow(job) }
    }

    @objc private func triggerCopyLatestSource() {
        if let item = coordinator.latestItem { coordinator.copy(itemID: item.id, format: item.activeFormat) }
    }

    @objc private func triggerCopyLatestTranslation() {
        if let id = coordinator.latestItem?.id { coordinator.copyTranslation(itemID: id) }
    }

    @objc private func triggerToggleLAN() {
        toggleLANService()
    }

    @objc private func triggerCheckForUpdates() {
        checkForAppUpdates()
    }

    @objc private func triggerOpenMain() {
        openMainWindow()
    }

    @objc private func triggerConvertMedia() {
        openConvertTab()
    }

    @objc private func triggerUnloadMLX() {
        coordinator.unloadMLXMemory()
    }

    @objc private func triggerCustomizePopover() {
        openPopoverCustomizer()
    }

    @objc private func triggerOnboarding() {
        openOnboarding()
    }

    @objc private func triggerSettings() {
        openSettings()
    }

    @objc private func triggerQuit() {
        NSApp.terminate(nil)
    }

    private func startSpinnerTimer(title: String, tooltip: String) {
        refiningPulseTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let button = self.statusItem.button else { return }
                self.spinnerPhase = (self.spinnerPhase + 0.085).truncatingRemainder(dividingBy: 1.0)
                self.applySpinnerFrame(title: title, tooltip: tooltip, to: button)
            }
        }
    }

    private func applySpinnerFrame(title: String, tooltip: String, to button: NSStatusBarButton) {
        let img = StatusBarProgressRenderer.renderProcessingSpinner(phase: spinnerPhase)
        applyRenderedImage(img, title: title, tooltip: tooltip, to: button)
    }

    private func applyRenderedImage(_ image: NSImage, title: String, tooltip: String, to button: NSStatusBarButton) {
        button.image = image
        shownSymbol = nil
        let formattedTitle = title.isEmpty ? "" : " \(title)"
        if button.title != formattedTitle {
            button.title = formattedTitle
        }
        if button.toolTip != tooltip {
            button.toolTip = tooltip
            recordingMark.label = tooltip
        }
    }

    private func stopPulseTimer() {
        refiningPulseTimer?.invalidate()
        refiningPulseTimer = nil
    }

    private func clearTransientCompletionSuppression() {
        completionResetTask?.cancel()
        completionResetTask = nil
        suppressCompletedBadges = false
        lastCompletionSignature = nil
    }

    private func scheduleCompletionBadgeReset() {
        completionResetTask?.cancel()
        completionResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, !Task.isCancelled else { return }
            self.suppressCompletedBadges = true
            self.update(for: self.coordinator.status)
        }
    }

    private func applyBrandIcon(title: String, tooltip: String, to button: NSStatusBarButton) {
        if shownSymbol != "picktype.brand" {
            shownSymbol = "picktype.brand"
            button.image = PicktypeMenuBarIcon.renderTemplateImage(size: 16)
        }
        let formattedTitle = title.isEmpty ? "" : " \(title)"
        if button.title != formattedTitle {
            button.title = formattedTitle
        }
        if button.toolTip != tooltip {
            button.toolTip = tooltip
            recordingMark.label = tooltip
        }
    }

    private func applySymbol(_ symbol: String, title: String, tooltip: String, to button: NSStatusBarButton) {
        if shownSymbol != symbol {
            shownSymbol = symbol
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
        }
        let formattedTitle = title.isEmpty ? "" : " \(title)"
        if button.title != formattedTitle {
            button.title = formattedTitle
        }
        if button.toolTip != tooltip {
            button.toolTip = tooltip
            recordingMark.label = tooltip
        }
    }
}

@MainActor
private final class StatusDropOverlayView: NSView {
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onDragEntered: (([URL]) -> Void)?
    var onDragExited: (() -> Void)?
    var onURLsDropped: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            onLeftClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let urls = extractSupportedURLs(from: sender)
        guard !urls.isEmpty else { return [] }
        onDragEntered?(urls)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        !extractSupportedURLs(from: sender).isEmpty ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragExited?()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = extractSupportedURLs(from: sender)
        guard !urls.isEmpty else {
            onDragExited?()
            return false
        }
        onURLsDropped?(urls)
        return true
    }

    private func extractSupportedURLs(from info: any NSDraggingInfo) -> [URL] {
        let classes: [AnyClass] = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: classes, options: options) as? [URL] else {
            return []
        }
        let fm = FileManager.default
        return urls.filter { url in
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return true
            }
            let ext = url.pathExtension.lowercased()
            return OCRCoordinator.supportedDropExtensions.contains(ext)
                || SubtitleManager.supportedAllInputExtensions.contains(ext)
        }
    }
}
