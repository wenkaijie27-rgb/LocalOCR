import AppKit
import LocalOCRCore
import QuartzCore
import SwiftUI

@MainActor
private final class LitePopupPanel: ResizablePopupPanel {}

@MainActor
final class LiteStatusBarController: NSObject {
    private let coordinator: LiteOCRCoordinator
    private let colorPickerService: ScreenColorPickerService
    private let meetingRecorder: MeetingRecorderService
    private let settings: AppSettings
    private let hotKeyManager: HotKeyManager
    private let recordingMark: RecordingMark
    private let uiState: LiteInteractionState
    private let appUpdater: AppUpdateManager
    private let checkForAppUpdates: () -> Void
    private let openMainWindow: () -> Void
    private let openMeetingTab: () -> Void
    private let openConvertTab: () -> Void
    private let openSettings: () -> Void
    private let openOnboarding: () -> Void
    private let onStartColorPicker: () -> Void
    private let onStartScrollCapture: () -> Void

    private let statusItem: NSStatusItem
    private var popupPanel: LitePopupPanel?
    private var hostingView: NSHostingView<LitePopoverView>?
    private var isPopupVisible = false
    private var lastHiddenAt: CFAbsoluteTime = 0
    private var spinnerTimer: Timer?
    private var spinnerPhase: Double = 0

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?

    init(
        coordinator: LiteOCRCoordinator,
        colorPickerService: ScreenColorPickerService,
        meetingRecorder: MeetingRecorderService,
        settings: AppSettings,
        hotKeyManager: HotKeyManager,
        uiState: LiteInteractionState,
        appUpdater: AppUpdateManager,
        checkForAppUpdates: @escaping () -> Void,
        openMainWindow: @escaping () -> Void,
        openMeetingTab: @escaping () -> Void,
        openConvertTab: @escaping () -> Void = {},
        openSettings: @escaping () -> Void,
        openOnboarding: @escaping () -> Void,
        onStartColorPicker: @escaping () -> Void,
        onStartScrollCapture: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.colorPickerService = colorPickerService
        self.meetingRecorder = meetingRecorder
        self.settings = settings
        self.hotKeyManager = hotKeyManager
        self.uiState = uiState
        self.appUpdater = appUpdater
        self.checkForAppUpdates = checkForAppUpdates
        self.openMainWindow = openMainWindow
        self.openMeetingTab = openMeetingTab
        self.openConvertTab = openConvertTab
        self.openSettings = openSettings
        self.openOnboarding = openOnboarding
        self.onStartColorPicker = onStartColorPicker
        self.onStartScrollCapture = onStartScrollCapture
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.recordingMark = RecordingMark(button: statusItem.button, recorder: meetingRecorder, settings: settings)
        super.init()

        configureButton()
        configurePopupPanel()
    }

    func update(for status: LiteOCRStatus) {
        stopSpinner()
        guard let button = statusItem.button else { return }
        let lang = settings.appLanguage

        if coordinator.latestItem?.isTranslating == true && status != .analyzing && status != .capturing {
            let tip = L10n.t("正在翻译识别结果…", "Translating captured text…", lang)
            let badge = L10n.t("译", "TR", lang)
            applySpinnerFrame(title: badge, tooltip: tip, to: button)
            startSpinner(title: badge, tooltip: tip)
            return
        }

        switch status {
        case .idle:
            applyBrandIcon(title: "", tooltip: "Picktype Lite (\(settings.activeHotKeyLabel))", to: button)
        case .capturing:
            applySymbol("crop", title: "", tooltip: L10n.t("正在框选截图…", "Selecting region…", lang), to: button)
        case .analyzing:
            let tip = L10n.t("Apple Vision 识别中…", "Apple Vision OCR…", lang)
            applySpinnerFrame(title: "OCR", tooltip: tip, to: button)
            startSpinner(title: "OCR", tooltip: tip)
        case .completed(let ms, _, _):
            applySymbol("checkmark.circle.fill", title: "\(ms)ms", tooltip: L10n.t("已复制 (\(ms) ms)", "Copied (\(ms) ms)", lang), to: button)
        case .emptyCapture:
            applySymbol("text.viewfinder", title: "0", tooltip: L10n.t("未检测到文字", "No text detected", lang), to: button)
        case .error(let msg):
            applySymbol("exclamationmark.triangle.fill", title: "", tooltip: msg, to: button)
        }
    }

    private func startSpinner(title: String, tooltip: String) {
        spinnerTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let button = self.statusItem.button else { return }
                self.spinnerPhase = (self.spinnerPhase + 0.085).truncatingRemainder(dividingBy: 1.0)
                self.applySpinnerFrame(title: title, tooltip: tooltip, to: button)
            }
        }
    }

    private func stopSpinner() {
        spinnerTimer?.invalidate()
        spinnerTimer = nil
    }

    private func applySpinnerFrame(title: String, tooltip: String, to button: NSStatusBarButton) {
        button.image = StatusBarProgressRenderer.renderProcessingSpinner(phase: spinnerPhase)
        let formatted = title.isEmpty ? "" : " \(title)"
        if button.title != formatted { button.title = formatted }
        if button.toolTip != tooltip {
            button.toolTip = tooltip
            recordingMark.label = tooltip
        }
    }

    private func applyBrandIcon(title: String, tooltip: String, to button: NSStatusBarButton) {
        button.image = PicktypeMenuBarIcon.renderTemplateImage(size: 16)
        button.title = title.isEmpty ? "" : " \(title)"
        button.toolTip = tooltip
        recordingMark.label = tooltip
    }

    private func applySymbol(_ symbol: String, title: String, tooltip: String, to button: NSStatusBarButton) {
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        img?.isTemplate = true
        button.image = img
        button.title = title.isEmpty ? "" : " \(title)"
        button.toolTip = tooltip
        recordingMark.label = tooltip
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        button.target = self
        button.action = #selector(handleStatusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func handleStatusClick(_ sender: AnyObject?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopup()
        }
    }

    private func configurePopupPanel() {
        let panel = LitePopupPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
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
            min: NSSize(width: 280, height: 270),
            max: NSSize(width: 680, height: 740)
        )
        panel.onUserResized = { [weak self] size in
            guard let self else { return }
            self.settings.litePopoverCustomWidth = Double(size.width)
            self.settings.litePopoverCustomHeight = Double(size.height)
        }

        let hosting = NSHostingView(rootView: makePopoverView())
        hosting.frame = panel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        self.hostingView = hosting
        self.popupPanel = panel
    }

    private func makePopoverView() -> LitePopoverView {
        LitePopoverView(
            coordinator: coordinator,
            colorPickerService: colorPickerService,
            meetingRecorder: meetingRecorder,
            settings: settings,
            uiState: uiState,
            notices: { [weak self] in
                guard let self else { return [] }
                return [PopoverNotice.update(self.appUpdater.state, lang: self.settings.appLanguage) { [weak self] in
                    self?.hidePopup()
                    self?.openSettings()
                }].compactMap { $0 }
            },
            closePopover: { [weak self] in self?.hidePopup() },
            closePopoverImmediately: { [weak self] in self?.hidePopupImmediately() },
            openMainWindow: { [weak self] in
                self?.hidePopup()
                self?.openMainWindow()
            },
            openMeetingTab: { [weak self] in
                self?.hidePopup()
                self?.openMeetingTab()
            },
            openConvertTab: { [weak self] in
                self?.hidePopup()
                self?.openConvertTab()
            },
            openSettings: { [weak self] in
                self?.hidePopup()
                self?.openSettings()
            },
            openOnboarding: { [weak self] in
                self?.hidePopup()
                self?.openOnboarding()
            },
            onStartColorPicker: { [weak self] in
                self?.hidePopupImmediately()
                self?.onStartColorPicker()
            },
            onStartScrollCapture: { [weak self] in
                self?.hidePopupImmediately()
                self?.onStartScrollCapture()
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
        let size = resolvedPopupSize()
        var frame = panel.frame
        let dy = size.height - frame.height
        frame.origin.y -= dy
        frame.size = size
        panel.setFrame(frame, display: true)
    }

    private func togglePopup() {
        if isPopupVisible {
            hidePopup()
            return
        }
        if CFAbsoluteTimeGetCurrent() - lastHiddenAt < 0.25 {
            return
        }
        showPopup()
    }

    private func resolvedPopupSize() -> NSSize {
        let minW: CGFloat = 280
        let maxW: CGFloat = 680
        let minH: CGFloat = 270
        let maxH: CGFloat = 740

        if settings.litePopoverCustomWidth > 100 && settings.litePopoverCustomHeight > 100 {
            return NSSize(
                width: max(minW, min(maxW, CGFloat(settings.litePopoverCustomWidth))),
                height: max(minH, min(maxH, CGFloat(settings.litePopoverCustomHeight)))
            )
        }

        let hasLatest = coordinator.latestItem != nil
        let showSplit = hasLatest && (settings.autoTranslateScreenshot || coordinator.latestItem?.translatedText != nil || coordinator.latestItem?.isTranslating == true || coordinator.latestItem?.translationError != nil)
        let defaultW: CGFloat = showSplit ? 540 : 360
        let widgetCount = max(2, settings.litePopoverWidgets.count)
        let estimatedH = min(maxH, max(minH, CGFloat(130 + widgetCount * 46 + (hasLatest ? 145 : 0))))
        return NSSize(width: defaultW, height: estimatedH)
    }

    private func resizeVisiblePopupIfNeeded() {
        guard isPopupVisible,
              let panel = popupPanel,
              !panel.isActivelyResizing,
              let button = statusItem.button,
              let btnWindow = button.window else { return }

        if settings.litePopoverCustomWidth > 100 && settings.litePopoverCustomHeight > 100 {
            return
        }

        let size = resolvedPopupSize()
        let btnRectWin = button.convert(button.bounds, to: nil)
        let btnRectScreen = btnWindow.convertToScreen(btnRectWin)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = btnRectScreen.midX - size.width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - size.width - 8, x))
        let y = max(screenFrame.minY + 6, btnRectScreen.minY - size.height - 6)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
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

        let btnRectWin = button.convert(button.bounds, to: nil)
        let btnRectScreen = btnWindow.convertToScreen(btnRectWin)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = btnRectScreen.midX - size.width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - size.width - 8, x))
        let clampedH = min(size.height, max(270, btnRectScreen.minY - screenFrame.minY - 12))
        let targetY = btnRectScreen.minY - clampedH - 6

        panel.setFrame(NSRect(x: x, y: targetY + 8, width: size.width, height: clampedH), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        isPopupVisible = true
        installDismissMonitors()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(NSRect(x: x, y: targetY, width: size.width, height: clampedH), display: true)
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

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                if self?.isPopupVisible == false {
                    self?.popupPanel?.orderOut(nil)
                }
            }
        }
    }

    private func showContextMenu() {
        hidePopup()
        let lang = settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        let menu = NSMenu()
        let mainWin = NSMenuItem(title: t("打开工作台主窗", "Open Main Window"), action: #selector(triggerOpenMainWindow), keyEquivalent: "1")
        mainWin.target = self
        menu.addItem(mainWin)

        menu.addItem(.separator())

        let capture = NSMenuItem(title: t("截屏识别", "Capture OCR"), action: #selector(triggerCapture), keyEquivalent: "")
        capture.showGlobalShortcut(hotKeyManager.binding(for: .screenshotOCR))
        capture.target = self
        menu.addItem(capture)

        let scrollCapture = NSMenuItem(title: t("滚动长截屏", "Scrolling Screenshot"), action: #selector(triggerScrollCapture), keyEquivalent: "")
        scrollCapture.showGlobalShortcut(hotKeyManager.binding(for: .scrollCapture))
        scrollCapture.target = self
        menu.addItem(scrollCapture)

        let colorPicker = NSMenuItem(title: t("屏幕取色器", "Color Picker"), action: #selector(triggerColorPicker), keyEquivalent: "")
        colorPicker.showGlobalShortcut(hotKeyManager.binding(for: .colorPicker))
        colorPicker.target = self
        menu.addItem(colorPicker)

        menu.autoenablesItems = false
        let meetingItem = NSMenuItem(title: meetingRecorder.menuTitle(lang, withElapsed: true), action: #selector(triggerToggleMeetingRecording), keyEquivalent: "")
        meetingItem.showGlobalShortcut(hotKeyManager.binding(for: .meetingRecording))
        meetingItem.isEnabled = meetingRecorder.canToggle
        meetingItem.target = self
        menu.addItem(meetingItem)

        menu.addItem(.separator())

        let copyOrig = NSMenuItem(title: t("复制最新原文", "Copy Latest Source"), action: #selector(triggerCopyLatestSource), keyEquivalent: "")
        copyOrig.target = self
        copyOrig.isEnabled = coordinator.latestItem != nil
        menu.addItem(copyOrig)

        let copyTr = NSMenuItem(title: t("复制最新译文", "Copy Latest Translation"), action: #selector(triggerCopyLatestTranslation), keyEquivalent: "")
        copyTr.target = self
        copyTr.isEnabled = coordinator.latestItem?.translatedText?.isEmpty == false
        menu.addItem(copyTr)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: t("设置…", "Settings…"), action: #selector(triggerSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let convertItem = NSMenuItem(title: t("格式转换…", "Convert Media…"), action: #selector(triggerConvertMedia), keyEquivalent: "")
        convertItem.target = self
        menu.addItem(convertItem)

        let permsItem = NSMenuItem(title: t("权限与持久化签名…", "Permissions & Signing…"), action: #selector(triggerOnboarding), keyEquivalent: "")
        permsItem.target = self
        menu.addItem(permsItem)

        let updateItem = NSMenuItem(title: appUpdater.state.hint(lang).map { "\($0)…" } ?? t("检查应用更新…", "Check for App Updates…"), action: #selector(triggerCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: t("退出 Picktype Lite", "Quit Picktype Lite"), action: #selector(triggerQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func triggerCheckForUpdates() { checkForAppUpdates() }
    @objc private func triggerOpenMainWindow() { openMainWindow() }
    @objc private func triggerCapture() { hotKeyManager.runFromMenu(.screenshotOCR) { coordinator.startScreenshotOCR() } }
    @objc private func triggerScrollCapture() { hotKeyManager.runFromMenu(.scrollCapture) { onStartScrollCapture() } }
    @objc private func triggerColorPicker() { hotKeyManager.runFromMenu(.colorPicker) { onStartColorPicker() } }
    @objc private func triggerToggleMeetingRecording() { hotKeyManager.runFromMenu(.meetingRecording) { meetingRecorder.toggleRecording(settings: settings) } }
    @objc private func triggerCopyLatestSource() {
        if let id = coordinator.latestItem?.id { coordinator.copyOriginal(id: id) }
    }
    @objc private func triggerCopyLatestTranslation() {
        if let id = coordinator.latestItem?.id { coordinator.copyTranslation(id: id) }
    }
    @objc private func triggerSettings() { openSettings() }
    @objc private func triggerConvertMedia() { openConvertTab() }
    @objc private func triggerOnboarding() { openOnboarding() }
    @objc private func triggerQuit() { NSApp.terminate(nil) }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPopupVisible else { return }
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
}
