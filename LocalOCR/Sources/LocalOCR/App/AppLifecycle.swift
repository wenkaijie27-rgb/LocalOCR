import AppKit
import LocalOCRCore
import UniformTypeIdentifiers

@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate {
    let settings: AppSettings
    let mlxManager: MLXServerManager
    let glossaryStore: GlossaryStore
    let lexiconStore: LexiconStore
    let coordinator: OCRCoordinator
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let lanProxy: LANProxyServer
    let modelInstaller = ModelInstaller()
    let setupManager = EnvironmentSetupManager()
    let updateChecker = ModelUpdateChecker()
    let appUpdater = AppUpdateManager(edition: .full)
    let termPackManager = TermPackManager()
    let hotKeyManager = HotKeyManager()
    let configUndoManager = AppConfigurationUndoManager()
    let localMCPServer: PicktypeLocalMCPServer
    let colorPickerService = ScreenColorPickerService()
    let mediaConverter = MediaConverterService()
    let documentConverter = DocumentConverterService()
    let formatConverterUI = FormatConverterUIState()
    var mediaConverterUI: MediaConverterUIState { formatConverterUI.mediaUI }
    let scrollCaptureController: ScrollCaptureController
    let meetingRecorder = MeetingRecorderService()
    let uiState: UIInteractionState

    var openMainWindow: (() -> Void)?
    var openBatchWindowAction: (() -> Void)?
    var openSubtitleWindowAction: (() -> Void)?
    var openSubtitleEditorWindowAction: (() -> Void)?
    var openOnboardingWindowAction: (() -> Void)?
    var openSettingsWindow: (() -> Void)?

    /// Failed jobs the user has not seen, and notifications for finished ones.
    private(set) lazy var jobWatcher = JobWatcher(
        notifier: SystemJobNotifier { [weak self] in self?.showWindow(for: $0) },
        language: { [settings] in settings.appLanguage },
        isShowing: { [weak self] in self?.isShowing($0) ?? false }
    )

    private lazy var quitGuard = QuitGuard(
        blockers: { [weak self] in self?.quitBlockers() ?? [] },
        language: { [settings] in settings.appLanguage },
        finishRecording: { [meetingRecorder, settings] in await meetingRecorder.stopForQuit(settings: settings) },
        saveEdits: { [uiState] in try uiState.subtitleProofread.save() }
    )

    private var statusBarController: StatusBarController?
    private var hudController: HUDController?
    private var colorHUDController: ColorPickedHUDController?

    override init() {
        let settings = AppSettings()
        settings.activateForApp()
        let mlxManager = MLXServerManager(settings: settings)
        let glossaryStore = GlossaryStore()
        let termPackManager = self.termPackManager
        let lexiconStore = LexiconStore(
            termPackManager: termPackManager,
            glossaryStore: glossaryStore,
            language: { settings.appLanguage }
        )
        lexiconStore.migrateLegacyQuickPresets(from: .standard)
        // Files in the library (scene presets, own tables, learned corrections) may be edited in Finder.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                _ = glossaryStore.reloadIfChanged()
                lexiconStore.reloadLibraryIfChanged()
            }
        }
        let captureProvider = SmartScreenCaptureProvider(
            isFreezeEnabled: { settings.freezeScreenOnCapture }
        )
        let coordinator = OCRCoordinator(
            settings: settings,
            mlxManager: mlxManager,
            lexiconStore: lexiconStore,
            captureProvider: captureProvider
        )
        let batchManager = BatchOCRManager(settings: settings, mlxManager: mlxManager, lexiconStore: lexiconStore)
        let subtitleManager = SubtitleManager(
            settings: settings,
            mlxManager: mlxManager,
            lexiconStore: lexiconStore
        )
        let lanProxy = LANProxyServer(settings: settings, mlxManager: mlxManager, lexiconStore: lexiconStore)
        self.settings = settings
        self.mlxManager = mlxManager
        self.glossaryStore = glossaryStore
        self.lexiconStore = lexiconStore
        self.coordinator = coordinator
        self.batchManager = batchManager
        self.subtitleManager = subtitleManager
        self.lanProxy = lanProxy
        self.scrollCaptureController = ScrollCaptureController(
            settings: settings,
            streamingOCRHandler: Self.makeStreamingOCRHandler(settings: settings, mlxManager: mlxManager)
        )
        let state = UIInteractionState(
            ocrBasePath: settings.ocrBasePath,
            transcribeBasePath: settings.transcribeBasePath
        )
        state.byokAPIKeyDraft = KeychainStore.loadAPIKey() ?? ""
        coordinator.telemetry = state.pipelineTelemetry
        batchManager.telemetry = state.pipelineTelemetry
        subtitleManager.telemetry = state.pipelineTelemetry
        mediaConverter.telemetry = state.pipelineTelemetry
        documentConverter.telemetry = state.pipelineTelemetry
        self.uiState = state
        let versionStr = appUpdater.currentVersion.formatted
        self.localMCPServer = PicktypeLocalMCPServer(
            appVersion: versionStr,
            isLite: false,
            diagnosticsStore: .shared,
            settingsSnapshotProvider: {
                MainActor.assumeIsolated { settings.makeSnapshot() }
            },
            modelsSummaryProvider: {
                MainActor.assumeIsolated {
                    state.installedModels.all.map {
                        ["role": $0.role.rawValue, "id": $0.id, "runtime": $0.runtime.rawValue, "path": $0.path]
                    }
                }
            },
            runtimeDiagnosticsProvider: {
                MainActor.assumeIsolated { state.runtimeDiagnostics }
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
                    self.uiState.pendingFixPatchPreview = preview
                    self.uiState.diagnosticStatusMessage = L10n.t("收到待审 AI 修复提案，请核对差异后确认。", "Received an AI fix proposal; review diff to apply.", self.settings.appLanguage)
                }
            },
            onStatusChanged: { [weak self] status in
                Task { @MainActor in
                    self?.uiState.localMCPStatus = status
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
            uiState.draftPopoverWidgets = settings.popoverWidgets
            applyAppearanceAndHoverStyle()
            registerAllGlobalHotKeys()
            syncPopoverSizeFromSettings()
            Task {
                await mlxManager.syncComputeDevice(settings.computeDeviceMode)
                await mlxManager.syncAdvancedRuntimeConfig()
            }
            uiState.lexiconActions.offerActionUndo(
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
        uiState.lexiconActions.note(L10n.t("已撤回：\(entry.localizedTitle(lang))", "Undid: \(entry.localizedTitle(lang))", lang))
    }

    func redoConfigurationChange() {
        guard let entry = configUndoManager.redo() else { return }
        let lang = settings.appLanguage
        uiState.lexiconActions.note(L10n.t("已重做：\(entry.localizedTitle(lang))", "Redid: \(entry.localizedTitle(lang))", lang))
    }

    func handleConfigurationRestored(scope: ConfigUndoScope) {
        switch scope {
        case .appearance, .allSettings:
            applyAppearanceAndHoverStyle()
            syncPopoverSizeFromSettings()
        default:
            break
        }
        switch scope {
        case .general, .allSettings:
            registerAllGlobalHotKeys()
        default:
            break
        }
        if scope == .lan || scope == .allSettings {
            Task { await lanProxy.applySettings() }
        }
        if [.ocr, .advanced, .advancedMLX, .advancedCoreML, .advancedVLM,
            .advancedTranslationModel, .advancedTextRegions, .advancedInpaint,
            .translation, .allSettings].contains(scope) {
            Task {
                await mlxManager.syncComputeDevice(settings.computeDeviceMode)
                await mlxManager.syncAdvancedRuntimeConfig()
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        _ = setupManager.syncBundledRuntimeIfNeeded(ocrBasePath: settings.ocrBasePath)
        applyAppearanceAndHoverStyle()
        followLanguage()
        DispatchQueue.main.async { [weak self] in
            self?.localizeStandardMainMenu()
        }

        let hud = HUDController(coordinator: coordinator)
        let colorHUD = ColorPickedHUDController(service: colorPickerService, settings: settings)
        let statusBar = StatusBarController(
            coordinator: coordinator,
            batchManager: batchManager,
            subtitleManager: subtitleManager,
            mlxManager: mlxManager,
            colorPickerService: colorPickerService,
            meetingRecorder: meetingRecorder,
            settings: settings,
            hotKeyManager: hotKeyManager,
            uiState: uiState,
            updateChecker: updateChecker,
            appUpdater: appUpdater,
            lanProxy: lanProxy,
            jobWatcher: jobWatcher,
            popoverNotices: { [weak self] in self?.popoverNotices() ?? [] },
            checkForAppUpdates: { [weak self] in self?.checkForAppUpdates() },
            toggleLANService: { [weak self] in self?.toggleLANService() },
            openJobWindow: { [weak self] in self?.showWindow(for: $0) },
            openMainWindow: { [weak self] in self?.showMainWindow() },
            openBatchWindow: { [weak self] in self?.showBatchWindow() },
            openSubtitleWindow: { [weak self] in self?.showSubtitleWindow() },
            openMeetingTab: { [weak self] in self?.showMainWindow(tab: .meeting) },
            openConvertTab: { [weak self] in self?.showMainWindow(tab: .convert) },
            openSettings: { [weak self] in self?.showSettingsWindow() },
            openPopoverCustomizer: { [weak self] in self?.showSettingsWindow(tab: .appearance) },
            openOnboarding: { [weak self] in self?.showOnboardingWindow() },
            onStartColorPicker: { [weak self] in self?.startColorPicker() },
            onStartScrollCapture: { [weak self] in self?.startScrollCapture() },
            onDroppedURLs: { [weak self] urls in self?.handleDroppedURLs(urls) }
        )
        self.hudController = hud
        self.colorHUDController = colorHUD
        self.statusBarController = statusBar

        meetingRecorder.refreshRecordings(settings: settings)
        meetingRecorder.onRecordingSaved = { [weak self] url in
            guard let self, self.settings.meetingAutoTranscribe else { return }
            self.subtitleManager.addInputs([url], autoStart: true)
            self.meetingRecorder.setStatusMessage(L10n.t(
                "已保存：\(url.lastPathComponent)，正在转成字幕",
                "Saved \(url.lastPathComponent); making subtitles",
                self.settings.appLanguage
            ))
        }

        colorPickerService.onColorPicked = { [weak self] picked, format in
            self?.colorHUDController?.show(color: picked, activeFormat: format)
        }

        coordinator.onStatusChanged = { [weak self] newStatus in
            self?.statusBarController?.update(for: newStatus)
            self?.hudController?.handleStatusChange(newStatus)
        }
        coordinator.onTranslationAnnounced = { [weak self] itemID, announcement in
            self?.hudController?.showTranslation(itemID: itemID, announcement)
        }
        meetingRecorder.onNotice = { [weak self] in self?.showMeetingNotice($0) }
        appUpdater.quitGuard = quitGuard
        batchManager.onProgressChanged = { [weak self] state in
            guard let self else { return }
            self.jobWatcher.update(batch: state, items: self.batchManager.items)
            self.statusBarController?.update(for: self.coordinator.status)
        }
        subtitleManager.onProgressChanged = { [weak self] state in
            guard let self else { return }
            self.jobWatcher.update(subtitle: state)
            self.statusBarController?.update(for: self.coordinator.status)
        }
        subtitleManager.onCompletedSound = { [weak self] in
            self?.coordinator.playFeedbackSoundIfEnabled()
        }
        for name in [NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.markShownJobsSeen() }
            }
        }
        for name in [NSMenu.didBeginTrackingNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.localizeStandardMainMenu() }
            }
        }
        coordinator.onRequestHideMainWindow = { [weak self] in
            self?.hideMainWindowForCapture() ?? false
        }

        registerAllGlobalHotKeys()

        statusBar.update(for: coordinator.status)
        Task { [weak self] in
            await self?.refreshAllScannedStateAsync()
        }

        Task.detached(priority: .utility) {
            await VisionOCREngine().warmup()
        }

        // Strict lineage & same-parameter model update check in background (throttled every 24h)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            if self.uiState.installedModels.all.isEmpty {
                await self.refreshAllScannedStateAsync()
            }
            await self.updateChecker.checkForUpdates(
                installed: self.uiState.installedModels,
                settings: self.settings,
                force: false
            )
        }

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self else { return }
            self.appUpdater.checkIfDue(settings: self.settings)
        }

        if settings.prewarmMLXOnLaunch {
            let manager = mlxManager
            Task {
                _ = try? await manager.ensureRunning()
            }
        }

        Task { [lanProxy] in
            await lanProxy.applySettings()
        }

        mediaConverter.onCompletedItem = { [weak self] url in
            guard let self else { return }
            self.subtitleManager.addInputs([url], autoStart: true)
        }
        DiagnosticSessionStore.shared.record(
            level: .info,
            domain: .uiUpdatesAndLAN,
            source: "AppLifecycle",
            message: "Launched Picktype v\(appUpdater.currentVersion.formatted) (\(uiState.hardwareProfile.chipFamily.rawValue), \(uiState.hardwareProfile.memoryGB) GB, screenRec=\(EnvironmentSetupManager.isScreenRecordingGranted()))"
        )
        DiagnosticSessionStore.shared.pruneLogs(
            maxAgeDays: settings.diagnosticLogMaxAgeDays,
            maxSizeMB: settings.diagnosticLogMaxSizeMB
        )
        syncLocalMCPServerState()

        if !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.showOnboardingWindow()
            }
        }
    }

    /// What would be lost by quitting now.
    private func quitBlockers() -> [QuitBlocker] {
        let lang = settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
        var found: [QuitBlocker] = []
        if meetingRecorder.state.isBusy { found.append(.recording(elapsed: meetingRecorder.formattedElapsed)) }
        if mediaConverter.isRunning { found.append(.task(t("格式转换", "Media conversion"))) }
        if documentConverter.isRunning { found.append(.task(t("文档格式转换", "Document conversion"))) }
        switch batchManager.jobState {
        case .starting: found.append(.task(t("批量识别", "Batch OCR")))
        case .running(let p): found.append(.task(t("批量识别（完成 \(p.completedFiles)/\(p.totalFiles) 个文件）", "Batch OCR (\(p.completedFiles) of \(p.totalFiles) files done)")))
        default: break
        }
        if case .running(let p) = subtitleManager.jobState {
            found.append(.task(t("生成字幕（完成 \(p.completedFiles)/\(p.totalFiles) 个文件）", "Subtitles (\(p.completedFiles) of \(p.totalFiles) files done)")))
        }
        if uiState.subtitleProofread.isRetranscribing { found.append(.task(t("字幕重新识别", "Subtitle re-recognition"))) }
        if modelInstaller.isWorking { found.append(.task(t("模型下载", "The model download"))) }
        if setupManager.isWorking || setupManager.isConfiguringSubtitle { found.append(.task(t("组件安装", "Component setup"))) }
        if termPackManager.downloadingPackID != nil { found.append(.task(t("词库下载", "The word list download"))) }
        if uiState.subtitleProofread.isDirty {
            found.append(.unsavedEdits(fileName: uiState.subtitleProofread.document?.fileURL.lastPathComponent ?? ""))
        }
        return found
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
        hotKeyManager.unregister()
        subtitleManager.cancel()
        mediaConverter.shutdownSynchronously()
        documentConverter.shutdownSynchronously()
        lanProxy.stop()
        modelInstaller.cancel()
        mlxManager.shutdownSynchronously()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private var hasVisibleAppWindow: Bool {
        let sceneIDs = ["main", "settings", "batch", "subtitle", "subtitleEditor", "onboarding"]
        return NSApp.windows.contains { win in
            guard win.isVisible, !win.isMiniaturized else { return false }
            let rawID = win.identifier?.rawValue
            return sceneIDs.contains { WindowIdentity.matches(rawID, sceneID: $0) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || !hasVisibleAppWindow {
            showMainWindow()
            return false
        }
        return true
    }

    private func followLanguage() {
        withObservationTracking {
            _ = settings.appLanguage
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.localizeStandardMainMenu()
                DispatchQueue.main.async { [weak self] in
                    self?.localizeStandardMainMenu()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.localizeStandardMainMenu()
                }
                self.statusBarController?.update(for: self.coordinator.status)
                self.followLanguage()
            }
        }
    }

    private func localizeStandardMainMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let lang = settings.appLanguage
        let pairs: [(zh: String, en: String)] = [
            // Top-level menus
            (zh: "文件", en: "File"),
            (zh: "编辑", en: "Edit"),
            (zh: "显示", en: "View"),
            (zh: "窗口", en: "Window"),
            (zh: "帮助", en: "Help"),
            (zh: "操作", en: "Actions"),
            (zh: "格式", en: "Format"),
            (zh: "服务", en: "Services"),
            // App menu
            (zh: "关于 Picktype", en: "About Picktype"),
            (zh: "隐藏 Picktype", en: "Hide Picktype"),
            (zh: "隐藏其他", en: "Hide Others"),
            (zh: "全部显示", en: "Show All"),
            (zh: "退出 Picktype", en: "Quit Picktype"),
            // File / Window
            (zh: "关闭", en: "Close"),
            (zh: "全部关闭", en: "Close All"),
            (zh: "最小化", en: "Minimize"),
            (zh: "全部最小化", en: "Minimize All"),
            (zh: "缩放", en: "Zoom"),
            (zh: "全部缩放", en: "Zoom All"),
            (zh: "居中", en: "Center"),
            (zh: "前置全部窗口", en: "Bring All to Front"),
            (zh: "移动与调整大小", en: "Move & Resize"),
            (zh: "进入全屏幕", en: "Enter Full Screen"),
            (zh: "退出全屏幕", en: "Exit Full Screen"),
            (zh: "将窗口拼贴到屏幕左侧", en: "Tile Window to Left of Screen"),
            (zh: "将窗口拼贴到屏幕右侧", en: "Tile Window to Right of Screen"),
            (zh: "填充", en: "Fill"),
            (zh: "显示标签页栏", en: "Show Tab Bar"),
            (zh: "隐藏标签页栏", en: "Hide Tab Bar"),
            (zh: "显示所有标签页", en: "Show All Tabs"),
            (zh: "显示工具栏", en: "Show Toolbar"),
            (zh: "隐藏工具栏", en: "Hide Toolbar"),
            (zh: "自定义工具栏…", en: "Customize Toolbar…"),
            (zh: "显示边栏", en: "Show Sidebar"),
            (zh: "隐藏边栏", en: "Hide Sidebar"),
            // Edit
            (zh: "剪切", en: "Cut"),
            (zh: "拷贝", en: "Copy"),
            (zh: "复制", en: "Copy"),
            (zh: "粘贴", en: "Paste"),
            (zh: "粘贴并匹配样式", en: "Paste and Match Style"),
            (zh: "删除", en: "Delete"),
            (zh: "全选", en: "Select All"),
            (zh: "查找", en: "Find"),
            (zh: "拼写和语法", en: "Spelling and Grammar"),
            (zh: "替换", en: "Substitutions"),
            (zh: "转换", en: "Transformations"),
            (zh: "语音", en: "Speech"),
            (zh: "开始听写…", en: "Start Dictation…"),
            (zh: "表情与符号", en: "Emoji & Symbols"),
            (zh: "撤销", en: "Undo"),
            (zh: "重做", en: "Redo"),
        ]

        var zhToTarget: [String: String] = [:]
        var enToTarget: [String: String] = [:]
        for pair in pairs {
            let target = L10n.t(pair.zh, pair.en, lang)
            zhToTarget[pair.zh] = target
            enToTarget[pair.en.lowercased()] = target
        }

        func translateTitle(_ title: String) -> String? {
            if let mapped = zhToTarget[title] { return mapped }
            if let mapped = enToTarget[title.lowercased()] { return mapped }
            return nil
        }

        func walk(_ menu: NSMenu) {
            if let newTitle = translateTitle(menu.title) {
                menu.title = newTitle
            }
            for item in menu.items {
                if let newTitle = translateTitle(item.title) {
                    item.title = newTitle
                }
                if let sub = item.submenu {
                    if let newSubTitle = translateTitle(sub.title) {
                        sub.title = newSubTitle
                    }
                    walk(sub)
                }
            }
        }
        walk(mainMenu)
        mainMenu.update()
    }

    func bindWindowLifecycleIfNeeded() {
        // Window actions are registered by MainSceneHost.onAppear
    }

    func handleDroppedURLs(_ urls: [URL], preferMainWindowTab: Bool = false) {
        if urls.count == 1, OCRCoordinator.isSingleImageFile(urls[0]) {
            coordinator.processDroppedFile(urls[0])
            if preferMainWindowTab {
                uiState.selectedMainTab = .capture
            }
            return
        }

        let subtitleInputs = SubtitleManager.collectSupportedInputs(from: urls)
        let ocrFiles = BatchOCRManager.collectSupportedFiles(from: urls)
        let docFiles = DocumentConverterService.collectSupportedInputs(from: urls, includePDF: false)

        if !subtitleInputs.isEmpty {
            subtitleManager.addInputs(subtitleInputs, autoStart: settings.subtitleAutoStartOnDrop)
            if preferMainWindowTab {
                uiState.selectedMainTab = .subtitle
            } else {
                showSubtitleWindow()
            }
        }
        if !ocrFiles.isEmpty {
            batchManager.addInputs(ocrFiles)
            if subtitleInputs.isEmpty {
                if preferMainWindowTab {
                    uiState.selectedMainTab = .batch
                } else {
                    showBatchWindow()
                }
            }
        }
        if !docFiles.isEmpty {
            documentConverter.addInputs(docFiles)
            formatConverterUI.activeMode = .document
            if subtitleInputs.isEmpty && ocrFiles.isEmpty {
                if preferMainWindowTab {
                    uiState.selectedMainTab = .convert
                } else {
                    showMainWindow(tab: .convert)
                }
            }
        }
    }

    func showOnboardingWindow() {
        refreshAllScannedState()
        openOnboardingWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeOnboardingAndOpenMain() {
        WindowIdentity.window("onboarding")?.close()
        showMainWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            if let existing = WindowIdentity.window("main"), existing.isVisible {
                existing.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            } else {
                self.showMainWindow()
            }
        }
    }

    func showSettingsWindow(tab: SettingsTab? = nil) {
        if let tab {
            uiState.selectedSettingsTab = tab
        }
        if uiState.draftPopoverWidgets.isEmpty || tab == .appearance {
            uiState.draftPopoverWidgets = settings.popoverWidgets
            uiState.popoverSaveNotice = nil
        }
        refreshAllScannedState()
        if let existing = WindowIdentity.window("settings") {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            var frame = existing.frame
            if frame.width < 820 || frame.height < 620 {
                let targetW = max(frame.width, 900)
                let targetH = max(frame.height, 680)
                frame.origin.y -= (targetH - frame.height)
                frame.size = NSSize(width: targetW, height: targetH)
                existing.setFrame(frame, display: true)
            }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        openSettingsWindow?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshAllScannedState() {
        Task { [weak self] in
            await self?.refreshAllScannedStateAsync()
        }
    }

    private func refreshAllScannedStateAsync() async {
        let ocrPath = settings.ocrBasePath
        let transPath = settings.transcribeBasePath
        let scanned = await Task.detached(priority: .utility) { () -> (InstalledModels, Bool, Bool, Bool) in
            let models = LocalModelScanner.scanAll(ocrBasePath: ocrPath, transcribeBasePath: transPath)

            let ocrBase = (ocrPath as NSString).expandingTildeInPath
            let py = URL(fileURLWithPath: ocrBase, isDirectory: true).appendingPathComponent(".venv/bin/python").path
            let pythonOK = FileManager.default.isExecutableFile(atPath: py)

            let whisperOK = LocalModelScanner.findWhisperCLI(transcribeBasePath: transPath) != nil
            let ffmpegOK = LocalModelScanner.findExecutable("ffmpeg") != nil
            return (models, pythonOK, whisperOK, ffmpegOK)
        }.value

        uiState.applyScannedState(
            models: scanned.0,
            pythonOK: scanned.1,
            whisperOK: scanned.2,
            ffmpegOK: scanned.3
        )
    }

    func showMainWindow(tab: MainWindowTab? = nil) {
        if let tab {
            uiState.selectedMainTab = tab
        }
        if let existing = WindowIdentity.window("main"), (existing.isVisible || existing.isMiniaturized) {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            var frame = existing.frame
            if frame.width < 760 || frame.height < 560 {
                let targetW = max(frame.width, 860)
                let targetH = max(frame.height, 640)
                frame.origin.y -= (targetH - frame.height)
                frame.size = NSSize(width: targetW, height: targetH)
                existing.setFrame(frame, display: true)
            }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        openMainWindow?()
        if let existing = WindowIdentity.window("main") {
            existing.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func showBatchWindow() {
        openBatchWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSubtitleWindow() {
        let transPath = settings.transcribeBasePath
        Task { [weak self] in
            let scanned = await Task.detached(priority: .utility) {
                LocalModelScanner.scanSpeechModels(transcribeBasePath: transPath)
            }.value
            guard let self else { return }
            self.uiState.installedModels = self.uiState.installedModels.replacingSpeechModels(scanned)
        }
        openSubtitleWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSubtitleEditorWindow() {
        openSubtitleEditorWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func showLexicon() {
        uiState.lexiconBrowser.section = .tree
        showSettingsWindow(tab: .lexicon)
    }

    func showWindow(for job: LongJob) {
        switch job {
        case .batch: showBatchWindow()
        case .subtitle: showSubtitleWindow()
        }
    }

    /// The job's own window, or its page in the main window, is in front.
    private func isShowing(_ job: LongJob) -> Bool {
        guard NSApp.isActive, let id = NSApp.keyWindow?.identifier?.rawValue else { return false }
        if WindowIdentity.matches(id, sceneID: job.rawValue) { return true }
        let tab: MainWindowTab = job == .batch ? .batch : .subtitle
        return WindowIdentity.matches(id, sceneID: "main") && uiState.selectedMainTab == tab
    }

    func markShownJobsSeen() {
        guard jobWatcher.firstUnseenFailure != nil else { return }
        jobWatcher.markShownJobsSeen()
        statusBarController?.update(for: coordinator.status)
    }

    /// 文件 › 打开文件…: images, PDF and comics go to batch OCR, media and subtitles to the subtitle queue.
    func openFiles() {
        let panel = NSOpenPanel()
        let lang = settings.appLanguage
        panel.message = L10n.t("选择图片、PDF、漫画、视频、音频、字幕或文件夹", "Choose images, PDFs, comics, video, audio, subtitles or folders", lang)
        panel.prompt = L10n.t("打开", "Open", lang)
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        let extensions = OCRCoordinator.supportedDropExtensions.union(SubtitleManager.supportedAllInputExtensions).union(["cbz", "zip"])
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { handleDroppedURLs(panel.urls) }
    }

    func showUpdateSettings() {
        showSettingsWindow(tab: .general)
        let title = L10n.t("更新", "Updates", settings.appLanguage)
        Task { [uiState] in
            try? await Task.sleep(for: .milliseconds(200))
            uiState.settingsScrollTarget = title
        }
    }

    /// Shows the update card; looks for a version unless one was already found.
    func checkForAppUpdates() {
        showUpdateSettings()
        if !appUpdater.state.hasActionableUpdate {
            appUpdater.checkForUpdates(settings: settings, userInitiated: true)
        }
    }

    /// Turning it on opens a port, so the page with the address and the access code comes up with it.
    func toggleLANService() {
        settings.lanWebEnabled.toggle()
        if settings.lanWebEnabled { showSettingsWindow(tab: .lan) }
        Task { await lanProxy.applySettings() }
    }

    func toggleMeetingRecording() {
        meetingRecorder.toggleRecording(settings: settings)
    }

    // MARK: - Dock menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let lang = settings.appLanguage
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add(L10n.t("截屏识别", "Capture Screenshot OCR", lang), #selector(dockCapture))
        add(L10n.t("滚动长截屏", "Scrolling Screenshot", lang), #selector(dockScrollCapture))
        add(L10n.t("屏幕取色器", "Screen Color Picker", lang), #selector(dockColorPicker))
        add(meetingRecorder.menuTitle(lang), #selector(dockToggleRecording), enabled: meetingRecorder.canToggle)
        menu.addItem(.separator())
        add(L10n.t("打开文件…", "Open Files…", lang), #selector(dockOpenFiles))
        return menu
    }

    @objc private func dockCapture() { coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false) }
    @objc private func dockScrollCapture() { startScrollCapture() }
    @objc private func dockColorPicker() { startColorPicker() }
    @objc private func dockToggleRecording() { toggleMeetingRecording() }
    @objc private func dockOpenFiles() { openFiles() }

    func startColorPicker() {
        colorPickerService.startPicking(settings: settings)
    }

    func startScrollCapture() {
        scrollCaptureController.startScrollCapture()
    }

    func syncPopoverSizeFromSettings() {
        statusBarController?.syncPopoverSizeFromSettings()
    }

    func applyAppearanceAndHoverStyle() {
        AppearanceManager.apply(settings.appAppearanceMode)
        uiState.parallaxStore.hoverStyle = settings.buttonHoverStyle
        uiState.appearancePreviewParallax.hoverStyle = settings.buttonHoverStyle
        statusBarController?.syncAppearance()
    }

    /// At launch and after a settings import. A shortcut that is taken is named, with a way to change it.
    func registerAllGlobalHotKeys() {
        let failures = hotKeyManager.registerAll([
            (.screenshotOCR, settings.activeHotKey, { [weak self] in self?.coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false) }),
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
        if let notice = HotKeyFailure.notice(failures, lang: settings.appLanguage, openSettings: { [weak self] in self?.showSettingsWindow(tab: .general) }) {
            hudController?.show(notice)
        }
    }

    private static func makeStreamingOCRHandler(
        settings: AppSettings,
        mlxManager: MLXServerManager
    ) -> ScrollSliceOCRHandler {
        { sliceCG in
            do {
                let (routingMode, cpuOnly) = await MainActor.run {
                    (settings.routingMode, settings.computeDeviceMode == .cpuOnly)
                }
                let visionEngine = VisionOCREngine()
                let vision = try await visionEngine.recognize(cgImage: sliceCG, cpuOnly: cpuOnly)
                if routingMode != .visionOnly {
                    let geometry = ImageGeometry(pixelWidth: sliceCG.width, pixelHeight: sliceCG.height)
                    let routeDecision = OCRRouter.decide(geometry: geometry, vision: vision, mode: routingMode)
                    let (serverWarm, baseURL, vlmModel, layoutModel) = await MainActor.run {
                        (mlxManager.status.isWarm, mlxManager.baseURL, settings.selectedVLMModel, settings.selectedLayoutModel)
                    }
                    if routeDecision.useMLX && (routingMode == .alwaysMLX || serverWarm) {
                        var activeBaseURL = baseURL
                        if routingMode == .alwaysMLX && !serverWarm {
                            if let startedURL = try? await mlxManager.ensureRunning() {
                                activeBaseURL = startedURL
                            }
                        }
                        let tempURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("localocr_scroll_slice_\(UUID().uuidString).png")
                        defer { try? FileManager.default.removeItem(at: tempURL) }
                        let rep = NSBitmapImageRep(cgImage: sliceCG)
                        if let pngData = rep.representation(using: .png, properties: [:]),
                           (try? pngData.write(to: tempURL, options: .atomic)) != nil,
                           let mlxRes = try? await MLXOCRClient().recognize(
                               fileURL: tempURL,
                               serverBaseURL: activeBaseURL,
                               vlmModel: vlmModel,
                               layoutModel: layoutModel
                           ) {
                            let md = mlxRes.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !md.isEmpty { return md }
                        }
                    }
                }
                let trimmed = vision.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            } catch {
                return nil
            }
        }
    }

    private func hideMainWindowForCapture() -> Bool {
        var didHide = false
        if let window = WindowIdentity.window("main"), window.isVisible {
            window.orderOut(nil)
            didHide = true
        }
        return didHide
    }
}
