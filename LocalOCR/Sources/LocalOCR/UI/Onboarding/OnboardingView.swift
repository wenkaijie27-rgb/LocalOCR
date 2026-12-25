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
        case .welcome: L10n.t("欢迎使用 Picktype", "Welcome to Picktype", lang)
        case .environment: L10n.t("配置本地模型环境", "Set up local models", lang)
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
                "自带 Google / Bing 翻译，也可以填自己的 API；下载本机翻译模型和漫画模型后，漫画可以完全离线翻译。",
                "Google and Bing translation work right away, or add your own API; download an on-device translator and the comic models to translate comics fully offline.",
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
    let modelInstaller: ModelInstaller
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
        Set(uiState.installedModels.all.map(\.id))
    }

    private var ocrCatalogItems: [ModelEntry] {
        // The crop reader is an optional extra for manga, recommended on the models page, not part of first setup.
        ModelCatalog.recommendedItems.filter { $0.capability == .recognizeText && $0.role != .cropText }
    }

    private var missingSelectedOCRRepos: [ModelEntry] {
        ocrCatalogItems
            .filter { uiState.selectedOnboardingRepos.contains($0.id) && !installedRepoIDs.contains($0.id) }
    }

    private var translationAndMangaCatalogItems: [ModelEntry] {
        ModelCatalog.recommendedItems.filter { ($0.role == .translateLocal || $0.capability == .imageRepair || $0.role == .textRegions) && $0.licenseNotice == nil }
    }

    private var missingSelectedTranslationMangaRepos: [ModelEntry] {
        translationAndMangaCatalogItems
            .filter { uiState.selectedTranslationAndMangaRepos.contains($0.id) && !installedRepoIDs.contains($0.id) }
    }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                stepperBar
                stepHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        stepContent
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                .macOSInnerTextScrollGutter(leading: 0, trailing: 14)

                Divider().opacity(0.35)
                footerBar
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            refreshHealth()
        }
    }

    // MARK: - Top Stepper & Header

    private var stepperBar: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingStep.allCases) { step in
                let isCurrent = step == currentStep
                let isDone = stepCompleteState(step)
                let isSkipped = uiState.skippedOnboardingStepsRaw.contains(step.rawValue)
                Button {
                    guard !modelInstaller.isWorking && !setupManager.isWorking && !setupManager.isConfiguringSubtitle else {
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
                    .padding(.vertical, 4)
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
            return !uiState.installedModels.models(for: .fineOCR).isEmpty
        case .translationAndManga:
            return !uiState.installedModels.models(for: .translateLocal).isEmpty
                || !uiState.installedModels.models(for: .textRegions).isEmpty
                || !uiState.installedModels.models(for: .inpaint).isEmpty
        case .subtitleModels:
            return health.ffmpegReady && health.whisperReady && health.whisperModelReady
        case .permissions:
            return health.screenRecordingGranted
        }
    }

    private var stepHeader: some View {
        HStack(spacing: 16) {
            if currentStep == .welcome {
                PicktypeAppIconView(size: 52)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [.cyan, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 48, height: 48)
                    Image(systemName: currentStep.systemImage)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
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
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                featureCard(
                    icon: "camera.viewfinder",
                    color: .cyan,
                    title: t("截图识字和翻译", "Capture text and translate"),
                    detail: t("截图后马上得到文字，旁边直接显示译文，也可以复制译文。", "Text appears right after a capture, with the translation beside it, ready to copy.")
                )
                featureCard(
                    icon: "doc.richtext.fill",
                    color: .blue,
                    title: t("批量文档和可搜索 PDF", "Batch documents & searchable PDFs"),
                    detail: t("表格和公式交给本机模型识别，可导出带文字层的 PDF 和 Word。", "Tables and formulas go to a local model; export searchable PDFs and Word.")
                )
                featureCard(
                    icon: "paintpalette.fill",
                    color: .orange,
                    title: t("漫画翻译", "Manga translation"),
                    detail: t("找出气泡、擦掉原文、竖排嵌入译文并标注拟声词，输出 PDF 或 CBZ。", "Finds bubbles, erases the source, typesets the translation and notes sound effects; outputs PDF or CBZ.")
                )
                featureCard(
                    icon: "film.stack.fill",
                    color: .purple,
                    title: t("视频字幕和局域网", "Subtitles & LAN"),
                    detail: t("在本机生成双语字幕；手机和其他电脑可以用浏览器把文件交给这台 Mac 处理。", "Bilingual subtitles made on this Mac; other devices can send files to it from a browser.")
                )
            }

            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.yellow)
                Text(t("接下来：配置本地模型环境，挑选要用的模型（可跳过），再打开录屏权限。", "Next: set up local models, pick the ones you want (optional), then allow screen recording."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    private func featureCard(icon: String, color: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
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
        .cardSurface()
    }

    private var environmentStepBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                envStatusRow(
                    title: t("内置后端脚本与原生 Swift PDF/OCR 工具", "Bundled Scripts & Native Swift PDF/OCR Tools"),
                    ok: health.runtimeSynced && health.helpersReady,
                    detail: "vision-ocr (PDFKit) / searchable-pdf / translated-pdf"
                )
                envStatusRow(
                    title: t("独立 Python 3.12 虚拟环境 (.venv)", "Isolated Python 3.12 Virtual Env (.venv)"),
                    ok: health.pythonReady,
                    detail: t("自动安装，不需要 Homebrew 或自己装 Python", "Installed for you; no Homebrew or Python setup needed")
                )
                envStatusRow(
                    title: t("本地模型运行所需的组件", "Components local models need"),
                    ok: health.mlxReady,
                    detail: "mlx · mlx-lm · mlx-vlm · onnxruntime · fastapi"
                )
            }
            .padding(12)
            .cardSurface()

            Toggle(t("中国大陆网络优化（使用清华 PyPI 与国内下载镜像）", "China Network Mirror (Tsinghua PyPI & hf-mirror)"), isOn: $settings.useHFMirror)
                .font(.callout)

            HStack(spacing: 12) {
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
                            : t("开始配置", "Set up"),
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
                VStack(alignment: .leading, spacing: 8) {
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
                .padding(12)
                .cardSurface()
            }

            if let diag = setupManager.diagnostic {
                VStack(alignment: .leading, spacing: 8) {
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
                            Label(t("修复并重试", "Repair & retry"), systemImage: "wrench.and.screwdriver.fill")
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(setupManager.isWorking)
                    }
                }
                .padding(12)
                .cardSurface()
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
                .padding(12)
                .cardSurface()
            }
        }
    }

    private func envStatusRow(title: String, ok: Bool, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark.seal.fill" : "circle.dashed")
                .foregroundStyle(ok ? Color.green : Color.secondary)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 4) {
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
        VStack(alignment: .leading, spacing: 12) {
            ForEach(ocrCatalogItems) { item in
                selectableModelRow(item, selection: $uiState.selectedOnboardingRepos)
            }

            Toggle(t("使用国内镜像加速下载 (hf-mirror.com)", "Use China Mirror (hf-mirror.com)"), isOn: $settings.useHFMirror)
                .font(.callout)

            downloadProgressBox

            HStack {
                if modelInstaller.isWorking {
                    Button(t("取消下载", "Cancel")) { modelInstaller.cancel() }
                        .buttonStyle(.glass)
                } else if !missingSelectedOCRRepos.isEmpty {
                    Button {
                        modelInstaller.start(missingSelectedOCRRepos, settings: settings) { _ in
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.cyan)
                Text(t("在线翻译不用下载模型；想离线翻译或给漫画去字，勾选下面的模型", "Online translation needs no download; pick models below for offline translation or manga cleanup"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .cardSurface()

            ForEach(translationAndMangaCatalogItems) { item in
                selectableModelRow(item, selection: $uiState.selectedTranslationAndMangaRepos)
            }

            Toggle(t("使用国内镜像加速下载 (hf-mirror.com)", "Use China Mirror (hf-mirror.com)"), isOn: $settings.useHFMirror)
                .font(.callout)

            downloadProgressBox

            HStack {
                if modelInstaller.isWorking {
                    Button(t("取消下载", "Cancel")) { modelInstaller.cancel() }
                        .buttonStyle(.glass)
                } else if !missingSelectedTranslationMangaRepos.isEmpty {
                    Button {
                        modelInstaller.start(missingSelectedTranslationMangaRepos, settings: settings) { _ in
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

    private var defaultSpeechModelReady: Bool {
        let folder = URL(fileURLWithPath: (settings.transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(SpeechModelKind.folderName(for: AppSettings.defaultTranscribeModel), isDirectory: true)
        return SpeechModelKind.isMLXFolder(folder)
    }

    private var subtitleStepBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                envStatusRow(
                    title: t("FFmpeg 音轨提取工具", "FFmpeg Audio Extractor"),
                    ok: health.ffmpegReady,
                    detail: t("用于从 MP4/MOV/MKV 视频中高速抽取 16kHz 音频流", "Extracts 16kHz audio tracks from MP4/MOV/MKV videos")
                )
                envStatusRow(
                    title: t("whisper-cli 本地推理引擎", "whisper-cli Local Inference Engine"),
                    ok: health.whisperReady,
                    detail: t("用 GPU 和神经网络引擎加速", "Accelerated by the GPU and Neural Engine")
                )
                envStatusRow(
                    title: t("Whisper large-v3-turbo-q5_0 模型 (~547 MB)", "Whisper large-v3-turbo-q5_0 (~547 MB)"),
                    ok: health.whisperModelReady,
                    detail: t("Qwen3-ASR 出错时改用它", "Used when Qwen3-ASR fails")
                )
                envStatusRow(
                    title: t("Qwen3-ASR 0.6B 模型 (~1.0 GB)", "Qwen3-ASR 0.6B (~1.0 GB)"),
                    ok: defaultSpeechModelReady,
                    detail: health.pythonReady
                        ? t("默认的转写模型，中文错字更少", "The default transcription model, with fewer errors in Chinese")
                        : t("需要先装好 Python 环境；没装时用 Whisper 转写", "Needs the Python environment; Whisper is used until then")
                )
            }
            .padding(12)
            .cardSurface()

            HelpText(t("人名、术语常被写错时，到「设置 › 领域词库」勾选相关领域", "Names or terms often wrong? Check their field in Settings › Domain Lexicon"))

            Toggle(t("使用国内镜像下载语音模型 (hf-mirror.com)", "Use China mirror for speech models (hf-mirror.com)"), isOn: $settings.useHFMirror)
                .font(.callout)

            HStack(spacing: 12) {
                Button {
                    setupManager.setupSubtitleEngineAndModel(
                        transcribeBasePath: settings.transcribeBasePath,
                        useMirror: settings.useHFMirror,
                        ocrBasePath: settings.ocrBasePath
                    ) { _ in
                        settings.adoptDefaultTranscribeModelIfUnchosen()
                        onRefreshAll()
                        refreshHealth()
                    }
                } label: {
                    Label(
                        (health.ffmpegReady && health.whisperReady && health.whisperModelReady)
                            ? t("字幕组件已全部就绪 ✓", "Subtitle Stack Ready ✓")
                            : t("安装字幕工具和模型", "Install subtitle tools & models"),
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
                VStack(alignment: .leading, spacing: 8) {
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
                .padding(12)
                .cardSurface()
            }
        }
    }

    private var permissionsStepBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: health.screenRecordingGranted ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(health.screenRecordingGranted ? Color.green : Color.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("屏幕录制权限（必需 · 用于截图识字与实时翻译）", "Screen Recording Permission (Required for Capture OCR)"))
                            .font(.callout.weight(.semibold))
                        Text(health.screenRecordingGranted
                            ? t("已授权，随时可使用全局快捷键截图识别。", "Granted. Ready for hotkey screenshot OCR.")
                            : t("还没授权。点「立即申请」，或到系统设置的「录屏与系统录音」里打开", "Not allowed yet. Click Request, or turn it on in System Settings › Screen & System Audio Recording"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !health.screenRecordingGranted {
                        HStack(spacing: 8) {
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

                HStack(spacing: 12) {
                    Image(systemName: health.accessibilityGranted ? "checkmark.seal.fill" : "hand.raised.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(health.accessibilityGranted ? Color.green : Color.secondary)
                    VStack(alignment: .leading, spacing: 4) {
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
            .cardSurface()

            microphoneRow
                .padding(12)
                .cardSurface()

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
                HStack(spacing: DS.Space.xs) {
                    HelpText(t("用本机证书签名后，升级时录屏权限会保留", "Signing with a local certificate keeps screen recording permission across updates"))
                    InfoButton(t("开源版没有付费的 Apple 开发者证书，macOS 靠签名认出同一个 App。点下面的按钮会在钥匙串里生成一个本机证书并重新签名；App 在「应用程序」文件夹里时，需要输入一次 Mac 密码。", "Open-source builds have no paid Apple certificate, and macOS recognises an app by its signature. The button below creates a local certificate in your Keychain and re-signs the app; in Applications you'll enter your Mac password once."))
                }

                HStack(spacing: 12) {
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
            .cardSurface()
        }
    }

    /// Only the button asks macOS for the permission; opening this page does not.
    private var microphoneRow: some View {
        let access = uiState.microphoneAccess
        return HStack(spacing: 12) {
            Image(systemName: access == .granted ? "checkmark.seal.fill" : "mic.fill")
                .font(.system(size: 18))
                .foregroundStyle(access == .granted ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(t("麦克风权限（可选 · 会议录制用）", "Microphone Permission (Optional · Meeting Recording)"))
                    .font(.callout.weight(.semibold))
                HelpText(access == .denied
                    ? t("已拒绝。会议录制只会录到对方的声音，不会录到你说的话", "Denied. Recordings hold the others' voices but not yours")
                    : t("录会议时把你说的话也录进去；不录会议就不需要", "Records your own voice in meetings; not needed otherwise"))
            }
            Spacer()
            switch access {
            case .granted:
                Text(t("已授权", "Granted"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.green)
            case .notAsked:
                Button(t("申请", "Request")) {
                    Task {
                        _ = await MicrophoneAccess.request()
                        uiState.microphoneAccess = .current
                    }
                }
                .buttonStyle(.glass)
            case .denied:
                Button(t("打开系统设置", "Open Settings")) { MicrophoneAccess.openSettings() }
                    .buttonStyle(.glass)
            }
        }
        .onAppear { uiState.microphoneAccess = .current }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            uiState.microphoneAccess = .current
        }
    }

    // MARK: - Shared Rows & Progress

    private func selectableModelRow(_ item: ModelEntry, selection: Binding<Set<String>>) -> some View {
        let isInstalled = installedRepoIDs.contains(item.id)
        let isSelected = selection.wrappedValue.contains(item.id)

        return Button {
            guard !isInstalled && !modelInstaller.isWorking else { return }
            if isSelected {
                selection.wrappedValue.remove(item.id)
            } else {
                selection.wrappedValue.insert(item.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isInstalled ? "checkmark.seal.fill" : (isSelected ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 16))
                    .foregroundStyle(isInstalled ? Color.green : (isSelected ? Color.accentColor : Color.secondary))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.localizedName(lang))
                            .font(.callout.weight(.semibold))
                        if item.isRecommendedDefault {
                            Text(t("推荐", "Recommended"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 0)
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
            .padding(12)
            .cardSurface()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var downloadProgressBox: some View {
        if modelInstaller.isWorking || !modelInstaller.statusMessage.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let progress = modelInstaller.progress {
                    HStack {
                        ProgressView(value: progress, total: 1.0)
                            .tint(progress >= 0.99 ? .green : .accentColor)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(modelInstaller.statusMessage)
                    .font(.caption)
                    .foregroundStyle(modelInstaller.lastError != nil ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
            .padding(12)
            .cardSurface()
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
                .disabled(modelInstaller.isWorking || setupManager.isWorking || setupManager.isConfiguringSubtitle)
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
                .disabled(modelInstaller.isWorking || setupManager.isWorking || setupManager.isConfiguringSubtitle)
            }

            if currentStep == .permissions {
                Button {
                    settings.hasCompletedOnboarding = true
                    onFinish()
                } label: {
                    Label(t("完成并开始使用 Picktype", "Finish & Launch Picktype"), systemImage: "checkmark.circle.fill")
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
                .disabled(modelInstaller.isWorking || setupManager.isWorking || setupManager.isConfiguringSubtitle)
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
