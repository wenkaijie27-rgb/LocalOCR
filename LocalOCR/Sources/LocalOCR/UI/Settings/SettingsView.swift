import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let coordinator: OCRCoordinator
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let glossaryStore: GlossaryStore
    let termPackManager: TermPackManager
    let hotKeyManager: HotKeyManager
    let colorPickerService: ScreenColorPickerService
    let lanProxy: LANProxyServer
    let downloadManager: ModelDownloadManager
    let setupManager: EnvironmentSetupManager
    let updateChecker: ModelUpdateChecker
    let appUpdater: AppUpdateManager
    let uiState: UIInteractionState
    let openOnboarding: () -> Void
    let onStartColorPicker: () -> Void
    let onStartScrollCapture: () -> Void
    let onPopoverLayoutChanged: () -> Void
    let onAppearanceChanged: () -> Void
    let onSettingsImported: () -> Void

    private let translationService = TranslationService()
    private let tmStore = TranslationMemoryStore.shared

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var vlmChoices: [DiscoveredModel] {
        var list = uiState.discoveredModels.vlmModels
        if !list.contains(where: { $0.id == settings.selectedVLMModel }) {
            list.insert(
                DiscoveredModel(
                    id: settings.selectedVLMModel,
                    displayName: URL(fileURLWithPath: settings.selectedVLMModel).lastPathComponent,
                    kind: .vlm,
                    source: t("当前配置", "Current"),
                    path: settings.selectedVLMModel,
                    sizeMB: 0
                ),
                at: 0
            )
        }
        return list
    }

    private var layoutChoices: [DiscoveredModel] {
        var list = uiState.discoveredModels.layoutModels
        if !settings.selectedLayoutModel.isEmpty && !list.contains(where: { $0.id == settings.selectedLayoutModel }) {
            list.insert(
                DiscoveredModel(
                    id: settings.selectedLayoutModel,
                    displayName: URL(fileURLWithPath: settings.selectedLayoutModel).lastPathComponent,
                    kind: .layout,
                    source: t("当前配置", "Current"),
                    path: settings.selectedLayoutModel,
                    sizeMB: 0
                ),
                at: 0
            )
        }
        return list
    }

    private var translationModelChoices: [DiscoveredModel] {
        var list = uiState.discoveredModels.translationModels
        if !list.contains(where: { $0.id == settings.selectedTranslationModel }) {
            list.insert(
                DiscoveredModel(
                    id: settings.selectedTranslationModel,
                    displayName: URL(fileURLWithPath: settings.selectedTranslationModel).lastPathComponent,
                    kind: .translation,
                    source: t("推荐预设", "Preset"),
                    path: settings.selectedTranslationModel,
                    sizeMB: 0
                ),
                at: 0
            )
        }
        return list
    }

    private var whisperChoices: [DiscoveredWhisperModel] {
        var list = uiState.discoveredWhisperModels
        if !list.contains(where: { $0.id == settings.subtitleModel }) {
            list.insert(
                DiscoveredWhisperModel(
                    id: settings.subtitleModel,
                    displayName: settings.subtitleModel,
                    path: settings.whisperModelsDirectoryURL.appendingPathComponent(settings.subtitleModel).path,
                    sizeMB: 0,
                    hasCoreML: false
                ),
                at: 0
            )
        }
        return list
    }

    private var installedIDs: Set<String> {
        Set(
            uiState.discoveredModels.vlmModels.map(\.id)
                + uiState.discoveredModels.layoutModels.map(\.id)
                + uiState.discoveredModels.translationModels.map(\.id)
                + uiState.discoveredModels.comicVisionModels.map(\.id)
        )
    }

    private var installedLowerIDs: Set<String> {
        Set(installedIDs.map { $0.lowercased() })
    }

    private func installedDiscoveredModel(for repoID: String) -> DiscoveredModel? {
        let low = repoID.lowercased()
        let all = uiState.discoveredModels.vlmModels
            + uiState.discoveredModels.layoutModels
            + uiState.discoveredModels.translationModels
            + uiState.discoveredModels.comicVisionModels
        return all.first { $0.id.lowercased() == low }
    }

    private var installedWhisperIDs: Set<String> {
        Set(uiState.discoveredWhisperModels.map(\.id))
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 208)
                .background(.ultraThinMaterial)

            Divider()
                .opacity(0.35)

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .onAppear {
            if uiState.draftPopoverWidgets.isEmpty {
                uiState.draftPopoverWidgets = settings.popoverWidgets
            }
        }
        .alert(
            t("确认卸载术语包？", "Uninstall Terminology Pack?"),
            isPresented: Binding(
                get: { uiState.pendingUninstallTermPack != nil },
                set: { if !$0 { uiState.pendingUninstallTermPack = nil } }
            ),
            presenting: uiState.pendingUninstallTermPack
        ) { pack in
            Button(t("取消", "Cancel"), role: .cancel) {
                uiState.pendingUninstallTermPack = nil
            }
            Button(t("确认删除", "Delete"), role: .destructive) {
                termPackManager.uninstallPack(id: pack.id, settings: settings)
                uiState.pendingUninstallTermPack = nil
            }
        } message: { pack in
            Text(t("将从本地移除「\(pack.name)」（\(pack.termCount) 条词条 · \(pack.formattedSize)），可随时重新下载或导入。", "Will delete \"\(pack.name)\" (\(pack.termCount) entries · \(pack.formattedSize)) from disk."))
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("LocalOCR")
                        .font(.system(size: 14, weight: .semibold))
                    Text(uiState.hardwareProfile.chipFamily.displayName(lang: lang))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ForEach(SettingsTab.allCases) { tab in
                sidebarRow(tab)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                Divider().opacity(0.25)
                Text("MLX: \(coordinator.mlxManager.status.localizedDisplayText(lang))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(settings.computeDeviceMode == .cpuOnly
                    ? t("计算: 纯 CPU 软解", "Compute: CPU Only")
                    : t("计算: 硬件加速", "Compute: GPU / ANE"))
                    .font(.caption2)
                    .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.secondary)
                Text(lanProxy.isRunning ? "LAN: \(t("在线", "Online")) (:\(settings.lanWebPort))" : "LAN: \(t("未开启", "Off"))")
                    .font(.caption2)
                    .foregroundStyle(lanProxy.isRunning ? Color.green : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 10)
    }

    private func sidebarRow(_ tab: SettingsTab) -> some View {
        let selected = uiState.selectedSettingsTab == tab
        let hoverID = "settings-tab-\(tab.rawValue)"
        let hovered = uiState.hoveredID == hoverID
        return Button {
            uiState.selectedSettingsTab = tab
            if tab == .appearance && uiState.draftPopoverWidgets.isEmpty {
                uiState.draftPopoverWidgets = settings.popoverWidgets
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? .white : .accentColor)
                Text(tab.localizedTitle(lang))
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .white : .primary)
                Spacer(minLength: 4)
                tabBadge(for: tab, selected: selected)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 36, alignment: .leading)
            .background(
                selected
                    ? Color.accentColor
                    : (hovered ? Color.primary.opacity(0.08) : Color.clear),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                uiState.hoveredID = hoverID
                NSCursor.pointingHand.push()
            } else {
                if uiState.hoveredID == hoverID { uiState.hoveredID = nil }
                NSCursor.pop()
            }
        }
    }

    @ViewBuilder
    private func tabBadge(for tab: SettingsTab, selected: Bool) -> some View {
        switch tab {
        case .general where appUpdater.state.hasActionableUpdate:
            Circle().fill(selected ? .white : .red).frame(width: 8, height: 8)
        case .ocr where coordinator.mlxManager.status.isWarm:
            Circle().fill(selected ? .white : .green).frame(width: 7, height: 7)
        case .subtitle where subtitleManager.jobState.isRunning:
            Circle().fill(selected ? .white : .orange).frame(width: 7, height: 7)
        case .models where updateChecker.hasUnreadUpgrades:
            Circle().fill(selected ? .white : .red).frame(width: 8, height: 8)
        case .lan where lanProxy.isRunning:
            Circle().fill(selected ? .white : .green).frame(width: 7, height: 7)
        default:
            EmptyView()
        }
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(uiState.selectedSettingsTab.localizedTitle(lang))
                    .font(.title2.weight(.semibold))
                Text(uiState.selectedSettingsTab.localizedSubtitle(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)

            switch uiState.selectedSettingsTab {
            case .general:
                ScrollView(.vertical) {
                    generalTab
                        .padding(.bottom, 6)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .appearance:
                ScrollView(.vertical) {
                    appearanceAndPopoverTab
                        .padding(.bottom, 6)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .ocr:
                ScrollView(.vertical) {
                    ocrTab
                        .padding(.bottom, 6)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .translation:
                ScrollView(.vertical) {
                    translationTab
                        .padding(.bottom, 6)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .subtitle:
                ScrollView(.vertical) {
                    subtitleTab
                        .padding(.bottom, 6)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .models:
                modelsTab
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .lan:
                ScrollView(.vertical) {
                    lanTab
                        .padding(.bottom, 6)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            }
        }
    }

    // MARK: - Tab 1: General, Custom Shortcut & Sound

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: t("界面语言、自定义快捷键与声音反馈", "Language, Custom Hotkey & Sound")) {
                VStack(alignment: .leading, spacing: 11) {
                    settingRow(title: t("界面语言", "Interface Language")) {
                        Picker("", selection: $settings.appLanguage) {
                            ForEach(AppLanguage.allCases) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    Divider().opacity(0.22)

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t("全局截屏识别快捷键", "Global Capture Shortcut"))
                                .font(.callout)
                            Text(t("点击右侧录制按钮后直接按下想要使用的组合键", "Click record and press any ⌘/⌥/⌃ combo or F-key"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HotKeyRecorderButton(
                            currentLabel: settings.activeHotKeyLabel,
                            lang: lang,
                            recorderState: uiState.hotKeyRecorder,
                            hotKeyManager: hotKeyManager,
                            action: .screenshotOCR,
                            onRestoreExisting: {
                                _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) {
                                    coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                                }
                            },
                            onCommitBinding: { binding in
                                let ok = hotKeyManager.register(action: .screenshotOCR, binding: binding) {
                                    coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                                }
                                if ok {
                                    settings.customHotKey = binding
                                } else {
                                    _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) {
                                        coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                                    }
                                }
                                return ok
                            }
                        )
                    }

                    HStack(spacing: 6) {
                        Text(t("快速预设：", "Presets:"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(HotKeyPreset.allCases) { preset in
                            let isCurrent = settings.customHotKey == nil && settings.hotKeyPreset == preset
                            Button(preset.displayLabel) {
                                uiState.hotKeyRecorder.stopRecording()
                                settings.customHotKey = nil
                                settings.hotKeyPreset = preset
                                _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) {
                                    coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                                }
                            }
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .buttonStyle(.bordered)
                            .tint(isCurrent ? .accentColor : .secondary)
                            .controlSize(.mini)
                        }
                        Spacer()
                    }

                    Divider().opacity(0.22)

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t("全局屏幕取色快捷键", "Color Picker Shortcut"))
                                .font(.callout)
                            Text(t("一键呼出像素放大镜取色并自动复制色号", "Launch pixel loupe color picker & copy value"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HotKeyRecorderButton(
                            currentLabel: settings.colorPickerHotKey.displayLabel,
                            lang: lang,
                            recorderState: uiState.colorHotKeyRecorder,
                            hotKeyManager: hotKeyManager,
                            action: .colorPicker,
                            onRestoreExisting: {
                                _ = hotKeyManager.register(action: .colorPicker, binding: settings.colorPickerHotKey) {
                                    onStartColorPicker()
                                }
                            },
                            onCommitBinding: { binding in
                                let ok = hotKeyManager.register(action: .colorPicker, binding: binding) {
                                    onStartColorPicker()
                                }
                                if ok {
                                    settings.colorPickerHotKey = binding
                                } else {
                                    _ = hotKeyManager.register(action: .colorPicker, binding: settings.colorPickerHotKey) {
                                        onStartColorPicker()
                                    }
                                }
                                return ok
                            }
                        )
                    }

                    Divider().opacity(0.22)

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t("全局滚动长截屏快捷键", "Scroll Capture Shortcut"))
                                .font(.callout)
                            Text(t("一键框选区域开始实时长截图拼接与 OCR", "Start region selection for scrolling screenshot & OCR"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HotKeyRecorderButton(
                            currentLabel: settings.scrollCaptureHotKey.displayLabel,
                            lang: lang,
                            recorderState: uiState.scrollHotKeyRecorder,
                            hotKeyManager: hotKeyManager,
                            action: .scrollCapture,
                            onRestoreExisting: {
                                _ = hotKeyManager.register(action: .scrollCapture, binding: settings.scrollCaptureHotKey) {
                                    onStartScrollCapture()
                                }
                            },
                            onCommitBinding: { binding in
                                let ok = hotKeyManager.register(action: .scrollCapture, binding: binding) {
                                    onStartScrollCapture()
                                }
                                if ok {
                                    settings.scrollCaptureHotKey = binding
                                } else {
                                    _ = hotKeyManager.register(action: .scrollCapture, binding: settings.scrollCaptureHotKey) {
                                        onStartScrollCapture()
                                    }
                                }
                                return ok
                            }
                        )
                    }

                    Divider().opacity(0.22)

                    HStack {
                        Toggle(t("启用截屏快门音与识别完成提示音", "Play shutter sound on capture & chime on OCR completion"), isOn: $settings.playSound)
                            .font(.callout)
                        Spacer()
                        Button(t("试听快门", "Test Shutter")) {
                            SoundFeedbackService.shared.play(.captureShutter, enabled: true)
                        }
                        .controlSize(.small)
                        Button(t("试听完成", "Test Complete")) {
                            SoundFeedbackService.shared.play(.ocrComplete, enabled: true)
                        }
                        .controlSize(.small)
                    }

                    Divider().opacity(0.22)

                    HStack {
                        Button(t("重新打开欢迎与环境配置引导", "Open Setup & Onboarding Wizard")) {
                            openOnboarding()
                        }
                        Spacer()
                        Button(t("重新检测本地环境", "Re-check Local Runtime")) {
                            uiState.refreshEnvironmentStatus(
                                ocrBasePath: settings.ocrBasePath,
                                transcribeBasePath: settings.transcribeBasePath
                            )
                            Task {
                                let ok = await coordinator.mlxManager.refreshHealth()
                                uiState.settingsHealthResult = ok
                                    ? t("MLX 后台服务在线 (127.0.0.1:8765)", "MLX service online (127.0.0.1:8765)")
                                    : (uiState.envStatusPythonOK
                                        ? t("本地 Python/MLX 环境完整（按需自动唤醒）", "Local Python/MLX ready (auto-starts on demand)")
                                        : t("未检测到 .venv Python 环境", "Missing .venv Python environment"))
                            }
                        }
                    }
                }
            }

            settingsCard(title: t("屏幕取色器 & 滚动长截屏设置", "Color Picker & Scrolling Screenshot")) {
                VStack(alignment: .leading, spacing: 10) {
                    settingRow(title: t("取色默认复制格式", "Default Color Format")) {
                        HStack(spacing: 8) {
                            Picker("", selection: $settings.colorCopyFormat) {
                                ForEach(ColorCopyFormat.allCases) { fmt in
                                    Text(fmt.localizedLabel(lang)).tag(fmt)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)

                            Button(t("立即取色", "Pick Color")) {
                                onStartColorPicker()
                            }
                            .controlSize(.small)
                        }
                    }

                    Divider().opacity(0.22)

                    Toggle(t("长截屏默认添加 macOS 原生窗口阴影（按住 ⌥ 点完成可单次去除）", "Add macOS drop shadow to scroll captures (Hold ⌥ on Done to skip once)"), isOn: $settings.scrollCaptureIncludeShadow)
                        .font(.callout)

                    Toggle(t("长截屏边滚边拼接实时运行 OCR（结束即出 Markdown）", "Stream OCR while scrolling so Markdown is ready immediately"), isOn: $settings.scrollCaptureAutoOCR)
                        .font(.callout)

                    HStack(spacing: 10) {
                        Text(t("长图保存目录", "Save Folder")).font(.callout).frame(width: 90, alignment: .leading)
                        TextField(t("长截屏导出目录", "Scroll capture export folder"), text: $settings.scrollCaptureOutputDir)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button(t("浏览…", "Browse…")) {
                            chooseDirectory { settings.scrollCaptureOutputDir = $0 }
                        }
                        Button(t("打开", "Open")) {
                            openModelFolder(settings.scrollCaptureOutputDirectoryURL)
                        }
                    }

                    HStack {
                        Text(t("支持导出格式：PNG / JPEG / HEIC / PDF / Markdown (.md)", "Supported exports: PNG, JPEG, HEIC, PDF, Markdown (.md)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(t("开始滚动长截屏", "Start Scroll Capture")) {
                            onStartScrollCapture()
                        }
                        .controlSize(.small)
                    }
                }
            }

            settingsCard(title: t("Apple Silicon M1–M6 自适应硬件档案与组件状态", "Apple Silicon M1–M6 Hardware Profile & Runtime")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: uiState.hardwareProfile.hasGPUNeuralAccelerators ? "cpu.fill" : "memorychip")
                            .foregroundStyle(.tint)
                        Text(uiState.hardwareProfile.summaryBadge(lang: lang))
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text(settings.computeDeviceMode == .cpuOnly
                            ? t("纯 CPU 软解中", "CPU-Only Active")
                            : t("硬件加速已启用", "Hardware Accelerated"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.green).opacity(0.16), in: Capsule())
                            .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.green)
                    }
                    Text(uiState.hardwareProfile.optimizationDetail(lang: lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)

                    Divider().opacity(0.22)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 8) {
                        envRow(t("Apple Vision (含竖排日文)", "Apple Vision (incl. Vertical JP)"), ok: uiState.envStatusVisionOK, detail: t("系统内置", "Built-in"))
                        envRow(t("MLX OCR & 翻译引擎", "MLX OCR & Translation"), ok: uiState.envStatusPythonOK, detail: coordinator.mlxManager.status.localizedDisplayText(lang))
                        envRow("Whisper-CLI (CoreML)", ok: uiState.envStatusWhisperOK, detail: t("\(uiState.discoveredWhisperModels.count) 个模型", "\(uiState.discoveredWhisperModels.count) models"))
                        envRow(t("FFmpeg 音轨提取", "FFmpeg Audio Extract"), ok: uiState.envStatusFFmpegOK, detail: uiState.envStatusFFmpegOK ? t("已就绪", "Ready") : t("缺失", "Missing"))
                    }

                    if let healthResult = uiState.settingsHealthResult {
                        Text(healthResult)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            settingsCard(title: t("本地引擎根目录配置", "Workspace Root Paths")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text(t("OCR 目录", "OCR Dir")).font(.callout).frame(width: 90, alignment: .leading)
                        TextField(t("OCR 根目录", "OCR Root Directory"), text: $settings.ocrBasePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: settings.ocrBasePath) { _, newPath in
                                uiState.refreshModels(ocrBasePath: newPath)
                                uiState.refreshEnvironmentStatus(ocrBasePath: newPath, transcribeBasePath: settings.transcribeBasePath)
                            }
                        Button(t("浏览…", "Browse…")) { chooseDirectory { settings.ocrBasePath = $0 } }
                    }

                    HStack(spacing: 10) {
                        Text(t("字幕目录", "Subtitle Dir")).font(.callout).frame(width: 90, alignment: .leading)
                        TextField(t("Transcribe 根目录", "Subtitle Root Directory"), text: $settings.transcribeBasePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: settings.transcribeBasePath) { _, newPath in
                                uiState.refreshWhisperModels(transcribeBasePath: newPath)
                                uiState.refreshEnvironmentStatus(ocrBasePath: settings.ocrBasePath, transcribeBasePath: newPath)
                            }
                        Button(t("浏览…", "Browse…")) { chooseDirectory { settings.transcribeBasePath = $0 } }
                    }
                }
            }

            appUpdateCard

            settingsBackupCard
        }
    }

    private var appUpdateCard: some View {
        settingsCard(title: t("自动检查更新与持久自签无缝升级", "Auto-Update & Persistent-Signing Seamless Upgrade")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(t("当前版本", "Current Version"))
                        .font(.callout)
                    Text(appUpdater.currentVersionBadge)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                    Text(appUpdater.canSelfReplaceCurrentBundle
                        ? t("· 已就绪（升级后保留所有设置与录屏权限）", "· Ready for in-place persistent upgrade")
                        : t("· 开发/只读镜像模式（点击将跳转 Releases 下载页）", "· Dev/RO mode (opens Releases)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(t("立即检查更新", "Check Now")) {
                        appUpdater.checkForUpdates(settings: settings, userInitiated: true)
                    }
                    .controlSize(.small)
                    .disabled(appUpdater.state.isBusy)
                }

                Toggle(t("启动时自动检查 GitHub Releases 最新版本", "Automatically check GitHub Releases for updates"), isOn: $settings.autoCheckAppUpdates)
                    .font(.callout)

                Toggle(t("发现新版本时自动后台下载、去隔离并执行本机持久证书重签", "Auto-download, clear quarantine, and re-sign updates silently"), isOn: $settings.autoDownloadAppUpdates)
                    .font(.caption)
                    .disabled(!settings.autoCheckAppUpdates)

                switch appUpdater.state {
                case .idle:
                    EmptyView()
                case .checking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(t("正在连接 GitHub Releases 检查最新版…", "Checking GitHub Releases…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .upToDate(let ver):
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(t("当前 v\(ver) 已是最新版本 ✓", "v\(ver) is up to date ✓"))
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                case .available(let rel):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                            Text(t("发现新版本 \(rel.tagName)", "Update Available: \(rel.tagName)"))
                                .font(.callout.weight(.semibold))
                            if !rel.formattedSize.isEmpty {
                                Text("(\(rel.formattedSize))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(t("跳过此版本", "Skip")) {
                                appUpdater.skipVersion(rel.tagName, settings: settings)
                            }
                            .controlSize(.mini)
                            Button(t("下载并无缝升级", "Download & Upgrade")) {
                                appUpdater.downloadAndPrepareUpdate(release: rel, settings: settings)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        if !rel.releaseNotes.isEmpty {
                            Text(rel.releaseNotes)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                case .downloading(let rel, let progress):
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(t("正在下载 \(rel.tagName) (\(Int(progress * 100))%)…", "Downloading \(rel.tagName) (\(Int(progress * 100))%)…"))
                                .font(.caption.weight(.medium))
                            Spacer()
                            Button(t("取消", "Cancel")) {
                                appUpdater.cancelUpdate()
                            }
                            .controlSize(.mini)
                        }
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                    }
                case .preparingSignature(let rel):
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(t("正在解压 \(rel.tagName)、剥离隔离标志并用本机持久证书重签…", "Unpacking \(rel.tagName), clearing quarantine & persistent re-signing…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .readyToRestart(let rel, _):
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        Text(t("\(rel.tagName) 已签名就绪，重启后即刻完成升级（全部设置与录屏权限均完整保留）。", "\(rel.tagName) is signed and staged. Restart to apply update with permissions preserved."))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                        Spacer()
                        Button(t("立即重启完成升级", "Restart & Update")) {
                            appUpdater.installAndRelaunch()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                case .failed(let msg):
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                        Spacer()
                        Link(t("Releases 网页", "Releases Page"), destination: AppUpdateManager.releasesWebURL)
                            .font(.caption2)
                    }
                }
            }
        }
    }

    private var settingsBackupCard: some View {
        settingsCard(title: t("配置备份导出与换机一键迁移", "Settings Backup Export & Cross-Mac Restore")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("一键导出快捷键、外观与弹窗控制中心网格、OCR/翻译/字幕与术语纠错设置（出于安全考虑，默认不导出云端 API Key）。", "Export shortcuts, appearance, Control Center grid, OCR/translation/subtitle settings as JSON (API keys stay in Keychain and are excluded)."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(t("同时打包自建术语库与字幕人名/只言片语预设", "Include custom glossaries and subtitle quick name presets"), isOn: Binding(
                    get: { uiState.backupIncludeGlossaries },
                    set: { uiState.backupIncludeGlossaries = $0 }
                ))
                .font(.caption)

                HStack(spacing: 10) {
                    Button {
                        exportSettingsBackup()
                    } label: {
                        Label(t("导出设置备份 (.json)…", "Export Settings Backup…"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        importSettingsBackup()
                    } label: {
                        Label(t("从备份恢复配置…", "Import Settings Backup…"), systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)

                    Spacer()
                }

                if let okMsg = uiState.backupStatusMessage {
                    Text(okMsg).font(.caption2).foregroundStyle(.green)
                }
                if let errMsg = uiState.backupErrorMessage {
                    Text(errMsg).font(.caption2).foregroundStyle(.orange)
                }
            }
        }
    }

    private func envRow(_ title: String, ok: Bool, detail: String) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
                .font(.caption)
            Text(title).font(.caption).lineLimit(1)
            Spacer()
            Text(detail).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Tab 2: Appearance, Hover Effects & Control Center Popover Studio

    private var appearanceAndPopoverTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(title: t("外观主题与按钮交互动效", "Theme Appearance & Button Hover Effects")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("外观模式", "Appearance Mode")) {
                        Picker("", selection: Binding(
                            get: { settings.appAppearanceMode },
                            set: { newMode in
                                settings.appAppearanceMode = newMode
                                onAppearanceChanged()
                            }
                        )) {
                            ForEach(AppAppearanceMode.allCases) { mode in
                                Label(mode.localizedTitle(lang), systemImage: mode.systemImage).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 280)
                    }

                    Divider().opacity(0.22)

                    VStack(alignment: .leading, spacing: 6) {
                        settingRow(title: t("按钮悬停动效", "Button Hover Style")) {
                            Picker("", selection: Binding(
                                get: { settings.buttonHoverStyle },
                                set: { newStyle in
                                    settings.buttonHoverStyle = newStyle
                                    onAppearanceChanged()
                                }
                            )) {
                                ForEach(ButtonHoverStyle.allCases) { style in
                                    Text(style.localizedTitle(lang)).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 340)
                        }

                        Text(settings.buttonHoverStyle.localizedDescription(lang))
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            AppleTVParallaxButton(
                                id: "appearance-preview-accent",
                                store: uiState.appearancePreviewParallax,
                                maxTiltDegrees: 6.5,
                                maxOffset: 5.5,
                                cornerRadius: 14,
                                accentGlow: .accentColor,
                                action: {}
                            ) { parallax, hovered in
                                HStack(spacing: 8) {
                                    Image(systemName: "text.viewfinder")
                                        .font(.system(size: 16, weight: .bold))
                                        .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t("主强调按钮预览", "Accent Button Preview"))
                                            .font(.caption.weight(.bold))
                                        Text(hovered ? t("悬停触发中 · 移开立即复位", "Hovered · Instant Reset on Exit") : t("快速滑过测试复位丝滑度", "Sweep cursor across to test reset"))
                                            .font(.caption2)
                                            .opacity(0.85)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.accentColor.opacity(hovered ? 0.96 : 0.86), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .frame(height: 54)

                            AppleTVParallaxSurface(
                                id: "appearance-preview-glass",
                                store: uiState.appearancePreviewParallax,
                                maxTiltDegrees: 6.5,
                                maxOffset: 5.5,
                                cornerRadius: 14,
                                accentGlow: .cyan
                            ) { parallax, hovered in
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t("功能卡片预览", "Glass Tile Preview"))
                                            .font(.caption.weight(.semibold))
                                        Text(hovered ? t("当前：\(settings.buttonHoverStyle.localizedTitle(lang))", "Active: \(settings.buttonHoverStyle.localizedTitle(lang))") : t("双卡交替划过绝不卡滞", "Zero stuck hover between tiles"))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.primary.opacity(hovered ? 0.10 : 0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .frame(height: 54)
                        }
                        .padding(.top, 2)
                    }
                }
            }

            settingsCard(title: t("场景预设 & 控制中心自由网格（拖拽换位 · 拉角落弧柄自由拉伸）", "WYSIWYG Control Center Grid — Drag Tiles & Stretch Corner Arcs")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(PopoverLayoutPreset.allCases) { preset in
                            Button(preset.localizedTitle(lang)) {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                    settings.popoverWidgets = preset.widgets
                                    uiState.popoverStudio.syncFromSettings(
                                        widgets: preset.widgets,
                                        spans: settings.resolvedWidgetSpansMap(),
                                        width: settings.popoverCustomWidth,
                                        height: settings.popoverCustomHeight,
                                        defaultWidth: 380,
                                        defaultHeight: 500,
                                        force: true
                                    )
                                }
                                uiState.popoverSaveNotice = t("已套用「\(preset.localizedTitle(lang))」✓", "Applied \"\(preset.localizedTitle(lang))\" ✓")
                                onPopoverLayoutChanged()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                        Button(t("恢复默认布局与尺寸", "Reset Default")) {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                settings.popoverWidgets = PopoverLayoutPreset.fullStudio.widgets
                                settings.popoverWidgetSizes = [:]
                                settings.popoverWidgetSpans = [:]
                                settings.popoverCustomWidth = 0
                                settings.popoverCustomHeight = 0
                                uiState.popoverStudio.syncFromSettings(
                                    widgets: PopoverLayoutPreset.fullStudio.widgets,
                                    spans: settings.resolvedWidgetSpansMap(),
                                    width: 0,
                                    height: 0,
                                    defaultWidth: 380,
                                    defaultHeight: 500,
                                    force: true
                                )
                            }
                            uiState.popoverSaveNotice = t("已恢复默认控制中心布局与网格 ✓", "Restored default Control Center grid ✓")
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        Text(t("常见弹窗身材：", "Quick Dimensions:"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button(t("纤细 320×520", "Slender 320×520")) {
                            settings.popoverCustomWidth = 320
                            settings.popoverCustomHeight = 520
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 320, height: 520, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Button(t("均衡 420×530", "Balanced 420×530")) {
                            settings.popoverCustomWidth = 420
                            settings.popoverCustomHeight = 530
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 420, height: 530, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Button(t("宽屏双栏 560×550", "Wide Split 560×550")) {
                            settings.popoverCustomWidth = 560
                            settings.popoverCustomHeight = 550
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 560, height: 550, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Button(t("自动适配", "Auto-Fit")) {
                            settings.popoverCustomWidth = 0
                            settings.popoverCustomHeight = 0
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 0, height: 0, defaultWidth: 380, defaultHeight: 500, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Spacer()
                        if let notice = uiState.popoverSaveNotice {
                            Text(notice).font(.caption2).foregroundStyle(.green)
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 14) {
                // Left/Center: Live 100% Same-Source Popover Stage with Fit-to-Viewport Scaling
                GeometryReader { stageGeo in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 10) {
                            Text(t("拖拽组件磁吸排布或拖出移除 · 拖拽组件右下角弧柄自由拉宽/拉高 · 拖拽弹窗边缘调列数", "Drag tiles to reorder/remove · Drag bottom-right corner arc to resize tile · Drag outer handles to resize popover"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)

                            WYSIWYGResizablePopoverStage(
                                studioState: uiState.popoverStudio,
                                minWidth: 280,
                                maxWidth: 620,
                                minHeight: 280,
                                maxHeight: 580,
                                availableWidth: stageGeo.size.width,
                                availableHeight: stageGeo.size.height,
                                lang: lang,
                                onCommitResize: { w, h in
                                    settings.popoverCustomWidth = w
                                    settings.popoverCustomHeight = h
                                    onPopoverLayoutChanged()
                                }
                            ) {
                                StatusPopoverView(
                                    coordinator: coordinator,
                                    batchManager: batchManager,
                                    subtitleManager: subtitleManager,
                                    mlxManager: coordinator.mlxManager,
                                    colorPickerService: colorPickerService,
                                    settings: settings,
                                    updateChecker: updateChecker,
                                    uiState: uiState,
                                    isEditMode: true,
                                    studioState: uiState.popoverStudio,
                                    closePopover: {},
                                    openUploadBatch: {},
                                    openUploadSubtitle: {},
                                    openBatchWindow: {},
                                    openSubtitleWindow: {},
                                    openMainWindow: {},
                                    openSettings: {},
                                    onStartColorPicker: {},
                                    onStartScrollCapture: {},
                                    onDroppedURLs: { _ in },
                                    onLayoutModeChanged: {}
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        .padding(14)
                    }
                    .macOSInnerTextScrollGutter(trailing: 12, indicatorTrailing: 3)
                    .clipped()
                }
                .frame(maxWidth: .infinity, minHeight: 500)
                .background(
                    LinearGradient(
                        colors: [Color.primary.opacity(0.05), Color.accentColor.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }

                // Right Column: Control Center Component Library
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("控制中心组件库（拖入左侧或一键增删/调尺寸）", "Component Library (Drag or Toggle/Resize)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.vertical) {
                        VStack(spacing: 7) {
                            ForEach(PopoverWidgetID.allCases) { widget in
                                availablePopoverTile(widget)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .macOSInnerTextScrollGutter(trailing: 12, indicatorTrailing: 2)
                }
                .padding(12)
                .frame(width: 268)
                .frame(minHeight: 500, alignment: .topLeading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: PopoverStudioCoordinateSpace.name)
            .overlay(alignment: .topLeading) {
                PopoverStudioFloatingDragCard(studioState: uiState.popoverStudio, lang: lang)
            }
            .onAppear {
                uiState.popoverStudio.syncFromSettings(
                    widgets: settings.popoverWidgets,
                    spans: settings.resolvedWidgetSpansMap(),
                    width: settings.popoverCustomWidth,
                    height: settings.popoverCustomHeight,
                    defaultWidth: 380,
                    defaultHeight: 500
                )
            }
        }
    }

    private func availablePopoverTile(_ widget: PopoverWidgetID) -> some View {
        let alreadyAdded = settings.popoverWidgets.contains(widget)
        let curSpan = settings.widgetSpan(for: widget)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: widget.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(alreadyAdded ? Color.accentColor : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(widget.localizedTitle(lang))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(widget.localizedSubtitle(lang))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if alreadyAdded {
                    Button {
                        guard settings.popoverWidgets.count > 1 else { return }
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                            settings.popoverWidgets.removeAll { $0 == widget }
                            uiState.popoverStudio.liveWidgets = settings.popoverWidgets
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.red.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.popoverWidgets.count <= 1)
                } else {
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                            settings.popoverWidgets.append(widget)
                            uiState.popoverStudio.liveWidgets = settings.popoverWidgets
                        }
                        uiState.popoverSaveNotice = nil
                    } label: {
                        Label(t("添加", "Add"), systemImage: "plus")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }

            HStack(spacing: 6) {
                Text(alreadyAdded
                    ? t("网格跨度 \(curSpan.badgeText) · 可在左侧右下角自由拉伸", "Span \(curSpan.badgeText) · drag corner arc to resize")
                    : t("默认 \(widget.defaultSpan.badgeText) · 拖入左侧自动磁吸排布", "Default \(widget.defaultSpan.badgeText) · drag to insert"))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(alreadyAdded ? 0.055 : 0.025), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(alreadyAdded ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                .onChanged { val in
                    let studio = uiState.popoverStudio
                    if studio.activeDragWidget == nil {
                        studio.beginDrag(
                            widget: widget,
                            origin: alreadyAdded ? .popover : .library,
                            location: val.location,
                            currentWidgets: settings.popoverWidgets
                        )
                    } else {
                        studio.updateDrag(location: val.location)
                    }
                }
                .onEnded { _ in
                    settings.popoverWidgets = uiState.popoverStudio.endDrag()
                }
        )
    }

    // MARK: - Tab 3: OCR Engine

    private var ocrTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: t("识别引擎智能调度策略", "OCR Routing Strategy")) {
                VStack(alignment: .leading, spacing: 10) {
                    settingRow(title: t("截屏 OCR 调度模式", "Screenshot Routing")) {
                        Picker("", selection: $settings.routingMode) {
                            ForEach(RoutingMode.allCases) { mode in
                                Text(mode.localizedDisplayName(lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    Divider().opacity(0.22)

                    settingRow(title: t("批量文档默认引擎", "Default Batch Engine")) {
                        Picker("", selection: $settings.batchEngineMode) {
                            ForEach(BatchEngineMode.allCases) { mode in
                                Text(mode.localizedDisplayName(lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    Text(settings.batchEngineMode.localizedHint(lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            settingsCard(title: t("全链路计算设备（硬件加速 / 纯 CPU 软解）", "Compute Execution Backend (Hardware vs Pure CPU)")) {
                VStack(alignment: .leading, spacing: 9) {
                    settingRow(title: t("全局推理后端", "Compute Device")) {
                        Picker("", selection: $settings.computeDeviceMode) {
                            ForEach(ComputeDeviceMode.allCases) { mode in
                                Text(mode.displayName(lang: lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 310)
                        .onChange(of: settings.computeDeviceMode) { _, newValue in
                            Task { await coordinator.mlxManager.syncComputeDevice(newValue) }
                        }
                    }

                    Text(settings.computeDeviceMode.description(lang: lang))
                        .font(.caption)
                        .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.secondary)
                        .lineSpacing(2)
                }
            }

            settingsCard(title: t("MLX 模型内存管理", "MLX Memory Lifecycle")) {
                VStack(alignment: .leading, spacing: 10) {
                    settingRow(title: t("闲置自动释放", "Idle Unload Timeout")) {
                        Picker("", selection: $settings.mlxIdleTimeoutMinutes) {
                            Text(t("5 分钟", "5 min")).tag(5)
                            Text(t("10 分钟", "10 min")).tag(10)
                            Text(t("30 分钟", "30 min")).tag(30)
                            Text(t("从不释放", "Never")).tag(0)
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }

                    Divider().opacity(0.22)

                    Toggle(t("启动 App 时后台预热 MLX（约占 1.5 GB 统一内存）", "Prewarm MLX on launch (~1.5 GB unified RAM)"), isOn: $settings.prewarmMLXOnLaunch)
                        .font(.callout)

                    HStack {
                        Text("\(t("当前状态", "Status")): \(coordinator.mlxManager.status.localizedDisplayText(lang))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if coordinator.mlxManager.status.isWarm {
                            Button(t("立即释放内存", "Unload Now")) {
                                coordinator.unloadMLXMemory()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            settingsCard(title: t("日文竖排与原位翻译 PDF 能力", "Vertical Japanese & In-Place Translated PDF")) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("竖排日文与气泡聚簇", "Vertical Japanese & Bubble Clustering"))
                            .font(.caption.weight(.semibold))
                        Text(t("自动按「右上 → 左下」列序重排日文对白，避免漫画对话气泡被误判为 Markdown 表格。", "Detects vertical columns and sorts Japanese top-right to bottom-left cleanly."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 36).opacity(0.3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("原位翻译 PDF（保留漫画/插画）", "In-Place Translated PDF (Preserve Art)"))
                            .font(.caption.weight(.semibold))
                        Text(t("通过 CoreML 气泡分割 + LaMa 神经网络无损擦除 + CoreText 竖排/横排矢量叠字。", "Uses CoreML segmentation + LaMa inpainting + CoreText vector typesetting."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Clean Unified Translation & Manga Hub (Zero Void Layout!)

    private var translationTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            translationEngineCard
            translationPersonaAndBehaviorCard
            comicTranslationCard
            glossaryManagerCard
            translationMemoryAndTestCard
        }
        .onAppear {
            if uiState.byokAPIKeyDraft.isEmpty, let saved = KeychainStore.loadAPIKey() {
                uiState.byokAPIKeyDraft = saved
            }
            Task { await refreshTMStats() }
        }
    }

    private var translationEngineCard: some View {
        settingsCard(title: t("全局翻译引擎与 BYOK 云端接口", "Global Translation Engine & BYOK Cloud API")) {
            VStack(alignment: .leading, spacing: 10) {
                settingRow(title: t("默认翻译引擎", "Translation Engine")) {
                    Picker("", selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases) { eng in
                            Text(eng.localizedDisplayName(lang)).tag(eng)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }

                Divider().opacity(0.22)

                settingRow(title: t("默认目标语言", "Default Target Language")) {
                    Picker("", selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                Divider().opacity(0.22)

                settingRow(title: t("本地 MLX 精翻模型", "Local MLX MT Model")) {
                    Picker("", selection: $settings.selectedTranslationModel) {
                        ForEach(translationModelChoices) { model in
                            Text(model.pickerLabel).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 320)
                }

                Text(settings.translationEngine.localizedTierDescription(lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if settings.translationEngine == .customAPI {
                    Divider().opacity(0.25)

                    Text(t("快捷供应商预设 (OpenAI 兼容)", "Quick Provider Presets (OpenAI Compatible)"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        ForEach(BYOKProviderPreset.allCases) { preset in
                            Button(preset == .gemini ? "Gemini" : (preset == .ollama ? "Ollama" : preset.displayName)) {
                                settings.customAPIBaseURL = preset.defaultBaseURL
                                settings.customAPIModel = preset.defaultModel
                                Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                            }
                            .font(.caption2)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }

                    settingRow(title: "Base URL") {
                        TextField("https://api.deepseek.com/v1", text: $settings.customAPIBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 320)
                            .onSubmit { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }
                    }

                    settingRow(title: t("模型名称", "Model ID")) {
                        TextField("deepseek-chat / gpt-4o-mini", text: $settings.customAPIModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 320)
                            .onSubmit { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }
                    }

                    HStack(spacing: 8) {
                        Text("API Key").font(.callout)
                        Spacer()
                        SecureField(t("仅加密保存于 macOS 钥匙串", "Stored encrypted in macOS Keychain"), text: Binding(
                            get: { uiState.byokAPIKeyDraft },
                            set: { uiState.byokAPIKeyDraft = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .frame(width: 240)

                        Button(t("保存", "Save")) {
                            let ok = KeychainStore.saveAPIKey(uiState.byokAPIKeyDraft)
                            uiState.byokKeySavedHint = ok ? t("已存入钥匙串 ✓", "Saved to Keychain ✓") : t("保存失败", "Save Failed")
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                        .controlSize(.small)

                        Button(t("清除", "Clear")) {
                            _ = KeychainStore.deleteAPIKey()
                            uiState.byokAPIKeyDraft = ""
                            uiState.byokKeySavedHint = t("已清除", "Cleared")
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                        .controlSize(.small)
                    }

                    if let hint = uiState.byokKeySavedHint {
                        Text(hint).font(.caption2).foregroundStyle(.green)
                    }
                }
            }
        }
    }

    private var translationPersonaAndBehaviorCard: some View {
        settingsCard(title: t("AI 专家人设与字幕 / 截屏联动", "Translator Persona & Automation Behavior")) {
            VStack(alignment: .leading, spacing: 10) {
                settingRow(title: t("翻译人设风格", "Translation Persona")) {
                    Picker("", selection: $settings.translationPersona) {
                        ForEach(TranslationPersona.allCases) { p in
                            Text(p.localizedDisplayName(lang)).tag(p)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .onChange(of: settings.translationPersona) { _, _ in
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }
                }

                if settings.translationPersona == .custom {
                    TextEditor(text: $settings.customPersonaPrompt)
                        .font(.caption)
                        .frame(height: 58)
                        .padding(6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    Text(settings.translationPersona.systemPrompt())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider().opacity(0.22)

                settingRow(title: t("默认字幕翻译模式", "Subtitle Translation Mode")) {
                    Picker("", selection: $settings.subtitleTranslateMode) {
                        ForEach(SubtitleTranslateMode.allCases) { mode in
                            Text(mode.localizedDisplayName(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 310)
                }

                Divider().opacity(0.22)

                HStack(spacing: 18) {
                    Toggle(t("截屏识别后自动显示双栏译文", "Auto-translate captures in split pane"), isOn: $settings.autoTranslateScreenshot)
                        .font(.caption)
                    Toggle(t("自动将译文（而非原文）写入剪贴板", "Copy translation instead of source text"), isOn: $settings.copyTranslationToClipboard)
                        .font(.caption)
                    Toggle(t("启用本地 SQLite 翻译记忆 (TM)", "Enable SQLite Translation Memory"), isOn: $settings.translationMemoryEnabled)
                        .font(.caption)
                }
            }
        }
    }

    private var comicTranslationCard: some View {
        let hasDetector = installedIDs.contains("ogkalu/comic-text-and-bubble-detector")
            || LocalModelScanner.findComicDetectorONNX(ocrBasePath: settings.ocrBasePath) != nil
        let hasLaMa = installedIDs.contains("mlboydaisuke/LaMa-CoreML")
            || LocalModelScanner.findLaMaCoreMLPackage(ocrBasePath: settings.ocrBasePath) != nil

        return settingsCard(title: t("漫画翻译引擎 2.0（Apple GPU / NPU 视觉加速 · 按需下载）", "Manga Translation Engine 2.0 (Apple GPU / NPU Vision)")) {
            VStack(alignment: .leading, spacing: 10) {
                settingRow(title: t("拟声词 (SFX) 处理策略", "Sound Effects (SFX) Strategy")) {
                    Picker("", selection: $settings.comicSFXStrategy) {
                        ForEach(ComicSFXStrategy.allCases) { st in
                            Text(st.localizedDisplayName(lang)).tag(st)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                    .onChange(of: settings.comicSFXStrategy) { _, _ in
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }
                }

                HStack(spacing: 20) {
                    Toggle(t("竖长气泡自动竖排中文 (CoreText)", "Vertical CJK typesetting in tall bubbles"), isOn: $settings.comicVerticalTypesetting)
                        .font(.caption)
                        .onChange(of: settings.comicVerticalTypesetting) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }

                    Toggle(t("JPEG 流压缩控制输出 PDF 体积", "JPEG stream compression for output PDF size"), isOn: $settings.comicPDFCompressionEnabled)
                        .font(.caption)
                        .onChange(of: settings.comicPDFCompressionEnabled) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                }

                Divider().opacity(0.22)

                HStack(spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: hasDetector ? "checkmark.circle.fill" : "cpu")
                            .foregroundStyle(hasDetector ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("comic-text-detector").font(.caption.weight(.semibold))
                            Text(hasDetector
                                ? t("已安装 · ONNX CoreML GPU/NPU 加速", "Installed · ONNX CoreML GPU/NPU")
                                : t("~44 MB · 未安装时回退纹理启发式", "~44 MB · Heuristic fallback if omitted"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !hasDetector {
                            Button(t("下载 (~44 MB)", "Download")) {
                                downloadManager.download(
                                    repoIDs: ["ogkalu/comic-text-and-bubble-detector"],
                                    ocrBasePath: settings.ocrBasePath,
                                    useMirror: settings.useHFMirror
                                ) {
                                    uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                                }
                            }
                            .controlSize(.small)
                            .disabled(downloadManager.isDownloading)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 8) {
                        Image(systemName: hasLaMa ? "checkmark.circle.fill" : "wand.and.stars")
                            .foregroundStyle(hasLaMa ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("LaMa-CoreML").font(.caption.weight(.semibold))
                            Text(hasLaMa
                                ? t("已安装 · CoreML GPU/ANE 无损修补", "Installed · CoreML GPU/ANE Inpaint")
                                : t("~216 MB · 未安装时回退谐波修复", "~216 MB · Harmonic fallback if omitted"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !hasLaMa {
                            Button(t("下载 (~216 MB)", "Download")) {
                                downloadManager.download(
                                    repoIDs: ["mlboydaisuke/LaMa-CoreML"],
                                    ocrBasePath: settings.ocrBasePath,
                                    useMirror: settings.useHFMirror
                                ) {
                                    uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                                }
                            }
                            .controlSize(.small)
                            .disabled(downloadManager.isDownloading)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }

                if downloadManager.isDownloading || !downloadManager.statusMessage.isEmpty {
                    let clamped = min(1.0, max(0.0, downloadManager.progress ?? 0.0))
                    VStack(alignment: .leading, spacing: 4) {
                        if downloadManager.progress != nil {
                            ProgressView(value: clamped, total: 1.0)
                                .tint(clamped >= 0.999 ? .green : .accentColor)
                        }
                        HStack(spacing: 8) {
                            Text(downloadManager.statusMessage)
                                .font(.caption2)
                                .foregroundStyle(downloadManager.lastError != nil ? Color.red : (clamped >= 0.999 ? Color.green : Color.secondary))
                            Spacer()
                            if downloadManager.progress != nil {
                                Text("\(Int((clamped * 100).rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if downloadManager.isDownloading {
                                Button(t("取消", "Cancel")) { downloadManager.cancel() }.controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
    }

    private var glossaryManagerCard: some View {
        let activeProfile = glossaryStore.activeProfile(idString: settings.activeGlossaryID)

        return settingsCard(title: t("多套专业术语库 (Glossary Manager)", "Terminology Profiles (Glossary Manager)")) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(t("当前生效词库", "Active Profile")).font(.callout)
                    Picker("", selection: $settings.activeGlossaryID) {
                        Text(t("仅回退 terms.txt / 无", "Fallback terms.txt / None")).tag("")
                        ForEach(glossaryStore.profiles) { profile in
                            Text("\(profile.name) (\(profile.entries.count))").tag(profile.id.uuidString)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    .onChange(of: settings.activeGlossaryID) { _, _ in
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }

                    if let profile = activeProfile {
                        Button(role: .destructive) {
                            glossaryStore.deleteProfile(id: profile.id)
                            settings.activeGlossaryID = glossaryStore.profiles.first?.id.uuidString ?? ""
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    TextField(t("新建术语库（如 漫画角色库）", "New profile (e.g. Manga Cast)"), text: Binding(
                        get: { uiState.newGlossaryName },
                        set: { uiState.newGlossaryName = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .frame(width: 190)

                    Button(t("新建", "New")) {
                        let created = glossaryStore.addProfile(name: uiState.newGlossaryName)
                        settings.activeGlossaryID = created.id.uuidString
                        uiState.newGlossaryName = ""
                        uiState.glossaryStatusMessage = t("已创建「\(created.name)」", "Created \"\(created.name)\"")
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }
                    .controlSize(.small)
                }

                if let profile = activeProfile {
                    HStack(spacing: 6) {
                        TextField(t("原文术语", "Source term"), text: Binding(
                            get: { uiState.newTermSource },
                            set: { uiState.newTermSource = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                        Text("→").font(.caption).foregroundStyle(.secondary)

                        TextField(t("指定译法（可留空保持原文）", "Target translation (optional)"), text: Binding(
                            get: { uiState.newTermTarget },
                            set: { uiState.newTermTarget = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                        Button(t("添加词条", "Add Term")) {
                            glossaryStore.addEntry(profileID: profile.id, source: uiState.newTermSource, target: uiState.newTermTarget)
                            uiState.newTermSource = ""
                            uiState.newTermTarget = ""
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                        .controlSize(.small)
                        .disabled(uiState.newTermSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if profile.entries.isEmpty {
                        Text(t("暂无词条 · 可手动添加或从 CSV 导入 (source,target)", "No entries yet · Add terms or import CSV (source,target)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(profile.entries) { entry in
                                    HStack(spacing: 6) {
                                        Text(entry.source).font(.caption.weight(.medium)).lineLimit(1)
                                        Text("→").font(.caption2).foregroundStyle(.secondary)
                                        Text(entry.target.isEmpty ? t("(保持原文)", "(Keep)") : entry.target)
                                            .font(.caption)
                                            .foregroundStyle(entry.target.isEmpty ? .secondary : .primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Button {
                                            glossaryStore.removeEntry(profileID: profile.id, entryID: entry.id)
                                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                                        } label: {
                                            Image(systemName: "xmark.circle").font(.caption2).foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                        .macOSInnerTextScrollGutter()
                        .frame(maxHeight: 110)
                    }

                    HStack(spacing: 8) {
                        Button(t("导入 CSV…", "Import CSV…")) { importGlossaryCSV(into: profile.id) }.controlSize(.small)
                        Button(t("导出 CSV…", "Export CSV…")) { exportGlossaryCSV(profile: profile) }
                            .controlSize(.small)
                            .disabled(profile.entries.isEmpty)
                        Spacer()
                        if let status = uiState.glossaryStatusMessage {
                            Text(status).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text(t("未选择术语库时，将自动使用字幕页面的 terms.txt 作为术语提示。", "When unselected, uses Subtitle workspace terms.txt automatically."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var translationMemoryAndTestCard: some View {
        settingsCard(title: t("翻译记忆缓存 (SQLite TM) & 连通性实时测试", "SQLite Translation Memory & Live Test")) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.checkmark").foregroundStyle(.tint)
                    Text(uiState.tmStatsText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(t("刷新统计", "Refresh")) { Task { await refreshTMStats() } }.controlSize(.small)
                    Button(uiState.isClearingTM ? t("清空中…", "Clearing…") : t("清空缓存", "Clear TM")) {
                        Task { await clearAllTMCache() }
                    }
                    .controlSize(.small)
                    .disabled(uiState.isClearingTM)
                }

                Divider().opacity(0.22)

                HStack(spacing: 8) {
                    TextField(t("输入测试文本（支持日 / 英 / 中）", "Enter test phrase (JP/EN/ZH)"), text: Binding(
                        get: { uiState.translationTestInput },
                        set: { uiState.translationTestInput = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                    Button(uiState.isTestingTranslation ? t("翻译中…", "Running…") : t("测试当前引擎", "Test Engine")) {
                        runLiveTranslationTest()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(uiState.isTestingTranslation)
                }

                if !uiState.translationTestOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(uiState.translationTestOutput).font(.caption).textSelection(.enabled)
                        if !uiState.translationTestMeta.isEmpty {
                            Text(uiState.translationTestMeta).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    // MARK: - Tab 5: Video Subtitles

    private var subtitleTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: t("语音识别默认配置", "Speech Recognition Defaults")) {
                VStack(alignment: .leading, spacing: 10) {
                    settingRow(title: t("默认 Whisper 模型", "Whisper Model")) {
                        Picker("", selection: $settings.subtitleModel) {
                            ForEach(whisperChoices) { m in
                                Text(m.pickerLabel).tag(m.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 290)
                    }

                    Divider().opacity(0.22)

                    settingRow(title: t("默认音频源语言", "Audio Source Language")) {
                        Picker("", selection: $settings.subtitleLanguage) {
                            ForEach(SubtitleLanguage.allCases) { item in
                                Text(item.localizedDisplayName(lang)).tag(item)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }

                    Divider().opacity(0.22)

                    Toggle(t("拖入视频到菜单栏或字幕窗口后自动开始生成", "Auto-start transcription when media is dropped"), isOn: $settings.subtitleAutoStartOnDrop)
                        .font(.callout)
                }
            }

            settingsCard(title: t("默认字幕格式与导出位置", "Subtitle Formats & Output Folder")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(t("默认生成格式", "Default Formats")).font(.callout)
                        Spacer()
                        ForEach(SubtitleExportFormat.allCases) { fmt in
                            let active = settings.subtitleFormats.contains(fmt)
                            Button {
                                subtitleManager.toggleFormat(fmt)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                    Text(fmt.rawValue.uppercased()).font(.caption.weight(.semibold))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().opacity(0.22)

                    Picker("", selection: $settings.subtitleUseCustomOutputDir) {
                        Text(t("原视频所在目录 (默认)", "Same as Source (Default)")).tag(false)
                        Text(t("自定义输出目录", "Custom Folder")).tag(true)
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(settings.subtitleUseCustomOutputDir
                            ? settings.subtitleCustomOutputDir
                            : t("与原视频同目录生成同名 .srt / .ass / .vtt / .txt", "Generates subtitles next to source media"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if settings.subtitleUseCustomOutputDir {
                            Button(t("更改…", "Change…")) {
                                chooseDirectory { settings.subtitleCustomOutputDir = $0 }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            settingsCard(title: t("本次专属只言片语 & 人名（最高优先级 · 自动置顶写入 Prompt 并同音纠偏）", "Ad-Hoc Names & Custom Phrases (Highest Priority)")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("填入本场会议或视频特有的姓名、代号、产品名（逗号或换行分隔），支持 错词=>正词 强制规则（如：温凯杰, LocalOCR, 温开杰=>温凯杰）。", "Enter meeting/video specific people names, codenames, or wrong=>right overrides separated by commas or newlines."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    TextEditor(text: $settings.subtitleCustomHotwords)
                        .font(.system(size: 12))
                        .frame(height: 78)
                        .padding(6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                    HStack(spacing: 8) {
                        TextField(
                            t("预设名称（如：产品周会 / AI 论文课）", "Preset name (e.g. Weekly Sync)"),
                            text: Binding(
                                get: { uiState.newQuickPresetName },
                                set: { uiState.newQuickPresetName = $0 }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)

                        Button(t("存为快捷预设", "Save Preset")) {
                            let cleanTerms = settings.subtitleCustomHotwords.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !cleanTerms.isEmpty else { return }
                            let rawName = uiState.newQuickPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let name = rawName.isEmpty ? "预设 \(settings.subtitleTermQuickPresets.count + 1)" : rawName
                            var list = settings.subtitleTermQuickPresets
                            if let idx = list.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                                list[idx].terms = cleanTerms
                            } else {
                                list.append(SubtitleTermQuickPreset(name: name, terms: cleanTerms))
                            }
                            settings.subtitleTermQuickPresets = list
                            uiState.newQuickPresetName = ""
                        }
                        .controlSize(.small)
                        .disabled(settings.subtitleCustomHotwords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        Button(t("清空当前", "Clear")) {
                            settings.subtitleCustomHotwords = ""
                        }
                        .controlSize(.small)
                        .disabled(settings.subtitleCustomHotwords.isEmpty)
                    }

                    if !settings.subtitleTermQuickPresets.isEmpty {
                        WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(settings.subtitleTermQuickPresets) { preset in
                                HStack(spacing: 4) {
                                    Button {
                                        settings.subtitleCustomHotwords = preset.terms
                                    } label: {
                                        Text(preset.name)
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        settings.subtitleTermQuickPresets.removeAll { $0.id == preset.id }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                        }
                    }
                }
            }

            subtitleTermCorrectionCard

            termPackCenterCard

            settingsCard(title: t("兼容传统 terms.txt 提示词（用于全局字幕与翻译对齐兜底）", "Legacy terms.txt Prompt (Fallback Glossary)")) {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: Binding(
                        get: { uiState.subtitleTermsDraft },
                        set: { uiState.subtitleTermsDraft = $0 }
                    ))
                    .font(.system(size: 12))
                    .frame(height: 68)
                    .padding(6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                    HStack {
                        if let saved = uiState.subtitleTermsSavedMessage {
                            Text(saved).font(.caption2).foregroundStyle(.green)
                        } else {
                            Text(t("支持中英日混合术语列表，会同步给本地与局域网服务。", "Supports mixed CJK/EN terms; synced to both local and LAN services."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(t("保存 terms.txt", "Save terms.txt")) {
                            do {
                                try LocalModelScanner.saveTermsPrompt(uiState.subtitleTermsDraft, transcribeBasePath: settings.transcribeBasePath)
                                uiState.subtitleTermsSavedMessage = t("已保存 ✓", "Saved ✓")
                                Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                            } catch {
                                uiState.subtitleTermsSavedMessage = "\(t("保存失败", "Save failed")): \(error.localizedDescription)"
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var proofreadModelChoices: [(id: String, label: String)] {
        var rows: [(String, String)] = [
            ("", t("跟随翻译页本地模型 (\(URL(fileURLWithPath: settings.selectedTranslationModel).lastPathComponent))", "Follow Translation Model (\(URL(fileURLWithPath: settings.selectedTranslationModel).lastPathComponent))")),
        ]
        var seen = Set<String>()
        let preferred = [
            "mlx-community/Qwen3-1.7B-4bit",
            "mlx-community/Qwen2.5-3B-Instruct-4bit",
            "mlx-community/Qwen3-4B-4bit",
            "mlx-community/Qwen3-8B-4bit",
            "mlx-community/Qwen3-14B-4bit",
            "mlx-community/Qwen3-32B-4bit",
        ]
        for id in preferred {
            let installed = installedLowerIDs.contains(id.lowercased())
            let suffix = installed ? t(" · 已安装", " · Installed") : t(" · 需先下载", " · Download in Models")
            rows.append((id, "\(URL(fileURLWithPath: id).lastPathComponent)\(suffix)"))
            seen.insert(id.lowercased())
        }
        for model in uiState.discoveredModels.translationModels where !seen.contains(model.id.lowercased()) {
            rows.append((model.id, "\(model.displayName) · \(t("已安装", "Installed"))"))
            seen.insert(model.id.lowercased())
        }
        if !settings.selectedProofreadModel.isEmpty && !seen.contains(settings.selectedProofreadModel.lowercased()) {
            rows.append((settings.selectedProofreadModel, settings.selectedProofreadModel))
        }
        return rows
    }

    private var subtitleTermCorrectionCard: some View {
        settingsCard(title: t("双阶段专业术语纠错与大模型上下文精校", "Two-Stage Phonetic & Contextual AI Terminology Proofreading")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(t("开启零延迟本地同音/拼写纠错（默认开启 · 支持万级词库毫秒匹配，突破 Whisper 224-token 限制）", "Enable instant local phonetic & alias correction (Default On · Bypasses Whisper 224-token cap)"), isOn: $settings.subtitlePhoneticCorrectionEnabled)
                    .font(.callout)

                Divider().opacity(0.22)

                settingRow(title: t("AI 上下文术语精校", "Contextual LLM Proofread")) {
                    Picker("", selection: $settings.subtitleLLMProofreadMode) {
                        ForEach(SubtitleLLMProofreadMode.allCases) { mode in
                            Text(mode.localizedTitle(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize(horizontal: true, vertical: false)
                }

                Text(settings.subtitleLLMProofreadMode.localizedDescription(lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if settings.subtitleLLMProofreadMode != .off {
                    Divider().opacity(0.22)

                    settingRow(title: t("精校大模型引擎", "Proofread Engine")) {
                        Picker("", selection: $settings.subtitleProofreadProvider) {
                            ForEach(SubtitleProofreadProvider.allCases) { prov in
                                Text(prov.localizedTitle(lang)).tag(prov)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    if settings.subtitleProofreadProvider == .localMLX {
                        settingRow(title: t("本地精校模型", "Local Proofread Model")) {
                            Picker("", selection: $settings.selectedProofreadModel) {
                                ForEach(proofreadModelChoices, id: \.id) { choice in
                                    Text(choice.label).tag(choice.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 310)
                        }

                        let effLower = settings.effectiveProofreadModel.lowercased()
                        if effLower.contains("hy-mt") || effLower.contains("hy_mt") || effLower.contains("translategemma") {
                            Text(t("提示：当前所选模型为纯翻译专项模型（HY-MT/TranslateGemma），建议改选 Qwen3-1.7B / Qwen3-4B / Qwen3-8B 指令模型以获得最佳同音字纠错效果。", "Tip: HY-MT / TranslateGemma are translation-only models. Pick Qwen3-1.7B / 4B / 8B above for best same-language ASR proofreading."))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }

                        HStack {
                            Spacer()
                            Button {
                                uiState.selectedSettingsTab = .models
                                uiState.selectedModelCategory = .translation
                            } label: {
                                Label(t("前往模型管理下载大/小精校模型 →", "Download Small/Large Proofread Models →"), systemImage: "cpu.fill")
                            }
                            .controlSize(.small)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(t("常用接口快捷填充：", "Provider Presets:"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                ForEach(BYOKProviderPreset.allCases) { preset in
                                    Button(preset.displayName) {
                                        settings.customAPIBaseURL = preset.defaultBaseURL
                                        settings.customAPIModel = preset.defaultModel
                                    }
                                    .controlSize(.mini)
                                }
                            }

                            HStack(spacing: 8) {
                                Text("Base URL").font(.caption).frame(width: 68, alignment: .leading)
                                TextField("https://api.deepseek.com/v1", text: $settings.customAPIBaseURL)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                            }
                            HStack(spacing: 8) {
                                Text(t("模型名", "Model")).font(.caption).frame(width: 68, alignment: .leading)
                                TextField("deepseek-chat", text: $settings.customAPIModel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                            }
                            HStack(spacing: 8) {
                                Text("API Key").font(.caption).frame(width: 68, alignment: .leading)
                                SecureField(
                                    t("输入后点保存，仅存入本机 Keychain", "Stored securely in macOS Keychain"),
                                    text: Binding(
                                        get: { uiState.byokAPIKeyDraft },
                                        set: { uiState.byokAPIKeyDraft = $0 }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                Button(t("保存 Key", "Save Key")) {
                                    let trimmed = uiState.byokAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if trimmed.isEmpty {
                                        KeychainStore.deleteAPIKey()
                                        uiState.byokKeySavedHint = t("已清除 Key", "Cleared Key")
                                    } else if KeychainStore.saveAPIKey(trimmed) {
                                        uiState.byokKeySavedHint = t("已存入 Keychain ✓", "Saved ✓")
                                    }
                                }
                                .controlSize(.small)
                            }
                            HStack {
                                if let hint = uiState.byokKeySavedHint {
                                    Text(hint).font(.caption2).foregroundStyle(.green)
                                }
                                Spacer()
                                Button {
                                    uiState.selectedSettingsTab = .translation
                                } label: {
                                    Label(t("前往「翻译与漫画」测试 API 连通性 →", "Test API Connection in Translate & Manga →"), systemImage: "character.bubble.fill")
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    private var termPackCenterCard: some View {
        settingsCard(title: t("开源专业术语包管理中心（GitHub 精选直连下载 · 导入 · 更新 · 定位）", "Open-Source Terminology Pack Manager (GitHub Download, Import, Update & Finder)")) {
            VStack(alignment: .leading, spacing: 10) {
                WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(TermPackCategory.allCases) { cat in
                        let selected = uiState.selectedTermPackCategory == cat
                        Button {
                            uiState.selectedTermPackCategory = cat
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: cat.systemImage).font(.caption2)
                                Text(cat.localizedTitle(lang)).font(.caption.weight(selected ? .semibold : .medium))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(selected ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(selected ? .black : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    TextField(
                        t("搜索术语包名称、GitHub 来源或领域…", "Filter term packs by name, repo, or domain…"),
                        text: Binding(
                            get: { uiState.termPackSearchText },
                            set: { uiState.termPackSearchText = $0 }
                        )
                    )
                    .textFieldStyle(.roundedBorder)

                    Toggle(t("国内镜像", "CN Mirror"), isOn: $settings.useHFMirror)
                        .toggleStyle(.checkbox)
                        .font(.caption)

                    Button {
                        termPackManager.checkForUpdates(useChinaMirror: settings.useHFMirror)
                    } label: {
                        Label(termPackManager.isCheckingUpdates ? t("检查中…", "Checking…") : t("检查更新", "Check Updates"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)
                    .disabled(termPackManager.isCheckingUpdates)

                    Button {
                        termPackManager.openTermPacksDirectory()
                    } label: {
                        Label(t("打开术语包目录", "Open Folder"), systemImage: "folder")
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Button {
                        importTermPackFromFile()
                    } label: {
                        Label(t("导入本地文件 (.txt/.csv/.json/.md)…", "Import File (.txt/.csv/.json/.md)…"), systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        uiState.showPasteTermPackComposer.toggle()
                    } label: {
                        Label(t("粘贴文本/AI生成词库建包…", "Paste Terms / Create Pack…"), systemImage: "doc.on.clipboard")
                    }
                    .controlSize(.small)

                    Spacer()

                    Text(t("已安装 \(termPackManager.installedPacks.count) 包 · 已启用 \(settings.enabledTermPackIDs.count) 包", "Installed \(termPackManager.installedPacks.count) · Enabled \(settings.enabledTermPackIDs.count)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if uiState.showPasteTermPackComposer {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField(
                                t("输入新建术语包名称（如：量子物理专词库）", "New pack name (e.g. Quantum Physics)"),
                                text: Binding(
                                    get: { uiState.pasteTermPackName },
                                    set: { uiState.pasteTermPackName = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)

                            Button(t("创建并启用", "Create & Enable")) {
                                do {
                                    _ = try termPackManager.importFromPastedText(
                                        uiState.pasteTermPackContent,
                                        customName: uiState.pasteTermPackName,
                                        category: .custom,
                                        settings: settings
                                    )
                                    uiState.pasteTermPackName = ""
                                    uiState.pasteTermPackContent = ""
                                    uiState.showPasteTermPackComposer = false
                                } catch {
                                    // Shown via Text error notice below
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        TextEditor(text: Binding(
                            get: { uiState.pasteTermPackContent },
                            set: { uiState.pasteTermPackContent = $0 }
                        ))
                        .font(.system(size: 11.5))
                        .frame(height: 82)
                        .padding(6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let msg = termPackManager.statusMessage {
                    Text(msg).font(.caption2).foregroundStyle(.green)
                }
                if let err = termPackManager.errorMessage {
                    Text(err).font(.caption2).foregroundStyle(.orange)
                }

                Divider().opacity(0.22)

                let customInstalled = termPackManager.installedPacks.filter { pack in
                    pack.isCustom &&
                    (uiState.selectedTermPackCategory == .all || uiState.selectedTermPackCategory == pack.category) &&
                    (uiState.termPackSearchText.isEmpty || pack.name.localizedCaseInsensitiveContains(uiState.termPackSearchText))
                }
                let catalogFiltered = TermPackCatalog.curatedPacks.filter { item in
                    (uiState.selectedTermPackCategory == .all || uiState.selectedTermPackCategory == item.category) &&
                    (uiState.termPackSearchText.isEmpty ||
                        item.nameZH.localizedCaseInsensitiveContains(uiState.termPackSearchText) ||
                        item.nameEN.localizedCaseInsensitiveContains(uiState.termPackSearchText) ||
                        item.sourceRepo.localizedCaseInsensitiveContains(uiState.termPackSearchText))
                }

                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(customInstalled) { pack in
                            installedOnlyPackRow(pack)
                        }
                        ForEach(catalogFiltered) { item in
                            catalogTermPackRow(item)
                        }
                        if customInstalled.isEmpty && catalogFiltered.isEmpty {
                            Text(t("当前筛选条件下暂无术语包，可切换分类或点击上方按钮导入文件/粘贴文本创建。", "No matching packs for current filter."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .macOSInnerTextScrollGutter(trailing: 12, indicatorTrailing: 2)
                .frame(minHeight: 260, maxHeight: 380)
                .clipped()
            }
        }
    }

    private func installedOnlyPackRow(_ pack: InstalledTermPack) -> some View {
        let isEnabled = settings.enabledTermPackIDs.contains(pack.id)
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { isEnabled },
                set: { on in
                    var next = settings.enabledTermPackIDs
                    if on { next.insert(pack.id) } else { next.remove(pack.id) }
                    settings.enabledTermPackIDs = next
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(pack.name).font(.callout.weight(.semibold))
                    Text(pack.category.localizedTitle(lang))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                    Text(t("\(pack.termCount) 词 · \(pack.formattedSize)", "\(pack.termCount) terms · \(pack.formattedSize)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(pack.sourceRepo)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(t("在 Finder 中显示", "Reveal")) {
                termPackManager.revealPackInFinder(id: pack.id)
            }
            .controlSize(.mini)

            Button(t("卸载", "Delete"), role: .destructive) {
                uiState.pendingUninstallTermPack = pack
            }
            .controlSize(.mini)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func catalogTermPackRow(_ item: TermPackCatalogItem) -> some View {
        let installed = termPackManager.installedPack(for: item.id)
        let isEnabled = settings.enabledTermPackIDs.contains(item.id)
        let isDownloading = termPackManager.downloadingPackID == item.id
        let hasUpgrade = termPackManager.upgradablePackIDs.contains(item.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                if installed != nil {
                    Toggle("", isOn: Binding(
                        get: { isEnabled },
                        set: { on in
                            var next = settings.enabledTermPackIDs
                            if on { next.insert(item.id) } else { next.remove(item.id) }
                            settings.enabledTermPackIDs = next
                        }
                    ))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .padding(.top, 2)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.localizedName(lang))
                            .font(.callout.weight(.semibold))
                        Text(item.category.localizedTitle(lang))
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        Text(installed.map { "\($0.termCount) 词 · \($0.formattedSize)" } ?? "~\(item.estimatedTermCount) 词 · \(item.estimatedSizeText)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Text(item.localizedDescription(lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        if let url = URL(string: item.sourceURL) {
                            Link(destination: url) {
                                HStack(spacing: 3) {
                                    Image(systemName: "link")
                                    Text("GitHub: \(item.sourceRepo)")
                                }
                                .font(.caption2)
                            }
                        }
                        Text("· \(item.license)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 5) {
                    if let installed {
                        HStack(spacing: 6) {
                            if hasUpgrade {
                                Button(t("更新", "Update")) {
                                    termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror, settings: settings)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                                .disabled(termPackManager.downloadingPackID != nil)
                            }
                            Button(t("在 Finder 中显示", "Reveal")) {
                                termPackManager.revealPackInFinder(id: installed.id)
                            }
                            .controlSize(.mini)
                            Button(t("卸载", "Uninstall"), role: .destructive) {
                                uiState.pendingUninstallTermPack = installed
                            }
                            .controlSize(.mini)
                        }
                    } else {
                        Button(isDownloading ? t("下载中…", "Downloading…") : t("一键下载", "Download")) {
                            termPackManager.downloadPack(item, useChinaMirror: settings.useHFMirror, settings: settings)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(termPackManager.downloadingPackID != nil)
                    }
                }
            }

            if isDownloading {
                ProgressView(value: termPackManager.downloadProgress)
                    .progressViewStyle(.linear)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Tab 6: Full Hardware-Aware Model Catalog (All Tiers)

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !updateChecker.availableUpgrades.isEmpty {
                settingsCard(title: t("发现同系列同参数新版本（严格直系升级建议）", "Same-Lineage Model Upgrades Available")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(updateChecker.availableUpgrades) { upg in
                            HStack(spacing: 8) {
                                Circle().fill(Color.red).frame(width: 7, height: 7)
                                Text(upg.summaryText).font(.caption).lineLimit(1)
                                Spacer()
                                Button(t("忽略", "Dismiss")) { updateChecker.dismiss(upg, settings: settings) }.font(.caption)
                                Button(t("升级下载", "Upgrade")) {
                                    downloadManager.download(
                                        repoIDs: [upg.candidateID],
                                        ocrBasePath: settings.ocrBasePath,
                                        useMirror: settings.useHFMirror
                                    ) {
                                        uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                                        if upg.kind == .translation { settings.selectedTranslationModel = upg.candidateID }
                                        else if upg.kind == .vlm { settings.selectedVLMModel = upg.candidateID }
                                        updateChecker.dismiss(upg, settings: settings)
                                    }
                                }
                                .font(.caption)
                                .disabled(downloadManager.isDownloading)
                            }
                        }
                    }
                }
            }

            settingsCard(title: t("当前激活模型 & 在线同步", "Active Models & Live Sync")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("VLM").font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        Picker("", selection: $settings.selectedVLMModel) {
                            ForEach(vlmChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedVLMModel) { _, _ in coordinator.notifyModelSelectionChanged() }

                        Text(t("版面", "Layout")).font(.caption).foregroundStyle(.secondary)
                        Picker("", selection: $settings.selectedLayoutModel) {
                            ForEach(layoutChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                            Text(t("整页直出（无版面切块）", "Full-Page Direct (No Layout)")).tag("")
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedLayoutModel) { _, _ in coordinator.notifyModelSelectionChanged() }
                    }

                    HStack(spacing: 8) {
                        Text(t("翻译", "MT")).font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        Picker("", selection: $settings.selectedTranslationModel) {
                            ForEach(translationModelChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedTranslationModel) { _, _ in coordinator.notifyModelSelectionChanged() }

                        Spacer()

                        Button {
                            uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                            uiState.refreshWhisperModels(transcribeBasePath: settings.transcribeBasePath)
                            Task {
                                await uiState.catalogDiscovery.refreshLiveCatalog(
                                    useMirror: settings.useHFMirror,
                                    installedOCR: uiState.discoveredModels,
                                    installedWhisper: uiState.discoveredWhisperModels,
                                    updateChecker: updateChecker,
                                    settings: settings
                                )
                            }
                        } label: {
                            Label(
                                uiState.catalogDiscovery.isRefreshing ? t("同步中…", "Syncing…") : t("刷新在线模型库", "Refresh Online Catalog"),
                                systemImage: "arrow.clockwise.icloud"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(uiState.catalogDiscovery.isRefreshing)

                        Button(updateChecker.isChecking ? t("检查中…", "Checking…") : t("检查直系更新", "Check Updates")) {
                            uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                            Task {
                                await updateChecker.checkForUpdates(
                                    installedOCR: uiState.discoveredModels,
                                    installedWhisper: uiState.discoveredWhisperModels,
                                    settings: settings,
                                    force: true
                                )
                            }
                        }
                        .controlSize(.small)
                        .disabled(updateChecker.isChecking || uiState.catalogDiscovery.isRefreshing)

                        Menu {
                            Button(t("已下载模型缓存 (models/hub)", "Downloaded HF Models (models/hub)")) {
                                openModelFolder(settings.hubModelsDirectoryURL)
                            }
                            Button(t("自定义模型目录 (models/custom)", "Custom Models Folder (models/custom)")) {
                                openModelFolder(settings.customModelsDirectoryURL)
                            }
                            Button(t("Whisper 字幕模型目录", "Whisper Subtitle Models Folder")) {
                                openModelFolder(settings.whisperModelsDirectoryURL)
                            }
                            Divider()
                            Button(t("模型根目录 (models/)", "Models Root Folder (models/)")) {
                                openModelFolder(settings.modelsDirectoryURL)
                            }
                        } label: {
                            Label(t("打开模型目录", "Model Folders"), systemImage: "folder")
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize()
                    }

                    if let statusLine = uiState.modelUninstallMessage ?? uiState.catalogDiscovery.lastStatusMessage ?? updateChecker.lastCheckMessage {
                        Text(statusLine)
                            .font(.caption2)
                            .foregroundStyle(uiState.catalogDiscovery.lastError != nil ? Color.orange : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Full-Height Hardware-Sorted + Filterable Model Center
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(t(
                        "完整模型仓库（已按本机 \(uiState.hardwareProfile.memoryGB)GB 内存排序：推荐置顶，含已安装/直系升级/在线新模型）",
                        "Unified Model Center (Sorted for \(uiState.hardwareProfile.memoryGB) GB RAM · Includes Installed, Upgrades & Live HF)"
                    ))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    Spacer()
                    Toggle(t("使用国内镜像 (hf-mirror.com)", "China Mirror"), isOn: $settings.useHFMirror)
                        .font(.caption)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)

                // 4 Category Tabs
                HStack(spacing: 8) {
                    ForEach(ModelDownloadCategory.allCases) { category in
                        let selected = uiState.selectedModelCategory == category
                        let countBadge = categoryCountBadge(for: category)
                        Button {
                            uiState.selectedModelCategory = category
                            uiState.modelFilter.vendor = .all
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: category.systemImage)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(category.localizedTitle(lang))
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                if let badge = countBadge {
                                    Text(badge)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(selected ? Color.primary.opacity(0.18) : Color.primary.opacity(0.08), in: Capsule())
                                }
                            }
                            .foregroundStyle(selected ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .background(
                                selected ? Color.accentColor : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)

                modelFilterBar
                    .padding(.horizontal, 14)

                // Edge-to-edge ScrollView with HIG gutter so scrollbars never touch buttons
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        if uiState.selectedModelCategory == .subtitle {
                            whisperCategoryContent
                        } else {
                            let items = filteredCatalogItems(for: uiState.selectedModelCategory)
                            if items.isEmpty {
                                Text(t("没有匹配当前筛选条件的模型，可点击「重置筛选」或直接下载自定义 Repo ID。", "No models match the current filters. Reset filters or download a custom Repo ID below."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 110)
                            } else {
                                ForEach(items) { item in
                                    modelCatalogRow(item)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .macOSScrollGutter(leading: 14, trailing: 18, top: 2, bottom: 4, indicatorTrailing: 3, indicatorVertical: 4)
                .scrollIndicators(.automatic)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if uiState.selectedModelCategory != .subtitle {
                    HStack(spacing: 8) {
                        TextField(t("输入任意 HuggingFace Repo ID (如 org/model)", "Enter any HuggingFace Repo ID (e.g. org/model)"), text: Binding(
                            get: { uiState.customRepoInput },
                            set: { uiState.customRepoInput = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        Button(t("下载自定义 Repo", "Download Repo")) {
                            let repo = uiState.customRepoInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !repo.isEmpty else { return }
                            downloadManager.download(
                                repoIDs: [repo],
                                ocrBasePath: settings.ocrBasePath,
                                useMirror: settings.useHFMirror
                            ) {
                                uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                            }
                        }
                        .disabled(downloadManager.isDownloading || uiState.customRepoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 14)
                }

                modelDownloadProgressFooter
                    .padding(.horizontal, 14)
                    .padding(.bottom, uiState.selectedModelCategory != .subtitle && !downloadManager.isDownloading && downloadManager.statusMessage.isEmpty ? 0 : 12)
            }
            .padding(.bottom, (uiState.selectedModelCategory == .subtitle && !setupManager.isConfiguringSubtitle && setupManager.subtitleStatusMessage.isEmpty) ? 14 : (uiState.selectedModelCategory != .subtitle && !downloadManager.isDownloading && downloadManager.statusMessage.isEmpty ? 14 : 2))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func filteredCatalogItems(for category: ModelDownloadCategory) -> [CatalogModelItem] {
        ModelCatalog.mergedAndSortedItems(
            for: category,
            hardware: uiState.hardwareProfile,
            installedModels: uiState.discoveredModels,
            liveItems: uiState.catalogDiscovery.liveItems,
            upgrades: updateChecker.availableUpgrades,
            criteria: uiState.modelFilter
        )
    }

    private var vendorOptionsForActiveCategory: [ModelVendor] {
        switch uiState.selectedModelCategory {
        case .ocr: return [.all, .paddleOCR, .qwen, .deepSeek, .glm, .other]
        case .translation: return [.all, .tencentHYMT, .qwen, .googleGemma, .other]
        case .manga: return [.all, .comicVision]
        case .subtitle: return [.all]
        }
    }

    private var modelFilterBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        t("搜索模型名 / 厂商 / Repo ID (如 Hy-MT2, Qwen3-VL)…", "Search name, vendor, or Repo ID (e.g. Hy-MT2, Qwen3)…"),
                        text: Binding(
                            get: { uiState.modelFilter.searchText },
                            set: { uiState.modelFilter.searchText = $0 }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.caption)
                    if !uiState.modelFilter.searchText.isEmpty {
                        Button {
                            uiState.modelFilter.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Toggle(t("仅本机可运行", "Fits RAM Only"), isOn: Binding(
                    get: { uiState.modelFilter.onlyCompatible },
                    set: { uiState.modelFilter.onlyCompatible = $0 }
                ))
                .font(.caption)
                .fixedSize()

                if uiState.modelFilter.isActive {
                    Button(t("重置筛选", "Reset")) {
                        uiState.modelFilter.reset()
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Picker("", selection: Binding(
                    get: { uiState.modelFilter.source },
                    set: { uiState.modelFilter.source = $0 }
                )) {
                    ForEach(ModelSourceFilter.allCases) { src in
                        Text(src.localizedTitle(lang)).tag(src)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                if uiState.selectedModelCategory != .subtitle {
                    Picker("", selection: Binding(
                        get: { uiState.modelFilter.vendor },
                        set: { uiState.modelFilter.vendor = $0 }
                    )) {
                        ForEach(vendorOptionsForActiveCategory) { v in
                            Text(v.localizedTitle(lang)).tag(v)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                if uiState.selectedModelCategory == .ocr || uiState.selectedModelCategory == .translation {
                    Picker("", selection: Binding(
                        get: { uiState.modelFilter.paramBucket },
                        set: { uiState.modelFilter.paramBucket = $0 }
                    )) {
                        ForEach(ModelParamBucket.allCases) { p in
                            Text(p.localizedTitle(lang)).tag(p)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                Picker("", selection: Binding(
                    get: { uiState.modelFilter.diskBucket },
                    set: { uiState.modelFilter.diskBucket = $0 }
                )) {
                    ForEach(ModelDiskBucket.allCases) { d in
                        Text(d.localizedTitle(lang)).tag(d)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                Spacer(minLength: 0)
            }
        }
    }

    private func categoryCountBadge(for category: ModelDownloadCategory) -> String? {
        if category == .subtitle {
            let total = Set(ModelCatalog.whisperItems.map(\.id) + uiState.catalogDiscovery.liveWhisperItems.map(\.id) + uiState.discoveredWhisperModels.map(\.id)).count
            return "\(uiState.discoveredWhisperModels.count)/\(total)"
        }
        let unfiltered = ModelCatalog.mergedAndSortedItems(
            for: category,
            hardware: uiState.hardwareProfile,
            installedModels: uiState.discoveredModels,
            liveItems: uiState.catalogDiscovery.liveItems,
            upgrades: updateChecker.availableUpgrades,
            criteria: ModelFilterCriteria()
        )
        let installedCount = unfiltered.filter { installedLowerIDs.contains($0.id.lowercased()) }.count
        return "\(installedCount)/\(unfiltered.count)"
    }

    private func isModelActive(_ item: CatalogModelItem) -> Bool {
        let low = item.id.lowercased()
        switch item.kind {
        case .vlm: return settings.selectedVLMModel.lowercased() == low
        case .layout: return settings.selectedLayoutModel.lowercased() == low
        case .translation: return settings.selectedTranslationModel.lowercased() == low
        case .comicVision: return false
        }
    }

    private func activateModel(_ item: CatalogModelItem) {
        switch item.kind {
        case .vlm:
            settings.selectedVLMModel = item.id
            coordinator.notifyModelSelectionChanged()
        case .layout:
            settings.selectedLayoutModel = item.id
            coordinator.notifyModelSelectionChanged()
        case .translation:
            settings.selectedTranslationModel = item.id
            coordinator.notifyModelSelectionChanged()
        case .comicVision:
            break
        }
    }

    private func formatDownloadsCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000.0) }
        return "\(count)"
    }

    private func modelCatalogRow(_ item: CatalogModelItem) -> some View {
        let lowID = item.id.lowercased()
        let installed = installedLowerIDs.contains(lowID)
        let discovered = installed ? installedDiscoveredModel(for: item.id) : nil
        let isActive = installed && isModelActive(item)
        let upgradeForThis = installed ? updateChecker.availableUpgrades.first(where: { $0.installedID.lowercased() == lowID }) : nil
        let compat = ModelCatalog.compatibility(for: item, hardware: uiState.hardwareProfile)
        let isBlocked = !compat.isInstallable && !installed

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.localizedName(lang))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isBlocked ? .secondary : .primary)

                    if !item.parameterLabel.isEmpty {
                        Text(item.parameterLabel)
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(.secondary)
                    }

                    Text(item.sizeDescription)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .foregroundStyle(.secondary)

                    switch compat {
                    case .recommended:
                        Text(t("本机推荐", "Recommended"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(.tint)
                    case .compatible:
                        Text("\(t("需", "Min")) \(item.minimumMemoryGB)GB+")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(.secondary)
                    case .insufficientMemory(let reqGB, let curGB):
                        Text(t("需 ≥ \(reqGB)GB 内存 (当前 \(curGB)GB)", "Needs ≥ \(reqGB)GB RAM (Have \(curGB)GB)"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.orange)
                    }

                    if item.isLiveDiscovered {
                        Text(t("在线同步", "Live HF"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.16), in: Capsule())
                            .foregroundStyle(Color.cyan)
                    }

                    if let dl = item.downloadsCount, dl > 0 {
                        Text("↓ \(formatDownloadsCount(dl))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(item.localizedDescription(lang))
                    .font(.caption)
                    .foregroundStyle(isBlocked ? .tertiary : .secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Text(item.id)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    if let reason = compat.localizedReason(lang) {
                        Text("· \(reason)")
                            .font(.caption2)
                            .foregroundStyle(Color.orange.opacity(0.9))
                    }
                }
            }

            Spacer(minLength: 8)

            if installed {
                HStack(spacing: 6) {
                    if let upgradeForThis {
                        Button(t("升级 → \(upgradeForThis.candidateDisplayName)", "Upgrade")) {
                            downloadManager.download(
                                repoIDs: [upgradeForThis.candidateID],
                                ocrBasePath: settings.ocrBasePath,
                                useMirror: settings.useHFMirror
                            ) {
                                uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                                if upgradeForThis.kind == .translation { settings.selectedTranslationModel = upgradeForThis.candidateID }
                                else if upgradeForThis.kind == .vlm { settings.selectedVLMModel = upgradeForThis.candidateID }
                                updateChecker.dismiss(upgradeForThis, settings: settings)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(downloadManager.isDownloading)
                    }

                    if isActive {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                            Text(t("当前激活", "Active"))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.14), in: Capsule())
                    } else if item.kind != .comicVision {
                        Button(t("启用", "Use")) {
                            activateModel(item)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                            Text(t("已安装", "Installed"))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.14), in: Capsule())
                    }

                    if let discovered, let target = ModelStorageManager.resolveTarget(for: discovered, ocrBasePath: settings.ocrBasePath) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([target.revealURL])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(t("在 Finder 中显示真实权重位置", "Reveal model files in Finder"))

                        Button(role: .destructive) {
                            confirmAndUninstallModel(discovered, displayName: item.localizedName(lang), isActive: isActive)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                        .help(t("卸载并清理磁盘空间", "Uninstall model & reclaim disk space"))
                    }
                }
            } else if isBlocked {
                Label(t("内存不足", "Low RAM"), systemImage: "lock.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            } else {
                Button(t("一键下载", "Download")) {
                    downloadManager.download(
                        repoIDs: [item.id],
                        ocrBasePath: settings.ocrBasePath,
                        useMirror: settings.useHFMirror,
                        allowPatternsByRepo: item.allowPatterns.isEmpty ? [:] : [item.id: item.allowPatterns]
                    ) {
                        uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(downloadManager.isDownloading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(isBlocked ? 0.02 : 0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(isBlocked ? 0.05 : 0.09), lineWidth: 1)
        }
        .opacity(isBlocked ? 0.60 : 1.0)
    }

    private var whisperCategoryContent: some View {
        let sortedWhisper = ModelCatalog.mergedAndSortedWhisperItems(
            hardware: uiState.hardwareProfile,
            installedWhisper: uiState.discoveredWhisperModels,
            liveWhisper: uiState.catalogDiscovery.liveWhisperItems,
            criteria: uiState.modelFilter
        )

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                envPill(label: "whisper-cli", ok: uiState.envStatusWhisperOK)
                envPill(label: "ffmpeg", ok: uiState.envStatusFFmpegOK)
                envPill(
                    label: t("CoreML ANE 编码器", "CoreML ANE Encoder"),
                    ok: uiState.discoveredWhisperModels.contains(where: \.hasCoreML)
                )
                Spacer()
                Button(t("打开字幕模型目录", "Open Subtitle Models")) {
                    openModelFolder(settings.whisperModelsDirectoryURL)
                }
                .controlSize(.small)
            }

            if sortedWhisper.isEmpty {
                Text(t("没有匹配当前筛选条件的 Whisper 模型。", "No Whisper models match the current filter."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ForEach(sortedWhisper) { item in
                    let discovered = uiState.discoveredWhisperModels.first(where: { $0.id == item.id })
                    let installed = discovered != nil
                    let isActive = installed && settings.subtitleModel == item.id
                    let compat = ModelCatalog.compatibility(forWhisper: item, hardware: uiState.hardwareProfile)
                    let isBlocked = !compat.isInstallable && !installed
                    let hasANE = discovered?.hasCoreML ?? false

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.localizedName(lang))
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(isBlocked ? .secondary : .primary)

                                Text(item.sizeDescription)
                                    .font(.caption2.monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                                    .foregroundStyle(.secondary)

                                if compat == .recommended {
                                    Text(t("本机推荐", "Recommended"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.tint)
                                } else if case .insufficientMemory(let req, let cur) = compat {
                                    Text(t("需 ≥ \(req)GB (当前 \(cur)GB)", "Needs ≥ \(req)GB (Have \(cur)GB)"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(Color.orange)
                                }

                                if hasANE {
                                    Text("CoreML ANE ✓")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.green)
                                }
                            }

                            Text(item.localizedDescription(lang))
                                .font(.caption)
                                .foregroundStyle(isBlocked ? .tertiary : .secondary)
                                .lineSpacing(2)

                            Text(item.id)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }

                        Spacer(minLength: 8)

                        if let discovered {
                            HStack(spacing: 6) {
                                if isActive {
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.circle.fill")
                                        Text(t("当前激活", "Active"))
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                                } else {
                                    Button(t("启用", "Use")) {
                                        settings.subtitleModel = item.id
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                if let target = ModelStorageManager.resolveWhisperTarget(for: discovered, transcribeBasePath: settings.transcribeBasePath) {
                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([target.revealURL])
                                    } label: {
                                        Image(systemName: "folder")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help(t("在 Finder 中选中该模型", "Reveal Whisper model in Finder"))

                                    Button(role: .destructive) {
                                        confirmAndUninstallWhisperModel(discovered, displayName: item.localizedName(lang), isActive: isActive)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                    .controlSize(.small)
                                    .help(t("卸载 Whisper 模型（共享编码器将智能保留）", "Uninstall Whisper model"))
                                }
                            }
                        } else if isBlocked {
                            Label(t("内存不足", "Low RAM"), systemImage: "lock.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        } else {
                            Button(setupManager.isConfiguringSubtitle ? t("下载中…", "Downloading…") : t("下载模型", "Download")) {
                                setupManager.setupSubtitleEngineAndModel(
                                    transcribeBasePath: settings.transcribeBasePath,
                                    useMirror: settings.useHFMirror,
                                    whisperItem: item
                                ) { _ in
                                    uiState.refreshWhisperModels(transcribeBasePath: settings.transcribeBasePath)
                                    uiState.refreshEnvironmentStatus(
                                        ocrBasePath: settings.ocrBasePath,
                                        transcribeBasePath: settings.transcribeBasePath
                                    )
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(setupManager.isConfiguringSubtitle)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(isBlocked ? 0.02 : 0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isBlocked ? 0.05 : 0.09), lineWidth: 1)
                    }
                    .opacity(isBlocked ? 0.60 : 1.0)
                }
            }
        }
    }

    private func openModelFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    private func confirmAndUninstallModel(_ model: DiscoveredModel, displayName: String, isActive: Bool) {
        guard let target = ModelStorageManager.resolveTarget(for: model, ocrBasePath: settings.ocrBasePath) else {
            uiState.modelUninstallMessage = t("未找到可卸载的模型文件：\(model.id)", "Model files not found on disk: \(model.id)")
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = t("确认卸载模型「\(displayName)」？", "Uninstall model \"\(displayName)\"?")
        let activeNote = isActive
            ? t("\n\n⚠️ 该模型当前正被选用，卸载后将自动切换至其他已安装模型。", "\n\n⚠️ This model is currently active. Another installed model will be selected automatically.")
            : ""
        let hfNote = target.isHFCache
            ? t("\n\n系统将清理本模型缓存并安全回收未被其他模型复用的 HuggingFace 共享权重分片。", "\n\nUnshared HuggingFace weight blobs will also be safely garbage-collected.")
            : ""
        alert.informativeText = t(
            "Repo / 目录：\(model.id)\n预计释放空间：约 \(target.formattedSize)\n磁盘路径：\(target.deleteRootURL.path)\(activeNote)\(hfNote)",
            "Repo / Folder: \(model.id)\nDisk space to reclaim: ~\(target.formattedSize)\nPath: \(target.deleteRootURL.path)\(activeNote)\(hfNote)"
        )
        let deleteBtn = alert.addButton(withTitle: t("永久删除并释放空间", "Delete Permanently"))
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: t("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: t("取消", "Cancel"))

        let resp = alert.runModal()
        guard resp == .alertFirstButtonReturn || resp == .alertSecondButtonReturn else { return }
        let mode: ModelRemovalMode = (resp == .alertFirstButtonReturn) ? .permanentDelete : .moveToTrash

        do {
            let result = try ModelStorageManager.uninstallModel(model, ocrBasePath: settings.ocrBasePath, mode: mode)
            uiState.refreshModels(ocrBasePath: settings.ocrBasePath)

            // Fallback active model selection if the removed model was active
            if settings.selectedVLMModel.lowercased() == model.id.lowercased() {
                settings.selectedVLMModel = uiState.discoveredModels.vlmModels.first?.id ?? AppSettings.defaultVLMModel
                coordinator.notifyModelSelectionChanged()
            }
            if settings.selectedLayoutModel.lowercased() == model.id.lowercased() {
                settings.selectedLayoutModel = uiState.discoveredModels.layoutModels.first?.id ?? ""
                coordinator.notifyModelSelectionChanged()
            }
            if settings.selectedTranslationModel.lowercased() == model.id.lowercased() {
                settings.selectedTranslationModel = uiState.discoveredModels.translationModels.first?.id ?? AppSettings.defaultTranslationModel
                coordinator.notifyModelSelectionChanged()
            }

            let verb = result.movedToTrash ? t("已移至废纸篓", "Moved to Trash") : t("已永久卸载", "Uninstalled")
            uiState.modelUninstallMessage = "\(verb)：\(displayName)（释放 \(result.formattedReclaimedSize)）"
        } catch {
            uiState.modelUninstallMessage = t("卸载失败：\(error.localizedDescription)", "Uninstall failed: \(error.localizedDescription)")
        }
    }

    private func confirmAndUninstallWhisperModel(_ model: DiscoveredWhisperModel, displayName: String, isActive: Bool) {
        guard let target = ModelStorageManager.resolveWhisperTarget(for: model, transcribeBasePath: settings.transcribeBasePath) else {
            uiState.modelUninstallMessage = t("未找到可卸载的 Whisper 模型：\(model.id)", "Whisper model not found: \(model.id)")
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = t("确认卸载字幕模型「\(displayName)」？", "Uninstall Whisper model \"\(displayName)\"?")
        let activeNote = isActive
            ? t("\n\n⚠️ 该模型当前正被字幕引擎选用，卸载后将自动切换至其余已安装模型。", "\n\n⚠️ Currently active for subtitles. Another installed model will be selected.")
            : ""
        alert.informativeText = t(
            "文件：\(model.id)\n体积：约 \(target.formattedSize)\n路径：\(target.deleteRootURL.path)\n\n若没有其他 Whisper 量化版共用同一 CoreML ANE 编码器，将一并清理。\(activeNote)",
            "File: \(model.id)\nSize: ~\(target.formattedSize)\nPath: \(target.deleteRootURL.path)\n\nMatching CoreML ANE encoder is removed only if no sibling model uses it.\(activeNote)"
        )
        let deleteBtn = alert.addButton(withTitle: t("永久删除并释放空间", "Delete Permanently"))
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: t("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: t("取消", "Cancel"))

        let resp = alert.runModal()
        guard resp == .alertFirstButtonReturn || resp == .alertSecondButtonReturn else { return }
        let mode: ModelRemovalMode = (resp == .alertFirstButtonReturn) ? .permanentDelete : .moveToTrash

        do {
            let result = try ModelStorageManager.uninstallWhisperModel(model, transcribeBasePath: settings.transcribeBasePath, mode: mode)
            uiState.refreshWhisperModels(transcribeBasePath: settings.transcribeBasePath)
            if settings.subtitleModel == model.id {
                settings.subtitleModel = uiState.discoveredWhisperModels.first?.id ?? AppSettings.defaultWhisperModel
            }
            let verb = result.movedToTrash ? t("已移至废纸篓", "Moved to Trash") : t("已永久卸载", "Uninstalled")
            let aneNote = result.removedEncoder ? t("（含已无共用的 ANE 编码器）", " (incl. unused ANE encoder)") : ""
            uiState.modelUninstallMessage = "\(verb)：\(displayName)（释放 \(result.formattedReclaimedSize)\(aneNote)）"
        } catch {
            uiState.modelUninstallMessage = t("卸载失败：\(error.localizedDescription)", "Uninstall failed: \(error.localizedDescription)")
        }
    }

    private func envPill(label: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
                .font(.caption2)
            Text(label)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background((ok ? Color.green : Color.orange).opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private var modelDownloadProgressFooter: some View {
        if uiState.selectedModelCategory == .subtitle {
            if setupManager.isConfiguringSubtitle || !setupManager.subtitleStatusMessage.isEmpty {
                let clamped = min(1.0, max(0.0, setupManager.subtitleProgress ?? 0.0))
                VStack(alignment: .leading, spacing: 4) {
                    if setupManager.subtitleProgress != nil {
                        ProgressView(value: clamped, total: 1.0)
                            .tint(clamped >= 0.999 ? .green : .accentColor)
                    }
                    HStack {
                        Text(setupManager.subtitleStatusMessage)
                            .font(.caption2)
                            .foregroundStyle(setupManager.subtitleError != nil ? Color.red : (clamped >= 0.999 ? Color.green : Color.secondary))
                        Spacer()
                        if setupManager.subtitleProgress != nil {
                            Text("\(Int((clamped * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } else if downloadManager.isDownloading || !downloadManager.statusMessage.isEmpty {
            let clamped = min(1.0, max(0.0, downloadManager.progress ?? 0.0))
            VStack(alignment: .leading, spacing: 4) {
                if downloadManager.progress != nil {
                    ProgressView(value: clamped, total: 1.0)
                        .tint(clamped >= 0.999 ? .green : .accentColor)
                }
                HStack {
                    Text(downloadManager.statusMessage)
                        .font(.caption2)
                        .foregroundStyle(downloadManager.lastError != nil ? Color.red : (clamped >= 0.999 ? Color.green : Color.secondary))
                    Spacer()
                    if downloadManager.progress != nil {
                        Text("\(Int((clamped * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if downloadManager.isDownloading {
                        Button(t("取消", "Cancel")) { downloadManager.cancel() }
                    }
                }
            }
        }
    }

    // MARK: - Tab 7: LAN Web Service

    private var lanTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: t("局域网工作台开关（同时支持批量 OCR、原位翻译 PDF、视频字幕与文本翻译）", "LAN Workspace (Zero-Login Wi-Fi Uploads & Downloads)")) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(t("开启局域网网页服务（同一 Wi-Fi 下所有设备免密直连）", "Enable LAN Web Service (same Wi-Fi devices connect directly)"), isOn: $settings.lanWebEnabled)
                        .font(.callout)
                        .onChange(of: settings.lanWebEnabled) { _, enabled in
                            Task {
                                if enabled { await lanProxy.start(port: settings.lanWebPort) }
                                else { lanProxy.stop() }
                            }
                        }

                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            if lanProxy.isRunning, let url = lanProxy.listenURL {
                                HStack {
                                    Text(t("访问地址", "URL")).font(.caption).foregroundStyle(.secondary)
                                    Text(url).font(.system(size: 13, weight: .medium, design: .monospaced)).textSelection(.enabled)
                                }
                                HStack(spacing: 8) {
                                    Button(t("复制网址", "Copy URL")) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(url, forType: .string)
                                    }
                                    Button(t("在浏览器打开", "Open in Browser")) {
                                        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                                    }
                                }
                            } else if let err = lanProxy.lastError {
                                Text("\(t("服务错误", "Server Error")): \(err)").font(.caption).foregroundStyle(.red)
                            } else {
                                Text(t("服务未运行 · 开启后即可在手机/iPad/其他电脑上传文档与视频。", "Stopped · Enable to upload docs & videos from phones, iPads, or other PCs."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Toggle(t("显示扫码二维码（默认关闭，按需开启）", "Show QR Code (Off by default)"), isOn: $settings.lanShowQRCode)
                                .font(.callout)
                        }

                        Spacer()

                        if lanProxy.isRunning, let url = lanProxy.listenURL, settings.lanShowQRCode,
                           let qrImage = Self.makeQRImage(from: url) {
                            Image(nsImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 118, height: 118)
                                .padding(6)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }

            settingsCard(title: t("网页上传结果 Mac 归档目录", "LAN Web Output Archive Directory")) {
                HStack(spacing: 10) {
                    Text(settings.lanWebOutputDir)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(t("打开目录", "Open Folder")) {
                        let url = URL(fileURLWithPath: settings.lanWebOutputDir, isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    Button(t("更改…", "Change…")) { chooseLANArchiveDir() }
                }
            }
        }
    }

    // MARK: - Actions & Helpers

    private func settingRow<Control: View>(title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer(minLength: 12)
            control()
        }
    }

    private func runLiveTranslationTest() {
        let input = uiState.translationTestInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        uiState.isTestingTranslation = true
        uiState.translationTestOutput = ""
        uiState.translationTestMeta = ""

        let eng = settings.translationEngine
        let targetLang = settings.translationTargetLang
        let model = settings.selectedTranslationModel
        let mgr = coordinator.mlxManager
        let glossary = glossaryStore.formattedPrompt(
            forIDString: settings.activeGlossaryID,
            fallbackTranscribePath: settings.transcribeBasePath
        )
        let apiKey = uiState.byokAPIKeyDraft.isEmpty ? (KeychainStore.loadAPIKey() ?? "") : uiState.byokAPIKeyDraft
        let options = TranslationRequestOptions(
            persona: settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: glossary.isEmpty ? nil : glossary,
            mlxModel: model,
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: apiKey,
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled
        )

        Task {
            do {
                let res = try await translationService.translate(
                    text: input,
                    targetLang: targetLang,
                    engine: eng,
                    mlxManager: mgr,
                    mlxModel: model,
                    glossary: options.glossary,
                    options: options
                )
                await refreshTMStats()
                await MainActor.run {
                    uiState.translationTestOutput = res.translatedText
                    uiState.translationTestMeta = "\(res.engineLabel) · \(settings.translationPersona.shortBadge) · \(res.elapsedMs) ms"
                    uiState.isTestingTranslation = false
                }
            } catch {
                await MainActor.run {
                    uiState.translationTestOutput = "\(t("测试失败", "Failed")): \(error.localizedDescription)"
                    uiState.isTestingTranslation = false
                }
            }
        }
    }

    private func importGlossaryCSV(into profileID: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try glossaryStore.importCSV(from: url, into: profileID)
            uiState.glossaryStatusMessage = t("已导入 \(count) 条", "Imported \(count)")
            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
        } catch {
            uiState.glossaryStatusMessage = "\(t("导入失败", "Import failed")): \(error.localizedDescription)"
        }
    }

    private func exportGlossaryCSV(profile: GlossaryProfile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(profile.name).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try glossaryStore.exportCSV(profileID: profile.id, to: url)
            uiState.glossaryStatusMessage = t("已导出 CSV ✓", "Exported CSV ✓")
        } catch {
            uiState.glossaryStatusMessage = "\(t("导出失败", "Export failed")): \(error.localizedDescription)"
        }
    }

    private func refreshTMStats() async {
        let swiftStats = await tmStore.stats()
        var pyCount = 0
        var pyKB = 0.0
        let url = coordinator.mlxManager.baseURL.appendingPathComponent("api/translation_cache/stats")
        var req = URLRequest(url: url)
        BackendAuth.authorize(&req)
        req.timeoutInterval = 1.5
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            pyCount = (json["entries"] as? Int) ?? (json["entry_count"] as? Int) ?? 0
            pyKB = (json["size_kb"] as? Double) ?? 0.0
        }
        let totalCount = swiftStats.entryCount + pyCount
        let totalKB = ((swiftStats.sizeKB + pyKB) * 10.0).rounded() / 10.0
        await MainActor.run {
            uiState.tmStatsText = t("\(totalCount) 条已缓存 · \(totalKB) KB", "\(totalCount) cached entries · \(totalKB) KB")
        }
    }

    private func clearAllTMCache() async {
        await MainActor.run { uiState.isClearingTM = true }
        await tmStore.clearAll()
        let url = coordinator.mlxManager.baseURL.appendingPathComponent("api/translation_cache/clear")
        var req = URLRequest(url: url)
        BackendAuth.authorize(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.0
        _ = try? await URLSession.shared.data(for: req)
        await refreshTMStats()
        await MainActor.run { uiState.isClearingTM = false }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func chooseDirectory(onSelect: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }

    private func chooseLANArchiveDir() {
        chooseDirectory { newPath in
            settings.lanWebOutputDir = newPath
            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
        }
    }

    private func exportSettingsBackup() {
        uiState.backupStatusMessage = nil
        uiState.backupErrorMessage = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "LocalOCR-Settings-Backup.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try settings.exportBackupData(
                edition: "LocalOCR Full",
                appVersion: appUpdater.currentVersion.formatted,
                glossaryStore: glossaryStore,
                includeGlossariesAndPresets: uiState.backupIncludeGlossaries
            )
            try data.write(to: url, options: .atomic)
            uiState.backupStatusMessage = t("设置备份已导出到 \(url.lastPathComponent) ✓", "Exported settings backup to \(url.lastPathComponent) ✓")
        } catch {
            uiState.backupErrorMessage = error.localizedDescription
        }
    }

    private func importSettingsBackup() {
        uiState.backupStatusMessage = nil
        uiState.backupErrorMessage = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let result = try settings.importBackupData(data, glossaryStore: glossaryStore)
            uiState.backupStatusMessage = result.summaryText(lang: lang) + " ✓"
            onSettingsImported()
        } catch {
            uiState.backupErrorMessage = error.localizedDescription
        }
    }

    private func importTermPackFromFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try termPackManager.importFromFile(url: url, settings: settings)
        } catch {
            // Surface feedback gracefully
        }
    }

    private static func makeQRImage(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 118, height: 118))
    }
}
