import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    /// Keyboard focus of the ⌘F field (focus is not view state the project rule forbids; it has no @Observable equivalent).
    @FocusState private var searchFocused: Bool
    @Namespace private var sidebarSelectionNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    let modelInstaller: ModelInstaller
    let setupManager: EnvironmentSetupManager
    let updateChecker: ModelUpdateChecker
    let appUpdater: AppUpdateManager
    let configUndoManager: AppConfigurationUndoManager
    let localMCPServer: PicktypeLocalMCPServer
    let uiState: UIInteractionState
    let openOnboarding: () -> Void
    let onStartColorPicker: () -> Void
    let onStartScrollCapture: () -> Void
    let onPopoverLayoutChanged: () -> Void
    let onAppearanceChanged: () -> Void
    let onUndoConfig: () -> Void
    let onRedoConfig: () -> Void
    let onAdvancedConfigChanged: () -> Void
    let onSyncMCPServer: () -> Void
    let onApplyFixPatch: (PicktypeFixPatchPreview) -> Void
    let onSettingsImported: () -> Void

    private let translationService = TranslationService()
    private let tmStore = TranslationMemoryStore.shared

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    /// Name of the model a role uses now, for the read-only rows on other pages.
    private func currentModelLabel(_ role: ModelRole) -> String {
        let id = settings.selectedModelID(for: role)
        guard !id.isEmpty else { return role.localizedOffTitle(lang) }
        if let entry = ModelCatalog.entry(id: id) { return entry.localizedName(lang) }
        if let model = uiState.installedModels.model(id: id) { return model.displayName }
        return URL(fileURLWithPath: id).lastPathComponent
    }

    /// Installed text-region models other than the one in use, for the second-model picker.
    private var secondRegionChoices: [DiscoveredModel] {
        let first = settings.selectedTextRegionsModel.lowercased()
        return uiState.installedModels.models(for: .textRegions).filter { $0.id.lowercased() != first }
    }

    private var installedLowerIDs: Set<String> {
        Set(uiState.installedModels.all.map { $0.id.lowercased() })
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
        .environment(\.highlightedCard, uiState.settingsHighlight)
        .destructiveActionHost(uiState.lexiconActions, lang: lang)
        .sheet(isPresented: Binding(
            get: { uiState.showingResetChoiceSheet },
            set: { uiState.showingResetChoiceSheet = $0 }
        )) {
            let tab = uiState.selectedSettingsTab
            let scoped = resetScope(for: tab)
            SettingsResetChoiceSheet(
                currentScopeTitle: tab.localizedTitle(lang),
                currentScopeDetail: scoped != nil ? t("仅将「\(tab.localizedTitle(lang))」页内的参数恢复为默认值。", "Resets only the settings inside “\(tab.localizedTitle(lang))”.") : nil,
                showCurrentScopeOption: scoped != nil,
                lang: lang,
                onResetCurrentScope: {
                    uiState.showingResetChoiceSheet = false
                    guard let scoped else { return }
                    let tabTitleZh = tab.localizedTitle(.zhHans)
                    let tabTitleEn = tab.localizedTitle(.en)
                    if configUndoManager.resetScope(
                        scoped,
                        titleZh: "恢复「\(tabTitleZh)」默认",
                        titleEn: "Reset “\(tabTitleEn)” defaults"
                    ) {
                        uiState.draftPopoverWidgets = settings.popoverWidgets
                        uiState.lexiconActions.offerActionUndo(
                            message: L10n.t("已恢复「\(tabTitleZh)」默认", "Reset “\(tabTitleEn)” defaults", lang)
                        ) {
                            configUndoManager.undo() != nil
                        }
                    }
                },
                onResetAll: {
                    uiState.showingResetChoiceSheet = false
                    if configUndoManager.resetScope(.allSettings, titleZh: "恢复全部默认设置", titleEn: "Reset all settings") {
                        uiState.draftPopoverWidgets = settings.popoverWidgets
                        onSettingsImported()
                        uiState.lexiconActions.offerActionUndo(message: t("已恢复全部默认设置", "Reset all settings to defaults")) {
                            configUndoManager.undo() != nil
                        }
                    }
                },
                onCancel: {
                    uiState.showingResetChoiceSheet = false
                }
            )
            .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PicktypeAppIconView(size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Picktype")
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
                Text(lanProxy.isRunning ? "\(t("局域网", "LAN"))：\(t("已开启", "On")) (:\(String(settings.lanWebPort)))" : "\(t("局域网", "LAN"))：\(t("未开启", "Off"))")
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
            .macOSScrollGutter(leading: 0, trailing: 8) // ui-lint: allow the sidebar already insets its rows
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
            withAnimation(DS.Motion.resolve(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                uiState.selectedSettingsTab = tab
            }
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
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor)
                        .matchedGeometryEffect(
                            id: "settings-sidebar-pill",
                            in: sidebarSelectionNS,
                            isSource: !reduceMotion
                        )
                } else if hovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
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
        case .modelLibrary where updateChecker.hasUnreadUpgrades:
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
            HStack(alignment: .center, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(uiState.selectedSettingsTab.localizedTitle(lang))
                        .font(.title2.weight(.semibold))
                    Text(uiState.selectedSettingsTab.localizedSubtitle(lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: DS.Space.s)
                HStack(spacing: DS.Space.xs) {
                    Button(action: onUndoConfig) {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .controlSize(.small)
                    .disabled(!configUndoManager.canUndo)
                    .help(configUndoManager.nextUndoTitle(lang).map { t("撤回：\($0) (⌘Z)", "Undo: \($0) (⌘Z)") } ?? t("暂无可撤回操作 (⌘Z)", "Nothing to undo (⌘Z)"))

                    Button(action: onRedoConfig) {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .controlSize(.small)
                    .disabled(!configUndoManager.canRedo)
                    .help(configUndoManager.nextRedoTitle(lang).map { t("重做：\($0) (⇧⌘Z)", "Redo: \($0) (⇧⌘Z)") } ?? t("暂无可重做操作 (⇧⌘Z)", "Nothing to redo (⇧⌘Z)"))

                    Button {
                        uiState.showingResetChoiceSheet = true
                    } label: {
                        Label(t("恢复默认…", "Reset…"), systemImage: "arrow.counterclockwise")
                    }
                    .controlSize(.small)
                    .help(t("恢复当前页或全部默认设置（可 ⌘Z 撤回）", "Reset current tab or all settings (undoable with ⌘Z)"))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            ScrollViewReader { proxy in
            Group {
            switch uiState.selectedSettingsTab {
            case .general:
                ScrollView(.vertical) {
                    generalTab
                        .padding(.bottom, 24)
                }
                .pageScrollGutter(bottom: 28)
                .scrollIndicators(.automatic)
            case .appearance:
                ScrollView(.vertical) {
                    appearanceAndPopoverTab
                        .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .ocr:
                ScrollView(.vertical) {
                    ocrTab
                        .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .translation:
                ScrollView(.vertical) {
                    translationTab
                        .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .subtitle:
                ScrollView(.vertical) {
                    subtitleTab
                        .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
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
                        pipelineUI: uiState.lexiconPipelineUI,
                        onLexiconChanged: { Task { await lanProxy.syncArchiveDirectoryIfRunning() } }
                    )
                    .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .models:
                ScrollView(.vertical) {
                    ModelSelectionSettingsPage(
                        settings: settings,
                        uiState: uiState,
                        noticeCenter: ModelNoticeCenter.shared,
                        onSelectionChanged: { coordinator.notifyModelSelectionChanged() }
                    )
                    .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .modelLibrary:
                ScrollView(.vertical) {
                    ModelLibrarySettingsPage(
                        settings: settings,
                        uiState: uiState,
                        installer: modelInstaller,
                        updateChecker: updateChecker,
                        setupManager: setupManager,
                        noticeCenter: ModelNoticeCenter.shared,
                        onSelectionChanged: { coordinator.notifyModelSelectionChanged() }
                    )
                    .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .lan:
                ScrollView(.vertical) {
                    lanTab
                        .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .advanced:
                ScrollView(.vertical) {
                    AdvancedSettingsPage(
                        settings: settings,
                        mlxManager: coordinator.mlxManager,
                        configUndoManager: configUndoManager,
                        uiState: uiState,
                        onAdvancedConfigChanged: onAdvancedConfigChanged
                    )
                    .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
                .scrollIndicators(.automatic)
            case .diagnostics:
                ScrollView(.vertical) {
                    DiagnosticsSettingsPage(
                        settings: settings,
                        appUpdater: appUpdater,
                        localMCPServer: localMCPServer,
                        configUndoManager: configUndoManager,
                        uiState: uiState,
                        onSyncMCPServer: onSyncMCPServer,
                        onApplyFixPatch: onApplyFixPatch
                    )
                    .padding(.bottom, 8)
                }
                .pageScrollGutter(bottom: 20)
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
                                uiState.hotKeyRecorder.choosePreset(preset, settings: settings, hotKeyManager: hotKeyManager, lang: lang) {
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

                    settingRow(title: t("会议录制", "Meeting recording"), help: t("按一次开始，再按一次停止并保存", "Press to start, again to stop and save")) {
                        HotKeyRecorderButton(
                            action: .meetingRecording,
                            binding: $settings.meetingRecordingHotKey,
                            lang: lang,
                            recorderState: uiState.meetingHotKeyRecorder,
                            hotKeyManager: hotKeyManager
                        )
                    }

                    HStack(spacing: DS.Space.xs) {
                        Toggle(t("录会议时在状态栏显示红点", "Show a red dot on the menu bar icon while recording a meeting"), isOn: $settings.showRecordingDot)
                        InfoButton(t("关掉后不影响录制。是否正在录，可以右键点状态栏图标查看。", "Recording works the same with it off. Right-click the menu bar icon to see whether a recording is running."))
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

            settingsCard(
                title: t("这台 Mac", "This Mac"),
                subtitle: t("识别和翻译按这台 Mac 自动调整；各部分是否就绪", "Recognition and translation adapt to this Mac; what is ready"),
                info: t("App 按芯片和内存自动调整识别和翻译的并发数、缓存大小。", "The app tunes concurrency and cache size to this chip and memory."),
                accessory: {
                    Button(t("重新检查", "Check again")) { recheckEnvironment() }
                        .controlSize(.small)
                }
            ) {
                ReadoutPanel {
                    ReadoutRow(t("芯片与内存", "Chip & memory")) {
                        HStack(spacing: DS.Space.xs) {
                            Text(uiState.hardwareProfile.summaryBadge(lang: lang)).monospacedDigit()
                            InfoButton(uiState.hardwareProfile.optimizationDetail(lang: lang))
                        }
                    }
                    ReadoutRow(t("计算方式", "Compute"), value: settings.computeDeviceMode == .cpuOnly ? t("只用 CPU", "CPU only") : t("硬件加速", "Hardware accelerated"),
                               color: settings.computeDeviceMode == .cpuOnly ? .orange : nil)
                    Divider()
                    ReadoutRow(t("系统文字识别（含竖排日文）", "System text recognition (incl. vertical Japanese)"), status: t("系统内置", "Built-in"), ok: uiState.envStatusVisionOK)
                    ReadoutRow(t("本地识别与翻译模型", "Local recognition & translation models"), status: coordinator.mlxManager.status.localizedDisplayText(lang), ok: uiState.envStatusPythonOK)
                    ReadoutRow(t("语音转写（Whisper）", "Speech to text (Whisper)"), status: t("\(uiState.installedModels.models(for: .transcribe).count) 个模型", "\(uiState.installedModels.models(for: .transcribe).count) models"), ok: uiState.envStatusWhisperOK)
                    ReadoutRow(t("音轨提取（FFmpeg）", "Audio extraction (FFmpeg)"), status: uiState.envStatusFFmpegOK ? t("已就绪", "Ready") : t("缺失", "Missing"), ok: uiState.envStatusFFmpegOK)
                }

                if let healthResult = uiState.settingsHealthResult {
                    StatusLine(healthResult)
                }
            }

            settingsCard(title: t("文件位置", "Folders"), subtitle: t("模型和运行环境放在哪里", "Where models and the runtime live")) {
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
                                uiState.refreshSpeechModels(transcribeBasePath: newPath)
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
        settingsCard(
            title: t("更新", "Updates"),
            info: t("新版本用同一份本机签名安装，屏幕录制、辅助功能等系统授权在升级后保留。", "Updates are signed with the same local certificate, so screen recording and accessibility permissions survive."),
            accessory: {
                Button(t("检查更新", "Check now")) {
                    appUpdater.checkForUpdates(settings: settings, userInitiated: true)
                }
                .controlSize(.small)
                .disabled(appUpdater.state.isBusy)
            }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                ReadoutPanel {
                    ReadoutRow(t("当前版本", "Current version"), value: appUpdater.currentVersionBadge, monospaced: true)
                    ReadoutRow(t("升级方式", "How it updates"), value: appUpdater.canSelfReplaceCurrentBundle
                        ? t("可以直接升级", "In place")
                        : t("这个位置不能直接升级，会打开下载页", "Opens the download page"))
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
                            appUpdater.installAndRelaunch(settings: settings)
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
        settingsCard(
            title: t("备份与迁移", "Backup & migration"),
            subtitle: t("把设置存成一个文件，换 Mac 时导入", "Save settings to a file and import them on another Mac"),
            info: t("包括快捷键、外观、控制中心布局、识别 / 翻译 / 字幕和纠错设置。在线翻译的 API Key 存在钥匙串里，不会导出。", "Includes shortcuts, appearance, Control Center layout, recognition, translation, subtitle and correction settings. API keys stay in the Keychain and are not exported.")
        ) {
            VStack(alignment: .leading, spacing: 12) {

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

    private func recheckEnvironment() {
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

    // MARK: - Tab 2: Appearance, Hover Effects & Control Center Popover Studio

    private var appearanceAndPopoverTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(title: t("外观", "Appearance")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("外观模式", "Appearance Mode")) {
                        OptionButtons(
                            t("外观模式", "Appearance Mode"),
                            options: AppAppearanceMode.allCases.map { .init($0, $0.localizedTitle(lang), systemImage: $0.systemImage) },
                            selection: Binding(
                                get: { settings.appAppearanceMode },
                                set: { newMode in
                                    settings.appAppearanceMode = newMode
                                    onAppearanceChanged()
                                }
                            )
                        )
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        settingRow(title: t("按钮悬停动效", "Button Hover Style")) {
                            OptionButtons(
                                t("按钮悬停动效", "Button Hover Style"),
                                options: ButtonHoverStyle.allCases.map { .init($0, $0.localizedTitle(lang)) },
                                selection: Binding(
                                    get: { settings.buttonHoverStyle },
                                    set: { newStyle in
                                        settings.buttonHoverStyle = newStyle
                                        onAppearanceChanged()
                                    }
                                )
                            )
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
                .cardSurface()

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
                .cardSurface()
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
            settingsCard(title: t("识别方式", "Recognition"), subtitle: t("截屏和批量识别各用哪种方式", "What screenshots and batch recognition use")) {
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

                    Divider()

                    HStack(spacing: DS.Space.xs) {
                        Toggle(t("截屏时冻结屏幕画面", "Freeze screen while capturing"), isOn: $settings.freezeScreenOnCapture)
                        InfoButton(t("按快捷键或点弹窗截屏的瞬间定格画面，方便截取下拉菜单和悬停提示；需要屏幕录制权限，未授权时自动改用系统截屏。", "Freezes the screen the instant capture starts so dropdown menus and tooltips stay visible. Uses system capture automatically if Screen Recording is not granted."))
                    }
                }
            }

            settingsCard(title: t("计算设备", "Compute"), subtitle: t("本地模型在哪里运行", "Where local models run")) {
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

            settingsCard(
                title: t("模型内存", "Model memory"),
                subtitle: t("本地模型闲置时什么时候释放内存", "When idle local models free their memory"),
                accessory: {
                    if coordinator.mlxManager.status.isWarm {
                        Button(t("释放内存", "Unload now")) {
                            coordinator.unloadMLXMemory()
                        }
                        .controlSize(.small)
                    }
                }
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    ReadoutPanel {
                        ReadoutRow(t("现在", "Now"), value: coordinator.mlxManager.status.localizedDisplayText(lang))
                    }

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
        settingsCard(title: t("翻译引擎", "Translation engine"), subtitle: t("默认用哪个服务翻译、译成什么语言", "Which service translates, and into what")) {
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
                    currentModelLink(currentModelLabel(.translateLocal), capability: .translate)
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
        settingsCard(title: t("翻译风格与自动化", "Style & automation"), subtitle: t("译文的口吻，以及截屏后自动做什么", "The tone of translations and what happens after a capture")) {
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
                    OptionButtons(
                        t("字幕翻译方式", "Subtitle translation"),
                        options: SubtitleTranslateMode.allCases.map { .init($0, $0.localizedDisplayName(lang)) },
                        selection: $settings.subtitleTranslateMode
                    )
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
        settingsCard(title: t("漫画翻译", "Manga translation"), subtitle: t("拟声词和气泡怎么处理", "How sound effects and bubbles are handled")) {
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

                settingRow(title: t("找文字区域", "Find text regions")) {
                    currentModelLink(currentModelLabel(.textRegions), capability: .recognizeText)
                }
                settingRow(title: t("第二个找文字区域模型", "Second text-region model")) {
                    Picker("", selection: $settings.secondTextRegionsModel) {
                        Text(t("不使用", "Off")).tag("")
                        ForEach(secondRegionChoices, id: \.id) { model in
                            Text(ModelCatalog.entry(id: model.id)?.localizedName(lang) ?? model.displayName).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(secondRegionChoices.isEmpty)
                }
                HelpText(t("再用一个已装的区域模型补上第一个漏掉的框，比如拟声字；会慢一些", "Adds the boxes another installed region model finds and the first misses, such as sound effects; slower"))
                settingRow(title: t("读小块文字", "Read small text")) {
                    currentModelLink(currentModelLabel(.cropText), capability: .recognizeText)
                }
                settingRow(title: t("擦字补画", "Erase text")) {
                    currentModelLink(currentModelLabel(.inpaint), capability: .imageRepair)
                }
                HelpText(t("这三项不用也能翻译，只是排版、拟声字和去字会粗一些", "All three are optional; without them layout, sound effects and text removal are rougher"))
            }
        }
    }

    private var translationMemoryAndTestCard: some View {
        settingsCard(
            title: t("翻译记忆与测试", "Translation memory & test"),
            info: t("翻过的句子再遇到时直接复用，不用重新翻译。翻译记忆分两份：本机模型翻的句子一份，Apple 翻译和在线服务翻的一份。清空会把两份都删掉。", "Sentences translated before are reused instead of translated again. Two stores: one for local-model translations, one for Apple and online translations. Clearing removes both."),
            accessory: {
                HStack(spacing: DS.Space.s) {
                    Button(t("刷新", "Refresh")) { Task { await refreshTMStats() } }
                    Button(uiState.isClearingTM ? t("清空中…", "Clearing…") : t("清空…", "Clear…")) {
                        uiState.lexiconActions.confirm(
                            title: t("清空全部翻译记忆？", "Clear all translation memory?"),
                            message: t("两份记忆（\(uiState.tmStatsText)）都会被清空，无法撤销。词库和设置不受影响。", "Both stores (\(uiState.tmStatsText)) are cleared. This cannot be undone. The lexicon is not affected."),
                            confirmTitle: t("清空", "Clear")
                        ) {
                            Task { await clearAllTMCache() }
                        }
                    }
                    .disabled(uiState.isClearingTM)
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ReadoutPanel {
                    ReadoutRow(t("已记住", "Stored"), value: uiState.tmStatsText)
                }
                HelpText(t("清空后同样的句子会重新翻译，词库不受影响", "Clearing only means sentences get translated again"))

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
                    .insetPanel()
                }
            }
        }
    }

    // MARK: - Tab 5: Video Subtitles

    private var subtitleTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: t("语音识别", "Speech recognition"), subtitle: t("字幕和会议转写用的模型和语言", "Model and language for subtitles and meetings")) {
                VStack(alignment: .leading, spacing: 12) {
                    settingRow(title: t("语音识别模型", "Speech model")) {
                        currentModelLink(currentModelLabel(.transcribe), capability: .speechToText)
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

                    settingRow(title: t("保存到", "Save to")) {
                        OptionButtons(
                            t("保存到", "Save to"),
                            options: [.init(false, t("和视频放在一起", "Next to the video")), .init(true, t("指定文件夹", "A folder I choose"))],
                            selection: $settings.subtitleUseCustomOutputDir
                        )
                    }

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
        for model in uiState.installedModels.models(for: .translateLocal) where model.location != .previousVersion && !seen.contains(model.id.lowercased()) {
            rows.append((model.id, "\(model.displayName) · \(t("已安装", "Installed"))"))
            seen.insert(model.id.lowercased())
        }
        if !settings.selectedProofreadModel.isEmpty && !seen.contains(settings.selectedProofreadModel.lowercased()) {
            rows.append((settings.selectedProofreadModel, settings.selectedProofreadModel))
        }
        return rows
    }

    private var subtitleTermCorrectionCard: some View {
        settingsCard(title: t("术语纠错与校对", "Term correction & proofreading"), subtitle: t("识别完以后怎么修正错字", "How mistakes are fixed after recognition")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: DS.Space.xs) {
                    Toggle(t("按读音和拼写自动纠错", "Correct by sound and spelling"), isOn: $settings.subtitlePhoneticCorrectionEnabled)
                    InfoButton(t("识别完以后，把读音或字形相近的错写改成领域词库里的写法。词库再大也不会变慢，也不受模型提示名额的限制。", "After recognition, words that sound or look like a lexicon term are changed to it. Large lexicons don't slow it down, and it isn't limited by the prompt quota."))
                }

                Divider()

                settingRow(title: t("用大模型校对", "Proofread with a language model")) {
                    OptionButtons(
                        t("用大模型校对", "Proofread with a language model"),
                        options: SubtitleLLMProofreadMode.allCases.map { .init($0, $0.localizedTitle(lang)) },
                        selection: $settings.subtitleLLMProofreadMode
                    )
                }

                HelpText(settings.subtitleLLMProofreadMode.localizedDescription(lang))

                if settings.subtitleLLMProofreadMode != .off {
                    Divider()

                    settingRow(title: t("用哪个模型", "Model source")) {
                        OptionButtons(
                            t("用哪个模型", "Model source"),
                            options: SubtitleProofreadProvider.allCases.map { .init($0, $0.localizedTitle(lang)) },
                            selection: $settings.subtitleProofreadProvider
                        )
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
                                uiState.openModelLibrary(role: .translateLocal)
                            } label: {
                                Label(t("去模型下载选校对模型", "Browse proofreading models"), systemImage: "arrow.down.circle.fill")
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
                        .insetPanel()
                    }
                }
            }
        }
    }

    private func openModelFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    // MARK: - Tab 7: LAN Web Service

    private var lanTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(
                title: t("局域网服务", "LAN service"),
                subtitle: t("同一 Wi-Fi 下的设备用浏览器上传文件", "Devices on the same Wi-Fi upload files from a browser"),
                info: t("开启后，同一 Wi-Fi 下的手机、平板和电脑可以用浏览器上传文件：批量 OCR、翻译 PDF、生成字幕、翻译文本。", "When on, phones, tablets and computers on the same Wi-Fi can upload files from a browser for OCR, PDF translation, subtitles and text translation."),
                accessory: {
                    Toggle(t("开启局域网服务", "Turn on LAN service"), isOn: $settings.lanWebEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: settings.lanWebEnabled) { _, enabled in
                            Task {
                                if enabled { await lanProxy.start(port: settings.lanWebPort) }
                                else { lanProxy.stop() }
                            }
                        }
                }
            ) {
                HStack(alignment: .top, spacing: DS.Space.l) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        if lanProxy.isRunning, let url = lanProxy.listenURL {
                            ReadoutPanel {
                                ReadoutRow(t("地址", "Address"), value: url, monospaced: true, selectable: true)
                                if settings.lanRequireAccessCode {
                                    ReadoutRow(t("访问码", "Access code"), value: settings.lanAccessCode, monospaced: true, selectable: true)
                                }
                            }
                            HStack(spacing: DS.Space.s) {
                                Button(t("复制地址", "Copy address")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url, forType: .string)
                                }
                                Button(t("在浏览器打开", "Open in Browser")) {
                                    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                                }
                            }
                            .controlSize(.small)
                        } else if let err = lanProxy.lastError {
                            StatusLine("\(t("没能开启", "Couldn't start"))：\(err)", kind: .error)
                        } else {
                            HelpText(t("没开启。开启后在手机、iPad 或其他电脑的浏览器里打开地址", "Off. When on, open the address in a browser on another device"))
                        }

                        GroupDivider()

                        HStack(spacing: DS.Space.s) {
                            Toggle(t("需要访问码", "Require access code"), isOn: Binding(
                                get: { settings.lanRequireAccessCode },
                                set: { settings.lanRequireAccessCode = $0; restartLANIfRunning() }
                            ))
                            InfoButton(t("开启后，别的设备第一次打开网页要输入这 6 位数字，之后浏览器会记住 30 天。扫二维码或用「复制地址」打开时会自动带上。换一个访问码后，已经记住的设备要重新输入。", "Other devices enter these six digits the first time; the browser remembers them for 30 days. The QR code and copied address include it. A new code signs out devices that remembered the old one."))
                            Spacer(minLength: DS.Space.s)
                            if settings.lanRequireAccessCode {
                                Button(t("换一个访问码", "New code")) {
                                    settings.lanAccessCode = LANAccessGate.newCode()
                                    restartLANIfRunning()
                                }
                                .controlSize(.small)
                            }
                        }
                        Toggle(t("显示二维码", "Show QR code"), isOn: $settings.lanShowQRCode)
                    }

                    if lanProxy.isRunning, let url = lanProxy.listenURL, settings.lanShowQRCode,
                       let qrImage = Self.makeQRImage(from: lanProxy.shareURL ?? url) {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 118, height: 118)
                            .padding(DS.Space.s)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                            .accessibilityLabel(Text(t("地址二维码", "QR code of the address")))
                    }
                }
            }

            settingsCard(
                title: t("上传结果保存位置", "Where uploads are saved"),
                accessory: {
                    HStack(spacing: DS.Space.s) {
                        Button(t("打开", "Open")) {
                            let url = URL(fileURLWithPath: settings.lanWebOutputDir, isDirectory: true)
                            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(url)
                        }
                        Button(t("更改…", "Change…")) { chooseLANArchiveDir() }
                    }
                    .controlSize(.small)
                }
            ) {
                ReadoutPanel {
                    ReadoutRow(t("文件夹", "Folder"), value: settings.lanWebOutputDir, monospaced: true, selectable: true)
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
    private func currentModelLink(_ label: String, capability: ModelCapability) -> some View {
        HStack(spacing: 8) {
            Text(label.isEmpty ? t("未选择", "None") : label)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(label)
            Button(t("在模型选择中更换…", "Change in Models…")) {
                uiState.selectModelCapability(capability)
                uiState.selectedSettingsTab = .models
            }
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

    private func settingsCard<Content: View>(title: String, subtitle: String? = nil, info: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        SettingsCard(title, subtitle: subtitle, info: info, content: content)
            .searchTarget(title)
    }

    private func settingsCard<Content: View, Accessory: View>(
        title: String, subtitle: String? = nil, info: String? = nil,
        @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) -> some View {
        SettingsCard(title, subtitle: subtitle, info: info, accessory: accessory, content: content)
            .searchTarget(title)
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
        panel.nameFieldStringValue = "Picktype-Settings-Backup.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try settings.exportBackupData(
                edition: "Picktype",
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

    private func resetScope(for tab: SettingsTab) -> ConfigUndoScope? {
        switch tab {
        case .general: .general
        case .appearance: .appearance
        case .ocr: .ocr
        case .translation: .translation
        case .subtitle: .subtitle
        case .models: .models
        case .lan: .lan
        case .advanced: .advanced
        case .diagnostics: .diagnostics
        case .lexicon, .modelLibrary: nil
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
            var result: SettingsBackupImportResult?
            var importError: Error?
            _ = configUndoManager.performTransaction(scope: .allSettings, titleZh: "导入设置备份", titleEn: "Import settings backup") {
                do {
                    result = try settings.importBackupData(data, glossaryStore: glossaryStore, lexiconStore: lexiconStore)
                } catch {
                    importError = error
                }
            }
            if let importError { throw importError }
            if let result {
                uiState.backupStatusMessage = result.summaryText(lang: lang) + " ✓"
            }
            uiState.draftPopoverWidgets = settings.popoverWidgets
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
