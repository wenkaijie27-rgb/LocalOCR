import AppKit
import LocalOCRCore
import SwiftUI

struct AdvancedSettingsPage: View {
    @Bindable var settings: AppSettings
    let mlxManager: MLXServerManager
    let configUndoManager: AppConfigurationUndoManager
    let uiState: UIInteractionState
    let onAdvancedConfigChanged: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            diagnosticsCard
            frameworkCard
            modelTuningCard
        }
        .onAppear {
            uiState.coreMLCacheSizeText = CoreMLCacheManager.formattedCacheSize()
            if mlxManager.status.isWarm, uiState.runtimeDiagnostics == nil {
                refreshDiagnostics(startIfStopped: false)
            }
        }
    }

    // MARK: - Card 1: Live Runtime Diagnostics

    private var diagnosticsCard: some View {
        SettingsCard(
            t("运行时硬件诊断", "Runtime diagnostics"),
            subtitle: t("查看本机芯片与后端实测内存预算", "Inspect chip details and live backend memory budget"),
            accessory: {
                HStack(spacing: DS.Space.s) {
                    if uiState.isLoadingDiagnostics {
                        ProgressView().controlSize(.small)
                    }
                    Button(t("刷新诊断", "Refresh")) {
                        refreshDiagnostics(startIfStopped: false)
                    }
                    .controlSize(.small)
                    .disabled(uiState.isLoadingDiagnostics)

                    if !mlxManager.status.isWarm {
                        Button(t("启动并检测", "Start & inspect")) {
                            refreshDiagnostics(startIfStopped: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(uiState.isLoadingDiagnostics)
                    }
                }
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s) {
                    TagLabel(uiState.hardwareProfile.chipFamily.displayName(lang: lang), color: .accentColor)
                    TagLabel("\(uiState.hardwareProfile.memoryGB) GB", color: .secondary)
                    TagLabel("P:\(uiState.hardwareProfile.performanceCores) / E:\(uiState.hardwareProfile.efficiencyCores)", color: .secondary)
                    if uiState.hardwareProfile.hasDynamicCaching {
                        TagLabel(t("动态缓存", "Dynamic Caching"), color: .green)
                    }
                }

                if let diag = uiState.runtimeDiagnostics {
                    GroupDivider()
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HStack(spacing: DS.Space.l) {
                            diagItem(title: "MLX", value: diag.mlx.isEmpty ? "—" : diag.mlx)
                            diagItem(title: "mlx-vlm", value: diag.mlxVLM.isEmpty ? "—" : diag.mlxVLM)
                            diagItem(title: "mlx-lm", value: diag.mlxLM.isEmpty ? "—" : diag.mlxLM)
                            diagItem(title: "GPU", value: diag.gpuArchitecture.isEmpty ? "—" : diag.gpuArchitecture)
                            diagItem(
                                title: t("神经网络加速器", "Neural Accel."),
                                value: diag.neuralAccelerators ? t("可用", "Active") : t("未启用", "Off")
                            )
                        }

                        if diag.memory.budgetMB > 0 {
                            let ratio = min(1.0, Double(diag.memory.residentMB) / Double(max(1, diag.memory.budgetMB)))
                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                HStack {
                                    Text(t("常驻显存", "Resident memory"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(diag.memory.residentMB) / \(diag.memory.budgetMB) MB · \(t("锁页", "Wired")) \(diag.wiredLimitMB) MB · \(t("淘汰", "Evictions")) \(diag.memory.evictions)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: ratio)
                            }
                        }

                        if !diag.memory.models.isEmpty {
                            HStack(spacing: DS.Space.s) {
                                ForEach(diag.memory.models.keys.sorted(), id: \.self) { name in
                                    TagLabel("\(URL(fileURLWithPath: name).lastPathComponent) · \(diag.memory.models[name] ?? 0) MB")
                                }
                            }
                        }
                    }
                } else if let err = uiState.diagnosticsError {
                    StatusLine(err, kind: .warning)
                } else {
                    HelpText(t("本地模型后端未启动，点「启动并检测」查看实测信息", "Start the local backend to read live memory and MLX stats"))
                }
            }
        }
        .searchTarget(t("运行时硬件诊断", "Runtime diagnostics"))
    }

    private func diagItem(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.monospaced().weight(.medium))
        }
    }

    // MARK: - Card 2: Framework-Layer Parameters

    private var frameworkCard: some View {
        SettingsCard(
            t("框架底层参数", "Framework parameters"),
            subtitle: t("按推理框架分别调整，所有改动均可按 ⌘Z 撤回", "Tune each runtime independently; every edit is undoable with ⌘Z"),
            accessory: {
                Button(t("恢复本框架默认", "Reset framework")) {
                    resetSelectedFramework()
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                OptionButtons(
                    t("框架层", "Framework layer"),
                    options: AdvancedFrameworkKind.allCases.map { .init($0, $0.localizedTitle(lang)) },
                    selection: Binding(
                        get: { uiState.selectedAdvancedFramework },
                        set: { uiState.selectedAdvancedFramework = $0 }
                    )
                )

                GroupDivider()

                switch uiState.selectedAdvancedFramework {
                case .mlx:
                    mlxControls
                case .coreML:
                    coreMLControls
                case .vision:
                    visionControls
                case .speech:
                    speechControls
                }
            }
        }
        .searchTarget(t("框架底层参数", "Framework parameters"))
    }

    private var mlxControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(
                t("常驻显存预算 (MB)", "Resident memory budget (MB)"),
                help: t("设为 0 时按本机推荐显存自动分配", "0 uses the system recommended limit")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text(settings.mlxResidentBudgetMB == 0 ? t("自动", "Auto") : "\(settings.mlxResidentBudgetMB) MB")
                        .font(.callout.monospacedDigit())
                        .frame(minWidth: 72, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { settings.mlxResidentBudgetMB },
                        set: { settings.mlxResidentBudgetMB = $0; onAdvancedConfigChanged() }
                    ), in: 0...65536, step: 512)
                    .labelsHidden()
                }
            }

            Toggle(t("锁定常驻权重内存 (Wired Limit)", "Pin resident weights in memory (wired limit)"), isOn: Binding(
                get: { settings.mlxWiredLimitEnabled },
                set: { settings.mlxWiredLimitEnabled = $0; onAdvancedConfigChanged() }
            ))

            SettingsRow(
                t("显存缓冲上限 (MB)", "Metal cache limit (MB)"),
                help: t("设为 0 时由后端自动调节缓存池", "0 lets MLX manage buffer cache")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text(settings.mlxMetalCacheLimitMB == 0 ? t("自动", "Auto") : "\(settings.mlxMetalCacheLimitMB) MB")
                        .font(.callout.monospacedDigit())
                        .frame(minWidth: 72, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { settings.mlxMetalCacheLimitMB },
                        set: { settings.mlxMetalCacheLimitMB = $0; onAdvancedConfigChanged() }
                    ), in: 0...16384, step: 256)
                    .labelsHidden()
                }
            }

            SettingsRow(
                t("批量清理缓存间隔（页）", "Cache clear interval (pages)"),
                help: t("数值越小显存峰值越低，略增耗时", "Lower values cut peak memory slightly")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text("\(settings.mlxCacheClearIntervalPages)")
                        .font(.callout.monospacedDigit())
                        .frame(width: 32, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { settings.mlxCacheClearIntervalPages },
                        set: { settings.mlxCacheClearIntervalPages = $0; onAdvancedConfigChanged() }
                    ), in: 1...32)
                    .labelsHidden()
                }
            }

            Toggle(t("启动后端时在后台提前加载运行模块", "Pre-import MLX modules in background"), isOn: Binding(
                get: { settings.mlxWarmImportsEnabled },
                set: { settings.mlxWarmImportsEnabled = $0; onAdvancedConfigChanged() }
            ))
        }
    }

    private var coreMLControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(t("计算单元", "Compute units")) {
                Picker("", selection: Binding(
                    get: { settings.coreMLComputeUnits },
                    set: { settings.coreMLComputeUnits = $0; onAdvancedConfigChanged() }
                )) {
                    ForEach(CoreMLComputeUnitsMode.allCases) { mode in
                        Text(mode.localizedTitle(lang)).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
            }

            Toggle(t("保留加速编译图缓存（加速后续启动）", "Cache compiled CoreML graphs for faster reloads"), isOn: Binding(
                get: { settings.coreMLEPCacheEnabled },
                set: { settings.coreMLEPCacheEnabled = $0; onAdvancedConfigChanged() }
            ))

            GroupDivider()

            HStack(spacing: DS.Space.s) {
                Text("\(t("当前缓存占用", "Cache size")): \(uiState.coreMLCacheSizeText.isEmpty ? "0 KB" : uiState.coreMLCacheSizeText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(t("在 Finder 中显示", "Show in Finder")) {
                    let dir = CoreMLCacheManager.cacheDirectoryURL
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
                .controlSize(.small)

                Button(t("清理编译缓存", "Clear cache")) {
                    do {
                        try CoreMLCacheManager.clearCache()
                        uiState.coreMLCacheSizeText = CoreMLCacheManager.formattedCacheSize()
                        uiState.coreMLCacheNotice = t("已清理 CoreML 编译缓存", "CoreML cache cleared")
                    } catch {
                        uiState.coreMLCacheNotice = error.localizedDescription
                    }
                }
                .controlSize(.small)
            }

            if let notice = uiState.coreMLCacheNotice {
                StatusLine(notice, kind: .info)
            }
        }
    }

    private var visionControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(t("识别级别", "Recognition level")) {
                OptionButtons(
                    t("识别级别", "Recognition level"),
                    options: VisionRecognitionLevelMode.allCases.map { .init($0, $0.localizedTitle(lang)) },
                    selection: Binding(
                        get: { settings.visionRecognitionLevel },
                        set: { settings.visionRecognitionLevel = $0 }
                    )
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

            SettingsRow(
                t("词库热词注入上限", "Custom words cap"),
                help: t("传给 Vision 的领域词条数上限（0 关闭）", "Max lexicon words sent to Vision (0 disables)")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text("\(settings.visionCustomWordsLimit)")
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                    Stepper("", value: $settings.visionCustomWordsLimit, in: 0...2000, step: 50)
                        .labelsHidden()
                }
            }
        }
    }

    private var speechControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(
                t("Whisper VAD 阈值", "Whisper VAD threshold"),
                help: t("越高越严格过滤背景声，默认 0.50", "Higher filters background noise more strictly")
            ) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: $settings.whisperVADThreshold, in: 0.10...0.90, step: 0.05)
                        .frame(width: 180)
                    Text(String(format: "%.2f", settings.whisperVADThreshold))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }

            SettingsRow(
                t("单段语音时长上限（秒）", "Max segment length (s)"),
                help: t("用于 MLX 语音识别切分静音片段", "Used to split pauses for MLX speech models")
            ) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: $settings.speechMaxSegmentSeconds, in: 8.0...30.0, step: 1.0)
                        .frame(width: 180)
                    Text(String(format: "%.0f s", settings.speechMaxSegmentSeconds))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }

            SettingsRow(
                t("说话人声纹合并阈值", "Speaker merge threshold"),
                help: t("越高越倾向保留不同说话人，默认 0.60", "Higher keeps distinct speakers separated")
            ) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: $settings.speakerMergeThreshold, in: 0.40...0.85, step: 0.05)
                        .frame(width: 180)
                    Text(String(format: "%.2f", settings.speakerMergeThreshold))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    // MARK: - Card 3: Per-Model Parameters

    private var modelTuningCard: some View {
        SettingsCard(
            t("单模型微调参数", "Per-model parameters"),
            subtitle: t("针对当前各角色所选模型的推理与后处理参数", "Inference and post-processing controls per active role"),
            accessory: {
                Button(t("恢复本模型默认", "Reset model")) {
                    resetSelectedModel()
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                OptionButtons(
                    t("模型角色", "Model role"),
                    options: AdvancedModelTuningKind.allCases.map { .init($0, $0.localizedTitle(lang)) },
                    selection: Binding(
                        get: { uiState.selectedAdvancedModelRole },
                        set: { uiState.selectedAdvancedModelRole = $0 }
                    )
                )

                Text("\(t("当前模型", "Active model"))：\(activeModelName(for: uiState.selectedAdvancedModelRole))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                GroupDivider()

                switch uiState.selectedAdvancedModelRole {
                case .fineOCR:
                    vlmControls
                case .translation:
                    translationModelControls
                case .textRegions:
                    textRegionsControls
                case .inpaint:
                    inpaintControls
                }
            }
        }
        .searchTarget(t("单模型微调参数", "Per-model parameters"))
    }

    private var vlmControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(
                t("最大输出长度", "Max output tokens"),
                help: t("复杂长页与表格可调高至 8192", "Raise up to 8192 for dense tables or pages")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text("\(settings.vlmMaxTokens)")
                        .font(.callout.monospacedDigit())
                        .frame(width: 48, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { settings.vlmMaxTokens },
                        set: { settings.vlmMaxTokens = $0; onAdvancedConfigChanged() }
                    ), in: 512...8192, step: 256)
                    .labelsHidden()
                }
            }

            SettingsRow(
                t("批量并发大小", "Batch size"),
                help: t("同页多区域并发数，显存紧张时调至 1", "Set to 1 on tight memory budgets")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text("\(settings.vlmBatchSize)")
                        .font(.callout.monospacedDigit())
                        .frame(width: 28, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { settings.vlmBatchSize },
                        set: { settings.vlmBatchSize = $0; onAdvancedConfigChanged() }
                    ), in: 1...8)
                    .labelsHidden()
                }
            }
        }
    }

    private var translationModelControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(
                t("采样温度 (Temperature)", "Temperature"),
                help: t("0 为贪心确定输出；适当调高更灵活", "0 is deterministic; higher adds variety")
            ) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: Binding(
                        get: { settings.translationTemperature },
                        set: { settings.translationTemperature = $0; onAdvancedConfigChanged() }
                    ), in: 0.0...1.0, step: 0.05)
                    .frame(width: 180)
                    Text(String(format: "%.2f", settings.translationTemperature))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }

            SettingsRow(t("Top-P 核采样", "Top-P")) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: Binding(
                        get: { settings.translationTopP },
                        set: { settings.translationTopP = $0; onAdvancedConfigChanged() }
                    ), in: 0.5...1.0, step: 0.05)
                    .frame(width: 180)
                    Text(String(format: "%.2f", settings.translationTopP))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }

            SettingsRow(
                t("重复惩罚系数", "Repetition penalty"),
                help: t("1.00 为关闭；略大于 1 可抑制复读", "1.00 disables; slightly above reduces loops")
            ) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: Binding(
                        get: { settings.translationRepetitionPenalty },
                        set: { settings.translationRepetitionPenalty = $0; onAdvancedConfigChanged() }
                    ), in: 1.0...1.5, step: 0.05)
                    .frame(width: 180)
                    Text(String(format: "%.2f", settings.translationRepetitionPenalty))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }

            Toggle(t("启用前缀 KV 缓存（加速连续字幕段）", "Enable prefix KV cache for sequential segments"), isOn: Binding(
                get: { settings.translationPrefixCacheEnabled },
                set: { settings.translationPrefixCacheEnabled = $0; onAdvancedConfigChanged() }
            ))

            Toggle(t("启用投机解码草稿模型（实验性）", "Enable speculative decoding draft model (experimental)"), isOn: Binding(
                get: { settings.translationSpeculativeDecoding },
                set: { settings.translationSpeculativeDecoding = $0; onAdvancedConfigChanged() }
            ))

            if settings.translationSpeculativeDecoding {
                SettingsRow(t("投机解码草稿长度", "Draft tokens")) {
                    HStack(spacing: DS.Space.s) {
                        Text("\(settings.translationSpeculativeDraftTokens)")
                            .font(.callout.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                        Stepper("", value: Binding(
                            get: { settings.translationSpeculativeDraftTokens },
                            set: { settings.translationSpeculativeDraftTokens = $0; onAdvancedConfigChanged() }
                        ), in: 1...8)
                        .labelsHidden()
                    }
                }
            }
        }
    }

    private var textRegionsControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(
                t("检测置信度阈值 (score_thresh)", "Detection score threshold"),
                help: t("调低可找回淡色字，调高可减少误检", "Lower finds faint text; higher cuts false boxes")
            ) {
                HStack(spacing: DS.Space.s) {
                    Slider(value: Binding(
                        get: { settings.textRegionScoreThreshold },
                        set: { settings.textRegionScoreThreshold = $0; onAdvancedConfigChanged() }
                    ), in: 0.15...0.75, step: 0.05)
                    .frame(width: 180)
                    Text(String(format: "%.2f", settings.textRegionScoreThreshold))
                        .font(.callout.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    private var inpaintControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(
                t("遮罩外扩像素", "Mask dilation (px)"),
                help: t("适当外扩可覆盖描边残留（默认 0）", "Expand slightly to cover text outlines (default 0)")
            ) {
                HStack(spacing: DS.Space.s) {
                    Text("\(settings.inpaintMaskDilatePixels) px")
                        .font(.callout.monospacedDigit())
                        .frame(width: 48, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { settings.inpaintMaskDilatePixels },
                        set: { settings.inpaintMaskDilatePixels = $0; onAdvancedConfigChanged() }
                    ), in: 0...16)
                    .labelsHidden()
                }
            }
        }
    }

    // MARK: - Helpers

    private func activeModelName(for kind: AdvancedModelTuningKind) -> String {
        let role: ModelRole = switch kind {
        case .fineOCR: .fineOCR
        case .translation: .translateLocal
        case .textRegions: .textRegions
        case .inpaint: .inpaint
        }
        let id = settings.selectedModelID(for: role)
        guard !id.isEmpty else { return role.localizedOffTitle(lang) }
        if let entry = ModelCatalog.entry(id: id) { return entry.localizedName(lang) }
        if let model = uiState.installedModels.model(id: id) { return model.displayName }
        return URL(fileURLWithPath: id).lastPathComponent
    }

    private func refreshDiagnostics(startIfStopped: Bool) {
        uiState.isLoadingDiagnostics = true
        uiState.diagnosticsError = nil
        Task { @MainActor in
            do {
                if startIfStopped && !mlxManager.status.isWarm {
                    _ = try await mlxManager.ensureRunning()
                }
                let report = try await mlxManager.fetchRuntimeDiagnostics()
                uiState.runtimeDiagnostics = report
            } catch {
                uiState.diagnosticsError = error.localizedDescription
            }
            uiState.isLoadingDiagnostics = false
        }
    }

    private func resetSelectedFramework() {
        let kind = uiState.selectedAdvancedFramework
        let (scope, zh, en): (ConfigUndoScope, String, String) = switch kind {
        case .mlx: (.advancedMLX, zh: "恢复 MLX 默认参数", en: "Reset MLX defaults")
        case .coreML: (.advancedCoreML, zh: "恢复 CoreML / ONNX 默认参数", en: "Reset CoreML / ONNX defaults")
        case .vision: (.advancedVision, zh: "恢复 Apple Vision 默认参数", en: "Reset Apple Vision defaults")
        case .speech: (.advancedSpeech, zh: "恢复语音与音频默认参数", en: "Reset Speech & Audio defaults")
        }
        if configUndoManager.resetScope(scope, titleZh: zh, titleEn: en) {
            uiState.lexiconActions.offerActionUndo(message: L10n.t("已\(zh)", "\(en)", lang)) {
                configUndoManager.undo() != nil
            }
        }
    }

    private func resetSelectedModel() {
        let kind = uiState.selectedAdvancedModelRole
        let (scope, zh, en): (ConfigUndoScope, String, String) = switch kind {
        case .fineOCR: (.advancedVLM, zh: "恢复 VLM 默认参数", en: "Reset VLM defaults")
        case .translation: (.advancedTranslationModel, zh: "恢复翻译模型默认参数", en: "Reset translation model defaults")
        case .textRegions: (.advancedTextRegions, zh: "恢复文字区域检测默认参数", en: "Reset text region defaults")
        case .inpaint: (.advancedInpaint, zh: "恢复擦字补画默认参数", en: "Reset inpainting defaults")
        }
        if configUndoManager.resetScope(scope, titleZh: zh, titleEn: en) {
            uiState.lexiconActions.offerActionUndo(message: L10n.t("已\(zh)", "\(en)", lang)) {
                configUndoManager.undo() != nil
            }
        }
    }
}
