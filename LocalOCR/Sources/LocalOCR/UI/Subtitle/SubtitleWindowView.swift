import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct SubtitleWindowView: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable var settings: AppSettings
    let subtitleManager: SubtitleManager
    let lexiconStore: LexiconStore?
    let uiState: UIInteractionState
    let openSubtitleSettings: (() -> Void)?
    let openModels: (() -> Void)?

    init(
        settings: AppSettings,
        subtitleManager: SubtitleManager,
        lexiconStore: LexiconStore? = nil,
        uiState: UIInteractionState,
        openSubtitleSettings: (() -> Void)? = nil,
        openModels: (() -> Void)? = nil
    ) {
        self.settings = settings
        self.subtitleManager = subtitleManager
        self.lexiconStore = lexiconStore
        self.uiState = uiState
        self.openSubtitleSettings = openSubtitleSettings
        self.openModels = openModels
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDropTargeted: Bool { uiState.subtitleDropTargeted }

    private var whisperChoices: [DiscoveredModel] {
        var list = uiState.installedModels.models(for: .transcribe)
        if !list.contains(where: { $0.id == settings.subtitleModel }) {
            list.insert(
                DiscoveredModel(
                    id: settings.subtitleModel,
                    displayName: settings.subtitleModel,
                    role: .transcribe,
                    location: .speechFolder,
                    path: settings.whisperModelsDirectoryURL.appendingPathComponent(settings.subtitleModel).path,
                    sizeMB: 0
                ),
                at: 0
            )
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    subtitlePipelineStrip
                    dropZone
                    optionsGrid
                    outputLocationSection
                    queueSection
                }
            }
            .pageScrollGutter(bottom: 14)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.28)
                .padding(.horizontal, 24)

            actionFooter
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { uiState.subtitleDropTargeted },
            set: { uiState.subtitleDropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("视频生成字幕", "Video Subtitles"))
                    .font(.title3.weight(.semibold))
                Text(t("拖入视频、音频或文件夹就开始生成", "Drop video, audio or a folder to start"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                openWindow(id: "subtitleEditor")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label(t("字幕校对", "Proofread"), systemImage: "text.badge.checkmark")
            }
            .controlSize(.small)
            .help(t("打开字幕校对窗口：改一个词，全片相同的错一起改", "Open the proofreading window"))
            HoverGlassPillButton(
                id: "sub-add-files",
                title: t("添加视频/文件夹", "Add Media/Folders"),
                copiedTitle: nil,
                systemImage: "plus",
                uiState: uiState
            ) {
                pickMediaFiles()
            }
        }
    }

    private var dropZone: some View {
        Button {
            pickMediaFiles()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "captions.bubble")
                    .font(.title2)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text(isDropTargeted ? t("松开立即加入队列", "Release to queue media") : t("点这里选择，或拖入音视频和字幕文件", "Click to choose, or drop media and subtitle files"))
                    .font(.callout.weight(.medium))
                Text(t("支持音视频转录或已有字幕直接翻译 · 开启双语默认原文在上、译文在下", "Supports media transcription and subtitle file translation · Bilingual puts Original above Translation"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.primary.opacity(0.10),
                        lineWidth: isDropTargeted ? 2 : 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(subtitleManager.jobState.isRunning)
    }

    private var optionsGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(t("识别语言", "Source Lang"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.subtitleLanguage) {
                        ForEach(SubtitleLanguage.allCases) { item in
                            Text(item.localizedDisplayName(lang)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 116)
                    .disabled(subtitleManager.jobState.isRunning)
                }

                HStack(spacing: 8) {
                    Text(t("Whisper 模型", "Whisper Model"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.subtitleModel) {
                        ForEach(whisperChoices) { m in
                            Text(m.pickerLabel).tag(m.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    .disabled(subtitleManager.jobState.isRunning)
                }
            }

            HStack(spacing: 8) {
                Text(t("导出格式", "Formats"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    ForEach(SubtitleExportFormat.allCases) { fmt in
                        let isSelected = settings.subtitleFormats.contains(fmt)
                        Button {
                            subtitleManager.toggleFormat(fmt)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                Text(fmt.localizedDisplayName(lang))
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule()
                                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(subtitleManager.jobState.isRunning)
                    }
                }
            }

            HStack(spacing: 8) {
                Text(t("字幕翻译", "Translation"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                OptionButtons(
                    t("字幕翻译", "Translation"),
                    options: SubtitleTranslateMode.allCases.map { .init($0, $0.localizedDisplayName(lang)) },
                    selection: $settings.subtitleTranslateMode
                )
                .fixedSize(horizontal: true, vertical: false)
                .disabled(subtitleManager.jobState.isRunning)

                if settings.subtitleTranslateMode != .none {
                    Picker("", selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 92)
                    .disabled(subtitleManager.jobState.isRunning)

                    Picker("", selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases.filter { $0 != .appleOffline }) { eng in
                            Text(eng.localizedShortLabel(lang)).tag(eng)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 102)
                    .disabled(subtitleManager.jobState.isRunning)

                    if settings.translationPersona != .general {
                        Text(settings.translationPersona.shortBadge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.tint.opacity(0.14), in: Capsule())
                    }
                }

                Spacer()
                Toggle(t("拖入即自动开始", "Auto-start on Drop"), isOn: $settings.subtitleAutoStartOnDrop)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }

            SpeakerLabelsControl(settings: settings, disabled: subtitleManager.jobState.isRunning, onOpenModels: openModels)

            HStack(spacing: 8) {
                Text(t("这次用的词", "Terms for this job"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .help(t("这次视频特有的人名、产品名；在「设置 › 领域词库」里可以存成场景预设", "Names specific to this video; save as a scene preset in Settings › Lexicon"))
                if let lexiconStore, !lexiconStore.scenePresets.isEmpty {
                    Menu {
                        ForEach(lexiconStore.scenePresets) { preset in
                            Button(preset.name) {
                                if let applied = lexiconStore.applyScenePreset(preset.id) {
                                    settings.subtitleCustomHotwords = applied.sessionTerms
                                }
                            }
                        }
                    } label: {
                        Text(lexiconStore.activeScenePreset?.name ?? t("场景", "Scene"))
                            .font(.caption2)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(subtitleManager.jobState.isRunning)
                    .help(t("切换场景预设", "Switch scene preset"))
                }
                SessionTermsEditor(
                    text: $settings.subtitleCustomHotwords,
                    state: uiState.subtitleTermsEditor,
                    settings: settings,
                    lexiconStore: lexiconStore,
                    style: .compact,
                    disabled: subtitleManager.jobState.isRunning
                )
                .frame(minWidth: 200)

                let activeTermCount = lexiconStore?.selectedCount(scope: .subtitle) ?? 0
                Button {
                    if let openSubtitleSettings {
                        openSubtitleSettings()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "text.book.closed.fill")
                            .font(.caption2)
                        Text(t("词库 \(Self.compact(activeTermCount, lang)) 词 · \(settings.subtitleLLMProofreadMode.localizedTitle(lang))", "Lexicon \(Self.compact(activeTermCount, lang)) · \(settings.subtitleLLMProofreadMode.localizedTitle(lang))"))
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .help(t("已选 \(activeTermCount.formatted()) 个词。点开「设置 › 领域词库」查看和勾选", "\(activeTermCount.formatted()) terms selected. Click to open Settings › Lexicon"))
            }
        }
    }

    static func compact(_ n: Int, _ lang: AppLanguage) -> String {
        if n < 10_000 { return n.formatted() }
        return L10n.t(String(format: "%.1f万", Double(n) / 10_000), String(format: "%.1fk", Double(n) / 1_000), lang)
    }

    private var outputLocationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("输出位置", "Output Folder"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                OptionButtons(
                    t("输出位置", "Output Folder"),
                    options: [.init(false, t("原视频所在目录 (默认)", "Same as Source (Default)")), .init(true, t("自定义输出目录", "Custom Folder"))],
                    selection: $settings.subtitleUseCustomOutputDir
                )
                .fixedSize(horizontal: true, vertical: false)
                .disabled(subtitleManager.jobState.isRunning)
            }

            if settings.subtitleUseCustomOutputDir {
                HStack(spacing: 8) {
                    Text(settings.subtitleCustomOutputDir)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    HoverGlassPillButton(
                        id: "sub-choose-outdir",
                        title: t("更改…", "Change…"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        chooseCustomOutputDir()
                    }
                    .disabled(subtitleManager.jobState.isRunning)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
            }
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("字幕任务队列 (\(subtitleManager.items.count))", "Subtitle Queue (\(subtitleManager.items.count))"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !subtitleManager.items.isEmpty && !subtitleManager.jobState.isRunning {
                    HoverGlassPillButton(
                        id: "sub-clear-queue",
                        title: t("清空列表", "Clear Queue"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        subtitleManager.clearQueue()
                    }
                }
            }

            if subtitleManager.items.isEmpty {
                Text(t("队列为空，可直接点击/拖入视频或点击右上角“添加视频/文件夹”", "Queue empty — click/drop media above or click Add Media/Folders"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(subtitleManager.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: SubtitleQueueItem) -> some View {
        HStack(spacing: 12) {
            Text(item.isSubtitleFile ? "SUB" : (item.isAudioOnly ? "AUD" : "VID"))
                .font(.caption2.monospaced().weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .font(.callout)
                    .lineLimit(1)
                Text(item.sourceURL.deletingLastPathComponent().path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer()

            statusView(for: item)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .fileItemActions(
            source: item.sourceURL,
            outputs: { if case .done(_, let outs) = item.status { return outs.map { URL(fileURLWithPath: $0.path) } } else { return [] } }(),
            lang: lang,
            onRemove: subtitleManager.jobState.isRunning ? nil : { subtitleManager.removeItem(id: item.id) }
        )
    }

    @ViewBuilder
    private func statusView(for item: SubtitleQueueItem) -> some View {
        switch item.status {
        case .queued:
            HStack(spacing: 8) {
                Text(t("排队中", "Queued"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !subtitleManager.jobState.isRunning {
                    Button {
                        subtitleManager.removeItem(id: item.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .extractingAudio:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(t("提取音轨…", "Extracting audio…"))
                    .font(.caption2)
                    .foregroundStyle(.tint)
            }
        case .transcribing(let pct):
            HStack(spacing: 8) {
                ProgressView(value: Double(pct), total: 100)
                    .frame(width: 56)
                Text("\(pct)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tint)
            }
        case .done(let sec, let outputs):
            HStack(spacing: 8) {
                Text(String(format: "%.1fs", sec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                if let editable = item.editableSubtitlePath {
                    HoverGlassPillButton(
                        id: "sub-proofread-\(item.id)",
                        title: t("校对", "Proofread"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        SubtitleEditorView.open(
                            url: URL(fileURLWithPath: editable),
                            outputs: outputs.map { URL(fileURLWithPath: $0.path) },
                            mediaURL: item.isSubtitleFile ? nil : item.sourceURL,
                            session: uiState.subtitleProofread
                        )
                        openWindow(id: "subtitleEditor")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                if let first = outputs.first {
                    HoverGlassPillButton(
                        id: "sub-copy-\(item.id)",
                        title: t("复制字幕", "Copy Sub"),
                        copiedTitle: t("✓ 已复制", "✓ Copied"),
                        uiState: uiState,
                        compact: true
                    ) {
                        if let text = try? String(contentsOfFile: first.path, encoding: .utf8) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                        }
                    }
                    HoverGlassPillButton(
                        id: "sub-reveal-\(item.id)",
                        title: t("定位文件", "Reveal"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first.path)])
                    }
                }
            }
        case .error(let msg):
            let friendly = SubtitleManager.friendlyFFmpegError(msg, lang: lang)
            Text(friendly)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .help(msg)
        }
    }

    private var actionFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch subtitleManager.jobState {
            case .running(let p):
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(p.overallPercent), total: 100.0)
                    HStack {
                        Text("\(p.stage) · \(p.currentFile)")
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(progressMetricsText(p))
                            .font(.caption)
                            .numericMetricText()
                            .foregroundStyle(.secondary)
                    }
                }
            case .completed(let completed, let total, let elapsed, let summary):
                if completed == 0 && total > 0 {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "✕ Subtitles failed (0/%d) · Elapsed %.1fs", total, elapsed)
                        : String(format: "✕ 字幕生成失败 (0/%d) · 耗时 %.1fs", total, elapsed))
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if completed < total {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "⚠ Partially completed (%d/%d) in %.1fs · Saved to: %@", completed, total, elapsed, summary)
                        : String(format: "⚠ 部分完成 (%d/%d) · 耗时 %.1fs · 保存至: %@", completed, total, elapsed, summary))
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "✓ Subtitles done (%d/%d) in %.1fs · Saved to: %@", completed, total, elapsed, summary)
                        : String(format: "✓ 字幕生成完成 (%d/%d) · 总耗时 %.1fs · 保存至: %@", completed, total, elapsed, summary))
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            case .cancelled:
                Text(t("已停止字幕生成", "Subtitle generation cancelled"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .failed(let msg):
                Text("\(t("失败", "Failed")): \(msg)")
                    .font(.caption)
                    .foregroundStyle(.red)
            default:
                EmptyView()
            }

            HStack {
                Spacer()
                if subtitleManager.jobState.isRunning {
                    Button(t("停止生成", "Stop")) {
                        subtitleManager.cancel()
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        subtitleManager.startQueue()
                    } label: {
                        Label(t("开始生成字幕", "Generate Subtitles"), systemImage: "captions.bubble.fill")
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(subtitleManager.items.isEmpty)
                }
            }
        }
    }

    private func progressMetricsText(_ p: SubtitleRunningProgress) -> String {
        var parts = ["\(p.overallPercent)%"]
        if p.elapsedSec >= 1 {
            parts.append(String(format: t("已用 %.0fs", "Elapsed %.0fs"), p.elapsedSec))
        }
        if let eta = p.etaSec, eta >= 1 {
            parts.append(String(format: t("剩余 ~%.0fs", "ETA ~%.0fs"), eta))
        }
        return parts.joined(separator: " · ")
    }

    private var subtitlePipelineStrip: some View {
        let lexCount = lexiconStore?.selectedCount(scope: .subtitle) ?? 0
        let bp = PipelineBlueprintFactory.subtitles(
            settings: settings,
            ffmpegReady: uiState.envStatusFFmpegOK,
            whisperReady: uiState.envStatusWhisperOK || !whisperChoices.isEmpty,
            lexiconCount: lexCount
        )
        let snap = uiState.pipelineTelemetry.snapshot(for: .subtitles)
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: uiState.subtitlePipelineUI,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                switch stage {
                case .subVAD:
                    settings.selectedVADModel = enabled ? ModelCatalog.defaultModelID(for: .voiceActivity) : ""
                case .subLexiconPrompt:
                    if !enabled {
                        settings.subtitleCustomHotwords = ""
                    } else {
                        openSubtitleSettings?()
                    }
                case .subSpeakers:
                    settings.subtitleSpeakerLabels = enabled
                case .subPhoneticFix:
                    settings.subtitlePhoneticCorrectionEnabled = enabled
                case .subLLMProofread:
                    settings.subtitleLLMProofreadMode = enabled ? .onDemand : .off
                case .subTranslate:
                    settings.subtitleTranslateMode = enabled ? .bilingual : .none
                default:
                    break
                }
            },
            onDropInputURLs: { urls in
                subtitleManager.addInputsAsync(urls, autoStart: settings.subtitleAutoStartOnDrop)
            },
            onPickInput: { pickMediaFiles() },
            onRun: {
                if subtitleManager.items.isEmpty { pickMediaFiles() }
                else { subtitleManager.startQueue() }
            },
            onStop: { subtitleManager.cancel() }
        ) { node in
            switch node.id {
            case .subTranscribe:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Picker(t("转写模型", "Model"), selection: $settings.subtitleModel) {
                        ForEach(whisperChoices) { m in
                            Text(m.displayName).tag(m.id)
                        }
                    }
                    if let openModels {
                        Button(t("前往下载模型…", "Browse models…")) {
                            uiState.subtitlePipelineUI.closeConfig()
                            openModels()
                        }
                        .controlSize(.small)
                    }
                }
            case .subLLMProofread:
                Picker(t("精校模式", "Proofread"), selection: $settings.subtitleLLMProofreadMode) {
                    ForEach(SubtitleLLMProofreadMode.allCases) { m in
                        Text(m.localizedTitle(lang)).tag(m)
                    }
                }
            case .subTranslate:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Picker(t("字幕译法", "Mode"), selection: $settings.subtitleTranslateMode) {
                        ForEach(SubtitleTranslateMode.allCases) { m in
                            Text(m.localizedDisplayName(lang)).tag(m)
                        }
                    }
                    Picker(t("目标语言", "Target"), selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { l in
                            Text(l.displayName).tag(l)
                        }
                    }
                }
            case .subSpeakers:
                Toggle(t("标注说话人", "Label speakers"), isOn: $settings.subtitleSpeakerLabels)
                    .controlSize(.small)
            default:
                EmptyView()
            }
        }
    }

    private func pickMediaFiles() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("选择要生成或翻译的视频、音频、字幕或文件夹", "Choose video, audio, subtitles or folders")
        panel.prompt = L10n.now("加入队列", "Add to Queue")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.movie, .audio, .mpeg4Movie, .quickTimeMovie, .plainText]
        for ext in ["srt", "ass", "vtt", "mkv"] {
            if let ut = UTType(filenameExtension: ext) {
                types.append(ut)
            }
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            subtitleManager.addInputsAsync(panel.urls, autoStart: settings.subtitleAutoStartOnDrop)
        }
    }

    private func chooseCustomOutputDir() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("选择字幕导出目录", "Choose the folder for subtitles")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            settings.subtitleCustomOutputDir = url.path
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    subtitleManager.addInputsAsync([url], autoStart: settings.subtitleAutoStartOnDrop)
                }
            }
        }
        return true
    }
}
