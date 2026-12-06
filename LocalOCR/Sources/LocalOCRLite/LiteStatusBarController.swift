import AppKit
import LocalOCRCore
import QuartzCore
import SwiftUI

@MainActor
private final class LitePopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LiteStatusBarController: NSObject {
    private let coordinator: LiteOCRCoordinator
    private let settings: AppSettings
    private let uiState: LiteInteractionState
    private let openSettings: () -> Void
    private let openOnboarding: () -> Void

    private let statusItem: NSStatusItem
    private var popupPanel: LitePopupPanel?
    private var hostingView: NSHostingView<LitePopoverView>?
    private var isPopupVisible = false
    private var lastHiddenAt: CFAbsoluteTime = 0

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?

    init(
        coordinator: LiteOCRCoordinator,
        settings: AppSettings,
        uiState: LiteInteractionState,
        openSettings: @escaping () -> Void,
        openOnboarding: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.uiState = uiState
        self.openSettings = openSettings
        self.openOnboarding = openOnboarding
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        configureButton()
        configurePopupPanel()
    }

    func update(for status: LiteOCRStatus) {
        guard let button = statusItem.button else { return }
        let lang = settings.appLanguage
        switch status {
        case .idle:
            applySymbol("text.viewfinder", tooltip: "LocalOCR Lite (\(settings.hotKeyPreset.displayLabel))", to: button)
        case .capturing:
            applySymbol("crop", tooltip: L10n.t("正在框选截图…", "Selecting region…", lang), to: button)
        case .analyzing:
            applySymbol("sparkle.magnifyingglass", tooltip: L10n.t("Apple Vision 识别中…", "Apple Vision OCR…", lang), to: button)
        case .completed(let ms, _, _):
            applySymbol("checkmark.circle.fill", tooltip: L10n.t("已复制 (\(ms) ms)", "Copied (\(ms) ms)", lang), to: button)
        case .emptyCapture:
            applySymbol("text.viewfinder", tooltip: L10n.t("未检测到文字", "No text detected", lang), to: button)
        case .error(let msg):
            applySymbol("exclamationmark.triangle.fill", tooltip: msg, to: button)
        }
    }

    private func applySymbol(_ symbol: String, tooltip: String, to button: NSStatusBarButton) {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "LocalOCR Lite")
        img?.isTemplate = true
        button.image = img
        button.title = ""
        button.toolTip = tooltip
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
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
            settings: settings,
            uiState: uiState,
            closePopover: { [weak self] in self?.hidePopup() },
            openSettings: { [weak self] in
                self?.hidePopup()
                self?.openSettings()
            },
            openOnboarding: { [weak self] in
                self?.hidePopup()
                self?.openOnboarding()
            },
            onLayoutModeChanged: { [weak self] in
                self?.resizeVisiblePopupIfNeeded()
            }
        )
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

    private func targetWidth() -> CGFloat {
        guard let latest = coordinator.latestItem else { return 360 }
        let showSplit = settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating
        return showSplit ? 600 : 360
    }

    private func resizeVisiblePopupIfNeeded() {
        guard isPopupVisible,
              let panel = popupPanel,
              let hostingView,
              let button = statusItem.button,
              let btnWindow = button.window else { return }

        hostingView.invalidateIntrinsicContentSize()
        let fitting = hostingView.fittingSize
        let width = max(targetWidth(), fitting.width)
        let height = min(560, max(280, fitting.height))

        let btnRectWin = button.convert(button.bounds, to: nil)
        let btnRectScreen = btnWindow.convertToScreen(btnRectWin)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = btnRectScreen.midX - width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - width - 8, x))
        let y = btnRectScreen.minY - height - 6

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }
    }

    private func showPopup() {
        guard let panel = popupPanel, let button = statusItem.button, let btnWindow = button.window else { return }
        uiState.hoveredID = nil

        if let hostingView {
            hostingView.rootView = makePopoverView()
            let fitting = hostingView.fittingSize
            let width = max(targetWidth(), fitting.width)
            let height = min(560, max(280, fitting.height))
            panel.setContentSize(NSSize(width: width, height: height))
        }

        let btnRectWin = button.convert(button.bounds, to: nil)
        let btnRectScreen = btnWindow.convertToScreen(btnRectWin)
        let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let size = panel.frame.size
        var x = btnRectScreen.midX - size.width * 0.5
        x = max(screenFrame.minX + 8, min(screenFrame.maxX - size.width - 8, x))
        let targetY = btnRectScreen.minY - size.height - 6

        panel.setFrame(NSRect(x: x, y: targetY + 8, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        isPopupVisible = true
        installDismissMonitors()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(NSRect(x: x, y: targetY, width: size.width, height: size.height), display: true)
            panel.animator().alphaValue = 1
        }
    }

    func hidePopup() {
        guard isPopupVisible, let panel = popupPanel else { return }
        isPopupVisible = false
        lastHiddenAt = CFAbsoluteTimeGetCurrent()
        uiState.hoveredID = nil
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
        let capture = NSMenuItem(title: "\(t("截屏识别", "Capture OCR")) (\(settings.hotKeyPreset.displayLabel))", action: #selector(triggerCapture), keyEquivalent: "")
        capture.target = self
        menu.addItem(capture)

        let settingsItem = NSMenuItem(title: t("设置…", "Settings…"), action: #selector(triggerSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let permsItem = NSMenuItem(title: t("权限与持久化签名…", "Permissions & Signing…"), action: #selector(triggerOnboarding), keyEquivalent: "")
        permsItem.target = self
        menu.addItem(permsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: t("退出 LocalOCR Lite", "Quit LocalOCR Lite"), action: #selector(triggerQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func triggerCapture() { coordinator.startScreenshotOCR() }
    @objc private func triggerSettings() { openSettings() }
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
