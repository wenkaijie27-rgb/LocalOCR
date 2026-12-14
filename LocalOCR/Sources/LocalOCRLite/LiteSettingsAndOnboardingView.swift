import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct LiteSettingsView: View {
    @Bindable var settings: AppSettings
    let hotKeyManager: HotKeyManager
    let coordinator: LiteOCRCoordinator
    let setupManager: EnvironmentSetupManager
    let appUpdater: AppUpdateManager
    let colorPickerService: ScreenColorPickerService
    @Bindable var uiState: LiteInteractionState
    let openOnboarding: () -> Void
    let onStartColorPicker: () -> Void
    let onStartScrollCapture: () -> Void
    let onPopoverLayoutChanged: () -> Void
    let onAppearanceChanged: () -> Void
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

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "text.viewfinder")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LocalOCR Lite")
                            .font(.title3.weight(.semibold))
                        Text(t("Intel macOS 26 专用极简截图 OCR + 侧栏翻译版", "Lightweight Screenshot OCR & Live Translation for Intel macOS 26"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                card(title: t("通用、自定义快捷键与声音反馈", "General, Custom Hotkey & Sound")) {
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
                            .frame(width: 200)
                        }

                        Divider().opacity(0.22)

                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("自定义截屏快捷键", "Capture Shortcut")).font(.callout)
                                Text(t("点击录制后直接按下任意 ⌘/⌥/⌃ 组合键", "Click Record and press any ⌘/⌥/⌃ combo or F-key"))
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

                        HStack(spacing: 6) {
                            Text(t("快速预设：", "Presets:"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(HotKeyPreset.allCases) { preset in
                                let isCur = settings.customHotKey == nil && settings.hotKeyPreset == preset
                                Button(preset.displayLabel) {
                                    uiState.hotKeyRecorder.stopRecording()
                                    settings.customHotKey = nil
                                    settings.hotKeyPreset = preset
                                    _ = hotKeyManager.register(action: .screenshotOCR, binding: settings.activeHotKey) {
                                        coordinator.startScreenshotOCR()
                                    }
                                }
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .buttonStyle(.bordered)
                                .tint(isCur ? .accentColor : .secondary)
                                .controlSize(.mini)
                            }
                            Spacer()
                        }

                        Divider().opacity(0.22)

                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("屏幕取色器快捷键", "Color Picker Shortcut")).font(.callout)
                                Text(t("系统像素放大镜取色并立即复制色号", "System loupe eyedropper with auto-copy"))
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

                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("滚动长截屏快捷键", "Scroll Capture Shortcut")).font(.callout)
                                Text(t("滚动长图拼接、裁切、阴影与多格式导出", "Live stitch, drop shadow, crop & image/PDF export"))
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
                            Toggle(t("截屏快门声 + 识别完成提示音", "Play shutter sound on capture & chime on OCR completion"), isOn: $settings.playSound)
                                .font(.callout)
                            Spacer()
                            Button(t("试听快门", "Shutter")) {
                                SoundFeedbackService.shared.play(.captureShutter, enabled: true)
                            }
                            .controlSize(.small)
                            Button(t("试听完成", "Complete")) {
                                SoundFeedbackService.shared.play(.ocrComplete, enabled: true)
                            }
                            .controlSize(.small)
                        }

                        Divider().opacity(0.22)

                        HStack {
                            Text(t("Vision 计算设备", "Vision Compute")).font(.callout)
                            Spacer()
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

                card(title: t("屏幕取色器 & 滚动长截屏（无模型原生支持）", "Color Picker & Scrolling Screenshot (Zero-Model Native)")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(t("默认色号复制格式", "Default Color Format")).font(.callout)
                            Spacer()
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

                        Divider().opacity(0.22)

                        Toggle(t("长截屏默认添加 macOS 原生窗口阴影（按住 ⌥ 点完成可单次去除）", "Add macOS drop shadow to scroll captures (Hold ⌥ on Done to skip)"), isOn: $settings.scrollCaptureIncludeShadow)
                            .font(.caption)

                        HStack(spacing: 8) {
                            Text(t("保存目录", "Save Folder")).font(.callout)
                            TextField(t("长图导出路径", "Scroll export folder"), text: $settings.scrollCaptureOutputDir)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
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
                            Button(t("测试长截屏", "Scroll Capture")) {
                                onStartScrollCapture()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                card(title: t("界面与外观、悬停动效 & 状态栏弹窗工作室（控制中心网格 · 拖拽磁吸与右下角拉伸）", "Interface Appearance, Hover Effects & Control Center Popover Studio")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(t("外观主题", "Appearance Mode")).font(.callout)
                            Spacer()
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
                            .frame(width: 260)
                        }

                        HStack {
                            Text(t("按钮悬停动效", "Hover Style")).font(.callout)
                            Spacer()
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
                            .frame(width: 310)
                        }

                        HStack(spacing: 10) {
                            AppleTVParallaxButton(
                                id: "lite-preview-accent",
                                store: uiState.appearancePreviewParallax,
                                maxTiltDegrees: 6.5,
                                maxOffset: 5.5,
                                cornerRadius: 12,
                                accentGlow: .accentColor,
                                action: {}
                            ) { parallax, hovered in
                                HStack(spacing: 6) {
                                    Image(systemName: "text.viewfinder")
                                        .font(.system(size: 14, weight: .bold))
                                        .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                    Text(t("强调按钮动效预览", "Accent Hover Preview"))
                                        .font(.caption.weight(.bold))
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.accentColor.opacity(hovered ? 0.96 : 0.86), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .frame(height: 44)

                            AppleTVParallaxSurface(
                                id: "lite-preview-glass",
                                store: uiState.appearancePreviewParallax,
                                maxTiltDegrees: 6.5,
                                maxOffset: 5.5,
                                cornerRadius: 12,
                                accentGlow: .cyan
                            ) { parallax, hovered in
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                    Text(t("滑过测试丝滑复位", "Zero-Stuck Hover Test"))
                                        .font(.caption.weight(.medium))
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.primary.opacity(hovered ? 0.10 : 0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .frame(height: 44)
                        }

                        Divider().opacity(0.22)

                        HStack(spacing: 6) {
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
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                            VStack(alignment: .leading, spacing: 6) {
                                Text(t("组件库 (拖入左侧 · 角落拉伸)", "Widgets (Drag / Stretch)"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(PopoverWidgetID.liteAvailableWidgets) { widget in
                                    let added = settings.litePopoverWidgets.contains(widget)
                                    let curSpan = settings.widgetSpan(for: widget, isLite: true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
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
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(7)
                                    .background(Color.primary.opacity(added ? 0.05 : 0.025), in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(RoundedRectangle(cornerRadius: 8))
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

                card(title: t("侧栏即时翻译引擎（零本地大模型）", "Side-by-Side Translation Engine")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(t("默认翻译引擎", "Engine")).font(.callout)
                            Spacer()
                            Picker("", selection: activeLiteEngine) {
                                ForEach(LiteTranslationEngine.allCases) { eng in
                                    Text(eng.localizedName(lang)).tag(eng)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        HStack {
                            Text(t("目标语言", "Target Language")).font(.callout)
                            Spacer()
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

                        Toggle(t("截屏后自动翻译并显示侧栏对比", "Auto-translate after capture"), isOn: $settings.autoTranslateScreenshot)
                            .font(.caption)

                        Toggle(t("自动将译文写入剪贴板", "Copy translation to clipboard instead of source"), isOn: $settings.copyTranslationToClipboard)
                            .font(.caption)

                        if settings.translationEngine == .customAPI {
                            Divider().opacity(0.25)
                            TextField("Base URL (https://api.deepseek.com/v1)", text: $settings.customAPIBaseURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            TextField(t("模型名称", "Model ID"), text: $settings.customAPIModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            HStack(spacing: 6) {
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

                        Divider().opacity(0.22)

                        HStack(spacing: 8) {
                            TextField(t("测试翻译文本", "Test translation text"), text: Binding(
                                get: { uiState.translationTestInput },
                                set: { uiState.translationTestInput = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)

                            Button(uiState.isTestingTranslation ? t("翻译中…", "Running…") : t("测试", "Test")) {
                                runTranslationTest()
                            }
                            .controlSize(.small)
                            .disabled(uiState.isTestingTranslation)
                        }

                        if !uiState.translationTestOutput.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(uiState.translationTestOutput).font(.caption).textSelection(.enabled)
                                if !uiState.translationTestMeta.isEmpty {
                                    Text(uiState.translationTestMeta).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                card(title: t("本机硬件与持久化授权", "Hardware & Persistent Permissions")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(uiState.hardwareProfile.summaryBadge(lang: lang))
                            .font(.caption.weight(.medium))
                        Text(t("Lite 特别版已裁剪全部 MLX / Python / 批量 / 视频 / 漫画模块，专注极速截图识字与翻译。", "Lite Edition removes Python, MLX, batch PDF, manga, and subtitle pipelines for instant lightweight use."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button(t("打开权限与持久化签名向导", "Open Permissions & Signing Wizard")) {
                                openOnboarding()
                            }
                            .controlSize(.small)
                            Spacer()
                            Button {
                                setupManager.applyPersistentLocalSignature { _ in
                                    uiState.refreshPermissions()
                                }
                            } label: {
                                Label(setupManager.isSigningApp ? t("正在签名…", "Signing…") : t("一键本机持久化重签", "Apply Persistent Local Sign"), systemImage: "checkmark.shield.fill")
                            }
                            .controlSize(.small)
                            .disabled(setupManager.isSigningApp)
                        }
                        if !setupManager.signingMessage.isEmpty {
                            Text(setupManager.signingMessage)
                                .font(.caption2)
                                .foregroundStyle(setupManager.signingMessage.contains("✓") ? Color.green : Color.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }

                card(title: t("自动检查更新与持久自签无缝升级", "Auto-Update & Persistent-Signing Seamless Upgrade")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(t("当前版本", "Current Version")).font(.callout)
                            Text(appUpdater.currentVersionBadge)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                            Spacer()
                            Button(t("立即检查更新", "Check Now")) {
                                appUpdater.checkForUpdates(settings: settings, userInitiated: true)
                            }
                            .controlSize(.small)
                            .disabled(appUpdater.state.isBusy)
                        }

                        Toggle(t("启动时自动检查 GitHub Releases 最新版本", "Automatically check GitHub Releases"), isOn: $settings.autoCheckAppUpdates)
                            .font(.callout)

                        Toggle(t("发现新版本时自动下载、去除隔离并执行本机持久证书重签", "Auto-download & persistent re-sign updates silently"), isOn: $settings.autoDownloadAppUpdates)
                            .font(.caption)
                            .disabled(!settings.autoCheckAppUpdates)

                        switch appUpdater.state {
                        case .idle:
                            EmptyView()
                        case .checking:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(t("正在检查最新版…", "Checking GitHub Releases…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        case .upToDate(let ver):
                            Text(t("当前 v\(ver) 已是最新版本 ✓", "v\(ver) is up to date ✓"))
                                .font(.caption)
                                .foregroundStyle(.green)
                        case .available(let rel):
                            HStack(spacing: 8) {
                                Text(t("发现新版 \(rel.tagName) (\(rel.formattedSize))", "Available: \(rel.tagName) (\(rel.formattedSize))"))
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Button(t("跳过", "Skip")) {
                                    appUpdater.skipVersion(rel.tagName, settings: settings)
                                }
                                .controlSize(.mini)
                                Button(t("下载并无缝升级", "Download & Upgrade")) {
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
                                Text(t("正在为 \(rel.tagName) 去隔离并用本机持久证书重签…", "Clearing quarantine & re-signing \(rel.tagName)…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        case .readyToRestart(let rel, _):
                            HStack(spacing: 8) {
                                Text(t("\(rel.tagName) 已签名就绪，重启即完成升级（保留权限与设置）", "\(rel.tagName) ready to restart with permissions preserved"))
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Spacer()
                                Button(t("立即重启完成升级", "Restart & Update")) {
                                    appUpdater.installAndRelaunch()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        case .failed(let msg):
                            Text(msg).font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }

                card(title: t("设置备份导出与换机恢复", "Settings Backup Export & Restore")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(t("支持导出现有快捷键、外观、弹窗网格与翻译设置（自动排除 Keychain API Key），换机一键还原。", "Export shortcuts, appearance, popover grid, and translation preferences (API keys excluded)."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button(t("导出设置备份…", "Export Backup…")) {
                                exportLiteBackup()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button(t("从备份导入恢复…", "Import Backup…")) {
                                importLiteBackup()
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
        }
        .macOSScrollGutter(leading: 20, trailing: 22, top: 20, bottom: 20, indicatorTrailing: 4, indicatorVertical: 8)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .onAppear {
            if uiState.draftLiteWidgets.isEmpty {
                uiState.draftLiteWidgets = settings.litePopoverWidgets
            }
        }
    }

    private func exportLiteBackup() {
        uiState.backupStatusMessage = nil
        uiState.backupErrorMessage = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "LocalOCRLite-Settings-Backup.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try settings.exportBackupData(
                edition: "LocalOCR Lite",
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
            let res = try settings.importBackupData(data, glossaryStore: nil)
            uiState.backupStatusMessage = res.summaryText(lang: lang) + " ✓"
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

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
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
}

struct LiteOnboardingView: View {
    @Bindable var settings: AppSettings
    let setupManager: EnvironmentSetupManager
    @Bindable var uiState: LiteInteractionState
    let onFinish: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 46, height: 46)
                        Image(systemName: uiState.onboardingStepRaw == 0 ? "text.viewfinder" : "lock.shield.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(uiState.onboardingStepRaw == 0
                            ? t("欢迎使用 LocalOCR Lite", "Welcome to LocalOCR Lite")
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
            .padding(22)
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
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Label(t("Apple Vision 即时截图 OCR（支持中/英/竖排日文）", "Instant Apple Vision Screenshot OCR (CJK / Vertical JP / EN)"), systemImage: "camera.viewfinder")
                Label(t("侧栏双栏对照翻译：Google / Microsoft / Apple 离线 / BYOK", "Live Split Translation: Google / Microsoft / Apple / BYOK"), systemImage: "character.bubble")
                Label(t("双阶段音频提示、顶部 HUD 结果气泡与可自由缩放弹窗", "Dual sound feedback, floating result HUD & resizable custom popover"), systemImage: "sparkles")
            }
            .font(.callout)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var permissionsBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: uiState.screenRecordingGranted ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                    .font(.title3)
                    .foregroundStyle(uiState.screenRecordingGranted ? Color.green : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("屏幕录制权限（必需）", "Screen Recording Permission (Required)"))
                        .font(.callout.weight(.semibold))
                    Text(uiState.screenRecordingGranted
                        ? t("已授权", "Granted")
                        : t("未授权，请点击申请并在系统设置勾选 LocalOCR Lite。", "Required for global screenshot OCR."))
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
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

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
                Text(t("请将 LocalOCR Lite.app 拖入「应用程序」文件夹后点击下方按钮，在本机钥匙串生成持久证书并重签应用。", "Move LocalOCR Lite.app to /Applications, then click below to create a persistent Keychain cert and re-sign the app."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center, spacing: 10) {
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
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
