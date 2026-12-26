import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class MediaConverterUIState {
    public var options = MediaConversionOptions()
    public var selectedPresetID: String? = "mp4-hw"
    public var showVideoAdvanced = false
    public var showAudioAdvanced = false
    public var showTrimSection = false
    public var newPresetName = ""
    public var trimStartText = ""
    public var trimEndText = ""
    public var isDropTargeted = false
    public var statusNote: String? = nil

    public init() {}

    public func applyPreset(_ preset: MediaConversionPreset) {
        let keepDir = options.outputDirectory
        let keepSub = options.sendToSubtitlesAfterConvert
        options = preset.options
        options.outputDirectory = keepDir
        options.sendToSubtitlesAfterConvert = keepSub
        selectedPresetID = preset.id
        trimStartText = options.trimStartSeconds.map { MediaProbeInfo.formatDuration($0) } ?? ""
        trimEndText = options.trimEndSeconds.map { MediaProbeInfo.formatDuration($0) } ?? ""
    }

    public func syncTrimFromText() {
        options.trimStartSeconds = Self.parseTimeInput(trimStartText)
        options.trimEndSeconds = Self.parseTimeInput(trimEndText)
    }

    public static func parseTimeInput(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0) }
            guard !parts.isEmpty else { return nil }
            if parts.count == 2 { return max(0, parts[0] * 60 + parts[1]) }
            if parts.count == 3 { return max(0, parts[0] * 3600 + parts[1] * 60 + parts[2]) }
            return nil
        }
        guard let v = Double(trimmed), v >= 0 else { return nil }
        return v
    }
}

public struct MediaConverterWorkbenchView: View {
    @Bindable public var service: MediaConverterService
    @Bindable public var uiState: MediaConverterUIState
    public let settings: AppSettings
    public let showHeader: Bool
    public let onSendToSubtitles: ((URL) -> Void)?
    public let onRoutedDocumentURLs: (([URL]) -> Void)?
    public let pipelineTelemetry: PipelineTelemetryStore?
    public let pipelineUI: PipelineStripUIState?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        service: MediaConverterService,
        uiState: MediaConverterUIState,
        settings: AppSettings,
        showHeader: Bool = true,
        pipelineTelemetry: PipelineTelemetryStore? = nil,
        pipelineUI: PipelineStripUIState? = nil,
        onSendToSubtitles: ((URL) -> Void)? = nil,
        onRoutedDocumentURLs: (([URL]) -> Void)? = nil
    ) {
        self.service = service
        self.uiState = uiState
        self.settings = settings
        self.showHeader = showHeader
        self.pipelineTelemetry = pipelineTelemetry
        self.pipelineUI = pipelineUI
        self.onSendToSubtitles = onSendToSubtitles
        self.onRoutedDocumentURLs = onRoutedDocumentURLs
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showHeader {
                headerBar
                    .padding(.horizontal, DS.Space.page)
                    .padding(.top, DS.Space.l)
                    .padding(.bottom, DS.Space.m)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    if !service.isFFmpegAvailable {
                        missingFFmpegBanner
                    }
                    if let pipelineUI {
                        mediaPipelineStrip(ui: pipelineUI)
                    }
                    presetStrip
                    dropZoneCard
                    outputFormatCard
                    if !uiState.options.container.isAudioOnly && !uiState.options.container.isAnimatedImage && uiState.options.videoEncoder != .none && uiState.options.videoEncoder != .streamCopy {
                        videoOptionsCard
                    }
                    if !uiState.options.stripAudio && !uiState.options.container.isAnimatedImage && uiState.options.audioCodec != .none && uiState.options.audioCodec != .copy {
                        audioOptionsCard
                    }
                    trimAndFolderCard
                    queueCard
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.bottom, DS.Space.l)
            }
            .pageScrollGutter(bottom: DS.Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar
        }
        .onAppear {
            service.refreshToolAvailability()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("格式转换", "Convert Media"))
                    .font(.title3.weight(.bold))
                Text(t("音视频批量转码、无损换壳与响度归一化", "Batch FFmpeg video/audio transcode, remux & loudness normalize"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            if service.isFFmpegAvailable {
                let hwReady = service.availableEncoders.contains("h264_videotoolbox")
                TagLabel(
                    hwReady ? t("FFmpeg · 硬件加速就绪", "FFmpeg · HW Ready") : t("FFmpeg · 已就绪", "FFmpeg · Ready"),
                    color: .green
                )
            } else {
                TagLabel(t("未检测到 FFmpeg", "FFmpeg Missing"), color: .orange)
            }
        }
    }

    private var missingFFmpegBanner: some View {
        SettingsCard(
            t("需要安装 FFmpeg", "FFmpeg is required"),
            subtitle: t("在终端运行 brew install ffmpeg 安装后点右侧刷新", "Install via Homebrew then click Refresh"),
            accessory: {
                HStack(spacing: DS.Space.xs) {
                    Button(t("复制命令", "Copy Command")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("brew install ffmpeg", forType: .string)
                        uiState.statusNote = t("已复制 brew install ffmpeg", "Copied brew install ffmpeg")
                    }
                    .controlSize(.small)
                    Button(t("重新检测", "Refresh")) {
                        service.refreshToolAvailability()
                    }
                    .controlSize(.small)
                }
            }
        ) {
            Text("brew install ffmpeg")
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    // MARK: - Presets

    private var presetStrip: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(t("常用预设", "Presets"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: DS.Space.xs) {
                    TextField(t("预设名称", "Preset name"), text: $uiState.newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 130)
                    Button(t("保存预设", "Save")) {
                        uiState.syncTrimFromText()
                        service.saveCustomPreset(name: uiState.newPresetName, options: uiState.options)
                        uiState.newPresetName = ""
                    }
                    .controlSize(.small)
                    .disabled(uiState.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal pill strip hides scrollbar
                HStack(spacing: DS.Space.s) {
                    ForEach(MediaConversionPreset.builtIn + service.customPresets) { preset in
                        let selected = uiState.selectedPresetID == preset.id
                        HStack(spacing: DS.Space.xs) {
                            Button {
                                uiState.applyPreset(preset)
                            } label: {
                                Label(preset.localizedName(lang), systemImage: preset.icon)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .black : .primary)
                            }
                            .buttonStyle(.plain)

                            if !preset.isBuiltIn {
                                Button {
                                    service.deleteCustomPreset(id: preset.id)
                                    if uiState.selectedPresetID == preset.id {
                                        uiState.selectedPresetID = nil
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(selected ? .black.opacity(0.7) : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.xs)
                        .background(
                            selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Drop Zone

    private var dropZoneCard: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: "arrow.down.doc.fill")
                .font(.title2)
                .foregroundStyle(uiState.isDropTargeted ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("拖入单个或多个音视频文件、或整个文件夹", "Drop audio/video files or a folder here"))
                    .font(.callout.weight(.semibold))
                Text(t("MP4、MOV、MKV、M4A、MP3、FLAC、WAV 等", "MP4, MOV, MKV, M4A, MP3, FLAC, WAV & more"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            Button {
                chooseFiles()
            } label: {
                Label(t("添加文件…", "Add Files…"), systemImage: "plus")
            }
            .controlSize(.small)
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            uiState.isDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(DS.Surface.fill),
            in: RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
                .strokeBorder(
                    uiState.isDropTargeted ? Color.accentColor : Color.primary.opacity(DS.Surface.stroke),
                    style: StrokeStyle(lineWidth: uiState.isDropTargeted ? 1.8 : 1, dash: uiState.isDropTargeted ? [] : [5, 4])
                )
        }
        .onDrop(of: [.fileURL], isTargeted: $uiState.isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
    }

    // MARK: - Output Format & Mode

    private var outputFormatCard: some View {
        SettingsCard(t("输出格式与方式", "Output format & mode")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                SettingsRow(t("目标格式", "Container")) {
                    Picker("", selection: Binding(
                        get: { uiState.options.container },
                        set: { next in
                            uiState.options.container = next
                            uiState.selectedPresetID = nil
                            if next.isAudioOnly {
                                uiState.options.videoEncoder = .none
                                switch next {
                                case .m4a: uiState.options.audioCodec = .aac
                                case .mp3: uiState.options.audioCodec = .mp3
                                case .flac: uiState.options.audioCodec = .flac
                                case .wav: uiState.options.audioCodec = .pcm
                                case .opus, .ogg: uiState.options.audioCodec = .opus
                                default: break
                                }
                            } else if next.isAnimatedImage {
                                uiState.options.videoEncoder = .none
                                uiState.options.stripAudio = true
                            } else if uiState.options.videoEncoder == .none {
                                uiState.options.videoEncoder = .autoHardware
                                uiState.options.stripAudio = false
                                uiState.options.audioCodec = .aac
                            }
                        }
                    )) {
                        ForEach(MediaOutputContainer.allCases) { container in
                            Text(container.localizedLabel(lang)).tag(container)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                if !uiState.options.container.isAudioOnly && !uiState.options.container.isAnimatedImage {
                    SettingsRow(t("视频编码", "Video encoder")) {
                        Picker("", selection: Binding(
                            get: { uiState.options.videoEncoder },
                            set: { next in
                                uiState.options.videoEncoder = next
                                uiState.selectedPresetID = nil
                                if next == .streamCopy {
                                    uiState.options.audioCodec = .copy
                                } else if uiState.options.audioCodec == .copy {
                                    uiState.options.audioCodec = .aac
                                }
                            }
                        )) {
                            ForEach([MediaVideoEncoder.autoHardware, .hevcHardware, .cpuX264, .cpuX265, .cpuAV1, .streamCopy]) { enc in
                                Text(enc.localizedLabel(lang)).tag(enc)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }
                }

                if onSendToSubtitles != nil {
                    Toggle(
                        t("转换完成后自动送入「视频生成字幕」", "Send converted files straight to Subtitles"),
                        isOn: $uiState.options.sendToSubtitlesAfterConvert
                    )
                }
            }
        }
    }

    // MARK: - Video Fine-Tuning

    private var videoOptionsCard: some View {
        SettingsCard(
            t("视频参数", "Video parameters"),
            accessory: {
                Button(uiState.showVideoAdvanced ? t("收起", "Hide") : t("展开调整", "Tune")) {
                    withAnimation(DS.Motion.resolve(DS.Motion.snappy, reduceMotion: reduceMotion)) { uiState.showVideoAdvanced.toggle() }
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                SettingsRow(t("画质控制", "Quality mode")) {
                    OptionButtons(
                        t("画质控制", "Quality mode"),
                        options: MediaQualityMode.allCases.map { .init($0, $0.localizedLabel(lang)) },
                        selection: $uiState.options.qualityMode
                    )
                }

                if uiState.options.qualityMode == .crf {
                    SettingsRow(t("画质系数（越小越清晰）", "Quality (lower = sharper)")) {
                        HStack(spacing: DS.Space.s) {
                            Slider(value: Binding(
                                get: { Double(uiState.options.crfValue) },
                                set: { uiState.options.crfValue = Int($0.rounded()) }
                            ), in: 16...32, step: 1)
                            .frame(width: 140)
                            Text("\(uiState.options.crfValue)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                } else {
                    SettingsRow(t("目标码率 (Mbps)", "Target bitrate (Mbps)")) {
                        HStack(spacing: DS.Space.s) {
                            Slider(value: $uiState.options.videoBitrateMbps, in: 1...40, step: 0.5)
                                .frame(width: 140)
                            Text(String(format: "%.1f", uiState.options.videoBitrateMbps))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }

                if uiState.showVideoAdvanced {
                    GroupDivider()

                    SettingsRow(t("分辨率", "Resolution")) {
                        Picker("", selection: $uiState.options.resolution) {
                            ForEach(MediaResolutionPreset.allCases) { res in
                                Text(res.localizedLabel(lang)).tag(res)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }

                    if uiState.options.resolution == .custom {
                        SettingsRow(t("自定义宽高", "Custom W × H")) {
                            HStack(spacing: DS.Space.xs) {
                                TextField("W", value: $uiState.options.customWidth, format: .number.grouping(.never))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 72)
                                Text("×").foregroundStyle(.secondary)
                                TextField("H", value: $uiState.options.customHeight, format: .number.grouping(.never))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 72)
                            }
                        }
                    }

                    SettingsRow(t("帧率", "Frame rate")) {
                        Picker("", selection: $uiState.options.frameRate) {
                            ForEach(MediaFrameRatePreset.allCases) { fps in
                                Text(fps.localizedLabel(lang)).tag(fps)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }

                    Toggle(t("HDR 转标准动态范围（防止发灰）", "Tone-map HDR to SDR"), isOn: $uiState.options.hdrToSDR)
                    Toggle(t("移除音轨（导出静音视频）", "Strip audio track"), isOn: $uiState.options.stripAudio)
                }
            }
        }
    }

    // MARK: - Audio Fine-Tuning

    private var audioOptionsCard: some View {
        SettingsCard(
            t("音频参数", "Audio parameters"),
            accessory: {
                Button(uiState.showAudioAdvanced ? t("收起", "Hide") : t("展开调整", "Tune")) {
                    withAnimation(DS.Motion.resolve(DS.Motion.snappy, reduceMotion: reduceMotion)) { uiState.showAudioAdvanced.toggle() }
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if uiState.options.audioCodec == .aac || uiState.options.audioCodec == .mp3 || uiState.options.audioCodec == .opus {
                    SettingsRow(t("音频码率", "Audio bitrate")) {
                        Picker("", selection: $uiState.options.audioBitrateKbps) {
                            ForEach([64, 96, 128, 160, 192, 256, 320], id: \.self) { kbps in
                                Text("\(kbps) kbps").tag(kbps)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                }

                Toggle(t("响度归一化（拉齐忽大忽小的声音）", "Normalize loudness (EBU R128)"), isOn: $uiState.options.loudnessNormalize)

                if uiState.showAudioAdvanced {
                    GroupDivider()

                    SettingsRow(t("采样率", "Sample rate")) {
                        Picker("", selection: $uiState.options.audioSampleRate) {
                            Text(t("保持原采样率", "Original")).tag(0)
                            Text("48 kHz").tag(48000)
                            Text("44.1 kHz").tag(44100)
                            Text("16 kHz").tag(16000)
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }

                    SettingsRow(t("声道", "Channels")) {
                        Picker("", selection: $uiState.options.audioChannels) {
                            Text(t("保持原声道", "Original")).tag(0)
                            Text(t("立体声", "Stereo")).tag(2)
                            Text(t("单声道", "Mono")).tag(1)
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }
                }
            }
        }
    }

    // MARK: - Trim & Output Folder

    private var trimAndFolderCard: some View {
        SettingsCard(
            t("裁切与保存位置", "Trim & output folder"),
            accessory: {
                Button(uiState.showTrimSection ? t("收起", "Hide") : t("展开调整", "Tune")) {
                    withAnimation(DS.Motion.resolve(DS.Motion.snappy, reduceMotion: reduceMotion)) { uiState.showTrimSection.toggle() }
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s) {
                    Text(t("保存到", "Save to"))
                        .font(.callout)
                        .frame(width: 68, alignment: .leading)
                    Text(uiState.options.outputDirectory.isEmpty ? t("与源文件同一文件夹", "Same folder as source") : uiState.options.outputDirectory)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if !uiState.options.outputDirectory.isEmpty {
                        Button(t("重置", "Reset")) {
                            uiState.options.outputDirectory = ""
                        }
                        .controlSize(.small)
                    }
                    Button(t("选择…", "Browse…")) {
                        chooseOutputDirectory()
                    }
                    .controlSize(.small)
                }

                if uiState.showTrimSection {
                    GroupDivider()
                    SettingsRow(t("时间段裁切", "Trim range"), help: t("留空则转换完整时长，支持 01:30 或秒数", "Leave blank for full length; e.g. 01:30 or 90")) {
                        HStack(spacing: DS.Space.xs) {
                            TextField(t("开始", "Start"), text: $uiState.trimStartText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 84)
                                .onChange(of: uiState.trimStartText) { _, _ in uiState.syncTrimFromText() }
                            Text("→").foregroundStyle(.secondary)
                            TextField(t("结束", "End"), text: $uiState.trimEndText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 84)
                                .onChange(of: uiState.trimEndText) { _, _ in uiState.syncTrimFromText() }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Queue List

    private var queueCard: some View {
        SettingsCard(
            t("转换队列（\(service.items.count)）", "Queue (\(service.items.count))"),
            accessory: {
                if !service.items.isEmpty {
                    Button(t("清空队列", "Clear")) {
                        service.clearAll()
                    }
                    .controlSize(.small)
                }
            }
        ) {
            if service.items.isEmpty {
                HelpText(t("还没有待转换文件，请从上方拖入或点击「添加文件…」。", "No files queued yet. Drop media above or click Add Files."))
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .center)
            } else {
                VStack(spacing: DS.Space.s) {
                    ForEach(service.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: MediaConversionItem) -> some View {
        let estBytes = MediaConverterService.estimateOutputBytes(probe: item.probe, options: uiState.options)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: item.probe?.hasVideo == true ? "film" : "waveform")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(item.inputURL.lastPathComponent)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let probe = item.probe {
                        let sizeLine: String = {
                            let src = MediaProbeInfo.formatBytes(probe.fileSizeBytes)
                            if let estBytes {
                                return "\(src) → ~\(MediaProbeInfo.formatBytes(estBytes))"
                            }
                            return src
                        }()
                        Text("\(probe.formattedSummary) · \(sizeLine)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if case .probing = item.status {
                        Text(t("正在读取媒体信息…", "Probing media info…"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: DS.Space.s)

                rowStatusActions(item)
            }

            if case .converting(let progress, let speed, let eta) = item.status {
                HStack(spacing: DS.Space.s) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    let pct = Int((progress * 100).rounded())
                    let etaText = eta.map { " · ETA \(MediaProbeInfo.formatDuration($0))" } ?? ""
                    Text("\(pct)% · \(speed)\(etaText)")
                        .font(.caption2)
                        .numericMetricText()
                        .foregroundStyle(.secondary)
                }
            } else if case .failed(let msg) = item.status {
                StatusLine(msg, kind: .warning)
            }
        }
        .padding(DS.Space.s)
        .background(Color.primary.opacity(DS.Surface.fill), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
    }

    @ViewBuilder
    private func rowStatusActions(_ item: MediaConversionItem) -> some View {
        switch item.status {
        case .queued, .probing:
            Button {
                service.removeItem(id: item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        case .converting:
            Button(t("取消", "Cancel")) {
                service.cancelItem(id: item.id)
            }
            .controlSize(.mini)
        case .completed(let outURL, let outBytes, _):
            HStack(spacing: DS.Space.xs) {
                Text(MediaProbeInfo.formatBytes(outBytes))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([outURL])
                } label: {
                    Image(systemName: "folder")
                }
                .controlSize(.mini)
                .help(t("在 Finder 中显示", "Reveal in Finder"))
                if let onSendToSubtitles {
                    Button {
                        onSendToSubtitles(outURL)
                    } label: {
                        Image(systemName: "captions.bubble")
                    }
                    .controlSize(.mini)
                    .help(t("送入视频生成字幕", "Send to Subtitles"))
                }
            }
        case .failed, .cancelled:
            HStack(spacing: DS.Space.xs) {
                TagLabel(
                    item.status == .cancelled ? t("已取消", "Cancelled") : t("失败", "Failed"),
                    color: item.status == .cancelled ? .secondary : .orange
                )
                Button {
                    service.removeItem(id: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Bottom Bar

    private var bottomActionBar: some View {
        HStack(spacing: DS.Space.m) {
            let doneCount = service.items.filter { $0.status.isCompleted }.count
            let pendingCount = service.items.filter {
                switch $0.status {
                case .queued, .failed, .cancelled: true
                default: false
                }
            }.count
            Text(uiState.statusNote ?? t("待处理 \(pendingCount) · 已完成 \(doneCount)", "Queued \(pendingCount) · Done \(doneCount)"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if doneCount > 0 && !service.isRunning {
                Button(t("清除已完成", "Clear Done")) {
                    service.clearCompleted()
                }
                .controlSize(.small)
            }

            if service.isRunning {
                Button(t("全部取消", "Cancel All")) {
                    service.cancelAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            } else {
                Button {
                    uiState.syncTrimFromText()
                    service.startConversion(options: uiState.options, playSound: settings.playSound)
                } label: {
                    Label(t("开始转换", "Start Conversion"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!service.isFFmpegAvailable || pendingCount == 0)
            }
        }
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - File Helpers

    private func mediaPipelineStrip(ui: PipelineStripUIState) -> some View {
        let bp = PipelineBlueprintFactory.mediaConvert(
            options: uiState.options,
            ffmpegReady: service.isFFmpegAvailable,
            hwAccelReady: service.availableEncoders.contains("h264_videotoolbox"),
            lang: lang
        )
        let snap = pipelineTelemetry?.snapshot(for: .mediaConvert) ?? .idle
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: ui,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                if stage == .mediaTrim {
                    if enabled {
                        uiState.showTrimSection = true
                        if uiState.options.trimStartSeconds == nil { uiState.options.trimStartSeconds = 0 }
                    } else {
                        uiState.options.trimStartSeconds = nil
                        uiState.options.trimEndSeconds = nil
                        uiState.trimStartText = ""
                        uiState.trimEndText = ""
                    }
                }
            },
            onDropInputURLs: { urls in service.addInputsAsync(urls) },
            onPickInput: { chooseFiles() },
            onRun: {
                if service.items.isEmpty { chooseFiles() }
                else { service.startConversion(options: uiState.options, playSound: settings.playSound) }
            },
            onStop: { service.cancelAll() }
        ) { node in
            switch node.id {
            case .mediaTranscode:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Picker(t("视频编码", "Video codec"), selection: $uiState.options.videoEncoder) {
                        ForEach(MediaVideoEncoder.allCases) { enc in
                            Text(enc.localizedLabel(lang)).tag(enc)
                        }
                    }
                    Toggle(t("响度归一化", "Normalize loudness"), isOn: $uiState.options.loudnessNormalize)
                        .controlSize(.small)
                }
            case .mediaMux:
                Picker(t("目标容器", "Container"), selection: $uiState.options.container) {
                    ForEach(MediaOutputContainer.allCases) { c in
                        Text(c.fileExtension.uppercased()).tag(c)
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audiovisualContent, .audio, .movie, .mpeg4Movie, .quickTimeMovie, .mp3, .wav, .aiff]
        if panel.runModal() == .OK {
            service.addInputsAsync(panel.urls)
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            uiState.options.outputDirectory = url.path
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = {
                    if let u = item as? URL { return u }
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    return nil
                }()
                if let url {
                    Task.detached(priority: .userInitiated) {
                        let mediaURLs = MediaConverterService.collectSupportedInputs(from: [url])
                        let docURLs = mediaURLs.isEmpty ? DocumentConverterService.collectSupportedInputs(from: [url]) : []
                        await MainActor.run {
                            if !mediaURLs.isEmpty {
                                service.addInputsAsync(mediaURLs)
                            } else if !docURLs.isEmpty, let onRoutedDocumentURLs {
                                onRoutedDocumentURLs(docURLs)
                            }
                        }
                    }
                }
            }
        }
        return matched
    }
}
