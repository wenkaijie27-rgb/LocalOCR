import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchOCRWindowView: View {
    @Bindable var settings: AppSettings
    let batchManager: BatchOCRManager
    let uiState: UIInteractionState

    private var isDropTargeted: Bool { uiState.batchDropTargeted }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .leading, spacing: 13) {
                headerRow
                dropZone
                engineModeSection
                formatSelectionSection
                translationOptionsSection
                outputLocationSection
                fileQueueSection
                actionFooter
            }
            .padding(18)
        }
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
            VStack(alignment: .leading, spacing: 2) {
                Text("批量 OCR")
                    .font(.title3.weight(.semibold))
                Text("支持多个 PDF、图片、.cbz 漫画归档或文件夹递归识别")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HoverGlassPillButton(
                id: "batch-add-files",
                title: "添加文件/文件夹",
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
        VStack(spacing: 6) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                .font(.title2)
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
            Text(isDropTargeted ? "松开添加到批量队列" : "拖放 PDF、图片、.cbz 漫画包或文件夹到这里")
                .font(.callout.weight(.medium))
            Text("默认输出到原文件所在目录 · 原文件 OCR 自动生成 *_ocr.pdf 不覆盖原件")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
    }

    private var engineModeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("识别引擎")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $settings.batchEngineMode) {
                    ForEach(BatchEngineMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)
            }
            Text(settings.batchEngineMode.hint)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var formatSelectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("导出格式（可多选）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(BatchExportFormat.allCases) { fmt in
                    let isSelected = settings.batchFormats.contains(fmt)
                    Button {
                        batchManager.toggleFormat(fmt)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            Text(fmt.displayName)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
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
            Toggle("同时输出翻译版 Markdown", isOn: $settings.batchTranslateEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(batchManager.jobState.isRunning)

            Spacer()

            Text("目标语")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Picker("", selection: $settings.translationTargetLang) {
                ForEach(TranslationLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .labelsHidden()
            .frame(width: 96)
            .disabled(batchManager.jobState.isRunning)

            Picker("", selection: $settings.translationEngine) {
                ForEach(TranslationEngine.allCases.filter { $0 != .appleOffline }) { eng in
                    Text(eng.shortLabel).tag(eng)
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
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var outputLocationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("输出位置")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $settings.batchUseCustomOutputDir) {
                    Text("原文件所在目录 (默认)").tag(false)
                    Text("自定义输出目录").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)
            }

            if settings.batchUseCustomOutputDir {
                HStack(spacing: 8) {
                    Text(settings.batchCustomOutputDir)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    HoverGlassPillButton(
                        id: "batch-choose-outdir",
                        title: "更改…",
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        chooseCustomOutputDir()
                    }
                    .disabled(batchManager.jobState.isRunning)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var fileQueueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("待识别队列 (\(batchManager.items.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !batchManager.items.isEmpty && !batchManager.jobState.isRunning {
                    HoverGlassPillButton(
                        id: "batch-clear-queue",
                        title: "清空队列",
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        batchManager.clearQueue()
                    }
                }
            }

            ScrollView {
                if batchManager.items.isEmpty {
                    Text("队列为空，请拖入文件或点击右上角“添加文件/文件夹”")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 100)
                } else {
                    VStack(spacing: 8) {
                        ForEach(batchManager.items) { item in
                            queueRow(item)
                        }
                    }
                }
            }
            .frame(minHeight: 110, maxHeight: 210)
        }
    }

    private func queueRow(_ item: BatchQueueItem) -> some View {
        HStack(spacing: 10) {
            Text(item.isCBZ ? "CBZ" : (item.isPDF ? "PDF" : "IMG"))
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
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
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func statusView(for item: BatchQueueItem) -> some View {
        switch item.status {
        case .queued:
            HStack(spacing: 6) {
                Text("等待中")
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
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(totalPages > 1 ? "第 \(currentPage)/\(totalPages) 页" : "识别中")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tint)
            }
        case .done(let sec, let outputs):
            HStack(spacing: 6) {
                Text(String(format: "%.1fs", sec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                if let first = outputs.first {
                    HoverGlassPillButton(
                        id: "reveal-\(item.id)",
                        title: "打开所在目录",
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
                Text("正在启动本地引擎…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .running(let p):
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(p.overallPercent), total: 100.0)
                    HStack {
                        Text("\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages) 页) · \(p.currentEngine.uppercased())")
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(progressMetricsText(p))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            case .completed(let completed, let total, let elapsed, let vPages, let mPages, let summary):
                Text(String(format: "✓ 完成 (%d/%d) · 耗时 %.1fs（Vision %d 页 / MLX %d 页）· 保存至: %@", completed, total, elapsed, vPages, mPages, summary))
                    .font(.caption)
                    .foregroundStyle(.green)
            case .failed(let msg):
                Text("失败: \(msg)")
                    .font(.caption)
                    .foregroundStyle(.red)
            case .cancelled:
                Text("已停止批量任务")
                    .font(.caption)
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }

            HStack {
                Spacer()
                if batchManager.jobState.isRunning {
                    Button("停止识别") {
                        batchManager.cancelBatch()
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        batchManager.startBatch()
                    } label: {
                        Label("开始批量 OCR", systemImage: "play.fill")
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
            parts.append(String(format: "已用 %.0fs", p.elapsedSec))
        }
        if let eta = p.etaSec, eta >= 1 {
            parts.append(String(format: "剩余 ~%.0fs", eta))
        }
        return parts.joined(separator: " · ")
    }

    private func pickFilesAndFolders() {
        let panel = NSOpenPanel()
        panel.title = "添加要批量 OCR 的文件或文件夹"
        panel.prompt = "添加到队列"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.pdf, .image, .zip]
        if let cbzType = UTType(filenameExtension: "cbz") {
            types.append(cbzType)
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK {
            batchManager.addInputs(panel.urls)
        }
    }

    private func chooseCustomOutputDir() {
        let panel = NSOpenPanel()
        panel.title = "选择批量 OCR 输出文件夹"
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
                    batchManager.addInputs([url])
                }
            }
        }
        return true
    }
}
