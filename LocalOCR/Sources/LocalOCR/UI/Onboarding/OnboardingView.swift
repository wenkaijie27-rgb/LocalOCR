import LocalOCRCore
import SwiftUI

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case environment = 1
    case ocrModels = 2
    case translationAndManga = 3
    case subtitleModels = 4
    case permissions = 5

    var id: Int { rawValue }

    var shortTitle: String {
        switch self {
        case .welcome: "1. 欢迎"
        case .environment: "2. 运行环境"
        case .ocrModels: "3. OCR 模型"
        case .translationAndManga: "4. 翻译/漫画"
        case .subtitleModels: "5. 视频字幕"
        case .permissions: "6. 系统权限"
        }
    }

    var headline: String {
        switch self {
        case .welcome: "欢迎使用 LocalOCR"
        case .environment: "一键配置本地 AI 运行环境"
        case .ocrModels: "选择高精度文档 OCR 模型（可跳过）"
        case .translationAndManga: "选择本地翻译与漫画视觉模型（可跳过）"
        case .subtitleModels: "配置视频生成字幕引擎与模型（可跳过）"
        case .permissions: "系统权限与更新持久化授权"
        }
    }

    var subtitle: String {
        switch self {
        case .welcome: "全能 Apple Silicon 本地文档识别、漫画原位精翻与双语字幕工作站，无需任何命令行操作。"
        case .environment: "自动同步内置原生引擎并通过独立 uv 构建 Python + MLX 环境；若遇到网络波动将自动切换国内镜像并自愈修复。"
        case .ocrModels: "内置 Apple Vision 已可秒识纯文本；如需识别复杂表格、公式或生成双层 PDF，建议下载默认推荐组合。"
        case .translationAndManga: "内置 Google/Bing 免密钥翻译与自定义 API；下载本地精翻与 CoreML 漫画视觉模型后可完全离线精翻漫画面板。"
        case .subtitleModels: "仅当您需要将视频/音频直接转录为双语字幕时才需安装此项；不需要可直接跳过。"
        case .permissions: "授予「屏幕录制」权限即可全局快捷键截屏识别；启用本机持久化签名后，未来覆盖更新无需重复授权。"
        }
    }

    var systemImage: String {
        switch self {
        case .welcome: "text.viewfinder"
        case .environment: "gearshape.2.fill"
        case .ocrModels: "doc.text.viewfinder"
        case .translationAndManga: "book.pages.fill"
        case .subtitleModels: "captions.bubble.fill"
        case .permissions: "lock.shield.fill"
        }
    }
}

struct OnboardingView: View {
    @Bindable var settings: AppSettings
    let downloadManager: ModelDownloadManager
    let setupManager: EnvironmentSetupManager
    @Bindable var uiState: UIInteractionState
    let onRefreshAll: () -> Void
    let onFinish: () -> Void

    private var currentStep: OnboardingStep {
        get { OnboardingStep(rawValue: uiState.onboardingStepRaw) ?? .welcome }
    }

    private func setStep(_ step: OnboardingStep) {
        uiState.onboardingStepRaw = step.rawValue
    }

    private var health: EnvironmentHealthReport {
        uiState.onboardingHealth
    }

    private var installedRepoIDs: Set<String> {
        Set(
            uiState.discoveredModels.vlmModels.map(\.id)
                + uiState.discoveredModels.layoutModels.map(\.id)
                + uiState.discoveredModels.translationModels.map(\.id)
                + uiState.discoveredModels.comicVisionModels.map(\.id)
        )
    }

    private var ocrCatalogItems: [CatalogModelItem] {
        ModelCatalog.recommendedItems.filter { $0.kind == .vlm || $0.kind == .layout }
    }

    private var missingSelectedOCRRepos: [String] {
        ocrCatalogItems
            .map(\.id)
            .filter { uiState.selectedOnboardingRepos.contains($0) && !installedRepoIDs.contains($0) }
    }

    private var translationAndMangaCatalogItems: [CatalogModelItem] {
        ModelCatalog.recommendedItems.filter { $0.kind == .translation || $0.kind == .comicVision }
    }

    private var missingSelectedTranslationMangaRepos: [String] {
        translationAndMangaCatalogItems
            .map(\.id)
            .filter { uiState.selectedTranslationAndMangaRepos.contains($0) && !installedRepoIDs.contains($0) }
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                stepperBar
                stepHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        stepContent
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                }

                Divider().opacity(0.35)
                footerBar
            }
            .padding(22)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            refreshHealth()
        }
    }

    // MARK: - Top Stepper & Header

    private var stepperBar: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases) { step in
                let isCurrent = step == currentStep
                let isDone = stepCompleteState(step)
                let isSkipped = uiState.skippedOnboardingStepsRaw.contains(step.rawValue)
                Button {
                    guard !downloadManager.isDownloading && !setupManager.isWorking && !setupManager.isConfiguringSubtitle else {
                        return
                    }
                    setStep(step)
                    refreshHealth()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isDone ? "checkmark.circle.fill" : (isSkipped ? "forward.fill" : "\(step.rawValue + 1).circle.fill"))
                            .font(.caption2)
                            .foregroundStyle(isDone ? Color.green : (isCurrent ? Color.accentColor : Color.secondary))
                        Text(step.shortTitle)
                            .font(.caption2.weight(isCurrent ? .bold : .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(
                        isCurrent ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(isCurrent ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func stepCompleteState(_ step: OnboardingStep) -> Bool {
        switch step {
        case .welcome:
            return currentStep.rawValue > 0
        case .environment:
            return health.runtimeSynced && health.helpersReady && health.pythonReady && health.mlxReady
        case .ocrModels:
            return !uiState.discoveredModels.vlmModels.isEmpty
        case .translationAndManga:
            return !uiState.discoveredModels.translationModels.isEmpty || !uiState.discoveredModels.comicVisionModels.isEmpty
        case .subtitleModels:
            return health.ffmpegReady && health.whisperReady && health.whisperModelReady
        case .permissions:
            return health.screenRecordingGranted
        }
    }

    private var stepHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [.cyan, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                Image(systemName: currentStep.systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(currentStep.headline)
                    .font(.title3.weight(.bold))
                Text(currentStep.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Step Bodies

    @ViewBuilder
    private var stepContent: some View {
        switch currentStep {
        case .welcome:
            welcomeStepBody
        case .environment:
            environmentStepBody
        case .ocrModels:
            ocrModelsStepBody
        case .translationAndManga:
            translationAndMangaStepBody
        case .subtitleModels:
            subtitleStepBody
        case .permissions:
            permissionsStepBody
        }
    }

    private var welcomeStepBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "cpu.fill")
                    .foregroundStyle(.cyan)
                Text("本机硬件：\(health.hardwareSummary.isEmpty ? EnvironmentSetupManager.readHardwareSummary() : health.hardwareSummary)")
                    .font(.caption.weight(.medium))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                featureCard(
                    icon: "camera.viewfinder",
                    color: .cyan,
                    title: "极速截图识字 + 即时翻译",
                    detail: "内置 Apple Vision 毫秒级提取文字，弹窗侧边直接对照翻译，可一键将译文放入剪贴板。"
                )
                featureCard(
                    icon: "doc.richtext.fill",
                    color: .blue,
                    title: "批量文档与双层可检索 PDF",
                    detail: "复杂表格、数学公式自动路由至 MLX 视觉大模型，保留原画质导出透明文字层 PDF 与 Word。"
                )
                featureCard(
                    icon: "paintpalette.fill",
                    color: .orange,
                    title: "漫画原位精翻引擎 2.0",
                    detail: "GPU/ANE 气泡实例分割 + LaMa 无损修补 + 竖排嵌字与拟声词旁注，输出高清 PDF / CBZ。"
                )
                featureCard(
                    icon: "film.stack.fill",
                    color: .purple,
                    title: "视频字幕与局域网共享",
                    detail: "按需启用 Whisper 本地转录生成双语字幕，并支持手机/浏览器访问本机算力。"
                )
            }

            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.yellow)
                Text("接下来只需跟着向导点击几下：自动配置 AI 运行环境 → 按需挑选你要用的功能模型（可随时跳过）→ 授予录屏权限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func featureCard(icon: String, color: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(.callout.weight(.semibold))
            }
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var environmentStepBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                envStatusRow(
                    title: "内置后端脚本与原生 Swift PDF/OCR 工具",
                    ok: health.runtimeSynced && health.helpersReady,
                    detail: "vision-ocr (含原生 PDFKit 渲染) / searchable-pdf / translated-pdf"
                )
                envStatusRow(
                    title: "独立 Python 3.12 虚拟环境 (.venv)",
                    ok: health.pythonReady,
                    detail: "通过轻量级 uv 自动部署，无需手动安装 Homebrew 或配置全局 Python"
                )
                envStatusRow(
                    title: "MLX GPU & CoreML 推理核心依赖",
                    ok: health.mlxReady,
                    detail: "mlx · mlx-lm · mlx-vlm · onnxruntime · fastapi"
                )
            }
            .padding(12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Toggle("中国大陆网络优化（使用清华 PyPI 与国内下载镜像）", isOn: $settings.useHFMirror)
                .font(.callout)

            HStack(spacing: 10) {
                Button {
                    setupManager.setupPythonEnvironment(
                        ocrBasePath: settings.ocrBasePath,
                        useChinaMirror: settings.useHFMirror
                    ) { ok in
                        refreshHealth()
                        if ok {
                            uiState.skippedOnboardingStepsRaw.remove(OnboardingStep.environment.rawValue)
                        }
                    }
                } label: {
                    Label(
                        (health.pythonReady && health.mlxReady) ? "重新校验 / 修复环境" : "一键自动配置环境",
                        systemImage: (health.pythonReady && health.mlxReady) ? "arrow.clockwise.circle.fill" : "wand.and.stars"
                    )
                }
                .buttonStyle(.glassProminent)
                .disabled(setupManager.isWorking)

                if setupManager.isWorking {
                    Button("取消") {
                        setupManager.cancel()
                    }
                    .buttonStyle(.glass)
                }

                Spacer()

                Button(uiState.onboardingShowSetupLogs ? "收起详细日志" : "查看实时日志") {
                    uiState.onboardingShowSetupLogs.toggle()
                }
                .buttonStyle(.glass)
            }

            if setupManager.isWorking || !setupManager.statusMessage.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let progress = setupManager.progress {
                        HStack {
                            ProgressView(value: progress, total: 1.0)
                                .tint(setupManager.lastError != nil ? .red : (progress >= 0.99 ? .green : .accentColor))
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(setupManager.statusMessage)
                        .font(.caption)
                        .foregroundStyle(setupManager.lastError != nil ? Color.red : Color.secondary)
                }
                .padding(10)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let diag = setupManager.diagnostic {
                VStack(alignment: .leading, spacing: 6) {
                    Label(diag.summary, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(diag.suggestion)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if diag.canAutoRepair {
                        Button {
                            if diag.suggestChinaMirror {
                                settings.useHFMirror = true
                            }
                            setupManager.repairAndRetryPythonEnvironment(
                                ocrBasePath: settings.ocrBasePath,
                                currentUseChinaMirror: settings.useHFMirror
                            ) { _ in
                                refreshHealth()
                            }
                        } label: {
                            Label("一键自动诊断修复并重试", systemImage: "wrench.and.screwdriver.fill")
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(setupManager.isWorking)
                    }
                }
                .padding(12)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }

            if uiState.onboardingShowSetupLogs && !setupManager.logLines.isEmpty {
                ScrollView {
                    Text(setupManager.logLines.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 110)
                .padding(10)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func envStatusRow(title: String, ok: Bool, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.seal.fill" : "circle.dashed")
                .foregroundStyle(ok ? Color.green : Color.secondary)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(ok ? "就绪" : "待配置")
                .font(.caption.weight(.medium))
                .foregroundStyle(ok ? Color.green : Color.secondary)
        }
    }

    private var ocrModelsStepBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ocrCatalogItems) { item in
                selectableModelRow(item, selection: $uiState.selectedOnboardingRepos)
            }

            Toggle("使用国内镜像加速下载 (hf-mirror.com)", isOn: $settings.useHFMirror)
                .font(.callout)

            downloadProgressBox

            HStack {
                if downloadManager.isDownloading {
                    Button("取消下载") { downloadManager.cancel() }
                        .buttonStyle(.glass)
                } else if !missingSelectedOCRRepos.isEmpty {
                    Button {
                        downloadManager.download(
                            repoIDs: missingSelectedOCRRepos,
                            ocrBasePath: settings.ocrBasePath,
                            useMirror: settings.useHFMirror
                        ) {
                            onRefreshAll()
                            refreshHealth()
                        }
                    } label: {
                        Label("下载所选 OCR 模型 (\(missingSelectedOCRRepos.count))", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!health.pythonReady)
                }
                if !health.pythonReady && !missingSelectedOCRRepos.isEmpty {
                    Text("提示：请先在上一步完成 Python 环境配置")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var translationAndMangaStepBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.cyan)
                Text("Google / Bing 免密钥在线翻译及自定义 API 无需下载模型即可直接启用；勾选下方推荐项可解锁完全离线精翻与漫画无损去字。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            ForEach(translationAndMangaCatalogItems) { item in
                selectableModelRow(item, selection: $uiState.selectedTranslationAndMangaRepos)
            }

            Toggle("使用国内镜像加速下载 (hf-mirror.com)", isOn: $settings.useHFMirror)
                .font(.callout)

            downloadProgressBox

            HStack {
                if downloadManager.isDownloading {
                    Button("取消下载") { downloadManager.cancel() }
                        .buttonStyle(.glass)
                } else if !missingSelectedTranslationMangaRepos.isEmpty {
                    Button {
                        downloadManager.download(
                            repoIDs: missingSelectedTranslationMangaRepos,
                            ocrBasePath: settings.ocrBasePath,
                            useMirror: settings.useHFMirror
                        ) {
                            onRefreshAll()
                            refreshHealth()
                        }
                    } label: {
                        Label("下载所选翻译/漫画模型 (\(missingSelectedTranslationMangaRepos.count))", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!health.pythonReady)
                }
            }
        }
    }

    private var subtitleStepBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                envStatusRow(
                    title: "FFmpeg 音轨提取工具",
                    ok: health.ffmpegReady,
                    detail: "用于从 MP4/MOV/MKV 视频中高速抽取 16kHz 音频流"
                )
                envStatusRow(
                    title: "whisper-cli 本地推理引擎",
                    ok: health.whisperReady,
                    detail: "支持 Metal GPU + Apple Neural Engine 协同加速"
                )
                envStatusRow(
                    title: "Whisper large-v3-turbo-q5_0 模型 (~547 MB)",
                    ok: health.whisperModelReady,
                    detail: "含 CoreML ANE 编码器加速包，支持中英日等多语种精准时间轴"
                )
            }
            .padding(12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Toggle("使用国内镜像加速下载 Whisper 模型 (hf-mirror.com)", isOn: $settings.useHFMirror)
                .font(.callout)

            HStack(spacing: 10) {
                Button {
                    setupManager.setupSubtitleEngineAndModel(
                        transcribeBasePath: settings.transcribeBasePath,
                        useMirror: settings.useHFMirror
                    ) { _ in
                        onRefreshAll()
                        refreshHealth()
                    }
                } label: {
                    Label(
                        (health.ffmpegReady && health.whisperReady && health.whisperModelReady)
                            ? "字幕组件已全部就绪 ✓"
                            : "一键安装字幕引擎与模型",
                        systemImage: "arrow.down.circle.fill"
                    )
                }
                .buttonStyle(.glassProminent)
                .disabled(setupManager.isConfiguringSubtitle)

                Text("若首次需自动安装 Homebrew，系统会弹窗请求输入一次 Mac 登录密码。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if setupManager.isConfiguringSubtitle || !setupManager.subtitleStatusMessage.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let p = setupManager.subtitleProgress {
                        HStack {
                            ProgressView(value: p, total: 1.0)
                                .tint(setupManager.subtitleError != nil ? .red : (p >= 0.99 ? .green : .accentColor))
                            Text("\(Int((p * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(setupManager.subtitleStatusMessage)
                        .font(.caption)
                        .foregroundStyle(setupManager.subtitleError != nil ? Color.red : Color.secondary)
                }
                .padding(10)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var permissionsStepBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: health.screenRecordingGranted ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(health.screenRecordingGranted ? Color.green : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("屏幕录制权限（必需 · 用于截图识字与实时翻译）")
                            .font(.callout.weight(.semibold))
                        Text(health.screenRecordingGranted ? "已授权，随时可使用全局快捷键截图识别。" : "尚未授权。点击「立即申请」或在「系统设置 → 隐私与安全性 → 录屏与系统录音」开启 LocalOCR。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !health.screenRecordingGranted {
                        HStack(spacing: 6) {
                            Button("立即申请") {
                                _ = EnvironmentSetupManager.requestScreenRecordingAccess()
                                refreshHealth()
                            }
                            .buttonStyle(.glassProminent)
                            Button("打开系统设置") {
                                EnvironmentSetupManager.openScreenRecordingSettings()
                            }
                            .buttonStyle(.glass)
                        }
                    } else {
                        Text("已授权")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.green)
                    }
                }

                Divider().opacity(0.3)

                HStack(spacing: 10) {
                    Image(systemName: health.accessibilityGranted ? "checkmark.seal.fill" : "hand.raised.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(health.accessibilityGranted ? Color.green : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("辅助功能权限（可选 · 增强部分窗口快捷键响应）")
                            .font(.callout.weight(.semibold))
                        Text(health.accessibilityGranted ? "已启用" : "非强制，按需开启。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !health.accessibilityGranted {
                        Button("前往设置") {
                            EnvironmentSetupManager.openAccessibilitySettings()
                        }
                        .buttonStyle(.glass)
                    } else {
                        Text("已启用")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "signature")
                        .foregroundStyle(.cyan)
                    Text("更新不掉权限：启用本机持久化签名")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button("刷新权限状态") {
                        refreshHealth()
                    }
                    .buttonStyle(.glass)
                }
                Text("开源免费版未购买付费 Apple 开发者公证证书，macOS TCC 依赖应用签名证书识别身份。点击下方按钮会在您本机钥匙串生成持久自签证书并重签应用；若应用放在「应用程序」目录，弹窗时输入一次 Mac 密码即可。完成后今后本地构建或同证书更新将尽量保留录屏权限。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        setupManager.applyPersistentLocalSignature { _ in
                            refreshHealth()
                        }
                    } label: {
                        Label("启用本机持久化签名", systemImage: "checkmark.shield.fill")
                    }
                    .buttonStyle(.glass)
                    .disabled(setupManager.isSigningApp)

                    if !setupManager.signingMessage.isEmpty {
                        Text(setupManager.signingMessage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Shared Rows & Progress

    private func selectableModelRow(_ item: CatalogModelItem, selection: Binding<Set<String>>) -> some View {
        let isInstalled = installedRepoIDs.contains(item.id)
        let isSelected = selection.wrappedValue.contains(item.id)

        return Button {
            guard !isInstalled && !downloadManager.isDownloading else { return }
            if isSelected {
                selection.wrappedValue.remove(item.id)
            } else {
                selection.wrappedValue.insert(item.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isInstalled ? "checkmark.seal.fill" : (isSelected ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 16))
                    .foregroundStyle(isInstalled ? Color.green : (isSelected ? Color.accentColor : Color.secondary))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.callout.weight(.semibold))
                        if item.isRecommendedDefault {
                            Text("推荐")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.tint.opacity(0.18), in: Capsule())
                        }
                    }
                    Text(item.description)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Text(isInstalled ? "已安装" : item.sizeDescription)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isInstalled ? Color.green : Color.secondary)
            }
            .padding(11)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var downloadProgressBox: some View {
        if downloadManager.isDownloading || !downloadManager.statusMessage.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let progress = downloadManager.progress {
                    HStack {
                        ProgressView(value: progress, total: 1.0)
                            .tint(progress >= 0.99 ? .green : .accentColor)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(downloadManager.statusMessage)
                    .font(.caption)
                    .foregroundStyle(downloadManager.lastError != nil ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
            .padding(10)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: - Footer Navigation

    private var footerBar: some View {
        HStack {
            if currentStep != .welcome {
                Button {
                    if let prev = OnboardingStep(rawValue: currentStep.rawValue - 1) {
                        setStep(prev)
                        refreshHealth()
                    }
                } label: {
                    Label("上一步", systemImage: "chevron.left")
                }
                .buttonStyle(.glass)
                .disabled(downloadManager.isDownloading || setupManager.isWorking || setupManager.isConfiguringSubtitle)
            }

            Spacer()

            if currentStep == .environment || currentStep == .ocrModels || currentStep == .translationAndManga || currentStep == .subtitleModels {
                Button("跳过此步") {
                    uiState.skippedOnboardingStepsRaw.insert(currentStep.rawValue)
                    if let next = OnboardingStep(rawValue: currentStep.rawValue + 1) {
                        setStep(next)
                        refreshHealth()
                    }
                }
                .buttonStyle(.glass)
                .disabled(downloadManager.isDownloading || setupManager.isWorking || setupManager.isConfiguringSubtitle)
            }

            if currentStep == .permissions {
                Button {
                    settings.hasCompletedOnboarding = true
                    onFinish()
                } label: {
                    Label("完成并开始使用 LocalOCR", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.glassProminent)
            } else {
                Button {
                    if let next = OnboardingStep(rawValue: currentStep.rawValue + 1) {
                        setStep(next)
                        refreshHealth()
                    }
                } label: {
                    Label(currentStep == .welcome ? "开始配置" : "下一步", systemImage: "chevron.right")
                }
                .buttonStyle(.glassProminent)
                .disabled(downloadManager.isDownloading || setupManager.isWorking || setupManager.isConfiguringSubtitle)
            }
        }
    }

    private func refreshHealth() {
        let ocr = settings.ocrBasePath
        let trans = settings.transcribeBasePath
        Task.detached(priority: .utility) {
            let report = EnvironmentSetupManager.probeHealth(ocrBasePath: ocr, transcribeBasePath: trans)
            await MainActor.run {
                uiState.onboardingHealth = report
            }
        }
    }
}
