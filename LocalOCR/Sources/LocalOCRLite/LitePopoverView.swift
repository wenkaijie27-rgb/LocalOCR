import LocalOCRCore
import SwiftUI

struct LitePopoverView: View {
    let coordinator: LiteOCRCoordinator
    let colorPickerService: ScreenColorPickerService
    let meetingRecorder: MeetingRecorderService
    @Bindable var settings: AppSettings
    let uiState: LiteInteractionState
    let isEditMode: Bool
    let studioState: PopoverStudioState?
    let notices: () -> [PopoverNotice]
    let closePopover: () -> Void
    let closePopoverImmediately: () -> Void
    let openMainWindow: () -> Void
    let openMeetingTab: () -> Void
    let openConvertTab: () -> Void
    let openSettings: () -> Void
    let openOnboarding: () -> Void
    let onStartColorPicker: () -> Void
    let onStartScrollCapture: () -> Void
    let onLayoutModeChanged: () -> Void

    init(
        coordinator: LiteOCRCoordinator,
        colorPickerService: ScreenColorPickerService,
        meetingRecorder: MeetingRecorderService = MeetingRecorderService(),
        settings: AppSettings,
        uiState: LiteInteractionState,
        isEditMode: Bool = false,
        studioState: PopoverStudioState? = nil,
        notices: @escaping () -> [PopoverNotice] = { [] },
        closePopover: @escaping () -> Void,
        closePopoverImmediately: (() -> Void)? = nil,
        openMainWindow: @escaping () -> Void = {},
        openMeetingTab: @escaping () -> Void = {},
        openConvertTab: @escaping () -> Void = {},
        openSettings: @escaping () -> Void,
        openOnboarding: @escaping () -> Void,
        onStartColorPicker: @escaping () -> Void,
        onStartScrollCapture: @escaping () -> Void,
        onLayoutModeChanged: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.colorPickerService = colorPickerService
        self.meetingRecorder = meetingRecorder
        self.settings = settings
        self.uiState = uiState
        self.isEditMode = isEditMode
        self.studioState = studioState
        self.notices = notices
        self.closePopover = closePopover
        self.closePopoverImmediately = closePopoverImmediately ?? closePopover
        self.openMainWindow = openMainWindow
        self.openMeetingTab = openMeetingTab
        self.openConvertTab = openConvertTab
        self.openSettings = openSettings
        self.openOnboarding = openOnboarding
        self.onStartColorPicker = onStartColorPicker
        self.onStartScrollCapture = onStartScrollCapture
        self.onLayoutModeChanged = onLayoutModeChanged
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var shouldShowSplitTranslation: Bool {
        guard let latest = coordinator.latestItem else { return false }
        return settings.autoTranslateScreenshot || latest.translatedText != nil || latest.isTranslating || latest.translationError != nil
    }

    private var activeLiteEngine: Binding<LiteTranslationEngine> {
        Binding(
            get: { LiteTranslationEngine(from: settings.translationEngine) },
            set: { newVal in
                settings.translationEngine = newVal.coreEngine
                if settings.autoTranslateScreenshot, let latest = coordinator.latestItem {
                    coordinator.translateItem(id: latest.id)
                }
            }
        )
    }

    private var displayedWidgets: [PopoverWidgetID] {
        if isEditMode, let studioState {
            if studioState.activeDragWidget != nil || !studioState.liveWidgets.isEmpty {
                return studioState.liveWidgets
            }
        }
        return settings.litePopoverWidgets.isEmpty ? PopoverWidgetID.liteDefaultWidgets : settings.litePopoverWidgets
    }

    private func resolvedSpan(for widget: PopoverWidgetID) -> PopoverWidgetSpan {
        let stored = settings.widgetSpan(for: widget, isLite: true)
        if isEditMode, let studioState {
            return studioState.span(for: widget, fallback: stored)
        }
        return stored
    }

    var body: some View {
        let widgets = displayedWidgets
        let spanSignature = widgets.map { "\($0.rawValue):\(resolvedSpan(for: $0).badgeText)" }.joined(separator: "|")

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
                headerRow(isSlender: isSlender)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                if !isEditMode {
                    PopoverNoticeList(notices())
                        .padding(.horizontal, 16)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    if widgets.isEmpty && isEditMode {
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
                            ForEach(widgets) { widget in
                                let span = resolvedSpan(for: widget)
                                let visibleSpan = PopoverWidgetSpan(cols: min(gridColumns, span.cols), rows: span.rows)
                                let exactSize = metrics.size(for: visibleSpan)
                                wrappedLiteWidget(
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
                        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: widgets)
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
    }

    private func headerRow(isSlender: Bool) -> some View {
        HStack {
            HStack(spacing: 8) {
                PicktypeAppIconView(size: 20)
                Text("Picktype Lite")
                    .font(.headline)
                    .lineLimit(1)
            }
            Spacer()
            if !isSlender {
                Text(t("Intel macOS 26 极简版", "Intel macOS 26 Lite"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.14), in: Capsule())
                    .foregroundStyle(.tint)
            }
        }
    }

    @ViewBuilder
    private func wrappedLiteWidget(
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
            liteWidgetView(widget, span: visibleSpan, isCompact: isCompact, isSlender: isSlender)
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
                currentWidgetsProvider: { settings.litePopoverWidgets },
                onCommitSpan: { committedSpan in
                    settings.setWidgetSpan(committedSpan, for: widget, isLite: true)
                },
                onRemove: {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                        settings.litePopoverWidgets.removeAll { $0 == widget }
                        studioState?.liveWidgets = settings.litePopoverWidgets
                    }
                },
                onCommitWidgets: { committed in
                    settings.litePopoverWidgets = committed
                }
            ) {
                liteWidgetView(widget, span: visibleSpan, isCompact: isCompact, isSlender: isSlender)
            }
        }
    }

    @ViewBuilder
    private func liteWidgetView(_ widget: PopoverWidgetID, span: PopoverWidgetSpan, isCompact: Bool, isSlender: Bool) -> some View {
        switch widget {
        case .captureHero:
            captureButton(span: span)
        case .scrollCapture:
            ScrollCapturePopoverWidget(
                span: span,
                hotKeyLabel: settings.scrollCaptureHotKey.displayLabel,
                includeShadow: settings.scrollCaptureIncludeShadow,
                autoOCREnabled: false,
                supportsOCR: false,
                parallaxStore: uiState.parallaxStore,
                isEditMode: isEditMode,
                lang: lang,
                onToggleShadow: {
                    settings.scrollCaptureIncludeShadow.toggle()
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
                }
            )
        case .mediaConverter:
            AppleTVParallaxButton(
                id: "lite-tile-media-convert",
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
        case .translationControls:
            translationControlBar(span: span, isSlender: isSlender)
        case .statusBanner:
            statusBanner
        case .latestResult:
            latestResultSection(span: span, isCompact: isCompact || span.cols < 4)
        case .recentHistory:
            recentHistoryCard(span: span)
        default:
            EmptyView()
        }
    }

    private func cycleLiteTranslationEngine() {
        let cur = LiteTranslationEngine(from: settings.translationEngine)
        let all = LiteTranslationEngine.allCases
        if let idx = all.firstIndex(of: cur) {
            settings.translationEngine = all[(idx + 1) % all.count].coreEngine
        }
    }

    @ViewBuilder
    private func captureButton(span: PopoverWidgetSpan) -> some View {
        let triggerCapture: () -> Void = {
            closePopoverImmediately()
            coordinator.startScreenshotOCR()
        }

        if span.rows >= 2 || span.cols >= 3 {
            AppleTVParallaxSurface(
                id: "lite-capture-parallax",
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
                                    Text(t("离线识别文字", "Offline text recognition"))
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
                        Button(action: cycleLiteTranslationEngine) {
                            Text(LiteTranslationEngine(from: settings.translationEngine).localizedShortLabel(lang))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(t("点击切换翻译引擎", "Click to switch translation engine"))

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
                id: "lite-capture-parallax",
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
    private func translationControlBar(span: PopoverWidgetSpan, isSlender: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if span.cols <= 3 || span.rows >= 2 {
                HStack(spacing: 8) {
                    autoTranslateToggle
                    targetLangPicker
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    enginePicker
                    copyTranslationToggle(compactLabel: isSlender)
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 8) {
                    autoTranslateToggle
                    targetLangPicker
                    enginePicker
                    copyTranslationToggle(compactLabel: false)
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

    private var autoTranslateToggle: some View {
        Button {
            settings.autoTranslateScreenshot.toggle()
            if settings.autoTranslateScreenshot,
               let latest = coordinator.latestItem,
               latest.translatedText == nil && !latest.isTranslating {
                coordinator.translateItem(id: latest.id)
            }
            onLayoutModeChanged()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: settings.autoTranslateScreenshot ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(settings.autoTranslateScreenshot ? Color.accentColor : Color.secondary)
                Text(t("翻译", "Translate"))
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

    private var targetLangPicker: some View {
        Picker("", selection: $settings.translationTargetLang) {
            ForEach(TranslationLanguage.allCases) { item in
                Text(item.displayName).tag(item)
            }
        }
        .labelsHidden()
        .frame(width: 88)
        .onChange(of: settings.translationTargetLang) { _, _ in
            if settings.autoTranslateScreenshot, let latest = coordinator.latestItem {
                coordinator.translateItem(id: latest.id)
            }
        }
    }

    private var enginePicker: some View {
        Picker("", selection: activeLiteEngine) {
            ForEach(LiteTranslationEngine.allCases) { eng in
                Text(eng.localizedShortLabel(lang)).tag(eng)
            }
        }
        .labelsHidden()
        .frame(width: 96)
    }

    private func copyTranslationToggle(compactLabel: Bool) -> some View {
        Button {
            settings.copyTranslationToClipboard.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: settings.copyTranslationToClipboard ? "checkmark.square.fill" : "square")
                    .foregroundStyle(settings.copyTranslationToClipboard ? Color.green : Color.secondary)
                Text(compactLabel ? t("译文", "Copy") : t("写译文", "Copy Trans"))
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
        .help(t("截屏后自动复制译文（而非原文）", "Copy translation instead of original text"))
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: statusIcon)
                .foregroundStyle(statusTint)
                .symbolEffect(.pulse, isActive: coordinator.isAnyBusy)
            Text(statusText)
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
    private func latestResultSection(span: PopoverWidgetSpan, isCompact: Bool) -> some View {
        if let latest = coordinator.latestItem {
            if shouldShowSplitTranslation {
                splitResultSection(latest, isCompact: isCompact)
            } else {
                singleResultCard(latest)
            }
        } else {
            emptyCard
        }
    }

    @ViewBuilder
    private func splitResultSection(_ item: LiteOCRItem, isCompact: Bool) -> some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 8) {
                liteSourcePane(item)
                liteTranslationPane(item)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 8) {
                liteSourcePane(item)
                liteTranslationPane(item)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func liteSourcePane(_ item: LiteOCRItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(t("OCR 原文", "OCR Source"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("Vision")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 0)
                    .background(.tint.opacity(0.16), in: Capsule())
                if item.isVerticalJapanese {
                    Text(t("竖排", "Vert"))
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
                Text("\(item.elapsedMs) ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(item.sourceText)
                    .font(.callout)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .macOSInnerTextScrollGutter()
            .frame(maxHeight: .infinity)

            LiteGlassPillButton(
                id: "lite-copy-orig",
                title: t("复制原文", "Copy Source"),
                copiedTitle: t("✓ 已复制", "✓ Copied"),
                systemImage: "doc.on.clipboard",
                uiState: uiState,
                compact: true
            ) {
                coordinator.copyOriginal(id: item.id)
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

    private func liteTranslationPane(_ item: LiteOCRItem) -> some View {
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
                Text(item.targetLangBadge ?? settings.translationTargetLang.shortBadge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                if item.isTranslating {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(t("正在翻译…", "Translating…"))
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
                    Text(t("点击下方“立即翻译”", "Click \"Translate\" below"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
                }
            }
            .macOSInnerTextScrollGutter()
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                LiteGlassPillButton(
                    id: "lite-copy-tr",
                    title: t("复制译文", "Copy Trans"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard.fill",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copyTranslation(id: item.id)
                }
                .disabled((item.translatedText ?? "").isEmpty)

                LiteGlassPillButton(
                    id: "lite-retranslate",
                    title: item.translationError != nil ? t("重试", "Retry") : (item.translatedText == nil ? t("立即翻译", "Translate") : t("重新翻译", "Re-translate")),
                    copiedTitle: nil,
                    systemImage: "arrow.triangle.2.circlepath",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.translateItem(id: item.id)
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

    private func singleResultCard(_ item: LiteOCRItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Apple Vision")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.16), in: Capsule())
                Spacer()
                Text("\(item.elapsedMs) ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(item.sourceText)
                    .font(.callout)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .macOSInnerTextScrollGutter()
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                LiteGlassPillButton(
                    id: "lite-single-copy",
                    title: t("复制文本", "Copy Text"),
                    copiedTitle: t("✓ 已复制", "✓ Copied"),
                    systemImage: "doc.on.clipboard",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.copyOriginal(id: item.id)
                }

                LiteGlassPillButton(
                    id: "lite-single-tr",
                    title: t("翻译", "Translate"),
                    copiedTitle: nil,
                    systemImage: "character.bubble",
                    uiState: uiState,
                    compact: true
                ) {
                    coordinator.translateItem(id: item.id)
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

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 2)
            Image(systemName: "camera.viewfinder")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(t("按下 \(settings.activeHotKeyLabel) 截取屏幕文字并自动翻译", "Press \(settings.activeHotKeyLabel) to capture screen text & translate"))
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

    @ViewBuilder
    private func recentHistoryCard(span: PopoverWidgetSpan) -> some View {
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
                                Text(item.sourceText.replacingOccurrences(of: "\n", with: " "))
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                LiteGlassPillButton(
                                    id: "lite-hist-\(item.id.uuidString)",
                                    title: t("复制", "Copy"),
                                    copiedTitle: "✓",
                                    uiState: uiState,
                                    compact: true
                                ) {
                                    coordinator.copyOriginal(id: item.id)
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

    private func footerRow(isSlender: Bool) -> some View {
        HStack(spacing: 8) {
            LiteGlassPillButton(
                id: "lite-open-main",
                title: isSlender ? "" : t("主窗", "Main"),
                copiedTitle: nil,
                systemImage: "macwindow",
                uiState: uiState,
                compact: true,
                action: openMainWindow
            )
            LiteGlassPillButton(
                id: "lite-open-settings",
                title: isSlender ? "" : t("设置", "Settings"),
                copiedTitle: nil,
                systemImage: "gearshape",
                uiState: uiState,
                compact: true,
                action: openSettings
            )
            LiteGlassPillButton(
                id: "lite-open-perms",
                title: isSlender ? "" : t("权限与签名", "Permissions"),
                copiedTitle: nil,
                systemImage: "lock.shield",
                uiState: uiState,
                compact: true,
                action: openOnboarding
            )
            Spacer()
            LiteGlassPillButton(
                id: "lite-quit",
                title: isSlender ? "" : t("退出", "Quit"),
                copiedTitle: nil,
                systemImage: "power",
                uiState: uiState,
                compact: true
            ) {
                NSApp.terminate(nil)
            }
        }
        .padding(.trailing, 8)
    }

    private var statusIcon: String {
        if coordinator.latestItem?.isTranslating == true { return "sparkles" }
        switch coordinator.status {
        case .idle: return "checkmark.circle"
        case .capturing: return "crop"
        case .analyzing: return "sparkle.magnifyingglass"
        case .completed: return "checkmark.circle.fill"
        case .emptyCapture: return "text.viewfinder"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var statusTint: Color {
        if coordinator.latestItem?.isTranslating == true { return .accentColor }
        switch coordinator.status {
        case .idle: return .secondary
        case .capturing, .analyzing: return .accentColor
        case .completed: return .green
        case .emptyCapture: return .orange
        case .error: return .red
        }
    }

    private var statusText: String {
        if coordinator.latestItem?.isTranslating == true {
            return t("正在翻译最新截图内容…", "Translating captured text…")
        }
        switch coordinator.status {
        case .idle:
            return settings.copyTranslationToClipboard
                ? t("就绪 · 截屏后自动复制译文到剪贴板", "Ready · Captures auto-copy translated text")
                : t("就绪 · 轻量即开即用（零 Python / 零本地大模型）", "Ready · Instant Vision OCR & online/system translation")
        case .capturing:
            return t("正在框选屏幕区域…", "Selecting screen area…")
        case .analyzing:
            return t("正在识别…", "Recognizing…")
        case .completed(let ms, let chars, _):
            return t("已复制 · \(chars) 字 · \(ms) ms", "Copied · \(chars) chars · \(ms) ms")
        case .emptyCapture:
            return t("未检测到可识别文字", "No text detected")
        case .error(let msg):
            return "\(t("错误", "Error")): \(msg)"
        }
    }
}
