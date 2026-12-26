import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct LiteSettingsView: View {
    @Bindable var settings: AppSettings
    let hotKeyManager: HotKeyManager
    let coordinator: LiteOCRCoordinator
    let setupManager: EnvironmentSetupManager
    let appUpdater: AppUpdateManager
    let configUndoManager: AppConfigurationUndoManager
    let localMCPServer: PicktypeLocalMCPServer
    let colorPickerService: ScreenColorPickerService
    @Bindable var uiState: LiteInteractionState
    let openOnboarding: () -> Void
    let onStartColorPicker: () -> Void
    let onStartScrollCapture: () -> Void
    let onPopoverLayoutChanged: () -> Void
    let onAppearanceChanged: () -> Void
    let onUndoConfig: () -> Void
    let onRedoConfig: () -> Void
    let onSyncMCPServer: () -> Void
    let onApplyFixPatch: (PicktypeFixPatchPreview) -> Void
    let onSettingsImported: () -> Void

    private let translationService = TranslationService()

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var activeLiteEngine: Binding<LiteTranslationEngine> {
        Binding(
            get: { LiteTranslationEngine(from: settings.translationEngine) },
            set: { settings.translationEngine = $0.coreEngine }
        )
    }

    @FocusState private var searchFocused: Bool
    @Namespace private var sidebarSelectionNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct LiteSearchEntry: Identifiable {
        let tab: LiteSettingsTab
        let zh: String
        let en: String
        let keywordPairs: [(zh: String, en: String)]
        var id: String { "\(tab.rawValue)/\(zh)" }
        func title(_ lang: AppLanguage) -> String { L10n.t(zh, en, lang) }
        var allKeywords: [String] { keywordPairs.flatMap { [$0.zh, $0.en] } }
    }

    private static let searchIndex: [LiteSearchEntry] = [
        LiteSearchEntry(tab: .general, zh: "语言与快捷键", en: "Language & shortcuts", keywordPairs: [(zh: "语言", en: "language"), (zh: "快捷键", en: "shortcut hotkey"), (zh: "截屏", en: "capture"), (zh: "取色", en: "color"), (zh: "长截屏", en: "scroll"), (zh: "会议", en: "meeting"), (zh: "麦克风", en: "microphone mic"), (zh: "声音", en: "sound audio")]),
        LiteSearchEntry(tab: .general, zh: "取色与长截屏", en: "Color picker & scrolling capture", keywordPairs: [(zh: "色号", en: "color hex rgb"), (zh: "阴影", en: "shadow"), (zh: "长截屏", en: "scroll")]),
        LiteSearchEntry(tab: .general, zh: "这台 Mac", en: "This Mac", keywordPairs: [(zh: "硬件", en: "hardware chip memory"), (zh: "转换", en: "ffmpeg"), (zh: "签名", en: "certificate"), (zh: "权限", en: "permission")]),
        LiteSearchEntry(tab: .general, zh: "更新", en: "Updates", keywordPairs: [(zh: "版本", en: "version"), (zh: "升级", en: "update")]),
        LiteSearchEntry(tab: .general, zh: "备份与迁移", en: "Backup & migration", keywordPairs: [(zh: "导出", en: "export"), (zh: "导入", en: "import"), (zh: "备份", en: "backup")]),
        LiteSearchEntry(tab: .appearance, zh: "外观与菜单栏弹窗", en: "Appearance & menu bar popover", keywordPairs: [(zh: "浅色", en: "light"), (zh: "深色", en: "dark theme"), (zh: "动效", en: "hover"), (zh: "弹窗", en: "popover"), (zh: "布局", en: "layout")]),
        LiteSearchEntry(tab: .ocr, zh: "Apple Vision 高级参数", en: "Apple Vision advanced", keywordPairs: [(zh: "识别", en: "vision ocr"), (zh: "冻屏", en: "freeze"), (zh: "计算", en: "cpu"), (zh: "语言纠错", en: "correction")]),
        LiteSearchEntry(tab: .ocr, zh: "使用的模型", en: "Models in use", keywordPairs: [(zh: "系统", en: "system model")]),
        LiteSearchEntry(tab: .translation, zh: "翻译", en: "Translation", keywordPairs: [(zh: "在线", en: "google microsoft"), (zh: "离线", en: "apple"), (zh: "接口", en: "api key byok deepseek openai"), (zh: "测试", en: "test")]),
        LiteSearchEntry(tab: .diagnostics, zh: "AI 排障提示词", en: "AI troubleshooting prompts", keywordPairs: [(zh: "提示词", en: "prompt ai agent"), (zh: "修复", en: "fix patch")]),
        LiteSearchEntry(tab: .diagnostics, zh: "诊断日志与导出", en: "Diagnostic logs & export", keywordPairs: [(zh: "日志", en: "log zip"), (zh: "导出", en: "export"), (zh: "清理", en: "prune clear")]),
        LiteSearchEntry(tab: .diagnostics, zh: "本机只读调试接口", en: "Local read-only debug interfaces", keywordPairs: [(zh: "调试", en: "mcp cli token 127.0.0.1 47832")]),
    ]

    private var searchResults: [LiteSearchEntry] {
        let q = uiState.settingsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let words = q.split(separator: " ").map(String.init)
        return Self.searchIndex.filter { e in
            let hay = ([e.zh, e.en, e.tab.localizedTitle(.zhHans), e.tab.localizedTitle(.en)] + e.allKeywords).joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            liteSidebar
                .frame(width: 204)
                .background(.ultraThinMaterial)

            Divider().opacity(0.35)

            liteDetailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .onAppear {
            if uiState.draftLiteWidgets.isEmpty {
                uiState.draftLiteWidgets = settings.litePopoverWidgets
            }
            uiState.envStatusFFmpegOK = LocalModelScanner.findExecutable("ffmpeg") != nil
            uiState.diagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
            uiState.localMCPStatus = localMCPServer.status
        }
        .sheet(isPresented: $uiState.showingFixImportSheet) {
            PicktypeFixPatchImportSheet(
                draftText: $uiState.fixImportDraftText,
                errorMessage: uiState.fixImportError,
                lang: lang,
                onParse: parseLiteFixDraft,
                onCancel: {
                    uiState.showingFixImportSheet = false
                    uiState.fixImportDraftText = ""
                    uiState.fixImportError = nil
                }
            )
            .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        }
        .sheet(item: $uiState.pendingFixPatchPreview) { preview in
            PicktypeFixPatchPreviewSheet(
                preview: preview,
                lang: lang,
                onApply: {
                    uiState.pendingFixPatchPreview = nil
                    onApplyFixPatch(preview)
                },
                onCancel: {
                    uiState.pendingFixPatchPreview = nil
                }
            )
            .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        }
        .sheet(isPresented: $uiState.showingResetChoiceSheet) {
            let scoped = liteResetScope(for: uiState.selectedSettingsTab)
            SettingsResetChoiceSheet(
                currentScopeTitle: uiState.selectedSettingsTab.localizedTitle(lang),
                currentScopeDetail: scoped != nil ? t("仅将「\(uiState.selectedSettingsTab.localizedTitle(lang))」页内的参数恢复为默认值。", "Resets only settings in “\(uiState.selectedSettingsTab.localizedTitle(lang))”.") : nil,
                showCurrentScopeOption: scoped != nil,
                lang: lang,
                onResetCurrentScope: {
                    uiState.showingResetChoiceSheet = false
                    guard let scoped else { return }
                    let tabTitleZh = uiState.selectedSettingsTab.localizedTitle(.zhHans)
                    let tabTitleEn = uiState.selectedSettingsTab.localizedTitle(.en)
                    if configUndoManager.resetScope(scoped, titleZh: "恢复「\(tabTitleZh)」默认", titleEn: "Reset “\(tabTitleEn)” defaults") {
                        uiState.draftLiteWidgets = settings.litePopoverWidgets
                        onPopoverLayoutChanged()
                        onAppearanceChanged()
                        uiState.settingsActions.offerActionUndo(message: L10n.t("已恢复「\(tabTitleZh)」默认", "Reset “\(tabTitleEn)” defaults", lang)) {
                            configUndoManager.undo() != nil
                        }
                    }
                },
                onResetAll: {
                    uiState.showingResetChoiceSheet = false
                    if configUndoManager.resetScope(.allSettings, titleZh: "恢复全部 Lite 默认设置", titleEn: "Reset all Lite defaults") {
                        uiState.draftLiteWidgets = settings.litePopoverWidgets
                        onSettingsImported()
                        uiState.settingsActions.offerActionUndo(message: t("已恢复全部默认设置", "Reset all settings to defaults")) {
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
        .destructiveActionHost(uiState.settingsActions, lang: lang)
    }

    private func liteResetScope(for tab: LiteSettingsTab) -> ConfigUndoScope? {
        switch tab {
        case .general: .general
        case .appearance: .appearance
        case .ocr: .advancedVision
        case .translation: .translation
        case .diagnostics: nil
        }
    }

    private var liteSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PicktypeAppIconView(size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Picktype Lite")
                        .font(.headline.weight(.semibold))
                    Text(uiState.hardwareProfile.chipFamily.displayName(lang: lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 12)

            liteSearchField

            if uiState.settingsSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                ForEach(LiteSettingsTab.allCases) { tab in
                    liteSidebarRow(tab)
                }
            } else {
                liteSearchResultsList
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                Divider()
                Text(settings.computeDeviceMode == .cpuOnly
                    ? t("计算：只用 CPU", "Compute: CPU only")
                    : t("计算：硬件加速", "Compute: accelerated"))
                    .font(.caption)
                    .foregroundStyle(settings.computeDeviceMode == .cpuOnly ? Color.orange : Color.secondary)
                Text(uiState.envStatusFFmpegOK
                    ? t("转换工具：FFmpeg 就绪", "Converter: FFmpeg ready")
                    : t("转换工具：未安装 FFmpeg", "Converter: FFmpeg missing"))
                    .font(.caption)
                    .foregroundStyle(uiState.envStatusFFmpegOK ? Color.green : Color.secondary)
                Text(uiState.localMCPStatus.isRunning
                    ? t("调试接口：运行中", "Debug MCP: On")
                    : t("调试接口：未开启", "Debug MCP: Off"))
                    .font(.caption)
                    .foregroundStyle(uiState.localMCPStatus.isRunning ? Color.green : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 12)
    }

    private var liteSearchField: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(t("搜索设置", "Search settings"), text: $uiState.settingsSearchQuery)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { openLiteSearchResult(at: uiState.settingsSearchSelection) }
                .onKeyPress(.escape) {
                    uiState.settingsSearchQuery = ""
                    searchFocused = false
                    return .handled
                }
            if !uiState.settingsSearchQuery.isEmpty {
                Button { uiState.settingsSearchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Text("⌘F").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, 6) // ui-lint: allow matches 36pt sidebar rows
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
    private var liteSearchResultsList: some View {
        let results = searchResults
        if results.isEmpty {
            HelpText(t("没有找到，换个说法试试", "Nothing found; try other words"))
                .padding(.horizontal, DS.Space.s)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { idx, entry in
                        Button {
                            openLiteSearchResult(at: idx)
                        } label: {
                            HStack(spacing: DS.Space.s) {
                                Image(systemName: entry.tab.systemImage).frame(width: 18).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(entry.title(lang)).lineLimit(1)
                                    Text(entry.tab.localizedTitle(lang)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, DS.Space.s)
                            .padding(.vertical, DS.Space.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .macOSScrollGutter(leading: 0, trailing: 8) // ui-lint: allow sidebar rows inset
        }
    }

    private func openLiteSearchResult(at index: Int) {
        let results = searchResults
        guard results.indices.contains(index) else { return }
        let entry = results[index]
        uiState.selectedSettingsTab = entry.tab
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

    private func liteSidebarRow(_ tab: LiteSettingsTab) -> some View {
        let selected = uiState.selectedSettingsTab == tab
        let hoverID = "lite-settings-tab-\(tab.rawValue)"
        let hovered = uiState.hoveredID == hoverID
        return Button {
            withAnimation(DS.Motion.resolve(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                uiState.selectedSettingsTab = tab
            }
            if tab == .appearance && uiState.draftLiteWidgets.isEmpty {
                uiState.draftLiteWidgets = settings.litePopoverWidgets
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
                if tab == .general && appUpdater.state.hasActionableUpdate {
                    Circle().fill(selected ? .white : .red).frame(width: 8, height: 8)
                } else if tab == .diagnostics && uiState.localMCPStatus.isRunning {
                    Circle().fill(selected ? .white : .green).frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 36, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor)
                        .matchedGeometryEffect(
                            id: "lite-settings-sidebar-pill",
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

    private var liteDetailPane: some View {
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
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        switch uiState.selectedSettingsTab {
                        case .general:
                            generalTabContent
                        case .appearance:
                            appearanceTabContent
                        case .ocr:
                            ocrTabContent
                        case .translation:
                            translationTabContent
                        case .diagnostics:
                            diagnosticsTabContent
                        }
                    }
                    .padding(.bottom, DS.Space.l)
                }
                .pageScrollGutter(bottom: 24)
                .scrollIndicators(.automatic)
                .environment(\.highlightedCard, uiState.settingsHighlight)
                .onChange(of: uiState.settingsScrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .top) }
                    uiState.settingsScrollTarget = nil
                }
            }
        }
    }

    @ViewBuilder
    private var generalTabContent: some View {
                card(title: t("语言与快捷键", "Language & shortcuts")) {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsRow(t("界面语言", "Interface Language")) {
                            Picker("", selection: $settings.appLanguage) {
                                ForEach(AppLanguage.allCases) { item in
                                    Text(item.displayName).tag(item)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 200)
                        }

                        Divider()

                        SettingsRow(t("截屏识别", "Capture & recognise"), help: t("点右边按钮后按下新的组合键", "Click, then press the new shortcut")) {
                            HotKeyRecorderButton(
                                currentLabel: settings.activeHotKeyLabel,
                                lang: lang,
                                recorderState: uiState.hotKeyRecorder,
                                hotKeyManager: hotKeyManager,
                                action: .screenshotOCR,
                                onRestoreExisting: {
                                    _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) {
                                        coordinator.startScreenshotOCR()
                                    }
                                },
                                onCommitBinding: { binding in
                                    let ok = hotKeyManager.register(action: .screenshotOCR, binding: binding) {
                                        coordinator.startScreenshotOCR()
                                    }
                                    if ok {
                                        settings.customHotKey = binding
                                    } else {
                                        _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) {
                                            coordinator.startScreenshotOCR()
                                        }
                                    }
                                    return ok
                                }
                            )
                        }

                        HStack(spacing: 8) {
                            Text(t("常用组合：", "Presets:"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(HotKeyPreset.allCases) { preset in
                                let isCur = settings.customHotKey == nil && settings.hotKeyPreset == preset
                                Button(preset.displayLabel) {
                                    uiState.hotKeyRecorder.choosePreset(preset, settings: settings, hotKeyManager: hotKeyManager, lang: lang) {
                                        coordinator.startScreenshotOCR()
                                    }
                                }
                                .font(.caption.monospaced().weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(isCur ? .accentColor : .secondary)
                                .controlSize(.mini)
                            }
                            Spacer()
                        }

                        Divider()

                        SettingsRow(t("屏幕取色", "Color picker"), help: t("放大镜取色，自动复制色号", "Loupe picker; copies the value")) {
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

                        SettingsRow(t("滚动长截屏", "Scrolling capture"), help: t("框选区域后边滚动边拼接并识别", "Select a region, then scroll to stitch and recognise")) {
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

                        SettingsRow(t("会议录制", "Meeting recording"), help: t("按一次开始，再按一次停止并保存", "Press to start, again to stop and save")) {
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

                        HStack(spacing: DS.Space.xs) {
                            Toggle(t("截屏时冻结屏幕画面", "Freeze screen while capturing"), isOn: $settings.freezeScreenOnCapture)
                            InfoButton(t("按快捷键或点弹窗截屏的瞬间定格画面，方便截取下拉菜单和悬停提示；需要屏幕录制权限，未授权时自动改用系统截屏。", "Freezes the screen the instant capture starts so dropdown menus and tooltips stay visible. Uses system capture automatically if Screen Recording is not granted."))
                        }

                        Divider()

                        HStack {
                            Toggle(t("截屏和识别完成时播放提示音", "Play sounds on capture and when recognition finishes"), isOn: $settings.playSound)
                                .font(.callout)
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

                        SettingsRow(t("计算方式", "Compute on")) {
                            Picker("", selection: $settings.computeDeviceMode) {
                                ForEach(ComputeDeviceMode.allCases) { mode in
                                    Text(mode.displayName(lang: lang)).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 260)
                        }
                    }
                }
                .searchTarget(t("语言与快捷键", "Language & shortcuts"))
                colorAndScrollCard
                thisMacAndUpdateCards
    }

    @ViewBuilder
    private var ocrTabContent: some View {
                card(
                    title: t("Apple Vision 高级参数", "Apple Vision advanced"),
                    subtitle: t("调节系统 OCR 的识别级别与噪点过滤", "Tune recognition level and noise filtering"),
                    accessory: {
                        Button(t("恢复 Vision 默认", "Reset Vision")) {
                            if configUndoManager.resetScope(.advancedVision, titleZh: "恢复 Apple Vision 默认参数", titleEn: "Reset Apple Vision defaults") {
                                uiState.settingsActions.offerActionUndo(message: t("已恢复 Apple Vision 默认参数", "Reset Apple Vision defaults")) {
                                    configUndoManager.undo() != nil
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                ) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        SettingsRow(t("识别级别", "Recognition level")) {
                            OptionButtons(
                                t("识别级别", "Recognition level"),
                                options: VisionRecognitionLevelMode.allCases.map { .init($0, $0.localizedTitle(lang)) },
                                selection: $settings.visionRecognitionLevel
                            )
                        }

                        Toggle(t("启用系统语言纠错", "Enable system language correction"), isOn: $settings.visionUsesLanguageCorrection)

                        SettingsRow(
                            t("最小文字高度比例", "Minimum text height"),
                            help: t("过滤极小噪点文字，设为 0 不限制", "Filters tiny noise text; 0 disables filtering")
                        ) {
                            HStack(spacing: DS.Space.s) {
                                Slider(value: $settings.visionMinimumTextHeight, in: 0.0...0.15, step: 0.005)
                                    .frame(width: 180)
                                Text(String(format: "%.3f", settings.visionMinimumTextHeight))
                                    .font(.callout.monospacedDigit())
                                    .frame(width: 48, alignment: .trailing)
                            }
                        }
                    }
                }
                .searchTarget(t("Apple Vision 高级参数", "Apple Vision advanced"))
                card(title: t("使用的模型", "Models in use")) {
                    liteModelsInUse
                }
                .searchTarget(t("使用的模型", "Models in use"))
    }

    private var colorAndScrollCard: some View {
                card(title: t("取色与长截屏", "Color picker & scrolling capture")) {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsRow(t("复制的色号格式", "Copied color format")) {
                            HStack(spacing: DS.Space.s) {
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

                        Toggle(t("长截屏加窗口阴影（按住 ⌥ 点完成可跳过一次）", "Add window shadow to scrolling captures (hold ⌥ on Done to skip once)"), isOn: $settings.scrollCaptureIncludeShadow)
                            .font(.caption)

                        HStack(spacing: 8) {
                            Text(t("保存位置", "Save to")).font(.callout)
                            TextField(t("长图导出路径", "Scroll export folder"), text: $settings.scrollCaptureOutputDir)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption.monospaced())
                            Button(t("浏览…", "Browse…")) {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = false
                                panel.canChooseDirectories = true
                                panel.canCreateDirectories = true
                                if panel.runModal() == .OK, let url = panel.url {
                                    settings.scrollCaptureOutputDir = url.path
                                }
                            }
                            .controlSize(.small)
                            Button(t("开始长截屏", "Start scrolling capture")) {
                                onStartScrollCapture()
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .searchTarget(t("取色与长截屏", "Color picker & scrolling capture"))
    }

    @ViewBuilder
    private var appearanceTabContent: some View {
                card(title: t("外观与菜单栏弹窗", "Appearance & menu bar popover")) {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsRow(t("外观模式", "Appearance Mode")) {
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

                        SettingsRow(t("按钮悬停动效", "Button Hover Style")) {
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

                        HStack(spacing: 12) {
                            AppleTVParallaxButton(
                                id: "lite-preview-accent",
                                store: uiState.appearancePreviewParallax,
                                maxTiltDegrees: 6.5,
                                maxOffset: 5.5,
                                cornerRadius: 14,
                                accentGlow: .accentColor,
                                action: {}
                            ) { parallax, hovered in
                                HStack(spacing: 8) {
                                    Image(systemName: "text.viewfinder")
                                        .font(.system(size: 14, weight: .bold))
                                        .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                    Text(t("强调按钮动效预览", "Accent Hover Preview"))
                                        .font(.caption.weight(.bold))
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.accentColor.opacity(hovered ? 0.96 : 0.86), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .frame(height: 44)

                            AppleTVParallaxSurface(
                                id: "lite-preview-glass",
                                store: uiState.appearancePreviewParallax,
                                maxTiltDegrees: 6.5,
                                maxOffset: 5.5,
                                cornerRadius: 14,
                                accentGlow: .cyan
                            ) { parallax, hovered in
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                    Text(t("滑过测试丝滑复位", "Zero-Stuck Hover Test"))
                                        .font(.caption.weight(.medium))
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.primary.opacity(hovered ? 0.10 : 0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .frame(height: 44)
                        }

                        Divider()

                        HStack(spacing: 8) {
                            Button(t("纤细 310×480", "Slender 310×480")) {
                                settings.litePopoverCustomWidth = 310
                                settings.litePopoverCustomHeight = 480
                                uiState.popoverStudio.syncFromSettings(widgets: settings.litePopoverWidgets, spans: settings.resolvedWidgetSpansMap(isLite: true), width: 310, height: 480, force: true)
                                onPopoverLayoutChanged()
                            }
                            .controlSize(.small)

                            Button(t("极简 380×420", "Minimal")) {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                    let minWidgets: [PopoverWidgetID] = [.captureHero, .scrollCapture, .colorPicker, .translationControls, .latestResult]
                                    settings.litePopoverWidgets = minWidgets
                                    settings.litePopoverCustomWidth = 380
                                    settings.litePopoverCustomHeight = 420
                                    uiState.popoverStudio.syncFromSettings(widgets: minWidgets, spans: settings.resolvedWidgetSpansMap(isLite: true), width: 380, height: 420, force: true)
                                }
                                onPopoverLayoutChanged()
                            }
                            .controlSize(.small)

                            Button(t("恢复默认", "Reset Default")) {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                    settings.litePopoverWidgets = PopoverWidgetID.liteDefaultWidgets
                                    settings.litePopoverWidgetSizes = [:]
                                    settings.litePopoverWidgetSpans = [:]
                                    settings.litePopoverCustomWidth = 0
                                    settings.litePopoverCustomHeight = 0
                                    uiState.popoverStudio.syncFromSettings(widgets: PopoverWidgetID.liteDefaultWidgets, spans: settings.resolvedWidgetSpansMap(isLite: true), width: 0, height: 0, defaultWidth: 360, defaultHeight: 460, force: true)
                                }
                                onPopoverLayoutChanged()
                            }
                            .controlSize(.small)

                            Spacer()
                        }

                        HStack(alignment: .top, spacing: 12) {
                            GeometryReader { stageGeo in
                                ScrollView(.vertical, showsIndicators: true) {
                                    WYSIWYGResizablePopoverStage(
                                        studioState: uiState.popoverStudio,
                                        minWidth: 280,
                                        maxWidth: 560,
                                        minHeight: 270,
                                        maxHeight: 500,
                                        availableWidth: stageGeo.size.width,
                                        availableHeight: stageGeo.size.height,
                                        lang: lang,
                                        onCommitResize: { w, h in
                                            settings.litePopoverCustomWidth = w
                                            settings.litePopoverCustomHeight = h
                                            onPopoverLayoutChanged()
                                        }
                                    ) {
                                        LitePopoverView(
                                            coordinator: coordinator,
                                            colorPickerService: colorPickerService,
                                            settings: settings,
                                            uiState: uiState,
                                            isEditMode: true,
                                            studioState: uiState.popoverStudio,
                                            closePopover: {},
                                            openSettings: {},
                                            openOnboarding: {},
                                            onStartColorPicker: {},
                                            onStartScrollCapture: {},
                                            onLayoutModeChanged: {}
                                        )
                                    }
                                    .frame(maxWidth: .infinity, alignment: .top)
                                    .padding(12)
                                }
                                .macOSInnerTextScrollGutter()
                                .clipped()
                            }
                            .frame(maxWidth: .infinity, minHeight: 430)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))

                            VStack(alignment: .leading, spacing: 8) {
                                Text(t("组件库 (拖入左侧 · 角落拉伸)", "Widgets (Drag / Stretch)"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(PopoverWidgetID.liteAvailableWidgets) { widget in
                                    let added = settings.litePopoverWidgets.contains(widget)
                                    let curSpan = settings.widgetSpan(for: widget, isLite: true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Image(systemName: widget.systemImage)
                                                .font(.caption)
                                                .foregroundStyle(added ? Color.accentColor : Color.secondary)
                                            Text(widget.localizedTitle(lang))
                                                .font(.caption2.weight(.semibold))
                                                .lineLimit(1)
                                            Spacer()
                                            if added {
                                                Button {
                                                    guard settings.litePopoverWidgets.count > 1 else { return }
                                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                                                        settings.litePopoverWidgets.removeAll { $0 == widget }
                                                        uiState.popoverStudio.liveWidgets = settings.litePopoverWidgets
                                                    }
                                                } label: {
                                                    Image(systemName: "minus.circle.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(.red.opacity(0.85))
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(settings.litePopoverWidgets.count <= 1)
                                            } else {
                                                Button {
                                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                                                        settings.litePopoverWidgets.append(widget)
                                                        uiState.popoverStudio.liveWidgets = settings.litePopoverWidgets
                                                    }
                                                } label: {
                                                    Image(systemName: "plus.circle.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(Color.accentColor)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                        Text(added ? t("网格 \(curSpan.badgeText)", "Span \(curSpan.badgeText)") : t("默认 \(widget.defaultSpan.badgeText)", "Default \(widget.defaultSpan.badgeText)"))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(8)
                                    .background(Color.primary.opacity(added ? 0.05 : 0.025), in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(RoundedRectangle(cornerRadius: 10))
                                    .gesture(
                                        DragGesture(minimumDistance: 6, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                                            .onChanged { val in
                                                let studio = uiState.popoverStudio
                                                if studio.activeDragWidget == nil {
                                                    studio.beginDrag(
                                                        widget: widget,
                                                        origin: added ? .popover : .library,
                                                        location: val.location,
                                                        currentWidgets: settings.litePopoverWidgets
                                                    )
                                                } else {
                                                    studio.updateDrag(location: val.location)
                                                }
                                            }
                                            .onEnded { _ in
                                                settings.litePopoverWidgets = uiState.popoverStudio.endDrag()
                                            }
                                    )
                                }
                            }
                            .frame(width: 215)
                        }
                        .coordinateSpace(name: PopoverStudioCoordinateSpace.name)
                        .overlay(alignment: .topLeading) {
                            PopoverStudioFloatingDragCard(studioState: uiState.popoverStudio, lang: lang)
                        }
                        .onAppear {
                            uiState.popoverStudio.syncFromSettings(
                                widgets: settings.litePopoverWidgets,
                                spans: settings.resolvedWidgetSpansMap(isLite: true),
                                width: settings.litePopoverCustomWidth,
                                height: settings.litePopoverCustomHeight,
                                defaultWidth: 360,
                                defaultHeight: 460
                            )
                        }
                    }
                }
                .searchTarget(t("外观与菜单栏弹窗", "Appearance & menu bar popover"))
    }

    @ViewBuilder
    private var translationTabContent: some View {
                card(title: t("翻译", "Translation"), subtitle: t("截屏识别后的译文用哪个服务", "Which service translates captured text")) {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsRow(t("默认翻译引擎", "Translation Engine")) {
                            Picker("", selection: activeLiteEngine) {
                                ForEach(LiteTranslationEngine.allCases) { eng in
                                    Text(eng.localizedName(lang)).tag(eng)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        SettingsRow(t("默认目标语言", "Default Target Language")) {
                            Picker("", selection: $settings.translationTargetLang) {
                                ForEach(TranslationLanguage.allCases) { item in
                                    Text(item.displayName).tag(item)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 160)
                        }

                        Text(LiteTranslationEngine(from: settings.translationEngine).localizedDescription(lang))
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Toggle(t("截屏识别后同时显示译文", "Show translation after capture"), isOn: $settings.autoTranslateScreenshot)
                            .font(.caption)

                        Toggle(t("复制译文而不是原文", "Copy the translation, not the source"), isOn: $settings.copyTranslationToClipboard)
                            .font(.caption)

                        if settings.translationEngine == .customAPI {
                            Divider()
                            TextField("Base URL (https://api.deepseek.com/v1)", text: $settings.customAPIBaseURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            TextField(t("模型名称", "Model ID"), text: $settings.customAPIModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            HStack(spacing: 8) {
                                SecureField("API Key (macOS Keychain)", text: Binding(
                                    get: { uiState.byokAPIKeyDraft },
                                    set: { uiState.byokAPIKeyDraft = $0 }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)

                                Button(t("保存", "Save")) {
                                    let ok = KeychainStore.saveAPIKey(uiState.byokAPIKeyDraft)
                                    uiState.byokKeySavedHint = ok ? t("已保存 ✓", "Saved ✓") : t("失败", "Failed")
                                }
                                .controlSize(.small)
                            }
                            if let hint = uiState.byokKeySavedHint {
                                Text(hint).font(.caption2).foregroundStyle(.green)
                            }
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
                                runTranslationTest()
                            }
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
                .searchTarget(t("翻译", "Translation"))
    }

    private var thisMacAndUpdateCards: some View {
                VStack(alignment: .leading, spacing: 16) {
                card(
                    title: t("这台 Mac", "This Mac"),
                    subtitle: t("Intel macOS 26 轻量化版本（不含本地大模型与批量文档）", "Lightweight Intel macOS 26 edition (no local LLMs)"),
                    info: t("Lite 版使用系统识别、在线/离线翻译、长截屏、取色、会议录制与 FFmpeg 格式转换。", "Lite uses Vision OCR, online/offline translation, scroll capture, color picker, meeting recording and FFmpeg conversion.")
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        ReadoutPanel {
                            ReadoutRow(t("芯片与内存", "Chip & memory"), value: uiState.hardwareProfile.summaryBadge(lang: lang))
                            ReadoutRow(t("计算方式", "Compute"), value: settings.computeDeviceMode.displayName(lang: lang))
                            ReadoutRow(t("音视频转换（FFmpeg）", "Media converter (FFmpeg)"), status: uiState.envStatusFFmpegOK ? t("已就绪", "Ready") : t("缺失", "Missing"), ok: uiState.envStatusFFmpegOK)
                        }
                        HStack(spacing: 12) {
                            Button(t("打开权限与签名向导", "Open permissions & signing guide")) {
                                openOnboarding()
                            }
                            .controlSize(.small)
                            Spacer()
                            Button {
                                setupManager.applyPersistentLocalSignature { _ in
                                    uiState.refreshPermissions()
                                }
                            } label: {
                                Label(setupManager.isSigningApp ? t("正在签名…", "Signing…") : t("用本机证书重新签名", "Re-sign with local certificate"), systemImage: "checkmark.shield.fill")
                            }
                            .controlSize(.small)
                            .disabled(setupManager.isSigningApp)
                        }
                        if !setupManager.signingMessage.isEmpty {
                            StatusLine(setupManager.signingMessage, kind: setupManager.signingMessage.contains("✓") ? .success : .warning)
                                .textSelection(.enabled)
                        }
                    }
                }

                card(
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
                            Text(t("v\(ver) 已是最新版本", "v\(ver) is up to date"))
                                .font(.caption)
                                .foregroundStyle(.green)
                        case .available(let rel):
                            HStack(spacing: 8) {
                                Text(t("发现新版 \(rel.tagName) (\(rel.formattedSize))", "Available: \(rel.tagName) (\(rel.formattedSize))"))
                                    .font(.caption.weight(.semibold))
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
                        case .downloading(let rel, let progress):
                            VStack(alignment: .leading, spacing: 4) {
                                Text(t("正在下载 \(rel.tagName) (\(Int(progress * 100))%)…", "Downloading \(rel.tagName) (\(Int(progress * 100))%)…"))
                                    .font(.caption)
                                ProgressView(value: progress).progressViewStyle(.linear)
                            }
                        case .preparingSignature(let rel):
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(t("正在准备 \(rel.tagName)…", "Preparing \(rel.tagName)…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        case .readyToRestart(let rel, _):
                            HStack(spacing: 8) {
                                Text(t("\(rel.tagName) 已准备好，重启后完成升级", "\(rel.tagName) is ready; restart to finish"))
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Spacer()
                                Button(t("重启并升级", "Restart & update")) {
                                    appUpdater.installAndRelaunch(settings: settings)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        case .failed(let msg):
                            Text(msg).font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }

                card(
                    title: t("备份与迁移", "Backup & migration"),
                    subtitle: t("把设置存成一个文件，换 Mac 时导入", "Save settings to a file and import them on another Mac"),
                    info: t("在线翻译的 API Key 存在钥匙串里，不会导出。", "API keys stay in the Keychain and are not exported.")
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Button(t("导出设置…", "Export settings…")) {
                                exportLiteBackup()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button(t("导入设置…", "Import settings…")) {
                                importLiteBackup()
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
                .searchTarget(t("备份与迁移", "Backup & migration"))
                }
    }

    @ViewBuilder
    private var diagnosticsTabContent: some View {
        liteDiagnosticsCards
    }

    private var liteDiagnosticsCards: some View {
        let context = AIDiagnosticContext(
            edition: "Picktype Lite",
            isLite: true,
            appVersion: appUpdater.currentVersion.formatted,
            logsRootPath: DiagnosticSessionStore.shared.rootURL.path,
            ocrBasePath: settings.ocrBasePath,
            transcribeBasePath: settings.transcribeBasePath,
            settingsSnapshot: settings.makeSnapshot(),
            mcpStatus: uiState.localMCPStatus,
            domain: uiState.selectedDiagnosticDomain,
            userDescription: uiState.diagnosticUserDescription,
            rawLogText: DiagnosticSessionStore.shared.readCombinedLogText(maxBytes: 96_000, includeServerLog: false),
            recentErrors: DiagnosticSessionStore.shared.recentErrorLines(limit: 40),
            language: lang
        )
        let promptResult = AIDiagnosticPromptBuilder.build(template: uiState.selectedPromptTemplate, context: context)
        let cliBin = Bundle.main.executablePath ?? "Picktype Lite"
        let cliCommandsText = """
        "\(cliBin)" --cli diagnose --json
        "\(cliBin)" --cli inspect-settings --json
        "\(cliBin)" --cli inspect-models --json
        "\(cliBin)" --cli schema
        "\(cliBin)" --cli validate-patch /path/to/picktype-fix.json
        """
        let stats = uiState.diagnosticStorageStats
        let isRunning = uiState.localMCPStatus.isRunning

        return VStack(alignment: .leading, spacing: DS.Space.l) {
            card(
                title: t("AI 排障提示词", "AI troubleshooting prompts"),
                subtitle: t("复制后粘贴到网页大模型或本机编程 Agent", "Copy to a web LLM or local coding agent"),
                accessory: {
                    Button(t("导入修复建议…", "Import Fix…")) {
                        uiState.fixImportDraftText = ""
                        uiState.fixImportError = nil
                        uiState.showingFixImportSheet = true
                    }
                    .controlSize(.small)
                }
            ) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal pill strip hides scrollbar
                        HStack(spacing: DS.Space.s) {
                            ForEach([PicktypeFailureDomain.captureAndPermissions, .ocrAndModels, .translationAndComic, .meetingAndTools, .uiUpdatesAndLAN]) { domain in
                                let selected = uiState.selectedDiagnosticDomain == domain
                                Button {
                                    uiState.selectedDiagnosticDomain = domain
                                } label: {
                                    Label(domain.shortTitle(lang, isLite: true), systemImage: domain.systemImage)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                        .padding(.horizontal, DS.Space.m)
                                        .padding(.vertical, DS.Space.xs)
                                        .foregroundStyle(selected ? .white : .primary)
                                        .background(
                                            selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    TextField(
                        t("简要描述遇到的问题（可选）", "Briefly describe the issue (optional)"),
                        text: $uiState.diagnosticUserDescription
                    )
                    .textFieldStyle(.roundedBorder)

                    SettingsRow(t("提示词模式", "Prompt mode")) {
                        OptionButtons(
                            t("提示词模式", "Prompt mode"),
                            options: AIDiagnosticPromptTemplate.allCases.map { .init($0, $0.shortTitle(lang)) },
                            selection: $uiState.selectedPromptTemplate
                        )
                    }

                    HelpText(uiState.selectedPromptTemplate.localizedSubtitle(lang))

                    ScrollView(.vertical) {
                        Text(promptResult.prompt)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, DS.Space.s)
                    }
                    .macOSScrollGutter(leading: DS.Space.s, trailing: DS.Space.m)
                    .frame(height: 180)
                    .background(
                        Color.primary.opacity(DS.Surface.fill),
                        in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                            .strokeBorder(Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                    }

                    HStack(spacing: DS.Space.s) {
                        Text(t(
                            "已自动脱敏 · \(promptResult.charCount) 字 · 含 \(promptResult.includedLogLineCount) 行日志",
                            "Redacted · \(promptResult.charCount) chars · \(promptResult.includedLogLineCount) log lines"
                        ))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(promptResult.prompt, forType: .string)
                            uiState.diagnosticStatusMessage = t("已复制排障提示词", "Copied diagnostic prompt")
                            uiState.flashCopied("lite-diag-prompt")
                        } label: {
                            Label(
                                uiState.copiedID == "lite-diag-prompt" ? t("已复制", "Copied") : t("复制提示词", "Copy Prompt"),
                                systemImage: uiState.copiedID == "lite-diag-prompt" ? "checkmark" : "doc.on.doc"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if let msg = uiState.diagnosticStatusMessage {
                        StatusLine(msg, kind: .success)
                    }
                }
            }
            .searchTarget(t("AI 排障提示词", "AI troubleshooting prompts"))

            card(
                title: t("诊断日志与导出", "Diagnostic logs & export"),
                subtitle: t("记录已脱敏事件并支持导出压缩诊断包", "Stores redacted events and exports zip bundles"),
                accessory: {
                    Button(t("打开日志目录", "Open Logs")) {
                        let dir = DiagnosticSessionStore.shared.rootURL
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    }
                    .controlSize(.small)
                }
            ) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    Text(t(
                        "共 \(stats.eventCount) 条事件 · 占用 \(DiagnosticStorageStats.formatBytes(stats.totalBytes))",
                        "\(stats.eventCount) events · \(DiagnosticStorageStats.formatBytes(stats.totalBytes))"
                    ))
                    .font(.callout.weight(.medium))

                    Text(DiagnosticSessionStore.shared.rootURL.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    SettingsRow(t("自动过期天数", "Auto-expire after")) {
                        Picker("", selection: $settings.diagnosticLogMaxAgeDays) {
                            ForEach([7, 14, 30, 90], id: \.self) { days in
                                Text(t("\(days) 天", "\(days) days")).tag(days)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }

                    SettingsRow(t("单日志体积上限", "Max log file size")) {
                        Picker("", selection: $settings.diagnosticLogMaxSizeMB) {
                            ForEach([2, 5, 10, 20], id: \.self) { mb in
                                Text("\(mb) MB").tag(mb)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }

                    HStack(spacing: DS.Space.s) {
                        Button(t("导出诊断包 (.zip)…", "Export Bundle (.zip)…")) {
                            exportLiteDiagnosticZip()
                        }
                        .controlSize(.small)

                        Button(t("立即清理过期日志", "Prune Logs")) {
                            DiagnosticSessionStore.shared.pruneLogs(
                                maxAgeDays: settings.diagnosticLogMaxAgeDays,
                                maxSizeMB: settings.diagnosticLogMaxSizeMB
                            )
                            uiState.diagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
                            uiState.diagnosticStatusMessage = t("已完成日志清理", "Pruned expired logs")
                        }
                        .controlSize(.small)

                        Spacer()

                        Button(t("清空日志…", "Clear Logs…"), role: .destructive) {
                            uiState.settingsActions.confirm(
                                title: t("清空全部诊断日志？", "Clear all diagnostic logs?"),
                                message: t("将清空应用事件日志，不影响设置与授权。", "Clears event logs without touching settings or permissions."),
                                confirmTitle: t("清空", "Clear")
                            ) {
                                try? DiagnosticSessionStore.shared.clearAllLogs()
                                uiState.diagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .searchTarget(t("诊断日志与导出", "Diagnostic logs & export"))

            card(
                title: t("本机只读调试接口", "Local read-only debug interfaces"),
                subtitle: t("默认关闭；仅监听本机回环地址并校验令牌", "Off by default; binds to 127.0.0.1 with Bearer auth"),
                accessory: {
                    TagLabel(
                        isRunning ? t("运行中", "Running") : t("已关闭", "Off"),
                        color: isRunning ? .green : .secondary
                    )
                }
            ) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    Toggle(
                        t("启用本机只读 MCP 调试服务", "Enable local read-only MCP server"),
                        isOn: Binding(
                            get: { settings.enableLocalMCPServer },
                            set: { newValue in
                                settings.enableLocalMCPServer = newValue
                                onSyncMCPServer()
                            }
                        )
                    )

                    if let err = uiState.localMCPStatus.lastError, !err.isEmpty {
                        StatusLine(err, kind: .warning)
                    }

                    if isRunning, let endpoint = uiState.localMCPStatus.endpointURL {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            HStack(spacing: DS.Space.s) {
                                Text(endpoint)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(.green)
                                    .textSelection(.enabled)
                                Spacer()
                                Button(uiState.showingMCPTokenPlaintext ? t("隐藏令牌", "Hide") : t("显示令牌", "Show")) {
                                    uiState.showingMCPTokenPlaintext.toggle()
                                }
                                .controlSize(.mini)
                                Button(t("复制令牌", "Copy")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(localMCPServer.authToken, forType: .string)
                                    uiState.diagnosticStatusMessage = t("已复制鉴权令牌", "Copied Bearer token")
                                }
                                .controlSize(.mini)
                                Button(t("重置令牌", "Rotate")) {
                                    _ = localMCPServer.rotateToken()
                                }
                                .controlSize(.mini)
                                Button(t("复制配置", "Copy Config")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(localMCPServer.clientConfigSnippet(), forType: .string)
                                    uiState.diagnosticStatusMessage = t("已复制 MCP 配置 JSON", "Copied MCP JSON config")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                            }

                            if uiState.showingMCPTokenPlaintext {
                                Text("Bearer \(localMCPServer.authToken)")
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                                    .padding(DS.Space.s)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        Color.primary.opacity(DS.Surface.fill),
                                        in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                    )
                            }
                        }
                    }

                    GroupDivider()

                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HStack {
                            Text(t("只读命令行 (--cli)", "Read-only CLI (--cli)"))
                                .font(.callout.weight(.medium))
                            Spacer()
                            Button(t("复制诊断命令", "Copy Commands")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(cliCommandsText, forType: .string)
                                uiState.diagnosticStatusMessage = t("已复制只读诊断命令", "Copied CLI commands")
                            }
                            .controlSize(.small)
                        }

                        Text(cliCommandsText)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                            .padding(DS.Space.s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.primary.opacity(DS.Surface.fill),
                                in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                            )
                    }
                }
            }
            .searchTarget(t("本机只读调试接口", "Local read-only debug interfaces"))
        }
    }

    private func parseLiteFixDraft() {
        uiState.fixImportError = nil
        do {
            let preview = try PicktypeFixPatchCodec.parseAndPreview(
                rawInput: uiState.fixImportDraftText,
                currentSnapshot: settings.makeSnapshot(),
                isLite: true,
                sourceLabel: t("手动导入", "Manual Import")
            )
            uiState.showingFixImportSheet = false
            uiState.fixImportDraftText = ""
            uiState.pendingFixPatchPreview = preview
        } catch {
            uiState.fixImportError = error.localizedDescription
        }
    }

    private func exportLiteDiagnosticZip() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "PicktypeLite-Diagnostics.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DiagnosticSessionStore.shared.exportDiagnosticBundle(
                to: url,
                settingsSnapshot: settings.makeSnapshot(),
                runtimeEnv: [:],
                edition: "Picktype Lite",
                appVersion: appUpdater.currentVersion.formatted,
                installedModelsSummary: [["role": "ocr", "id": "apple-vision", "runtime": "system"]],
                runtimeDiagnostics: nil,
                includeServerLog: false
            )
            uiState.diagnosticStatusMessage = t("诊断包已导出到 \(url.lastPathComponent)", "Exported bundle to \(url.lastPathComponent)")
        } catch {
            uiState.diagnosticStatusMessage = error.localizedDescription
        }
    }

    private func exportLiteBackup() {
        uiState.backupStatusMessage = nil
        uiState.backupErrorMessage = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "PicktypeLite-Settings-Backup.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try settings.exportBackupData(
                edition: "Picktype Lite",
                appVersion: appUpdater.currentVersion.formatted,
                glossaryStore: nil,
                includeGlossariesAndPresets: false
            )
            try data.write(to: url, options: .atomic)
            uiState.backupStatusMessage = t("设置备份已导出到 \(url.lastPathComponent) ✓", "Exported backup to \(url.lastPathComponent) ✓")
        } catch {
            uiState.backupErrorMessage = error.localizedDescription
        }
    }

    private func importLiteBackup() {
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
            var importResult: SettingsBackupImportResult?
            var importError: Error?
            _ = configUndoManager.performTransaction(scope: .allSettings, titleZh: "导入设置备份", titleEn: "Import settings backup") {
                do {
                    importResult = try settings.importBackupData(data, glossaryStore: nil)
                } catch {
                    importError = error
                }
            }
            if let importError { throw importError }
            if let res = importResult {
                uiState.backupStatusMessage = res.summaryText(lang: lang) + " ✓"
            }
            onSettingsImported()
        } catch {
            uiState.backupErrorMessage = error.localizedDescription
        }
    }

    private func runTranslationTest() {
        let input = uiState.translationTestInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        uiState.isTestingTranslation = true
        uiState.translationTestOutput = ""
        uiState.translationTestMeta = ""

        let engine = LiteTranslationEngine(from: settings.translationEngine).coreEngine
        let targetLang = settings.translationTargetLang
        let apiKey = uiState.byokAPIKeyDraft.isEmpty ? (KeychainStore.loadAPIKey() ?? "") : uiState.byokAPIKeyDraft
        let options = TranslationRequestOptions(
            persona: settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: nil,
            mlxModel: nil,
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: apiKey,
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled,
            fallbackToOnlineOnAppleUnavailable: true
        )
        Task {
            do {
                let res = try await translationService.translate(
                    text: input,
                    targetLang: targetLang,
                    engine: engine,
                    mlxManager: nil,
                    options: options
                )
                await MainActor.run {
                    uiState.translationTestOutput = res.translatedText
                    uiState.translationTestMeta = "\(res.engineLabel) · \(res.elapsedMs) ms"
                    uiState.isTestingTranslation = false
                }
            } catch {
                await MainActor.run {
                    uiState.translationTestOutput = error.localizedDescription
                    uiState.isTestingTranslation = false
                }
            }
        }
    }

    /// Same roles as the full app's Models page; Lite runs only what macOS has built in.
    private var liteModelsInUse: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            ForEach(Array(ModelCapability.allCases.enumerated()), id: \.element) { index, capability in
                if index > 0 { GroupDivider() }
                Label(capability.localizedTitle(lang), systemImage: capability.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(capability.roles) { role in
                    SettingsRow(role.localizedTitle(lang)) {
                        if let system = ModelCatalog.systemEntry(for: role) {
                            HStack(spacing: DS.Space.s) {
                                Text(system.localizedName(lang)).font(.callout)
                                TagLabel(system.runtime.tagTitle(lang), color: .green)
                                if system.id == ModelCatalog.appleTranslationID {
                                    Button(t("系统设置…", "System Settings…")) {
                                        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }
                                    .controlSize(.small)
                                }
                            }
                        } else {
                            TagLabel(role.isComingSoon ? t("即将推出", "Coming soon") : t("完整版可用", "In the full app"))
                        }
                    }
                }
            }
        }
    }

    private func card<Content: View>(title: String, subtitle: String? = nil, info: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        SettingsCard(title, subtitle: subtitle, info: info, content: content)
    }

    private func card<Content: View, Accessory: View>(
        title: String, subtitle: String? = nil, info: String? = nil,
        @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) -> some View {
        SettingsCard(title, subtitle: subtitle, info: info, accessory: accessory, content: content)
    }
}

struct LiteOnboardingView: View {
    @Bindable var settings: AppSettings
    let setupManager: EnvironmentSetupManager
    @Bindable var uiState: LiteInteractionState
    let onFinish: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    if uiState.onboardingStepRaw == 0 {
                        PicktypeAppIconView(size: 46)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 46, height: 46)
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(uiState.onboardingStepRaw == 0
                            ? t("欢迎使用 Picktype Lite", "Welcome to Picktype Lite")
                            : t("系统权限与持久化签名", "Permissions & Persistent Signing"))
                            .font(.title3.weight(.bold))
                        Text(uiState.onboardingStepRaw == 0
                            ? t("专为 Intel macOS 26 打造的超轻量即时截图 OCR + 翻译工具。", "Ultra-lightweight instant screenshot OCR & translation built for Intel macOS 26.")
                            : t("授予录屏权限即可使用快捷键截图；启用本机持久化签名可避免更新掉权限。", "Grant Screen Recording for hotkey capture and apply local signing so updates keep TCC access."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if uiState.onboardingStepRaw == 0 {
                        Picker("", selection: $settings.appLanguage) {
                            ForEach(AppLanguage.allCases) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }
                }

                if uiState.onboardingStepRaw == 0 {
                    welcomeBody
                } else {
                    permissionsBody
                }

                Spacer()
                Divider().opacity(0.3)

                HStack {
                    if uiState.onboardingStepRaw == 1 {
                        Button(t("上一步", "Back")) {
                            uiState.onboardingStepRaw = 0
                        }
                        .buttonStyle(.glass)
                    }
                    Spacer()
                    if uiState.onboardingStepRaw == 0 {
                        Button(t("下一步：权限设置", "Next: Permissions")) {
                            uiState.refreshPermissions()
                            uiState.onboardingStepRaw = 1
                        }
                        .buttonStyle(.glassProminent)
                    } else {
                        Button(t("完成并开始使用", "Finish")) {
                            settings.hasCompletedOnboarding = true
                            onFinish()
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            uiState.refreshPermissions()
        }
    }

    private var welcomeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(t("本机硬件", "Hardware")): \(uiState.hardwareProfile.summaryBadge(lang: lang))")
                .font(.caption.weight(.medium))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()

            VStack(alignment: .leading, spacing: 8) {
                Label(t("Apple Vision 即时截图 OCR（支持中/英/竖排日文）", "Instant Apple Vision Screenshot OCR (CJK / Vertical JP / EN)"), systemImage: "camera.viewfinder")
                Label(t("并排翻译：Google、微软、Apple 离线或自己的 Key", "Side-by-side translation: Google, Microsoft, Apple offline or your key"), systemImage: "character.bubble")
                Label(t("双阶段音频提示、顶部 HUD 结果气泡与可自由缩放弹窗", "Dual sound feedback, floating result HUD & resizable custom popover"), systemImage: "sparkles")
            }
            .font(.callout)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    private var permissionsBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: uiState.screenRecordingGranted ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                    .font(.title3)
                    .foregroundStyle(uiState.screenRecordingGranted ? Color.green : Color.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("屏幕录制权限（必需）", "Screen Recording Permission (Required)"))
                        .font(.callout.weight(.semibold))
                    Text(uiState.screenRecordingGranted
                        ? t("已授权", "Granted")
                        : t("未授权，请点击申请并在系统设置勾选 Picktype Lite。", "Required for global screenshot OCR."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !uiState.screenRecordingGranted {
                    Button(t("立即申请", "Request")) {
                        _ = EnvironmentSetupManager.requestScreenRecordingAccess()
                        uiState.refreshPermissions()
                    }
                    .buttonStyle(.glassProminent)
                    Button(t("系统设置", "Settings")) {
                        EnvironmentSetupManager.openScreenRecordingSettings()
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(12)
            .cardSurface()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(t("本机持久化自签证书（更新不掉权限）", "Persistent Local Signature (Retain Permissions)"), systemImage: "signature")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button(t("刷新状态", "Refresh")) {
                        uiState.refreshPermissions()
                    }
                    .buttonStyle(.glass)
                }
                Text(t("先把 Picktype Lite 拖进「应用程序」，再点下面的按钮重新签名", "Move Picktype Lite to Applications, then click below to re-sign"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center, spacing: 12) {
                    Button {
                        setupManager.applyPersistentLocalSignature { _ in
                            uiState.refreshPermissions()
                        }
                    } label: {
                        Label(setupManager.isSigningApp ? t("正在签名…", "Signing…") : t("启用本机持久化签名", "Apply Persistent Local Signature"), systemImage: "checkmark.shield.fill")
                    }
                    .buttonStyle(.glass)
                    .disabled(setupManager.isSigningApp)

                    if setupManager.isSigningApp {
                        ProgressView().controlSize(.small)
                    }
                }
                if !setupManager.signingMessage.isEmpty {
                    Text(setupManager.signingMessage)
                        .font(.caption2)
                        .foregroundStyle(setupManager.signingMessage.contains("✓") ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(12)
            .cardSurface()
        }
    }
}
