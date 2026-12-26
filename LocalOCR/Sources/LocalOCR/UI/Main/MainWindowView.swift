import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @Environment(\.openWindow) private var openWindow
    let coordinator: OCRCoordinator
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let mediaConverter: MediaConverterService
    let documentConverter: DocumentConverterService
    let formatConverterUI: FormatConverterUIState
    let colorPickerService: ScreenColorPickerService
    let meetingRecorder: MeetingRecorderService
    let lexiconStore: LexiconStore
    @Bindable var settings: AppSettings
    let mlxManager: MLXServerManager
    let updateChecker: ModelUpdateChecker
    @Bindable var uiState: UIInteractionState
    let openBatchWindow: () -> Void
    let openSubtitleWindow: () -> Void
    let openSettings: () -> Void
    let onStartScrollCapture: () -> Void
    let onStartColorPicker: () -> Void
    let onDroppedURLs: ([URL]) -> Void

    @Namespace private var sidebarSelectionNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 204)
                .background(Color.primary.opacity(0.035))

            Divider()

            detailArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 760, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .destructiveActionHost(uiState.historyActions, lang: lang)
    }

    // MARK: - Left Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                PicktypeAppIconView(size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Picktype")
                        .font(.headline.weight(.bold))
                    Text(uiState.hardwareProfile.chipFamily.displayName(lang: lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ForEach(MainWindowTab.allCases) { tab in
                sidebarButton(tab)
            }

            Spacer(minLength: 10)

            Divider()
                .padding(.horizontal, 12)
                .padding(.bottom, 4)

            VStack(alignment: .leading, spacing: 8) {
                MainSidebarMLXFooter(mlxManager: mlxManager, lang: lang) {
                    coordinator.unloadMLXMemory()
                }

                Button {
                    openSettings()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(t("设置与模型管理…", "Settings & Models…"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }

    private func sidebarButton(_ tab: MainWindowTab) -> some View {
        let selected = uiState.selectedMainTab == tab

        return Button {
            withAnimation(DS.Motion.resolve(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                uiState.selectedMainTab = tab
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .frame(width: 18)
                Text(tab.localizedTitle(lang))
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                MainSidebarTabBadge(
                    tab: tab,
                    selected: selected,
                    batchManager: batchManager,
                    subtitleManager: subtitleManager,
                    mediaConverter: mediaConverter,
                    documentConverter: documentConverter,
                    meetingRecorder: meetingRecorder
                )
            }
            .foregroundStyle(selected ? .black : .primary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 36, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor)
                        .matchedGeometryEffect(
                            id: "main-sidebar-pill",
                            in: sidebarSelectionNS,
                            isSource: !reduceMotion
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }

    // MARK: - Detail Area

    @ViewBuilder
    private var detailArea: some View {
        switch uiState.selectedMainTab {
        case .capture:
            captureWorkspace
        case .batch:
            BatchOCRWindowView(
                settings: settings,
                batchManager: batchManager,
                uiState: uiState,
                lexiconStore: lexiconStore,
                openLexicon: {
                    uiState.lexiconBrowser.section = .session
                    uiState.selectedSettingsTab = .lexicon
                    openSettings()
                }
            )
        case .subtitle:
            SubtitleWindowView(
                settings: settings,
                subtitleManager: subtitleManager,
                lexiconStore: lexiconStore,
                uiState: uiState,
                openSubtitleSettings: {
                    uiState.lexiconBrowser.section = .tree
                    uiState.selectedSettingsTab = .lexicon
                    openSettings()
                },
                openModels: {
                    uiState.openModelLibrary(role: .speakers)
                    openSettings()
                }
            )
        case .convert:
            FormatConverterWorkbenchView(
                mediaService: mediaConverter,
                documentService: documentConverter,
                uiState: formatConverterUI,
                settings: settings,
                isLite: false,
                mlxManager: mlxManager,
                lexiconStore: lexiconStore,
                pipelineTelemetry: uiState.pipelineTelemetry,
                mediaPipelineUI: uiState.mediaPipelineUI,
                documentPipelineUI: uiState.documentPipelineUI,
                onOpenTranslationSettings: {
                    uiState.selectedSettingsTab = .translation
                    openSettings()
                },
                onSendToSubtitles: { url in
                    subtitleManager.addInputs([url], autoStart: true)
                    uiState.selectedMainTab = .subtitle
                }
            )
        case .meeting:
            MeetingRecorderWorkbenchView(
                recorder: meetingRecorder,
                settings: settings,
                lexiconStore: lexiconStore,
                onSendToSubtitles: { url in
                    subtitleManager.addInputs([url], autoStart: true)
                },
                transcriptionProgress: { url in
                    subtitleManager.progressLabel(for: url, lang: lang)
                },
                onOpenSubtitle: { subtitle, media in
                    SubtitleEditorView.open(url: subtitle, outputs: [subtitle], mediaURL: media, session: uiState.subtitleProofread)
                    openWindow(id: "subtitleEditor")
                    NSApp.activate(ignoringOtherApps: true)
                },
                onExportMinutes: { subtitle, item in
                    exportMeetingMinutes(subtitleURL: subtitle, item: item)
                },
                onOpenModels: {
                    uiState.openModelLibrary(role: .speakers)
                    openSettings()
                }
            )
        }
    }

    // MARK: - Capture & Tools Tab

    private var capturePipelineStrip: some View {
        let bp = PipelineBlueprintFactory.screenshotOCR(
            settings: settings,
            isLite: false,
            mlxReady: uiState.envStatusPythonOK
        )
        let snap = uiState.pipelineTelemetry.snapshot(for: .screenshotOCR)
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: uiState.capturePipelineUI,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                switch stage {
                case .shotFreeze:
                    settings.freezeScreenOnCapture = enabled
                case .shotFineMLX:
                    settings.routingMode = enabled ? .auto : .visionOnly
                case .shotTranslate:
                    settings.autoTranslateScreenshot = enabled
                default:
                    break
                }
            },
            onDropInputURLs: { urls in
                if urls.count == 1, OCRCoordinator.isSingleImageFile(urls[0]) {
                    coordinator.processDroppedFile(urls[0])
                } else {
                    onDroppedURLs(urls)
                }
            },
            onPickInput: { coordinator.startScreenshotOCR(hideMainWindowIfNeeded: true) },
            onRun: { coordinator.startScreenshotOCR(hideMainWindowIfNeeded: true) }
        ) { node in
            switch node.id {
            case .shotFreeze:
                Toggle(t("截图瞬间定格屏幕", "Freeze screen on capture"), isOn: $settings.freezeScreenOnCapture)
                    .controlSize(.small)
            case .shotFineMLX:
                Picker(t("识别方式", "Routing"), selection: $settings.routingMode) {
                    ForEach(RoutingMode.allCases) { r in
                        Text(r.localizedDisplayName(lang)).tag(r)
                    }
                }
            case .shotTranslate:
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
                    Toggle(t("译文写入剪贴板", "Copy translation"), isOn: $settings.copyTranslationToClipboard)
                        .controlSize(.small)
                }
            default:
                EmptyView()
            }
        }
    }

    private var captureWorkspace: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(MainWindowTab.capture.localizedTitle(lang))
                        .font(.title3.weight(.bold))
                    Text(MainWindowTab.capture.localizedSubtitle(lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            GeometryReader { geo in
                let isWideTrio = geo.size.width >= 660
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let upgrade = updateChecker.availableUpgrades.first {
                            modelUpgradeBanner(upgrade)
                        }

                        captureTrioDeck(isWide: isWideTrio)
                        capturePipelineStrip
                        universalDropZone
                        translationAndColorsStrip
                        statusBanner

                        if let latest = coordinator.latestItem {
                            livePreviewSplit(latest)
                        } else {
                            emptyWelcomeCard
                        }

                        if coordinator.history.count > 1 {
                            recentHistorySection
                        }
                    }
                }
                .pageScrollGutter(bottom: 20)
                .clipped()
            }
        }
    }

    @ViewBuilder
    private func captureTrioDeck(isWide: Bool) -> some View {
        if isWide {
            HStack(spacing: 12) {
                captureCard
                scrollCard
                colorCard
            }
        } else {
            VStack(spacing: 12) {
                captureCard
                HStack(spacing: 12) {
                    scrollCard
                    colorCard
                }
            }
        }
    }

    private var captureCard: some View {
        AppleTVParallaxSurface(
                id: "main.card.capture",
                store: uiState.parallaxStore,
                maxTiltDegrees: 6.0,
                maxOffset: 4.5,
                cornerRadius: 14,
                accentGlow: Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        coordinator.startScreenshotOCR(hideMainWindowIfNeeded: true)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: parallaxOffset.width * 0.7, y: parallaxOffset.height * 0.7)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("截屏识别", "Screenshot OCR"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.black)
                                    .lineLimit(1)
                                Text(t("自动选择", "Automatic"))
                                    .font(.caption2)
                                    .foregroundStyle(.black.opacity(0.74))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(settings.activeHotKeyLabel)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.black.opacity(0.86))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.14), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        Button {
                            cycleRoutingMode()
                        } label: {
                            Text(routingShortLabel(settings.routingMode))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.black)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            settings.autoTranslateScreenshot.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: settings.autoTranslateScreenshot ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(t("自动翻译", "Auto-Trans"))
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(settings.autoTranslateScreenshot ? 0.24 : 0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.accentColor.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
    }

    private var scrollCard: some View {
        AppleTVParallaxSurface(
                id: "main.card.scroll",
                store: uiState.parallaxStore,
                maxTiltDegrees: 6.0,
                maxOffset: 4.5,
                cornerRadius: 14,
                accentGlow: Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        onStartScrollCapture()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.expand.vertical")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.yellow)
                                .offset(x: parallaxOffset.width * 0.7, y: parallaxOffset.height * 0.7)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("滚动长截屏", "Scroll Capture"))
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                Text(t("实时拼接与裁剪", "Live stitch & crop"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(settings.scrollCaptureHotKey.displayLabel)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        Button {
                            settings.scrollCaptureIncludeShadow.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: settings.scrollCaptureIncludeShadow ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(settings.scrollCaptureIncludeShadow ? .yellow : .secondary)
                                Text(t("窗口阴影", "Shadow"))
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(settings.scrollCaptureIncludeShadow ? 0.14 : 0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            settings.scrollCaptureAutoOCR.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: settings.scrollCaptureAutoOCR ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(settings.scrollCaptureAutoOCR ? .yellow : .secondary)
                                Text(t("边滚边识别", "Live OCR"))
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(settings.scrollCaptureAutoOCR ? 0.14 : 0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
    }

    private var colorCard: some View {
        AppleTVParallaxSurface(
                id: "main.card.color",
                store: uiState.parallaxStore,
                maxTiltDegrees: 6.0,
                maxOffset: 4.5,
                cornerRadius: 14,
                accentGlow: colorPickerService.latestColor?.swiftUIColor ?? Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        onStartColorPicker()
                    } label: {
                        HStack(spacing: 8) {
                            if let latest = colorPickerService.latestColor {
                                Circle()
                                    .fill(latest.swiftUIColor)
                                    .frame(width: 19, height: 19)
                                    .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 1))
                                    .offset(x: parallaxOffset.width * 0.7, y: parallaxOffset.height * 0.7)
                            } else {
                                Image(systemName: "eyedropper.halffull")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.yellow)
                                    .offset(x: parallaxOffset.width * 0.7, y: parallaxOffset.height * 0.7)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("屏幕取色", "Color Picker"))
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                Text(colorPickerService.latestColor?.formatted(as: settings.colorCopyFormat) ?? t("像素放大镜", "Pixel Loupe"))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(settings.colorPickerHotKey.displayLabel)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        Button {
                            cycleColorFormat()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "paintpalette")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.yellow)
                                Text(settings.colorCopyFormat.shortBadge)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.09), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if let latest = colorPickerService.latestColor {
                            Button {
                                colorPickerService.copy(latest, format: settings.colorCopyFormat, playSound: settings.playSound)
                                uiState.flashCopied("main.color.latest")
                            } label: {
                                Label(
                                    uiState.copiedID == "main.color.latest" ? t("已复制", "Copied") : t("复制", "Copy"),
                                    systemImage: uiState.copiedID == "main.color.latest" ? "checkmark" : "doc.on.doc"
                                )
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.09), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
    }

    private var universalDropZone: some View {
        Button {
            pickAnySupportedFiles()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: uiState.mainDropTargeted ? "tray.and.arrow.down.fill" : "square.and.arrow.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(uiState.mainDropTargeted ? .yellow : .secondary)
                    .frame(width: 32, height: 32)
                    .background(
                        uiState.mainDropTargeted ? .yellow.opacity(0.18) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(t("点击选择或拖入任意文件自动处理", "Click or Drop Any File to Auto-Process"))
                        .font(.subheadline.weight(.semibold))
                    Text(t("图片直接识别；PDF 和漫画去批量识别；音视频去字幕", "Images are read here; PDFs and manga go to Batch; media goes to Subtitles"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Text(t("选择文件…", "Browse…"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.88), in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                uiState.mainDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        uiState.mainDropTargeted ? Color.accentColor : Color.primary.opacity(0.14),
                        style: StrokeStyle(lineWidth: uiState.mainDropTargeted ? 1.8 : 1, dash: [6, 4])
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $uiState.mainDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
    }

    private var translationAndColorsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle(isOn: $settings.autoTranslateScreenshot) {
                    Text(t("截图后自动翻译", "Auto-Translate"))
                        .font(.caption.weight(.semibold))
                }
                .toggleStyle(.checkbox)

                Picker("", selection: $settings.translationTargetLang) {
                    ForEach(TranslationLanguage.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .labelsHidden()
                .frame(width: 96)

                Picker("", selection: $settings.translationEngine) {
                    ForEach(TranslationEngine.allCases.filter { $0 != .appleOffline }) { engine in
                        Text(engine.localizedShortLabel(lang)).tag(engine)
                    }
                }
                .labelsHidden()
                .frame(width: 118)

                Toggle(isOn: $settings.copyTranslationToClipboard) {
                    Text(t("剪贴板写入译文", "Copy Translation"))
                        .font(.caption)
                }
                .toggleStyle(.checkbox)

                Spacer(minLength: 4)
            }

            if !colorPickerService.recentColors.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal chip row, indicator hidden
                    HStack(spacing: 8) {
                        Text(t("近期取色", "Recent Colors"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(colorPickerService.recentColors.prefix(8)) { color in
                            let label = color.formatted(as: settings.colorCopyFormat)
                            let copyKey = "main.swatch.\(color.id.uuidString)"
                            Button {
                                colorPickerService.copy(color, format: settings.colorCopyFormat, playSound: settings.playSound)
                                uiState.flashCopied(copyKey)
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(color.swiftUIColor)
                                        .frame(width: 11, height: 11)
                                        .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 0.7))
                                    Text(uiState.copiedID == copyKey ? t("已复制", "Copied") : label)
                                        .font(.caption2.monospaced().weight(.medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            statusIcon
            Text(statusDescription)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 4)
            if !coordinator.history.isEmpty {
                Button(t("清空记录", "Clear")) {
                    uiState.historyActions.offerUndo(coordinator.clearHistory())
                }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func livePreviewSplit(_ item: OCRHistoryItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(t("识别原文", "OCR Result"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.engineLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.yellow.opacity(0.16), in: Capsule())
                    Spacer(minLength: 4)
                    if item.isRefiningMLX {
                        ProgressView().controlSize(.mini)
                    }
                }

                ScrollView {
                    Text(item.currentText.isEmpty ? t("（无文本）", "(Empty)") : item.currentText)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .macOSInnerTextScrollGutter(trailing: 12)
                .clipped()
                .frame(minHeight: 190, maxHeight: 360)

                HStack(spacing: 8) {
                    Button {
                        coordinator.copy(itemID: item.id, format: .plainText)
                        uiState.flashCopied("main.plain.\(item.id)")
                    } label: {
                        Label(
                            uiState.copiedID == "main.plain.\(item.id)" ? t("已复制", "Copied") : t("复制纯文本", "Copy Text"),
                            systemImage: uiState.copiedID == "main.plain.\(item.id)" ? "checkmark" : "doc.on.doc"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        coordinator.copy(itemID: item.id, format: .markdown)
                        uiState.flashCopied("main.md.\(item.id)")
                    } label: {
                        Label(
                            uiState.copiedID == "main.md.\(item.id)" ? t("已复制", "Copied") : "Markdown",
                            systemImage: uiState.copiedID == "main.md.\(item.id)" ? "checkmark" : "number"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !item.isRefiningMLX {
                        Button {
                            coordinator.reprocessWithMLX(itemID: item.id)
                        } label: {
                            Label(t("精识别", "Refine"), systemImage: "sparkles")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(t("翻译结果", "Translation"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let badge = item.translationEngineLabel {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.green.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if item.isTranslating {
                        ProgressView().controlSize(.mini)
                    }
                }

                ScrollView {
                    if let translated = item.translatedText, !translated.isEmpty {
                        Text(translated)
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let failure = item.translationError {
                        TranslationErrorNote(message: failure, lang: lang)
                    } else {
                        Text(item.isTranslating ? t("正在翻译…", "Translating…") : t("点击下方按钮即可翻译", "Click Translate below to translate"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                    }
                }
                .macOSInnerTextScrollGutter(trailing: 12)
                .clipped()
                .frame(minHeight: 190, maxHeight: 360)

                HStack(spacing: 8) {
                    Button {
                        coordinator.translateHistoryItem(id: item.id, overwriteClipboardIfConfigured: true)
                    } label: {
                        Label(
                            item.translationError != nil ? t("重试", "Retry") : (item.translatedText == nil ? t("立即翻译", "Translate") : t("重新翻译", "Re-translate")),
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(item.isTranslating)

                    if item.translatedText != nil {
                        Button {
                            coordinator.copyTranslation(itemID: item.id)
                            uiState.flashCopied("main.tr.\(item.id)")
                        } label: {
                            Label(
                                uiState.copiedID == "main.tr.\(item.id)" ? t("已复制", "Copied") : t("复制译文", "Copy Translation"),
                                systemImage: uiState.copiedID == "main.tr.\(item.id)" ? "checkmark" : "doc.on.doc"
                            )
                            .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    private var emptyWelcomeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.title3)
                    .foregroundStyle(.yellow)
                Text(t("快捷键", "Shortcuts"))
                    .font(.subheadline.weight(.semibold))
            }
            WrappingFlowLayout(horizontalSpacing: 14, verticalSpacing: 8) {
                quickShortcutTip(key: settings.activeHotKeyLabel, desc: t("截屏识别", "Capture & recognise"))
                quickShortcutTip(key: settings.scrollCaptureHotKey.displayLabel, desc: t("长截屏", "Scrolling capture"))
                quickShortcutTip(key: settings.colorPickerHotKey.displayLabel, desc: t("屏幕取色", "Color picker"))
                quickShortcutTip(key: settings.meetingRecordingHotKey.displayLabel, desc: t("会议录制", "Meeting recording"))
            }
            Text(t(
                "结果显示在上方；批量识别、字幕和会议录制在左边栏",
                "Results appear above; batch, subtitles and meeting recording are in the sidebar"
            ))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func quickShortcutTip(key: String, desc: String) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.09), in: Capsule())
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("最近识别记录", "Recent History"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(coordinator.history.dropFirst().prefix(5)) { item in
                HStack(spacing: 12) {
                    Text(item.engineLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: Capsule())

                    Text(item.previewLine)
                        .font(.caption)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Button {
                        coordinator.copy(itemID: item.id, format: item.activeFormat)
                        uiState.flashCopied("main.hist.\(item.id)")
                    } label: {
                        Image(systemName: uiState.copiedID == "main.hist.\(item.id)" ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .textItemActions(
                    item.currentText,
                    secondary: item.translatedText.map { (t("复制译文", "Copy translation"), $0) },
                    lang: lang
                )
            }
        }
    }

    private func modelUpgradeBanner(_ upgrade: ModelUpgradeSuggestion) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.body)
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 0) {
                Text(t("发现直系模型更新：\(upgrade.candidateDisplayName)", "Model Update Available: \(upgrade.candidateDisplayName)"))
                    .font(.caption.weight(.semibold))
                Text(upgrade.localizedSummary(lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(t("前往模型下载", "Model Library")) {
                uiState.selectedSettingsTab = .modelLibrary
                openSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                updateChecker.dismiss(upgrade, settings: settings)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.yellow.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Helpers

    @ViewBuilder
    private var statusIcon: some View {
        switch coordinator.status {
        case .capturing, .analyzingVision, .visionCopiedRefiningMLX:
            ProgressView().controlSize(.small)
        case .completedVision, .completedMLX:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .fallbackVision, .emptyCapture:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .error:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .idle:
            Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
        }
    }

    private var statusDescription: String {
        switch coordinator.status {
        case .idle:
            return t("就绪", "Ready")
        case .capturing:
            return t("请在屏幕上框选识别区域…", "Select screen region to recognize…")
        case .analyzingVision:
            return t("正在识别…", "Recognizing…")
        case .visionCopiedRefiningMLX(_, let reasons):
            return t("已识别并复制；正在用本机模型精识别（\(reasons.joined(separator: "、"))）", "Copied Vision text; refining with MLX (\(reasons.joined(separator: ", ")))")
        case .completedVision(let ms, let chars, _):
            return t("Vision 完成：\(chars) 字，耗时 \(ms) ms", "Vision done: \(chars) chars in \(ms) ms")
        case .completedMLX(let sec, let chars, let isMD, let overwritten, _):
            let kind = isMD ? "Markdown" : t("纯文本", "Plain Text")
            let tail = overwritten ? t(" · 已更新剪贴板", " · Clipboard updated") : ""
            return String(format: t("MLX 完成（%@）：%d 字，耗时 %.2f s%@", "MLX done (%@): %d chars in %.2fs%@"), kind, chars, sec, tail)
        case .fallbackVision(let reason, _):
            return t("已保留 Vision 结果：\(reason)", "Kept Vision result: \(reason)")
        case .emptyCapture:
            return t("未识别到有效文字", "No text detected")
        case .error(let msg):
            return t("失败：\(msg)", "Failed: \(msg)")
        }
    }

    private func cycleRoutingMode() {
        let all = RoutingMode.allCases
        guard let idx = all.firstIndex(of: settings.routingMode) else { return }
        settings.routingMode = all[(idx + 1) % all.count]
    }

    private func routingShortLabel(_ mode: RoutingMode) -> String {
        switch mode {
        case .auto: t("自动", "Auto")
        case .visionOnly: t("仅 Vision", "Vision")
        case .alwaysMLX: t("始终 MLX", "MLX")
        }
    }

    private func cycleColorFormat() {
        let all = ColorCopyFormat.allCases
        guard let idx = all.firstIndex(of: settings.colorCopyFormat) else { return }
        settings.colorCopyFormat = all[(idx + 1) % all.count]
    }

    private func pickAnySupportedFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = t("导入并处理", "Import")
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            routeFilesAndSwitchTabIfNeeded(panel.urls)
        }
    }

    private func routeFilesAndSwitchTabIfNeeded(_ urls: [URL]) {
        onDroppedURLs(urls)
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                } else {
                    url = nil
                }
                guard let resolvedURL = url else { return }
                Task { @MainActor in
                    routeFilesAndSwitchTabIfNeeded([resolvedURL])
                }
            }
        }
        return matched
    }

    private func exportMeetingMinutes(subtitleURL: URL, item: MeetingRecordingItem) {
        let stem = subtitleURL.deletingPathExtension().lastPathComponent
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(stem)_minutes.md"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }
        do {
            let doc = try SubtitleEditDocument.load(fileURL: subtitleURL, outputs: [subtitleURL], mediaURL: item.url)
            let speakers = SpeakerNamesFile.load(for: subtitleURL) ?? []
            let md = MeetingMinutesExporter.renderMarkdown(
                cues: doc.cues,
                knownSpeakers: speakers,
                options: MeetingMinutesOptions(
                    title: stem,
                    recordedAt: Date(),
                    durationText: item.formattedDuration,
                    language: lang,
                    includeTimestamps: true,
                    mergeConsecutiveSpeakerTurns: true,
                    aiSummaryMarkdown: nil
                )
            )
            try Data(md.utf8).write(to: destURL, options: .atomic)
            meetingRecorder.setStatusMessage(t("会议纪要已导出：\(destURL.lastPathComponent)", "Exported meeting minutes: \(destURL.lastPathComponent)"))
        } catch {
            meetingRecorder.setStatusMessage(t("导出纪要失败：\(error.localizedDescription)", "Failed to export minutes: \(error.localizedDescription)"))
        }
    }
}

// MARK: - Isolated Sidebar Subviews (prevents parent MainWindowView re-evaluation on queue/model ticks)

private struct MainSidebarTabBadge: View {
    let tab: MainWindowTab
    let selected: Bool
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let mediaConverter: MediaConverterService
    let documentConverter: DocumentConverterService
    let meetingRecorder: MeetingRecorderService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isRecordingMeeting = tab == .meeting && meetingRecorder.state.isRecording
        let badgeCount: Int = switch tab {
        case .capture: 0
        case .batch: batchManager.items.count
        case .subtitle: subtitleManager.items.count
        case .convert: mediaConverter.items.count + documentConverter.items.count
        case .meeting: meetingRecorder.recordings.count
        }
        if isRecordingMeeting {
            Image(systemName: "circle.fill")
                .font(.system(size: 7))
                .foregroundStyle(.red)
                .symbolEffect(.pulse, isActive: !reduceMotion)
        } else if badgeCount > 0 {
            Text("\(badgeCount)")
                .font(.caption2.monospaced().weight(.bold))
                .numericMetricText()
                .padding(.horizontal, 4)
                .padding(.vertical, 0)
                .background(selected ? Color.black.opacity(0.22) : Color.primary.opacity(0.10), in: Capsule())
        }
    }
}

private struct MainSidebarMLXFooter: View {
    let mlxManager: MLXServerManager
    let lang: AppLanguage
    let onFree: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var statusColor: Color {
        switch mlxManager.status {
        case .stopped: .secondary
        case .starting, .unloading: .orange
        case .warm: .green
        case .error: .red
        }
    }

    private var isTransitioning: Bool {
        switch mlxManager.status {
        case .starting, .unloading: true
        default: false
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
                .opacity(isTransitioning && !reduceMotion ? 0.65 : 1.0)
                .animation(DS.Motion.resolve(DS.Motion.gentle, reduceMotion: reduceMotion), value: statusColor)
            Text("\(t("本地模型", "Local models")) · \(mlxManager.status.localizedDisplayText(lang))")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if mlxManager.status.isWarm {
                Button(t("释放", "Free")) {
                    onFree()
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
    }
}
