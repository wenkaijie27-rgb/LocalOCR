import AppKit
import LocalOCRCore
import SwiftUI

@MainActor
final class LiteAppLifecycle: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let settings: AppSettings
    let coordinator: LiteOCRCoordinator
    let hotKeyManager = HotKeyManager()
    let configUndoManager = AppConfigurationUndoManager()
    let localMCPServer: PicktypeLocalMCPServer
    let setupManager = EnvironmentSetupManager()
    let appUpdater = AppUpdateManager(edition: .lite)
    let colorPickerService = ScreenColorPickerService()
    let mediaConverter = MediaConverterService()
    let documentConverter = DocumentConverterService()
    let formatConverterUI = FormatConverterUIState()
    let scrollCaptureController: ScrollCaptureController
    let meetingRecorder = MeetingRecorderService()
    let uiState = LiteInteractionState()

    private lazy var quitGuard = QuitGuard(
        blockers: { [meetingRecorder, mediaConverter, documentConverter, settings] in
            var found: [QuitBlocker] = []
            if meetingRecorder.state.isBusy { found.append(.recording(elapsed: meetingRecorder.formattedElapsed)) }
            if mediaConverter.isRunning { found.append(.task(L10n.t("格式转换", "Media conversion", settings.appLanguage))) }
            if documentConverter.isRunning { found.append(.task(L10n.t("文档格式转换", "Document conversion", settings.appLanguage))) }
            return found
        },
        language: { [settings] in settings.appLanguage },
        finishRecording: { [meetingRecorder, settings] in await meetingRecorder.stopForQuit(settings: settings) }
    )

    private var statusBarController: LiteStatusBarController?
    private var hudController: LiteHUDController?
    private var colorHUDController: ColorPickedHUDController?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    override init() {
        let settings = AppSettings()
        settings.activateForApp()
        let captureProvider = SmartScreenCaptureProvider(
            isFreezeEnabled: { settings.freezeScreenOnCapture }
        )
        let coordinator = LiteOCRCoordinator(settings: settings, captureProvider: captureProvider)
        self.settings = settings
        self.coordinator = coordinator
        coordinator.telemetry = uiState.pipelineTelemetry
        mediaConverter.telemetry = uiState.pipelineTelemetry
        documentConverter.telemetry = uiState.pipelineTelemetry
        self.scrollCaptureController = ScrollCaptureController(settings: settings, streamingOCRHandler: nil)
        self.uiState.byokAPIKeyDraft = KeychainStore.loadAPIKey() ?? ""
        let liteState = self.uiState
        self.localMCPServer = PicktypeLocalMCPServer(
            appVersion: appUpdater.currentVersion.formatted,
            isLite: true,
            diagnosticsStore: .shared,
            settingsSnapshotProvider: {
                MainActor.assumeIsolated { settings.makeSnapshot() }
            },
            modelsSummaryProvider: {
                MainActor.assumeIsolated {
                    [
                        ["role": "ocr", "id": "apple-vision", "runtime": "system"],
                        ["role": "translation", "id": settings.translationEngine.rawValue, "runtime": "system/online"]
                    ]
                }
            }
        )
        super.init()
        configUndoManager.attach(to: settings) { [weak self] scope in
            self?.handleConfigurationRestored(scope: scope)
        }
        localMCPServer.setCallbacks(
            onProposalReceived: { [weak self] preview in
                Task { @MainActor in
                    guard let self else { return }
                    liteState.pendingFixPatchPreview = preview
                    liteState.diagnosticStatusMessage = L10n.t("收到待审 AI 修复提案，请核对差异后确认。", "Received an AI fix proposal; review diff to apply.", self.settings.appLanguage)
                }
            },
            onStatusChanged: { status in
                Task { @MainActor in
                    liteState.localMCPStatus = status
                }
            }
        )
    }

    func syncLocalMCPServerState() {
        if settings.enableLocalMCPServer {
            localMCPServer.start()
        } else {
            localMCPServer.stop()
        }
        uiState.localMCPStatus = localMCPServer.status
    }

    func applyFixPatch(_ preview: PicktypeFixPatchPreview) {
        if PicktypeFixPatchCodec.apply(preview, to: settings, undoManager: configUndoManager) {
            uiState.draftLiteWidgets = settings.litePopoverWidgets
            applyAppearanceAndHoverStyle()
            registerAllGlobalHotKeys()
            statusBarController?.syncPopoverSizeFromSettings()
            uiState.settingsActions.offerActionUndo(
                message: L10n.t("已应用 AI 修复建议", "Applied AI fix proposal", settings.appLanguage)
            ) { [weak self] in
                guard let self else { return false }
                return self.configUndoManager.undo() != nil
            }
        }
    }

    func undoConfigurationChange() {
        guard let entry = configUndoManager.undo() else { return }
        let lang = settings.appLanguage
        uiState.settingsActions.note(L10n.t("已撤回：\(entry.localizedTitle(lang))", "Undid: \(entry.localizedTitle(lang))", lang))
    }

    func redoConfigurationChange() {
        guard let entry = configUndoManager.redo() else { return }
        let lang = settings.appLanguage
        uiState.settingsActions.note(L10n.t("已重做：\(entry.localizedTitle(lang))", "Redid: \(entry.localizedTitle(lang))", lang))
    }

    func handleConfigurationRestored(scope: ConfigUndoScope) {
        if scope == .appearance || scope == .allSettings {
            applyAppearanceAndHoverStyle()
            statusBarController?.syncPopoverSizeFromSettings()
        }
        if scope == .general || scope == .allSettings {
            registerAllGlobalHotKeys()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        applyAppearanceAndHoverStyle()
        setupMainMenu()
        followLanguage()

        let hud = LiteHUDController(coordinator: coordinator)
        let colorHUD = ColorPickedHUDController(service: colorPickerService, settings: settings)
        let controller = LiteStatusBarController(
            coordinator: coordinator,
            colorPickerService: colorPickerService,
            meetingRecorder: meetingRecorder,
            settings: settings,
            hotKeyManager: hotKeyManager,
            uiState: uiState,
            appUpdater: appUpdater,
            checkForAppUpdates: { [weak self] in self?.menuCheckForUpdates() },
            openMainWindow: { [weak self] in self?.showMainWindow() },
            openMeetingTab: { [weak self] in self?.showMainWindow(tab: .meeting) },
            openConvertTab: { [weak self] in self?.showMainWindow(tab: .convert) },
            openSettings: { [weak self] in self?.showSettingsWindow() },
            openOnboarding: { [weak self] in self?.showOnboardingWindow() },
            onStartColorPicker: { [weak self] in self?.startColorPicker() },
            onStartScrollCapture: { [weak self] in self?.startScrollCapture() }
        )
        self.hudController = hud
        self.colorHUDController = colorHUD
        self.statusBarController = controller

        colorPickerService.onColorPicked = { [weak self] picked, format in
            self?.colorHUDController?.show(color: picked, activeFormat: format)
        }

        coordinator.onStatusChanged = { [weak self] status in
            self?.statusBarController?.update(for: status)
            self?.hudController?.handleStatusChange(status)
        }
        coordinator.onTranslatingChanged = { [weak self] in
            guard let self else { return }
            self.statusBarController?.update(for: self.coordinator.status)
        }
        coordinator.onTranslationAnnounced = { [weak self] itemID, announcement in
            self?.hudController?.showTranslation(itemID: itemID, announcement)
        }
        meetingRecorder.onNotice = { [weak self] in self?.showMeetingNotice($0) }
        appUpdater.quitGuard = quitGuard
        controller.update(for: coordinator.status)

        registerAllGlobalHotKeys()

        coordinator.warmupVision()
        meetingRecorder.refreshRecordings(settings: settings)
        DiagnosticSessionStore.shared.record(
            level: .info,
            domain: .uiUpdatesAndLAN,
            source: "LiteAppLifecycle",
            message: "Launched Picktype Lite v\(appUpdater.currentVersion.formatted) (\(uiState.hardwareProfile.chipFamily.rawValue), \(uiState.hardwareProfile.memoryGB) GB, screenRec=\(EnvironmentSetupManager.isScreenRecordingGranted()), ffmpeg=\(uiState.envStatusFFmpegOK))"
        )
        DiagnosticSessionStore.shared.pruneLogs(
            maxAgeDays: settings.diagnosticLogMaxAgeDays,
            maxSizeMB: settings.diagnosticLogMaxSizeMB
        )
        syncLocalMCPServerState()

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self else { return }
            self.appUpdater.checkIfDue(settings: self.settings)
        }

        if !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.showOnboardingWindow()
            }
        }
    }

    private func showMeetingNotice(_ notice: MeetingNotice) {
        let shortcut = hotKeyManager.binding(for: .meetingRecording)?.displayLabel
        hudController?.show(notice.hud(shortcut: shortcut, lang: settings.appLanguage) { [weak self] in
            self?.showMainWindow(tab: .meeting)
        })
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        quitGuard.terminateReply(sender)
    }

    func applicationWillTerminate(_ notification: Notification) {
        settings.flushPendingWrites()
        localMCPServer.stop()
        mediaConverter.shutdownSynchronously()
        documentConverter.shutdownSynchronously()
        hotKeyManager.unregister()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let anyVisible = (mainWindow?.isVisible == true && mainWindow?.isMiniaturized == false)
            || (settingsWindow?.isVisible == true && settingsWindow?.isMiniaturized == false)
            || (onboardingWindow?.isVisible == true && onboardingWindow?.isMiniaturized == false)
        if !flag || !anyVisible {
            showMainWindow()
            return false
        }
        return true
    }

    // MARK: - Native macOS Top Menu Bar (Settings ⌘,, Edit, Actions, Window)

    /// The menu bar and open windows change language as soon as the setting does.
    private func followLanguage() {
        withObservationTracking {
            _ = settings.appLanguage
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.setupMainMenu()
                self.applyWindowTitles()
                self.statusBarController?.update(for: self.coordinator.status)
                self.followLanguage()
            }
        }
    }

    private func applyWindowTitles() {
        let lang = settings.appLanguage
        settingsWindow?.title = L10n.t("Picktype Lite 设置", "Picktype Lite Settings", lang)
        onboardingWindow?.title = L10n.t("Picktype Lite 欢迎引导", "Picktype Lite Welcome", lang)
    }

    func setupMainMenu() {
        let lang = settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

        let mainMenu = NSMenu()

        // 1. App Menu (Picktype Lite)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: t("关于 Picktype Lite", "About Picktype Lite"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: t("设置…", "Settings…"), action: #selector(menuShowSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        let updateItem = NSMenuItem(title: t("检查应用更新…", "Check for App Updates…"), action: #selector(menuCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        appMenu.addItem(updateItem)

        let onboardingItem = NSMenuItem(title: t("权限与持久化签名…", "Permissions & Signing…"), action: #selector(menuShowOnboarding), keyEquivalent: "")
        onboardingItem.target = self
        appMenu.addItem(onboardingItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("隐藏 Picktype Lite", "Hide Picktype Lite"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: t("隐藏其他", "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: t("显示全部", "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("退出 Picktype Lite", "Quit Picktype Lite"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit Menu (standard Copy/Paste inside API fields & selected OCR text)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: t("编辑", "Edit"))
        let undoItem = NSMenuItem(title: t("撤销", "Undo"), action: #selector(menuUndo(_:)), keyEquivalent: "z")
        undoItem.target = self
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: t("重做", "Redo"), action: #selector(menuRedo(_:)), keyEquivalent: "Z")
        redoItem.target = self
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: t("拷贝", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. Actions Menu
        let actionsMenuItem = NSMenuItem()
        let actionsMenu = NSMenu(title: t("操作", "Actions"))

        let captureItem = NSMenuItem(title: t("截屏识别", "Capture Screenshot OCR"), action: #selector(menuCaptureOCR), keyEquivalent: "")
        captureItem.target = self
        actionsMenu.addItem(captureItem)

        let scrollItem = NSMenuItem(title: t("滚动长截屏", "Scrolling Screenshot"), action: #selector(menuScrollCapture), keyEquivalent: "")
        scrollItem.target = self
        actionsMenu.addItem(scrollItem)

        let colorItem = NSMenuItem(title: t("屏幕取色器", "Screen Color Picker"), action: #selector(menuColorPicker), keyEquivalent: "")
        colorItem.target = self
        actionsMenu.addItem(colorItem)

        // The title and state follow the recording each time the menu opens (validateMenuItem).
        let meetingItem = NSMenuItem(title: meetingRecorder.menuTitle(lang), action: #selector(menuToggleMeetingRecording), keyEquivalent: "")
        meetingItem.target = self
        actionsMenu.addItem(meetingItem)

        actionsMenu.addItem(.separator())

        let copySourceItem = NSMenuItem(title: t("复制最新原文", "Copy Latest Source"), action: #selector(menuCopyLatestSource), keyEquivalent: "C")
        copySourceItem.target = self
        actionsMenu.addItem(copySourceItem)

        let copyTransItem = NSMenuItem(title: t("复制最新译文", "Copy Latest Translation"), action: #selector(menuCopyLatestTranslation), keyEquivalent: "c")
        copyTransItem.keyEquivalentModifierMask = [.command, .option]
        copyTransItem.target = self
        actionsMenu.addItem(copyTransItem)

        actionsMenu.addItem(.separator())

        let clearHistItem = NSMenuItem(title: t("清空历史记录", "Clear History"), action: #selector(menuClearHistory), keyEquivalent: "")
        clearHistItem.target = self
        actionsMenu.addItem(clearHistItem)

        actionsMenuItem.submenu = actionsMenu
        mainMenu.addItem(actionsMenuItem)

        // 4. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: t("窗口", "Window"))
        let mainWindowMenuItem = NSMenuItem(title: t("打开工作台主窗", "Open Main Window"), action: #selector(menuShowMainWindow), keyEquivalent: "1")
        mainWindowMenuItem.target = self
        windowMenu.addItem(mainWindowMenuItem)
        let convertMenuItem = NSMenuItem(title: t("格式转换…", "Format Converter…"), action: #selector(menuConvertMedia), keyEquivalent: "")
        convertMenuItem.target = self
        actionsMenu.addItem(convertMenuItem)
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: t("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: t("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func menuShowMainWindow() { showMainWindow() }
    @objc private func menuConvertMedia() { showMainWindow(tab: .convert) }
    @objc private func menuShowSettings() { showSettingsWindow() }
    @objc private func menuCheckForUpdates() {
        showSettingsWindow()
        if !appUpdater.state.hasActionableUpdate {
            appUpdater.checkForUpdates(settings: settings, userInitiated: true)
        }
    }

    @objc private func menuUndo(_ sender: Any?) {
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: sender)
        } else if configUndoManager.canUndo {
            undoConfigurationChange()
        } else {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: sender)
        }
    }

    @objc private func menuRedo(_ sender: Any?) {
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: sender)
        } else if configUndoManager.canRedo {
            redoConfigurationChange()
        } else {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: sender)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let action = Self.globalAction(of: item) { item.showGlobalShortcut(hotKeyManager.binding(for: action)) }
        switch item.action {
        case #selector(menuUndo(_:)):
            if NSApp.keyWindow?.firstResponder is NSTextView { return true }
            return configUndoManager.canUndo
        case #selector(menuRedo(_:)):
            if NSApp.keyWindow?.firstResponder is NSTextView { return true }
            return configUndoManager.canRedo
        case #selector(menuToggleMeetingRecording):
            item.title = meetingRecorder.menuTitle(settings.appLanguage)
            return meetingRecorder.canToggle
        case #selector(menuCopyLatestSource):
            return coordinator.latestItem != nil
        case #selector(menuCopyLatestTranslation):
            return coordinator.latestItem?.translatedText?.isEmpty == false
        case #selector(menuClearHistory):
            return !coordinator.history.isEmpty
        default:
            return true
        }
    }

    private static func globalAction(of item: NSMenuItem) -> HotKeyAction? {
        switch item.action {
        case #selector(menuCaptureOCR): .screenshotOCR
        case #selector(menuScrollCapture): .scrollCapture
        case #selector(menuColorPicker): .colorPicker
        case #selector(menuToggleMeetingRecording): .meetingRecording
        default: nil
        }
    }

    // MARK: - Dock menu (the icon shows while a window is open)

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let lang = settings.appLanguage
        let menu = NSMenu()
        for (title, action) in [
            (L10n.t("截屏识别", "Capture Screenshot OCR", lang), #selector(menuCaptureOCR)),
            (L10n.t("滚动长截屏", "Scrolling Screenshot", lang), #selector(menuScrollCapture)),
            (L10n.t("屏幕取色器", "Screen Color Picker", lang), #selector(menuColorPicker)),
            (meetingRecorder.menuTitle(lang), #selector(menuToggleMeetingRecording)),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }
    @objc private func menuShowOnboarding() { showOnboardingWindow() }

    func applyAppearanceAndHoverStyle() {
        AppearanceManager.apply(settings.appAppearanceMode)
        uiState.parallaxStore.hoverStyle = settings.buttonHoverStyle
        uiState.appearancePreviewParallax.hoverStyle = settings.buttonHoverStyle
        statusBarController?.syncAppearance()
    }
    @objc private func menuCaptureOCR() { hotKeyManager.runFromMenu(.screenshotOCR) { coordinator.startScreenshotOCR() } }
    @objc private func menuScrollCapture() { hotKeyManager.runFromMenu(.scrollCapture) { startScrollCapture() } }
    @objc private func menuColorPicker() { hotKeyManager.runFromMenu(.colorPicker) { startColorPicker() } }

    func startColorPicker() {
        colorPickerService.startPicking(settings: settings)
    }

    func startScrollCapture() {
        scrollCaptureController.startScrollCapture()
    }

    /// At launch and after a settings import. A shortcut that is taken is named, with a way to change it.
    func registerAllGlobalHotKeys() {
        let failures = hotKeyManager.registerAll([
            (.screenshotOCR, settings.activeHotKey, { [weak self] in self?.coordinator.startScreenshotOCR() }),
            (.colorPicker, settings.colorPickerHotKey, { [weak self] in self?.startColorPicker() }),
            (.scrollCapture, settings.scrollCaptureHotKey, { [weak self] in self?.startScrollCapture() }),
            // Last, so a combination the user already chose for another action wins.
            (.meetingRecording, settings.meetingRecordingHotKey, { [weak self] in self?.toggleMeetingRecording() }),
        ])
        for failure in failures {
            let recorder = switch failure.action {
            case .screenshotOCR: uiState.hotKeyRecorder
            case .colorPicker: uiState.colorHotKeyRecorder
            case .scrollCapture: uiState.scrollHotKeyRecorder
            case .meetingRecording: uiState.meetingHotKeyRecorder
            }
            recorder.showTaken(failure.binding, lang: settings.appLanguage)
        }
        if let notice = HotKeyFailure.notice(failures, lang: settings.appLanguage, openSettings: { [weak self] in self?.showSettingsWindow() }) {
            hudController?.show(notice)
        }
    }
    @objc private func menuCopyLatestSource() {
        if let id = coordinator.latestItem?.id { coordinator.copyOriginal(id: id) }
    }
    @objc private func menuCopyLatestTranslation() {
        if let id = coordinator.latestItem?.id { coordinator.copyTranslation(id: id) }
    }
    @objc private func menuToggleMeetingRecording() { hotKeyManager.runFromMenu(.meetingRecording) { toggleMeetingRecording() } }

    private func toggleMeetingRecording() {
        meetingRecorder.toggleRecording(settings: settings)
    }

    @objc private func menuClearHistory() {
        guard let deletion = coordinator.clearHistory() else { return }
        if mainWindow?.isVisible == true {
            uiState.historyActions.offerUndo(deletion)
        } else {
            hudController?.show(HUDNotice(title: deletion.message, detail: "", tone: .success, actions: [
                HUDAction(id: "undoClear", title: L10n.t("撤销", "Undo", settings.appLanguage), prominent: true) { _ = deletion.undo() },
            ]))
        }
    }

    // MARK: - Windows

    func showMainWindow(tab: LiteMainWindowTab? = nil) {
        if let tab {
            uiState.selectedMainTab = tab
        }
        setupMainMenu()
        if mainWindow == nil {
            let view = LiteMainWindowView(
                coordinator: coordinator,
                mediaConverter: mediaConverter,
                documentConverter: documentConverter,
                formatConverterUI: formatConverterUI,
                colorPickerService: colorPickerService,
                meetingRecorder: meetingRecorder,
                settings: settings,
                uiState: uiState,
                onStartScrollCapture: { [weak self] in self?.startScrollCapture() },
                onStartColorPicker: { [weak self] in self?.startColorPicker() },
                openSettings: { [weak self] in self?.showSettingsWindow() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-main")
            window.title = "Picktype Lite"
            window.contentMinSize = NSSize(width: 680, height: 520)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: view)
            window.center()
            self.mainWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSettingsWindow(tab: LiteSettingsTab? = nil) {
        if let tab {
            uiState.selectedSettingsTab = tab
        }
        setupMainMenu()
        if uiState.draftLiteWidgets.isEmpty {
            uiState.draftLiteWidgets = settings.litePopoverWidgets
        }
        if settingsWindow == nil {
            let view = LiteSettingsView(
                settings: settings,
                hotKeyManager: hotKeyManager,
                coordinator: coordinator,
                setupManager: setupManager,
                appUpdater: appUpdater,
                configUndoManager: configUndoManager,
                localMCPServer: localMCPServer,
                colorPickerService: colorPickerService,
                uiState: uiState,
                openOnboarding: { [weak self] in self?.showOnboardingWindow() },
                onStartColorPicker: { [weak self] in self?.startColorPicker() },
                onStartScrollCapture: { [weak self] in self?.startScrollCapture() },
                onPopoverLayoutChanged: { [weak self] in self?.statusBarController?.syncPopoverSizeFromSettings() },
                onAppearanceChanged: { [weak self] in self?.applyAppearanceAndHoverStyle() },
                onUndoConfig: { [weak self] in self?.undoConfigurationChange() },
                onRedoConfig: { [weak self] in self?.redoConfigurationChange() },
                onSyncMCPServer: { [weak self] in self?.syncLocalMCPServerState() },
                onApplyFixPatch: { [weak self] preview in self?.applyFixPatch(preview) },
                onSettingsImported: { [weak self] in
                    self?.applyAppearanceAndHoverStyle()
                    self?.registerAllGlobalHotKeys()
                    self?.statusBarController?.syncPopoverSizeFromSettings()
                    self?.setupMainMenu()
                }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-settings")
            window.contentMinSize = NSSize(width: 780, height: 580)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: view)
            window.center()
            self.settingsWindow = window
            applyWindowTitles()
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showOnboardingWindow() {
        setupMainMenu()
        uiState.refreshPermissions()
        if onboardingWindow == nil {
            let view = LiteOnboardingView(
                settings: settings,
                setupManager: setupManager,
                uiState: uiState,
                onFinish: { [weak self] in self?.closeOnboarding() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 500),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-onboarding")
            window.contentMinSize = NSSize(width: 560, height: 480)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: view)
            window.center()
            self.onboardingWindow = window
            applyWindowTitles()
        }
        NSApp.setActivationPolicy(.regular)
        onboardingWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeOnboarding() {
        onboardingWindow?.close()
        showMainWindow()
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        Task { @MainActor [weak self] in
            guard let self else { return }
            let mainVisible = (self.mainWindow?.isVisible == true) && (self.mainWindow !== closing)
            let settingsVisible = (self.settingsWindow?.isVisible == true) && (self.settingsWindow !== closing)
            let onboardingVisible = (self.onboardingWindow?.isVisible == true) && (self.onboardingWindow !== closing)
            if !mainVisible && !settingsVisible && !onboardingVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func syncActivationPolicyAfterWindowChange() {
        let anyVisible = (mainWindow?.isVisible == true)
            || (settingsWindow?.isVisible == true)
            || (onboardingWindow?.isVisible == true)
        if !anyVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@main
@MainActor
enum PicktypeLiteEntryPoint {
    static func main() {
        if PicktypeCLIRunner.shouldHandle(arguments: CommandLine.arguments) {
            let code = PicktypeCLIRunner.run(arguments: CommandLine.arguments, isLite: true)
            Foundation.exit(code)
        }
        LocalOCRLiteApp.main()
    }
}

struct LocalOCRLiteApp: App {
    @NSApplicationDelegateAdaptor(LiteAppLifecycle.self) private var lifecycle

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
