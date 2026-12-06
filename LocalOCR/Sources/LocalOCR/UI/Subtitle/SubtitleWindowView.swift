import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct SubtitleWindowView: View {
    @Bindable var settings: AppSettings
    let subtitleManager: SubtitleManager
    let uiState: UIInteractionState

    private var isDropTargeted: Bool { uiState.subtitleDropTargeted }

    private var whisperChoices: [DiscoveredWhisperModel] {
        var list = uiState.discoveredWhisperModels
        if !list.contains(where: { $0.id == settings.subtitleModel }) {
            list.insert(
                DiscoveredWhisperModel(
                    id: settings.subtitleModel,
                    displayName: settings.subtitleModel,
                    path: settings.whisperModelsDirectoryURL.appendingPathComponent(settings.subtitleModel).path,
                    sizeMB: 0,
                    hasCoreML: false
                ),
                at: 0
            )
        }
        return list
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .leading, spacing: 13) {
                headerRow
                dropZone
                optionsGrid
                outputLocationSection
                queueSection
                actionFooter
            }
            .padding(18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { uiState.subtitleDropTargeted },
            set: { uiState.subtitleDropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("视频生成字幕")
                    .font(.title3.weight(.semibold))
                Text("拖入视频 / 音频或文件夹即自动生成 · Whisper CoreML + Metal 硬件加速")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HoverGlassPillButton(
                id: "sub-add-files",
                title: "添加视频/文件夹",
                copiedTitle: nil,
                systemImage: "plus",
                uiState: uiState
            ) {
                pickMediaFiles()
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "captions.bubble")
                .font(.title2)
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
            Text(isDropTargeted ? "松开立即加入队列" : "拖放 MP4 / MOV / MKV / MP3 或 .srt / .ass / .vtt 字幕到此处")
                .font(.callout.weight(.medium))
            Text("支持音视频转录或已有字幕直接翻译 · 开启双语默认原文在上、译文在下")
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

    private var optionsGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("识别语言")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.subtitleLanguage) {
                        ForEach(SubtitleLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    .disabled(subtitleManager.jobState.isRunning)
                }

                HStack(spacing: 6) {
                    Text("Whisper 模型")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.subtitleModel) {
                        ForEach(whisperChoices) { m in
                            Text(m.pickerLabel).tag(m.id)
                        }
                    }
                    .labelsHidden()
                    .disabled(subtitleManager.jobState.isRunning)
                }
            }

            HStack(spacing: 8) {
                Text("导出格式")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(SubtitleExportFormat.allCases) { fmt in
                    let isSelected = settings.subtitleFormats.contains(fmt)
                    Button {
                        subtitleManager.toggleFormat(fmt)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            Text(fmt.displayName)
                                .font(.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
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

            HStack(spacing: 8) {
                Text("字幕翻译")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("", selection: $settings.subtitleTranslateMode) {
                    ForEach(SubtitleTranslateMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
                .disabled(subtitleManager.jobState.isRunning)

                if settings.subtitleTranslateMode != .none {
                    Picker("", selection: $settings.translationTargetLang) {
                        ForEach(TranslationLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 92)
                    .disabled(subtitleManager.jobState.isRunning)

                    Picker("", selection: $settings.translationEngine) {
                        ForEach(TranslationEngine.allCases.filter { $0 != .appleOffline }) { eng in
                            Text(eng.shortLabel).tag(eng)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 102)
                    .disabled(subtitleManager.jobState.isRunning)

                    if settings.translationPersona != .general {
                        Text(settings.translationPersona.shortBadge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.14), in: Capsule())
                    }
                }

                Spacer()
                Toggle("拖入即自动开始", isOn: $settings.subtitleAutoStartOnDrop)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
        }
    }

    private var outputLocationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("输出位置")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $settings.subtitleUseCustomOutputDir) {
                    Text("原视频所在目录 (默认)").tag(false)
                    Text("自定义输出目录").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
                .disabled(subtitleManager.jobState.isRunning)
            }

            if settings.subtitleUseCustomOutputDir {
                HStack(spacing: 8) {
                    Text(settings.subtitleCustomOutputDir)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    HoverGlassPillButton(
                        id: "sub-choose-outdir",
                        title: "更改…",
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        chooseCustomOutputDir()
                    }
                    .disabled(subtitleManager.jobState.isRunning)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("字幕任务队列 (\(subtitleManager.items.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !subtitleManager.items.isEmpty && !subtitleManager.jobState.isRunning {
                    HoverGlassPillButton(
                        id: "sub-clear-queue",
                        title: "清空列表",
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        subtitleManager.clearQueue()
                    }
                }
            }

            ScrollView {
                if subtitleManager.items.isEmpty {
                    Text("队列为空，可直接拖入视频或点击右上角“添加视频/文件夹”")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 110)
                } else {
                    VStack(spacing: 8) {
                        ForEach(subtitleManager.items) { item in
                            queueRow(item)
                        }
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 220)
        }
    }

    private func queueRow(_ item: SubtitleQueueItem) -> some View {
        HStack(spacing: 10) {
            Text(item.isSubtitleFile ? "SUB" : (item.isAudioOnly ? "AUD" : "VID"))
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
    private func statusView(for item: SubtitleQueueItem) -> some View {
        switch item.status {
        case .queued:
            HStack(spacing: 6) {
                Text("排队中")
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
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("提取音轨…")
                    .font(.caption2)
                    .foregroundStyle(.tint)
            }
        case .transcribing(let pct):
            HStack(spacing: 6) {
                ProgressView(value: Double(pct), total: 100)
                    .frame(width: 56)
                Text("\(pct)%")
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
                        id: "sub-copy-\(item.id)",
                        title: "复制字幕",
                        copiedTitle: "✓ 已复制",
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
                        title: "定位文件",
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
                .lineLimit(1)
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
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            case .completed(let completed, let total, let elapsed, let summary):
                Text(String(format: "✓ 字幕生成完成 (%d/%d) · 总耗时 %.1fs · 保存至: %@", completed, total, elapsed, summary))
                    .font(.caption)
                    .foregroundStyle(.green)
            case .cancelled:
                Text("已停止字幕生成")
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .failed(let msg):
                Text("失败: \(msg)")
                    .font(.caption)
                    .foregroundStyle(.red)
            default:
                EmptyView()
            }

            HStack {
                Spacer()
                if subtitleManager.jobState.isRunning {
                    Button("停止生成") {
                        subtitleManager.cancel()
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        subtitleManager.startQueue()
                    } label: {
                        Label("开始生成字幕", systemImage: "captions.bubble.fill")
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
            parts.append(String(format: "已用 %.0fs", p.elapsedSec))
        }
        if let eta = p.etaSec, eta >= 1 {
            parts.append(String(format: "剩余 ~%.0fs", eta))
        }
        return parts.joined(separator: " · ")
    }

    private func pickMediaFiles() {
        let panel = NSOpenPanel()
        panel.title = "选择要生成或翻译的视频、音频、字幕或文件夹"
        panel.prompt = "加入队列"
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
            subtitleManager.addInputs(panel.urls, autoStart: settings.subtitleAutoStartOnDrop)
        }
    }

    private func chooseCustomOutputDir() {
        let panel = NSOpenPanel()
        panel.title = "选择字幕导出目录"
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
                    subtitleManager.addInputs([url], autoStart: settings.subtitleAutoStartOnDrop)
                }
            }
        }
        return true
    }
}
