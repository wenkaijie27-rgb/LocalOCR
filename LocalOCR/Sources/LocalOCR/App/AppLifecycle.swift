import AppKit
import LocalOCRCore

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
    let downloadManager = ModelDownloadManager()
    let setupManager = EnvironmentSetupManager()
    let updateChecker = ModelUpdateChecker()
    let appUpdater = AppUpdateManager(edition: .full)
    let termPackManager = TermPackManager()
    let hotKeyManager = HotKeyManager()
    let colorPickerService = ScreenColorPickerService()
    let scrollCaptureController: ScrollCaptureController
    let meetingRecorder = MeetingRecorderService()
    let uiState: UIInteractionState

    var openMainWindow: (() -> Void)?
    var openBatchWindowAction: (() -> Void)?
    var openSubtitleWindowAction: (() -> Void)?
    var openOnboardingWindowAction: (() -> Void)?
    var openSettingsWindow: (() -> Void)?

    private var statusBarController: StatusBarController?
    private var hudController: HUDController?
    private var colorHUDController: ColorPickedHUDController?

    override init() {
        let settings = AppSettings()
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
        let coordinator = OCRCoordinator(settings: settings, mlxManager: mlxManager, lexiconStore: lexiconStore)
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
        self.uiState = state
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        _ = setupManager.syncBundledRuntimeIfNeeded(ocrBasePath: settings.ocrBasePath)
        applyAppearanceAndHoverStyle()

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
            uiState: uiState,
            updateChecker: updateChecker,
            openMainWindow: { [weak self] in self?.showMainWindow() },
            openBatchWindow: { [weak self] in self?.showBatchWindow() },
            openSubtitleWindow: { [weak self] in self?.showSubtitleWindow() },
            openMeetingTab: { [weak self] in self?.showMainWindow(tab: .meeting) },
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
        coordinator.onClipboardTranslationUpdated = { [weak self] _, translatedText in
            self?.hudController?.showClipboardTranslationNotice(preview: translatedText)
        }
        batchManager.onProgressChanged = { [weak self] _ in
            guard let self else { return }
            self.statusBarController?.update(for: self.coordinator.status)
        }
        subtitleManager.onProgressChanged = { [weak self] _ in
            guard let self else { return }
            self.statusBarController?.update(for: self.coordinator.status)
        }
        subtitleManager.onCompletedSound = { [weak self] in
            self?.coordinator.playFeedbackSoundIfEnabled()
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
            if self.uiState.discoveredModels.vlmModels.isEmpty {
                await self.refreshAllScannedStateAsync()
            }
            await self.updateChecker.checkForUpdates(
                installedOCR: self.uiState.discoveredModels,
                installedWhisper: self.uiState.discoveredWhisperModels,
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

        if settings.lanWebEnabled {
            let proxy = lanProxy
            let port = settings.lanWebPort
            Task {
                await proxy.start(port: port)
            }
        }

        if !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.showOnboardingWindow()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        subtitleManager.cancel()
        lanProxy.stop()
        downloadManager.cancel()
        mlxManager.shutdownSynchronously()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
            return false
        }
        return true
    }

    func bindWindowLifecycleIfNeeded() {
        // Window actions are registered by MainSceneHost.onAppear
    }

    func handleDroppedURLs(_ urls: [URL]) {
        let subtitleInputs = SubtitleManager.collectSupportedInputs(from: urls)
        let ocrFiles = BatchOCRManager.collectSupportedFiles(from: urls)

        if !subtitleInputs.isEmpty {
            subtitleManager.addInputs(subtitleInputs, autoStart: settings.subtitleAutoStartOnDrop)
            showSubtitleWindow()
        }
        if !ocrFiles.isEmpty {
            batchManager.addInputs(ocrFiles)
            if subtitleInputs.isEmpty {
                showBatchWindow()
            }
        }
    }

    func showOnboardingWindow() {
        refreshAllScannedState()
        openOnboardingWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeOnboardingAndOpenMain() {
        for window in NSApp.windows where window.identifier?.rawValue.contains("onboarding") == true || window.title.contains("LocalOCR") && window.title.contains("Welcome") || window.title == "欢迎使用 LocalOCR" {
            window.close()
        }
        showMainWindow()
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
        if let existing = NSApp.windows.first(where: {
            $0.identifier?.rawValue.contains("settings") == true || $0.title.contains("设置") || $0.title.contains("Settings")
        }) {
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
        let scanned = await Task.detached(priority: .utility) { () -> (DiscoveredModels, [DiscoveredWhisperModel], Bool, Bool, Bool) in
            let models = LocalModelScanner.scan(ocrBasePath: ocrPath)
            let whisper = LocalModelScanner.scanWhisperModels(transcribeBasePath: transPath)

            let ocrBase = (ocrPath as NSString).expandingTildeInPath
            let py = URL(fileURLWithPath: ocrBase, isDirectory: true).appendingPathComponent(".venv/bin/python").path
            let pythonOK = FileManager.default.isExecutableFile(atPath: py)

            let whisperOK = LocalModelScanner.findWhisperCLI(transcribeBasePath: transPath) != nil
            let ffmpegOK = LocalModelScanner.findExecutable("ffmpeg") != nil
            return (models, whisper, pythonOK, whisperOK, ffmpegOK)
        }.value

        uiState.applyScannedState(
            models: scanned.0,
            whisperModels: scanned.1,
            pythonOK: scanned.2,
            whisperOK: scanned.3,
            ffmpegOK: scanned.4
        )
    }

    func showMainWindow(tab: MainWindowTab? = nil) {
        if let tab {
            uiState.selectedMainTab = tab
        }
        if let existing = NSApp.windows.first(where: {
            $0.identifier?.rawValue.contains("main") == true || $0.title == "LocalOCR"
        }) {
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
                LocalModelScanner.scanWhisperModels(transcribeBasePath: transPath)
            }.value
            self?.uiState.discoveredWhisperModels = scanned
        }
        openSubtitleWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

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

    func registerAllGlobalHotKeys() {
        _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) { [weak self] in
            self?.coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
        }
        _ = hotKeyManager.register(action: .colorPicker, binding: settings.colorPickerHotKey) { [weak self] in
            self?.startColorPicker()
        }
        _ = hotKeyManager.register(action: .scrollCapture, binding: settings.scrollCaptureHotKey) { [weak self] in
            self?.startScrollCapture()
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
        for window in NSApp.windows where (window.identifier?.rawValue.contains("main") == true || window.title == "LocalOCR") && window.isVisible {
            window.orderOut(nil)
            didHide = true
        }
        return didHide
    }
}
