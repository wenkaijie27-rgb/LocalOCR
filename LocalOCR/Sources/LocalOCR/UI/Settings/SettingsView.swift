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
    let updateChecker: ModelUpdateChecker
    let uiState: UIInteractionState
    let openOnboarding: () -> Void

    private let translationService = TranslationService()
    private let tmStore = TranslationMemoryStore.shared

    private var vlmChoices: [DiscoveredModel] {
        var list = uiState.discoveredModels.vlmModels
        if !list.contains(where: { $0.id == settings.selectedVLMModel }) {
            list.insert(
                DiscoveredModel(
                    id: settings.selectedVLMModel,
                    displayName: URL(fileURLWithPath: settings.selectedVLMModel).lastPathComponent,
                    kind: .vlm,
                    source: "当前配置",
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
                    source: "当前配置",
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
                    source: "推荐预设",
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
                .frame(width: 196)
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
                    Text("Apple Silicon")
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
                Text("MLX: \(coordinator.mlxManager.status.displayText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(lanProxy.isRunning ? "LAN: 在线 (:\(settings.lanWebPort))" : "LAN: 未开启")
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
                Text(tab.title)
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
                Text(uiState.selectedSettingsTab.title)
                    .font(.title2.weight(.semibold))
                Text(uiState.selectedSettingsTab.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            switch uiState.selectedSettingsTab {
            case .general:
                generalTab
            case .ocr:
                ocrTab
            case .subtitle:
                subtitleTab
            case .models:
                modelsTab
            case .lan:
                lanTab
            case .translation:
                translationTab
            }

            Spacer(minLength: 0)
        }
        .padding(20)
    }

    // MARK: - Tab 1: General & Environment

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                settingsCard(title: "截屏与交互") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("全局截屏快捷键").font(.callout)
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

                        Toggle("完成或复制时播放提示音", isOn: $settings.playSound)
                            .font(.callout)

                        Divider().opacity(0.25)

                        HStack {
                            Button("打开欢迎引导") {
                                openOnboarding()
                            }
                            Spacer()
                            Button("重新检测环境") {
                                uiState.refreshEnvironmentStatus(
                                    ocrBasePath: settings.ocrBasePath,
                                    transcribeBasePath: settings.transcribeBasePath
                                )
                                Task {
                                    let ok = await coordinator.mlxManager.refreshHealth()
                                    uiState.settingsHealthResult = ok
                                        ? "MLX 后台服务在线 (127.0.0.1:8765)"
                                        : (uiState.envStatusPythonOK ? "本地 Python/MLX 环境完整（按需自动唤醒）" : "未检测到 .venv Python 环境")
                                }
                            }
                        }
                    }
                }

                settingsCard(title: "本地运行环境状态") {
                    VStack(alignment: .leading, spacing: 8) {
                        envRow("Apple Vision (支持竖排日文)", ok: uiState.envStatusVisionOK, detail: "系统内置")
                        envRow("MLX OCR & 翻译引擎", ok: uiState.envStatusPythonOK, detail: coordinator.mlxManager.status.displayText)
                        envRow("Whisper-CLI (CoreML)", ok: uiState.envStatusWhisperOK, detail: "\(uiState.discoveredWhisperModels.count) 个模型")
                        envRow("FFmpeg 音轨提取", ok: uiState.envStatusFFmpegOK, detail: uiState.envStatusFFmpegOK ? "已就绪" : "缺失")
                        if let healthResult = uiState.settingsHealthResult {
                            Text(healthResult)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            settingsCard(title: "本地引擎根目录配置") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("OCR 目录").font(.callout).frame(width: 90, alignment: .leading)
                        TextField("OCR 根目录", text: $settings.ocrBasePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: settings.ocrBasePath) { _, newPath in
                                uiState.refreshModels(ocrBasePath: newPath)
                                uiState.refreshEnvironmentStatus(ocrBasePath: newPath, transcribeBasePath: settings.transcribeBasePath)
                            }
                        Button("浏览…") { chooseDirectory { settings.ocrBasePath = $0 } }
                    }

                    HStack(spacing: 10) {
                        Text("字幕目录").font(.callout).frame(width: 90, alignment: .leading)
                        TextField("Transcribe 根目录", text: $settings.transcribeBasePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: settings.transcribeBasePath) { _, newPath in
                                uiState.refreshWhisperModels(transcribeBasePath: newPath)
                                uiState.refreshEnvironmentStatus(ocrBasePath: settings.ocrBasePath, transcribeBasePath: newPath)
                            }
                        Button("浏览…") { chooseDirectory { settings.transcribeBasePath = $0 } }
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
                settingsCard(title: "调度策略") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("截屏路由策略").font(.callout)
                            Spacer()
                            Picker("", selection: $settings.routingMode) {
                                ForEach(RoutingMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                        }

                        HStack {
                            Text("批量默认引擎").font(.callout)
                            Spacer()
                            Picker("", selection: $settings.batchEngineMode) {
                                ForEach(BatchEngineMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                        }

                        Text(settings.batchEngineMode.hint)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                settingsCard(title: "MLX 内存与生命周期") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("闲置自动释放").font(.callout)
                            Spacer()
                            Picker("", selection: $settings.mlxIdleTimeoutMinutes) {
                                Text("5 分钟").tag(5)
                                Text("10 分钟").tag(10)
                                Text("30 分钟").tag(30)
                                Text("从不释放").tag(0)
                            }
                            .labelsHidden()
                            .frame(width: 120)
                        }

                        Toggle("启动 App 时后台预热 MLX（约占 1.5 GB 内存）", isOn: $settings.prewarmMLXOnLaunch)
                            .font(.callout)

                        HStack {
                            Text("当前状态: \(coordinator.mlxManager.status.displayText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if coordinator.mlxManager.status.isWarm {
                                Button("立即释放内存") {
                                    coordinator.unloadMLXMemory()
                                }
                            }
                        }
                    }
                }
            }

            settingsCard(title: "日文竖排 / 漫画原位翻译 PDF 能力") {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("竖排日文与气泡聚簇")
                            .font(.caption.weight(.semibold))
                        Text("自动识别竖排版面并按「右上 → 左下」列序重排日文对白，避免漫画对话气泡被误判为 Markdown 表格。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 38).opacity(0.3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("原位翻译 PDF（保留背景/漫画）")
                            .font(.caption.weight(.semibold))
                        Text("在「批量 OCR」勾选原位翻译 PDF，自动抹除原文字并匹配底色或修复复杂插画背景后矢量叠放译文。")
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
                settingsCard(title: "识别与导出默认项") {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text("Whisper 模型").font(.callout)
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
                            Text("默认识别语言").font(.callout)
                            Spacer()
                            Picker("", selection: $settings.subtitleLanguage) {
                                ForEach(SubtitleLanguage.allCases) { lang in
                                    Text(lang.displayName).tag(lang)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        Toggle("拖入视频到菜单栏或字幕窗口后自动开始", isOn: $settings.subtitleAutoStartOnDrop)
                            .font(.callout)
                    }
                }

                settingsCard(title: "字幕格式与输出目录") {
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
                            Text("原视频所在目录 (默认)").tag(false)
                            Text("自定义目录").tag(true)
                        }
                        .pickerStyle(.segmented)

                        HStack {
                            Text(settings.subtitleUseCustomOutputDir ? settings.subtitleCustomOutputDir : "与原视频同目录生成同名 .srt/.ass/.vtt/.txt")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if settings.subtitleUseCustomOutputDir {
                                Button("更改…") {
                                    chooseDirectory { settings.subtitleCustomOutputDir = $0 }
                                }
                            }
                        }
                    }
                }
            }

            settingsCard(title: "专业术语提示词 (terms.txt · 同时作用于语音识别与翻译术语对齐)") {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: Binding(
                        get: { uiState.subtitleTermsDraft },
                        set: { uiState.subtitleTermsDraft = $0 }
                    ))
                    .font(.system(size: 12))
                    .frame(height: 76)
                    .padding(6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                    HStack {
                        if let saved = uiState.subtitleTermsSavedMessage {
                            Text(saved).font(.caption2).foregroundStyle(.green)
                        } else {
                            Text("支持中英日混合术语列表，会同步给本地与局域网服务。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("保存术语词库") {
                            do {
                                try LocalModelScanner.saveTermsPrompt(uiState.subtitleTermsDraft, transcribeBasePath: settings.transcribeBasePath)
                                uiState.subtitleTermsSavedMessage = "已保存 ✓"
                                Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                            } catch {
                                uiState.subtitleTermsSavedMessage = "保存失败: \(error.localizedDescription)"
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Models + Strict Upgrade Notifier

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !updateChecker.availableUpgrades.isEmpty {
                settingsCard(title: "发现同系列同参数新版本（严格直系升级建议）") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(updateChecker.availableUpgrades) { upg in
                            HStack(spacing: 8) {
                                Circle().fill(Color.red).frame(width: 7, height: 7)
                                Text(upg.summaryText)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Button("忽略") {
                                    updateChecker.dismiss(upg, settings: settings)
                                }
                                .font(.caption)
                                Button("升级下载") {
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

            settingsCard(title: "当前激活模型 & 更新检查") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("VLM").font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                        Picker("", selection: $settings.selectedVLMModel) {
                            ForEach(vlmChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedVLMModel) { _, _ in
                            coordinator.notifyModelSelectionChanged()
                        }

                        Text("版面").font(.caption).foregroundStyle(.secondary)
                        Picker("", selection: $settings.selectedLayoutModel) {
                            ForEach(layoutChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                            Text("整页直出（无版面切块）").tag("")
                        }
                        .labelsHidden()
                        .onChange(of: settings.selectedLayoutModel) { _, _ in
                            coordinator.notifyModelSelectionChanged()
                        }
                    }

                    HStack(spacing: 10) {
                        Text("翻译").font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                        Picker("", selection: $settings.selectedTranslationModel) {
                            ForEach(translationModelChoices) { model in
                                Text(model.pickerLabel).tag(model.id)
                            }
                        }
                        .labelsHidden()

                        Spacer()
                        Button(updateChecker.isChecking ? "检查中…" : "检查直系模型更新") {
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

                        Button("打开模型目录") {
                            let target = settings.customModelsDirectoryURL
                            try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(target)
                        }
                        Button("刷新") {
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

            settingsCard(title: "推荐模型一键下载（不内置于安装包）") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("使用国内镜像站 (hf-mirror.com)", isOn: $settings.useHFMirror)
                        .font(.caption)

                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(ModelCatalog.recommendedItems) { item in
                                let installed = installedIDs.contains(item.id)
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.displayName).font(.caption.weight(.medium))
                                        Text("\(item.sizeDescription) · \(item.description)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if installed {
                                        Text("已安装 ✓").font(.caption2).foregroundStyle(.green)
                                    } else {
                                        Button("下载") {
                                            downloadManager.download(
                                                repoIDs: [item.id],
                                                ocrBasePath: settings.ocrBasePath,
                                                useMirror: settings.useHFMirror
                                            ) {
                                                uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                                            }
                                        }
                                        .font(.caption)
                                        .disabled(downloadManager.isDownloading)
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: 156)

                    HStack(spacing: 8) {
                        TextField("输入任意 HuggingFace Repo ID (如 org/model)", text: Binding(
                            get: { uiState.customRepoInput },
                            set: { uiState.customRepoInput = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        Button("下载") {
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

                    if downloadManager.isDownloading || !downloadManager.statusMessage.isEmpty {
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
                                    Button("取消") { downloadManager.cancel() }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 5: LAN Web Service

    private var lanTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(title: "局域网工作台开关（同时支持批量 OCR、原位翻译 PDF、视频字幕与文本翻译）") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("开启局域网网页服务（同一 Wi-Fi 下所有设备免密直连）", isOn: $settings.lanWebEnabled)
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
                                    Text("访问地址").font(.caption).foregroundStyle(.secondary)
                                    Text(url)
                                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                                HStack(spacing: 8) {
                                    Button("复制网址") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(url, forType: .string)
                                    }
                                    Button("在浏览器打开") {
                                        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                                    }
                                }
                            } else if let err = lanProxy.lastError {
                                Text("服务错误: \(err)").font(.caption).foregroundStyle(.red)
                            } else {
                                Text("服务未运行 · 开启后即可在手机/iPad/其他电脑上传文档与视频。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Toggle("显示扫码二维码（默认关闭，按需开启）", isOn: $settings.lanShowQRCode)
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

            settingsCard(title: "网页上传结果 Mac 归档目录") {
                HStack(spacing: 10) {
                    Text(settings.lanWebOutputDir)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("打开目录") {
                        let url = URL(fileURLWithPath: settings.lanWebOutputDir, isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    Button("更改…") {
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
        settingsCard(title: "全局翻译引擎与 BYOK 云端接口") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("翻译引擎").font(.callout)
                    Spacer()
                    Picker("", selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases) { eng in
                            Text(eng.displayName).tag(eng)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 215)
                }

                HStack {
                    Text("默认目标语言").font(.callout)
                    Spacer()
                    Picker("", selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }

                HStack {
                    Text("本地 MLX 模型").font(.callout)
                    Spacer()
                    Picker("", selection: $settings.selectedTranslationModel) {
                        ForEach(translationModelChoices) { model in
                            Text(model.pickerLabel).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 215)
                }

                Text(settings.translationEngine.tierDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if settings.translationEngine == .customAPI {
                    Divider().opacity(0.25)

                    Text("快捷供应商预设 (OpenAI Compatible)")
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

                    TextField("Base URL (如 https://api.deepseek.com/v1)", text: $settings.customAPIBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }

                    TextField("模型名称 (如 deepseek-chat / gpt-4o-mini)", text: $settings.customAPIModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }

                    HStack(spacing: 6) {
                        SecureField("API Key (仅存 macOS 钥匙串)", text: Binding(
                            get: { uiState.byokAPIKeyDraft },
                            set: { uiState.byokAPIKeyDraft = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                        Button("保存") {
                            let ok = KeychainStore.saveAPIKey(uiState.byokAPIKeyDraft)
                            uiState.byokKeySavedHint = ok ? "已存入钥匙串 ✓" : "保存失败"
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                        .controlSize(.small)

                        Button("清除") {
                            _ = KeychainStore.deleteAPIKey()
                            uiState.byokAPIKeyDraft = ""
                            uiState.byokKeySavedHint = "已清除"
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
        settingsCard(title: "AI 专家人设与字幕 / 截屏联动") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("翻译人设").font(.callout)
                    Spacer()
                    Picker("", selection: $settings.translationPersona) {
                        ForEach(TranslationPersona.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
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
                    Text("字幕翻译模式（默认三态互斥）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.subtitleTranslateMode) {
                        ForEach(SubtitleTranslateMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider().opacity(0.25)

                Toggle("截屏识别后自动在侧栏显示译文", isOn: $settings.autoTranslateScreenshot)
                    .font(.caption)

                Toggle("自动将译文（而非原文）写入剪贴板", isOn: $settings.copyTranslationToClipboard)
                    .font(.caption)

                Toggle("启用本地 SQLite 翻译记忆缓存 (TM)", isOn: $settings.translationMemoryEnabled)
                    .font(.caption)
            }
        }
    }

    private var glossaryManagerCard: some View {
        let activeProfile = glossaryStore.activeProfile(idString: settings.activeGlossaryID)

        return settingsCard(title: "多套专业术语库 (Glossary Manager)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Picker("当前生效", selection: $settings.activeGlossaryID) {
                        Text("仅回退 terms.txt / 无").tag("")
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
                        .help("删除当前术语库")
                    }
                }

                HStack(spacing: 6) {
                    TextField("新建术语库名称（如 漫画角色库）", text: Binding(
                        get: { uiState.newGlossaryName },
                        set: { uiState.newGlossaryName = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                    Button("新建") {
                        let created = glossaryStore.addProfile(name: uiState.newGlossaryName)
                        settings.activeGlossaryID = created.id.uuidString
                        uiState.newGlossaryName = ""
                        uiState.glossaryStatusMessage = "已创建「\(created.name)」"
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }
                    .controlSize(.small)
                }

                if let profile = activeProfile {
                    HStack(spacing: 6) {
                        TextField("原文术语", text: Binding(
                            get: { uiState.newTermSource },
                            set: { uiState.newTermSource = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                        Text("→").font(.caption).foregroundStyle(.secondary)

                        TextField("指定译法（可留空）", text: Binding(
                            get: { uiState.newTermTarget },
                            set: { uiState.newTermTarget = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                        Button("添加") {
                            glossaryStore.addEntry(profileID: profile.id, source: uiState.newTermSource, target: uiState.newTermTarget)
                            uiState.newTermSource = ""
                            uiState.newTermTarget = ""
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                        .controlSize(.small)
                        .disabled(uiState.newTermSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if profile.entries.isEmpty {
                        Text("暂无词条 · 可手动添加或从 CSV 导入 (source,target)")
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
                                        Text(entry.target.isEmpty ? "(保持/自定)" : entry.target)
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
                        Button("导入 CSV…") {
                            importGlossaryCSV(into: profile.id)
                        }
                        .controlSize(.small)

                        Button("导出 CSV…") {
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
                    Text("未选择术语库时，将自动使用 Subtitle 工具栏的 `terms.txt` 作为术语提示。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var translationMemoryAndTestCard: some View {
        settingsCard(title: "翻译记忆缓存 (SQLite TM) & 连通性测试") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.checkmark")
                        .foregroundStyle(.tint)
                    Text(uiState.tmStatsText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新") {
                        Task { await refreshTMStats() }
                    }
                    .controlSize(.mini)

                    Button(uiState.isClearingTM ? "清空中…" : "清空缓存") {
                        Task { await clearAllTMCache() }
                    }
                    .controlSize(.mini)
                    .disabled(uiState.isClearingTM)
                }

                Divider().opacity(0.25)

                HStack(spacing: 8) {
                    TextField("输入测试文本（支持日 / 英 / 中）", text: Binding(
                        get: { uiState.translationTestInput },
                        set: { uiState.translationTestInput = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                    Button(uiState.isTestingTranslation ? "翻译中…" : "测试翻译") {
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

        return settingsCard(title: "漫画翻译引擎 2.0（Apple GPU / NPU 视觉加速 · 按需下载）") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("拟声词 (SFX) 处理策略").font(.callout)
                    Picker("", selection: $settings.comicSFXStrategy) {
                        ForEach(ComicSFXStrategy.allCases) { st in
                            Text(st.displayName).tag(st)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 245)
                    .onChange(of: settings.comicSFXStrategy) { _, _ in
                        Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                    }

                    Spacer()

                    Toggle("竖长气泡自动竖排中文 (CoreText)", isOn: $settings.comicVerticalTypesetting)
                        .font(.caption)
                        .onChange(of: settings.comicVerticalTypesetting) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }

                    Toggle("JPEG 流压缩控制 PDF 体积", isOn: $settings.comicPDFCompressionEnabled)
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
                            Text("气泡/浮字分割 (comic-text-detector)")
                                .font(.caption.weight(.medium))
                            Text(hasDetector ? "已安装 · ONNX CoreML GPU/NPU 加速" : "~44 MB · 未安装时自动使用纹理启发式识别")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if !hasDetector {
                            Button("下载 (~44 MB)") {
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
                            Text("LaMa 背景无损修补 (CoreML)")
                                .font(.caption.weight(.medium))
                            Text(hasLaMa ? "已安装 · 原生 CoreML GPU/ANE 无损擦除" : "~216 MB · 未安装时回退谐波修复")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if !hasLaMa {
                            Button("下载 (~216 MB)") {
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
                                Button("取消") { downloadManager.cancel() }.controlSize(.mini)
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
        let lang = settings.translationTargetLang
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
                    targetLang: lang,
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
                    uiState.translationTestOutput = "测试失败: \(error.localizedDescription)"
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
            uiState.glossaryStatusMessage = "已导入 \(count) 条"
            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
        } catch {
            uiState.glossaryStatusMessage = "导入失败: \(error.localizedDescription)"
        }
    }

    private func exportGlossaryCSV(profile: GlossaryProfile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(profile.name).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try glossaryStore.exportCSV(profileID: profile.id, to: url)
            uiState.glossaryStatusMessage = "已导出 CSV ✓"
        } catch {
            uiState.glossaryStatusMessage = "导出失败: \(error.localizedDescription)"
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
            uiState.tmStatsText = "\(totalCount) 条已缓存 · \(totalKB) KB"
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
