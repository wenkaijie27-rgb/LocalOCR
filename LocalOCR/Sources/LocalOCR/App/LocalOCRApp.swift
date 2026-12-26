import AppKit
import LocalOCRCore
import SwiftUI

@main
@MainActor
enum PicktypeEntryPoint {
    static func main() {
        if PicktypeCLIRunner.shouldHandle(arguments: CommandLine.arguments) {
            let code = PicktypeCLIRunner.run(arguments: CommandLine.arguments, isLite: false)
            Foundation.exit(code)
        }
        LocalOCRApp.main()
    }
}

struct LocalOCRApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle

    private func t(_ zh: String, _ en: String) -> String {
        L10n.t(zh, en, lifecycle.settings.appLanguage)
    }

    var body: some Scene {
        Window("Picktype", id: "main") {
            MainSceneHost(lifecycle: lifecycle)
                .modifier(SceneOpenerRegistrar(lifecycle: lifecycle))
                .frame(minWidth: 760, minHeight: 560)
                .preferredColorScheme(lifecycle.settings.appAppearanceMode.colorScheme)
        }
        .defaultSize(width: 860, height: 640)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            LocalOCRMenuCommands(lifecycle: lifecycle)
        }

        Window(t("批量 OCR", "Batch OCR"), id: "batch") {
            BatchOCRWindowView(
                settings: lifecycle.settings,
                batchManager: lifecycle.batchManager,
                uiState: lifecycle.uiState,
                lexiconStore: lifecycle.lexiconStore,
                openLexicon: {
                    lifecycle.uiState.lexiconBrowser.section = .session
                    lifecycle.showSettingsWindow(tab: .lexicon)
                }
            )
            .navigationTitle(t("批量 OCR", "Batch OCR"))
            .modifier(SceneOpenerRegistrar(lifecycle: lifecycle))
            .frame(minWidth: 620, minHeight: 580)
            .preferredColorScheme(lifecycle.settings.appAppearanceMode.colorScheme)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 660, height: 650)
        .windowResizability(.contentMinSize)

        Window(t("视频生成字幕", "Subtitles"), id: "subtitle") {
            SubtitleWindowView(
                settings: lifecycle.settings,
                subtitleManager: lifecycle.subtitleManager,
                lexiconStore: lifecycle.lexiconStore,
                uiState: lifecycle.uiState,
                openSubtitleSettings: {
                    lifecycle.uiState.lexiconBrowser.section = .tree
                    lifecycle.showSettingsWindow(tab: .lexicon)
                }
            )
            .navigationTitle(t("视频生成字幕", "Subtitles"))
            .modifier(SceneOpenerRegistrar(lifecycle: lifecycle))
            .frame(minWidth: 600, minHeight: 560)
            .preferredColorScheme(lifecycle.settings.appAppearanceMode.colorScheme)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 650, height: 640)
        .windowResizability(.contentMinSize)

        Window(t("字幕校对", "Subtitle Proofreading"), id: "subtitleEditor") {
            SubtitleEditorView(
                settings: lifecycle.settings,
                session: lifecycle.uiState.subtitleProofread,
                subtitleManager: lifecycle.subtitleManager,
                lexiconStore: lifecycle.lexiconStore,
                uiState: lifecycle.uiState
            )
            .navigationTitle(t("字幕校对", "Subtitle Proofreading"))
            .modifier(SceneOpenerRegistrar(lifecycle: lifecycle))
            .frame(minWidth: 720, minHeight: 520)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 820, height: 680)
        .windowResizability(.contentMinSize)

        Window(t("欢迎使用 Picktype", "Welcome to Picktype"), id: "onboarding") {
            OnboardingView(
                settings: lifecycle.settings,
                modelInstaller: lifecycle.modelInstaller,
                setupManager: lifecycle.setupManager,
                uiState: lifecycle.uiState,
                onRefreshAll: {
                    lifecycle.refreshAllScannedState()
                },
                onFinish: {
                    lifecycle.closeOnboardingAndOpenMain()
                }
            )
            // Capped so a restored or zoomed window never stretches the steps across the screen.
            .navigationTitle(t("欢迎使用 Picktype", "Welcome to Picktype"))
            .modifier(SceneOpenerRegistrar(lifecycle: lifecycle))
            .frame(minWidth: 640, maxWidth: 880, minHeight: 580, maxHeight: 900)
            .preferredColorScheme(lifecycle.settings.appAppearanceMode.colorScheme)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 720, height: 640)
        .windowResizability(.contentSize)

        Window(t("Picktype 设置", "Picktype Settings"), id: "settings") {
            SettingsView(
                settings: lifecycle.settings,
                coordinator: lifecycle.coordinator,
                batchManager: lifecycle.batchManager,
                subtitleManager: lifecycle.subtitleManager,
                glossaryStore: lifecycle.glossaryStore,
                termPackManager: lifecycle.termPackManager,
                lexiconStore: lifecycle.lexiconStore,
                hotKeyManager: lifecycle.hotKeyManager,
                colorPickerService: lifecycle.colorPickerService,
                lanProxy: lifecycle.lanProxy,
                modelInstaller: lifecycle.modelInstaller,
                setupManager: lifecycle.setupManager,
                updateChecker: lifecycle.updateChecker,
                appUpdater: lifecycle.appUpdater,
                configUndoManager: lifecycle.configUndoManager,
                localMCPServer: lifecycle.localMCPServer,
                uiState: lifecycle.uiState,
                openOnboarding: {
                    lifecycle.showOnboardingWindow()
                },
                onStartColorPicker: {
                    lifecycle.startColorPicker()
                },
                onStartScrollCapture: {
                    lifecycle.startScrollCapture()
                },
                onPopoverLayoutChanged: {
                    lifecycle.syncPopoverSizeFromSettings()
                },
                onAppearanceChanged: {
                    lifecycle.applyAppearanceAndHoverStyle()
                },
                onUndoConfig: {
                    lifecycle.undoConfigurationChange()
                },
                onRedoConfig: {
                    lifecycle.redoConfigurationChange()
                },
                onAdvancedConfigChanged: {
                    Task { await lifecycle.mlxManager.syncAdvancedRuntimeConfig() }
                },
                onSyncMCPServer: {
                    lifecycle.syncLocalMCPServerState()
                },
                onApplyFixPatch: { preview in
                    lifecycle.applyFixPatch(preview)
                },
                onSettingsImported: {
                    lifecycle.applyAppearanceAndHoverStyle()
                    lifecycle.registerAllGlobalHotKeys()
                    lifecycle.syncPopoverSizeFromSettings()
                    lifecycle.refreshAllScannedState()
                    Task {
                        await lifecycle.mlxManager.syncComputeDevice(lifecycle.settings.computeDeviceMode)
                        await lifecycle.mlxManager.syncAdvancedRuntimeConfig()
                        await lifecycle.lanProxy.applySettings()
                    }
                }
            )
            .navigationTitle(t("Picktype 设置", "Picktype Settings"))
            .modifier(SceneOpenerRegistrar(lifecycle: lifecycle))
            .frame(minWidth: 820, minHeight: 600)
            .preferredColorScheme(lifecycle.settings.appAppearanceMode.colorScheme)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 860, height: 640)
        .windowResizability(.contentMinSize)
    }
}

private struct SceneOpenerRegistrar: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    let lifecycle: AppLifecycle

    func body(content: Content) -> some View {
        content.onAppear {
            let action = openWindow
            lifecycle.openMainWindow = {
                action(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openBatchWindowAction = {
                action(id: "batch")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openSubtitleWindowAction = {
                action(id: "subtitle")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openSubtitleEditorWindowAction = {
                action(id: "subtitleEditor")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openOnboardingWindowAction = {
                action(id: "onboarding")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openSettingsWindow = {
                action(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.bindWindowLifecycleIfNeeded()
        }
    }
}

private struct MainSceneHost: View {
    let lifecycle: AppLifecycle

    var body: some View {
        MainWindowView(
            coordinator: lifecycle.coordinator,
            batchManager: lifecycle.batchManager,
            subtitleManager: lifecycle.subtitleManager,
            mediaConverter: lifecycle.mediaConverter,
            documentConverter: lifecycle.documentConverter,
            formatConverterUI: lifecycle.formatConverterUI,
            colorPickerService: lifecycle.colorPickerService,
            meetingRecorder: lifecycle.meetingRecorder,
            lexiconStore: lifecycle.lexiconStore,
            settings: lifecycle.settings,
            mlxManager: lifecycle.mlxManager,
            updateChecker: lifecycle.updateChecker,
            uiState: lifecycle.uiState,
            openBatchWindow: {
                lifecycle.showBatchWindow()
            },
            openSubtitleWindow: {
                lifecycle.showSubtitleWindow()
            },
            openSettings: {
                lifecycle.showSettingsWindow()
            },
            onStartScrollCapture: {
                lifecycle.startScrollCapture()
            },
            onStartColorPicker: {
                lifecycle.startColorPicker()
            },
            onDroppedURLs: { urls in
                lifecycle.handleDroppedURLs(urls, preferMainWindowTab: true)
            }
        )
        .onChange(of: lifecycle.uiState.selectedMainTab) { _, _ in
            lifecycle.markShownJobsSeen()
        }
    }
}

private struct LocalOCRMenuCommands: Commands {
    let lifecycle: AppLifecycle

    private var lang: AppLanguage { lifecycle.settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    /// Only a global shortcut that works is shown.
    private func shortcut(_ action: HotKeyAction) -> KeyboardShortcut? {
        lifecycle.hotKeyManager.binding(for: action)?.keyboardShortcut
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(t("关于 Picktype", "About Picktype")) {
                NSApp.orderFrontStandardAboutPanel(nil)
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button(t("设置…", "Settings…")) {
                lifecycle.showSettingsWindow()
            }
            .keyboardShortcut(",", modifiers: .command)

            Button(t("界面外观与状态栏弹窗…", "Appearance & Popover Studio…")) {
                lifecycle.showSettingsWindow(tab: .appearance)
            }

            Button(t("检查应用更新…", "Check for App Updates…")) {
                lifecycle.checkForAppUpdates()
            }

            Button(t("重新运行引导向导…", "Welcome & Setup Wizard…")) {
                lifecycle.showOnboardingWindow()
            }
        }

        CommandGroup(replacing: .undoRedo) {
            Button(t("撤销", "Undo")) {
                if NSApp.keyWindow?.firstResponder is NSTextView {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else if lifecycle.configUndoManager.canUndo {
                    lifecycle.undoConfigurationChange()
                } else {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button(t("重做", "Redo")) {
                if NSApp.keyWindow?.firstResponder is NSTextView {
                    NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                } else if lifecycle.configUndoManager.canRedo {
                    lifecycle.redoConfigurationChange()
                } else {
                    NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .newItem) {
            Button(t("打开文件…", "Open Files…")) {
                lifecycle.openFiles()
            }
            .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(replacing: .help) {
            Button(t("Picktype 使用说明", "Picktype Guide")) {
                NSWorkspace.shared.open(AppUpdateManager.readmeURL)
            }
            Button(t("欢迎引导…", "Welcome Guide…")) {
                lifecycle.showOnboardingWindow()
            }
        }

        CommandMenu(t("操作", "Actions")) {
            Button(t("截屏识别", "Capture Screenshot OCR")) {
                lifecycle.hotKeyManager.runFromMenu(.screenshotOCR) { lifecycle.coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false) }
            }
            .keyboardShortcut(shortcut(.screenshotOCR))

            Button(t("滚动长截屏", "Scrolling Screenshot")) {
                lifecycle.hotKeyManager.runFromMenu(.scrollCapture) { lifecycle.startScrollCapture() }
            }
            .keyboardShortcut(shortcut(.scrollCapture))

            Button(t("屏幕取色器", "Screen Color Picker")) {
                lifecycle.hotKeyManager.runFromMenu(.colorPicker) { lifecycle.startColorPicker() }
            }
            .keyboardShortcut(shortcut(.colorPicker))

            Button(lifecycle.meetingRecorder.menuTitle(lang)) {
                lifecycle.hotKeyManager.runFromMenu(.meetingRecording) { lifecycle.toggleMeetingRecording() }
            }
            .keyboardShortcut(shortcut(.meetingRecording))
            .disabled(!lifecycle.meetingRecorder.canToggle)

            Divider()

            Button(t("复制最新原文", "Copy Latest Source")) {
                if let item = lifecycle.coordinator.latestItem {
                    lifecycle.coordinator.copy(itemID: item.id, format: item.activeFormat)
                }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(lifecycle.coordinator.latestItem?.currentText.isEmpty != false)

            Button(t("复制最新译文", "Copy Latest Translation")) {
                if let id = lifecycle.coordinator.latestItem?.id { lifecycle.coordinator.copyTranslation(itemID: id) }
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(lifecycle.coordinator.latestItem?.translatedText?.isEmpty != false)

            Divider()

            Button(t("批量 OCR / 漫画翻译…", "Batch OCR / Manga PDF…")) {
                lifecycle.showBatchWindow()
            }
            .keyboardShortcut("b", modifiers: .command)

            Button(t("视频生成字幕…", "Video Subtitles…")) {
                lifecycle.showSubtitleWindow()
            }
            .keyboardShortcut("t", modifiers: .command)

            Button(t("字幕校对…", "Proofread Subtitles…")) {
                lifecycle.showSubtitleEditorWindow()
            }

            Button(t("领域词库…", "Domain Lexicon…")) {
                lifecycle.showLexicon()
            }

            Toggle(t("局域网服务", "LAN Service"), isOn: Binding(
                get: { lifecycle.settings.lanWebEnabled },
                set: { _ in lifecycle.toggleLANService() }
            ))

            Divider()

            Button(t("打开主窗口", "Show Main Window")) {
                lifecycle.showMainWindow()
            }
            .keyboardShortcut("1", modifiers: .command)

            Button(t("格式转换…", "Convert Media…")) {
                lifecycle.showMainWindow(tab: .convert)
            }

            Divider()

            Button(t("释放 MLX 显存", "Unload MLX Memory")) {
                lifecycle.coordinator.unloadMLXMemory()
            }
            .disabled(!lifecycle.mlxManager.status.isWarm)

            Button(t("检查直系模型更新", "Check Model Updates")) {
                lifecycle.showSettingsWindow(tab: .models)
                Task {
                    await lifecycle.updateChecker.checkForUpdates(
                        installed: lifecycle.uiState.installedModels,
                        settings: lifecycle.settings,
                        force: true
                    )
                }
            }

            Button(t("打开模型目录", "Open Models Folder")) {
                let target = lifecycle.settings.customModelsDirectoryURL
                try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                NSWorkspace.shared.open(target)
            }
        }
    }
}
