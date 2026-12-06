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

    func localizedShortTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .welcome: L10n.t("1. 欢迎", "1. Welcome", lang)
        case .environment: L10n.t("2. 运行环境", "2. Runtime", lang)
        case .ocrModels: L10n.t("3. OCR 模型", "3. OCR Models", lang)
        case .translationAndManga: L10n.t("4. 翻译/漫画", "4. MT & Manga", lang)
        case .subtitleModels: L10n.t("5. 视频字幕", "5. Subtitles", lang)
        case .permissions: L10n.t("6. 系统权限", "6. Permissions", lang)
        }
    }

    func localizedHeadline(_ lang: AppLanguage) -> String {
        switch self {
        case .welcome: L10n.t("欢迎使用 LocalOCR", "Welcome to LocalOCR", lang)
        case .environment: L10n.t("一键配置本地 AI 运行环境", "One-Click Local AI Runtime Setup", lang)
        case .ocrModels: L10n.t("选择高精度文档 OCR 模型（可跳过）", "Select Document OCR Models (Optional)", lang)
        case .translationAndManga: L10n.t("选择本地翻译与漫画视觉模型（可跳过）", "Select Local MT & Manga Models (Optional)", lang)
        case .subtitleModels: L10n.t("配置视频生成字幕引擎与模型（可跳过）", "Setup Video Subtitle Engine & Models (Optional)", lang)
        case .permissions: L10n.t("系统权限与更新持久化授权", "Permissions & Persistent Local Signing", lang)
        }
    }

    func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .welcome:
            L10n.t(
                "全能 Apple Silicon 本地文档识别、漫画原位精翻与双语字幕工作站，无需任何命令行操作。",
                "All-in-one Apple Silicon document OCR, manga translation, and bilingual subtitle workstation — zero CLI required.",
                lang
            )
        case .environment:
            L10n.t(
                "自动同步内置原生引擎并通过独立 uv 构建 Python + MLX 环境；若遇到网络波动将自动切换国内镜像并自愈修复。",
                "Syncs bundled native tools and provisions an isolated Python + MLX environment via standalone uv with automatic self-healing.",
                lang
            )
        case .ocrModels:
            L10n.t(
                "内置 Apple Vision 已可秒识纯文本；如需识别复杂表格、公式或生成双层 PDF，建议下载默认推荐组合。",
                "Built-in Apple Vision handles plain text instantly; download the recommended VLM & layout models for tables, math, and PDFs.",
                lang
            )
        case .translationAndManga:
            L10n.t(
                "内置 Google/Bing 免密钥翻译与自定义 API；下载本地精翻与 CoreML 漫画视觉模型后可完全离线精翻漫画面板。",
                "Built-in Google/Bing & BYOK work immediately; download local MLX MT and CoreML manga models for 100% offline manga translation.",
                lang
            )
        case .subtitleModels:
            L10n.t(
                "仅当您需要将视频/音频直接转录为双语字幕时才需安装此项；不需要可直接跳过。",
                "Only needed if you transcribe video/audio into bilingual subtitles locally; skip otherwise.",
                lang
            )
        case .permissions:
            L10n.t(
                "授予「屏幕录制」权限即可全局快捷键截屏识别；启用本机持久化签名后，未来覆盖更新无需重复授权。",
                "Grant Screen Recording for hotkey screenshot OCR; enable persistent local signing so future updates retain permissions.",
                lang
            )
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

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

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
                .macOSInnerTextScrollGutter(leading: 0, trailing: 14)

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
                        Text(step.localizedShortTitle(lang))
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
                HStack {
                    Text(currentStep.localizedHeadline(lang))
                        .font(.title3.weight(.bold))
                    Spacer()
                    if currentStep == .welcome {
                        Picker("", selection: $settings.appLanguage) {
                            ForEach(AppLanguage.allCases) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 165)
                    }
                }
                Text(currentStep.localizedSubtitle(lang))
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
                Text("\(t("本机硬件", "Hardware")): \(uiState.hardwareProfile.summaryBadge(lang: lang))")
                    .font(.caption.weight(.medium))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                featureCard(
                    icon: "camera.viewfinder",
                    color: .cyan,
                    title: t("极速截图识字 + 即时翻译", "Instant Capture OCR + Live Translation"),
                    detail: t("内置 Apple Vision 毫秒级提取文字，弹窗侧边直接对照翻译，可一键将译文放入剪贴板。", "Built-in Apple Vision extracts text in ms with instant side-by-side translation and auto-copy.")
                )
                featureCard(
                    icon: "doc.richtext.fill",
                    color: .blue,
                    title: t("批量文档与双层可检索 PDF", "Batch Docs & Dual-Layer PDFs"),
                    detail: t("复杂表格、数学公式自动路由至 MLX 视觉大模型，保留原画质导出透明文字层 PDF 与 Word。", "Tables and math escalate to MLX VLMs while exporting lossless searchable PDF and Word files.")
                )
                featureCard(
                    icon: "paintpalette.fill",
                    color: .orange,
                    title: t("漫画原位精翻引擎 2.0", "Manga Translation Engine 2.0"),
                    detail: t("GPU/ANE 气泡实例分割 + LaMa 无损修补 + 竖排嵌字与拟声词旁注，输出高清 PDF / CBZ。", "GPU/ANE bubble detection, CoreML LaMa inpainting, and vertical/side-note typesetting to PDF/CBZ.")
                )
                featureCard(
                    icon: "film.stack.fill",
                    color: .purple,
                    title: t("视频字幕与局域网共享", "Video Subtitles & LAN Workspace"),
                    detail: t("按需启用 Whisper 本地转录生成双语字幕，并支持手机/浏览器访问本机算力。", "Optional local Whisper bilingual subtitle generation plus zero-login Wi-Fi web access.")
                )
            }

            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.yellow)
                Text(t("接下来只需跟着向导点击几下：自动配置 AI 运行环境 → 按需挑选你要用的功能模型（可随时跳过）→ 授予录屏权限。", "Follow the wizard: auto-setup AI runtime → pick optional models you need (skippable) → grant Screen Recording."))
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
                    title: t("内置后端脚本与原生 Swift PDF/OCR 工具", "Bundled Scripts & Native Swift PDF/OCR Tools"),
                    ok: health.runtimeSynced && health.helpersReady,
                    detail: "vision-ocr (PDFKit) / searchable-pdf / translated-pdf"
                )
                envStatusRow(
                    title: t("独立 Python 3.12 虚拟环境 (.venv)", "Isolated Python 3.12 Virtual Env (.venv)"),
                    ok: health.pythonReady,
                    detail: t("通过轻量级 uv 自动部署，无需手动安装 Homebrew 或配置全局 Python", "Provisioned via standalone uv without touching system Python")
                )
                envStatusRow(
                    title: t("MLX GPU & CoreML 推理核心依赖", "MLX GPU & CoreML Core Dependencies"),
                    ok: health.mlxReady,
                    detail: "mlx · mlx-lm · mlx-vlm · onnxruntime · fastapi"
                )
            }
            .padding(12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Toggle(t("中国大陆网络优化（使用清华 PyPI 与国内下载镜像）", "China Network Mirror (Tsinghua PyPI & hf-mirror)"), isOn: $settings.useHFMirror)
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
                        (health.pythonReady && health.mlxReady)
                            ? t("重新校验 / 修复环境", "Verify / Repair Runtime")
                            : t("一键自动配置环境", "Auto-Setup Runtime"),
                        systemImage: (health.pythonReady && health.mlxReady) ? "arrow.clockwise.circle.fill" : "wand.and.stars"
                    )
                }
                .buttonStyle(.glassProminent)
                .disabled(setupManager.isWorking)

                if setupManager.isWorking {
                    Button(t("取消", "Cancel")) {
                        setupManager.cancel()
                    }
                    .buttonStyle(.glass)
                }

                Spacer()

                Button(uiState.onboardingShowSetupLogs ? t("收起详细日志", "Hide Logs") : t("查看实时日志", "View Logs")) {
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
                            Label(t("一键自动诊断修复并重试", "Auto-Diagnose & Retry"), systemImage: "wrench.and.screwdriver.fill")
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
                .macOSInnerTextScrollGutter()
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
            Text(ok ? t("就绪", "Ready") : t("待配置", "Pending"))
                .font(.caption.weight(.medium))
                .foregroundStyle(ok ? Color.green : Color.secondary)
        }
    }

    private var ocrModelsStepBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ocrCatalogItems) { item in
                selectableModelRow(item, selection: $uiState.selectedOnboardingRepos)
            }

            Toggle(t("使用国内镜像加速下载 (hf-mirror.com)", "Use China Mirror (hf-mirror.com)"), isOn: $settings.useHFMirror)
                .font(.callout)

            downloadProgressBox

            HStack {
                if downloadManager.isDownloading {
                    Button(t("取消下载", "Cancel")) { downloadManager.cancel() }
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
                        Label(t("下载所选 OCR 模型 (\(missingSelectedOCRRepos.count))", "Download Selected OCR Models (\(missingSelectedOCRRepos.count))"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!health.pythonReady)
                }
                if !health.pythonReady && !missingSelectedOCRRepos.isEmpty {
                    Text(t("提示：请先在上一步完成 Python 环境配置", "Tip: Complete the Python runtime setup step first"))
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
                Text(t("Google / Bing 免密钥在线翻译及自定义 API 无需下载模型即可直接启用；勾选下方推荐项可解锁完全离线精翻与漫画无损去字。", "Google/Bing & BYOK work without weights; check items below for offline local MT & CoreML manga inpainting."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            ForEach(translationAndMangaCatalogItems) { item in
                selectableModelRow(item, selection: $uiState.selectedTranslationAndMangaRepos)
            }

            Toggle(t("使用国内镜像加速下载 (hf-mirror.com)", "Use China Mirror (hf-mirror.com)"), isOn: $settings.useHFMirror)
                .font(.callout)

            downloadProgressBox

            HStack {
                if downloadManager.isDownloading {
                    Button(t("取消下载", "Cancel")) { downloadManager.cancel() }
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
                        Label(t("下载所选翻译/漫画模型 (\(missingSelectedTranslationMangaRepos.count))", "Download Selected MT/Manga Models (\(missingSelectedTranslationMangaRepos.count))"), systemImage: "arrow.down.circle.fill")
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
                    title: t("FFmpeg 音轨提取工具", "FFmpeg Audio Extractor"),
                    ok: health.ffmpegReady,
                    detail: t("用于从 MP4/MOV/MKV 视频中高速抽取 16kHz 音频流", "Extracts 16kHz audio tracks from MP4/MOV/MKV videos")
                )
                envStatusRow(
                    title: t("whisper-cli 本地推理引擎", "whisper-cli Local Inference Engine"),
                    ok: health.whisperReady,
                    detail: t("支持 Metal GPU + Apple Neural Engine 协同加速", "Metal GPU + Apple Neural Engine accelerated")
                )
                envStatusRow(
                    title: t("Whisper large-v3-turbo-q5_0 模型 (~547 MB)", "Whisper large-v3-turbo-q5_0 (~547 MB)"),
                    ok: health.whisperModelReady,
                    detail: t("含 CoreML ANE 编码器加速包，支持中英日等多语种精准时间轴", "Includes CoreML ANE encoder for accurate multilingual timestamps")
                )
            }
            .padding(12)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Toggle(t("使用国内镜像加速下载 Whisper 模型 (hf-mirror.com)", "Use China Mirror for Whisper (hf-mirror.com)"), isOn: $settings.useHFMirror)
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
                            ? t("字幕组件已全部就绪 ✓", "Subtitle Stack Ready ✓")
                            : t("一键安装字幕引擎与模型", "Install Subtitle Engine & Models"),
                        systemImage: "arrow.down.circle.fill"
                    )
                }
                .buttonStyle(.glassProminent)
                .disabled(setupManager.isConfiguringSubtitle)

                Text(t("若首次需自动安装 Homebrew，系统会弹窗请求输入一次 Mac 登录密码。", "May prompt once for your macOS password if Homebrew needs installing."))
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
                        Text(t("屏幕录制权限（必需 · 用于截图识字与实时翻译）", "Screen Recording Permission (Required for Capture OCR)"))
                            .font(.callout.weight(.semibold))
                        Text(health.screenRecordingGranted
                            ? t("已授权，随时可使用全局快捷键截图识别。", "Granted. Ready for hotkey screenshot OCR.")
                            : t("尚未授权。点击「立即申请」或在「系统设置 → 隐私与安全性 → 录屏与系统录音」开启 LocalOCR。", "Not granted yet. Click Request or enable LocalOCR in System Settings → Privacy & Security → Screen Recording."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !health.screenRecordingGranted {
                        HStack(spacing: 6) {
                            Button(t("立即申请", "Request")) {
                                _ = EnvironmentSetupManager.requestScreenRecordingAccess()
                                refreshHealth()
                            }
                            .buttonStyle(.glassProminent)
                            Button(t("打开系统设置", "Open Settings")) {
                                EnvironmentSetupManager.openScreenRecordingSettings()
                            }
                            .buttonStyle(.glass)
                        }
                    } else {
                        Text(t("已授权", "Granted"))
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
                        Text(t("辅助功能权限（可选 · 增强部分窗口快捷键响应）", "Accessibility Permission (Optional · Hotkey Reliability)"))
                            .font(.callout.weight(.semibold))
                        Text(health.accessibilityGranted ? t("已启用", "Enabled") : t("非强制，按需开启。", "Optional."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !health.accessibilityGranted {
                        Button(t("前往设置", "Open Settings")) {
                            EnvironmentSetupManager.openAccessibilitySettings()
                        }
                        .buttonStyle(.glass)
                    } else {
                        Text(t("已启用", "Enabled"))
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
                    Text(t("更新不掉权限：启用本机持久化签名", "Keep Permissions Across Updates: Local Persistent Signing"))
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button(t("刷新权限状态", "Refresh")) {
                        refreshHealth()
                    }
                    .buttonStyle(.glass)
                }
                Text(t("开源免费版未购买付费 Apple 开发者公证证书，macOS TCC 依赖应用签名证书识别身份。点击下方按钮会在您本机钥匙串生成持久自签证书并重签应用；若应用放在「应用程序」目录，弹窗时输入一次 Mac 密码即可。完成后今后同证书更新将尽量保留录屏权限。", "Free open-source releases use ad-hoc signing. Clicking below generates a persistent self-signed certificate in your Keychain and re-signs the app so macOS TCC preserves permissions across updates."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        setupManager.applyPersistentLocalSignature { _ in
                            refreshHealth()
                        }
                    } label: {
                        Label(t("启用本机持久化签名", "Apply Persistent Local Signature"), systemImage: "checkmark.shield.fill")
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
                        Text(item.localizedName(lang))
                            .font(.callout.weight(.semibold))
                        if item.isRecommendedDefault {
                            Text(t("推荐", "Recommended"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.tint.opacity(0.18), in: Capsule())
                        }
                    }
                    Text(item.localizedDescription(lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Text(isInstalled ? t("已安装", "Installed") : item.sizeDescription)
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
                    Label(t("上一步", "Back"), systemImage: "chevron.left")
                }
                .buttonStyle(.glass)
                .disabled(downloadManager.isDownloading || setupManager.isWorking || setupManager.isConfiguringSubtitle)
            }

            Spacer()

            if currentStep == .environment || currentStep == .ocrModels || currentStep == .translationAndManga || currentStep == .subtitleModels {
                Button(t("跳过此步", "Skip")) {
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
                    Label(t("完成并开始使用 LocalOCR", "Finish & Launch LocalOCR"), systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.glassProminent)
            } else {
                Button {
                    if let next = OnboardingStep(rawValue: currentStep.rawValue + 1) {
                        setStep(next)
                        refreshHealth()
                    }
                } label: {
                    Label(
                        currentStep == .welcome ? t("开始配置", "Get Started") : t("下一步", "Next"),
                        systemImage: "chevron.right"
                    )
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
