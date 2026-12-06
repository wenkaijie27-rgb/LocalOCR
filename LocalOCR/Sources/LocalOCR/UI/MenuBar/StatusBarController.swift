import AppKit
import LocalOCRCore
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class StatusPopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class StatusBarController: NSObject {
    private let coordinator: OCRCoordinator
    private let batchManager: BatchOCRManager
    private let subtitleManager: SubtitleManager
    private let mlxManager: MLXServerManager
    private let settings: AppSettings
    private let uiState: UIInteractionState
    private let updateChecker: ModelUpdateChecker
    private let openMainWindow: () -> Void
    private let openBatchWindow: () -> Void
    private let openSubtitleWindow: () -> Void
    private let openSettings: () -> Void
    private let onDroppedURLs: ([URL]) -> Void

    private let statusItem: NSStatusItem
    private var popupPanel: StatusPopupPanel?
    private var hostingView: NSHostingView<StatusPopoverView>?
    private var dropOverlay: StatusDropOverlayView?
    private var refiningPulseTimer: Timer?
    private var pulsePhase = false
    private var dragHintMode: DragHintMode = .none
    private var isPopupVisible = false
    private var lastHiddenAt: CFAbsoluteTime = 0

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
        settings: AppSettings,
        uiState: UIInteractionState,
        updateChecker: ModelUpdateChecker,
        openMainWindow: @escaping () -> Void,
        openBatchWindow: @escaping () -> Void,
        openSubtitleWindow: @escaping () -> Void,
        openSettings: @escaping () -> Void,
        onDroppedURLs: @escaping ([URL]) -> Void
    ) {
        self.coordinator = coordinator
        self.batchManager = batchManager
        self.subtitleManager = subtitleManager
        self.mlxManager = mlxManager
        self.settings = settings
        self.uiState = uiState
        self.updateChecker = updateChecker
        self.openMainWindow = openMainWindow
        self.openBatchWindow = openBatchWindow
        self.openSubtitleWindow = openSubtitleWindow
        self.openSettings = openSettings
        self.onDroppedURLs = onDroppedURLs
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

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
            let badge = sub.totalFiles > 1
                ? "\(sub.completedFiles + 1)/\(sub.totalFiles) \(sub.overallPercent)%"
                : "\(sub.overallPercent)%"
            applySymbol(
                "captions.bubble",
                title: badge,
                tooltip: "\(sub.stage) · \(sub.currentFile) (\(sub.overallPercent)%)",
                to: button
            )
            return
        }

        switch batchManager.jobState {
        case .starting:
            applySymbol("doc.text.magnifyingglass", title: t("批量…", "OCR…"), tooltip: t("正在启动批量 OCR…", "Starting Batch OCR…"), to: button)
            return
        case .running(let p):
            let badge = p.totalPages > 1 ? "\(p.currentPage)/\(p.totalPages)" : "\(p.overallPercent)%"
            applySymbol("doc.text.magnifyingglass", title: badge, tooltip: "\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages) · \(p.overallPercent)%)", to: button)
            return
        case .completed(let completed, let total, _, _, _, _):
            if case .idle = status {
                applySymbol("checkmark.circle.fill", title: "\(completed)/\(total)", tooltip: t("批量 OCR 已完成 (\(completed)/\(total))", "Batch OCR completed (\(completed)/\(total))"), to: button)
                return
            }
        default:
            break
        }

        if case .completed(let completed, let total, _, _) = subtitleManager.jobState, case .idle = status {
            applySymbol("checkmark.circle.fill", title: "SRT", tooltip: t("视频字幕已完成 (\(completed)/\(total))", "Subtitles completed (\(completed)/\(total))"), to: button)
            return
        }

        switch status {
        case .idle:
            applySymbol("text.viewfinder", title: "", tooltip: t("LocalOCR · 截屏智能 OCR & 翻译 (\(settings.hotKeyPreset.displayLabel))", "LocalOCR · Screenshot OCR & Translate (\(settings.hotKeyPreset.displayLabel))"), to: button)
        case .capturing:
            applySymbol("crop", title: "", tooltip: t("正在框选截图…", "Selecting capture region…"), to: button)
        case .analyzingVision:
            applySymbol("sparkle.magnifyingglass", title: "", tooltip: t("Apple Vision 极速分析中…", "Analyzing with Apple Vision…"), to: button)
        case .visionCopiedRefiningMLX:
            pulsePhase = false
            applySymbol("bolt.badge.clock", title: "MLX", tooltip: t("Vision 快速文本已复制 · MLX 正在精识别 Markdown…", "Vision text copied · Refining Markdown via MLX…"), to: button)
            startPulseTimer()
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
            applySymbol("exclamationmark.triangle.fill", title: "V", tooltip: t("MLX 异常，已保留 Vision 文本", "MLX unavailable, kept Vision text"), to: button)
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
            settings: settings,
            updateChecker: updateChecker,
            uiState: uiState,
            closePopover: { [weak self] in self?.hidePopup() },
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
            openMainWindow: { [weak self] in
                self?.hidePopup()
                self?.openMainWindow()
            },
            openSettings: { [weak self] in
                self?.hidePopup()
                self?.openSettings()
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

    private func targetPopupWidth() -> CGFloat {
        guard let latest = coordinator.latestItem else { return 372 }
        let showSplit = settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating
        return showSplit ? 620 : 372
    }

    private func resizeVisiblePopupIfNeeded() {
        guard isPopupVisible,
              let panel = popupPanel,
              let hostingView,
              let button = statusItem.button,
              let btnWindow = button.window else { return }

        let targetW = targetPopupWidth()
        hostingView.invalidateIntrinsicContentSize()
        let fitting = hostingView.fittingSize
        let width = max(targetW, fitting.width)
        let height = min(650, max(340, fitting.height))

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = btnWindow.convertToScreen(buttonRectInWindow)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = buttonRectOnScreen.midX - width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - width - 8, x))
        let y = buttonRectOnScreen.minY - height - 6
        let nextFrame = NSRect(x: x, y: y, width: width, height: height)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(nextFrame, display: true)
        }
    }

    private func showPopup() {
        guard let panel = popupPanel, let button = statusItem.button, let btnWindow = button.window else { return }
        uiState.hoveredID = nil

        if let hostingView {
            hostingView.rootView = makePopoverView()
            let fitting = hostingView.fittingSize
            let width = max(targetPopupWidth(), fitting.width)
            let height = min(650, max(340, fitting.height))
            panel.setContentSize(NSSize(width: width, height: height))
        }

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = btnWindow.convertToScreen(buttonRectInWindow)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let panelSize = panel.frame.size
        var x = buttonRectOnScreen.midX - panelSize.width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - panelSize.width - 8, x))
        let targetY = buttonRectOnScreen.minY - panelSize.height - 6
        let startFrame = NSRect(x: x, y: targetY + 8, width: panelSize.width, height: panelSize.height)
        let finalFrame = NSRect(x: x, y: targetY, width: panelSize.width, height: panelSize.height)

        panel.setFrame(startFrame, display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        isPopupVisible = true
        installDismissMonitors()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.19
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(finalFrame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func hidePopup() {
        guard isPopupVisible, let panel = popupPanel else { return }
        isPopupVisible = false
        lastHiddenAt = CFAbsoluteTimeGetCurrent()
        uiState.hoveredID = nil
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
        panel.title = "选择要批量 OCR 的文件或文件夹"
        panel.prompt = "加入批量识别"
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
        panel.title = "选择视频、音频或字幕文件 (.srt/.ass/.vtt)"
        panel.prompt = "开始生成/翻译"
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
        let captureItem = NSMenuItem(title: "\(t("截屏识别", "Capture Screen")) (\(settings.hotKeyPreset.displayLabel))", action: #selector(triggerCapture), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)

        let uploadItem = NSMenuItem(title: t("上传文件 / 批量 OCR…", "Upload / Batch OCR…"), action: #selector(triggerUploadBatch), keyEquivalent: "")
        uploadItem.target = self
        menu.addItem(uploadItem)

        let subtitleItem = NSMenuItem(title: t("视频生成字幕…", "Video Subtitles…"), action: #selector(triggerUploadSubtitle), keyEquivalent: "")
        subtitleItem.target = self
        menu.addItem(subtitleItem)

        let openItem = NSMenuItem(title: t("打开主窗口", "Open Main Window"), action: #selector(triggerOpenMain), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        if mlxManager.status.isWarm {
            let unloadItem = NSMenuItem(title: t("释放 MLX 显存", "Unload MLX Memory"), action: #selector(triggerUnloadMLX), keyEquivalent: "")
            unloadItem.target = self
            menu.addItem(unloadItem)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: t("设置…", "Settings…"), action: #selector(triggerSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: t("退出 LocalOCR", "Quit LocalOCR"), action: #selector(triggerQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func triggerCapture() {
        coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
    }

    @objc private func triggerUploadBatch() {
        pickFilesForBatch()
    }

    @objc private func triggerUploadSubtitle() {
        pickMediaForSubtitle()
    }

    @objc private func triggerOpenMain() {
        openMainWindow()
    }

    @objc private func triggerUnloadMLX() {
        coordinator.unloadMLXMemory()
    }

    @objc private func triggerSettings() {
        openSettings()
    }

    @objc private func triggerQuit() {
        NSApp.terminate(nil)
    }

    private func startPulseTimer() {
        refiningPulseTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let button = self.statusItem.button else { return }
                self.pulsePhase.toggle()
                let symbol = self.pulsePhase ? "sparkles" : "bolt.badge.clock"
                self.applySymbol(
                    symbol,
                    title: "MLX",
                    tooltip: "Vision 快速文本已复制 · MLX 正在精识别 Markdown…",
                    to: button
                )
            }
        }
    }

    private func stopPulseTimer() {
        refiningPulseTimer?.invalidate()
        refiningPulseTimer = nil
    }

    private func applySymbol(_ symbol: String, title: String, tooltip: String, to button: NSStatusBarButton) {
        if button.image?.accessibilityDescription != symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?.withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
        }
        let formattedTitle = title.isEmpty ? "" : " \(title)"
        if button.title != formattedTitle {
            button.title = formattedTitle
        }
        if button.toolTip != tooltip {
            button.toolTip = tooltip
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
