import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct LiteMainWindowView: View {
    let coordinator: LiteOCRCoordinator
    let mediaConverter: MediaConverterService
    let documentConverter: DocumentConverterService
    let formatConverterUI: FormatConverterUIState
    let colorPickerService: ScreenColorPickerService
    let meetingRecorder: MeetingRecorderService
    @Bindable var settings: AppSettings
    @Bindable var uiState: LiteInteractionState
    let onStartScrollCapture: () -> Void
    let onStartColorPicker: () -> Void
    let openSettings: () -> Void

    @Namespace private var sidebarSelectionNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String {
        L10n.t(zh, en, lang)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 192)
                .background(Color.primary.opacity(0.035))

            Divider()

            detailArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 680, minHeight: 520)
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
                    Text("Picktype Lite")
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

            ForEach(LiteMainWindowTab.allCases) { tab in
                sidebarButton(tab)
            }

            Spacer(minLength: 10)

            Divider()
                .padding(.horizontal, 12)
                .padding(.bottom, 4)

            Button {
                openSettings()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text(t("设置与权限…", "Settings…"))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }

    private func sidebarButton(_ tab: LiteMainWindowTab) -> some View {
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
                LiteSidebarTabBadge(
                    tab: tab,
                    selected: selected,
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
                            id: "lite-sidebar-pill",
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
        case .convert:
            FormatConverterWorkbenchView(
                mediaService: mediaConverter,
                documentService: documentConverter,
                uiState: formatConverterUI,
                settings: settings,
                isLite: true,
                mlxManager: nil,
                lexiconStore: nil,
                pipelineTelemetry: uiState.pipelineTelemetry,
                mediaPipelineUI: uiState.mediaPipelineUI,
                documentPipelineUI: uiState.documentPipelineUI,
                onOpenTranslationSettings: {
                    uiState.selectedSettingsTab = .translation
                    openSettings()
                },
                onSendToSubtitles: nil
            )
        case .meeting:
            MeetingRecorderWorkbenchView(
                recorder: meetingRecorder,
                settings: settings,
                onSendToSubtitles: nil
            )
        }
    }

    // MARK: - Capture & Tools Tab

    private var liteCapturePipelineStrip: some View {
        let bp = PipelineBlueprintFactory.screenshotOCR(
            settings: settings,
            isLite: true,
            mlxReady: false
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
                case .shotTranslate:
                    settings.autoTranslateScreenshot = enabled
                default:
                    break
                }
            },
            onDropInputURLs: { urls in
                if let first = urls.first {
                    coordinator.recognizeImageFile(first)
                }
            },
            onPickInput: { coordinator.startScreenshotOCR() },
            onRun: { coordinator.startScreenshotOCR() }
        ) { node in
            switch node.id {
            case .shotFreeze:
                Toggle(t("截图瞬间定格屏幕", "Freeze screen on capture"), isOn: $settings.freezeScreenOnCapture)
                    .controlSize(.small)
            case .shotTranslate:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Picker(t("翻译引擎", "Engine"), selection: Binding(
                        get: { LiteTranslationEngine(from: settings.translationEngine) },
                        set: { settings.translationEngine = $0.coreEngine }
                    )) {
                        ForEach(LiteTranslationEngine.allCases) { e in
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
            VStack(alignment: .leading, spacing: 4) {
                Text(LiteMainWindowTab.capture.localizedTitle(lang))
                    .font(.title3.weight(.bold))
                Text(LiteMainWindowTab.capture.localizedSubtitle(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            GeometryReader { geo in
                let isWideTrio = geo.size.width >= 640
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        captureTrioDeck(isWide: isWideTrio)
                        liteCapturePipelineStrip
                        imageDropZone
                        translationAndColorsStrip
                        statusBanner

                        if let latest = coordinator.history.first {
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
                id: "lite.main.capture",
                store: uiState.parallaxStore,
                maxTiltDegrees: 6.0,
                maxOffset: 4.5,
                cornerRadius: 14,
                accentGlow: Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        coordinator.startScreenshotOCR()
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
                                Text("Apple Vision")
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
                            cycleTranslationEngine()
                        } label: {
                            Text(LiteTranslationEngine(from: settings.translationEngine).localizedShortLabel(lang))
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
                id: "lite.main.scroll",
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
                                Text(t("长图拼接与裁剪", "Stitch & crop"))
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
                id: "lite.main.color",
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
                                uiState.flashCopied("lite.main.color.latest")
                            } label: {
                                Label(
                                    uiState.copiedID == "lite.main.color.latest" ? t("已复制", "Copied") : t("复制", "Copy"),
                                    systemImage: uiState.copiedID == "lite.main.color.latest" ? "checkmark" : "doc.on.doc"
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

    private var imageDropZone: some View {
        Button {
            pickImageFile()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: uiState.mainDropTargeted ? "photo.badge.arrow.down.fill" : "photo.on.rectangle.angled")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(uiState.mainDropTargeted ? .yellow : .secondary)
                    .frame(width: 32, height: 32)
                    .background(
                        uiState.mainDropTargeted ? .yellow.opacity(0.18) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(t("点击选择图片或拖入单张截图立即 Vision OCR", "Click or Drop an Image for Instant Vision OCR"))
                        .font(.subheadline.weight(.semibold))
                    Text(t("支持常见图片格式，结果直接复制", "Common image formats; the result is copied"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Text(t("选择图片…", "Browse…"))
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
            handleImageDrop(providers: providers)
        }
    }

    private var translationAndColorsStrip: some View {
        let engineBinding = Binding<LiteTranslationEngine>(
            get: { LiteTranslationEngine(from: settings.translationEngine) },
            set: { settings.translationEngine = $0.coreEngine }
        )

        return VStack(alignment: .leading, spacing: 8) {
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

                Picker("", selection: engineBinding) {
                    ForEach(LiteTranslationEngine.allCases) { engine in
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
                            let copyKey = "lite.main.swatch.\(color.id.uuidString)"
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

    private func livePreviewSplit(_ item: LiteOCRItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(t("识别原文", "OCR Result"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Vision · \(item.elapsedMs) ms")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.yellow.opacity(0.16), in: Capsule())
                    Spacer(minLength: 4)
                }

                ScrollView {
                    Text(item.sourceText)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .macOSInnerTextScrollGutter(trailing: 12)
                .clipped()
                .frame(minHeight: 185, maxHeight: 340)

                Button {
                    coordinator.copyOriginal(id: item.id)
                    uiState.flashCopied("lite.main.src.\(item.id)")
                } label: {
                    Label(
                        uiState.copiedID == "lite.main.src.\(item.id)" ? t("已复制", "Copied") : t("复制原文", "Copy Original"),
                        systemImage: uiState.copiedID == "lite.main.src.\(item.id)" ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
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
                    if let tr = item.translatedText, !tr.isEmpty {
                        Text(tr)
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let failure = item.translationError {
                        TranslationErrorNote(message: failure, lang: lang)
                    } else {
                        Text(item.isTranslating ? t("正在翻译…", "Translating…") : t("点击下方按钮即时翻译", "Click below to translate"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 105, alignment: .center)
                    }
                }
                .macOSInnerTextScrollGutter(trailing: 12)
                .clipped()
                .frame(minHeight: 185, maxHeight: 340)

                HStack(spacing: 8) {
                    Button {
                        coordinator.translateItem(id: item.id, overwriteClipboardIfConfigured: true)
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
                            coordinator.copyTranslation(id: item.id)
                            uiState.flashCopied("lite.main.tr.\(item.id)")
                        } label: {
                            Label(
                                uiState.copiedID == "lite.main.tr.\(item.id)" ? t("已复制", "Copied") : t("复制译文", "Copy Translation"),
                                systemImage: uiState.copiedID == "lite.main.tr.\(item.id)" ? "checkmark" : "doc.on.doc"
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
                Image(systemName: "bolt.circle.fill")
                    .foregroundStyle(.yellow)
                Text(t("轻量快捷键一览 & 工作台说明", "Quick Shortcuts & Workspace"))
                    .font(.subheadline.weight(.semibold))
            }
            WrappingFlowLayout(horizontalSpacing: 14, verticalSpacing: 8) {
                shortcutChip(settings.activeHotKeyLabel, t("截屏 OCR", "Screenshot"))
                shortcutChip(settings.scrollCaptureHotKey.displayLabel, t("长截屏拼接", "Scroll"))
                shortcutChip(settings.colorPickerHotKey.displayLabel, t("像素取色", "Color"))
                shortcutChip(settings.meetingRecordingHotKey.displayLabel, t("会议录制", "Meeting"))
            }
            Text(t(
                "结果显示在上方并自动复制；会议录制在左边栏",
                "Results appear above and are copied; meeting recording is in the sidebar"
            ))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 105, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func shortcutChip(_ key: String, _ title: String) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.09), in: Capsule())
            Text(title)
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
                HStack(spacing: 8) {
                    Text("\(item.elapsedMs)ms")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: Capsule())

                    Text(item.sourceText.replacingOccurrences(of: "\n", with: " "))
                        .font(.caption)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Button {
                        coordinator.copyOriginal(id: item.id)
                        uiState.flashCopied("lite.main.hist.\(item.id)")
                    } label: {
                        Image(systemName: uiState.copiedID == "lite.main.hist.\(item.id)" ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private var statusIcon: some View {
        switch coordinator.status {
        case .capturing, .analyzing:
            ProgressView().controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .emptyCapture:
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
            return t("请在屏幕上框选识别区域…", "Select screen region…")
        case .analyzing:
            return t("正在运行 Vision OCR…", "Running Vision OCR…")
        case .completed(let ms, let chars, let isVerticalJP):
            let jp = isVerticalJP ? t(" · 竖排日文", " · Vertical JP") : ""
            return t("识别完成：\(chars) 字（\(ms) ms）\(jp)", "Completed: \(chars) chars (\(ms) ms)\(jp)")
        case .emptyCapture:
            return t("未识别到文字", "No text recognized")
        case .error(let msg):
            return t("识别失败：\(msg)", "Failed: \(msg)")
        }
    }

    private func cycleTranslationEngine() {
        let current = LiteTranslationEngine(from: settings.translationEngine)
        let all = LiteTranslationEngine.allCases
        guard let idx = all.firstIndex(of: current) else { return }
        settings.translationEngine = all[(idx + 1) % all.count].coreEngine
    }

    private func cycleColorFormat() {
        let all = ColorCopyFormat.allCases
        guard let idx = all.firstIndex(of: settings.colorCopyFormat) else { return }
        settings.colorCopyFormat = all[(idx + 1) % all.count]
    }

    private func pickImageFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .png, .jpeg, .tiff, .bmp, .heic, .gif]
        panel.prompt = t("识别图片", "Recognize")
        if panel.runModal() == .OK, let url = panel.url {
            coordinator.recognizeImageFile(url)
        }
    }

    private func handleImageDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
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
                    coordinator.recognizeImageFile(resolvedURL)
                }
            }
            return true
        }
        return false
    }
}

// MARK: - Isolated Sidebar Subview (prevents parent LiteMainWindowView re-evaluation on queue ticks)

private struct LiteSidebarTabBadge: View {
    let tab: LiteMainWindowTab
    let selected: Bool
    let mediaConverter: MediaConverterService
    let documentConverter: DocumentConverterService
    let meetingRecorder: MeetingRecorderService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isRecordingMeeting = tab == .meeting && meetingRecorder.state.isRecording
        let badgeCount: Int = switch tab {
        case .capture: 0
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
