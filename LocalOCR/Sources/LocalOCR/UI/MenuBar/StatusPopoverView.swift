import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct StatusPopoverView: View {
    let coordinator: OCRCoordinator
    let batchManager: BatchOCRManager
    let subtitleManager: SubtitleManager
    let mlxManager: MLXServerManager
    let colorPickerService: ScreenColorPickerService
    let meetingRecorder: MeetingRecorderService
    @Bindable var settings: AppSettings
    let updateChecker: ModelUpdateChecker
    let uiState: UIInteractionState
    let isEditMode: Bool
    let studioState: PopoverStudioState?
    let notices: () -> [PopoverNotice]
    let closePopover: () -> Void
    let closePopoverImmediately: () -> Void
    let openUploadBatch: () -> Void
    let openUploadSubtitle: () -> Void
    let openBatchWindow: () -> Void
    let openSubtitleWindow: () -> Void
    let openMeetingTab: () -> Void
    let openConvertTab: () -> Void
    let openMainWindow: () -> Void
    let openSettings: () -> Void
    let onStartColorPicker: () -> Void
    let onStartScrollCapture: () -> Void
    let onDroppedURLs: ([URL]) -> Void
    let onLayoutModeChanged: () -> Void

    init(
        coordinator: OCRCoordinator,
        batchManager: BatchOCRManager,
        subtitleManager: SubtitleManager,
        mlxManager: MLXServerManager,
        colorPickerService: ScreenColorPickerService,
        meetingRecorder: MeetingRecorderService = MeetingRecorderService(),
        settings: AppSettings,
        updateChecker: ModelUpdateChecker,
        uiState: UIInteractionState,
        isEditMode: Bool = false,
        studioState: PopoverStudioState? = nil,
        notices: @escaping () -> [PopoverNotice] = { [] },
        closePopover: @escaping () -> Void,
        closePopoverImmediately: (() -> Void)? = nil,
        openUploadBatch: @escaping () -> Void,
        openUploadSubtitle: @escaping () -> Void,
        openBatchWindow: @escaping () -> Void,
        openSubtitleWindow: @escaping () -> Void,
        openMeetingTab: @escaping () -> Void = {},
        openConvertTab: @escaping () -> Void = {},
        openMainWindow: @escaping () -> Void,
        openSettings: @escaping () -> Void,
        onStartColorPicker: @escaping () -> Void,
        onStartScrollCapture: @escaping () -> Void,
        onDroppedURLs: @escaping ([URL]) -> Void,
        onLayoutModeChanged: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.batchManager = batchManager
        self.subtitleManager = subtitleManager
        self.mlxManager = mlxManager
        self.colorPickerService = colorPickerService
        self.meetingRecorder = meetingRecorder
        self.settings = settings
        self.updateChecker = updateChecker
        self.uiState = uiState
        self.isEditMode = isEditMode
        self.studioState = studioState
        self.notices = notices
        self.closePopover = closePopover
        self.closePopoverImmediately = closePopoverImmediately ?? closePopover
        self.openUploadBatch = openUploadBatch
        self.openUploadSubtitle = openUploadSubtitle
        self.openBatchWindow = openBatchWindow
        self.openSubtitleWindow = openSubtitleWindow
        self.openMeetingTab = openMeetingTab
        self.openConvertTab = openConvertTab
        self.openMainWindow = openMainWindow
        self.openSettings = openSettings
        self.onStartColorPicker = onStartColorPicker
        self.onStartScrollCapture = onStartScrollCapture
        self.onDroppedURLs = onDroppedURLs
        self.onLayoutModeChanged = onLayoutModeChanged
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDropTargeted: Bool { uiState.popoverDropTargeted }

    private var shouldShowSplitTranslation: Bool {
        guard let latest = coordinator.latestItem else { return false }
        return settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating || latest.translationError != nil
    }

    private var displayedWidgets: [PopoverWidgetID] {
        if isEditMode, let studioState {
            if studioState.activeDragWidget != nil || !studioState.liveWidgets.isEmpty {
                return studioState.liveWidgets
            }
        }
        return settings.popoverWidgets.isEmpty ? PopoverLayoutPreset.fullStudio.widgets : settings.popoverWidgets
    }

    private func resolvedSpan(for widget: PopoverWidgetID) -> PopoverWidgetSpan {
        let stored = settings.widgetSpan(for: widget)
        if isEditMode, let studioState {
            return studioState.span(for: widget, fallback: stored)
        }
        return stored
    }

    var body: some View {
        let activeList = displayedWidgets
        let spanSignature = activeList.map { "\($0.rawValue):\(resolvedSpan(for: $0).badgeText)" }.joined(separator: "|")

        GeometryReader { geo in
            let width = geo.size.width
            let isCompact = width < 430
            let isSlender = width < 330
            let contentWidth = max(210, width - 32)
            let gridColumns = PopoverWidgetSpan.gridColumns(forContentWidth: contentWidth)
            let metrics = ControlCenterGridMetrics(
                availableWidth: contentWidth,
                columns: gridColumns,
                rowHeight: 76,
                spacing: 12
            )
            let gridSpacing = metrics.spacing
            let rowHeight = metrics.rowHeight
            let cellWidth = metrics.cellWidth

            VStack(alignment: .leading, spacing: 8) {
                headerRow(isCompact: isCompact)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                if !isEditMode {
                    PopoverNoticeList(notices())
                        .padding(.horizontal, 16)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    if activeList.isEmpty && isEditMode {
                        Text(t("将右侧组件拖入此处", "Drop widgets from the right library here"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
                            }
                    } else {
                        ControlCenterGridLayout(columns: gridColumns, rowHeight: rowHeight, spacing: gridSpacing) {
                            ForEach(activeList) { widget in
                                let span = resolvedSpan(for: widget)
                                let visibleSpan = PopoverWidgetSpan(cols: min(gridColumns, span.cols), rows: span.rows)
                                let exactSize = metrics.size(for: visibleSpan)
                                wrappedWidgetView(
                                    widget,
                                    span: span,
                                    visibleSpan: visibleSpan,
                                    gridColumns: gridColumns,
                                    cellWidth: cellWidth,
                                    rowHeight: rowHeight,
                                    gridSpacing: gridSpacing,
                                    isCompact: isCompact,
                                    isSlender: isSlender
                                )
                                .frame(width: exactSize.width, height: exactSize.height)
                                .layoutValue(key: PopoverGridSpanKey.self, value: span)
                            }
                        }
                        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: activeList)
                        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: spanSignature)
                        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: gridColumns)
                    }
                }
                .macOSScrollGutter(leading: 14, trailing: 18, top: 8, bottom: 8, indicatorTrailing: 3, indicatorVertical: 6)
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()
                    .opacity(0.26)
                    .padding(.horizontal, 16)

                footerRow(isSlender: isSlender)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .allowsHitTesting(!isEditMode)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if !isEditMode {
                    PopoverResizeGrip()
                        .padding(.trailing, 4)
                        .padding(.bottom, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        .destructiveActionHost(uiState.historyActions, lang: lang)
        .onChange(of: shouldShowSplitTranslation) { _, _ in
            onLayoutModeChanged()
        }
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { !isEditMode && uiState.popoverDropTargeted },
            set: { if !isEditMode { uiState.popoverDropTargeted = $0 } }
        )) { providers in
            guard !isEditMode else { return false }
            return handleDrop(providers: providers)
        }
    }

    // MARK: - Header & Widgets

    private func headerRow(isCompact: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                PicktypeAppIconView(size: 20)
                Text("Picktype")
                    .font(.headline)
            }
            Spacer()
            HStack(spacing: 4) {
                Circle()
                    .fill(mlxDotColor)
                    .frame(width: 7, height: 7)
                Text(isCompact ? mlxManager.status.localizedDisplayText(lang) : "MLX \(mlxManager.status.localizedDisplayText(lang))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if mlxManager.status.isWarm {
                    HoverGlassPillButton(
                        id: "popover-unload",
                        title: t("释放", "Unload"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.unloadMLXMemory()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func wrappedWidgetView(
        _ widget: PopoverWidgetID,
        span: PopoverWidgetSpan,
        visibleSpan: PopoverWidgetSpan,
        gridColumns: Int,
        cellWidth: CGFloat,
        rowHeight: CGFloat,
        gridSpacing: CGFloat,
        isCompact: Bool,
        isSlender: Bool
    ) -> some View {
        if !isEditMode {
            widgetView(widget, span: visibleSpan, isCompact: isCompact, isSlender: isSlender)
        } else {
            PopoverWidgetEditWrapper(
                widget: widget,
                currentSpan: visibleSpan,
                gridColumns: gridColumns,
                cellWidth: cellWidth,
                rowHeight: rowHeight,
                gridSpacing: gridSpacing,
                isEditMode: true,
                canRemove: displayedWidgets.count > 1,
                lang: lang,
                studioState: studioState,
                currentWidgetsProvider: { settings.popoverWidgets },
                onCommitSpan: { committedSpan in
                    settings.setWidgetSpan(committedSpan, for: widget)
                },
                onRemove: {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                        settings.popoverWidgets.removeAll { $0 == widget }
                        studioState?.liveWidgets = settings.popoverWidgets
                    }
                },
                onCommitWidgets: { committed in
                    settings.popoverWidgets = committed
                }
            ) {
                widgetView(widget, span: visibleSpan, isCompact: isCompact, isSlender: isSlender)
            }
        }
    }

    @ViewBuilder
    private func widgetView(_ widget: PopoverWidgetID, span: PopoverWidgetSpan, isCompact: Bool, isSlender: Bool) -> some View {
        switch widget {
        case .captureHero:
            captureHeroWidget(span: span)
        case .scrollCapture:
            ScrollCapturePopoverWidget(
                span: span,
                hotKeyLabel: settings.scrollCaptureHotKey.displayLabel,
                includeShadow: settings.scrollCaptureIncludeShadow,
                autoOCREnabled: settings.scrollCaptureAutoOCR,
                supportsOCR: true,
                parallaxStore: uiState.parallaxStore,
                isEditMode: isEditMode,
                lang: lang,
                onToggleShadow: {
                    settings.scrollCaptureIncludeShadow.toggle()
                },
                onToggleAutoOCR: {
                    settings.scrollCaptureAutoOCR.toggle()
                }
            ) {
                closePopover()
                onStartScrollCapture()
            }
        case .colorPicker:
            ColorPickerPopoverWidget(
                span: span,
                hotKeyLabel: settings.colorPickerHotKey.displayLabel,
                colorService: colorPickerService,
                copyFormat: settings.colorCopyFormat,
                parallaxStore: uiState.parallaxStore,
                isEditMode: isEditMode,
                lang: lang,
                playSound: settings.playSound,
                onCycleFormat: {
                    let all = ColorCopyFormat.allCases
                    if let idx = all.firstIndex(of: settings.colorCopyFormat) {
                        settings.colorCopyFormat = all[(idx + 1) % all.count]
                    }
                }
            ) {
                closePopover()
                onStartColorPicker()
            }
        case .meetingRecorder:
            MeetingRecorderPopoverWidget(
                span: span,
                recorder: meetingRecorder,
                mode: settings.meetingRecordingMode,
                hotKeyLabel: settings.meetingRecordingHotKey.displayLabel,
                parallaxStore: uiState.parallaxStore,
                isEditMode: isEditMode,
                lang: lang,
                onToggleRecording: {
                    meetingRecorder.toggleRecording(settings: settings)
                },
                onCycleMode: {
                    settings.meetingRecordingMode = settings.meetingRecordingMode == .audioOnly ? .audioAndVideo : .audioOnly
                },
                onOpenWorkbench: {
                    closePopover()
                    openMeetingTab()
                },
                autoTranscribe: Binding(
                    get: { settings.meetingAutoTranscribe },
                    set: { settings.meetingAutoTranscribe = $0 }
                ),
                speakerLabels: Binding(
                    get: { settings.subtitleSpeakerLabels },
                    set: { settings.subtitleSpeakerLabels = $0 }
                )
            )
        case .mediaConverter:
            AppleTVParallaxButton(
                id: "tile-media-convert",
                store: uiState.parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode,
                action: {
                    closePopover()
                    openConvertTab()
                }
            ) { parallax, hovered in
                Group {
                    if span.cols == 1 && span.rows == 1 {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.tint)
                                .offset(x: parallax.width * 0.6, y: parallax.height * 0.6)
                            Text(t("转换", "Convert"))
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.tint)
                                .offset(x: parallax.width * 0.6, y: parallax.height * 0.6)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("格式转换", "Convert"))
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("MP4 / FLAC / GIF")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, DS.Space.m)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(hovered ? 0.11 : 0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(hovered ? 0.22 : 0.10), lineWidth: 1)
                }
            }
        case .batchEntry, .subtitleEntry:
            entryWidgetView(widget, span: span)
        case .translationControls:
            translationControlBar(span: span, isSlender: isSlender)
        case .statusBanner:
            statusBanner(span: span)
        case .latestResult:
            latestResultWidget(span: span, isCompact: isCompact || span.cols < 4)
        case .dropZone:
            dropZoneCard(span: span)
        case .recentHistory:
            recentHistoryWidget(span: span)
        case .mlxStatusBar:
            mlxStatusBarWidget(span: span)
        }
    }

    private func cycleRoutingMode() {
        let all = RoutingMode.allCases
        if let idx = all.firstIndex(of: settings.routingMode) {
            settings.routingMode = all[(idx + 1) % all.count]
        }
    }

    private func shortRoutingLabel(_ mode: RoutingMode) -> String {
        switch mode {
        case .auto: t("自动", "Auto")
        case .visionOnly: "Vision"
        case .alwaysMLX: "MLX"
        }
    }

    @ViewBuilder
    private func captureHeroWidget(span: PopoverWidgetSpan) -> some View {
        let triggerCapture: () -> Void = {
            closePopoverImmediately()
            coordinator.startScreenshotOCR(hideMainWindowIfNeeded: false)
        }

        if span.rows >= 2 || span.cols >= 3 {
            // Expanded card with Apple TV parallax + live interactive Routing & Translate switches
            AppleTVParallaxSurface(
                id: "popover-capture-parallax",
                store: uiState.parallaxStore,
                maxTiltDegrees: 5.5,
                maxOffset: 5.0,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode
            ) { parallax, hovered in
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: triggerCapture) {
                        HStack(spacing: 8) {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: span.rows >= 2 ? 18 : 16, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: parallax.width * 0.9, y: parallax.height * 0.9)

                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("截屏识别", "Capture OCR"))
                                    .font((span.rows >= 2 ? Font.headline : Font.body).weight(.bold))
                                    .foregroundStyle(.black)
                                    .lineLimit(1)
                                    .offset(x: parallax.width * 0.5, y: parallax.height * 0.5)
                                if span.rows >= 2 {
                                    Text(t("自动选择识别方式", "Automatic recognition"))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.black.opacity(0.76))
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 2)
                            Text(settings.activeHotKeyLabel)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.black.opacity(0.88))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.14), in: Capsule())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if span.rows >= 2 {
                        Spacer(minLength: 2)
                    }

                    HStack(spacing: 8) {
                        Button(action: cycleRoutingMode) {
                            Text(shortRoutingLabel(settings.routingMode))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(t("点击切换截屏 OCR 调度策略", "Click to cycle OCR routing mode"))

                        Button {
                            settings.autoTranslateScreenshot.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: settings.autoTranslateScreenshot ? "checkmark.circle.fill" : "circle")
                                Text(t("自动翻译", "Translate"))
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(settings.autoTranslateScreenshot ? 0.24 : 0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(t("点击开关截屏后自动翻译", "Toggle auto-translate after capture"))

                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, span.rows >= 2 ? 11 : 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(hovered ? 0.98 : 0.92),
                            Color.accentColor.opacity(hovered ? 0.90 : 0.84),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        } else {
            AppleTVParallaxButton(
                id: "popover-capture-parallax",
                store: uiState.parallaxStore,
                maxTiltDegrees: 5.5,
                maxOffset: 5.0,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode,
                action: triggerCapture
            ) { parallax, hovered in
                Group {
                    if span.cols == 1 {
                        VStack(spacing: 4) {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 24, height: 24)
                                .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                            Text(PopoverWidgetID.captureHero.compactTileTitle(lang))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: parallax.width * 1.0, y: parallax.height * 1.0)
                            Text(t("截屏识别", "Capture OCR"))
                                .font(.body.weight(.bold))
                                .foregroundStyle(.black)
                                .lineLimit(1)
                                .offset(x: parallax.width * 0.55, y: parallax.height * 0.55)
                            Spacer(minLength: 2)
                            Text(settings.activeHotKeyLabel)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.black.opacity(0.88))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.14), in: Capsule())
                                .offset(x: parallax.width * 0.35, y: parallax.height * 0.35)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(hovered ? 0.98 : 0.92),
                            Color.accentColor.opacity(hovered ? 0.90 : 0.84),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
    }

    @ViewBuilder
    private func entryWidgetView(_ widget: PopoverWidgetID, span: PopoverWidgetSpan) -> some View {
        let isBatch = (widget == .batchEntry)
        let icon = isBatch ? "doc.badge.plus" : "captions.bubble.fill"
        let count = isBatch ? batchManager.items.count : subtitleManager.items.count
        let action = isBatch ? openUploadBatch : openUploadSubtitle
        let openWorkbench = isBatch ? openBatchWindow : openSubtitleWindow
        let shortTitle = widget.compactTileTitle(lang)
        let fullTitle = isBatch ? t("批量 OCR / 漫画翻译", "Batch OCR / Manga") : t("视频生成字幕", "Video Subtitles")
        let subTitle = isBatch ? t("PDF / 漫画 CBZ / 图片", "PDF / CBZ / Images") : t("音视频或 .srt / .ass", "Media or .srt / .ass")

        if span.rows >= 2 || span.cols >= 3 {
            // Expanded interactive surface with import action + quick option toggle + open workbench
            AppleTVParallaxSurface(
                id: isBatch ? "popover-upload-batch" : "popover-upload-subtitle",
                store: uiState.parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode
            ) { parallax, _ in
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: action) {
                        HStack(spacing: 8) {
                            Image(systemName: icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.tint)
                                .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(fullTitle)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Text(subTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2.monospaced().weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.tint.opacity(0.18), in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if span.rows >= 2 { Spacer(minLength: 2) }

                    HStack(spacing: 8) {
                        if isBatch {
                            Button {
                                settings.batchTranslateEnabled.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: settings.batchTranslateEnabled ? "checkmark.circle.fill" : "circle")
                                    Text(t("同步翻译", "Translate"))
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(settings.batchTranslateEnabled ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08), in: Capsule())
                                .foregroundStyle(settings.batchTranslateEnabled ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                let all = SubtitleTranslateMode.allCases
                                if let idx = all.firstIndex(of: settings.subtitleTranslateMode) {
                                    settings.subtitleTranslateMode = all[(idx + 1) % all.count]
                                }
                            } label: {
                                Text(settings.subtitleTranslateMode.localizedDisplayName(lang))
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(settings.subtitleTranslateMode != .none ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08), in: Capsule())
                                    .foregroundStyle(settings.subtitleTranslateMode != .none ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button(action: openWorkbench) {
                            Text(t("工作台", "Window"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, span.rows >= 2 ? 10 : 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
                }
            }
        } else {
            // 1x1 or 2x1: Native Apple TV parallax tile filling 100% height cleanly!
            AppleTVParallaxButton(
                id: isBatch ? "popover-upload-batch" : "popover-upload-subtitle",
                store: uiState.parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode,
                action: action
            ) { parallax, _ in
                Group {
                    if span.cols == 1 {
                        VStack(spacing: 4) {
                            Image(systemName: icon)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.tint)
                                .frame(width: 24, height: 24)
                                .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                            Text(shortTitle)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2.monospaced().weight(.bold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 0)
                                    .background(.tint.opacity(0.22), in: Capsule())
                                    .padding(8)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: icon)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.tint)
                                .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(shortTitle)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Text(isBatch ? "PDF / CBZ" : "SRT / MP4")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2.monospaced().weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.tint.opacity(0.18), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
                }
            }
            .help(fullTitle)
        }
    }

    @ViewBuilder
    private func translationControlBar(span: PopoverWidgetSpan, isSlender: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if span.cols <= 3 || span.rows >= 2 {
                HStack(spacing: 8) {
                    autoTranslateToggleChip
                    targetLanguagePicker
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    copyTranslationToggleChip
                    if !isSlender && settings.translationPersona != .general {
                        personaBadge
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 8) {
                    autoTranslateToggleChip
                    targetLanguagePicker
                    copyTranslationToggleChip
                    if settings.translationPersona != .general {
                        personaBadge
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    private var autoTranslateToggleChip: some View {
        Button {
            settings.autoTranslateScreenshot.toggle()
            if settings.autoTranslateScreenshot,
               let latest = coordinator.latestItem,
               latest.translatedText == nil && !latest.isTranslating {
                coordinator.translateHistoryItem(id: latest.id)
            }
            onLayoutModeChanged()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: settings.autoTranslateScreenshot ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(settings.autoTranslateScreenshot ? Color.accentColor : Color.secondary)
                Text(t("截图翻译", "Translate"))
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                settings.autoTranslateScreenshot ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private var targetLanguagePicker: some View {
        Picker("", selection: $settings.translationTargetLang) {
            ForEach(TranslationLanguage.allCases) { item in
                Text(item.displayName).tag(item)
            }
        }
        .labelsHidden()
        .frame(width: 96)
        .onChange(of: settings.translationTargetLang) { _, _ in
            if settings.autoTranslateScreenshot, let latest = coordinator.latestItem {
                coordinator.translateHistoryItem(id: latest.id)
            }
        }
    }

    private var copyTranslationToggleChip: some View {
        Button {
            settings.copyTranslationToClipboard.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: settings.copyTranslationToClipboard ? "checkmark.square.fill" : "square")
                    .foregroundStyle(settings.copyTranslationToClipboard ? Color.green : Color.secondary)
                Text(t("剪贴板写译文", "Copy Trans"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(settings.copyTranslationToClipboard ? Color.green : Color.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                settings.copyTranslationToClipboard ? Color.green.opacity(0.14) : Color.primary.opacity(0.05),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .help(t("开启后截屏完成自动将翻译结果（而非原文）写入剪贴板", "Automatically copy translated text instead of original OCR text"))
    }

    private var personaBadge: some View {
        Text(settings.translationPersona.shortBadge)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.tint.opacity(0.14), in: Capsule())
            .foregroundStyle(.tint)
    }

    private func statusBanner(span: PopoverWidgetSpan) -> some View {
        HStack(spacing: 8) {
            Image(systemName: statusIconName)
                .foregroundStyle(statusTint)
                .symbolEffect(.pulse, isActive: isBusy)
            Text(statusHeadline)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    @ViewBuilder
    private func latestResultWidget(span: PopoverWidgetSpan, isCompact: Bool) -> some View {
        if let latest = coordinator.latestItem {
            if shouldShowSplitTranslation {
                splitResultSection(latest, isCompact: isCompact)
            } else {
                latestResultCard(latest)
            }
        } else {
            VStack(spacing: 8) {
                Spacer(minLength: 2)
                Image(systemName: "text.viewfinder")
                    .font(.body)
                    .foregroundStyle(.secondary)
                Text(t("按下 \(settings.activeHotKeyLabel) 开始截屏识别", "Press \(settings.activeHotKeyLabel) to capture screen text"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
            }
        }
    }

    @ViewBuilder
    private func splitResultSection(_ item: OCRHistoryItem, isCompact: Bool) -> some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 8) {
                sourcePane(item)
                translationPane(item)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 8) {
                sourcePane(item)
                translationPane(item)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sourcePane(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(t("OCR 原文", "OCR Source"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(item.engineLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 0)
                    .background(.tint.opacity(0.16), in: Capsule())
                if item.isVerticalJapanese {
                    Text(t("竖排", "Vertical"))
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
            }

            ScrollView {
                Text(item.currentText)
                    .font(.callout)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .macOSInnerTextScrollGutter()
            .frame(maxHeight: .infinity)

            HStack(spacing: 4) {
                if item.mlxMarkdown != nil {
                    HoverGlassPillButton(
                        id: "popover-copy-md",
                        title: t("复制 MD", "Copy MD"),
                        copiedTitle: t("✓ 已复制", "✓ Copied"),
                        systemImage: "doc.richtext",
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.copy(itemID: item.id, format: .markdown)
                    }
                }
                HoverGlassPillButton(
                    id: "popover-copy-txt",
                    title: t("复制原文", "Copy"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copy(itemID: item.id, format: .plainText)
                }
                if item.mlxMarkdown == nil && !item.isRefiningMLX {
                    HoverGlassPillButton(
                        id: "popover-rerun-mlx",
                        title: "MLX",
                        copiedTitle: nil,
                        systemImage: "sparkles",
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.reprocessWithMLX(itemID: item.id)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    private func translationPane(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(t("翻译结果", "Translation"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let eng = item.translationEngineLabel {
                    Text(eng)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 0)
                        .background(Color.green.opacity(0.18), in: Capsule())
                }
                Spacer()
                Text(item.translationTargetLang ?? settings.translationTargetLang.shortBadge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                if item.isTranslating {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(t("正在使用 \(settings.translationEngine.localizedShortLabel(lang)) 翻译…", "Translating via \(settings.translationEngine.localizedShortLabel(lang))…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
                } else if let tr = item.translatedText, !tr.isEmpty {
                    Text(tr)
                        .font(.callout)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                } else if let failure = item.translationError {
                    TranslationErrorNote(message: failure, lang: lang)
                } else {
                    Text(t("点击下方“立即翻译”获取译文", "Click \"Translate\" below"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
                }
            }
            .macOSInnerTextScrollGutter()
            .frame(maxHeight: .infinity)

            HStack(spacing: 4) {
                HoverGlassPillButton(
                    id: "popover-copy-tr",
                    title: t("复制译文", "Copy Trans"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard.fill",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copyTranslation(itemID: item.id)
                }
                .disabled((item.translatedText ?? "").isEmpty)

                HoverGlassPillButton(
                    id: "popover-retranslate",
                    title: item.translationError != nil ? t("重试", "Retry") : (item.translatedText == nil ? t("立即翻译", "Translate") : t("重新翻译", "Re-translate")),
                    copiedTitle: nil,
                    systemImage: "arrow.triangle.2.circlepath",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.translateHistoryItem(id: item.id)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    private func latestResultCard(_ item: OCRHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.engineLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.16), in: Capsule())
                Text(item.activeFormat.localizedDisplayName(lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if item.elapsedMs > 0 {
                    Text("\(item.elapsedMs) ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView {
                Text(item.currentText)
                    .font(.callout)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .macOSInnerTextScrollGutter()
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                if item.mlxMarkdown != nil {
                    HoverGlassPillButton(
                        id: "popover-copy-md",
                        title: t("复制 Markdown", "Copy Markdown"),
                        copiedTitle: t("✓ 已复制", "✓ Copied"),
                        systemImage: "doc.richtext",
                        uiState: uiState,
                        compact: true
                    ) {
                        coordinator.copy(itemID: item.id, format: .markdown)
                    }
                }

                HoverGlassPillButton(
                    id: "popover-copy-txt",
                    title: t("复制纯文本", "Copy Text"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copy(itemID: item.id, format: .plainText)
                }

                HoverGlassPillButton(
                    id: "popover-translate-now",
                    title: t("翻译", "Translate"),
                    copiedTitle: nil,
                    systemImage: "character.bubble",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.translateHistoryItem(id: item.id)
                    onLayoutModeChanged()
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    private func dropZoneCard(span: PopoverWidgetSpan) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 2)
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "doc.viewfinder")
                .font(.title3)
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
            Text(isDropTargeted
                ? t("松开立即开始 OCR / 翻译或生成字幕", "Release to start OCR / translation / subtitles")
                : t("拖入 PDF / 漫画 / 图片 / 视频即可自动识别或生成字幕", "Drop PDF, manga, image, or video to start"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(span.rows >= 2 ? 3 : 2)
            Spacer(minLength: 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    @ViewBuilder
    private func recentHistoryWidget(span: PopoverWidgetSpan) -> some View {
        let items = Array(coordinator.history.prefix(span.rows >= 3 ? 6 : 3))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("最近识别记录", "Recent Captures"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !items.isEmpty {
                    Button(t("清空", "Clear")) {
                        uiState.historyActions.offerUndo(coordinator.clearHistory())
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            if items.isEmpty {
                Spacer(minLength: 2)
                Text(t("暂无历史识别记录", "No recent captures yet"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 2)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(items) { item in
                            HStack(spacing: 8) {
                                Text(item.previewLine)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                HoverGlassPillButton(
                                    id: "pop-hist-\(item.id.uuidString)",
                                    title: t("复制", "Copy"),
                                    copiedTitle: "✓",
                                    uiState: uiState,
                                    compact: true
                                ) {
                                    coordinator.copy(itemID: item.id, format: item.activeFormat)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .macOSInnerTextScrollGutter()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    private func mlxStatusBarWidget(span: PopoverWidgetSpan) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu")
                .font(.caption)
                .foregroundStyle(.tint)
            Text(span.cols >= 3
                ? "\(uiState.hardwareProfile.chipFamily.displayName(lang: lang)) · MLX \(mlxManager.status.localizedDisplayText(lang))"
                : "MLX \(mlxManager.status.localizedDisplayText(lang))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            if mlxManager.status.isWarm {
                HoverGlassPillButton(
                    id: "pop-mlx-unload-bar",
                    title: t("释放", "Unload"),
                    copiedTitle: nil,
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.unloadMLXMemory()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.8)
        }
    }

    private func footerRow(isSlender: Bool) -> some View {
        HStack(spacing: 4) {
            HoverGlassPillButton(
                id: "popover-open-window",
                title: isSlender ? "" : t("主窗", "Main"),
                copiedTitle: nil,
                systemImage: "macwindow",
                uiState: uiState,
                compact: true,
                action: openMainWindow
            )
            HoverGlassPillButton(
                id: "popover-open-batch",
                title: isSlender ? "" : t("批量", "Batch"),
                copiedTitle: nil,
                systemImage: "square.stack",
                uiState: uiState,
                compact: true,
                action: openBatchWindow
            )
            HoverGlassPillButton(
                id: "popover-open-subtitle",
                title: isSlender ? "" : t("字幕", "Sub"),
                copiedTitle: nil,
                systemImage: "captions.bubble",
                uiState: uiState,
                compact: true,
                action: openSubtitleWindow
            )
            HoverGlassPillButton(
                id: "popover-open-settings",
                title: isSlender ? "" : t("设置", "Settings"),
                copiedTitle: nil,
                systemImage: "gearshape",
                uiState: uiState,
                compact: true
            ) {
                if updateChecker.hasUnreadUpgrades {
                    uiState.selectedSettingsTab = .modelLibrary
                }
                openSettings()
            }
            .overlay(alignment: .topTrailing) {
                if updateChecker.hasUnreadUpgrades {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                        .offset(x: 1, y: -1)
                }
            }
            Spacer(minLength: 2)
            HoverGlassPillButton(
                id: "popover-quit",
                title: isSlender ? "" : t("退出", "Quit"),
                copiedTitle: nil,
                systemImage: "power",
                uiState: uiState,
                compact: true
            ) {
                NSApp.terminate(nil)
            }
        }
        .padding(.trailing, 8) // Keep clear of bottom-right resize grip
    }

    private var isBusy: Bool {
        if batchManager.jobState.isRunning || subtitleManager.jobState.isRunning { return true }
        switch coordinator.status {
        case .capturing, .analyzingVision, .visionCopiedRefiningMLX: return true
        default: return false
        }
    }

    /// The last batch or subtitle job could not run, and no capture has started since.
    private var failedJobText: String? {
        guard case .idle = coordinator.status else { return nil }
        if case .failed(let message) = subtitleManager.jobState { return "\(t("生成字幕失败", "Subtitles failed")): \(message)" }
        if case .failed(let message) = batchManager.jobState { return "\(t("批量识别失败", "Batch OCR failed")): \(message)" }
        return nil
    }

    private var statusIconName: String {
        if subtitleManager.jobState.isRunning { return "captions.bubble" }
        if batchManager.jobState.isRunning { return "doc.text.magnifyingglass" }
        if failedJobText != nil { return "exclamationmark.triangle.fill" }
        switch coordinator.status {
        case .idle: return "checkmark.circle"
        case .capturing: return "crop"
        case .analyzingVision: return "sparkle.magnifyingglass"
        case .visionCopiedRefiningMLX: return "sparkles"
        case .completedVision: return "checkmark.circle.fill"
        case .completedMLX(_, _, let isMD, _, _): return isMD ? "doc.richtext.fill" : "checkmark.seal.fill"
        case .fallbackVision, .error: return "exclamationmark.triangle.fill"
        case .emptyCapture: return "text.viewfinder"
        }
    }

    private var statusTint: Color {
        if subtitleManager.jobState.isRunning || batchManager.jobState.isRunning { return .accentColor }
        if failedJobText != nil { return .red }
        switch coordinator.status {
        case .idle: return .secondary
        case .capturing, .analyzingVision, .visionCopiedRefiningMLX: return .accentColor
        case .completedVision, .completedMLX: return .green
        case .fallbackVision, .emptyCapture: return .orange
        case .error: return .red
        }
    }

    private var statusHeadline: String {
        if case .running(let sub) = subtitleManager.jobState {
            return "\(sub.stage) · \(sub.currentFile) (\(sub.overallPercent)%)"
        }
        if let failedJobText, !batchManager.jobState.isRunning { return failedJobText }
        if case .completed(let completed, let total, let elapsed, let summary) = subtitleManager.jobState {
            return L10n.isEnglish(lang)
                ? String(format: "Subtitles done (%d/%d, %.1fs) · Saved to %@", completed, total, elapsed, summary)
                : String(format: "字幕生成完成 (%d/%d, %.1fs) · 已存至 %@", completed, total, elapsed, summary)
        }

        switch batchManager.jobState {
        case .starting:
            return t("正在准备批量 OCR 任务…", "Preparing batch OCR job…")
        case .running(let p):
            return L10n.isEnglish(lang)
                ? "\(p.stage) · \(p.currentFile) (p.\(p.currentPage)/\(p.totalPages) · \(p.overallPercent)%)"
                : "\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages) 页 · \(p.overallPercent)%)"
        case .completed(let completed, let total, let elapsed, _, _, let outputSummary):
            return L10n.isEnglish(lang)
                ? String(format: "Batch completed (%d/%d, %.1fs) · Saved to %@", completed, total, elapsed, outputSummary)
                : String(format: "批量识别完成 (%d/%d, %.1fs) · 已存至 %@", completed, total, elapsed, outputSummary)
        default:
            break
        }

        switch coordinator.status {
        case .idle:
            return settings.copyTranslationToClipboard
                ? t("就绪 · 截屏后自动翻译并写入译文到剪贴板", "Ready · Captures auto-translate & copy translated text")
                : t("就绪 · 截屏识别 / 翻译 / 批量 PDF 或拖入视频生成字幕", "Ready · Capture, translate, batch PDF/manga, or drop video")
        case .capturing:
            return t("正在框选屏幕区域…", "Selecting screen region…")
        case .analyzingVision:
            return t("正在识别…", "Recognizing…")
        case .visionCopiedRefiningMLX(_, let reasons):
            return L10n.isEnglish(lang)
                ? "Copied quick text · Refining via MLX (\(reasons.joined(separator: ", ")))"
                : "已先复制快速文本 · MLX 精识别中（\(reasons.joined(separator: "、"))）"
        case .completedVision(let ms, let chars, _):
            return L10n.isEnglish(lang)
                ? "Copied plain text · Vision · \(chars) chars · \(ms) ms"
                : "已复制纯文本 · Vision · \(chars) 字 · \(ms) ms"
        case .completedMLX(let sec, let chars, let isMD, let overwritten, _):
            let fmt = isMD ? "Markdown" : t("纯文本", "Plain Text")
            if L10n.isEnglish(lang) {
                let action = overwritten ? "Updated clipboard" : "Generated \(fmt)"
                return "\(action) · MLX · \(chars) chars · \(String(format: "%.2fs", sec))"
            }
            let action = overwritten ? "已覆盖剪贴板" : "已生成 \(fmt)"
            return "\(action) · MLX · \(chars) 字 · \(String(format: "%.2fs", sec))"
        case .fallbackVision(let reason, _):
            return t("MLX 不可用（\(reason)），保留 Vision 文本", "MLX unavailable (\(reason)), kept Vision text")
        case .emptyCapture:
            return t("未检测到可识别文字", "No text detected")
        case .error(let msg):
            return "\(t("错误", "Error")): \(msg)"
        }
    }

    private var mlxDotColor: Color {
        switch mlxManager.status {
        case .warm: .green
        case .starting, .unloading: .orange
        case .stopped: .secondary.opacity(0.6)
        case .error: .red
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
                    onDroppedURLs([url])
                }
            }
        }
        return true
    }
}
