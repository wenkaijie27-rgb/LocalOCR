import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let coordinator: OCRCoordinator
    let subtitleManager: SubtitleManager
    let glossaryStore: GlossaryStore
    let hotKeyManager: HotKeyManager
    let lanProxy: LANProxyServer
    let downloadManager: ModelDownloadManager
    let setupManager: EnvironmentSetupManager
    let updateChecker: ModelUpdateChecker
    let uiState: UIInteractionState
    let openOnboarding: () -> Void

    private let translationService = TranslationService()
    private let tmStore = TranslationMemoryStore.shared

    private var lang: AppLanguage {
        settings.appLanguage
    }

    private func t(_ zh: String, _ en: String) -> String {
        L10n.t(zh, en, lang)
    }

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

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 204)
                .background(.ultraThinMaterial)

            Divider()
                .opacity(0.35)

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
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
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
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
        case .ocr where coordinator.mlxManager.status.isWarm:
            Circle()
                .fill(selected ? .white : .green)
                .frame(width: 7, height: 7)
        case .subtitle where subtitleManager.jobState.isRunning:
            Circle()
                .fill(selected ? .white : .orange)
                .frame(width: 7, height: 7)
        case .models where updateChecker.hasUnreadUpgrades:
            Circle()
                .fill(selected ? .white : .red)
                .frame(width: 8, height: 8)
        case .lan where lanProxy.isRunning:
            Circle()
                .fill(selected ? .white : .green)
                .frame(width: 7, height: 7)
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

            switch uiState.selectedSettingsTab {
            case .general:
                generalTab
                Spacer(minLength: 0)
            case .ocr:
                ocrTab
                Spacer(minLength: 0)
            case .subtitle:
                subtitleTab
                Spacer(minLength: 0)
            case .models:
                modelsTab
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .lan:
                lanTab
                Spacer(minLength: 0)
            case .translation:
                translationTab
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(20)
    }

    // MARK: - Tab 1: General & Environment

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                settingsCard(title: t("界面语言与快捷键", "Language & Hotkeys")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(t("界面语言", "Interface Language")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.appLanguage) {
                                ForEach(AppLanguage.allCases) { item in
                                    Text(item.displayName).tag(item)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        HStack {
                            Text(t("全局截屏快捷键", "Capture Hotkey")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.hotKeyPreset) {
                                ForEach(HotKeyPreset.allCases) { preset in
                                    Text(preset.displayLabel).tag(preset)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 145)
                            .onChange(of: settings.hotKeyPreset) { _, newValue in
                                hotKeyManager.register(preset: newValue) {
                                    coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
                                }
                            }
                        }

                        Toggle(t("完成或复制时播放提示音", "Play sound on completion or copy"), isOn: $settings.playSound)
                            .font(.callout)

                        Divider().opacity(0.25)

                        HStack {
                            Button(t("打开欢迎引导", "Open Onboarding")) {
                                openOnboarding()
                            }
                            Spacer()
                            Button(t("重新检测环境", "Re-check Env")) {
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

                settingsCard(title: t("本地运行环境状态", "Local Runtime Status")) {
                    VStack(alignment: .leading, spacing: 8) {
                        envRow(t("Apple Vision (支持竖排日文)", "Apple Vision (incl. Vertical JP)"), ok: uiState.envStatusVisionOK, detail: t("系统内置", "Built-in"))
                        envRow(t("MLX OCR & 翻译引擎", "MLX OCR & Translation"), ok: uiState.envStatusPythonOK, detail: coordinator.mlxManager.status.localizedDisplayText(lang))
                        envRow("Whisper-CLI (CoreML)", ok: uiState.envStatusWhisperOK, detail: t("\(uiState.discoveredWhisperModels.count) 个模型", "\(uiState.discoveredWhisperModels.count) models"))
                        envRow(t("FFmpeg 音轨提取", "FFmpeg Audio Extract"), ok: uiState.envStatusFFmpegOK, detail: uiState.envStatusFFmpegOK ? t("已就绪", "Ready") : t("缺失", "Missing"))
                        if let healthResult = uiState.settingsHealthResult {
                            Text(healthResult)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            settingsCard(title: t("Apple Silicon M1–M6 自适应硬件档案", "Apple Silicon M1–M6 Hardware Profile")) {
                VStack(alignment: .leading, spacing: 6) {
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
        }
    }

    private func envRow(_ title: String, ok: Bool, detail: String) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
                .font(.caption)
            Text(title).font(.callout)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Tab 2: OCR Engine

    private var ocrTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                settingsCard(title: t("调度策略", "Routing Strategy")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(t("截屏路由策略", "Screenshot Routing")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.routingMode) {
                                ForEach(RoutingMode.allCases) { mode in
                                    Text(mode.localizedDisplayName(lang)).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 210)
                        }

                        HStack {
                            Text(t("批量默认引擎", "Default Batch Engine")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.batchEngineMode) {
                                ForEach(BatchEngineMode.allCases) { mode in
                                    Text(mode.localizedDisplayName(lang)).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 210)
                        }

                        Text(settings.batchEngineMode.localizedHint(lang))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                settingsCard(title: t("MLX 内存与生命周期", "MLX Memory Lifecycle")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(t("闲置自动释放", "Idle Unload")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.mlxIdleTimeoutMinutes) {
                                Text(t("5 分钟", "5 min")).tag(5)
                                Text(t("10 分钟", "10 min")).tag(10)
                                Text(t("30 分钟", "30 min")).tag(30)
                                Text(t("从不释放", "Never")).tag(0)
                            }
                            .labelsHidden()
                            .frame(width: 120)
                        }

                        Toggle(t("启动 App 时后台预热 MLX（约占 1.5 GB 内存）", "Prewarm MLX on launch (~1.5 GB RAM)"), isOn: $settings.prewarmMLXOnLaunch)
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
                            }
                        }
                    }
                }
            }

            settingsCard(title: t("全链路计算设备（高级 · 硬件加速 / 纯 CPU 软解）", "Compute Execution Backend (Hardware vs Pure CPU)")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(t("推理后端模式", "Compute Device")).font(.callout)
                        Spacer()
                        Picker("", selection: $settings.computeDeviceMode) {
                            ForEach(ComputeDeviceMode.allCases) { mode in
                                Text(mode.displayName(lang: lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 295)
                        .onChange(of: settings.computeDeviceMode) { _, newValue in
                            Task {
                                await coordinator.mlxManager.syncComputeDevice(newValue)
                            }
                        }
                    }

                    Text(settings.computeDeviceMode.description(lang: lang))
                        .font(.caption)
                        .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.secondary)
                        .lineSpacing(2)
                }
            }

            settingsCard(title: t("日文竖排 / 漫画原位翻译 PDF 能力", "Vertical Japanese & Manga In-Place PDF")) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("竖排日文与气泡聚簇", "Vertical Japanese & Bubble Clustering"))
                            .font(.caption.weight(.semibold))
                        Text(t("自动识别竖排版面并按「右上 → 左下」列序重排日文对白，避免漫画对话气泡被误判为 Markdown 表格。", "Automatically detects vertical layouts and reorders Japanese columns top-right to bottom-left without false table triggers."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 38).opacity(0.3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("原位翻译 PDF（保留背景/漫画）", "In-Place Translated PDF (Preserve Art)"))
                            .font(.caption.weight(.semibold))
                        Text(t("在「批量 OCR」勾选原位翻译 PDF，自动抹除原文字并匹配底色或修复复杂插画背景后矢量叠放译文。", "Enable Translated PDF in Batch OCR to detect bubbles, inpaint backgrounds via CoreML LaMa, and typeset vector text."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Video Subtitles

    private var subtitleTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                settingsCard(title: t("识别与导出默认项", "Recognition & Export Defaults")) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(t("Whisper 模型", "Whisper Model")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.subtitleModel) {
                                ForEach(whisperChoices) { m in
                                    Text(m.pickerLabel).tag(m.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        HStack {
                            Text(t("默认识别语言", "Source Language")).font(.callout)
                            Spacer()
                            Picker("", selection: $settings.subtitleLanguage) {
                                ForEach(SubtitleLanguage.allCases) { item in
                                    Text(item.localizedDisplayName(lang)).tag(item)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        Toggle(t("拖入视频到菜单栏或字幕窗口后自动开始", "Auto-start when media is dropped"), isOn: $settings.subtitleAutoStartOnDrop)
                            .font(.callout)
                    }
                }

                settingsCard(title: t("字幕格式与输出目录", "Formats & Output Folder")) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            ForEach(SubtitleExportFormat.allCases) { fmt in
                                let active = settings.subtitleFormats.contains(fmt)
                                Button {
                                    subtitleManager.toggleFormat(fmt)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                        Text(fmt.rawValue.uppercased())
                                            .font(.caption.weight(.medium))
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Picker("", selection: $settings.subtitleUseCustomOutputDir) {
                            Text(t("原视频所在目录 (默认)", "Same as Source (Default)")).tag(false)
                            Text(t("自定义目录", "Custom Folder")).tag(true)
                        }
                        .pickerStyle(.segmented)

                        HStack {
                            Text(settings.subtitleUseCustomOutputDir
                                ? settings.subtitleCustomOutputDir
                                : t("与原视频同目录生成同名 .srt/.ass/.vtt/.txt", "Generates .srt/.ass/.vtt/.txt next to source media"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if settings.subtitleUseCustomOutputDir {
                                Button(t("更改…", "Change…")) {
                                    chooseDirectory { settings.subtitleCustomOutputDir = $0 }
                                }
                            }
                        }
                    }
                }
            }

            settingsCard(title: t("专业术语提示词 (terms.txt · 同时作用于语音识别与翻译术语对齐)", "Terminology Prompt (terms.txt · Shared with Whisper & Translation)")) {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: Binding(
                        get: { uiState.subtitleTermsDraft },
                        set: { uiState.subtitleTermsDraft = $0 }
                    ))
                    .font(.system(size: 12))
                    .frame(height: 82)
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
                        Button(t("保存术语词库", "Save Terms")) {
                            do {
                                try LocalModelScanner.saveTermsPrompt(uiState.subtitleTermsDraft, transcribeBasePath: settings.transcribeBasePath)
                                uiState.subtitleTermsSavedMessage = t("已保存 ✓", "Saved ✓")
                                Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                            } catch {
                                uiState.subtitleTermsSavedMessage = "\(t("保存失败", "Save failed")): \(error.localizedDescription)"
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Categorized Full-Height Models Manager

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !updateChecker.availableUpgrades.isEmpty {
                settingsCard(title: t("发现同系列同参数新版本（严格直系升级建议）", "Same-Lineage Model Upgrades Available")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(updateChecker.availableUpgrades) { upg in
                            HStack(spacing: 8) {
                                Circle().fill(Color.red).frame(width: 7, height: 7)
                                Text(upg.summaryText)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Button(t("忽略", "Dismiss")) {
                                    updateChecker.dismiss(upg, settings: settings)
                                }
                                .font(.caption)
                                Button(t("升级下载", "Upgrade")) {
                                    downloadManager.download(
                                        repoIDs: [upg.candidateID],
                                        ocrBasePath: settings.ocrBasePath,
                                        useMirror: settings.useHFMirror
                                    ) {
                                        uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                                        if upg.kind == .translation {
                                            settings.selectedTranslationModel = upg.candidateID
                                        } else if upg.kind == .vlm {
                                            settings.selectedVLMModel = upg.candidateID
                                        }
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

            settingsCard(title: t("当前激活模型 & 更新检查", "Active Models & Update Check")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("VLM").font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        Picker("", selection: $settings.selectedVLMModel) {
                            ForEach(vlmChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedVLMModel) { _, _ in
                            coordinator.notifyModelSelectionChanged()
                        }

                        Text(t("版面", "Layout")).font(.caption).foregroundStyle(.secondary)
                        Picker("", selection: $settings.selectedLayoutModel) {
                            ForEach(layoutChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                            Text(t("整页直出（无版面切块）", "Full-Page Direct (No Layout)")).tag("")
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedLayoutModel) { _, _ in
                            coordinator.notifyModelSelectionChanged()
                        }
                    }

                    HStack(spacing: 10) {
                        Text(t("翻译", "MT")).font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        Picker("", selection: $settings.selectedTranslationModel) {
                            ForEach(translationModelChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                        }
                        .labelsHidden()

                        Spacer()
                        Button(updateChecker.isChecking ? t("检查中…", "Checking…") : t("检查直系更新", "Check Updates")) {
                            Task {
                                await updateChecker.checkForUpdates(
                                    installedOCR: uiState.discoveredModels,
                                    installedWhisper: uiState.discoveredWhisperModels,
                                    settings: settings,
                                    force: true
                                )
                            }
                        }
                        .disabled(updateChecker.isChecking)

                        Button(t("打开模型目录", "Models Folder")) {
                            let target = settings.customModelsDirectoryURL
                            try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(target)
                        }
                        Button(t("刷新", "Refresh")) {
                            uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                            uiState.refreshWhisperModels(transcribeBasePath: settings.transcribeBasePath)
                        }
                    }

                    if let checkMsg = updateChecker.lastCheckMessage {
                        Text(checkMsg)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Full-height categorized model download center
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(t("推荐模型一键下载（不内置于安装包）", "One-Click Model Center (Downloaded On Demand)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle(t("使用国内镜像站 (hf-mirror.com)", "China Mirror (hf-mirror.com)"), isOn: $settings.useHFMirror)
                        .font(.caption)
                }

                // Top 4-category status/filter bar
                HStack(spacing: 8) {
                    ForEach(ModelDownloadCategory.allCases) { category in
                        let selected = uiState.selectedModelCategory == category
                        let countBadge = categoryCountBadge(for: category)
                        Button {
                            uiState.selectedModelCategory = category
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
                                        .background(selected ? Color.white.opacity(0.24) : Color.primary.opacity(0.08), in: Capsule())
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
                                    .strokeBorder(selected ? Color.white.opacity(0.25) : Color.primary.opacity(0.08), lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        if uiState.selectedModelCategory == .subtitle {
                            whisperCategoryContent
                        } else {
                            let items = ModelCatalog.items(for: uiState.selectedModelCategory)
                            ForEach(items) { item in
                                modelCatalogRow(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.automatic)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if uiState.selectedModelCategory != .subtitle {
                    HStack(spacing: 8) {
                        TextField(t("输入任意 HuggingFace Repo ID (如 org/model)", "Enter any HuggingFace Repo ID (e.g. org/model)"), text: Binding(
                            get: { uiState.customRepoInput },
                            set: { uiState.customRepoInput = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        Button(t("下载", "Download")) {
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
                }

                modelDownloadProgressFooter
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func categoryCountBadge(for category: ModelDownloadCategory) -> String? {
        if category == .subtitle {
            let count = uiState.discoveredWhisperModels.count
            return count > 0 ? "\(count)" : nil
        }
        let items = ModelCatalog.items(for: category)
        let installedCount = items.filter { installedIDs.contains($0.id) }.count
        return "\(installedCount)/\(items.count)"
    }

    private func modelCatalogRow(_ item: CatalogModelItem) -> some View {
        let installed = installedIDs.contains(item.id)
        let needsHighMem = item.recommendedMinMemoryGB > uiState.hardwareProfile.memoryGB

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(item.localizedName(lang))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(item.sizeDescription)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .foregroundStyle(.secondary)

                    if item.isRecommendedDefault {
                        Text(t("默认推荐", "Recommended"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(.tint)
                    } else if needsHighMem {
                        Text(t("建议 \(item.recommendedMinMemoryGB)GB+ 内存", "\(item.recommendedMinMemoryGB)GB+ RAM"))
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(Color.orange)
                    }
                }

                Text(item.localizedDescription(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(item.id)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if installed {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(t("已安装", "Installed"))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.green.opacity(0.14), in: Capsule())
            } else {
                Button(t("一键下载", "Download")) {
                    downloadManager.download(
                        repoIDs: [item.id],
                        ocrBasePath: settings.ocrBasePath,
                        useMirror: settings.useHFMirror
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
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var whisperCategoryContent: some View {
        let hasMainWhisper = uiState.discoveredWhisperModels.contains(where: { $0.id == AppSettings.defaultWhisperModel })
        let hasAnyWhisper = !uiState.discoveredWhisperModels.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                envPill(label: "whisper-cli", ok: uiState.envStatusWhisperOK)
                envPill(label: "ffmpeg", ok: uiState.envStatusFFmpegOK)
                envPill(
                    label: t("CoreML ANE 编码器", "CoreML ANE Encoder"),
                    ok: uiState.discoveredWhisperModels.contains(where: \.hasCoreML)
                )
                Spacer()
                Button(t("打开字幕模型目录", "Open Subtitle Models")) {
                    let target = settings.whisperModelsDirectoryURL
                    try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(target)
                }
                .controlSize(.small)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text("Whisper large-v3-turbo-q5_0 + CoreML ANE")
                            .font(.callout.weight(.semibold))
                        Text("~547 MB + ANE")
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .foregroundStyle(.secondary)
                        Text(t("视频字幕主力", "Primary Subtitle"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(.tint)
                    }
                    Text(ModelCatalog.whisperRecommendedDescription(lang: lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if hasMainWhisper && uiState.envStatusWhisperOK && uiState.envStatusFFmpegOK {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(t("已安装", "Installed"))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.14), in: Capsule())
                } else {
                    Button(setupManager.isConfiguringSubtitle ? t("配置中…", "Installing…") : t("一键安装与下载", "Install & Download")) {
                        setupManager.setupSubtitleEngineAndModel(
                            transcribeBasePath: settings.transcribeBasePath,
                            useMirror: settings.useHFMirror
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
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }

            if hasAnyWhisper {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("已扫描到的本地 Whisper 模型", "Discovered Local Whisper Models"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(uiState.discoveredWhisperModels) { wm in
                        HStack {
                            Image(systemName: "waveform")
                                .foregroundStyle(.tint)
                            Text(wm.displayName)
                                .font(.caption.weight(.medium))
                            Spacer()
                            if wm.hasCoreML {
                                Text("CoreML ANE")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                            Text("\(wm.sizeMB) MB")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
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

    // MARK: - Tab 5: LAN Web Service

    private var lanTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(title: t("局域网工作台开关（同时支持批量 OCR、原位翻译 PDF、视频字幕与文本翻译）", "LAN Workspace (Zero-Login Wi-Fi Uploads & Downloads)")) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(t("开启局域网网页服务（同一 Wi-Fi 下所有设备免密直连）", "Enable LAN Web Service (same Wi-Fi devices connect directly)"), isOn: $settings.lanWebEnabled)
                        .font(.callout)
                        .onChange(of: settings.lanWebEnabled) { _, enabled in
                            Task {
                                if enabled {
                                    await lanProxy.start(port: settings.lanWebPort)
                                } else {
                                    lanProxy.stop()
                                }
                            }
                        }

                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            if lanProxy.isRunning, let url = lanProxy.listenURL {
                                HStack {
                                    Text(t("访问地址", "URL")).font(.caption).foregroundStyle(.secondary)
                                    Text(url)
                                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                                        .textSelection(.enabled)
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
                    Button(t("更改…", "Change…")) {
                        chooseLANArchiveDir()
                    }
                }
            }
        }
    }

    // MARK: - Tab 6: Translation Engine & Hub 2.0

    private var translationTab: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    translationEngineCard
                    translationPersonaAndBehaviorCard
                }

                HStack(alignment: .top, spacing: 12) {
                    glossaryManagerCard
                    translationMemoryAndTestCard
                }

                comicTranslationCard
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.automatic)
        .onAppear {
            if uiState.byokAPIKeyDraft.isEmpty, let saved = KeychainStore.loadAPIKey() {
                uiState.byokAPIKeyDraft = saved
            }
            Task { await refreshTMStats() }
        }
    }

    private var translationEngineCard: some View {
        settingsCard(title: t("全局翻译引擎与 BYOK 云端接口", "Global Translation Engine & BYOK API")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(t("翻译引擎", "Engine")).font(.callout)
                    Spacer()
                    Picker("", selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases) { eng in
                            Text(eng.localizedDisplayName(lang)).tag(eng)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 225)
                }

                HStack {
                    Text(t("默认目标语言", "Target Lang")).font(.callout)
                    Spacer()
                    Picker("", selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }

                HStack {
                    Text(t("本地 MLX 模型", "Local MLX")).font(.callout)
                    Spacer()
                    Picker("", selection: $settings.selectedTranslationModel) {
                        ForEach(translationModelChoices) { model in
                            Text(model.pickerLabel).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 225)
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

                    TextField("Base URL (https://api.deepseek.com/v1)", text: $settings.customAPIBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }

                    TextField(t("模型名称 (如 deepseek-chat / gpt-4o-mini)", "Model (e.g. deepseek-chat / gpt-4o-mini)"), text: $settings.customAPIModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }

                    HStack(spacing: 6) {
                        SecureField(t("API Key (仅存 macOS 钥匙串)", "API Key (stored in macOS Keychain)"), text: Binding(
                            get: { uiState.byokAPIKeyDraft },
                            set: { uiState.byokAPIKeyDraft = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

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
        settingsCard(title: t("AI 专家人设与字幕 / 截屏联动", "Translator Persona & Automation")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(t("翻译人设", "Persona")).font(.callout)
                    Spacer()
                    Picker("", selection: $settings.translationPersona) {
                        ForEach(TranslationPersona.allCases) { p in
                            Text(p.localizedDisplayName(lang)).tag(p)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 165)
                    .onChange(of: settings.translationPersona) { _, _ in
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }
                }

                if settings.translationPersona == .custom {
                    TextEditor(text: $settings.customPersonaPrompt)
                        .font(.caption)
                        .frame(height: 54)
                        .padding(4)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                } else {
                    Text(settings.translationPersona.systemPrompt())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 4) {
                    Text(t("字幕翻译模式（默认三态互斥）", "Subtitle Translation Mode"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.subtitleTranslateMode) {
                        ForEach(SubtitleTranslateMode.allCases) { mode in
                            Text(mode.localizedDisplayName(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider().opacity(0.25)

                Toggle(t("截屏识别后自动在侧栏显示译文", "Auto-translate captures in split pane"), isOn: $settings.autoTranslateScreenshot)
                    .font(.caption)

                Toggle(t("自动将译文（而非原文）写入剪贴板", "Copy translation to clipboard instead of source"), isOn: $settings.copyTranslationToClipboard)
                    .font(.caption)

                Toggle(t("启用本地 SQLite 翻译记忆缓存 (TM)", "Enable local SQLite Translation Memory (TM)"), isOn: $settings.translationMemoryEnabled)
                    .font(.caption)
            }
        }
    }

    private var glossaryManagerCard: some View {
        let activeProfile = glossaryStore.activeProfile(idString: settings.activeGlossaryID)

        return settingsCard(title: t("多套专业术语库 (Glossary Manager)", "Terminology Profiles (Glossary Manager)")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Picker(t("当前生效", "Active"), selection: $settings.activeGlossaryID) {
                        Text(t("仅回退 terms.txt / 无", "Fallback terms.txt / None")).tag("")
                        ForEach(glossaryStore.profiles) { profile in
                            Text("\(profile.name) (\(profile.entries.count))").tag(profile.id.uuidString)
                        }
                    }
                    .labelsHidden()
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
                        .help(t("删除当前术语库", "Delete active profile"))
                    }
                }

                HStack(spacing: 6) {
                    TextField(t("新建术语库名称（如 漫画角色库）", "New profile name (e.g. Manga Cast)"), text: Binding(
                        get: { uiState.newGlossaryName },
                        set: { uiState.newGlossaryName = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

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

                        TextField(t("指定译法（可留空）", "Target (optional)"), text: Binding(
                            get: { uiState.newTermTarget },
                            set: { uiState.newTermTarget = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                        Button(t("添加", "Add")) {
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
                            .frame(height: 54, alignment: .center)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(profile.entries) { entry in
                                    HStack(spacing: 6) {
                                        Text(entry.source)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text("→")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text(entry.target.isEmpty ? t("(保持/自定)", "(Keep)") : entry.target)
                                            .font(.caption)
                                            .foregroundStyle(entry.target.isEmpty ? .secondary : .primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Button {
                                            glossaryStore.removeEntry(profileID: profile.id, entryID: entry.id)
                                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                                        } label: {
                                            Image(systemName: "xmark.circle")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
                                }
                            }
                        }
                        .frame(maxHeight: 96)
                    }

                    HStack(spacing: 8) {
                        Button(t("导入 CSV…", "Import CSV…")) {
                            importGlossaryCSV(into: profile.id)
                        }
                        .controlSize(.small)

                        Button(t("导出 CSV…", "Export CSV…")) {
                            exportGlossaryCSV(profile: profile)
                        }
                        .controlSize(.small)
                        .disabled(profile.entries.isEmpty)

                        Spacer()
                        if let status = uiState.glossaryStatusMessage {
                            Text(status)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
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
        settingsCard(title: t("翻译记忆缓存 (SQLite TM) & 连通性测试", "SQLite Translation Memory & Live Test")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.checkmark")
                        .foregroundStyle(.tint)
                    Text(uiState.tmStatsText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(t("刷新", "Refresh")) {
                        Task { await refreshTMStats() }
                    }
                    .controlSize(.mini)

                    Button(uiState.isClearingTM ? t("清空中…", "Clearing…") : t("清空缓存", "Clear TM")) {
                        Task { await clearAllTMCache() }
                    }
                    .controlSize(.mini)
                    .disabled(uiState.isClearingTM)
                }

                Divider().opacity(0.25)

                HStack(spacing: 8) {
                    TextField(t("输入测试文本（支持日 / 英 / 中）", "Enter test phrase (JP/EN/ZH)"), text: Binding(
                        get: { uiState.translationTestInput },
                        set: { uiState.translationTestInput = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                    Button(uiState.isTestingTranslation ? t("翻译中…", "Running…") : t("测试翻译", "Test")) {
                        runLiveTranslationTest()
                    }
                    .disabled(uiState.isTestingTranslation)
                    .controlSize(.small)
                }

                if !uiState.translationTestOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(uiState.translationTestOutput)
                            .font(.caption)
                            .textSelection(.enabled)
                        if !uiState.translationTestMeta.isEmpty {
                            Text(uiState.translationTestMeta)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var comicTranslationCard: some View {
        let hasDetector = installedIDs.contains("ogkalu/comic-text-and-bubble-detector")
            || LocalModelScanner.findComicDetectorONNX(ocrBasePath: settings.ocrBasePath) != nil
        let hasLaMa = installedIDs.contains("mlboydaisuke/LaMa-CoreML")
            || LocalModelScanner.findLaMaCoreMLPackage(ocrBasePath: settings.ocrBasePath) != nil

        return settingsCard(title: t("漫画翻译引擎 2.0（Apple GPU / NPU 视觉加速 · 按需下载）", "Manga Engine 2.0 (Apple GPU / NPU Vision)")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text(t("拟声词 (SFX) 策略", "SFX Strategy")).font(.callout)
                    Picker("", selection: $settings.comicSFXStrategy) {
                        ForEach(ComicSFXStrategy.allCases) { st in
                            Text(st.localizedDisplayName(lang)).tag(st)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 245)
                    .onChange(of: settings.comicSFXStrategy) { _, _ in
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }

                    Spacer()

                    Toggle(t("竖长气泡自动竖排中文 (CoreText)", "Vertical CJK in Tall Bubbles"), isOn: $settings.comicVerticalTypesetting)
                        .font(.caption)
                        .onChange(of: settings.comicVerticalTypesetting) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }

                    Toggle(t("JPEG 流压缩控制 PDF 体积", "JPEG Compression"), isOn: $settings.comicPDFCompressionEnabled)
                        .font(.caption)
                        .onChange(of: settings.comicPDFCompressionEnabled) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                }

                Divider().opacity(0.25)

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: hasDetector ? "checkmark.circle.fill" : "cpu")
                            .foregroundStyle(hasDetector ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("comic-text-detector")
                                .font(.caption.weight(.medium))
                            Text(hasDetector
                                ? t("已安装 · ONNX CoreML GPU/NPU 加速", "Installed · ONNX CoreML GPU/NPU")
                                : t("~44 MB · 未安装时回退纹理启发式", "~44 MB · Heuristic fallback if omitted"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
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
                            .controlSize(.mini)
                            .disabled(downloadManager.isDownloading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        Image(systemName: hasLaMa ? "checkmark.circle.fill" : "wand.and.stars")
                            .foregroundStyle(hasLaMa ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("LaMa-CoreML")
                                .font(.caption.weight(.medium))
                            Text(hasLaMa
                                ? t("已安装 · CoreML GPU/ANE 无损修补", "Installed · CoreML GPU/ANE Inpaint")
                                : t("~216 MB · 未安装时回退谐波修复", "~216 MB · Harmonic fallback if omitted"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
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
                            .controlSize(.mini)
                            .disabled(downloadManager.isDownloading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
        req.httpMethod = "POST"
        req.timeoutInterval = 2.0
        _ = try? await URLSession.shared.data(for: req)
        await refreshTMStats()
        await MainActor.run { uiState.isClearingTM = false }
    }

    // MARK: - Helpers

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
            Task {
                await lanProxy.syncArchiveDirectoryIfRunning()
            }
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
