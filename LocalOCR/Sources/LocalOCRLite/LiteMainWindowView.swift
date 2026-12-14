import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct LiteMainWindowView: View {
    let coordinator: LiteOCRCoordinator
    let colorPickerService: ScreenColorPickerService
    let meetingRecorder: MeetingRecorderService
    @Bindable var settings: AppSettings
    @Bindable var uiState: LiteInteractionState
    let onStartScrollCapture: () -> Void
    let onStartColorPicker: () -> Void
    let openSettings: () -> Void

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
    }

    // MARK: - Left Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 30, height: 30)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("LocalOCR Lite")
                        .font(.headline.weight(.bold))
                    Text(uiState.hardwareProfile.chipFamily.displayName(lang: lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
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
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
    }

    private func sidebarButton(_ tab: LiteMainWindowTab) -> some View {
        let selected = uiState.selectedMainTab == tab
        let isRecordingMeeting = tab == .meeting && meetingRecorder.state.isRecording

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                uiState.selectedMainTab = tab
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .frame(width: 18)
                Text(tab.localizedTitle(lang))
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isRecordingMeeting {
                    Circle()
                        .fill(.red)
                        .frame(width: 7, height: 7)
                } else if tab == .meeting && !meetingRecorder.recordings.isEmpty {
                    Text("\(meetingRecorder.recordings.count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(selected ? Color.black.opacity(0.22) : Color.primary.opacity(0.10), in: Capsule())
                }
            }
            .foregroundStyle(selected ? .black : .primary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 36, alignment: .leading)
            .background(
                selected ? Color.accentColor : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
    }

    // MARK: - Detail Area

    @ViewBuilder
    private var detailArea: some View {
        switch uiState.selectedMainTab {
        case .capture:
            captureWorkspace
        case .meeting:
            MeetingRecorderWorkbenchView(
                recorder: meetingRecorder,
                settings: settings,
                onSendToSubtitles: nil
            )
        }
    }

    // MARK: - Capture & Tools Tab

    private var captureWorkspace: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LiteMainWindowTab.capture.localizedTitle(lang))
                    .font(.title3.weight(.bold))
                Text(LiteMainWindowTab.capture.localizedSubtitle(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            GeometryReader { geo in
                let isWideTrio = geo.size.width >= 640
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        captureTrioDeck(isWide: isWideTrio)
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
                .macOSScrollGutter(leading: 20, trailing: 22, top: 2, bottom: 20, indicatorTrailing: 4, indicatorVertical: 6)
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
            VStack(spacing: 10) {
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
                cornerRadius: 16,
                accentGlow: Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        coordinator.startScreenshotOCR()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: parallaxOffset.width * 0.7, y: parallaxOffset.height * 0.7)
                            VStack(alignment: .leading, spacing: 1) {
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
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.14), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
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
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.accentColor.opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
    }

    private var scrollCard: some View {
        AppleTVParallaxSurface(
                id: "lite.main.scroll",
                store: uiState.parallaxStore,
                maxTiltDegrees: 6.0,
                maxOffset: 4.5,
                cornerRadius: 16,
                accentGlow: Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        onStartScrollCapture()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.expand.vertical")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.yellow)
                                .offset(x: parallaxOffset.width * 0.7, y: parallaxOffset.height * 0.7)
                            VStack(alignment: .leading, spacing: 1) {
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
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
                        Button {
                            settings.scrollCaptureIncludeShadow.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: settings.scrollCaptureIncludeShadow ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(settings.scrollCaptureIncludeShadow ? .yellow : .secondary)
                                Text(t("原生阴影", "Shadow"))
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
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
    }

    private var colorCard: some View {
        AppleTVParallaxSurface(
                id: "lite.main.color",
                store: uiState.parallaxStore,
                maxTiltDegrees: 6.0,
                maxOffset: 4.5,
                cornerRadius: 16,
                accentGlow: colorPickerService.latestColor?.swiftUIColor ?? Color.yellow
            ) { parallaxOffset, _ in
                VStack(alignment: .leading, spacing: 10) {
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
                            VStack(alignment: .leading, spacing: 1) {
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
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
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
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(t("点击选择图片或拖入单张截图立即 Vision OCR", "Click or Drop an Image for Instant Vision OCR"))
                        .font(.subheadline.weight(.semibold))
                    Text(t("支持 PNG / JPG / TIFF / HEIC / WEBP，结果秒写入剪贴板", "Supports PNG / JPG / TIFF / HEIC / WEBP — copies to clipboard immediately"))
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
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Color.accentColor.opacity(0.88), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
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
            HStack(spacing: 10) {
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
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
                                HStack(spacing: 5) {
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
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                    coordinator.clearHistory()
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
                HStack(spacing: 6) {
                    Text(t("识别原文", "OCR Result"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Vision · \(item.elapsedMs) ms")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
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
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(t("翻译结果", "Translation"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let badge = item.translationEngineLabel {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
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

                HStack(spacing: 6) {
                    Button {
                        coordinator.translateItem(id: item.id, overwriteClipboardIfConfigured: true)
                    } label: {
                        Label(
                            item.translatedText == nil ? t("立即翻译", "Translate") : t("重新翻译", "Re-translate"),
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
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
    }

    private var emptyWelcomeCard: some View {
        VStack(alignment: .leading, spacing: 11) {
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
            }
            Text(t(
                "提示：识别结果将展示在上方双栏卡片中并自动写入剪贴板；左侧边栏可快速切换底层零注入“会议录制”工作台。",
                "Tip: OCR results appear in dual cards above and copy automatically. Use the left sidebar to switch to Stealth Meeting Recording."
            ))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 105, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func shortcutChip(_ key: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Text(key)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.09), in: Capsule())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(t("最近识别记录", "Recent History"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(coordinator.history.dropFirst().prefix(5)) { item in
                HStack(spacing: 8) {
                    Text("\(item.elapsedMs)ms")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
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
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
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
            return t("就绪 · 左侧可切换“会议录制”后台底层直录系统声音与麦克风", "Ready · Switch sidebar to Meeting Rec for stealth system + mic capture")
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
