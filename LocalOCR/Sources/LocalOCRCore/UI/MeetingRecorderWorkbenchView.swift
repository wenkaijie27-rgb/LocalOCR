import AppKit
import SwiftUI

public struct MeetingRecorderWorkbenchView: View {
    public let recorder: MeetingRecorderService
    @Bindable public var settings: AppSettings
    public let onSendToSubtitles: ((URL) -> Void)?
    public let lexiconStore: LexiconStore?
    /// Subtitle progress for a recording that is queued or being transcribed (nil otherwise).
    public let transcriptionProgress: ((URL) -> MeetingTranscriptionProgress?)?
    /// Opens a finished subtitle (the file, then the recording it belongs to) for proofreading.
    public let onOpenSubtitle: ((URL, URL) -> Void)?
    /// Exports structured Markdown meeting minutes from a finished recording's subtitle.
    public let onExportMinutes: ((URL, MeetingRecordingItem) -> Void)?
    public let onOpenModels: (() -> Void)?

    public init(
        recorder: MeetingRecorderService,
        settings: AppSettings,
        lexiconStore: LexiconStore? = nil,
        onSendToSubtitles: ((URL) -> Void)? = nil,
        transcriptionProgress: ((URL) -> MeetingTranscriptionProgress?)? = nil,
        onOpenSubtitle: ((URL, URL) -> Void)? = nil,
        onExportMinutes: ((URL, MeetingRecordingItem) -> Void)? = nil,
        onOpenModels: (() -> Void)? = nil
    ) {
        self.recorder = recorder
        self.settings = settings
        self.lexiconStore = lexiconStore
        self.onSendToSubtitles = onSendToSubtitles
        self.transcriptionProgress = transcriptionProgress
        self.onOpenSubtitle = onOpenSubtitle
        self.onExportMinutes = onExportMinutes
        self.onOpenModels = onOpenModels
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerSection

            VStack(alignment: .leading, spacing: 16) {
                liveControlCard
                captureOptionsCard
            }
            .padding(.horizontal, 24)

            recordingsListSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .destructiveActionHost(recorder.deletions, lang: lang)
        .task {
            await recorder.refreshDisplays()
            recorder.refreshRecordings(settings: settings)
        }
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(t("会议录制工作台", "Meeting Recorder"))
                        .font(.title3.weight(.bold))
                    Text(t("底层直录 · 零注入", "Stealth SCK · Zero Injection"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.green.opacity(0.14), in: Capsule())
                }
                Text(t(
                    "用系统接口录系统声音和麦克风，不给会议软件装插件",
                    "Records system audio and mic via macOS; no plug-ins in meeting apps"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 24)
    }

    private var liveControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    recorder.toggleRecording(settings: settings, announce: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: recorder.state.isRecording ? "stop.circle.fill" : "record.circle")
                            .font(.system(size: 16, weight: .bold))
                        Text(recorder.state.isRecording
                            ? t("停止录制", "Stop Recording")
                            : t("开始录制会议", "Start Recording"))
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(
                        recorder.state.isRecording ? Color.red : Color.accentColor,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(recorder.state == .preparing || recorder.state == .finishing)

                Text(settings.meetingRecordingHotKey.displayLabel)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(t("快捷键 \(settings.meetingRecordingHotKey.displayLabel)", "Shortcut \(settings.meetingRecordingHotKey.displayLabel)"))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if recorder.state.isRecording {
                            Circle()
                                .fill(.red)
                                .frame(width: 8, height: 8)
                        }
                        Text(recorder.state.isRecording ? recorder.formattedElapsed : "00:00:00")
                            .font(.title3.monospacedDigit().weight(.semibold))
                    }
                    Text(stateDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if let permission = recorder.missingPermission {
                    Button(permission.settingsButtonTitle(lang)) { permission.openSettings() }
                        .controlSize(.small)
                }
            }

            if recorder.state.isRecording || settings.meetingCaptureSystemAudio || settings.meetingCaptureMicrophone {
                HStack(spacing: 16) {
                    if settings.meetingCaptureSystemAudio {
                        levelMeterBar(title: t("系统音频（对方）", "System Audio"), level: recorder.systemAudioLevel, tint: .yellow)
                    }
                    if settings.meetingCaptureMicrophone {
                        levelMeterBar(title: t("麦克风（本人）", "Microphone"), level: recorder.micAudioLevel, tint: .green)
                    }
                }
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(recorder.state.isRecording ? Color.red.opacity(0.45) : Color.primary.opacity(0.09), lineWidth: 1)
        }
    }

    private func levelMeterBar(title: String, level: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * CGFloat(level)))
                        .animation(.linear(duration: 0.09), value: level)
                }
            }
            .frame(height: 6)
        }
        .frame(maxWidth: .infinity)
    }

    private var captureOptionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(t("录制模式", "Recording Mode"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                OptionButtons(
                    t("录制模式", "Recording Mode"),
                    options: MeetingRecordingMode.allCases.map { .init($0, $0.localizedTitle(lang)) },
                    selection: $settings.meetingRecordingMode
                )
                .disabled(recorder.state.isBusy)

                Spacer(minLength: 0)
            }

            HStack(spacing: 16) {
                Toggle(t("采集系统音频（会议对方声音）", "System Audio (Remote Voices)"), isOn: $settings.meetingCaptureSystemAudio)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(recorder.state.isBusy)

                Toggle(t("同时采集麦克风（本机人声）", "Microphone (Your Voice)"), isOn: $settings.meetingCaptureMicrophone)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(recorder.state.isBusy)
            }

            if onSendToSubtitles != nil {
                HStack(spacing: DS.Space.s) {
                    Toggle(t("录完自动转成字幕", "Make subtitles when recording stops"), isOn: $settings.meetingAutoTranscribe)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    InfoButton(t("停止录制后，录音会自动排进「视频生成字幕」的队列，字幕保存在录音旁边，用下面「这次用的词」。关掉时只录音，之后也可以在列表里点「转字幕」。", "When recording stops, the file joins the subtitle queue; subtitles are saved next to it and use the terms below. Turn this off to only record; you can still choose Make Subtitles in the list later."))
                    Divider().frame(height: 14)
                    SpeakerLabelsControl(settings: settings, onOpenModels: onOpenModels)
                }

                HStack(spacing: 12) {
                    Text(t("这次用的词", "Terms for this job"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .help(t("会上会出现的人名、产品名。转成字幕时先用这些词；和视频字幕共用同一份。", "Names that will come up; used when the recording is transcribed (shared with subtitles)."))
                    SessionTermsEditor(
                        text: $settings.subtitleCustomHotwords,
                        state: recorder.termsEditor,
                        settings: settings,
                        lexiconStore: lexiconStore,
                        style: .compact
                    )
                    .frame(maxWidth: 420)
                    Spacer(minLength: 0)
                }
            }

            if settings.meetingRecordingMode == .audioAndVideo && !recorder.availableDisplays.isEmpty {
                HStack(spacing: 12) {
                    Text(t("录制显示器", "Target Display"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { recorder.selectedDisplayID },
                        set: { recorder.selectedDisplayID = $0 }
                    )) {
                        ForEach(recorder.availableDisplays) { display in
                            Text(display.label).tag(display.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                    .disabled(recorder.state.isBusy)
                }
            }

            HStack(spacing: 12) {
                Text(t("保存目录", "Output Folder"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(settings.meetingOutputDir)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button(t("更改…", "Change…")) {
                    chooseOutputDirectory()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(recorder.state.isBusy)

                Button(t("打开文件夹", "Open Folder")) {
                    let dir = settings.meetingOutputDirectoryURL
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(16)
        .cardSurface()
    }

    private var recordingsListSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("会议录像与录音 (\(recorder.recordings.count))", "Recorded Meetings (\(recorder.recordings.count))"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(t("刷新列表", "Refresh")) {
                    recorder.refreshRecordings(settings: settings)
                }
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)

            if recorder.recordings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary.opacity(0.7))
                    Text(t("暂无录制文件 · 点击上方“开始录制会议”即可自动混合录制并归档", "No recordings yet — click Start Recording above to archive meetings cleanly"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(recorder.recordings) { item in
                            HStack(spacing: 12) {
                                Text(item.fileExtension.uppercased())
                                    .font(.caption2.monospaced().weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        (item.fileExtension == "mp4" ? Color.orange : Color.accentColor).opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .foregroundStyle(item.fileExtension == "mp4" ? .orange : .yellow)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.fileName)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    Text("\(item.formattedDuration) · \(item.formattedSize)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer(minLength: 8)

                                let progress = transcriptionProgress?(item.url)
                                if let progress {
                                    HStack(spacing: DS.Space.xs) {
                                        if progress.failed {
                                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                        } else {
                                            ProgressView().controlSize(.mini)
                                        }
                                        Text(progress.text)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    .help(progress.detail ?? "")
                                }
                                if let subtitle = recorder.subtitleFile(for: item), let onOpenSubtitle {
                                    Button {
                                        onOpenSubtitle(subtitle, item.url)
                                    } label: {
                                        Label(t("字幕", "Subtitles"), systemImage: "captions.bubble.fill")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help(t("打开字幕校对", "Open in the subtitle editor"))

                                    if let onExportMinutes {
                                        Button {
                                            onExportMinutes(subtitle, item)
                                        } label: {
                                            Label(t("纪要", "Minutes"), systemImage: "doc.text")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .help(t("导出 Markdown 会议纪要", "Export Markdown meeting minutes"))
                                    }
                                } else if let onSendToSubtitles, progress == nil || progress?.failed == true {
                                    Button {
                                        onSendToSubtitles(item.url)
                                    } label: {
                                        Label(t("转字幕", "Make Subtitles"), systemImage: "captions.bubble")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                Button {
                                    recorder.openRecording(item)
                                } label: {
                                    Label(t("播放", "Play"), systemImage: "play.fill")
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    recorder.revealInFinder(item)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.caption2)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(t("在 Finder 中显示", "Reveal in Finder"))

                                Button(role: .destructive) {
                                    recorder.deletions.confirm(
                                        title: t("把这段录音移到废纸篓？", "Move this recording to the Trash?"),
                                        message: t("「\(item.fileName)」（\(item.formattedSize)）和它旁边同名的字幕文件会移到废纸篓，可以撤销，也可以在废纸篓里找回。", "\"\(item.fileName)\" (\(item.formattedSize)) and subtitle files with the same name go to the Trash. You can undo or restore them from the Trash."),
                                        confirmTitle: t("移到废纸篓", "Move to Trash")
                                    ) {
                                        recorder.deletions.offerUndo(recorder.deleteRecording(item, settings: settings))
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption2)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(t("移到废纸篓", "Move to Trash"))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .cardSurface()
                        }
                    }
                }
                .pageScrollGutter(bottom: 18)
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var stateDescription: String {
        switch recorder.state {
        case .idle:
            return recorder.statusMessage ?? t("就绪 · 仅录制您指定的音频轨道与画面", "Ready · Records only selected audio & display")
        case .preparing:
            return t("正在初始化 ScreenCaptureKit 采集流…", "Initializing ScreenCaptureKit stream…")
        case .recording:
            return t("录制中（\(settings.meetingRecordingMode.localizedShortLabel(lang))）", "Recording (\(settings.meetingRecordingMode.localizedShortLabel(lang)))")
        case .finishing:
            return t("正在封装文件…", "Finalizing media file…")
        case .error(let msg):
            return msg
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = t("设为保存目录", "Choose Folder")
        if panel.runModal() == .OK, let url = panel.url {
            settings.meetingOutputDir = url.path
            recorder.refreshRecordings(settings: settings)
        }
    }
}
