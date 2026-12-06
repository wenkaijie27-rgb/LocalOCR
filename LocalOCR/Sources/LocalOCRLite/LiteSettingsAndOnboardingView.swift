import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct LiteSettingsView: View {
    @Bindable var settings: AppSettings
    let hotKeyManager: HotKeyManager
    let coordinator: LiteOCRCoordinator
    let setupManager: EnvironmentSetupManager
    @Bindable var uiState: LiteInteractionState
    let openOnboarding: () -> Void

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
                                onRestoreExisting: {
                                    _ = hotKeyManager.register(binding: settings.activeHotKey) {
                                        coordinator.startScreenshotOCR()
                                    }
                                },
                                onCommitBinding: { binding in
                                    let ok = hotKeyManager.register(binding: binding) {
                                        coordinator.startScreenshotOCR()
                                    }
                                    if ok {
                                        settings.customHotKey = binding
                                    } else {
                                        _ = hotKeyManager.register(binding: settings.activeHotKey) {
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
                                    _ = hotKeyManager.register(binding: settings.activeHotKey) {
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

                card(title: t("状态栏弹窗组件与尺寸自定义", "Menu Bar Popover Layout & Size")) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(t("勾选并调整菜单栏弹窗显示的模块顺序；也可直接拖拽弹窗边缘自由调节宽高。", "Toggle and reorder modules inside the menu bar popover, or drag any edge of the popover to resize."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        VStack(spacing: 6) {
                            ForEach(Array(uiState.draftLiteWidgets.enumerated()), id: \.element) { idx, widget in
                                HStack(spacing: 8) {
                                    Image(systemName: "line.3.horizontal")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Image(systemName: widget.systemImage)
                                        .foregroundStyle(.tint)
                                        .frame(width: 18)
                                    Text(widget.localizedTitle(lang))
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                    Button {
                                        guard idx > 0 else { return }
                                        uiState.draftLiteWidgets.swapAt(idx, idx - 1)
                                    } label: {
                                        Image(systemName: "chevron.up").font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(idx == 0)

                                    Button {
                                        guard idx + 1 < uiState.draftLiteWidgets.count else { return }
                                        uiState.draftLiteWidgets.swapAt(idx, idx + 1)
                                    } label: {
                                        Image(systemName: "chevron.down").font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(idx + 1 >= uiState.draftLiteWidgets.count)

                                    Button {
                                        uiState.draftLiteWidgets.removeAll { $0 == widget }
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.red.opacity(0.85))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(uiState.draftLiteWidgets.count <= 1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                                .onDrag {
                                    uiState.draggingWidget = widget
                                    return NSItemProvider(object: widget.rawValue as NSString)
                                }
                                .onDrop(of: [.plainText], delegate: LiteWidgetDropDelegate(target: widget, uiState: uiState))
                            }
                        }

                        let missing = PopoverWidgetID.liteAvailableWidgets.filter { !uiState.draftLiteWidgets.contains($0) }
                        if !missing.isEmpty {
                            HStack(spacing: 6) {
                                Text(t("可添加：", "Add:")).font(.caption2).foregroundStyle(.secondary)
                                ForEach(missing) { item in
                                    Button {
                                        uiState.draftLiteWidgets.append(item)
                                        uiState.popoverSaveNotice = nil
                                    } label: {
                                        Label(item.localizedTitle(lang), systemImage: "plus")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }

                        Divider().opacity(0.22)

                        HStack(spacing: 8) {
                            Button(t("重置默认大小", "Reset Size")) {
                                settings.litePopoverCustomWidth = 0
                                settings.litePopoverCustomHeight = 0
                                uiState.popoverSaveNotice = t("弹窗尺寸已重置 ✓", "Size reset ✓")
                            }
                            .controlSize(.small)

                            Button(t("极简模式", "Minimal")) {
                                uiState.draftLiteWidgets = [.captureHero, .translationControls, .latestResult]
                            }
                            .controlSize(.small)

                            Button(t("恢复默认", "Default")) {
                                uiState.draftLiteWidgets = PopoverWidgetID.liteDefaultWidgets
                            }
                            .controlSize(.small)

                            Spacer()

                            if let msg = uiState.popoverSaveNotice {
                                Text(msg).font(.caption2).foregroundStyle(.green)
                            }

                            Button(t("确定应用", "Apply")) {
                                let final = uiState.draftLiteWidgets.isEmpty ? [PopoverWidgetID.captureHero] : uiState.draftLiteWidgets
                                settings.litePopoverWidgets = final
                                uiState.draftLiteWidgets = final
                                uiState.popoverSaveNotice = t("已应用 ✓", "Applied ✓")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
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
            }
        }
        .macOSScrollGutter(leading: 20, trailing: 22, top: 20, bottom: 20, indicatorTrailing: 4, indicatorVertical: 8)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if uiState.draftLiteWidgets.isEmpty {
                uiState.draftLiteWidgets = settings.litePopoverWidgets
            }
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

@MainActor
private struct LiteWidgetDropDelegate: DropDelegate {
    let target: PopoverWidgetID
    let uiState: LiteInteractionState

    func validateDrop(info: DropInfo) -> Bool {
        uiState.draggingWidget != nil || info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        guard let dragged = uiState.draggingWidget, dragged != target else { return }
        if let from = uiState.draftLiteWidgets.firstIndex(of: dragged),
           let to = uiState.draftLiteWidgets.firstIndex(of: target) {
            uiState.draftLiteWidgets.move(
                fromOffsets: IndexSet(integer: from),
                toOffset: to > from ? to + 1 : to
            )
            uiState.popoverSaveNotice = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        uiState.draggingWidget = nil
        return true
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
