import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    /// Keyboard focus of the ⌘F field (focus is not view state the project rule forbids; it has no @Observable equivalent).
    @FocusState private var searchFocused: Bool
    @Environment(\.openWindow) private var openWindow
    @Bindable var settings: AppSettings
    let coordinator: OCRCoordinator
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let glossaryStore: GlossaryStore
    let termPackManager: TermPackManager
    let lexiconStore: LexiconStore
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
        .destructiveActionHost(uiState.lexiconActions, lang: lang)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text("LocalOCR")
                        .font(.headline.weight(.semibold))
                    Text(uiState.hardwareProfile.chipFamily.displayName(lang: lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 12)

            settingsSearchField

            if uiState.settingsSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                ForEach(SettingsTab.allCases) { tab in
                    sidebarRow(tab)
                }
            } else {
                settingsSearchResults
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                Divider()
                Text("\(t("本地模型", "Local models"))：\(coordinator.mlxManager.status.localizedDisplayText(lang))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(settings.computeDeviceMode == .cpuOnly
                    ? t("计算：只用 CPU", "Compute: CPU only")
                    : t("计算：硬件加速", "Compute: accelerated"))
                    .font(.caption)
                    .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.secondary)
                Text(lanProxy.isRunning ? "\(t("局域网", "LAN"))：\(t("已开启", "On")) (:\(settings.lanWebPort))" : "\(t("局域网", "LAN"))：\(t("未开启", "Off"))")
                    .font(.caption)
                    .foregroundStyle(lanProxy.isRunning ? Color.green : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 12)
    }

    private var searchResults: [SettingsSearchEntry] {
        SettingsSearch.results(for: uiState.settingsSearchQuery, lang: lang)
    }

    private var settingsSearchField: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(t("搜索设置", "Search settings"), text: Binding(
                get: { uiState.settingsSearchQuery },
                set: { uiState.settingsSearchQuery = $0; uiState.settingsSearchSelection = 0 }
            ))
            .textFieldStyle(.plain)
            .focused($searchFocused)
            .onSubmit { openSearchResult(at: uiState.settingsSearchSelection) }
            .onKeyPress(.downArrow) {
                uiState.settingsSearchSelection = min(uiState.settingsSearchSelection + 1, max(0, searchResults.count - 1))
                return .handled
            }
            .onKeyPress(.upArrow) {
                uiState.settingsSearchSelection = max(0, uiState.settingsSearchSelection - 1)
                return .handled
            }
            .onKeyPress(.escape) {
                uiState.settingsSearchQuery = ""
                searchFocused = false
                return .handled
            }
            if !uiState.settingsSearchQuery.isEmpty {
                Button {
                    uiState.settingsSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(t("清除", "Clear"))
            } else {
                Text("⌘F").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, 6) // ui-lint: allow matches the 36pt sidebar rows
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
        .padding(.bottom, DS.Space.xs)
        .background {
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var settingsSearchResults: some View {
        let results = searchResults
        if results.isEmpty {
            HelpText(t("没有找到，换个说法试试", "Nothing found; try other words"))
                .padding(.horizontal, DS.Space.s)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { i, entry in
                        Button {
                            openSearchResult(at: i)
                        } label: {
                            HStack(spacing: DS.Space.s) {
                                Image(systemName: entry.tab.systemImage)
                                    .frame(width: 18)
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(entry.title(lang)).lineLimit(1)
                                    Text(entry.tab.localizedTitle(lang)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, DS.Space.s)
                            .padding(.vertical, DS.Space.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                i == uiState.settingsSearchSelection ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .macOSScrollGutter(leading: 0, trailing: 8)
        }
    }

    private func openSearchResult(at index: Int) {
        let results = searchResults
        guard results.indices.contains(index) else { return }
        let entry = results[index]
        uiState.selectedSettingsTab = entry.tab
        if let section = entry.lexiconSection {
            if !LexiconSection.simpleLayers.contains(section), section.isLayer {
                uiState.lexiconBrowser.showAllLayers = true
            }
            uiState.lexiconBrowser.section = section
        }
        let title = entry.title(lang)
        uiState.settingsSearchQuery = ""
        searchFocused = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            uiState.settingsScrollTarget = title
            uiState.settingsHighlight = title
            try? await Task.sleep(for: .seconds(1.6))
            if uiState.settingsHighlight == title { uiState.settingsHighlight = nil }
        }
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
            HStack(spacing: 8) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? .white : .accentColor)
                Text(tab.localizedTitle(lang))
                    .font(.body.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .white : .primary)
                Spacer(minLength: 4)
                tabBadge(for: tab, selected: selected)
            }
            .padding(.horizontal, 12)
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
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(uiState.selectedSettingsTab.localizedTitle(lang))
                    .font(.title2.weight(.semibold))
                Text(uiState.selectedSettingsTab.localizedSubtitle(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            ScrollViewReader { proxy in
            Group {
            switch uiState.selectedSettingsTab {
            case .general:
                ScrollView(.vertical) {
                    generalTab
                        .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .appearance:
                ScrollView(.vertical) {
                    appearanceAndPopoverTab
                        .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .ocr:
                ScrollView(.vertical) {
                    ocrTab
                        .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .translation:
                ScrollView(.vertical) {
                    translationTab
                        .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .subtitle:
                ScrollView(.vertical) {
                    subtitleTab
                        .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .lexicon:
                ScrollView(.vertical) {
                    LexiconBrowserView(
                        settings: settings,
                        lexiconStore: lexiconStore,
                        termPackManager: termPackManager,
                        glossaryStore: glossaryStore,
                        state: uiState.lexiconBrowser,
                        actions: uiState.lexiconActions,
                        onLexiconChanged: { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }
                    )
                    .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            case .models:
                modelsTab
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .lan:
                ScrollView(.vertical) {
                    lanTab
                        .padding(.bottom, 8)
                }
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
                .scrollIndicators(.automatic)
            }
            }
            .onChange(of: uiState.settingsScrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .top) }
                uiState.settingsScrollTarget = nil
            }
            }
        }
    }

    // MARK: - Tab 1: General, Custom Shortcut & Sound

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: t("语言与快捷键", "Language & shortcuts")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("界面语言", "Interface Language")) {
                        Picker("", selection: $settings.appLanguage) {
                            ForEach(AppLanguage.allCases) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    Divider()

                    settingRow(title: t("截屏识别", "Capture & recognise"), help: t("点右边按钮后按下新的组合键", "Click, then press the new shortcut")) {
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

                    HStack(spacing: 8) {
                        Text(t("常用组合：", "Presets:"))
                            .font(.caption)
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
                            .font(.caption.monospaced().weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(isCurrent ? .accentColor : .secondary)
                            .controlSize(.mini)
                        }
                        Spacer()
                    }

                    Divider()

                    settingRow(title: t("屏幕取色", "Color picker"), help: t("放大镜取色，自动复制色号", "Loupe picker; copies the value")) {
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

                    Divider()

                    settingRow(title: t("滚动长截屏", "Scrolling capture"), help: t("框选区域后边滚动边拼接并识别", "Select a region, then scroll to stitch and recognise")) {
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

                    Divider()

                    HStack {
                        Toggle(t("截屏和识别完成时播放提示音", "Play sounds on capture and when recognition finishes"), isOn: $settings.playSound)
                        Spacer()
                        Button(t("试听截屏声", "Play capture sound")) {
                            SoundFeedbackService.shared.play(.captureShutter, enabled: true)
                        }
                        .controlSize(.small)
                        Button(t("试听完成声", "Play done sound")) {
                            SoundFeedbackService.shared.play(.ocrComplete, enabled: true)
                        }
                        .controlSize(.small)
                    }

                    Divider()

                    HStack {
                        Button(t("打开首次使用引导", "Open setup guide")) {
                            openOnboarding()
                        }
                        Spacer()
                        Button(t("重新检查运行环境", "Check environment again")) {
                            uiState.refreshEnvironmentStatus(
                                ocrBasePath: settings.ocrBasePath,
                                transcribeBasePath: settings.transcribeBasePath
                            )
                            Task {
                                let ok = await coordinator.mlxManager.refreshHealth()
                                uiState.settingsHealthResult = ok
                                    ? t("本地模型服务在运行", "Local model service is running")
                                    : (uiState.envStatusPythonOK
                                        ? t("本地模型环境完整，用到时自动启动", "Local model environment ready; starts when needed")
                                        : t("没有找到本地模型环境（.venv）", "Local model environment (.venv) not found"))
                            }
                        }
                    }
                }
            }

            settingsCard(title: t("取色与长截屏", "Color picker & scrolling capture")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("复制的色号格式", "Copied color format")) {
                        HStack(spacing: 8) {
                            Picker("", selection: $settings.colorCopyFormat) {
                                ForEach(ColorCopyFormat.allCases) { fmt in
                                    Text(fmt.localizedLabel(lang)).tag(fmt)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)

                            Button(t("取色", "Pick")) {
                                onStartColorPicker()
                            }
                            .controlSize(.small)
                        }
                    }

                    Divider()

                    HStack(spacing: DS.Space.xs) {
                        Toggle(t("长截屏加窗口阴影", "Add window shadow to scrolling captures"), isOn: $settings.scrollCaptureIncludeShadow)
                        InfoButton(t("和系统截图一样的窗口阴影。某一次不想要时，按住 ⌥ 再点「完成」。", "The same shadow as system screenshots. Hold ⌥ when clicking Done to skip it once."))
                    }

                    Toggle(t("边滚动边识别文字，结束时直接得到文本", "Recognise text while scrolling so it's ready when you finish"), isOn: $settings.scrollCaptureAutoOCR)

                    HStack(spacing: 12) {
                        Text(t("保存位置", "Save to")).font(.callout).frame(width: 90, alignment: .leading)
                        TextField(t("长截屏保存文件夹", "Scrolling capture folder"), text: $settings.scrollCaptureOutputDir)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
                        Button(t("浏览…", "Browse…")) {
                            chooseDirectory { settings.scrollCaptureOutputDir = $0 }
                        }
                        Button(t("打开", "Open")) {
                            openModelFolder(settings.scrollCaptureOutputDirectoryURL)
                        }
                    }

                    HStack {
                        HelpText(t("可存为 PNG、JPEG、HEIC、PDF 或 Markdown", "Saves as PNG, JPEG, HEIC, PDF or Markdown"))
                        Spacer()
                        Button(t("开始长截屏", "Start scrolling capture")) {
                            onStartScrollCapture()
                        }
                        .controlSize(.small)
                    }
                }
            }

            settingsCard(title: t("这台 Mac", "This Mac"), info: t("App 按芯片和内存自动调整识别和翻译的并发数、缓存大小。下面列出各个组件是否就绪。", "The app tunes concurrency and cache size to this chip and memory. Below: whether each component is ready.")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: uiState.hardwareProfile.hasGPUNeuralAccelerators ? "cpu.fill" : "memorychip")
                            .foregroundStyle(.tint)
                        Text(uiState.hardwareProfile.summaryBadge(lang: lang))
                            .font(.callout.weight(.semibold))
                        InfoButton(uiState.hardwareProfile.optimizationDetail(lang: lang))
                        Spacer()
                        Text(settings.computeDeviceMode == .cpuOnly
                            ? t("只用 CPU", "CPU only")
                            : t("硬件加速", "Hardware accelerated"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background((settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.green).opacity(0.16), in: Capsule())
                            .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.green)
                    }
                    Divider()

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 8) {
                        envRow(t("系统文字识别（含竖排日文）", "System text recognition (incl. vertical Japanese)"), ok: uiState.envStatusVisionOK, detail: t("系统内置", "Built-in"))
                        envRow(t("本地识别与翻译模型", "Local recognition & translation models"), ok: uiState.envStatusPythonOK, detail: coordinator.mlxManager.status.localizedDisplayText(lang))
                        envRow(t("语音转写（Whisper）", "Speech to text (Whisper)"), ok: uiState.envStatusWhisperOK, detail: t("\(uiState.discoveredWhisperModels.count) 个模型", "\(uiState.discoveredWhisperModels.count) models"))
                        envRow(t("音轨提取（FFmpeg）", "Audio extraction (FFmpeg)"), ok: uiState.envStatusFFmpegOK, detail: uiState.envStatusFFmpegOK ? t("已就绪", "Ready") : t("缺失", "Missing"))
                    }

                    if let healthResult = uiState.settingsHealthResult {
                        StatusLine(healthResult)
                    }
                }
            }

            settingsCard(title: t("文件位置", "Folders")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Text(t("识别模型", "Recognition")).font(.callout).frame(width: 90, alignment: .leading)
                        TextField(t("识别模型所在文件夹", "Recognition models folder"), text: $settings.ocrBasePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
                            .onChange(of: settings.ocrBasePath) { _, newPath in
                                uiState.refreshModels(ocrBasePath: newPath)
                                uiState.refreshEnvironmentStatus(ocrBasePath: newPath, transcribeBasePath: settings.transcribeBasePath)
                            }
                        Button(t("浏览…", "Browse…")) { chooseDirectory { settings.ocrBasePath = $0 } }
                    }

                    HStack(spacing: 12) {
                        Text(t("字幕模型", "Subtitles")).font(.callout).frame(width: 90, alignment: .leading)
                        TextField(t("字幕模型所在文件夹", "Subtitle models folder"), text: $settings.transcribeBasePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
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
        settingsCard(title: t("更新", "Updates"), info: t("新版本用同一份本机签名安装，屏幕录制、辅助功能等系统授权在升级后保留。", "Updates are signed with the same local certificate, so screen recording and accessibility permissions survive.")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(t("当前版本", "Current Version"))
                        .font(.callout)
                    Text(appUpdater.currentVersionBadge)
                        .font(.caption.monospaced().weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                    Text(appUpdater.canSelfReplaceCurrentBundle
                        ? t("可以直接升级", "Can update in place")
                        : t("这个位置不能直接升级，会打开下载页", "Can't update here; opens the download page"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(t("检查更新", "Check now")) {
                        appUpdater.checkForUpdates(settings: settings, userInitiated: true)
                    }
                    .controlSize(.small)
                    .disabled(appUpdater.state.isBusy)
                }

                Toggle(t("启动时检查新版本", "Check for updates at launch"), isOn: $settings.autoCheckAppUpdates)

                Toggle(t("有新版本时在后台下载好", "Download new versions in the background"), isOn: $settings.autoDownloadAppUpdates)
                    .disabled(!settings.autoCheckAppUpdates)

                switch appUpdater.state {
                case .idle:
                    EmptyView()
                case .checking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(t("正在检查新版本…", "Checking for updates…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .upToDate(let ver):
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(t("v\(ver) 已是最新版本", "v\(ver) is up to date"))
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
                            Button(t("下载并升级", "Download & update")) {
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
                    .padding(12)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                case .downloading(let rel, let progress):
                    VStack(alignment: .leading, spacing: 4) {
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
                        Text(t("正在准备 \(rel.tagName)…", "Preparing \(rel.tagName)…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .readyToRestart(let rel, _):
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        Text(t("\(rel.tagName) 已准备好，重启后完成升级", "\(rel.tagName) is ready; restart to finish"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                        Spacer()
                        Button(t("重启并升级", "Restart & update")) {
                            appUpdater.installAndRelaunch()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                case .failed(let msg):
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                        Spacer()
                        Link(t("下载页", "Download page"), destination: AppUpdateManager.releasesWebURL)
                            .font(.caption2)
                    }
                }
            }
        }
    }

    private var settingsBackupCard: some View {
        settingsCard(title: t("备份与迁移", "Backup & migration")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: DS.Space.xs) {
                    HelpText(t("把设置存成一个文件，换 Mac 时导入", "Save settings to a file and import them on another Mac"))
                    InfoButton(t("包括快捷键、外观、控制中心布局、识别 / 翻译 / 字幕和纠错设置。在线翻译的 API Key 存在钥匙串里，不会导出。", "Includes shortcuts, appearance, Control Center layout, recognition, translation, subtitle and correction settings. API keys stay in the Keychain and are not exported."))
                }

                Toggle(t("同时导出我的词库和场景", "Also export my lexicons and scenes"), isOn: Binding(
                    get: { uiState.backupIncludeGlossaries },
                    set: { uiState.backupIncludeGlossaries = $0 }
                ))

                HStack(spacing: 12) {
                    Button {
                        exportSettingsBackup()
                    } label: {
                        Label(t("导出设置…", "Export settings…"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        importSettingsBackup()
                    } label: {
                        Label(t("导入设置…", "Import settings…"), systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)

                    Spacer()
                }

                if let okMsg = uiState.backupStatusMessage {
                    StatusLine(okMsg, kind: .success)
                }
                if let errMsg = uiState.backupErrorMessage {
                    StatusLine(errMsg, kind: .warning)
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
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Tab 2: Appearance, Hover Effects & Control Center Popover Studio

    private var appearanceAndPopoverTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(title: t("外观", "Appearance")) {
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

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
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
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(t("主按钮预览", "Primary button preview"))
                                            .font(.caption.weight(.bold))
                                        Text(hovered ? t("鼠标在上面", "Hovering") : t("把鼠标移过来试试", "Move the pointer over it"))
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
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(t("卡片预览", "Tile preview"))
                                            .font(.caption.weight(.semibold))
                                        Text(hovered ? t("当前：\(settings.buttonHoverStyle.localizedTitle(lang))", "Active: \(settings.buttonHoverStyle.localizedTitle(lang))") : t("把鼠标移过来试试", "Move the pointer over it"))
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
                        .padding(.top, 4)
                    }
                }
            }

            settingsCard(title: t("控制中心布局", "Control Center layout"), info: t("拖动方块换位置，拉方块右下角的弧形手柄改大小。", "Drag tiles to move them; drag the corner arc to resize.")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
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
                                uiState.popoverSaveNotice = t("已套用「\(preset.localizedTitle(lang))」", "Applied \"\(preset.localizedTitle(lang))\" ✓")
                                onPopoverLayoutChanged()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                        Button(t("恢复默认", "Reset to default")) {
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
                            uiState.popoverSaveNotice = t("已恢复默认布局", "Default layout restored")
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        Text(t("常用尺寸：", "Sizes:"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button(t("窄 320×520", "Narrow 320×520")) {
                            settings.popoverCustomWidth = 320
                            settings.popoverCustomHeight = 520
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 320, height: 520, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Button(t("中 420×530", "Medium 420×530")) {
                            settings.popoverCustomWidth = 420
                            settings.popoverCustomHeight = 530
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 420, height: 530, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Button(t("宽 560×550", "Wide 560×550")) {
                            settings.popoverCustomWidth = 560
                            settings.popoverCustomHeight = 550
                            uiState.popoverStudio.syncFromSettings(widgets: settings.popoverWidgets, spans: settings.resolvedWidgetSpansMap(), width: 560, height: 550, force: true)
                            onPopoverLayoutChanged()
                        }
                        .controlSize(.mini)
                        Button(t("按内容调整", "Fit content")) {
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

            HStack(alignment: .top, spacing: 16) {
                // Left/Center: Live 100% Same-Source Popover Stage with Fit-to-Viewport Scaling
                GeometryReader { stageGeo in
                    ScrollView(.vertical, showsIndicators: true) { // ui-lint: allow centered preview stage, no text column
                        VStack(spacing: 12) {
                            Text(t("拖动方块换位置，拖出去就移除", "Drag tiles to move; drag out to remove"))
                                .font(.caption)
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
                        .padding(16)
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
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }

                // Right Column: Control Center Component Library
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("可添加的组件", "Available tiles"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.vertical) {
                        VStack(spacing: 8) {
                            ForEach(PopoverWidgetID.allCases) { widget in
                                availablePopoverTile(widget)
                            }
                        }
                        .padding(.vertical, 4)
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

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: widget.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(alreadyAdded ? Color.accentColor : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(widget.localizedTitle(lang))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(widget.localizedSubtitle(lang))
                        .font(.caption2)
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

            HStack(spacing: 8) {
                Text(alreadyAdded
                    ? t("占 \(curSpan.badgeText) 格", "Span \(curSpan.badgeText)")
                    : t("默认占 \(widget.defaultSpan.badgeText) 格", "Default span \(widget.defaultSpan.badgeText)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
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
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: t("识别方式", "Recognition")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("截屏识别用", "Screenshots use")) {
                        Picker("", selection: $settings.routingMode) {
                            ForEach(RoutingMode.allCases) { mode in
                                Text(mode.localizedDisplayName(lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    Divider()

                    settingRow(title: t("批量识别用", "Batch recognition uses")) {
                        Picker("", selection: $settings.batchEngineMode) {
                            ForEach(BatchEngineMode.allCases) { mode in
                                Text(mode.localizedDisplayName(lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    HelpText(settings.batchEngineMode.localizedHint(lang))
                }
            }

            settingsCard(title: t("计算设备", "Compute")) {
                VStack(alignment: .leading, spacing: 8) {
                    settingRow(title: t("计算方式", "Compute on")) {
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

                    StatusLine(settings.computeDeviceMode.description(lang: lang), kind: settings.computeDeviceMode == .cpuOnly ? .warning : .info)
                }
            }

            settingsCard(title: t("模型内存", "Model memory")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("闲置多久后释放内存", "Unload after idle")) {
                        Picker("", selection: $settings.mlxIdleTimeoutMinutes) {
                            Text(t("5 分钟", "5 min")).tag(5)
                            Text(t("10 分钟", "10 min")).tag(10)
                            Text(t("30 分钟", "30 min")).tag(30)
                            Text(t("不释放", "Never")).tag(0)
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }

                    Divider()

                    HStack(spacing: DS.Space.xs) {
                        Toggle(t("打开 App 时提前加载本地模型", "Load local models when the app opens"), isOn: $settings.prewarmMLXOnLaunch)
                        InfoButton(t("第一次识别或翻译不用等模型加载，代价是一直占用约 1.5 GB 内存。", "The first recognition or translation starts without waiting, at the cost of about 1.5 GB of memory."))
                    }

                    HStack {
                        Text("\(t("现在", "Now"))：\(coordinator.mlxManager.status.localizedDisplayText(lang))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if coordinator.mlxManager.status.isWarm {
                            Button(t("释放内存", "Unload now")) {
                                coordinator.unloadMLXMemory()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            settingsCard(title: t("PDF、漫画和整本书", "PDFs, manga and whole books")) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "doc.on.doc.fill").foregroundStyle(.tint)
                    HelpText(t("多页 PDF、图片文件夹和漫画在「批量 OCR」里处理", "Multi-page PDFs, image folders and manga are handled in Batch OCR"))
                    InfoButton(t("支持 PDF、图片文件夹和 .cbz 漫画。竖排日文会按从右上到左下的顺序重排，也可以直接生成保留原图的翻译版 PDF。", "PDFs, image folders and .cbz manga. Vertical Japanese is reordered right-to-left, and translated PDFs can keep the original images."))
                    Spacer(minLength: 8)
                    Button(t("打开批量 OCR", "Open Batch OCR")) { openWindow(id: "batch") }
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Tab 4: Clean Unified Translation & Manga Hub (Zero Void Layout!)

    private var translationTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            translationEngineCard
            translationPersonaAndBehaviorCard
            comicTranslationCard
            lexiconLinkCard(
                title: t("术语和指定译法", "Terms and required translations"),
                detail: t("翻译时会带上段落里出现的术语", "Terms found in a paragraph are sent with it"),
                section: .mine
            )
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
        settingsCard(title: t("翻译引擎", "Translation engine")) {
            VStack(alignment: .leading, spacing: 12) {
                settingRow(title: t("默认翻译引擎", "Translation Engine")) {
                    Picker("", selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases) { eng in
                            Text(eng.localizedDisplayName(lang)).tag(eng)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }

                Divider()

                settingRow(title: t("默认目标语言", "Default Target Language")) {
                    Picker("", selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                Divider()

                settingRow(title: t("本机翻译模型", "Local translation model")) {
                    currentModelLink(translationModelChoices.first { $0.id == settings.selectedTranslationModel }?.pickerLabel ?? settings.selectedTranslationModel)
                }

                HelpText(settings.translationEngine.localizedTierDescription(lang))

                HStack(spacing: DS.Space.xs) {
                Toggle(t("用小模型打草稿加快翻译（实验）", "Draft with a small model to translate faster (experimental)"), isOn: Binding(
                    get: { settings.translationSpeculativeDecoding },
                    set: { on in
                        settings.translationSpeculativeDecoding = on
                        Task { await coordinator.mlxManager.unloadAndSleep() }
                    }
                ))
                InfoButton(t("大号 Hy-MT 先让同一家族已安装的 1.8B 小模型写草稿，再自己核对，通常更快。需要 7B 和 1.8B 都已安装；切换后本地模型会重新加载。草稿常被推翻时反而会变慢。", "A large Hy-MT lets its installed 1.8B sibling draft and then checks it, usually faster. Needs both 7B and 1.8B; switching reloads local models. Can be slower when drafts are often rejected."))
                }

                if settings.translationEngine == .customAPI {
                    Divider().opacity(0.25)

                    Text(t("常用服务（OpenAI 兼容接口）", "Common providers (OpenAI-compatible)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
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
                        SecureField(t("只保存在钥匙串里", "Stored only in the Keychain"), text: Binding(
                            get: { uiState.byokAPIKeyDraft },
                            set: { uiState.byokAPIKeyDraft = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .frame(width: 240)

                        Button(t("保存", "Save")) {
                            let ok = KeychainStore.saveAPIKey(uiState.byokAPIKeyDraft)
                            uiState.byokKeySavedHint = ok ? t("已存入钥匙串", "Saved to Keychain") : t("保存失败", "Save Failed")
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
        settingsCard(title: t("翻译风格与自动化", "Style & automation")) {
            VStack(alignment: .leading, spacing: 12) {
                settingRow(title: t("翻译风格", "Translation style")) {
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
                        .padding(8)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }

                Divider()

                settingRow(title: t("字幕翻译方式", "Subtitle translation")) {
                    Picker("", selection: $settings.subtitleTranslateMode) {
                        ForEach(SubtitleTranslateMode.allCases) { mode in
                            Text(mode.localizedDisplayName(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 310)
                }

                Divider()

                HStack(spacing: 16) {
                    Toggle(t("截屏识别后同时显示译文", "Show translation after capture"), isOn: $settings.autoTranslateScreenshot)
                    Toggle(t("复制译文而不是原文", "Copy the translation, not the source"), isOn: $settings.copyTranslationToClipboard)
                    Toggle(t("使用翻译记忆", "Use translation memory"), isOn: $settings.translationMemoryEnabled)
                }
            }
        }
    }

    private var comicTranslationCard: some View {
        let hasDetector = installedIDs.contains("ogkalu/comic-text-and-bubble-detector")
            || LocalModelScanner.findComicDetectorONNX(ocrBasePath: settings.ocrBasePath) != nil
        let hasLaMa = installedIDs.contains("mlboydaisuke/LaMa-CoreML")
            || LocalModelScanner.findLaMaCoreMLPackage(ocrBasePath: settings.ocrBasePath) != nil

        return settingsCard(title: t("漫画翻译", "Manga translation")) {
            VStack(alignment: .leading, spacing: 12) {
                settingRow(title: t("拟声词怎么处理", "Sound effects")) {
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

                HStack(spacing: 24) {
                    Toggle(t("细长气泡里竖排中文", "Vertical Chinese in tall bubbles"), isOn: $settings.comicVerticalTypesetting)
                        .font(.caption)
                        .onChange(of: settings.comicVerticalTypesetting) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }

                    Toggle(t("压缩输出 PDF 的图片", "Compress images in output PDFs"), isOn: $settings.comicPDFCompressionEnabled)
                        .font(.caption)
                        .onChange(of: settings.comicPDFCompressionEnabled) { _, _ in
                            Task { await lanProxy.syncArchiveDirectoryIfRunning() }
                        }
                }

                Divider()

                HStack(spacing: 16) {
                    HStack(spacing: 8) {
                        Image(systemName: hasDetector ? "checkmark.circle.fill" : "cpu")
                            .foregroundStyle(hasDetector ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(t("气泡和文字检测", "Bubble & text detection")).font(.caption.weight(.semibold))
                            Text(hasDetector
                                ? t("已安装，硬件加速", "Installed, accelerated")
                                : t("约 44 MB；没装时用较粗的检测", "~44 MB; a rougher detector is used without it"))
                                .font(.caption)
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
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 8) {
                        Image(systemName: hasLaMa ? "checkmark.circle.fill" : "wand.and.stars")
                            .foregroundStyle(hasLaMa ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(t("擦除原文、补背景", "Erase source text & fill background")).font(.caption.weight(.semibold))
                            Text(hasLaMa
                                ? t("已安装，硬件加速", "Installed, accelerated")
                                : t("约 216 MB；没装时用简单的填色", "~216 MB; simple fill is used without it"))
                                .font(.caption)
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
                    .padding(8)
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

    private var translationMemoryAndTestCard: some View {
        settingsCard(title: t("翻译记忆与测试", "Translation memory & test"), info: t("翻过的句子再遇到时直接复用，不用重新翻译。", "Sentences translated before are reused instead of translated again.")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "externaldrive.badge.checkmark").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(uiState.tmStatsText).font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: DS.Space.xs) {
                            HelpText(t("清空后同样的句子会重新翻译，词库不受影响", "Clearing only means sentences get translated again"))
                            InfoButton(t("翻译记忆分两份：本机模型翻的句子一份，Apple 翻译和在线服务翻的一份。清空会把两份都删掉。", "Two stores: one for local-model translations, one for Apple and online translations. Clearing removes both."))
                        }
                    }
                    Spacer()
                    Button(t("刷新", "Refresh")) { Task { await refreshTMStats() } }.controlSize(.small)
                    Button(uiState.isClearingTM ? t("清空中…", "Clearing…") : t("清空…", "Clear…")) {
                        uiState.lexiconActions.confirm(
                            title: t("清空全部翻译记忆？", "Clear all translation memory?"),
                            message: t("两份记忆（\(uiState.tmStatsText)）都会被清空，无法撤销。词库和设置不受影响。", "Both stores (\(uiState.tmStatsText)) are cleared. This cannot be undone. The lexicon is not affected."),
                            confirmTitle: t("清空", "Clear")
                        ) {
                            Task { await clearAllTMCache() }
                        }
                    }
                    .controlSize(.small)
                    .disabled(uiState.isClearingTM)
                }

                Divider()

                HStack(spacing: 8) {
                    TextField(t("输入一句话试试", "Type a sentence to try"), text: Binding(
                        get: { uiState.translationTestInput },
                        set: { uiState.translationTestInput = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                    Button(uiState.isTestingTranslation ? t("翻译中…", "Running…") : t("用当前引擎翻译", "Translate with current engine")) {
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
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - Tab 5: Video Subtitles

    private var subtitleTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: t("语音识别", "Speech recognition")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("语音识别模型", "Speech model")) {
                        currentModelLink(whisperChoices.first { $0.id == settings.subtitleModel }?.pickerLabel ?? settings.subtitleModel)
                    }

                    Divider()

                    settingRow(title: t("音频语言", "Audio language")) {
                        Picker("", selection: $settings.subtitleLanguage) {
                            ForEach(SubtitleLanguage.allCases) { item in
                                Text(item.localizedDisplayName(lang)).tag(item)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }

                    Divider()

                    Toggle(t("拖入视频后直接开始生成字幕", "Start as soon as a video is dropped"), isOn: $settings.subtitleAutoStartOnDrop)
                }
            }

            settingsCard(title: t("字幕格式与保存位置", "Format & output folder")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text(t("生成格式", "Formats")).font(.callout)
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
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider()

                    Picker("", selection: $settings.subtitleUseCustomOutputDir) {
                        Text(t("和视频放在一起", "Next to the video")).tag(false)
                        Text(t("指定文件夹", "A folder I choose")).tag(true)
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(settings.subtitleUseCustomOutputDir
                            ? settings.subtitleCustomOutputDir
                            : t("和视频同名，放在同一个文件夹", "Same name as the video, in the same folder"))
                            .font(.caption)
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

            lexiconLinkCard(
                title: t("这次用的词", "Terms for this session"),
                detail: t("\(SubtitleTermProcessor.parseCustomHotwords(settings.subtitleCustomHotwords).count) 个词 · 场景：\(lexiconStore.activeScenePreset?.name ?? t("未选择", "none"))", "\(SubtitleTermProcessor.parseCustomHotwords(settings.subtitleCustomHotwords).count) terms · scene: \(lexiconStore.activeScenePreset?.name ?? "none")"), // ui-lint: allow counts and scene name
                section: .session
            )

            subtitleTermCorrectionCard
        }
    }

    private var proofreadModelChoices: [(id: String, label: String)] {
        var rows: [(String, String)] = [
            ("", t("和翻译用同一个（\(URL(fileURLWithPath: settings.selectedTranslationModel).lastPathComponent)）", "Same as translation (\(URL(fileURLWithPath: settings.selectedTranslationModel).lastPathComponent))")),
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
            let suffix = installed ? t(" · 已安装", " · Installed") : t(" · 未下载", " · Not downloaded")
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
        settingsCard(title: t("术语纠错与校对", "Term correction & proofreading")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: DS.Space.xs) {
                    Toggle(t("按读音和拼写自动纠错", "Correct by sound and spelling"), isOn: $settings.subtitlePhoneticCorrectionEnabled)
                    InfoButton(t("识别完以后，把读音或字形相近的错写改成领域词库里的写法。词库再大也不会变慢，也不受模型提示名额的限制。", "After recognition, words that sound or look like a lexicon term are changed to it. Large lexicons don't slow it down, and it isn't limited by the prompt quota."))
                }

                Divider()

                settingRow(title: t("用大模型校对", "Proofread with a language model")) {
                    Picker("", selection: $settings.subtitleLLMProofreadMode) {
                        ForEach(SubtitleLLMProofreadMode.allCases) { mode in
                            Text(mode.localizedTitle(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize(horizontal: true, vertical: false)
                }

                HelpText(settings.subtitleLLMProofreadMode.localizedDescription(lang))

                if settings.subtitleLLMProofreadMode != .off {
                    Divider()

                    settingRow(title: t("用哪个模型", "Model source")) {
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
                        settingRow(title: t("本机校对模型", "Local proofreading model")) {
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
                            StatusLine(t("这是只会翻译的模型，校对请改选 Qwen3 系列", "This model only translates; pick a Qwen3 model to proofread"), kind: .warning)
                        }

                        HStack {
                            Spacer()
                            Button {
                                uiState.selectedSettingsTab = .models
                                uiState.selectedModelCategory = .translation
                            } label: {
                                Label(t("去模型管理下载校对模型", "Get proofreading models"), systemImage: "cpu.fill")
                            }
                            .controlSize(.small)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(t("常用服务：", "Providers:"))
                                    .font(.caption)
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
                                    .font(.caption.monospaced())
                            }
                            HStack(spacing: 8) {
                                Text(t("模型名", "Model")).font(.caption).frame(width: 68, alignment: .leading)
                                TextField("deepseek-chat", text: $settings.customAPIModel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospaced())
                            }
                            HStack(spacing: 8) {
                                Text("API Key").font(.caption).frame(width: 68, alignment: .leading)
                                SecureField(
                                    t("点保存后只存在钥匙串里", "Saved only in the Keychain"),
                                    text: Binding(
                                        get: { uiState.byokAPIKeyDraft },
                                        set: { uiState.byokAPIKeyDraft = $0 }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                Button(t("保存", "Save")) {
                                    let trimmed = uiState.byokAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if trimmed.isEmpty {
                                        KeychainStore.deleteAPIKey()
                                        uiState.byokKeySavedHint = t("已清除", "Cleared")
                                    } else if KeychainStore.saveAPIKey(trimmed) {
                                        uiState.byokKeySavedHint = t("已存入钥匙串", "Saved to Keychain")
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
                                    Label(t("去「翻译与漫画」测试连接", "Test the connection in Translation"), systemImage: "character.bubble.fill")
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !updateChecker.availableUpgrades.isEmpty {
                settingsCard(title: t("有新版本可升级", "Upgrades available")) {
                    VStack(alignment: .leading, spacing: 8) {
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

            settingsCard(title: t("正在使用的模型", "Models in use")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text(t("精识别", "Fine OCR")).font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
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
                            Text(t("不分块，整页识别", "Whole page, no layout split")).tag("")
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
                                uiState.catalogDiscovery.isRefreshing ? t("同步中…", "Syncing…") : t("刷新模型列表", "Refresh list"),
                                systemImage: "arrow.clockwise.icloud"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(uiState.catalogDiscovery.isRefreshing)

                        Button(updateChecker.isChecking ? t("检查中…", "Checking…") : t("检查模型更新", "Check for updates")) {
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
                            Button(t("下载的模型", "Downloaded models")) {
                                openModelFolder(settings.hubModelsDirectoryURL)
                            }
                            Button(t("自己放的模型", "My own models")) {
                                openModelFolder(settings.customModelsDirectoryURL)
                            }
                            Button(t("语音模型", "Speech models")) {
                                openModelFolder(settings.whisperModelsDirectoryURL)
                            }
                            Divider()
                            Button(t("模型总文件夹", "All models")) {
                                openModelFolder(settings.modelsDirectoryURL)
                            }
                        } label: {
                            Label(t("模型文件夹", "Model folders"), systemImage: "folder")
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
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(t(
                        "全部模型（按这台 \(uiState.hardwareProfile.memoryGB) GB 内存的 Mac 排序）",
                        "All models (sorted for this \(uiState.hardwareProfile.memoryGB) GB Mac)"
                    ))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    Spacer()
                    Toggle(t("使用国内镜像下载", "Download via China mirror"), isOn: $settings.useHFMirror)
                        .font(.caption)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                // 4 Category Tabs
                HStack(spacing: 8) {
                    ForEach(ModelDownloadCategory.allCases) { category in
                        let selected = uiState.selectedModelCategory == category
                        let countBadge = categoryCountBadge(for: category)
                        Button {
                            uiState.selectedModelCategory = category
                            uiState.modelFilter.vendor = .all
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: category.systemImage)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(category.localizedTitle(lang))
                                    .font(.callout.weight(selected ? .semibold : .medium))
                                if let badge = countBadge {
                                    Text(badge)
                                        .font(.caption2.monospaced().weight(.semibold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 0)
                                        .background(selected ? Color.primary.opacity(0.18) : Color.primary.opacity(0.08), in: Capsule())
                                }
                            }
                            .foregroundStyle(selected ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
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
                .padding(.horizontal, 16)

                modelFilterBar
                    .padding(.horizontal, 16)

                // Edge-to-edge ScrollView with HIG gutter so scrollbars never touch buttons
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        if uiState.selectedModelCategory == .subtitle {
                            whisperCategoryContent
                        } else {
                            let items = filteredCatalogItems(for: uiState.selectedModelCategory)
                            if items.isEmpty {
                                Text(t("没有符合筛选的模型", "No models match the filters"))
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
                    .padding(.vertical, 4)
                }
                .macOSScrollGutter(leading: 14, trailing: 18, top: 2, bottom: 4, indicatorTrailing: 3, indicatorVertical: 4)
                .scrollIndicators(.automatic)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if uiState.selectedModelCategory != .subtitle {
                    HStack(spacing: 8) {
                        TextField(t("Hugging Face 仓库名，如 org/model", "Hugging Face repo, e.g. org/model"), text: Binding(
                            get: { uiState.customRepoInput },
                            set: { uiState.customRepoInput = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        Button(t("下载这个仓库", "Download repo")) {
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
                    .padding(.horizontal, 16)
                }

                modelDownloadProgressFooter
                    .padding(.horizontal, 16)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        t("搜索模型名、厂商或仓库名", "Search name, vendor or repo"),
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
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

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
                HStack(spacing: 8) {
                    Text(item.localizedName(lang))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isBlocked ? .secondary : .primary)

                    if !item.parameterLabel.isEmpty {
                        Text(item.parameterLabel)
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(.secondary)
                    }

                    Text(item.sizeDescription)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .foregroundStyle(.secondary)

                    switch compat {
                    case .recommended:
                        Text(t("本机推荐", "Recommended"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(.tint)
                    case .compatible:
                        Text("\(t("需", "Min")) \(item.minimumMemoryGB)GB+")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(.secondary)
                    case .insufficientMemory(let reqGB, let curGB):
                        Text(t("需要 \(reqGB) GB 内存（这台 \(curGB) GB）", "Needs \(reqGB) GB memory (this Mac \(curGB) GB)"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.orange)
                    }

                    if item.isLiveDiscovered {
                        Text(t("在线同步", "Live HF"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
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
                HStack(spacing: 8) {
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
                        .padding(.horizontal, 8)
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
                        .padding(.horizontal, 8)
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
                        .help(t("在 Finder 中显示", "Show in Finder"))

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
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            } else {
                Button(t("下载", "Download")) {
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
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(isBlocked ? 0.02 : 0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                envPill(label: "whisper-cli", ok: uiState.envStatusWhisperOK)
                envPill(label: "ffmpeg", ok: uiState.envStatusFFmpegOK)
                envPill(
                    label: t("加速编码器", "Accelerated encoder"),
                    ok: uiState.discoveredWhisperModels.contains(where: \.hasCoreML)
                )
                Spacer()
                Button(t("打开字幕模型目录", "Open Subtitle Models")) {
                    openModelFolder(settings.whisperModelsDirectoryURL)
                }
                .controlSize(.small)
            }

            if sortedWhisper.isEmpty {
                Text(t("没有符合筛选的语音模型", "No speech models match the filter"))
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
                            HStack(spacing: 8) {
                                Text(item.localizedName(lang))
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(isBlocked ? .secondary : .primary)

                                Text(item.sizeDescription)
                                    .font(.caption2.monospacedDigit())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                                    .foregroundStyle(.secondary)

                                if compat == .recommended {
                                    Text(t("本机推荐", "Recommended"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.tint)
                                } else if case .insufficientMemory(let req, let cur) = compat {
                                    Text(t("需要 \(req) GB 内存（这台 \(cur) GB）", "Needs \(req) GB (this Mac \(cur) GB)"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(Color.orange)
                                }

                                if hasANE {
                                    Text(t("已加速", "Accelerated"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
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
                            HStack(spacing: 8) {
                                if isActive {
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.circle.fill")
                                        Text(t("当前激活", "Active"))
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 8)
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
                                    .help(t("在 Finder 中显示", "Show in Finder"))

                                    Button(role: .destructive) {
                                        confirmAndUninstallWhisperModel(discovered, displayName: item.localizedName(lang), isActive: isActive)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                    .controlSize(.small)
                                    .help(t("删除这个语音模型（共用的编码器会保留）", "Delete this speech model (the shared encoder is kept)"))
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
                    .padding(.vertical, 12)
                    .background(Color.primary.opacity(isBlocked ? 0.02 : 0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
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
        alert.messageText = t("删除模型「\(displayName)」？", "Delete model \"\(displayName)\"?")
        let activeNote = isActive
            ? t("\n\n这个模型正在使用，删除后会改用其他已安装的模型。", "\n\n⚠️ This model is currently active. Another installed model will be selected automatically.")
            : ""
        let hfNote = target.isHFCache
            ? t("\n\n只被这个模型用到的文件会一起删掉。", "\n\nUnshared HuggingFace weight blobs will also be safely garbage-collected.")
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
        alert.messageText = t("删除语音模型「\(displayName)」？", "Delete speech model \"\(displayName)\"?")
        let activeNote = isActive
            ? t("\n\n字幕正在用这个模型，删除后会改用其他已安装的模型。", "\n\n⚠️ Currently active for subtitles. Another installed model will be selected.")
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
            let aneNote = result.removedEncoder ? t("（包括不再共用的编码器）", " (incl. the unused encoder)") : ""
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
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: t("局域网服务", "LAN service"), info: t("开启后，同一 Wi-Fi 下的手机、平板和电脑可以用浏览器上传文件：批量 OCR、翻译 PDF、生成字幕、翻译文本。", "When on, phones, tablets and computers on the same Wi-Fi can upload files from a browser for OCR, PDF translation, subtitles and text translation.")) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(t("开启局域网服务", "Turn on LAN service"), isOn: $settings.lanWebEnabled)
                        .onChange(of: settings.lanWebEnabled) { _, enabled in
                            Task {
                                if enabled { await lanProxy.start(port: settings.lanWebPort) }
                                else { lanProxy.stop() }
                            }
                        }

                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            if lanProxy.isRunning, let url = lanProxy.listenURL {
                                HStack {
                                    Text(t("地址", "Address")).font(.caption).foregroundStyle(.secondary)
                                    Text(url).font(.body.monospaced().weight(.medium)).textSelection(.enabled)
                                }
                                HStack(spacing: 8) {
                                    Button(t("复制地址", "Copy address")) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(url, forType: .string)
                                    }
                                    Button(t("在浏览器打开", "Open in Browser")) {
                                        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                                    }
                                }
                            } else if let err = lanProxy.lastError {
                                StatusLine("\(t("没能开启", "Couldn't start"))：\(err)", kind: .error)
                            } else {
                                HelpText(t("没开启。开启后在手机、iPad 或其他电脑的浏览器里打开地址", "Off. When on, open the address in a browser on another device"))
                            }

                            HStack(spacing: DS.Space.s) {
                                Toggle(t("需要访问码", "Require access code"), isOn: Binding(
                                    get: { settings.lanRequireAccessCode },
                                    set: { settings.lanRequireAccessCode = $0; restartLANIfRunning() }
                                ))
                                InfoButton(t("开启后，别的设备第一次打开网页要输入这 6 位数字，之后浏览器会记住 30 天。扫二维码或用「复制地址」打开时会自动带上。换一个访问码后，已经记住的设备要重新输入。", "Other devices enter these six digits the first time; the browser remembers them for 30 days. The QR code and copied address include it. A new code signs out devices that remembered the old one."))
                                if settings.lanRequireAccessCode {
                                    Text(settings.lanAccessCode)
                                        .font(.body.monospacedDigit().weight(.semibold))
                                        .textSelection(.enabled)
                                    Button(t("换一个", "New code")) {
                                        settings.lanAccessCode = LANAccessGate.newCode()
                                        restartLANIfRunning()
                                    }
                                    .controlSize(.small)
                                }
                            }
                            Toggle(t("显示二维码", "Show QR code"), isOn: $settings.lanShowQRCode)
                        }

                        Spacer()

                        if lanProxy.isRunning, let url = lanProxy.listenURL, settings.lanShowQRCode,
                           let qrImage = Self.makeQRImage(from: lanProxy.shareURL ?? url) {
                            Image(nsImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 118, height: 118)
                                .padding(8)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }

            settingsCard(title: t("上传结果保存位置", "Where uploads are saved")) {
                HStack(spacing: 12) {
                    Text(settings.lanWebOutputDir)
                        .font(.callout.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(t("打开", "Open")) {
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

    private func restartLANIfRunning() {
        guard lanProxy.isRunning else { return }
        Task { await lanProxy.start(port: settings.lanWebPort) }
    }

    private func settingRow<Control: View>(title: String, help: String? = nil, info: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        SettingsRow(title, help: help, info: info, control: control)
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
        let glossary = lexiconStore.translationGlossaryPayload()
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
            uiState.tmStatsText = t("共 \(totalCount) 句 · \(totalKB) KB（MLX \(pyCount) 句，Apple/在线 \(swiftStats.entryCount) 句）", "\(totalCount) sentences · \(totalKB) KB (MLX \(pyCount), Apple/online \(swiftStats.entryCount))")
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

    /// Shows the model in use; models are chosen in one place, the model manager.
    private func currentModelLink(_ label: String) -> some View {
        HStack(spacing: 8) {
            Text(label.isEmpty ? t("未选择", "None") : label)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(label)
            Button(t("在模型管理中更换…", "Change in Models…")) { uiState.selectedSettingsTab = .models }
                .controlSize(.small)
        }
    }

    /// Points to a page of the 领域词库 tab (where a feature moved to).
    private func lexiconLinkCard(title: String, detail: String, section: LexiconSection) -> some View {
        settingsCard(title: title) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "books.vertical.fill").foregroundStyle(.tint)
                HelpText(detail)
                Spacer(minLength: 8)
                Button(t("在领域词库里打开", "Open in Lexicon")) {
                    uiState.lexiconBrowser.section = section
                    uiState.selectedSettingsTab = .lexicon
                }
                .controlSize(.small)
            }
        }
    }

    private func settingsCard<Content: View>(title: String, info: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        SettingsCard(title, info: info, content: content)
            .searchHighlight(uiState.settingsHighlight == title)
            .id(title)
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
                lexiconStore: lexiconStore,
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
            let result = try settings.importBackupData(data, glossaryStore: glossaryStore, lexiconStore: lexiconStore)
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
            _ = try termPackManager.importFromFile(url: url)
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
