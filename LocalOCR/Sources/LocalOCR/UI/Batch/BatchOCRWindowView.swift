import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchOCRWindowView: View {
    @Bindable var settings: AppSettings
    let batchManager: BatchOCRManager
    let uiState: UIInteractionState
    var lexiconStore: LexiconStore? = nil
    var openLexicon: (() -> Void)? = nil

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDropTargeted: Bool { uiState.batchDropTargeted }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    batchPipelineStrip
                    dropZone
                    engineModeSection
                    formatSelectionSection
                    translationOptionsSection
                    outputLocationSection
                    fileQueueSection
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
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { uiState.batchDropTargeted },
            set: { uiState.batchDropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("批量 OCR", "Batch OCR"))
                    .font(.title3.weight(.semibold))
                Text(t("支持多个 PDF、图片、.cbz 漫画归档或文件夹递归识别", "Batch process PDFs, images, .cbz manga archives, or folders"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let lexiconStore {
                let count = lexiconStore.selectedCount(scope: .ocr)
                Button {
                    openLexicon?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "books.vertical.fill").font(.caption2)
                        Text(t("词库 \(SubtitleWindowView.compact(count, lang)) 词 · 场景：\(lexiconStore.activeScenePreset?.name ?? "未选")", "Lexicon \(SubtitleWindowView.compact(count, lang)) · Scene: \(lexiconStore.activeScenePreset?.name ?? "none")")) // ui-lint: allow counts and scene name
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(t("识别和翻译会用这些词（本次专属词优先）。点开「设置 › 领域词库」", "OCR and translation use these terms. Click to open Settings › Lexicon"))
            }
            HoverGlassPillButton(
                id: "batch-add-files",
                title: t("添加文件/文件夹", "Add Files/Folders"),
                copiedTitle: nil,
                systemImage: "plus",
                uiState: uiState
            ) {
                pickFilesAndFolders()
            }
            .disabled(batchManager.jobState.isRunning)
        }
    }

    private var dropZone: some View {
        Button {
            pickFilesAndFolders()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                    .font(.title2)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text(isDropTargeted ? t("松开添加到批量队列", "Release to add to batch queue") : t("点击选择或拖放 PDF、图片、.cbz 漫画包到这里", "Click or drop PDFs, images, .cbz manga archives, or folders here"))
                    .font(.callout.weight(.medium))
                Text(t("结果放在原文件旁边，不覆盖原件", "Saved next to the original, never overwriting it"))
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
        .disabled(batchManager.jobState.isRunning)
    }

    private var engineModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("识别引擎", "OCR Engine"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                OptionButtons(
                    t("识别引擎", "OCR Engine"),
                    options: BatchEngineMode.allCases.map { .init($0, $0.localizedDisplayName(lang)) },
                    selection: $settings.batchEngineMode
                )
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)
            }
            Text(settings.batchEngineMode.localizedHint(lang))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var formatSelectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("导出格式（可多选）", "Export Formats (Multi-select)"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(BatchExportFormat.allCases) { fmt in
                    let isSelected = settings.batchFormats.contains(fmt)
                    Button {
                        batchManager.toggleFormat(fmt)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            Text(fmt.localizedDisplayName(lang))
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(batchManager.jobState.isRunning)
                }
            }
        }
    }

    private var translationOptionsSection: some View {
        HStack(spacing: 8) {
            Toggle(t("同时输出译文 MD", "Export Translated MD"), isOn: $settings.batchTranslateEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)

            Spacer()

            Text(t("目标语", "Target"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Picker("", selection: $settings.translationTargetLang) {
                ForEach(TranslationLanguage.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .labelsHidden()
            .frame(width: 96)
            .disabled(batchManager.jobState.isRunning)

            Picker("", selection: $settings.translationEngine) {
                ForEach(TranslationEngine.allCases.filter { $0 != .appleOffline }) { eng in
                    Text(eng.localizedShortLabel(lang)).tag(eng)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .disabled(batchManager.jobState.isRunning)

            if settings.batchFormats.contains(.translatedPDF) || settings.batchFormats.contains(.translatedCBZ) {
                Picker("", selection: $settings.comicSFXStrategy) {
                    ForEach(ComicSFXStrategy.allCases) { sfx in
                        Text("SFX: \(sfx.shortLabel)").tag(sfx)
                    }
                }
                .labelsHidden()
                .frame(width: 138)
                .disabled(batchManager.jobState.isRunning)
            }

            if settings.translationPersona != .general {
                Text(settings.translationPersona.shortBadge)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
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
                    options: [.init(false, t("原文件所在目录 (默认)", "Same as Source (Default)")), .init(true, t("自定义输出目录", "Custom Folder"))],
                    selection: $settings.batchUseCustomOutputDir
                )
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)
            }

            if settings.batchUseCustomOutputDir {
                HStack(spacing: 8) {
                    Text(settings.batchCustomOutputDir)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    HoverGlassPillButton(
                        id: "batch-choose-outdir",
                        title: t("更改…", "Change…"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        chooseCustomOutputDir()
                    }
                    .disabled(batchManager.jobState.isRunning)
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

    private var fileQueueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("待识别队列 (\(batchManager.items.count))", "Queue (\(batchManager.items.count))"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !batchManager.items.isEmpty && !batchManager.jobState.isRunning {
                    HoverGlassPillButton(
                        id: "batch-clear-queue",
                        title: t("清空队列", "Clear Queue"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        batchManager.clearQueue()
                    }
                }
            }

            if batchManager.items.isEmpty {
                Text(t("队列为空，请点击上方拖拽区或右上角“添加文件/文件夹”", "Queue empty — click drop zone above or Add Files/Folders"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(batchManager.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: BatchQueueItem) -> some View {
        HStack(spacing: 12) {
            Text(item.isCBZ ? "CBZ" : (item.isPDF ? "PDF" : "IMG"))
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
            onRemove: batchManager.jobState.isRunning ? nil : { batchManager.removeItem(id: item.id) }
        )
    }

    @ViewBuilder
    private func statusView(for item: BatchQueueItem) -> some View {
        switch item.status {
        case .queued:
            HStack(spacing: 8) {
                Text(t("等待中", "Queued"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !batchManager.jobState.isRunning {
                    Button {
                        batchManager.removeItem(id: item.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .running(let currentPage, let totalPages):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(totalPages > 1 ? t("第 \(currentPage)/\(totalPages) 页", "Page \(currentPage)/\(totalPages)") : t("识别中", "Running"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tint)
            }
        case .done(let sec, let outputs):
            HStack(spacing: 8) {
                Text(String(format: "%.1fs", sec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                if let first = outputs.first {
                    HoverGlassPillButton(
                        id: "reveal-\(item.id)",
                        title: t("打开所在目录", "Reveal"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first.path)])
                    }
                }
            }
        case .error(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .help(msg)
        }
    }

    private var actionFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch batchManager.jobState {
            case .starting:
                ProgressView()
                    .progressViewStyle(.linear)
                Text(t("正在启动本地引擎…", "Starting local engine…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .running(let p):
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(p.overallPercent), total: 100.0)
                    HStack {
                        Text("\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages)) · \(p.currentEngine.uppercased())")
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(progressMetricsText(p))
                            .font(.caption)
                            .numericMetricText()
                            .foregroundStyle(.secondary)
                    }
                }
            case .completed(let completed, let total, let elapsed, let vPages, let mPages, let summary):
                if completed == 0 && total > 0 {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "✕ Batch OCR failed (0/%d) · Elapsed %.1fs", total, elapsed)
                        : String(format: "✕ 批量识别失败 (0/%d) · 耗时 %.1fs", total, elapsed))
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if completed < total {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "⚠ Partially completed (%d/%d) in %.1fs (Vision %d pg / MLX %d pg) · Saved to: %@", completed, total, elapsed, vPages, mPages, summary)
                        : String(format: "⚠ 部分完成 (%d/%d) · 耗时 %.1fs（Vision %d 页 / MLX %d 页）· 保存至: %@", completed, total, elapsed, vPages, mPages, summary))
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "✓ Completed (%d/%d) in %.1fs (Vision %d pg / MLX %d pg) · Saved to: %@", completed, total, elapsed, vPages, mPages, summary)
                        : String(format: "✓ 完成 (%d/%d) · 耗时 %.1fs（Vision %d 页 / MLX %d 页）· 保存至: %@", completed, total, elapsed, vPages, mPages, summary))
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            case .failed(let msg):
                Text("\(t("失败", "Failed")): \(msg)")
                    .font(.caption)
                    .foregroundStyle(.red)
            case .cancelled:
                Text(t("已停止批量任务", "Batch task cancelled"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }

            HStack {
                Spacer()
                if batchManager.jobState.isRunning {
                    Button(t("停止识别", "Stop")) {
                        batchManager.cancelBatch()
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        batchManager.startBatch()
                    } label: {
                        Label(t("开始批量 OCR", "Start Batch OCR"), systemImage: "play.fill")
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(batchManager.items.isEmpty)
                }
            }
        }
    }

    private func progressMetricsText(_ p: BatchRunningProgress) -> String {
        var parts = ["\(p.overallPercent)%"]
        if p.elapsedSec >= 1 {
            parts.append(String(format: t("已用 %.0fs", "Elapsed %.0fs"), p.elapsedSec))
        }
        if let eta = p.etaSec, eta >= 1 {
            parts.append(String(format: t("剩余 ~%.0fs", "ETA ~%.0fs"), eta))
        }
        return parts.joined(separator: " · ")
    }

    private var batchPipelineStrip: some View {
        let lexCount = lexiconStore?.selectedCount(scope: .ocr) ?? 0
        let bp = PipelineBlueprintFactory.batchOCR(
            settings: settings,
            mlxReady: uiState.envStatusPythonOK,
            lexiconCount: lexCount
        )
        let snap = uiState.pipelineTelemetry.snapshot(for: .batchOCR)
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: uiState.batchPipelineUI,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                switch stage {
                case .batchLayout:
                    settings.selectedLayoutModel = enabled ? AppSettings.defaultLayoutModel : ""
                case .batchCropText:
                    settings.selectedCropTextModel = enabled ? ModelCatalog.defaultModelID(for: .cropText) : ""
                case .batchLexiconTM:
                    settings.translationMemoryEnabled = enabled
                case .batchInpaint:
                    settings.selectedInpaintModel = enabled ? ModelCatalog.defaultModelID(for: .inpaint) : ""
                case .batchTranslate:
                    settings.batchTranslateEnabled = enabled
                default:
                    break
                }
            },
            onDropInputURLs: { urls in batchManager.addInputsAsync(urls) },
            onPickInput: { pickFilesAndFolders() },
            onRun: {
                if batchManager.items.isEmpty { pickFilesAndFolders() }
                else { batchManager.startBatch() }
            },
            onStop: { batchManager.cancelBatch() }
        ) { node in
            switch node.id {
            case .batchIngest, .batchRecognize:
                Picker(t("识别引擎", "OCR Engine"), selection: $settings.batchEngineMode) {
                    ForEach(BatchEngineMode.allCases) { m in
                        Text(m.localizedDisplayName(lang)).tag(m)
                    }
                }
            case .batchLexiconTM:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Toggle(t("翻译记忆缓存", "Translation memory"), isOn: $settings.translationMemoryEnabled)
                        .controlSize(.small)
                    if let openLexicon {
                        Button(t("打开领域词库…", "Open Lexicon…")) {
                            uiState.batchPipelineUI.closeConfig()
                            openLexicon()
                        }
                        .controlSize(.small)
                    }
                }
            case .batchTranslate:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Picker(t("翻译引擎", "Engine"), selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases) { e in
                            Text(e.localizedShortLabel(lang)).tag(e)
                        }
                    }
                    Picker(t("目标语言", "Target"), selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { l in
                            Text(l.displayName).tag(l)
                        }
                    }
                    Toggle(t("漫画竖排排版", "Vertical comic typesetting"), isOn: $settings.comicVerticalTypesetting)
                        .controlSize(.small)
                }
            default:
                EmptyView()
            }
        }
    }

    private func pickFilesAndFolders() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("添加要批量 OCR 的文件或文件夹", "Add files or folders for batch OCR")
        panel.prompt = L10n.now("添加到队列", "Add to Queue")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.pdf, .image, .zip]
        if let cbzType = UTType(filenameExtension: "cbz") {
            types.append(cbzType)
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK {
            batchManager.addInputsAsync(panel.urls)
        }
    }

    private func chooseCustomOutputDir() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("选择批量 OCR 输出文件夹", "Choose the output folder for batch OCR")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            settings.batchCustomOutputDir = url.path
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
                    batchManager.addInputsAsync([url])
                }
            }
        }
        return true
    }
}
